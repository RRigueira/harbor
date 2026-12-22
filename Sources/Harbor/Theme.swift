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
    static let desk = Color(light: 0xFFFFFF, dark: 0x0A0A0A)
    static let panel = Color(light: 0xFFFFFF, dark: 0x111111)
    static let inset = Color(light: 0xF0F0F0, dark: 0x1A1A1A)
    static let rail = Color(light: 0x000000, dark: 0xFFFFFF)
    static let railFace = Color(hex: 0x111111)
    static let ink = Color(light: 0x000000, dark: 0xF5F5F5)
    static let mute = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.55)
    static let filament = Color(hex: 0x418ACA)
    static let filamentOn = Color(light: 0xFFFFFF, dark: 0x0A0A0A)
    static let circuit = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.38)
    static let beadOff = Color(light: 0x000000, dark: 0xFFFFFF).opacity(0.28)
    static let slip = Color(light: 0xF7F7F7, dark: 0x161616)
    static let danger = Color(hex: 0xA86060)
    static let okChip = Color(light: 0xE8F0EA, dark: 0x1A2A1E)
    static let okInk = Color(hex: 0x3A845C)
    static let badChip = Color(light: 0xF3E8E8, dark: 0x2A1E1E)
    static let line = Color(light: 0xE8E8E8, dark: 0x2A2A2A)
    static let band = Color(hex: 0x0A0A0A)
    static let sidebar = Color(hex: 0x1A1D21)
    static let cardRadius: CGFloat = 18
    static let workspaceRadius: CGFloat = 22
    static let rowRadius: CGFloat = 8
    static let sidebarWidth: CGFloat = 248
    static let headerHeight: CGFloat = 49
    static let railWidth: CGFloat = 304
}

extension Font {
    static func relayUI(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    static func relayDisplay(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    static func relayMono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func relayStamp() -> Font {
        .relayUI(11, weight: .medium)
    }
}

extension View {
    func panelCard() -> some View {
        background(Palette.panel, in: RoundedRectangle(cornerRadius: Palette.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Palette.cardRadius, style: .continuous)
                    .strokeBorder(Palette.line, lineWidth: 1)
            )
    }
}

struct StampButton: ButtonStyle {
    enum Kind { case accent, ghost, tiny, block }
    var kind: Kind
    var selected: Bool = false
    var expands: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(kind == .tiny ? .relayStamp() : .relayUI(13, weight: .medium))
            .textCase(kind == .tiny ? .uppercase : nil)
            .tracking(kind == .tiny ? 1.4 : 0)
            .lineLimit(1)
            .padding(.horizontal, kind == .tiny ? 10 : 16)
            .padding(.vertical, kind == .block ? 13 : (kind == .tiny ? 6 : 9))
            .frame(maxWidth: (kind == .block || expands) ? .infinity : nil)
            .foregroundStyle(foreground)
            .background(background(pressed: configuration.isPressed))
            .overlay {
                if kind != .tiny {
                    Capsule().stroke(stroke, lineWidth: 1)
                }
            }
            .clipShape(Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .focusable(false)
            .focusEffectDisabled()
    }

    private var filled: Bool {
        kind == .accent || kind == .block || selected
    }

    private var foreground: Color {
        if kind == .tiny && !selected { return Palette.mute }
        return filled ? Palette.filamentOn : Palette.ink.opacity(kind == .ghost ? 0.62 : 1)
    }

    private func background(pressed: Bool) -> Color {
        if filled {
            return Palette.ink.opacity(pressed ? 0.82 : 0.92)
        }
        if kind == .tiny {
            return .clear
        }
        return Palette.panel
    }

    private var stroke: Color {
        if filled { return Palette.ink.opacity(0.92) }
        return Palette.ink.opacity(kind == .ghost ? 0.14 : 0.08)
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
        .help("Appearance")
        .focusEffectDisabled()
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

struct StatusBead: View {
    var live: Bool

    var body: some View {
        Circle()
            .fill(live ? Palette.filament : Palette.beadOff)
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
