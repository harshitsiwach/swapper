import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

// The renderer only receives public catalogue entries, never the order or a
// screenshot of its detail view. Custom token names can contain user data.
struct SwapReceipt: Equatable {
    let source: Asset
    let destination: Asset

    init?(order: LocalOrder) {
        guard order.status == "delivered",
              let from = AssetRegistry.asset(id: order.fromId),
              let to = AssetRegistry.asset(id: order.toId),
              !from.custom, !to.custom else { return nil }
        source = from
        destination = to
    }

    @MainActor func render() -> Data? {
        let renderer = ImageRenderer(content: ReceiptCard(receipt: self)
            .frame(width: 360, height: 432)
            .environment(\.dynamicTypeSize, .medium)
            .environment(\.colorScheme, .light))
        renderer.scale = 3
        return renderer.uiImage?.pngData()
    }
}

private struct ReceiptCard: View {
    let receipt: SwapReceipt

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Swapper").font(.display(27)).shadow(color: Palette.pink, radius: 0, y: 3)
                Spacer()
                Sticker(text: "SWAP RECEIPT", fill: .white)
            }
            VStack(spacing: 12) {
                CoinArt(mood: .celebrating).frame(width: 159, height: 106)
                Text("Delivered!").font(.display(36))
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .brutalCard(fill: Palette.lime, radius: 14, shadow: 3, rotation: -3)
                Line().stroke(Palette.ink, style: StrokeStyle(lineWidth: 2, dash: [4, 6]))
                    .frame(height: 2).padding(.vertical, 5)
                HStack(spacing: 4) {
                    token(receipt.source)
                    Image(systemName: "arrow.right").font(.title2.bold())
                    token(receipt.destination)
                }
            }.padding(18).brutalCard(fill: .white, radius: 22, shadow: 5)
            Text("Routed by Rift").font(.mono(12))
        }
        .padding(.horizontal, 24).foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(PaperBackground())
    }

    private func token(_ asset: Asset) -> some View {
        VStack(spacing: 4) {
            TokenBadge(asset: asset, size: 41)
            Text(asset.ticker).font(.display(18))
            Text(asset.chainMeta.name).font(.caption.bold()).foregroundStyle(Palette.muted)
        }.lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity)
    }
}

private struct ReceiptPNG: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.data }
            .suggestedFileName("Swapper-receipt.png")
    }
}

struct ReceiptPreview: View {
    let receipt: SwapReceipt
    @State private var png: Data?
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if let png, let image = UIImage(data: png) {
                    let preview = Image(uiImage: image)
                    preview.resizable().scaledToFit()
                        .brutalCard(fill: Palette.cream, shadow: 4)
                        .accessibilityLabel("Delivered: \(receipt.source.ticker) on \(receipt.source.chainMeta.name) to \(receipt.destination.ticker) on \(receipt.destination.chainMeta.name)")
                    Text("Only this image is shared. It shows the tokens and networks, not your amounts, dates, wallet addresses or transaction IDs.")
                        .font(.subheadline.weight(.medium))
                    ShareLink(item: ReceiptPNG(data: png), preview: SharePreview("Swapper receipt", image: preview)) {
                        Label("Share receipt", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }.buttonStyle(.brutal(fill: Palette.cyan)).accessibilityIdentifier("share-receipt")
                } else if failed {
                    Text("Couldn't prepare this receipt.").font(.headline)
                    Button("Try again", action: render).buttonStyle(.brutal())
                } else {
                    ProgressView("Preparing receipt")
                }
            }.padding(22).frame(maxWidth: 460).frame(maxWidth: .infinity)
        }
        .background(Palette.cream)
        .navigationTitle("Receipt preview").navigationBarTitleDisplayMode(.inline)
        .task { if png == nil { render() } }
    }

    private func render() {
        png = receipt.render()
        failed = png == nil
    }
}
