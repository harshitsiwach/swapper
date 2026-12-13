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
    static let cream = Color(hex: 0xFFF7E1)
    static let card = Color(hex: 0xFFFDF6)
    static let ink = Color(hex: 0x19191C)
    static let yellow = Color(hex: 0xFFD22F)
    static let pink = Color(hex: 0xFF69AA)
    static let cyan = Color(hex: 0x63E8D1)
    static let mint = Color(hex: 0xCCF8EB)
    static let lime = Color(hex: 0xBAF25A)
    static let danger = Color(hex: 0xA32432)
    static let purple = Color(hex: 0x6332B8)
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
                    .stroke(Palette.ink, lineWidth: 2.5)
            )
            .compositingGroup()
            .shadow(color: Palette.ink, radius: 0, x: shadow, y: shadow)
            .rotationEffect(.degrees(rotation))
    }
}

extension View {
    func brutalCard(fill: Color = Palette.card, radius: CGFloat = 18, shadow: CGFloat = 6, rotation: Double = 0) -> some View {
        modifier(BrutalCardModifier(fill: fill, radius: radius, shadow: shadow, rotation: rotation))
    }
}

struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.width, y: rect.midY))
        }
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
            .compositingGroup()
            .shadow(color: Palette.ink, radius: 0, x: 2, y: 2)
            .rotationEffect(.degrees(-2))
    }
}

/// Squashy hard-shadow button: press collapses the shadow like the web app.
struct BrutalButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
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
            .frame(minHeight: 44)
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Palette.ink, lineWidth: 3)
            )
            .compositingGroup()
            .shadow(color: Palette.ink, radius: 0,
                    x: configuration.isPressed ? 0 : 4,
                    y: configuration.isPressed ? 0 : 4)
            .offset(x: configuration.isPressed ? 4 : 0, y: configuration.isPressed ? 4 : 0)
            .opacity(enabled ? (configuration.isPressed ? 0.92 : 1.0) : 0.58)
    }
}

struct ActionButton: View {
    var title: String
    var symbol: String = "arrow.right"
    var busy: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if busy { ProgressView().tint(Palette.ink) }
                Text(title)
                if !busy { Image(systemName: symbol).font(.headline.bold()) }
            }
            .frame(maxWidth: .infinity).frame(minHeight: 28)
        }
        .buttonStyle(BrutalButtonStyle(fill: Palette.yellow, verticalPadding: 13, fontSize: 19))
        .disabled(busy)
    }
}

struct AssetLine: View {
    let asset: Asset
    let amount: String
    let label: String
    var showReference: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            AssetBadge(asset: asset, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(label) · \(asset.chainMeta.name)").font(.subheadline.bold()).foregroundStyle(Palette.muted)
                Text("\(amount) \(asset.ticker)").font(.display(21)).fixedSize(horizontal: false, vertical: true)
                if showReference { SwapDollarEstimate(asset: asset, amount: amount) }
                if asset.custom {
                    Text("Custom: \(asset.id)").font(.mono(12)).textSelection(.enabled)
                }
            }
            Spacer(minLength: 0)
        }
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
