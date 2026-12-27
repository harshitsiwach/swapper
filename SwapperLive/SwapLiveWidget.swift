import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SwapperWidgets: WidgetBundle {
    var body: some Widget {
        MarketWidget()
        PracticeWidget()
        SwapLiveWidget()
    }
}

struct SwapLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SwapAttributes.self) { context in
            LiveTile(attributes: context.attributes, glance: SwapGlance(state: context.state, stale: context.isStale))
                .padding(16).activityBackgroundTint(Palette.black)
                .activitySystemActionForegroundColor(Palette.gold).widgetURL(context.attributes.url)
        } dynamicIsland: { context in
            let glance = SwapGlance(state: context.state, stale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text("Swapper").font(.display(15)).foregroundStyle(Palette.gold)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.pair).font(.display(15)).lineLimit(1).minimumScaleFactor(0.65)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveTile(attributes: context.attributes, glance: glance, expanded: true)
                }
            } compactLeading: {
                SwapIndicator(glance: glance)
            } compactTrailing: {
                Text(glance.compact).font(.display(13)).lineLimit(1).minimumScaleFactor(0.75)
                    .foregroundStyle(Palette.gold).accessibilityLabel(glance.title)
            } minimal: {
                SwapIndicator(glance: glance)
            }
            .widgetURL(context.attributes.url).keylineTint(Palette.gold)
        }
    }
}
