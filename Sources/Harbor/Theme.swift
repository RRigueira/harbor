import AppKit
import SwiftUI

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum Palette {
    static let desk = Color(light: 0xF6F4F9, dark: 0x0E0E0E)
    static let panel = Color(light: 0xFFFFFF, dark: 0x121212)
    static let surface = Color(light: 0xFFFFFF, dark: 0x1A1A1A)
    static let inset = Color(light: 0xF0EDF4, dark: 0x2A2A2A)
    static let ink = Color(light: 0x1C1C1E, dark: 0xF5F5F7)
    static let mute = Color(nsColor: .secondaryLabelColor)
    static let filament = Color(light: 0x6B2FA0, dark: 0x8B4FD9)
    static let filamentOn = Color.white
    static let circuit = Color(light: 0x6B2FA0, dark: 0xB794F6)
    static let selection = Color(light: 0xF1E8F9, dark: 0x2E2440)
    static let line = Color(light: 0xE8E4EE, dark: 0x262626)
    static let hero = Color(light: 0x4B2A8A, dark: 0x3B2A6E)
    static let okGreenInk = Color(light: 0x1E7B34, dark: 0x4ADE6B)
    static let beadOff = Color(light: 0xC7C7CC, dark: 0x636366)
    static let danger = Color(hex: 0xFF3B30)
    static let badge = Color(hex: 0xE8456B)
    // The sidebar stays dark in both appearances.
    static let rail1 = Color(light: 0x3B1454, dark: 0x1D0A2B)
    static let railInk = Color(hex: 0xE9DCF2)
    static let railMute = Color(hex: 0xB79FC9)
    static let railPick = Color(hex: 0x1E7FB8)
    static let cardRadius: CGFloat = 14
    static let workspaceRadius: CGFloat = 10
    static let fieldRadius: CGFloat = 10
    static let rowRadius: CGFloat = 8
    static let sidebarWidth: CGFloat = 210
    static let railWidth: CGFloat = 304
}

/// Each project has its own colour, so it is clear which one is open.
struct ProjectTint: Equatable {
    var color: Color
    /// Text and symbols drawn on the colour.
    var on = Color(hex: 0x1C1420)

    static let all: [ProjectTint] = [0xFF7A59, 0x9D8CFF, 0x2EC4A0, 0xFFB443, 0xF573AC, 0x4FB8F2, 0xA3D65C, 0xF26D72]
        .map { ProjectTint(color: Color(hex: $0)) }
    static let neutral = all[1]

    static func at(_ index: Int?) -> ProjectTint {
        index.map { all[$0 % all.count] } ?? neutral
    }
}

extension EnvironmentValues {
    @Entry var projectTint = ProjectTint.neutral
}

struct ProjectSquare: View {
    var name: String
    var tint: ProjectTint
    var size: CGFloat

    var body: some View {
        Text(name.prefix(1).uppercased())
            .font(.system(size: size * 0.52, weight: .bold, design: .default))
            .foregroundStyle(tint.on)
            .frame(width: size, height: size)
            .background(tint.color, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension Font {
    static func relayUI(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    static func relayDisplay(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight)
    }

    static func relayMono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func relayStamp() -> Font {
        .relayUI(11, weight: .semibold)
    }
}

extension View {
    /// A card that groups one kind of thing on a page.
    func sectionCard() -> some View {
        padding(.horizontal, 6)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelCard()
    }

    func panelCard() -> some View {
        background(Palette.surface, in: RoundedRectangle(cornerRadius: Palette.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Palette.cardRadius, style: .continuous)
                    .strokeBorder(Palette.line, lineWidth: 1)
            )
    }

    /// A soft filled field, in place of the system bezel.
    func softField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Palette.inset, in: RoundedRectangle(cornerRadius: Palette.fieldRadius, style: .continuous))
    }
}

/// The hero banner at the top of a popup.
struct SheetHeader: View {
    var title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.relayDisplay(24, weight: .heavy))
                .foregroundStyle(.white)
            if let subtitle {
                Text(subtitle)
                    .font(.relayUI(13))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Palette.hero)
    }
}

struct StampButton: ButtonStyle {
    enum Kind { case accent, ghost, tiny, block }
    var kind: Kind
    var selected: Bool = false
    var expands: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(kind == .tiny ? .relayUI(12, weight: .medium) : .relayUI(13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, kind == .tiny ? 10 : 14)
            .padding(.vertical, kind == .block ? 10 : (kind == .tiny ? 5 : 7))
            .frame(maxWidth: (kind == .block || expands) ? .infinity : nil)
            .foregroundStyle(foreground)
            .background(background(pressed: configuration.isPressed), in: Capsule())
            .overlay {
                if kind == .ghost && !selected {
                    Capsule().strokeBorder(Palette.line, lineWidth: 1)
                }
            }
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Capsule())
    }

    private var filled: Bool {
        kind == .accent || kind == .block || selected
    }

    private var foreground: Color {
        if filled { return Palette.filamentOn }
        return kind == .tiny ? Palette.mute : Palette.ink
    }

    private func background(pressed: Bool) -> Color {
        if filled { return Palette.filament.opacity(pressed ? 0.85 : 1) }
        return kind == .tiny ? .clear : Palette.panel
    }
}

struct ChannelTab: View {
    var title: String
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.relayUI(13, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Palette.filamentOn : Palette.ink.opacity(0.8))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(selected ? Palette.filament : Palette.inset, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ListAction: ButtonStyle {
    var accent: Bool = false
    var expands: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        ListActionLabel(configuration: configuration, accent: accent, expands: expands)
    }

    private struct ListActionLabel: View {
        let configuration: Configuration
        let accent: Bool
        let expands: Bool
            @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.relayUI(12, weight: accent ? .bold : .medium))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .frame(maxWidth: expands ? .infinity : nil)
                .foregroundStyle(accent ? Palette.filamentOn : Palette.ink)
                .background(accent ? Palette.filament : Palette.ink.opacity(0.08), in: Capsule())
                .opacity(configuration.isPressed ? 0.75 : (isEnabled ? 1 : 0.45))
                .contentShape(Capsule())
        }
    }
}

struct HeaderAction: View {
    var title: String
    var accent: Bool = false
    var action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(StampButton(kind: accent ? .accent : .ghost))
            .fixedSize()
    }
}

struct AppearanceMenu: View {
    @Binding var appearance: AppearanceChoice

    var body: some View {
        Menu {
            ForEach(AppearanceChoice.allCases) { choice in
                Button(choice.label) { appearance = choice }
            }
        } label: {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.mute)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Appearance")
    }
}

struct WorkspaceCard<Content: View>: View {
    var title: String
    var subtitle: String? = nil
    var symbol: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.mute)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.relayUI(13, weight: .medium))
                        .foregroundStyle(Palette.ink)
                    if let subtitle {
                        Text(subtitle)
                            .font(.relayUI(12))
                            .foregroundStyle(Palette.mute)
                    }
                }
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: Palette.workspaceRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Palette.workspaceRadius, style: .continuous)
                .strokeBorder(Palette.line, lineWidth: 1)
        )
    }
}

struct HelperText: View {
    var text: String

    var body: some View {
        Text(Self.attributed(text))
            .font(.relayUI(12))
            .foregroundStyle(Palette.ink)
            .tint(Palette.filament)
    }

    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard let regex = try? NSRegularExpression(pattern: #"https?://[^\s]+"#) else { return result }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for match in matches {
            var raw = ns.substring(with: match.range)
            while let last = raw.last, ".,);:]".contains(last) {
                raw.removeLast()
            }
            let encoded = raw
                .replacingOccurrences(of: "{", with: "%7B")
                .replacingOccurrences(of: "}", with: "%7D")
            guard !raw.isEmpty,
                  let url = URL(string: raw) ?? URL(string: encoded),
                  let stringRange = Range(NSRange(location: match.range.location, length: (raw as NSString).length), in: text),
                  let attributedRange = Range(stringRange, in: result)
            else { continue }
            result[attributedRange].link = url
            result[attributedRange].underlineStyle = .single
            result[attributedRange].foregroundColor = Palette.filament
        }
        return result
    }
}

struct StatusBead: View {
    var live: Bool

    var body: some View {
        Circle()
            .fill(live ? Palette.okGreenInk : Palette.beadOff)
            .frame(width: 8, height: 8)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

/// A button that shows progress while its connection is being tried.
struct ConnectButton: View {
    private let title: String
    private let action: () async -> Void
    @State private var isConnecting = false

    init(_ title: String, action: @escaping () async -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button {
            guard !isConnecting else { return }
            isConnecting = true
            Task {
                await action()
                isConnecting = false
            }
        } label: {
            HStack(spacing: 6) {
                if isConnecting {
                    ProgressView()
                        .controlSize(.mini)
                }
                Text(isConnecting ? "Connecting…" : title)
            }
        }
    }
}
