import Foundation

/// The text of a suggestion or problem report, and the GitHub issue that carries it.
struct FeedbackReport {
    var kind: FeedbackKind
    var message: String
    var appVersion: String
    var systemVersion: String
    var log: String?

    /// GitHub refuses very long addresses, so only the end of the log travels.
    static let logLimit = 3000

    var title: String {
        let first = message
            .split(whereSeparator: \.isNewline)
            .first
            .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        return "[\(kind.rawValue)] \(first.isEmpty ? "from Harbor" : String(first.prefix(72)))"
    }

    var body: String {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        var out = """
        ## \(kind.rawValue)

        \(text.isEmpty ? "(no description)" : text)

        ## App
        Harbor \(appVersion)
        \(systemVersion)
        """
        if let log, !log.isEmpty {
            out += "\n\n## Recent log\n```\n\(log.suffix(Self.logLimit))\n```"
        }
        return out
    }

    var issueURL: URL? {
        var components = URLComponents(url: HarborLinks.issuesNew, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "labels", value: kind.githubLabel),
            URLQueryItem(name: "body", value: body),
        ]
        return components?.url
    }
}
