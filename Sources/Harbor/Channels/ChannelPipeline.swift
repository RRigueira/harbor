import Foundation

actor ChannelPipeline {
    static let shared = ChannelPipeline()

    private let store = HarborStore()
    private(set) var lastNotes: [String] = []

    func cachedItems() -> [ChannelItem] {
        store.items()
    }

    func loadMatchedItems(projects: [TrackedProject]) async -> [ChannelItem] {
        var notes: [String] = []
        var ingested: [ChannelItem] = []

        ingested.append(contentsOf: AppleMailIngestor.ingest())
        if !AppleMailIngestor.access().readable {
            notes.append(AppleMailIngestor.access().detail)
        }

        let gmail = await GmailIngestor.ingest()
        ingested.append(contentsOf: gmail.items)
        if let note = gmail.note { notes.append("Gmail: \(note)") }

        let slack = await SlackIngestor.ingest()
        ingested.append(contentsOf: slack.items)
        if let note = slack.note { notes.append("Slack: \(note)") }

        let teams = await TeamsIngestor.ingest()
        ingested.append(contentsOf: teams.items)
        if let note = teams.note { notes.append(note) }

        let merged = dedupe(ingested + store.items())
        var matched: [ChannelItem] = []
        let grokKey = ChannelSecrets.token(ChannelSecrets.grok)

        for var item in merged {
            let deterministic = ProjectMatcher.deterministic(item, projects: projects, store: store)
            if let grokKey, shouldAskGrok(deterministic: deterministic) {
                if let grok = await GrokClassifier.classify(item: item, projects: projects, key: grokKey),
                   grok.confidence >= 0.75,
                   !grok.projectIds.isEmpty {
                    item.projectIds = grok.projectIds
                } else {
                    item.projectIds = deterministic
                }
            } else {
                item.projectIds = deterministic
            }
            store.upsert(item)
            matched.append(item)
        }

        lastNotes = notes
        return matched.sorted { $0.receivedAt > $1.receivedAt }
    }

    func assign(_ item: ChannelItem, to projectIds: [String], alwaysMap: Bool) {
        var next = item
        next.projectIds = projectIds
        store.upsert(next)
        if alwaysMap {
            store.map(key: ProjectMatcher.mapKey(for: item), projectId: projectIds.joined(separator: ","))
            if let sender = ProjectMatcher.senderKey(for: item) {
                store.map(key: sender, projectId: projectIds.joined(separator: ","))
            }
        }
    }

    private func shouldAskGrok(deterministic: [String]) -> Bool {
        if ChannelSecrets.grokSendAll { return true }
        return deterministic.isEmpty || deterministic.count > 1
    }

    private func dedupe(_ items: [ChannelItem]) -> [ChannelItem] {
        var seen = Set<String>()
        var result: [ChannelItem] = []
        for item in items.sorted(by: { $0.receivedAt > $1.receivedAt }) {
            if seen.contains(item.id) { continue }
            seen.insert(item.id)
            result.append(item)
        }
        return result
    }
}
