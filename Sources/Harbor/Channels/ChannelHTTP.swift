import Foundation

enum ChannelHTTPError: Error, LocalizedError {
    case badURL
    case http(Int, String)
    case decode
    case api(String)

    var errorDescription: String? {
        switch self {
        case .badURL: "The request URL was invalid."
        case .http(let code, let body): "HTTP \(code): \(body.prefix(180))"
        case .decode: "The response was not JSON."
        case .api(let message): message
        }
    }
}

enum ChannelHTTP {
    static func getJSON(url: URL, token: String? = nil, extraHeaders: [String: String] = [:]) async throws -> Any {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "GET"
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        return try await send(request)
    }

    static func postJSON(url: URL, token: String? = nil, body: [String: Any], extraHeaders: [String: String] = [:]) async throws -> Any {
        var request = URLRequest(url: url, timeoutInterval: 45)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    static func postForm(url: URL, fields: [String: String]) async throws -> Any {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let encoded = fields
            .map { key, value in
                "\(escape(key))=\(escape(value))"
            }
            .joined(separator: "&")
        request.httpBody = encoded.data(using: .utf8)
        return try await send(request)
    }

    static func dictionary(_ value: Any) -> [String: Any]? {
        value as? [String: Any]
    }

    static func array(_ value: Any?) -> [[String: Any]] {
        (value as? [[String: Any]]) ?? []
    }

    private static func send(_ request: URLRequest) async throws -> Any {
        var attempt = 0
        while true {
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            let code = http?.statusCode ?? 0
            if code == 429 {
                let wait = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 5
                // A long wait would stall the whole import; leave it to the next refresh.
                guard attempt < 2, wait <= 30 else { throw ChannelHTTPError.http(429, "Rate limited") }
                attempt += 1
                try await Task.sleep(for: .seconds(max(wait, 1)))
                continue
            }
            guard (200..<300).contains(code) else {
                let body = String(data: data, encoding: .utf8) ?? ""
                throw ChannelHTTPError.http(code, body)
            }
            if data.isEmpty { return [:] }
            guard let json = try? JSONSerialization.jsonObject(with: data) else {
                throw ChannelHTTPError.decode
            }
            return json
        }
    }

    private static func escape(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

enum ChannelText {
    static func stripHTML(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "(?s)<script.*?>.*?</script>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?s)<style.*?>.*?</style>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "</p>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
        text = text.replacingOccurrences(of: "&amp;", with: "&")
        text = text.replacingOccurrences(of: "&lt;", with: "<")
        text = text.replacingOccurrences(of: "&gt;", with: ">")
        text = text.replacingOccurrences(of: "&quot;", with: "\"")
        return text
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func snippet(_ item: ChannelItem, limit: Int = 400) -> String {
        let body = item.bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = body.count > limit ? String(body.prefix(limit)) : body
        return "\(item.source.rawValue) \(item.author) \(item.title)\n\(clipped)"
    }

    static let backfillStart: Date = Date().addingTimeInterval(-90 * 24 * 3600)
}
