import AppKit
import NextMeetingCore
import SwiftUI

/// The app's one design system: the colors, type, corners and controls that
/// the panel and every window share. Every text color passes 4.5:1 on
/// surface, group, control and the two tints, in light and dark, and white
/// text passes 4.5:1 on accent and danger.
enum Theme {
    static let surface = color(light: 0xFFFFFF, dark: 0x1F1F22)
    static let group = color(light: 0xF5F5F7, dark: 0x28282B)
    static let control = color(light: 0xFFFFFF, dark: 0x2E2E32)
    static let line = color(light: 0xDCDCE0, dark: 0x3A3A3E)

    static let text = color(light: 0x1D1D1F, dark: 0xF2F2F7)
    static let text2 = color(light: 0x6B6B70, dark: 0x98989D)

    static let accent = color(light: 0x0A64D6, dark: 0x1E6CE0)
    static let accentText = color(light: 0x0A5BC4, dark: 0x6AA8FF)
    static let accentTint = color(light: 0xEEF4FC, dark: 0x1B2A40)
    /// The line between the two parts of a split button.
    static let onAccentLine = Color.white.opacity(0.35)
    static let danger = color(light: 0xD7262F, dark: 0xD7262F)
    static let dangerText = color(light: 0xA31414, dark: 0xFF8F8A)
    static let dangerTint = color(light: 0xFDF1F1, dark: 0x3A2224)
    static let success = color(light: 0x1A7F37, dark: 0x32D74B)
    static let warning = color(light: 0x994D00, dark: 0xFF9E0A)

    /// Each radius is smaller than the one of the shape around it, so the
    /// corners nest. The panel and windows use the system's 16.
    enum Radius {
        static let surface: CGFloat = 8
        static let control: CGFloat = 6
        static let chip: CGFloat = 4
    }

    enum Font {
        static let windowTitle = SwiftUI.Font.system(size: 22, weight: .semibold)
        static let panelTitle = SwiftUI.Font.system(size: 17, weight: .semibold)
        static let cardTitle = SwiftUI.Font.system(size: 15, weight: .semibold)
        static let heading = SwiftUI.Font.system(size: 13, weight: .semibold)
        static let body = SwiftUI.Font.system(size: 13)
        static let detail = SwiftUI.Font.system(size: 12)
        static let small = SwiftUI.Font.system(size: 11, weight: .medium)
    }

    static let controlHeight: CGFloat = 30
    /// Borders and separators: one pixel on a Retina screen.
    static let hairline: CGFloat = 0.5

    static func color(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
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

extension MeetingStatus {
    /// The color of the status word.
    var color: Color {
        switch self {
        case .recording, .failed: Theme.dangerText
        case .transcribing: Theme.text2
        case .needsPeople: Theme.warning
        case .ready: Theme.accentText
        case .notesDone: Theme.success
        }
    }
}

/// The one button: 30 high, 6 corners, 13 semibold. Primary is blue,
/// secondary is outlined, and destructive (Stop) is red.
struct ThemeButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }

    let kind: Kind
    let fillsWidth: Bool
    /// A part of a split button: the split button draws the fill.
    let isSegment: Bool

    init(_ kind: Kind, fillsWidth: Bool = false, isSegment: Bool = false) {
        self.kind = kind
        self.fillsWidth = fillsWidth
        self.isSegment = isSegment
    }

    func makeBody(configuration: Configuration) -> some View {
        ThemeButton(
            kind: kind, fillsWidth: fillsWidth, isSegment: isSegment, isPressed: configuration.isPressed, label: configuration.label
        )
    }

    private struct ThemeButton<Label: View>: View {
        let kind: Kind
        let fillsWidth: Bool
        let isSegment: Bool
        let isPressed: Bool
        let label: Label
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            label
                .font(.system(size: 13, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .foregroundStyle(foreground)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(height: Theme.controlHeight)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(isSegment ? .clear : background))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.control)
                        .strokeBorder(kind == .secondary && !isSegment ? Theme.line : .clear, lineWidth: Theme.hairline)
                )
                .opacity(isPressed ? 0.75 : 1)
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
        }

        private var foreground: Color {
            guard isEnabled else { return Theme.text2 }
            return kind == .secondary ? Theme.text : .white
        }

        private var background: Color {
            guard isEnabled else { return kind == .secondary ? .clear : Theme.group }
            switch kind {
            case .primary: return Theme.accent
            case .secondary: return Theme.control
            case .destructive: return Theme.danger
            }
        }
    }
}

/// A primary button with an arrow beside it: the main part runs `action`,
/// and the arrow opens a menu of the other choices.
struct ThemeSplitButton<MenuItems: View>: View {
    let title: String
    let systemImage: String
    /// The arrow's name for its tooltip and VoiceOver.
    let arrowLabel: String
    var shortcut: KeyboardShortcut?
    let action: () -> Void
    @ViewBuilder let menu: () -> MenuItems
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                Label(title, systemImage: systemImage)
            }
            .buttonStyle(ThemeButtonStyle(.primary, fillsWidth: true, isSegment: true))
            .keyboardShortcut(shortcut)
            Rectangle()
                .fill(Theme.onAccentLine)
                .frame(width: Theme.hairline, height: 16)
            Menu(content: menu) {
                Image(systemName: "chevron.down")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(ThemeButtonStyle(.primary, isSegment: true))
            .fixedSize()
            .help(arrowLabel)
            .accessibilityLabel(arrowLabel)
        }
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(isEnabled ? Theme.accent : Theme.group))
    }
}

/// An icon-only button: 28 square, 6 corners, a fill on hover. Give it a
/// `.help` and an accessibility label, since the icon alone has no name.
struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IconButton(isPressed: configuration.isPressed, label: configuration.label)
    }

    private struct IconButton<Label: View>: View {
        let isPressed: Bool
        let label: Label
        @State private var hovering = false

        var body: some View {
            label
                .font(.system(size: 14))
                .foregroundStyle(Theme.text2)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.control)
                        .fill(hovering || isPressed ? Theme.text.opacity(0.07) : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                .onHover { hovering = $0 }
        }
    }
}

/// A name in a small box, with an optional color dot.
struct NameChip: View {
    let name: String
    var dot: Color?

    var body: some View {
        HStack(spacing: 5) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(name).font(.system(size: 11)).foregroundStyle(Theme.text).lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.chip).fill(Theme.control))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip).strokeBorder(Theme.line, lineWidth: Theme.hairline))
    }
}

/// A one-pixel line between areas.
struct ThemeSeparator: View {
    var body: some View {
        Rectangle().fill(Theme.line).frame(height: Theme.hairline)
    }
}

/// A switch between views, such as Notes and Transcript: 26-high segments
/// with 6 corners inside a group with 8 corners.
struct ThemeSegmented<Value: Hashable>: View {
    struct Option {
        let label: String
        let value: Value
    }

    @Binding var selection: Value
    let options: [Option]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    // Sized at semibold, so the switch keeps its width
                    // when the selection moves.
                    Text(option.label)
                        .font(.system(size: 13, weight: .semibold))
                        .hidden()
                        .overlay {
                            Text(option.label)
                                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Theme.text : Theme.text2)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.control)
                                .fill(selected ? Theme.control : .clear)
                                .shadow(color: .black.opacity(selected ? 0.12 : 0), radius: 1, y: 0.5)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.surface).fill(Theme.group))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.surface).strokeBorder(Theme.line, lineWidth: Theme.hairline))
    }
}

extension View {
    /// A card: 12 inside, 8 corners, on the given fill.
    func themeCard(_ fill: Color) -> some View {
        padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.surface).fill(fill))
    }
}
