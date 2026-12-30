import AppKit
import Foundation

/// Harbor shows a note's rich text and keeps a plain copy beside it.
enum NoteText {
    private static let bodySize: CGFloat = 13

    static func rich(_ data: Data) -> NSAttributedString? {
        NSAttributedString(rtfd: data, documentAttributes: nil)
            ?? NSAttributedString(rtf: data, documentAttributes: nil)
    }

    /// Whether replacing the body with plain text would lose something.
    static func hasFormatting(_ note: ProjectNote) -> Bool {
        guard let data = note.bodyRTF, !data.isEmpty else { return false }
        guard let text = rich(data) else { return true }
        var found = false
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, stop in
            let font = attributes[.font] as? NSFont
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            let link = attributes[.link].map { "\($0)" }
            // A bare address is linked again by the editor, so it loses nothing.
            let namedLink = link != nil && link != (text.string as NSString).substring(with: range)
            if attributes[.attachment] != nil
                || namedLink
                || (attributes[.underlineStyle] as? Int ?? 0) != 0 && link == nil
                || (attributes[.strikethroughStyle] as? Int ?? 0) != 0
                || traits.contains(.bold) || traits.contains(.italic)
                || font.map({ $0.pointSize != bodySize }) == true
                || (attributes[.paragraphStyle] as? NSParagraphStyle)?.textLists.isEmpty == false {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    /// Adds `addition` on a new line, to both the rich and the plain text.
    static func append(_ addition: String, to note: inout ProjectNote) throws {
        guard let data = note.bodyRTF, !data.isEmpty else {
            note.body += (note.body.isEmpty || note.body.hasSuffix("\n") ? "" : "\n") + addition
            note.bodyRTF = nil
            return
        }
        guard let current = rich(data) else {
            throw MCPToolError("This note's rich text cannot be read, so nothing was added.")
        }
        let text = NSMutableAttributedString(attributedString: current)
        let separator = text.length == 0 || text.string.hasSuffix("\n") ? "" : "\n"
        text.append(NSAttributedString(string: separator + addition, attributes: [
            .font: NSFont.systemFont(ofSize: bodySize),
            .foregroundColor: NSColor.labelColor,
        ]))
        let range = NSRange(location: 0, length: text.length)
        guard let next = text.rtfd(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]) else {
            throw MCPToolError("The note could not be saved.")
        }
        note.body = text.string
        note.bodyRTF = next
    }
}
