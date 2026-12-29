import Foundation

actor ChannelPipeline {
    static let shared = ChannelPipeline()

    private let store = HarborStore()
    private(set) var lastNotes: [String] = []
    private var slackNames: [String: String] = [:]

    func cachedItems() -> [ChannelItem] {
        store.items()
    }

    func loadMatchedItems(projects: [TrackedProject]) async -> [ChannelItem] {
        var notes: [String] = []
        var ingested: [ChannelItem] = []
        // Without a store, everything would be fetched and classified again and then dropped.
        guard store.isOpen else { return [] }

        let stored = store.items()

        let mail = AppleMailIngestor.ingest(
            afterRow: store.cursor("mail.row").map { Int64($0) },
            modifiedSince: store.cursor("mail.scan").map { Date(timeIntervalSince1970: $0) }
        )
        ingested.append(contentsOf: mail.items)
        if !AppleMailIngestor.access().readable {
            notes.append(AppleMailIngestor.access().detail)
        }

        let gmail = await GmailIngestor.ingest()
        ingested.append(contentsOf: gmail.items)
        if let note = gmail.note { notes.append("Gmail: \(note)") }

        let slack = await SlackIngestor.ingest(since: newestSlackDates(in: stored))
        ingested.append(contentsOf: slack.items)
        if let note = slack.note { notes.append("Slack: \(note)") }

        let teams = await TeamsIngestor.ingest()
        ingested.append(contentsOf: teams.items)
        if let note = teams.note { notes.append(note) }

        // Only items not seen before are matched in full and stored.
        let known = Set(stored.map(\.id))
        let grokKey = ChannelSecrets.token(ChannelSecrets.grok)
        for var item in dedupe(ingested) where !known.contains(item.id) {
            let deterministic = ProjectMatcher.deterministic(item, projects: projects, store: store)
            item.projectIds = deterministic
            if let grokKey, shouldAskGrok(deterministic: deterministic),
               let grok = await GrokClassifier.classify(item: item, projects: projects, key: grokKey),
               grok.confidence >= 0.75,
               !grok.projectIds.isEmpty {
                item.projectIds = grok.projectIds
            }
            store.upsert(item)
        }
        // Saved only now, so an interrupted run reads the same mail again.
        if let row = mail.row { store.setCursor("mail.row", to: Double(row)) }
        if let scan = mail.scan { store.setCursor("mail.scan", to: scan.timeIntervalSince1970) }

        store.removeDuplicateSlackItems()
        await nameSlackUsers()

        // A repo added later, or pull requests loaded since, can place an item
        // that has no project. This stays local and never calls Grok.
        let projectIds = Set(projects.map(\.id))
        for var item in store.items() where projectIds.isDisjoint(with: item.projectIds) {
            let found = ProjectMatcher.deterministic(item, projects: projects, store: store)
            guard !found.isEmpty, found != item.projectIds else { continue }
            item.projectIds = found
            store.upsert(item)
        }

        lastNotes = notes
        return store.items()
    }

    /// Swaps stored Slack user ids for names. A failed lookup is retried next refresh.
    private func nameSlackUsers() async {
        let id = /[UW][A-Z0-9]{4,}/
        let mention = /<@([UW][A-Z0-9]{4,})>/
        for var item in store.items() where item.source == .slack {
            var wanted = Set(item.bodyText.matches(of: mention).map { String($0.1) })
            for field in [item.author, item.title] where field.wholeMatch(of: id) != nil {
                wanted.insert(field)
            }
            var changed = false
            for userId in wanted {
                let key = "\(item.accountId)/\(userId)"
                if slackNames[key] == nil {
                    slackNames[key] = await SlackIngestor.userName(userId, teamId: item.accountId)
                }
                guard let name = slackNames[key] else { continue }
                if item.author == userId { item.author = name }
                if item.title == userId { item.title = name }
                item.bodyText = item.bodyText.replacingOccurrences(of: "<@\(userId)>", with: "<@\(userId)|\(name)>")
                changed = true
            }
            if changed { store.upsert(item) }
        }
    }

    func dismiss(_ item: ChannelItem) {
        store.dismiss(itemId: item.id)
    }

    func restoreDismissed() {
        store.restoreDismissed()
    }

    private func newestSlackDates(in items: [ChannelItem]) -> [String: Date] {
        var newest: [String: Date] = [:]
        for item in items where item.source == .slack {
            let key = "\(item.accountId)/\(item.conversationId)"
            newest[key] = max(newest[key] ?? .distantPast, item.receivedAt)
        }
        return newest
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
