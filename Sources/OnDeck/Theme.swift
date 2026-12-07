import SwiftUI

/// Booth lighting: a dim blue-slate room, warm paper-white text, and cue lights
/// (amber = standing by, green = go, red = stop) as the only strong colors.
enum Theme {
    static let house = Color(hex: 0x161D27)      // window background
    static let deck = Color(hex: 0x1E2732)       // raised panels
    static let deckHigh = Color(hex: 0x26313E)   // hovered / selected rows, fields
    static let rail = Color(hex: 0x313E4E)       // hairlines and outlines
    static let chalk = Color(hex: 0xE8E4DA)      // primary text
    static let dim = Color(hex: 0x8B97A8)        // secondary text
    static let faint = Color(hex: 0x5B6778)      // tertiary text, dark lamps

    static let standby = Color(hex: 0xF0A63A)    // window live, cue armed
    static let go = Color(hex: 0x4FC48B)         // just fired, connected
    static let stop = Color(hex: 0xE5584F)       // failed, disconnected

    // Barlow for reading, Barlow Condensed for cue numbers and headings.
    static func body(_ size: CGFloat = 14) -> Font { .custom("Barlow-Regular", size: size) }
    static func medium(_ size: CGFloat = 14) -> Font { .custom("Barlow-Medium", size: size) }
    static func strong(_ size: CGFloat = 14) -> Font { .custom("Barlow-SemiBold", size: size) }
    static func condensed(_ size: CGFloat) -> Font { .custom("BarlowCondensed-SemiBold", size: size) }
    static func condensedBold(_ size: CGFloat) -> Font { .custom("BarlowCondensed-Bold", size: size) }
    static func condensedMedium(_ size: CGFloat) -> Font { .custom("BarlowCondensed-Medium", size: size) }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// The cue light. Dark when its window is closed, amber while armed, green for a few seconds after firing.
struct CueLamp: View {
    enum Phase { case off, standby, go, fault }
    var state: Phase
    var size: CGFloat = 14

    private var color: Color {
        switch state {
        case .off: return Theme.faint
        case .standby: return Theme.standby
        case .go: return Theme.go
        case .fault: return Theme.stop
        }
    }

    var body: some View {
        ZStack {
            if state != .off {
                Circle()
                    .fill(color.opacity(0.35))
                    .frame(width: size * 2.2, height: size * 2.2)
                    .blur(radius: size * 0.6)
            }
            Circle()
                .fill(state == .off ? Theme.deck : color)
                .overlay(Circle().strokeBorder(state == .off ? Theme.rail : color.opacity(0.6), lineWidth: 1.5))
                .frame(width: size, height: size)
        }
        .frame(width: size * 2.2, height: size * 2.2)
        .animation(.easeOut(duration: 0.25), value: state)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var accessibilityText: String {
        switch state {
        case .off: return "Outside its service window"
        case .standby: return "Armed"
        case .go: return "Just sent"
        case .fault: return "Problem"
        }
    }
}

/// Small status light with a label, used in the top strip.
struct StatusDot: View {
    var label: String
    var ok: Bool?
    var help: String

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(ok == nil ? Theme.faint : (ok! ? Theme.go : Theme.stop))
                .frame(width: 7, height: 7)
            Text(label)
                .font(Theme.medium(12.5))
                .foregroundStyle(Theme.dim)
        }
        .help(help)
    }
}

/// Quiet bordered button used throughout.
struct PlainCapsuleButtonStyle: ButtonStyle {
    var prominent = false
    var tint: Color = Theme.go

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.strong(13))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(prominent ? Theme.house : Theme.chalk)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(prominent ? tint : Theme.deckHigh)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(prominent ? Color.clear : Theme.rail, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Section heading inside panels. Sentence case, no decoration.
struct PanelHeading: View {
    var title: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(Theme.condensed(17))
                .foregroundStyle(Theme.chalk)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.dim)
            }
        }
    }
}
