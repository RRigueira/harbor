import Foundation

enum MiroConnector {
    static func connect(token: String) async -> (team: MiroTeam?, failure: String?) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (nil, "Paste a Miro OAuth token. Harbor does not invent tokens.")
        }
        do {
            guard let url = URL(string: "https://api.miro.com/v1/oauth-token") else {
                throw ChannelHTTPError.badURL
            }
            let json = try await WorkServiceHTTP.getJSON(url: url, headers: WorkServiceHTTP.bearerHeaders(trimmed))
            let context = ChannelHTTP.dictionary(json) ?? [:]
            let team = team(from: context)
            guard !team.teamId.isEmpty else {
                return (nil, "Miro did not return a team id for this token.")
            }
            return (team, nil)
        } catch {
            return (nil, WorkServiceHTTP.explain(error, service: "Miro"))
        }
    }

    private static func team(from context: [String: Any]) -> MiroTeam {
        let teamObject = context["team"] as? [String: Any]
        let userObject = context["user"] as? [String: Any]
        let teamId = (teamObject?["id"] as? String)
            ?? (context["team_id"] as? String)
            ?? ""
        let name = (teamObject?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? teamId
        let userName = (userObject?["name"] as? String)
            ?? (context["user_id"] as? String)
            ?? ""
        return MiroTeam(teamId: teamId, name: name, userName: userName)
    }
}
