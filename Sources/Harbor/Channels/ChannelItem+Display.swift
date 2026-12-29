import Foundation

/// What the UI shows. Stored text keeps Slack's markup, so matching still sees the links.
extension ChannelItem {
    var displayTitle: String { source == .slack ? SlackText.clean(title) : title }
    var displayAuthor: String { source == .slack ? SlackText.clean(author) : author }
    var displayBody: String { source == .slack ? SlackText.clean(bodyText) : bodyText }
}

enum SlackText {
    static func clean(_ raw: String) -> String {
        var text = replace(raw, #"<([^<>]+)>"#) { token in
            let parts = token.split(separator: "|", maxSplits: 1).map(String.init)
            let target = parts.first ?? token
            let label = parts.count > 1 ? parts[1] : nil
            switch target.first {
            case "@": return "@" + (label ?? String(target.dropFirst()))
            case "#": return "#" + (label ?? String(target.dropFirst()))
            case "!": return label ?? "@" + target.dropFirst()
            default: return label ?? target
            }
        }
        text = replace(text, #":([a-z0-9_+\-]+):(?::skin-tone-\d:)?"#) { emoji[$0] ?? unicodeEmoji($0) ?? ":\($0):" }
        return text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Replaces each match with `transform` of its first capture group.
    private static func replace(_ text: String, _ pattern: String, _ transform: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: result), let group = Range(match.range(at: 1), in: result) else { continue }
            result.replaceSubrange(whole, with: transform(String(result[group])))
        }
        return result
    }

    /// Slack names that differ from the Unicode name.
    private static let emoji: [String: String] = [
        "tada": "🎉", "smile": "😄", "smiley": "😃", "grinning": "😀", "grin": "😁", "joy": "😂", "rofl": "🤣",
        "slightly_smiling_face": "🙂", "upside_down_face": "🙃", "wink": "😉", "blush": "😊", "sweat_smile": "😅",
        "laughing": "😆", "heart_eyes": "😍", "thinking_face": "🤔", "sob": "😭", "cry": "😢", "scream": "😱",
        "+1": "👍", "thumbsup": "👍", "-1": "👎", "thumbsdown": "👎", "ok_hand": "👌", "clap": "👏", "wave": "👋",
        "pray": "🙏", "raised_hands": "🙌", "muscle": "💪", "point_right": "👉", "point_down": "👇", "eyes": "👀",
        "heart": "❤️", "fire": "🔥", "rocket": "🚀", "sparkles": "✨", "star": "⭐", "boom": "💥", "100": "💯",
        "warning": "⚠️", "white_check_mark": "✅", "heavy_check_mark": "✔️", "x": "❌", "question": "❓",
        "exclamation": "❗", "bulb": "💡", "bell": "🔔", "mega": "📣", "loudspeaker": "📢", "memo": "📝",
        "calendar": "📅", "date": "📅", "link": "🔗", "lock": "🔒", "key": "🔑", "bug": "🐛", "gear": "⚙️",
        "hammer_and_wrench": "🛠️", "construction": "🚧", "rotating_light": "🚨", "hourglass": "⌛",
        "email": "✉️", "phone": "☎️", "computer": "💻", "coffee": "☕", "beers": "🍻", "party_parrot": "🦜",
        "partying_face": "🥳", "information_source": "ℹ️", "arrow_right": "➡️", "large_green_circle": "🟢",
        "red_circle": "🔴",
    ]

    /// Most other Slack names are the Unicode name with underscores.
    private static func unicodeEmoji(_ name: String) -> String? {
        guard name.count > 2 else { return nil }
        return byUnicodeName[name.replacingOccurrences(of: "_", with: " ").uppercased()]
    }

    private static let byUnicodeName: [String: String] = {
        var map: [String: String] = [:]
        for value in 0x1F300...0x1FAFF {
            guard let scalar = Unicode.Scalar(value), scalar.properties.isEmojiPresentation,
                  let name = scalar.properties.name else { continue }
            map[name] = String(Character(scalar))
        }
        return map
    }()
}
