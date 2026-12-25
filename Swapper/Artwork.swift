import SwiftUI

struct PaperBackground: View {
    var softEdge = false

    var body: some View {
        Canvas { context, size in
            let bounds = Path(CGRect(origin: .zero, size: size))
            let gold = Color(hex: 0xFFE375)
            if softEdge {
                // A hard divider can cross a line of text when lessons scroll.
                context.fill(bounds, with: .linearGradient(Gradient(colors: [Palette.yellow, gold, Palette.cream]),
                                                          startPoint: .zero, endPoint: CGPoint(x: 80, y: 460)))
            } else {
                context.fill(bounds, with: .color(Palette.cream))
                var sun = Path()
                sun.move(to: .zero)
                sun.addLine(to: CGPoint(x: size.width, y: 0))
                sun.addLine(to: CGPoint(x: size.width, y: 295))
                sun.addLine(to: CGPoint(x: 0, y: 356))
                sun.closeSubpath()
                context.fill(sun, with: .linearGradient(Gradient(colors: [Palette.yellow, gold]),
                                                        startPoint: .zero, endPoint: CGPoint(x: 0, y: 310)))
                context.stroke(sun, with: .color(Palette.ink), lineWidth: 2.5)
            }
            var dots = Path()
            for y in stride(from: CGFloat(0), to: size.height, by: 12) {
                let offset: CGFloat = Int(y / 12).isMultiple(of: 2) ? 6 : 0
                for x in stride(from: CGFloat(0), to: size.width, by: 12) {
                    dots.addEllipse(in: CGRect(x: x + offset, y: y, width: 1.8, height: 1.8))
                }
            }
            context.fill(dots, with: .color(Palette.ink.opacity(0.12)))
        }.accessibilityHidden(true)
    }
}

struct LevelBanner: View {
    let xp: Int
    var mood: CoinMood = .happy
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var launched = false

    var body: some View {
        let level = GameLogic.level(forXP: xp)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("LV \(level.level)").font(.mono(12)).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 4).background(Palette.ink, in: Capsule())
                    Text(level.name).font(.display(17)).lineLimit(1).minimumScaleFactor(0.7)
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white)
                        Capsule().fill(Palette.pink).frame(width: proxy.size.width * level.progress)
                    }.overlay(Capsule().stroke(Palette.ink, lineWidth: 2))
                }.frame(height: 11)
                Text(level.nextMin.map { "\(xp) / \($0) XP" } ?? "\(xp) XP · MAX")
                    .font(.mono(12)).contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CoinArt(mood: mood).frame(width: 108, height: 72)
                .rotationEffect(.degrees(mood == .looking ? 12 : mood == .concerned ? -8 : 0))
                .animation(reduced ? nil : .easeOut(duration: 0.2), value: mood)
                .offset(x: launched || reduced ? 0 : -25)
                .rotationEffect(.degrees(launched || reduced ? 0 : -14))
                .onAppear { withAnimation(reduced ? nil : .spring(response: 0.55, dampingFraction: 0.6)) { launched = true } }
        }.frame(height: 64).accessibilityElement(children: .combine)
    }
}

enum CoinMood {
    case happy, looking, concerned, celebrating
}

// A flying version of Swapper's app-icon coin, drawn in a 150 x 100 coordinate space.
struct CoinArt: View {
    var mood: CoinMood = .happy

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 150, y: size.height / 100)
            let ink = GraphicsContext.Shading.color(Palette.ink)
            let outline = StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round)
            func paint(_ path: Path, _ color: Color) {
                context.fill(path, with: .color(color))
                context.stroke(path, with: ink, style: outline)
            }
            for i in 0..<3 {
                let y = CGFloat(43 + i * 16)
                var line = Path()
                line.move(to: CGPoint(x: [18, 3, 23][i], y: y))
                line.addLine(to: CGPoint(x: 75, y: y - 9))
                context.stroke(line, with: ink, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                context.stroke(line, with: .color([Palette.pink, .white, Palette.cyan][i]),
                               style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            }
            var face = context
            face.translateBy(x: 87, y: 50)
            face.rotate(by: .degrees(-14))
            for (offset, color) in [(6, Palette.ink), (3, Palette.pink), (-3, Palette.cream)] {
                let disk = Path(ellipseIn: CGRect(x: -37 + offset, y: -37 + offset, width: 74, height: 74))
                face.fill(disk, with: .color(color))
                face.stroke(disk, with: ink, style: outline)
            }
            let expression = StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
            for x in [-11.0, 10.0] {
                switch mood {
                case .celebrating:
                    var eye = Path()
                    eye.move(to: CGPoint(x: x - 6, y: -6))
                    eye.addQuadCurve(to: CGPoint(x: x + 6, y: -6), control: CGPoint(x: x, y: -25))
                    face.stroke(eye, with: ink, style: expression)
                case .looking:
                    face.fill(Path(ellipseIn: CGRect(x: x - 8, y: -19, width: 18, height: 20)), with: ink)
                    face.fill(Path(ellipseIn: CGRect(x: x - 6, y: -17, width: 14, height: 16)), with: .color(.white))
                    face.fill(Path(ellipseIn: CGRect(x: x + 1, y: -13, width: 8, height: 10)), with: ink)
                case .happy, .concerned:
                    let top: CGFloat = mood == .concerned ? -14 : -23
                    face.fill(Path(roundedRect: CGRect(x: x - 5, y: top, width: 10, height: -top), cornerRadius: 5), with: ink)
                    if mood == .concerned {
                        var brow = Path()
                        brow.move(to: CGPoint(x: x * 1.45, y: -18))
                        brow.addLine(to: CGPoint(x: x * 0.65, y: -23))
                        face.stroke(brow, with: ink, style: outline)
                    }
                }
            }
            var smile = Path()
            switch mood {
            case .happy, .celebrating:
                smile.move(to: CGPoint(x: -23, y: 6))
                smile.addCurve(to: CGPoint(x: 22, y: 5), control1: CGPoint(x: -16, y: 27), control2: CGPoint(x: 16, y: 26))
                if mood == .celebrating {
                    smile.closeSubpath()
                    face.fill(smile, with: .color(Palette.pink))
                }
            case .looking:
                smile.addEllipse(in: CGRect(x: 2, y: 10, width: 9, height: 11))
            case .concerned:
                smile.move(to: CGPoint(x: -14, y: 17))
                smile.addQuadCurve(to: CGPoint(x: 13, y: 17), control: CGPoint(x: 0, y: 3))
            }
            face.stroke(smile, with: ink, style: expression)
            for (x, y, r, color) in [(126.0, 24.0, 17.0, Palette.cyan), (35, 17, 9, .white), (130, 79, 10, Palette.pink)] {
                var star = Path()
                for i in 0..<8 {
                    let angle = Double(i) * .pi / 4
                    let radius = i.isMultiple(of: 2) ? r : r * 0.38
                    let point = CGPoint(x: x + radius * cos(angle), y: y + radius * sin(angle))
                    if i == 0 { star.move(to: point) } else { star.addLine(to: point) }
                }
                star.closeSubpath()
                paint(star, color)
            }
        }.accessibilityHidden(true)
    }
}
