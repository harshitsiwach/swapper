import SwiftUI

enum AppAppearance: String, CaseIterable {
    case system, light, dark

    var icon: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct ThemeMenu: View {
    @AppStorage(Preferences.appearance) private var appearance = AppAppearance.system

    var body: some View {
        Menu {
            Picker("Theme", selection: $appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { option in
                    Label(option.rawValue.capitalized, systemImage: option.icon).tag(option)
                }
            }.pickerStyle(.inline)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: appearance.icon).font(.system(size: 17, weight: .semibold))
                Text("Theme").font(.manrope(11, bold: true)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Theme")
        .accessibilityValue(appearance.rawValue.capitalized)
        .accessibilityIdentifier("theme-menu")
    }
}

struct Wordmark: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 16, weight: .black))
                .frame(width: 29, height: 29).foregroundStyle(Palette.black)
                .background(Palette.gold, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.black, lineWidth: 2))
                .rotationEffect(.degrees(-6)).accessibilityHidden(true)
            Text("Swapper").font(.display(24)).tracking(-1.2).lineLimit(1).minimumScaleFactor(0.68)
        }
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
                    .stroke(Palette.edge, lineWidth: 1.8)
            )
            .compositingGroup()
            .shadow(color: Palette.shadow, radius: 0, x: shadow, y: shadow)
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
    var fill: Color = Palette.surface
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
            .overlay(Capsule().stroke(Palette.edge, lineWidth: 1.5))
            .compositingGroup()
            .shadow(color: Palette.shadow, radius: 0, x: 2, y: 2)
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
            .font(.display(fontSize))
            .foregroundColor(foreground)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(minHeight: 44)
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Palette.edge, lineWidth: 2)
            )
            .compositingGroup()
            .shadow(color: Palette.shadow, radius: 0,
                    x: configuration.isPressed ? 0 : 2,
                    y: configuration.isPressed ? 0 : 3)
            .offset(x: configuration.isPressed ? 2 : 0, y: configuration.isPressed ? 3 : 0)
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
                if busy { ProgressView().tint(Palette.black) }
                Text(title)
                if !busy { Image(systemName: symbol).font(.headline.bold()) }
            }
            .frame(maxWidth: .infinity).frame(minHeight: 28)
        }
        .buttonStyle(BrutalButtonStyle(fill: Palette.gold, foreground: Palette.black, verticalPadding: 13, fontSize: 18))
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
