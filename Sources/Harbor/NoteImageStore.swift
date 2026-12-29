import AppKit
import Foundation

enum NoteImageStore {
    static func notesRoot(in directory: URL = HarborStoreLocation.directory) -> URL {
        directory.appendingPathComponent("notes", isDirectory: true)
    }

    static func folder(projectId: String, noteId: String, in directory: URL = HarborStoreLocation.directory) -> URL {
        notesRoot(in: directory)
            .appendingPathComponent(projectId, isDirectory: true)
            .appendingPathComponent(noteId, isDirectory: true)
    }

    static func images(from pasteboard: NSPasteboard) -> [NSImage] {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL] {
            let loaded = urls.compactMap { NSImage(contentsOf: $0) }.filter { $0.isValid && $0.size.width > 0 }
            if !loaded.isEmpty { return loaded }
        }
        if let image = NSImage(pasteboard: pasteboard), image.isValid, image.size.width > 0 {
            return [image]
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            guard let data = pasteboard.data(forType: type),
                  let image = NSImage(data: data),
                  image.isValid,
                  image.size.width > 0
            else { continue }
            return [image]
        }
        return []
    }

    static func save(_ image: NSImage, projectId: String, noteId: String) throws -> URL {
        let destination = folder(projectId: projectId, noteId: noteId)
            .appendingPathComponent("\(UUID().uuidString).png")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let png = pngData(from: image) else {
            throw HarborStoreError.copyFailed("The image could not be saved.")
        }
        try png.write(to: destination, options: .atomic)
        return destination
    }

    static func fitted(_ image: NSImage, maxWidth: CGFloat) -> NSImage {
        let size = image.size
        guard size.width > maxWidth, size.width > 0, maxWidth > 0 else { return image }
        let scale = maxWidth / size.width
        let fitted = NSSize(width: floor(maxWidth), height: max(1, floor(size.height * scale)))
        let scaled = NSImage(size: fitted)
        scaled.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: fitted), from: .zero, operation: .copy, fraction: 1)
        scaled.unlockFocus()
        return scaled
    }

    static func imageFiles(projectId: String, noteId: String) -> [URL] {
        let directory = folder(projectId: projectId, noteId: noteId)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { lhs, rhs in
                let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return left < right
            }
    }

    @MainActor
    static func restoreMissingImages(in textView: NoteTextView) {
        guard let projectId = textView.projectId,
              let noteId = textView.noteId,
              let storage = textView.textStorage
        else { return }
        let files = imageFiles(projectId: projectId, noteId: noteId)
        guard !files.isEmpty else { return }
        let full = NSRange(location: 0, length: storage.length)
        var fileIndex = 0
        var restored = false
        storage.enumerateAttribute(.attachment, in: full) { value, _, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            if attachment.image == nil, fileIndex < files.count, let image = NSImage(contentsOf: files[fileIndex]) {
                let maxWidth = max((textView.textContainer?.size.width ?? 480) - 24, 160)
                attachment.image = fitted(image, maxWidth: maxWidth)
                restored = true
            }
            fileIndex += 1
        }
        if restored {
            textView.layoutManager?.invalidateDisplay(forCharacterRange: full)
        }
    }

    static func deleteNote(projectId: String, noteId: String) {
        let url = folder(projectId: projectId, noteId: noteId)
        try? FileManager.default.removeItem(at: url)
        let project = url.deletingLastPathComponent()
        if let contents = try? FileManager.default.contentsOfDirectory(atPath: project.path), contents.isEmpty {
            try? FileManager.default.removeItem(at: project)
        }
    }

    static func deleteProject(projectId: String) {
        try? FileManager.default.removeItem(at: notesRoot().appendingPathComponent(projectId, isDirectory: true))
    }

    private static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff)
        else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
