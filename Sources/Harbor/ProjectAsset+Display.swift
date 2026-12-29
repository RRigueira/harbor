import Foundation

extension ProjectAsset {
    private static let vagueTitles: Set<String> = [
        "aqui", "nesta pasta", "neste link", "este link", "link", "here", "this", "this link", "this folder",
    ]

    private var webURL: URL? {
        guard let url = URL(string: target.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.hasPrefix("http") == true
        else { return nil }
        return url
    }

    private var siteName: String? {
        guard let url = webURL, let host = url.host() else { return nil }
        if host == "drive.google.com" { return url.path.contains("/folders/") ? "Google Drive folder" : "Google Drive file" }
        if host == "claude.ai", url.path.contains("/artifact") { return "Claude artifact" }
        if host.hasSuffix("slack.com"), url.path.hasPrefix("/files/") { return "Slack file" }
        if host == "dev.azure.com" { return "Azure DevOps" }
        return host
    }

    /// The stored title, unless it says nothing about the target.
    var displayTitle: String {
        let lowered = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let siteName, Self.vagueTitles.contains(lowered) || title.contains("…") else { return title }
        // A short end of the address tells apart two links to the same site.
        let tail = webURL?.query(percentEncoded: false)?.hasPrefix("definitionId=") == true
            ? webURL?.query(percentEncoded: false)?.dropFirst("definitionId=".count).description
            : webURL.map { String($0.lastPathComponent.suffix(6)) }
        guard let tail, !tail.isEmpty, tail != "/" else { return siteName }
        return "\(siteName) · \(tail)"
    }

    var sourceLine: String {
        var parts: [String] = []
        if let siteName, !displayTitle.hasPrefix(siteName) { parts.append(siteName) }
        if let channelName, !channelName.isEmpty {
            parts.append(channelName.hasPrefix("#") ? channelName : "#\(channelName)")
        }
        parts.append(createdAt.formatted(.dateTime.day().month(.abbreviated)))
        return parts.joined(separator: " · ")
    }
}
