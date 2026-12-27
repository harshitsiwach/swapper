import SwiftUI
import WidgetKit

// A shortcut selects a screen, never a ticker, strategy, amount or trading mode.
enum PracticeShortcut: String, CaseIterable {
    case agents, perps

    var url: URL { URL(string: "swapper-ios://\(rawValue)")! }

    static func destination(_ url: URL) -> PracticeShortcut? {
        allCases.first { $0.url.absoluteString == url.absoluteString }
    }
}

struct PracticeTile: View {
    let small: Bool
    @Environment(\.widgetRenderingMode) private var rendering

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            WidgetHeading(title: small ? "" : "Virtual funds")
            if small {
                Image("SwappyReady").resizable().scaledToFit().accessibilityHidden(true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Label("Paper Perps", systemImage: "arrow.up.right").font(.display(15))
            } else {
                HStack(spacing: 12) {
                    Image("SwappyReady").resizable().scaledToFit().frame(maxWidth: 90).accessibilityHidden(true)
                    VStack(spacing: 6) {
                        shortcut(.perps, title: "Paper Perps", color: Palette.gold)
                        shortcut(.agents, title: "Agent dashboard", color: Palette.mint)
                    }
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .foregroundStyle(rendering == .fullColor ? Palette.ink : .primary)
        .padding(13)
        .widgetURL(PracticeShortcut.perps.url)
    }

    private func shortcut(_ destination: PracticeShortcut, title: String, color: Color) -> some View {
        Link(destination: destination.url) {
            HStack {
                Text(title)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right").font(.caption.bold())
            }
            .font(.display(14))
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(rendering == .fullColor ? (destination == .perps ? Palette.black : Palette.ink) : .primary)
            .background(rendering == .fullColor ? color : .primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
