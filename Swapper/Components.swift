import SwiftUI
import UIKit

// MARK: - Bundled artwork. A custom ticker must not inherit a trusted token's logo.

extension Asset {
    var iconName: String? {
        guard !custom, AssetRegistry.asset(id: id) == self else { return nil }
        switch ticker {
        case "steakUSDC", "bbqUSDC": return "TokenSteakhouse"
        case "gtUSDCp": return "TokenGauntlet"
        case "USDC.e": return "TokenUSDC"
        default: return "Token" + ticker
        }
    }
}

struct RoundIcon: View {
    let name: String
    let size: CGFloat

    var body: some View {
        let dark = ["TokenSOL", "TokenFRAX", "TokenMNT", "NetworkMantle", "NetworkSolana"].contains(name)
        let zoom = ["TokenUSDC", "TokenUSDT"].contains(name) ? 1.32 : 1.0
        Image(name).resizable().scaledToFit().scaleEffect(zoom)
            .frame(width: size, height: size)
            .background(dark ? Palette.ink : Color.white)
            .clipShape(Circle())
            .overlay(Circle().stroke(Palette.ink, lineWidth: size > 24 ? 1.8 : 1.2))
    }
}

struct TokenBadge: View {
    let asset: Asset?
    var size: CGFloat = 44

    var body: some View {
        if let name = asset?.iconName {
            RoundIcon(name: name, size: size).accessibilityLabel(asset?.ticker ?? "")
        } else {
            ZStack {
                Circle().fill(seedColor(asset?.id ?? "token"))
                Image(systemName: "hexagon.fill").font(.system(size: size * 0.64))
                Text(asset.map { String($0.ticker.prefix(2)).uppercased() } ?? "?")
                    .font(.display(size * 0.26)).foregroundStyle(.white)
                Circle().stroke(Palette.ink, lineWidth: 1.8)
            }
            .foregroundStyle(Palette.ink).frame(width: size, height: size)
            .accessibilityElement(children: .ignore).accessibilityLabel("Custom token \(asset?.ticker ?? "")")
        }
    }
}

struct AssetBadge: View {
    let asset: Asset
    let size: CGFloat

    var body: some View {
        TokenBadge(asset: asset, size: size)
            .overlay(alignment: .bottomTrailing) {
                NetworkBadge(chainId: asset.chain, size: size * 0.45)
                    .offset(x: 3, y: 3)
            }
            .accessibilityHidden(true)
    }
}

struct NetworkBadge: View {
    let chainId: String
    var size: CGFloat = 24

    var iconName: String? {
        guard let id = AssetRegistry.chains[chainId.lowercased()]?.id else { return nil }
        return "Network" + (["arbitrum": "ArbitrumOne", "bsc": "BinanceSmartChain"][id] ?? id.capitalized)
    }

    var body: some View {
        Group {
            if let iconName {
                RoundIcon(name: iconName, size: size)
            } else {
                Image(systemName: "network").resizable().scaledToFit().frame(width: size, height: size)
            }
        }
        .accessibilityLabel(AssetRegistry.chain(id: chainId).name)
    }
}

enum RouteVenue {
    // Rift returns execution variants, not just the venue group. Preserve the
    // variant in the name, but share a single offline image per provider.
    static let catalog: [String: (name: String, icon: String)] = [
        "aave": ("Aave", "VenueAave"),
        "across": ("Across", "VenueAcross"),
        "across_swap": ("Across Swap", "VenueAcross"),
        "cctp": ("CCTP", "VenueCCTP"),
        "cctp_fast": ("CCTP Fast", "VenueCCTP"),
        "cctp_standard": ("CCTP Standard", "VenueCCTP"),
        "cctp_hyperliquid_fast": ("CCTP Hyperliquid Fast", "VenueCCTP"),
        "cctp_hyperliquid_standard": ("CCTP Hyperliquid Standard", "VenueCCTP"),
        "chainflip": ("Chainflip", "VenueChainflip"),
        "cowswap": ("CoW Swap", "VenueCowSwap"),
        "dflow": ("DFlow", "VenueDFlow"),
        "euler": ("Euler", "VenueEuler"),
        "flytrade": ("Fly.trade", "VenueFly"),
        "frax_mesh": ("Frax Mesh", "VenueFrax"),
        "fraxswap": ("Fraxswap", "VenueFrax"),
        "hyperliquid": ("Hyperliquid", "NetworkHyperliquid"),
        "hyperliquid_spot": ("Hyperliquid Spot", "NetworkHyperliquid"),
        "jupiter": ("Jupiter", "VenueJupiter"),
        "kamino": ("Kamino", "VenueKamino"),
        "kyberswap": ("KyberSwap", "VenueKyberSwap"),
        "layerswap": ("Layerswap", "VenueLayerSwap"),
        "layerzero": ("LayerZero", "VenueLayerZero"),
        "lifi": ("LI.FI", "VenueLiFi"),
        "lifi_fast": ("LI.FI Fast", "VenueLiFi"),
        "lifi_standard": ("LI.FI Standard", "VenueLiFi"),
        "mayan": ("Mayan", "VenueMayan"),
        "mayan_swap": ("Mayan Swap", "VenueMayan"),
        "meteora": ("Meteora", "VenueMeteora"),
        "metric": ("Metric", "VenueMetric"),
        "morpho": ("Morpho", "VenueMorpho"),
        "near_intents": ("NEAR Intents", "VenueNear"),
        "near_intents_bridge": ("NEAR Intents Bridge", "VenueNear"),
        "nordstern": ("Nordstern", "VenueNordstern"),
        "okx": ("OKX", "VenueOKX"),
        "orca": ("Orca", "VenueOrca"),
        "pump": ("Pump", "VenuePump"),
        "raydium": ("Raydium", "VenueRaydium"),
        "relay": ("Relay", "VenueRelay"),
        "relay_bridge": ("Relay Bridge", "VenueRelay"),
        "relay_swap": ("Relay Swap", "VenueRelay"),
        "rift_aggregator": ("Rift Aggregator", "VenueRift"),
        "rift_otc": ("Rift OTC", "VenueRift"),
        "titan": ("Titan", "VenueTitan"),
        "transit": ("Transit", "VenueTransit"),
        "tydro": ("Tydro", "VenueTydro"),
        "ultrayield": ("UltraYield", "VenueUltraYield"),
        "ultrayield_deposit": ("UltraYield Deposit", "VenueUltraYield"),
        "ultrayield_withdrawal": ("UltraYield Withdrawal", "VenueUltraYield"),
        "uniswap": ("Uniswap", "VenueUniswap"),
        "unit": ("Unit", "VenueUnit"),
        "velora": ("Velora", "VenueVelora"),
        "weth_contract": ("WETH Contract", "TokenWETH"),
        "xstocks": ("xStocks", "VenueXStocks")
    ]

    static func name(_ id: String) -> String {
        catalog[id.lowercased()]?.name ?? (id.isEmpty ? "Swap" : id.replacingOccurrences(of: "_", with: " ").capitalized)
    }
}

// Common intermediate assets that aren't selectable. Display only: these IDs
// must never add signing metadata to the asset registry.
enum RouteToken {
    static let icons: [String: String] = [
        "arbitrum.usdg": "TokenUSDG", "ethereum.usdg": "TokenUSDG", "ink.usdg": "TokenUSDG",
        "robinhood.usdg": "TokenUSDG", "solana.usdg": "TokenUSDG",
        "arbitrum.cbbtc": "TokenCBBTC", "base.cbbtc": "TokenCBBTC",
        "ethereum.cbbtc": "TokenCBBTC", "solana.cbbtc": "TokenCBBTC",
        "arbitrum.wbtc": "TokenWBTC", "ethereum.wbtc": "TokenWBTC",
        "gnosis.wbtc": "TokenWBTC", "polygon.wbtc": "TokenWBTC",
        "ink.usdt0": "TokenUSDT0", "hyperliquid.usdt0": "TokenUSDT0",
        "mantle.usdt0": "TokenUSDT0", "plasma.usdt0": "TokenUSDT0",
        "arbitrum.weth": "TokenWETH", "bsc.weth": "TokenWETH", "gnosis.weth": "TokenWETH",
        "ink.weth": "TokenWETH", "mantle.weth": "TokenWETH", "plasma.weth": "TokenWETH",
        "polygon.weth": "TokenWETH", "robinhood.weth": "TokenWETH", "gnosis.usdt": "TokenUSDT"
    ]
}

struct VenueBadge: View {
    let venue: String
    var size: CGFloat = 30

    var body: some View {
        Group {
            if let venue = RouteVenue.catalog[venue.lowercased()] {
                RoundIcon(name: venue.icon, size: size)
            } else {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: size * 0.45, weight: .heavy))
                    .frame(width: size, height: size).background(seedColor(venue), in: Circle())
                    .overlay(Circle().stroke(Palette.ink, lineWidth: 1.8))
            }
        }.accessibilityLabel(RouteVenue.name(venue))
    }
}

struct VenueStrip: View {
    let venues: [String]
    var size: CGFloat = 30

    var body: some View {
        HStack(spacing: -size * 0.17) {
            ForEach(venues.prefix(3).indices, id: \.self) { index in
                VenueBadge(venue: venues[index], size: size)
            }
            if venues.count > 3 {
                Text("+\(venues.count - 3)").font(.mono(12)).foregroundStyle(.white)
                    .frame(width: size, height: size).background(Palette.ink, in: Circle())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(venues.map(RouteVenue.name).joined(separator: ", "))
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
        .compositingGroup()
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
    @Environment(\.accessibilityReduceMotion) private var reduced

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
            .compositingGroup()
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
                            .animation(reduced ? nil : .spring(response: 0.5, dampingFraction: 0.8), value: level.progress)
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
        Palette.ink
    }
}
