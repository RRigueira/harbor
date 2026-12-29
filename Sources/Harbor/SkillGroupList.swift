import SwiftUI

/// Skills under one collapsible heading per repo or tool, with a filter.
struct SkillGroupList<Entry: Identifiable, Row: View>: View {
    let entries: [Entry]
    let skill: (Entry) -> AISkill
    @ViewBuilder let row: (Entry) -> Row

    @State private var filter = ""
    @State private var open: Set<String> = []

    private var groups: [(name: String, entries: [Entry])] {
        let wanted = filter.trimmingCharacters(in: .whitespaces)
        let shown = entries.filter { wanted.isEmpty || skill($0).name.localizedCaseInsensitiveContains(wanted) }
        let grouped = Dictionary(grouping: shown) { entry in
            skill(entry).scope == "repo" ? "In this repo" : skill(entry).tool.label
        }
        return grouped
            .map { (name: $0.key, entries: $0.value) }
            .sorted { lhs, rhs in
                if (lhs.name == "In this repo") != (rhs.name == "In this repo") { return lhs.name == "In this repo" }
                return lhs.name < rhs.name
            }
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            if !entries.isEmpty {
                TextField("Filter skills", text: $filter)
                    .textFieldStyle(.plain)
                    .font(.relayUI(12))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Palette.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(.horizontal, 8)
            }
            ForEach(groups, id: \.name) { group in
                let expanded = !filter.isEmpty || open.contains(group.name)
                Button {
                    open.formSymmetricDifference([group.name])
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 10)
                        Text(group.name)
                            .font(.relayUI(12, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Text("\(group.entries.count)")
                            .font(.relayUI(11))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Palette.mute)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if expanded {
                    ForEach(group.entries) { row($0) }
                }
            }
        }
    }
}
