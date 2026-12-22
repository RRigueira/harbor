import Foundation

enum ProjectMatcher {
    /// Explicit maps, then deterministic repo signals. Grok runs later for leftovers.
    static func deterministic(_ item: ChannelItem, projects: [TrackedProject], store: HarborStore) -> [String] {
        if let mapped = explicitMap(item, store: store) {
            return mapped
        }
        let haystack = "\(item.title)\n\(item.bodyText)\n\(item.permalink ?? "")\n\(item.author)"
        var hits: [String] = []
        for project in projects {
            if matchesRepoSignals(haystack, project: project) {
                hits.append(project.id)
            }
        }
        hits.append(contentsOf: pullNumberHits(haystack, item: item, projects: projects, already: hits, store: store))
        if hits.isEmpty {
            hits.append(contentsOf: uniqueNameHits(haystack, projects: projects))
        }
        return Array(Set(hits)).sorted()
    }

    static func mapKey(for item: ChannelItem) -> String {
        "\(item.source.rawValue)::\(item.conversationId)"
    }

    static func senderKey(for item: ChannelItem) -> String? {
        guard item.source == .mail else { return nil }
        let address = extractAddress(item.author)
        guard !address.isEmpty else { return nil }
        return "mail::from::\(address)"
    }

    private static func explicitMap(_ item: ChannelItem, store: HarborStore) -> [String]? {
        var keys = [mapKey(for: item)]
        if let sender = senderKey(for: item) { keys.append(sender) }
        if item.source == .mail {
            let subject = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !subject.isEmpty {
                keys.append("mail::subject::\(subject.lowercased())")
            }
        }
        var ids: [String] = []
        for key in keys {
            if let mapped = store.mappedProject(for: key) {
                ids.append(contentsOf: mapped.split(separator: ",").map(String.init).filter { !$0.isEmpty })
            }
        }
        return ids.isEmpty ? nil : Array(Set(ids)).sorted()
    }

    private static func matchesRepoSignals(_ haystack: String, project: TrackedProject) -> Bool {
        let needles = [
            "https://\(project.hostname)/\(project.owner)/\(project.repo)",
            "http://\(project.hostname)/\(project.owner)/\(project.repo)",
            "\(project.hostname)/\(project.owner)/\(project.repo)",
            "git@\(project.hostname):\(project.owner)/\(project.repo)",
            "git@\(project.sshAlias ?? project.hostname):\(project.owner)/\(project.repo)",
            "\(project.owner)/\(project.repo)",
        ]
        if needles.contains(where: { haystack.localizedCaseInsensitiveContains($0) }) {
            return true
        }
        let escapedHost = NSRegularExpression.escapedPattern(for: project.hostname)
        let escapedOwner = NSRegularExpression.escapedPattern(for: project.owner)
        let escapedRepo = NSRegularExpression.escapedPattern(for: project.repo)
        let pattern = "https?://\(escapedHost)/\(escapedOwner)/\(escapedRepo)(?:\\.git)?(?:/(?:pull|issues|tree|commit|blob)/[^\\s]+)?"
        return haystack.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func pullNumberHits(
        _ haystack: String,
        item: ChannelItem,
        projects: [TrackedProject],
        already: [String],
        store: HarborStore
    ) -> [String] {
        let numbers = pullNumbers(in: haystack)
        guard !numbers.isEmpty else { return [] }
        if let mapped = store.mappedProject(for: mapKey(for: item)) {
            return mapped.split(separator: ",").map(String.init)
        }
        if already.count == 1 { return already }
        var hits: [String] = []
        for number in numbers {
            let owners = projects.filter { project in
                project.pullRequests.contains(where: { $0.number == number })
            }
            if owners.count == 1 {
                hits.append(owners[0].id)
            }
        }
        return hits
    }

    private static func uniqueNameHits(_ haystack: String, projects: [TrackedProject]) -> [String] {
        var hits: [String] = []
        let repoCounts = Dictionary(grouping: projects, by: { $0.repo.lowercased() })
        let titleCounts = Dictionary(grouping: projects, by: { $0.title.lowercased() })
        for project in projects {
            if repoCounts[project.repo.lowercased()]?.count == 1, wholeWord(project.repo, in: haystack) {
                hits.append(project.id)
                continue
            }
            if titleCounts[project.title.lowercased()]?.count == 1, wholeWord(project.title, in: haystack) {
                hits.append(project.id)
                continue
            }
            for checkout in project.checkouts {
                let folder = URL(fileURLWithPath: checkout.path).lastPathComponent
                let unique = projects.filter { candidate in
                    candidate.checkouts.contains { URL(fileURLWithPath: $0.path).lastPathComponent.caseInsensitiveCompare(folder) == .orderedSame }
                }
                if unique.count == 1, wholeWord(folder, in: haystack) {
                    hits.append(project.id)
                }
            }
        }
        return hits
    }

    private static func pullNumbers(in text: String) -> [Int] {
        guard let regex = try? NSRegularExpression(pattern: #"#(\d{1,6})\b"#) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let inner = Range(match.range(at: 1), in: text) else { return nil }
            return Int(text[inner])
        }
    }

    private static func wholeWord(_ word: String, in haystack: String) -> Bool {
        let pattern = "\\b\(NSRegularExpression.escapedPattern(for: word))\\b"
        return haystack.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func extractAddress(_ author: String) -> String {
        if let start = author.firstIndex(of: "<"), let end = author.firstIndex(of: ">"), start < end {
            return String(author[author.index(after: start)..<end]).trimmingCharacters(in: .whitespaces).lowercased()
        }
        if author.contains("@") {
            return author.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return ""
    }
}
