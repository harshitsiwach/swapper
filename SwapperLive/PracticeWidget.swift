import SwiftUI
import WidgetKit

private struct PracticeEntry: TimelineEntry {
    let date = Date()
}

private struct PracticeProvider: TimelineProvider {
    func placeholder(in context: Context) -> PracticeEntry { PracticeEntry() }
    func getSnapshot(in context: Context, completion: @escaping (PracticeEntry) -> Void) {
        completion(PracticeEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<PracticeEntry>) -> Void) {
        completion(Timeline(entries: [PracticeEntry()], policy: .never))
    }
}

private struct PracticeEntryView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .accessoryCircular {
                VStack(spacing: 1) {
                    Image(systemName: "chart.line.uptrend.xyaxis").font(.headline)
                    Text("Paper").font(.caption2.bold())
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("Open Paper Perps")
                .widgetURL(PracticeShortcut.perps.url)
            } else {
                PracticeTile(small: family == .systemSmall)
            }
        }.containerBackground(Palette.card, for: .widget)
    }
}

struct PracticeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SwapperPractice", provider: PracticeProvider()) { _ in
            PracticeEntryView()
        }
        .configurationDisplayName("Practice desk")
        .description("Open Paper Perps or review saved strategies. No trades start automatically.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
        .contentMarginsDisabled()
    }
}
