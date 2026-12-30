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

        let slack = await SlackIngestor.ingest(since: slackAPIDates())
        ingested.append(contentsOf: slack.items)
        if let note = slack.note { notes.append("Slack: \(note)") }

        // Linked channels are also read from the Slack app's cache, which needs no token.
        let linked = store.linkedSlackChannels()
        ingested.append(contentsOf: SlackDesktopCache.messages(in: linked))

        let teams = await TeamsIngestor.ingest()
        ingested.append(contentsOf: teams.items)
        if let note = teams.note { notes.append(note) }

        // Only items not seen before are matched in full and stored.
        let known = Set(stored.map(\.id))
        let grokKey = ChannelSecrets.token(ChannelSecrets.grok)
        // A linked channel already says which project it is for, so Grok is not asked.
        let filed = Set(linked.map { "\($0.teamId)/\($0.channelId)" })
        for var item in dedupe(ingested) where !known.contains(item.id) {
            let deterministic = ProjectMatcher.deterministic(item, projects: projects, store: store)
            item.projectIds = deterministic
            let isFiled = item.source == .slack && filed.contains("\(item.accountId)/\(item.conversationId)")
            if let grokKey, !isFiled, shouldAskGrok(deterministic: deterministic) {
                if let grok = await GrokClassifier.classify(item: item, projects: projects, key: grokKey) {
                    if grok.confidence >= 0.75, !grok.projectIds.isEmpty {
                        item.projectIds = grok.projectIds
                    }
                } else {
                    store.setGrokPending(true, itemId: item.id)
                }
            }
            store.upsert(item)
        }
        // Saved only now, so an interrupted run reads the same mail again.
        if let row = mail.row { store.setCursor("mail.row", to: Double(row)) }
        if let scan = mail.scan { store.setCursor("mail.scan", to: scan.timeIntervalSince1970) }
        saveSlackAPIDates(slack.items)

        syncSpark()
        store.removeDuplicateSlackItems()
        await nameSlackUsers()

        if let grokKey {
            await retryGrok(projects: projects, key: grokKey)
        }

        // A repo added later, or pull requests loaded since, can place an item
        // that has no project. This stays local and never calls Grok.
        let projectIds = Set(projects.map(\.id))
        // Spark mail is filed by the project rules, not by repo.
        for var item in store.items() where !item.id.hasPrefix(SparkMail.itemPrefix) && projectIds.isDisjoint(with: item.projectIds) {
            let found = ProjectMatcher.deterministic(item, projects: projects, store: store)
            guard !found.isEmpty, found != item.projectIds else { continue }
            item.projectIds = found
            store.upsert(item)
        }

        lastNotes = notes
        return store.items()
    }

    /// Makes the stored Spark mail match what the rules find now.
    func syncSpark() {
        guard store.isOpen, let found = SparkMail.messages(rules: store.mailRules()) else { return }
        var stored: [String: ChannelItem] = [:]
        for item in store.items() where item.id.hasPrefix(SparkMail.itemPrefix) {
            stored[item.id] = item
        }
        for item in found where stored[item.id]?.projectIds != item.projectIds
            || stored[item.id]?.bodyText != item.bodyText || stored[item.id]?.author != item.author {
            store.upsert(item)
        }
        for id in Set(stored.keys).subtracting(found.map(\.id)) {
            store.deleteItem(id: id)
        }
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
            if changed { store.updateText(of: item) }
        }
    }

    func dismiss(_ item: ChannelItem) {
        store.dismiss(itemId: item.id)
    }

    func restoreDismissed() {
        store.restoreDismissed()
    }

    /// Asks again about items Grok did not answer for. Stops at the first failure.
    private func retryGrok(projects: [TrackedProject], key: String) async {
        let pending = store.grokPendingIds()
        guard !pending.isEmpty else { return }
        for item in store.items().filter({ pending.contains($0.id) && !$0.dismissed }).prefix(20) {
            guard let grok = await GrokClassifier.classify(item: item, projects: projects, key: key) else { return }
            // It may have been assigned by hand while Grok was answering.
            guard store.grokPendingIds().contains(item.id) else { continue }
            if grok.confidence >= 0.75, !grok.projectIds.isEmpty,
               var current = store.items().first(where: { $0.id == item.id }) {
                current.projectIds = grok.projectIds
                store.upsert(current)
            }
            store.setGrokPending(false, itemId: item.id)
        }
    }

    /// The newest message the Slack API has given per "team/channel". Messages
    /// read from the desktop cache do not count: the cache holds only part of
    /// the history, so what is older than them still has to be fetched.
    private func slackAPIDates() -> [String: Date] {
        store.cursors(prefix: Self.slackCursor).mapValues { Date(timeIntervalSince1970: $0) }
    }

    private func saveSlackAPIDates(_ items: [ChannelItem]) {
        var newest = slackAPIDates()
        for item in items {
            let key = "\(item.accountId)/\(item.conversationId)"
            guard item.receivedAt > newest[key] ?? .distantPast else { continue }
            newest[key] = item.receivedAt
            store.setCursor(Self.slackCursor + key, to: item.receivedAt.timeIntervalSince1970)
        }
    }

    private static let slackCursor = "slack.api/"

    func assign(_ item: ChannelItem, to projectIds: [String], alwaysMap: Bool) {
        store.setGrokPending(false, itemId: item.id)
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
