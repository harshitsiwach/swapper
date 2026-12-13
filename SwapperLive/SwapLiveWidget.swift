import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SwapperWidgets: WidgetBundle {
    var body: some Widget {
        MarketWidget()
        SwapLiveWidget()
    }
}

struct SwapLiveWidget: Widget {
    private let gold = Color(red: 1, green: 0.825, blue: 0.18)
    private let ink = Color(red: 0.1, green: 0.1, blue: 0.11)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SwapAttributes.self) { context in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Swapper").font(.system(.title3, design: .rounded, weight: .black)).italic()
                    Spacer()
                    Text(context.attributes.pair).font(.headline)
                        .padding(.vertical, 4).padding(.horizontal, 10)
                        .foregroundStyle(gold).background(ink, in: Capsule())
                }
                Label(status(context), systemImage: symbol(context)).font(.headline)
                segments(context, color: ink)
                HStack {
                    Text(context.attributes.route)
                    Spacer()
                    Text(context.state.checkedAt, style: .relative) + Text(" ago")
                }.font(.caption.bold())
            }
            .padding(16).foregroundStyle(ink).activityBackgroundTint(gold)
            .activitySystemActionForegroundColor(ink).widgetURL(link(context))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text("Swapper").font(.headline.italic()).foregroundStyle(gold)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.pair).font(.headline)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 7) {
                        Label(status(context), systemImage: symbol(context)).font(.subheadline.bold())
                        segments(context, color: gold)
                        Text(context.attributes.route).font(.caption)
                    }
                }
            } compactLeading: {
                Image(systemName: symbol(context)).foregroundStyle(gold)
            } compactTrailing: {
                if context.isStale || context.state.stage == 0 {
                    Image(systemName: "info.circle").foregroundStyle(gold)
                } else {
                    Text("\(context.state.stage)/4").font(.caption.bold()).foregroundStyle(gold)
                }
            } minimal: {
                Image(systemName: symbol(context)).foregroundStyle(gold)
            }
            .widgetURL(link(context)).keylineTint(gold)
        }
    }

    private func link(_ context: ActivityViewContext<SwapAttributes>) -> URL? {
        URL(string: "swapper-ios://activity/\(context.attributes.localId)")
    }

    private func status(_ context: ActivityViewContext<SwapAttributes>) -> String {
        context.isStale ? "Open Swapper for the latest status" : context.state.title
    }

    private func symbol(_ context: ActivityViewContext<SwapAttributes>) -> String {
        context.isStale ? "arrow.clockwise" : context.state.symbol
    }

    @ViewBuilder private func segments(_ context: ActivityViewContext<SwapAttributes>, color: Color) -> some View {
        if !context.isStale && context.state.stage > 0 {
            HStack(spacing: 5) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule().fill(color.opacity(index < context.state.stage ? 1 : 0.25)).frame(height: 6)
                }
            }.accessibilityHidden(true)
        }
    }
}
