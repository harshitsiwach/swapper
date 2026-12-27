import Foundation

/// Local, non-executable tool hints. The weights rank labels, never supply commands or arguments.
struct SwappyIntelligence {
    struct Hint: Decodable {
        let title, command, detail: String
    }

    private struct Router: Decodable {
        let labels: [String]
        let floor, margin: Int
        let weights: [String: [Int]]
    }

    private struct Model: Decodable {
        let version: Int
        let blocked: Set<String>
        let guide: [String: Hint]
        let router: Router
        let risk: Risk

        struct Risk: Decodable {
            let coefficients: [Double]
            let cases: [LaunchReading.Sample]
        }
    }

    static let shared: SwappyIntelligence? = {
        guard let url = Bundle.main.url(forResource: "swappy_model", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return SwappyIntelligence(data: data)
    }()

    static let commands = [
        "agents": "Agent dashboard", "alerts": "Price alerts", "appearance": "", "autopilot": "Swappy Autopilot",
        "boards": "Swappy Boards", "brief": "Daily brief", "copies": "My copies", "draft": "", "gas": "Gas tracker",
        "lab": "Strategy lab", "launch": "Launch replay", "memory": "Swappy Memory", "paper": "Paper trading",
        "perps": "Open perps", "portfolio": "My portfolio", "practice": "Practice", "pulse": "Markets",
        "quote": "Explain fees", "research": "Research", "strategies": "Browse strategies", "tracking": "", "wallet": ""
    ]
    private let model: Model
    var tools: [Hint] {
        // This exact command is independent of the frozen model's classes.
        let radar = Hint(title: "Meme Radar", command: "Meme Radar",
                         detail: "Compare mint controls with Swappy Shield and preview a round trip in USDC. No wallet or trade.")
        return (Array(model.guide.values) + [radar]).sorted { $0.title < $1.title }
    }
    let launches: [LaunchReading]

    init?(data: Data) {
        guard let model = try? JSONDecoder().decode(Model.self, from: data), model.version == 1,
              !model.blocked.isEmpty, model.guide.count == Self.commands.count,
              Self.commands.allSatisfy({ model.guide[$0.key]?.command == $0.value }) else { return nil }
        let router = model.router
        guard router.labels == (Array(Self.commands.keys) + ["other"]).sorted(),
              (210...360).contains(router.floor), (90...210).contains(router.margin),
              (1...4096).contains(router.weights.count),
              router.weights.allSatisfy({ key, votes in
                  key.range(of: #"^[a-z]{1,20}( [a-z]{1,20})?$"#, options: .regularExpression) != nil &&
                  votes.count == router.labels.count && votes.allSatisfy { (-2048...2048).contains($0) }
              }) else { return nil }
        self.model = model
        launches = model.risk.cases.compactMap { LaunchReading($0, coefficients: model.risk.coefficients) }
    }

    func suggest(_ text: String) -> (id: String, hint: Hint)? {
        guard text.utf8.count <= 180,
              text.range(of: #"[^a-zA-Z .,?!'-]"#, options: .regularExpression) == nil,
              !CoachRequest.needsTradingLimits(text), !CoachRequest.vagueReply(text) else { return nil }
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        guard (2...24).contains(words.count),
              words.allSatisfy({ $0.count <= 20 && !model.blocked.contains($0) }) else { return nil }
        for (i, word) in words.enumerated() where ["swap", "convert", "trade", "exchange", "bridge"].contains(word) {
            if i == 0 || (i == 1 && words[0] == "please") ||
                words.dropFirst(i + 1).contains(where: { ["to", "into", "for"].contains($0) }) { return nil }
        }
        let terms = Set(words).union(zip(words, words.dropFirst()).map { $0 + " " + $1 })
        let router = model.router
        var scores = Array(repeating: 0, count: router.labels.count)
        for term in terms {
            guard let votes = router.weights[term] else { continue }
            for i in scores.indices { scores[i] += votes[i] }
        }
        let top = scores.indices.sorted { scores[$0] > scores[$1] }
        let id = router.labels[top[0]]
        guard scores[top[0]] >= router.floor, scores[top[0]] - scores[top[1]] >= router.margin,
              let hint = model.guide[id] else { return nil }
        return (id, hint)
    }
}

struct LaunchReading {
    struct Sample: Decodable {
        let start, buys, sells, idle, largest: Int
        let reserve, peak, low: String
    }

    let sample: Sample
    let reserve, peak, low: Int
    let estimate: Int
    var halved: Bool { low * 2 <= reserve }
    var timestamp: String {
        Date(timeIntervalSince1970: TimeInterval(sample.start)).ISO8601Format()
            .replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: " UTC")
    }

    init?(_ sample: Sample, coefficients: [Double]) {
        guard coefficients.count == 7, coefficients.allSatisfy({ $0.isFinite && abs($0) <= 20 }),
              (1...4_102_444_800).contains(sample.start), (1...10000).contains(sample.buys),
              (0...10000).contains(sample.sells), (1...60).contains(sample.idle), (0...10000).contains(sample.largest),
              [sample.reserve, sample.peak, sample.low].allSatisfy({ s in
                  (1...12).contains(s.utf8.count) && s.utf8.allSatisfy { (48...57).contains($0) }
              }), let reserve = Int(sample.reserve), let peak = Int(sample.peak), let low = Int(sample.low),
              reserve >= 100_000_000, peak >= reserve else { return nil }
        self.sample = sample
        self.reserve = reserve
        self.peak = peak
        self.low = low
        // Use only the first minute. The later low is evidence, not a feature.
        let drawdown = (peak - reserve) * 10000 / peak
        let features = [1, log1p(Double(reserve / 1_000_000)), log1p(Double(sample.buys)), log1p(Double(sample.sells)),
                        Double(drawdown) / 10000, Double(sample.largest) / 10000, Double(sample.idle) / 60]
        let score = zip(features, coefficients).reduce(0.0) { $0 + $1.0 * $1.1 }
        estimate = Int((100 / (1 + exp(-score))).rounded())
    }

    static func amount(_ units: Int) -> String {
        if units > 0 && units < 1_000_000 { return "<0.001 SOL" }
        return Amounts.fromUnits(String((units + 500_000) / 1_000_000), decimals: 3) + " SOL"
    }
}
