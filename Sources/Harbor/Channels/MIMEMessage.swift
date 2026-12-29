import Foundation

/// Reads the text of a mail message. `raw` holds one character per byte
/// (ISO Latin-1), so that each part can be decoded with its own charset.
enum MIMEMessage {
    struct Parsed {
        var headers: [String: String]
        var body: String

        /// A header as readable text, with encoded words decoded.
        func header(_ name: String) -> String {
            headers[name.lowercased()].map(MIMEMessage.decodeHeader) ?? ""
        }
    }

    static func parse(_ raw: String) -> Parsed {
        let (headers, content) = split(raw.replacingOccurrences(of: "\r\n", with: "\n"))
        let plain = text(headers: headers, content: content, type: "text/plain", depth: 0)
        let body = plain ?? text(headers: headers, content: content, type: "text/html", depth: 0).map(ChannelText.stripHTML) ?? ""
        return Parsed(headers: headers, body: body)
    }

    private static func split(_ raw: String) -> (headers: [String: String], content: String) {
        let end = raw.range(of: "\n\n")
        let block = String(raw[..<(end?.lowerBound ?? raw.endIndex)])
            .replacingOccurrences(of: "\n[ \t]+", with: " ", options: .regularExpression)
        var headers: [String: String] = [:]
        for line in block.split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].lowercased()
            if headers[name] == nil {
                headers[name] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return (headers, end.map { String(raw[$0.upperBound...]) } ?? "")
    }

    /// The first part of the given type that is not an attachment.
    private static func text(headers: [String: String], content: String, type: String, depth: Int) -> String? {
        let contentType = headers["content-type"] ?? "text/plain"
        let mime = contentType.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
        if mime.hasPrefix("multipart/") {
            guard depth < 8, let boundary = parameter("boundary", in: contentType) else { return nil }
            // The first piece is the preamble; a piece starting "--" closes the list.
            for piece in ("\n" + content).components(separatedBy: "\n--" + boundary).dropFirst() {
                if piece.hasPrefix("--") { break }
                let (partHeaders, partContent) = split(String(piece.drop { $0 != "\n" }.dropFirst()))
                if let found = text(headers: partHeaders, content: partContent, type: type, depth: depth + 1) {
                    return found
                }
            }
            return nil
        }
        guard mime == type || (mime.isEmpty && type == "text/plain"),
              headers["content-disposition"]?.lowercased().hasPrefix("attachment") != true
        else { return nil }
        let data: Data
        switch headers["content-transfer-encoding"]?.lowercased() {
        case "base64":
            // A partly downloaded message can end in the middle of a group.
            var encoded = content.filter { !$0.isWhitespace }
            encoded = String(encoded.prefix(encoded.count - encoded.count % 4))
            data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) ?? Data()
        case "quoted-printable":
            data = quotedPrintable(content)
        default:
            data = content.data(using: .isoLatin1) ?? Data(content.utf8)
        }
        return string(data, charset: parameter("charset", in: contentType))
    }

    private static func parameter(_ name: String, in value: String) -> String? {
        for piece in value.split(separator: ";").dropFirst() {
            let pair = piece.split(separator: "=", maxSplits: 1)
            guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces).lowercased() == name else { continue }
            return pair[1].trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
        }
        return nil
    }

    private static func quotedPrintable(_ value: String) -> Data {
        let bytes = [UInt8](value.data(using: .isoLatin1) ?? Data(value.utf8))
        var out = Data()
        var i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "=") {
                // "=" at the end of a line joins it to the next one.
                if i + 1 < bytes.count, bytes[i + 1] == 0x0A {
                    i += 2
                    continue
                }
                if i + 2 < bytes.count, let byte = UInt8(String(decoding: bytes[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                    out.append(byte)
                    i += 3
                    continue
                }
            }
            out.append(bytes[i])
            i += 1
        }
        return out
    }

    static func string(_ data: Data, charset: String?) -> String {
        if let charset {
            let id = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if id != kCFStringEncodingInvalidId {
                let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(id))
                if let decoded = String(data: data, encoding: encoding) { return decoded }
            }
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// Decodes "=?charset?B|Q?text?=" words. `value` holds one character per byte.
    static func decodeHeader(_ value: String) -> String {
        // Text outside encoded words is often raw UTF-8.
        func plain(_ text: Substring) -> String {
            guard let data = String(text).data(using: .isoLatin1) else { return String(text) }
            return string(data, charset: nil)
        }
        let pattern = /=\?([^?]+)\?([bBqQ])\?([^?]*)\?=/
        var result = ""
        var rest = Substring(value)
        var afterWord = false
        while let match = rest.firstMatch(of: pattern) {
            let gap = rest[..<match.range.lowerBound]
            // Space between two encoded words is not part of the text.
            if !(afterWord && gap.allSatisfy(\.isWhitespace)) { result += plain(gap) }
            let (_, charset, kind, text) = match.output
            let data = kind.lowercased() == "b"
                ? Data(base64Encoded: String(text), options: .ignoreUnknownCharacters) ?? Data()
                : quotedPrintable(text.replacingOccurrences(of: "_", with: " "))
            // The charset may carry a language: "utf-8*en".
            result += string(data, charset: String(charset.prefix { $0 != "*" }))
            rest = rest[match.range.upperBound...]
            afterWord = true
        }
        return result + plain(rest)
    }
}
