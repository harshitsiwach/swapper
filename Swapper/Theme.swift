import SwiftUI

// Swapper design system — colorful maximal brutalism, iOS edition.
// Thick ink borders, hard offset shadows, sticker badges, chunky type.

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}

enum Palette {
    static let cream = Color(hex: 0xFFF3D6)
    static let card = Color(hex: 0xFFFBF0)
    static let ink = Color(hex: 0x171410)
    static let yellow = Color(hex: 0xFFD21F)
    static let pink = Color(hex: 0xFF4FA3)
    static let cyan = Color(hex: 0x2ED9FF)
    static let lime = Color(hex: 0x7DFF3A)
    static let purple = Color(hex: 0x9B5CFF)
    static let orange = Color(hex: 0xFF7A1A)
    static let red = Color(hex: 0xFF4040)
    static let muted = Color(hex: 0x5C5548)
}

extension Font {
    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .black, design: .rounded)
    }
    static func mono(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// Hard-shadow brutalist card.
struct BrutalCardModifier: ViewModifier {
    var fill: Color = Palette.card
    var radius: CGFloat = 18
    var shadow: CGFloat = 6
    var rotation: Double = 0

    func body(content: Content) -> some View {
        content
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(Palette.ink, lineWidth: 3)
            )
            .shadow(color: Palette.ink, radius: 0, x: shadow, y: shadow)
            .rotationEffect(.degrees(rotation))
    }
}

extension View {
    func brutalCard(fill: Color = Palette.card, radius: CGFloat = 18, shadow: CGFloat = 6, rotation: Double = 0) -> some View {
        modifier(BrutalCardModifier(fill: fill, radius: radius, shadow: shadow, rotation: rotation))
    }
}

/// Chunky sticker label.
struct Sticker: View {
    let text: String
    var fill: Color = .white
    var foreground: Color = Palette.ink

    var body: some View {
        Text(text)
            .font(.display(11))
            .tracking(0.5)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundColor(foreground)
            .background(fill)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Palette.ink, lineWidth: 2))
            .shadow(color: Palette.ink, radius: 0, x: 2, y: 2)
            .rotationEffect(.degrees(-2))
    }
}

/// Squashy hard-shadow button: press collapses the shadow like the web app.
struct BrutalButtonStyle: ButtonStyle {
    var fill: Color = Palette.card
    var foreground: Color = Palette.ink
    var horizontalPadding: CGFloat = 18
    var verticalPadding: CGFloat = 12
    var fontSize: CGFloat = 15

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .heavy, design: .rounded))
            .foregroundColor(foreground)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Palette.ink, lineWidth: 3)
            )
            .shadow(color: Palette.ink, radius: 0,
                    x: configuration.isPressed ? 0 : 4,
                    y: configuration.isPressed ? 0 : 4)
            .offset(x: configuration.isPressed ? 4 : 0, y: configuration.isPressed ? 4 : 0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
    }
}

extension ButtonStyle where Self == BrutalButtonStyle {
    static func brutal(fill: Color = Palette.card, foreground: Color = Palette.ink) -> BrutalButtonStyle {
        BrutalButtonStyle(fill: fill, foreground: foreground)
    }
}

/// Deterministic bright color for a venue/token seed string.
func seedColor(_ seed: String) -> Color {
    let palette: [Color] = [Palette.pink, Palette.cyan, Palette.lime, Palette.purple, Palette.orange, Palette.yellow]
    let sum = seed.unicodeScalars.reduce(0) { $0 + Int($1.value) }
    return palette[abs(sum) % palette.count]
}
