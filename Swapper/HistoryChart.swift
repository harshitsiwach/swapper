import BigInt
import SwiftUI

struct HistoryPicker: View {
    @Binding var period: HistoryPeriod

    var body: some View {
        HStack(spacing: 4) {
            ForEach(HistoryPeriod.allCases, id: \.self) { item in
                Button { period = item } label: {
                    Text(item.rawValue).font(.mono(15))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(period == item ? Palette.yellow : Palette.ink)
                        .background(period == item ? Palette.ink : Color.clear, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("One \(item.query)")
                .accessibilityAddTraits(period == item ? .isSelected : [])
                .accessibilityIdentifier("period-\(item.rawValue)")
            }
        }.padding(3).background(Palette.surface, in: Capsule()).overlay(Capsule().stroke(Palette.edge, lineWidth: 2))
    }
}

struct ChangeBadge: View {
    let text: String

    var body: some View {
        Text(text).font(.mono(13)).lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(Palette.ink).padding(.horizontal, 8).padding(.vertical, 4)
            .background(text.hasPrefix("-") ? Palette.pink : text.hasPrefix("+") ? Palette.lime : Palette.cream,
                        in: Capsule())
            .overlay(Capsule().stroke(Palette.edge, lineWidth: 1.5))
    }
}

// Only normalized drawing coordinates use floating point. Labels and changes
// always come from the original integer observations, never an interpolated price.
private struct Plot {
    let positions: [CGPoint]
    let fill: Color

    init(_ points: [ValuePoint]) {
        guard let first = points.first, let last = points.last, last.date > first.date,
              let low = points.lazy.map(\.value).min(), let high = points.lazy.map(\.value).max() else {
            positions = []
            fill = .clear
            return
        }
        fill = last.value < first.value ? Palette.pink : Palette.cyan
        let span = last.date.timeIntervalSince(first.date)
        let height = Double(high - low)
        positions = points.map { point in
            let x = point.date.timeIntervalSince(first.date) / span
            let y = height == 0 ? 0.5 : 1 - Double(point.value - low) / height
            return CGPoint(x: x, y: y)
        }
    }

    func draw(_ context: inout GraphicsContext, _ size: CGSize, small: Bool, selected: Int?) {
        let inset: CGFloat = small ? 2 : 9
        let width = max(0, size.width - 2 * inset)
        let height = max(0, size.height - 2 * inset)
        let points = positions.map { CGPoint(x: inset + $0.x * width, y: inset + $0.y * height) }
        guard let first = points.first, let last = points.last else { return }
        if !small {
            var grid = Path()
            for step in 0...4 {
                let y = inset + height * CGFloat(step) / 4
                grid.move(to: CGPoint(x: inset, y: y))
                grid.addLine(to: CGPoint(x: size.width - inset, y: y))
            }
            context.stroke(grid, with: .color(Palette.ink.opacity(0.22)),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
        }
        var line = Path()
        line.addLines(points)
        var area = line
        area.addLine(to: CGPoint(x: last.x, y: size.height))
        area.addLine(to: CGPoint(x: first.x, y: size.height))
        area.closeSubpath()
        context.fill(area, with: .linearGradient(Gradient(colors: [fill, fill.opacity(0.08)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        context.stroke(line, with: .color(Palette.ink),
                       style: StrokeStyle(lineWidth: small ? 1.6 : 2.6, lineCap: .round, lineJoin: .round))
        guard !small else { return }
        var marker = last
        if let selected, points.indices.contains(selected) {
            marker = points[selected]
            var rule = Path()
            rule.move(to: CGPoint(x: marker.x, y: 0))
            rule.addLine(to: CGPoint(x: marker.x, y: size.height))
            context.stroke(rule, with: .color(Palette.ink), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
        }
        let dot = Path(ellipseIn: CGRect(x: marker.x - 6, y: marker.y - 6, width: 12, height: 12))
        context.fill(dot, with: .color(Palette.yellow))
        context.stroke(dot, with: .color(Palette.ink), lineWidth: 2.5)
    }
}

struct Sparkline: View {
    let points: [ValuePoint]

    var body: some View {
        let plot = Plot(points)
        Canvas { context, size in plot.draw(&context, size, small: true, selected: nil) }
            .accessibilityHidden(true)
    }
}

struct HistoryChart: View {
    let points: [ValuePoint]
    let label: String
    let format: (ValuePoint) -> String
    @State private var selected: Int?

    var body: some View {
        if let first = points.first, let last = points.last, points.count > 1 {
            let plot = Plot(points)
            let index = min(selected ?? points.count - 1, points.count - 1)
            let point = points[index]
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    if selected != nil {
                        Text(format(point)).font(.mono(16)).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                        Text(stamp(point)).font(.caption.bold())
                        Button { selected = nil } label: {
                            Image(systemName: "xmark.circle.fill").font(.title3).frame(width: 44, height: 44)
                        }.buttonStyle(.plain).accessibilityLabel("Clear selection")
                    } else {
                        Label("Drag to inspect", systemImage: "hand.draw").foregroundStyle(Palette.muted)
                        Spacer()
                        if let change = last.change(from: first) { ChangeBadge(text: change) }
                    }
                }.frame(height: 44).font(.footnote.bold())
                GeometryReader { proxy in
                    Canvas { context, size in
                        plot.draw(&context, size, small: false, selected: selected)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        let x = (value.location.x - 9) / max(1, proxy.size.width - 18)
                        selected = plot.positions.indices.min {
                            abs(plot.positions[$0].x - x) < abs(plot.positions[$1].x - x)
                        }
                    })
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(label)
                .accessibilityValue("\(stamp(point)), \(format(point))")
                .accessibilityIdentifier("history-chart")
                .accessibilityAdjustableAction { direction in
                    selected = min(points.count - 1, max(0, index + (direction == .increment ? 1 : -1)))
                }
                HStack {
                    Text(stamp(first))
                    Spacer()
                    Text(stamp(last))
                }.font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
            }
            .onChange(of: points) { _, _ in selected = nil }
        }
    }

    private func stamp(_ point: ValuePoint) -> String {
        if let first = points.first, let last = points.last,
           !Calendar.current.isDate(first.date, equalTo: last.date, toGranularity: .year) {
            return point.date.formatted(.dateTime.year().month(.abbreviated).day())
        }
        return point.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
