import AppKit
import Foundation

enum ProjectSecretStore {
    static func account(projectId: String, secretId: String) -> String {
        "com.ruirigueira.harbor.project.\(projectId).\(secretId)"
    }

    static func secretsRoot(in directory: URL = HarborStoreLocation.directory) -> URL {
        directory.appendingPathComponent("secrets", isDirectory: true)
    }

    static func fileURL(projectId: String, secretId: String, in directory: URL = HarborStoreLocation.directory) -> URL {
        secretsRoot(in: directory)
            .appendingPathComponent(projectId, isDirectory: true)
            .appendingPathComponent(secretId)
    }

    static func saveString(_ value: String, projectId: String, secretId: String) -> Bool {
        KeychainStore.set(value, account: account(projectId: projectId, secretId: secretId))
    }

    static func stringValue(projectId: String, secretId: String) -> String? {
        KeychainStore.get(account: account(projectId: projectId, secretId: secretId))
    }

    static func copyFile(from source: URL, projectId: String, secretId: String) throws {
        let destination = fileURL(projectId: projectId, secretId: secretId)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
    }

    static func delete(_ secret: ProjectSecret) {
        KeychainStore.delete(account: account(projectId: secret.projectId, secretId: secret.id))
        let url = fileURL(projectId: secret.projectId, secretId: secret.id)
        try? FileManager.default.removeItem(at: url)
    }

    static func deleteAll(_ secrets: [ProjectSecret], projectId: String) {
        for secret in secrets {
            delete(secret)
        }
        let folder = secretsRoot().appendingPathComponent(projectId, isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
    }

    static func copy(for secret: ProjectSecret) -> String? {
        switch secret.kind {
        case .string:
            return stringValue(projectId: secret.projectId, secretId: secret.id)
        case .file:
            let url = fileURL(projectId: secret.projectId, secretId: secret.id)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return url.path
        }
    }

    static func paste(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}
