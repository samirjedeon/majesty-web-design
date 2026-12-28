import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension Color {
    /// A colour that follows light / dark mode.
    static func dyn(_ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: dark, alpha: darkAlpha)
                : UIColor(hex: light, alpha: lightAlpha)
        })
    }
}

/// Blush, cream, burgundy and white — with a deep wine dark mode.
enum Palette {
    static let bg = Color.dyn(0xFBF5EE, 0x170B0F)
    static let bgWarm = Color.dyn(0xF6E4E3, 0x2A1119)
    static let card = Color.dyn(0xFFFFFF, 0x24131A)
    static let ink = Color.dyn(0x3A1019, 0xF8ECE8)
    static let sub = Color.dyn(0x7A545C, 0xCDAAB0)
    static let accent = Color.dyn(0x7A1F33, 0xF0AEBB)
    static let blush = Color.dyn(0xF3D9DC, 0x3B1C26)
    static let line = Color.dyn(0x7A1F33, 0xF0AEBB, lightAlpha: 0.13, darkAlpha: 0.16)
    static let heartTop = Color.dyn(0xB23A55, 0xE86A86)
    static let heartBottom = Color.dyn(0x6E1428, 0x8E1F3A)
    static let onAccent = Color.dyn(0xFFFFFF, 0x2A0F17)
    static let live = Color(red: 0.25, green: 0.64, blue: 0.42)
    static let danger = Color.dyn(0xB3261E, 0xFF8A80)

    static var heart: LinearGradient {
        LinearGradient(colors: [heartTop, heartBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static var background: LinearGradient {
        LinearGradient(stops: [.init(color: bg, location: 0), .init(color: bg, location: 0.55), .init(color: bgWarm, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

extension Font {
    /// New York, Apple's serif — used for titles and anything romantic.
    static func display(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
}

// MARK: - Reusable pieces

struct CardBackground: ViewModifier {
    var radius: CGFloat = 22
    var padding: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

extension View {
    func card(radius: CGFloat = 22, padding: CGFloat = 18) -> some View {
        modifier(CardBackground(radius: radius, padding: padding))
    }

    /// The cream-to-blush backdrop used on every screen.
    func onlyUsBackground() -> some View {
        background(Palette.background.ignoresSafeArea())
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .kerning(1.2)
            .foregroundStyle(Palette.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ScreenTitle: View {
    let title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.display(34)).foregroundStyle(Palette.ink)
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(Palette.sub)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var destructive = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(destructive ? Color.white : Palette.onAccent)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(destructive ? Palette.danger : Palette.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Palette.accent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Palette.blush, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Press feedback for cards that act as buttons.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct StatusChip: View {
    let text: String
    var filled = true
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(filled ? Palette.accent : Palette.sub)
            .background(filled ? Palette.blush : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(filled ? Color.clear : Palette.line, lineWidth: 1))
    }
}

extension Date {
    /// "9:41 PM" today, "Mon 9:41 PM" this week, "Dec 14" otherwise.
    var shortStamp: String {
        let cal = Calendar.current
        if cal.isDateInToday(self) { return formatted(date: .omitted, time: .shortened) }
        if let days = cal.dateComponents([.day], from: self, to: Date()).day, days < 6 {
            return formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return formatted(.dateTime.month(.abbreviated).day())
    }
}
