import AppKit
import SwiftUI

@MainActor
final class NoteEditorController {
    weak var textView: NoteTextView?
    weak var coordinator: NoteRichTextEditor.Coordinator?

    func apply(_ command: NoteFormatCommand) {
        guard let textView else { return }
        coordinator?.restoreSelection(in: textView)
        NoteFormatting.apply(command, to: textView)
        textView.didChangeText()
        coordinator?.publish(textView)
    }
}

struct NoteRichTextEditor: NSViewRepresentable {
    var noteId: String?
    var projectId: String?
    var epoch: Int
    var controller: NoteEditorController
    @Binding var rtf: Data
    @Binding var plain: String
    var onChange: () -> Void
    /// Hands the owner a way to pull the edited text out. Serialising a note
    /// costs too much to do on every keystroke, so it waits for a save.
    var attachFlush: (@escaping (_ noteId: String?, _ epoch: Int) -> Void) -> Void
    var onClose: () -> Void

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.parent.onClose()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.autohidesScrollers = true

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let textView = NoteTextView(frame: .zero, textContainer: container)
        textView.delegate = context.coordinator
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isRichText = true
        textView.allowsUndo = true
        textView.importsGraphics = true
        textView.projectId = projectId
        textView.noteId = noteId
        textView.registerForDraggedTypes([.png, .tiff, .fileURL])
        textView.usesFontPanel = false
        textView.usesRuler = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = true
        textView.enabledTextCheckingTypes = NSTextCheckingResult.CheckingType.link.rawValue
        textView.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textColor = .labelColor
        textView.insertionPointColor = .labelColor
        textView.font = NoteFormatting.bodyFont
        textView.textContainerInset = NSSize(width: 0, height: 4)
        textView.isEditable = true
        textView.isSelectable = true
        scroll.documentView = textView

        context.coordinator.load(textView, noteId: noteId, epoch: epoch, rtf: rtf, plain: plain)
        storage.delegate = context.coordinator
        controller.textView = textView
        controller.coordinator = context.coordinator
        attachFlush { [weak coordinator = context.coordinator, weak textView] noteId, epoch in
            guard let coordinator, let textView else { return }
            coordinator.flush(textView, noteId: noteId, epoch: epoch)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? NoteTextView else { return }
        controller.textView = textView
        controller.coordinator = context.coordinator
        textView.projectId = projectId
        textView.noteId = noteId
        textView.textColor = .labelColor
        textView.insertionPointColor = .labelColor
        if context.coordinator.loadedEpoch != epoch || context.coordinator.loadedNoteId != noteId {
            context.coordinator.load(textView, noteId: noteId, epoch: epoch, rtf: rtf, plain: plain)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate {
        var parent: NoteRichTextEditor
        var loadedNoteId: String?
        var loadedEpoch = -1
        var lastNonEmptySelection = NSRange(location: NSNotFound, length: 0)
        private var publishing = false
        private var unpublished = false
        /// Characters changed since links were last detected.
        private var editedRange: NSRange?

        init(_ parent: NoteRichTextEditor) {
            self.parent = parent
        }

        func load(_ textView: NSTextView, noteId: String?, epoch: Int, rtf: Data, plain: String) {
            loadedNoteId = noteId
            loadedEpoch = epoch
            publishing = true
            if !rtf.isEmpty, let attributed = NSAttributedString(rtfd: rtf, documentAttributes: nil)
                ?? NSAttributedString(rtf: rtf, documentAttributes: nil) {
                textView.textStorage?.setAttributedString(attributed)
            } else {
                let attributed = NSAttributedString(
                    string: plain,
                    attributes: NoteFormatting.bodyAttributes
                )
                textView.textStorage?.setAttributedString(attributed)
            }
            if let noteView = textView as? NoteTextView {
                NoteImageStore.restoreMissingImages(in: noteView)
            }
            textView.typingAttributes = NoteFormatting.bodyAttributes
            lastNonEmptySelection = NSRange(location: NSNotFound, length: 0)
            publishing = false
            unpublished = false
            editedRange = nil
        }

        func textStorage(
            _ textStorage: NSTextStorage,
            didProcessEditing editedMask: NSTextStorageEditActions,
            range: NSRange,
            changeInLength delta: Int
        ) {
            guard editedMask.contains(.editedCharacters) else { return }
            editedRange = editedRange.map { NSUnionRange($0, range) } ?? range
        }

        func textDidChange(_ notification: Notification) {
            guard !publishing, let textView = notification.object as? NSTextView else { return }
            if let edited = editedRange {
                publishing = true
                NoteFormatting.linkify(textView, around: edited)
                publishing = false
                editedRange = nil
            }
            publish(textView)
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url: URL?
            if let value = link as? URL {
                url = value
            } else if let value = link as? String {
                url = URL(string: value)
            } else {
                url = nil
            }
            guard let url else { return false }
            NSWorkspace.shared.open(url)
            return true
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let range = textView.selectedRange()
            if range.length > 0 {
                lastNonEmptySelection = range
            }
        }

        func restoreSelection(in textView: NSTextView) {
            let current = textView.selectedRange()
            guard current.length == 0,
                  lastNonEmptySelection.location != NSNotFound,
                  lastNonEmptySelection.length > 0,
                  NSMaxRange(lastNonEmptySelection) <= (textView.string as NSString).length
            else { return }
            textView.setSelectedRange(lastNonEmptySelection)
        }

        /// Marks the note as changed. The text is read later, by `flush`.
        func publish(_ textView: NSTextView) {
            unpublished = true
            parent.onChange()
        }

        func flush(_ textView: NSTextView, noteId: String?, epoch: Int) {
            // A different id or epoch means the owner has moved on and its
            // drafts are newer than what is on screen.
            guard unpublished, noteId == loadedNoteId, epoch == loadedEpoch else { return }
            unpublished = false
            publishing = true
            parent.plain = textView.string
            let range = NSRange(location: 0, length: (textView.string as NSString).length)
            parent.rtf = textView.rtfd(from: range) ?? textView.rtf(from: range) ?? Data()
            publishing = false
        }
    }
}

@MainActor
final class NoteTextView: NSTextView {
    var projectId: String?
    var noteId: String?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command),
              let key = event.charactersIgnoringModifiers?.lowercased()
        else {
            return super.performKeyEquivalent(with: event)
        }
        switch key {
        case "b":
            NoteFormatting.apply(.bold, to: self)
            didChangeText()
            return true
        case "i":
            NoteFormatting.apply(.italic, to: self)
            didChangeText()
            return true
        case "u":
            NoteFormatting.apply(.underline, to: self)
            didChangeText()
            return true
        case "k":
            NoteFormatting.apply(.link, to: self)
            didChangeText()
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    override func paste(_ sender: Any?) {
        if insertImages(from: .general) {
            didChangeText()
            return
        }
        if NoteFormatting.pasteLink(into: self) {
            didChangeText()
            return
        }
        super.paste(sender)
        NoteFormatting.linkify(self)
        didChangeText()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil)
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: point), length: 0))
        if insertImages(from: sender.draggingPasteboard) {
            didChangeText()
            return true
        }
        return super.performDragOperation(sender)
    }

    private func insertImages(from pasteboard: NSPasteboard) -> Bool {
        guard let projectId, let noteId else { return false }
        let images = NoteImageStore.images(from: pasteboard)
        guard !images.isEmpty else { return false }
        let maxWidth = max((textContainer?.size.width ?? 480) - 24, 160)
        var inserted = false
        for image in images {
            guard let saved = try? NoteImageStore.save(image, projectId: projectId, noteId: noteId) else { continue }
            let attachment = NSTextAttachment()
            attachment.image = NoteImageStore.fitted(image, maxWidth: maxWidth)
            attachment.fileWrapper = try? FileWrapper(url: saved, options: .immediate)
            let string = NSMutableAttributedString(attachment: attachment)
            string.append(NSAttributedString(string: "\n", attributes: NoteFormatting.bodyAttributes))
            insertText(string, replacementRange: selectedRange())
            inserted = true
        }
        return inserted
    }

    override func insertNewline(_ sender: Any?) {
        if NoteFormatting.continueChecklist(in: self) {
            didChangeText()
            return
        }
        super.insertNewline(sender)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if NoteFormatting.toggleChecklist(at: point, in: self) {
            didChangeText()
            return
        }
        super.mouseDown(with: event)
    }
}

@MainActor
enum NoteFormatting {
    static var bodyFont: NSFont { NSFont.systemFont(ofSize: 13) }
    static var headingFont: NSFont { NSFont.systemFont(ofSize: 16, weight: .semibold) }
    static var titleFont: NSFont { NSFont.systemFont(ofSize: 22, weight: .semibold) }

    static var bodyAttributes: [NSAttributedString.Key: Any] {
        [
            .font: bodyFont,
            .foregroundColor: NSColor.labelColor,
        ]
    }

    static func apply(_ command: NoteFormatCommand, to textView: NSTextView) {
        switch command {
        case .bold:
            toggleTrait(.bold, in: textView)
        case .italic:
            toggleTrait(.italic, in: textView)
        case .underline:
            toggleUnderline(in: textView)
        case .title:
            applyFont(titleFont, in: textView)
        case .heading:
            applyFont(headingFont, in: textView)
        case .body:
            applyFont(bodyFont, in: textView)
        case .bullet:
            toggleList(.disc, in: textView)
        case .numbered:
            toggleList(.decimal, in: textView)
        case .checklist:
            toggleChecklist(in: textView)
        case .link:
            applyLink(in: textView)
        }
        textView.window?.makeFirstResponder(textView)
    }

    private static func toggleTrait(_ trait: NSFontDescriptor.SymbolicTraits, in textView: NSTextView) {
        let range = textView.selectedRange()
        if range.length == 0 {
            var typing = textView.typingAttributes
            let font = (typing[.font] as? NSFont) ?? bodyFont
            typing[.font] = toggled(font, trait: trait)
            textView.typingAttributes = typing
            return
        }
        guard let storage = textView.textStorage else { return }
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = (value as? NSFont) ?? bodyFont
            storage.addAttribute(.font, value: toggled(font, trait: trait), range: subrange)
        }
        storage.endEditing()
    }

    private static func toggled(_ font: NSFont, trait: NSFontDescriptor.SymbolicTraits) -> NSFont {
        let traits = font.fontDescriptor.symbolicTraits
        let size = font.pointSize
        let isBold = traits.contains(.bold) || NSFontManager.shared.traits(of: font).contains(.boldFontMask)
        let isItalic = traits.contains(.italic) || NSFontManager.shared.traits(of: font).contains(.italicFontMask)
        let wantsBold = trait == .bold ? !isBold : isBold
        let wantsItalic = trait == .italic ? !isItalic : isItalic
        let base = NSFont.systemFont(ofSize: size, weight: wantsBold ? .bold : .regular)
        guard wantsItalic else { return base }
        let italic = base.fontDescriptor.withSymbolicTraits(base.fontDescriptor.symbolicTraits.union(.italic))
        return NSFont(descriptor: italic, size: size) ?? base
    }

    private static func toggleUnderline(in textView: NSTextView) {
        let range = textView.selectedRange()
        if range.length == 0 {
            var typing = textView.typingAttributes
            let current = (typing[.underlineStyle] as? Int) ?? 0
            typing[.underlineStyle] = current == 0 ? NSUnderlineStyle.single.rawValue : 0
            textView.typingAttributes = typing
            return
        }
        guard let storage = textView.textStorage else { return }
        var allUnderlined = true
        storage.enumerateAttribute(.underlineStyle, in: range) { value, _, stop in
            if (value as? Int ?? 0) == 0 {
                allUnderlined = false
                stop.pointee = true
            }
        }
        storage.addAttribute(
            .underlineStyle,
            value: allUnderlined ? 0 : NSUnderlineStyle.single.rawValue,
            range: range
        )
    }

    private static func applyFont(_ font: NSFont, in textView: NSTextView) {
        let selected = textView.selectedRange()
        let ns = textView.string as NSString
        let range = ns.length == 0 ? selected : ns.paragraphRange(for: selected)
        if range.length == 0 {
            var typing = textView.typingAttributes
            typing[.font] = font
            typing[.foregroundColor] = NSColor.labelColor
            textView.typingAttributes = typing
            return
        }
        textView.textStorage?.addAttribute(.font, value: font, range: range)
        textView.textStorage?.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
    }

    private static func toggleList(_ format: NSTextList.MarkerFormat, in textView: NSTextView) {
        guard let storage = textView.textStorage else { return }
        let ns = storage.string as NSString
        let selected = textView.selectedRange()
        let range = ns.length == 0 ? selected : ns.paragraphRange(for: selected)
        let list = NSTextList(markerFormat: format, options: 0)
        storage.beginEditing()
        if range.length == 0 {
            var typing = textView.typingAttributes
            typing[.paragraphStyle] = listStyle(from: typing[.paragraphStyle] as? NSParagraphStyle, list: list, enabled: true)
            textView.typingAttributes = typing
        } else {
            ns.enumerateSubstrings(in: range, options: .byParagraphs) { _, subrange, _, _ in
                let current = storage.attribute(.paragraphStyle, at: max(subrange.location, 0), effectiveRange: nil) as? NSParagraphStyle
                let enabled = !(current?.textLists.contains(where: { $0.markerFormat == format }) ?? false)
                storage.addAttribute(
                    .paragraphStyle,
                    value: listStyle(from: current, list: list, enabled: enabled),
                    range: subrange
                )
            }
        }
        storage.endEditing()
    }

    private static func listStyle(from current: NSParagraphStyle?, list: NSTextList, enabled: Bool) -> NSParagraphStyle {
        let style = (current?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        if enabled {
            style.textLists = [list]
            style.headIndent = 28
            style.firstLineHeadIndent = 8
        } else {
            style.textLists = []
            style.headIndent = 0
            style.firstLineHeadIndent = 0
        }
        return style
    }

    static let uncheckedBox = "☐"
    static let checkedBox = "☑"

    static func toggleChecklist(in textView: NSTextView) {
        guard let storage = textView.textStorage else { return }
        let ns = storage.string as NSString
        let selected = textView.selectedRange()
        let range = ns.length == 0 ? selected : ns.paragraphRange(for: selected)
        storage.beginEditing()
        if range.length == 0 {
            storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "\(uncheckedBox) ")
            textView.setSelectedRange(NSRange(location: 2, length: 0))
        } else {
            var delta = 0
            ns.enumerateSubstrings(in: range, options: .byParagraphs) { _, subrange, _, _ in
                let adjusted = NSRange(location: subrange.location + delta, length: subrange.length)
                let current = storage.string as NSString
                let paragraph = current.substring(with: adjusted)
                if paragraph.hasPrefix("\(uncheckedBox) ") || paragraph.hasPrefix("\(checkedBox) ") {
                    storage.replaceCharacters(in: NSRange(location: adjusted.location, length: 2), with: "")
                    storage.removeAttribute(.strikethroughStyle, range: NSRange(location: adjusted.location, length: max(adjusted.length - 2, 0)))
                    delta -= 2
                } else if paragraph.hasPrefix(uncheckedBox) || paragraph.hasPrefix(checkedBox) {
                    storage.replaceCharacters(in: NSRange(location: adjusted.location, length: 1), with: "")
                    delta -= 1
                } else {
                    storage.replaceCharacters(in: NSRange(location: adjusted.location, length: 0), with: "\(uncheckedBox) ")
                    delta += 2
                }
            }
        }
        storage.endEditing()
    }

    static func toggleChecklist(at point: NSPoint, in textView: NSTextView) -> Bool {
        guard let storage = textView.textStorage, let layout = textView.layoutManager, let container = textView.textContainer else {
            return false
        }
        let containerPoint = NSPoint(
            x: point.x - textView.textContainerOrigin.x,
            y: point.y - textView.textContainerOrigin.y
        )
        let glyph = layout.glyphIndex(for: containerPoint, in: container)
        let index = layout.characterIndexForGlyph(at: glyph)
        let ns = storage.string as NSString
        guard ns.length > 0 else { return false }
        let clamped = min(index, ns.length - 1)
        let paragraph = ns.paragraphRange(for: NSRange(location: clamped, length: 0))
        guard paragraph.length > 0 else { return false }
        let first = ns.substring(with: NSRange(location: paragraph.location, length: 1))
        guard first == uncheckedBox || first == checkedBox else { return false }
        let boxRect = layout.boundingRect(forGlyphRange: NSRange(location: paragraph.location, length: 1), in: container)
        let hit = boxRect.insetBy(dx: -4, dy: -2)
        guard hit.contains(containerPoint) else { return false }
        let checked = first == checkedBox
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: paragraph.location, length: 1), with: checked ? uncheckedBox : checkedBox)
        let body = NSRange(location: paragraph.location, length: paragraph.length)
        if checked {
            storage.removeAttribute(.strikethroughStyle, range: body)
        } else {
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: body)
        }
        storage.endEditing()
        return true
    }

    static func continueChecklist(in textView: NSTextView) -> Bool {
        let ns = textView.string as NSString
        let selected = textView.selectedRange()
        guard selected.length == 0, ns.length > 0 else { return false }
        let paragraph = ns.paragraphRange(for: selected)
        let text = ns.substring(with: paragraph).trimmingCharacters(in: .newlines)
        if text == uncheckedBox || text == "\(uncheckedBox) " || text == checkedBox || text == "\(checkedBox) " {
            textView.insertText("", replacementRange: paragraph)
            return true
        }
        guard text.hasPrefix(uncheckedBox) || text.hasPrefix(checkedBox) else { return false }
        textView.insertText("\n\(uncheckedBox) ", replacementRange: selected)
        return true
    }

    static func applyLink(in textView: NSTextView) {
        let selected = textView.selectedRange()
        let ns = textView.string as NSString
        if selected.length > 0 {
            let chosen = ns.substring(with: selected)
            if let url = url(from: chosen) ?? pasteboardURL() {
                setLink(url, range: selected, in: textView)
                return
            }
        }
        guard let url = pasteboardURL() else { return }
        let label = url.absoluteString
        textView.insertText(label, replacementRange: selected)
        let inserted = NSRange(location: selected.location, length: (label as NSString).length)
        setLink(url, range: inserted, in: textView)
    }

    static func pasteLink(into textView: NSTextView) -> Bool {
        guard let raw = NSPasteboard.general.string(forType: .string),
              let url = url(from: raw),
              raw.trimmingCharacters(in: .whitespacesAndNewlines) == raw || url.absoluteString == raw.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return false }
        let selected = textView.selectedRange()
        if selected.length > 0 {
            setLink(url, range: selected, in: textView)
            return true
        }
        let label = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        textView.insertText(label, replacementRange: selected)
        let inserted = NSRange(location: selected.location, length: (label as NSString).length)
        setLink(url, range: inserted, in: textView)
        return true
    }

    static func linkify(_ textView: NSTextView, around edited: NSRange? = nil) {
        guard let storage = textView.textStorage, storage.length > 0 else { return }
        let text = storage.string
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        let ns = text as NSString
        var scope = NSRange(location: 0, length: ns.length)
        if let edited {
            let start = min(edited.location, ns.length)
            scope = ns.paragraphRange(for: NSRange(location: start, length: min(edited.length, ns.length - start)))
        }
        detector.enumerateMatches(in: text, options: [], range: scope) { match, _, _ in
            guard let match, let url = match.url else { return }
            if storage.attribute(.link, at: match.range.location, effectiveRange: nil) != nil { return }
            setLink(url, range: match.range, in: textView)
        }
    }

    static func url(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return url
        }
        if trimmed.contains("."), let url = URL(string: "https://\(trimmed)") {
            return url
        }
        return nil
    }

    private static func pasteboardURL() -> URL? {
        guard let raw = NSPasteboard.general.string(forType: .string) else { return nil }
        return url(from: raw)
    }

    private static func setLink(_ url: URL, range: NSRange, in textView: NSTextView) {
        guard let storage = textView.textStorage, NSMaxRange(range) <= storage.length else { return }
        storage.addAttribute(.link, value: url, range: range)
        storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: range)
        storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
    }
}
