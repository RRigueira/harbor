import Foundation

struct GrokMatch: Sendable {
    var projectIds: [String]
    var confidence: Double
    var reason: String
    var taskTitles: [String]
}

enum GrokClassifier {
    static func classify(item: ChannelItem, projects: [TrackedProject], key: String) async -> GrokMatch? {
        let catalog = projects.map { ["id": $0.id, "name": $0.title, "repo": $0.repo] }
        let snippet = ChannelSecrets.grokSendAll ? "\(item.title)\n\(item.bodyText)" : ChannelText.snippet(item)
        let schema: [String: Any] = [
            "type": "object",
            "properties": [
                "projectIds": ["type": "array", "items": ["type": "string"]],
                "confidence": ["type": "number"],
                "reason": ["type": "string"],
                "extractedRefs": ["type": "array", "items": ["type": "string"]],
                "taskTitles": ["type": "array", "items": ["type": "string"]],
            ],
            "required": ["projectIds", "confidence", "reason", "extractedRefs", "taskTitles"],
            "additionalProperties": false,
        ]
        let catalogJSON = (try? JSONSerialization.data(withJSONObject: catalog)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let body: [String: Any] = [
            "model": "grok-4.7",
            "input": """
            Match this message to zero or more tracked projects. Return only ids from the catalog.
            Catalog: \(catalogJSON)
            Source: \(item.source.rawValue)
            Conversation: \(item.conversationId)
            Message: \(snippet)
            """,
            "text": [
                "format": [
                    "type": "json_schema",
                    "name": "project_match",
                    "schema": schema,
                    "strict": true,
                ],
            ],
        ]
        let bases = grokBases()
        for base in bases {
            guard let url = URL(string: "\(base)/responses") else { continue }
            do {
                let json = try await ChannelHTTP.postJSON(url: url, token: key, body: body)
                guard let dict = ChannelHTTP.dictionary(json) else { continue }
                if let parsed = parse(dict, projects: projects) {
                    return parsed
                }
            } catch {
                continue
            }
        }
        return nil
    }

    static func ping(key: String) async -> String {
        let bases = grokBases()
        for base in bases {
            guard let url = URL(string: "\(base)/models") else { continue }
            do {
                _ = try await ChannelHTTP.getJSON(url: url, token: key)
                return "Grok API key works at \(base)."
            } catch {
                continue
            }
        }
        return "Grok did not accept this key at api.grok.com or api.x.ai."
    }

    private static func grokBases() -> [String] {
        let preferred = ChannelSecrets.grokBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var bases = [preferred]
        for extra in ["https://api.grok.com/v1", "https://api.x.ai/v1"] where !bases.contains(extra) {
            bases.append(extra)
        }
        return bases
    }

    private static func parse(_ json: [String: Any], projects: [TrackedProject]) -> GrokMatch? {
        let text = extractText(json)
        guard let payload = text.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: payload) as? [String: Any]
        else { return nil }
        let confidence = (parsed["confidence"] as? Double) ?? (parsed["confidence"] as? NSNumber)?.doubleValue ?? 0
        let ids = (parsed["projectIds"] as? [String]) ?? []
        let known = Set(projects.map(\.id))
        return GrokMatch(
            projectIds: ids.filter { known.contains($0) },
            confidence: confidence,
            reason: (parsed["reason"] as? String) ?? "",
            taskTitles: (parsed["taskTitles"] as? [String]) ?? []
        )
    }

    private static func extractText(_ json: [String: Any]) -> String {
        if let output = json["output"] as? [[String: Any]] {
            for item in output {
                if let content = item["content"] as? [[String: Any]] {
                    for part in content {
                        if let text = part["text"] as? String { return text }
                    }
                }
            }
        }
        if let text = json["output_text"] as? String { return text }
        return ""
    }
}
