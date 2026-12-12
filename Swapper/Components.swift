import SwiftUI
import UIKit

// MARK: - Token / network / venue badges (native, no asset catalog needed)

struct TokenBadge: View {
    let asset: Asset?
    var size: CGFloat = 44

    var body: some View {
        if let asset {
            ZStack {
                Circle()
                    .fill(seedColor(asset.id))
                Circle()
                    .stroke(Palette.ink, lineWidth: 2)
                Text(badgeText(asset))
                    .font(.system(size: max(9, size * 0.3), weight: .black, design: .rounded))
                    .foregroundColor(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(2)
            }
            .frame(width: size, height: size)
            .accessibilityLabel(asset.ticker)
        } else {
            ZStack {
                Circle().fill(Palette.card)
                Circle().stroke(Palette.ink, lineWidth: 2)
                Text("?").font(.display(size * 0.45)).foregroundColor(Palette.ink)
            }
            .frame(width: size, height: size)
        }
    }

    private func badgeText(_ asset: Asset) -> String {
        let t = asset.ticker.uppercased()
        return t.count <= 5 ? t : String(t.prefix(2))
    }
}

struct NetworkBadge: View {
    let chainId: String
    var size: CGFloat = 24

    var body: some View {
        let meta = AssetRegistry.chain(id: chainId)
        ZStack {
            Circle().fill(Color(hex: meta.accentHex))
            Circle().stroke(Palette.ink, lineWidth: size > 30 ? 2 : 1.5)
            Text(String(meta.name.prefix(1)).uppercased())
                .font(.system(size: size * 0.5, weight: .black, design: .rounded))
                .foregroundColor(.white)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(meta.name)
    }
}

struct VenueBadge: View {
    let venue: String
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                .fill(seedColor(venue))
            RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                .stroke(Palette.ink, lineWidth: 2)
            Text(String(venue.prefix(2)).uppercased())
                .font(.system(size: size * 0.42, weight: .black, design: .rounded))
                .foregroundColor(Palette.ink)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(venue)
    }
}

// MARK: - Copy button

struct CopyButton: View {
    let value: String
    var label: String = "Copy"
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = value
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
        } label: {
            Text(copied ? "Copied ✓" : label)
        }
        .buttonStyle(.brutal(fill: copied ? Palette.lime : Palette.card))
        .controlSize(.small)
    }
}

// MARK: - QR code (CoreImage, no dependencies)

struct QRCodeView: View {
    let value: String

    var body: some View {
        Group {
            if let image = Self.makeImage(from: value) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
            } else {
                Text("QR unavailable").font(.mono(12)).foregroundColor(Palette.muted)
            }
        }
        .frame(width: 180, height: 180)
        .padding(10)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.ink, lineWidth: 3))
        .shadow(color: Palette.ink, radius: 0, x: 4, y: 4)
        .accessibilityLabel("QR code for deposit")
    }

    private static func makeImage(from string: String) -> UIImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - XP HUD

struct XpHud: View {
    @ObservedObject var store: GameStore

    var body: some View {
        let level = GameLogic.level(forXP: store.xp)
        let unlockedCount = GameLogic.achievements.filter {
            GameLogic.unlocked($0, stats: store.stats)
        }.count
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text("\(level.level)")
                    .font(.display(22))
                Text(level.name)
                    .font(.system(size: 8, weight: .heavy, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .foregroundColor(.white)
            .frame(width: 62, height: 62)
            .background(Palette.purple)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.ink, lineWidth: 3))
            .shadow(color: Palette.ink, radius: 0, x: 3, y: 3)
            .rotationEffect(.degrees(-3))

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("\(level.xp) XP")
                        .font(.mono(12))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Palette.yellow)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.ink, lineWidth: 2))
                    Spacer()
                    if let nextMin = level.nextMin {
                        Text("\(nextMin - level.xp) to \(level.nextName ?? "")")
                            .font(.mono(11))
                            .foregroundColor(Palette.muted)
                    } else {
                        Text("MAX LEVEL").font(.mono(11)).foregroundColor(Palette.muted)
                    }
                    Text("★ \(unlockedCount)").font(.mono(11)).foregroundColor(Palette.muted)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.white)
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.ink, lineWidth: 3))
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Palette.lime)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(Palette.ink, lineWidth: 2)
                            )
                            .frame(width: geo.size.width * CGFloat(level.progress))
                            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: level.progress)
                    }
                }
                .frame(height: 18)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Level \(level.level), \(level.name), \(level.xp) XP")
    }
}

// MARK: - Status pill

struct StatusPill: View {
    let status: String

    var body: some View {
        Text(label)
            .font(.display(10))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .foregroundColor(foreground)
            .background(fill)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Palette.ink, lineWidth: 2))
            .accessibilityLabel("Status: \(label)")
    }

    private var label: String {
        switch status {
        case "awaiting_deposit": return "Waiting for deposit"
        case "funded": return "Deposit seen"
        case "underfunded": return "Underfunded"
        case "executing": return "Executing route"
        case "delivered": return "Delivered!"
        case "refunded": return "Refunded"
        case "expired": return "Expired"
        case "frozen": return "Frozen — needs support"
        default: return status
        }
    }

    private var fill: Color {
        switch status {
        case "delivered": return Palette.lime
        case "refunded", "expired", "frozen", "underfunded": return Palette.red
        case "executing", "funded": return Palette.cyan
        default: return Palette.yellow
        }
    }

    private var foreground: Color {
        fill == Palette.red ? .white : Palette.ink
    }
}
