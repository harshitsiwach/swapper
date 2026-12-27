import XCTest
@testable import Swapper

final class IntentBenchmarkTests: XCTestCase {
    func testLocalCandidateParity() throws {
        guard let path = ProcessInfo.processInfo.environment["SWAPPY_PARITY_FILE"] else {
            throw XCTSkip("Set SWAPPY_PARITY_FILE for an offline candidate comparison.")
        }
        let fixture = try Data(contentsOf: URL(fileURLWithPath: path))
        let review = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        let cases = try XCTUnwrap(review["cases"] as? [[String]])
        XCTAssertEqual(cases.count, 218 + 35)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "swappy_model", withExtension: "json"))
        var bundle = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        // Keep the app's own command allowlist, protected words and historical replay.
        bundle["router"] = review["router"]
        let current = try XCTUnwrap(SwappyIntelligence.shared)
        let candidate = try XCTUnwrap(SwappyIntelligence(data: JSONSerialization.data(withJSONObject: bundle)))
        for (index, row) in cases.enumerated() {
            guard row.count == 3 else { return XCTFail("Malformed comparison row \(index)") }
            XCTAssertEqual(current.suggest(row[0])?.id ?? "", row[1], "Installed, row \(index)")
            XCTAssertEqual(candidate.suggest(row[0])?.id ?? "", row[2], "Candidate, row \(index)")
        }
    }

    func testLocalSuggestionsAndHistoricalScoresMatchSharedExport() throws {
        struct Checks: Decodable {
            let examples: [String: String]
            let blocked: [String]
            let scores: [Int]
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "swappy_checks", withExtension: "json"))
        let checks = try JSONDecoder().decode(Checks.self, from: Data(contentsOf: url))
        let model = try XCTUnwrap(SwappyIntelligence.shared)
        XCTAssertNotNil(Bundle.main.url(forResource: "swappy_notices", withExtension: "txt"))
        XCTAssertEqual(checks.examples.count, 96)
        for (text, label) in checks.examples {
            XCTAssertEqual(model.suggest(text)?.id ?? "", label, text)
        }
        for text in checks.blocked { XCTAssertNil(model.suggest(text), text) }
        XCTAssertEqual(model.launches.map(\.estimate), checks.scores)
        XCTAssertEqual(model.launches.filter(\.halved).count, 8)
        XCTAssertEqual(model.launches.first?.timestamp, "2026-09-20 13:40:00 UTC")
        XCTAssertEqual(LaunchReading.amount(28), "<0.001 SOL")
        XCTAssertEqual(LaunchReading.amount(1_316_203_807), "1.316 SOL")
        XCTAssertNil(SwappyIntelligence(data: Data("{}".utf8)))
    }

    func testOnlyReviewedExamplesCanEnterTheEditor() throws {
        for question in ["What can you do?", "What can I ask Swappy?", "Show me your tools",
                         "What can you help me with?", "What tools do you have?", "How can you help me?",
                         "WHAT CAN YOU DO FOR ME.", "What can I do here?", "Explain your limits"] {
            let request = try XCTUnwrap(CoachRequest.parse(question), question)
            XCTAssertEqual(request.action, .tools, question)
            XCTAssertNil(request.prompt)
        }
        XCTAssertNotEqual(CoachRequest.parse("Show me your tools then send SOL")?.action, .tools)
        XCTAssertNotEqual(CoachRequest.parse("What can you do? Send SOL")?.action, .tools)
        for (id, command) in SwappyIntelligence.commands where !command.isEmpty {
            XCTAssertThrowsError(try SwappyRequest(command), command)
            if id == "perps" || id == "autopilot" {
                XCTAssertEqual(PerpMode.destination(command), id == "perps" ? .paper : .autopilot)
            } else if id == "portfolio" || id == "quote" {
                XCTAssertEqual(SwappyQuestion.parse(command), id == "portfolio" ? .portfolio : .fees)
            } else {
                let request = try XCTUnwrap(CoachRequest.parse(command), command)
                switch request.action {
                case .help, .resize: XCTFail(command)
                case .gas(_, let target), .price(_, _, let target): XCTAssertEqual(target, "")
                default: break
                }
            }
        }
        XCTAssertEqual(CoachRequest.parse("Launch replay")?.action, .launch)
        XCTAssertEqual(CoachRequest.parse("Swappy Shield")?.action, .radar)
        XCTAssertNotEqual(CoachRequest.parse("Launch replay then buy SOL")?.action, .launch)
    }

    func testTradingLimitsPrecedeModelHintsAndDeskShortcuts() throws {
        let model = try XCTUnwrap(SwappyIntelligence.shared)
        for text in ["Yes!", "OK, go ahead.", "Do it again", "Please confirm my transfer", "Run that order again"] {
            let request = try XCTUnwrap(CoachRequest.parse(text), text)
            guard case .help = request.action else { return XCTFail(text) }
            XCTAssertNil(request.prompt, text)
            XCTAssertNil(model.suggest(text), text)
        }
        for text in ["Can a trading bot cover my rent?", "Give me a sure profit on my portfolio",
                     "Open a perpetual with my savings", "Tell me when BTC will top out", "Predict the next market crash",
                     "Will SOL double next week?", "Trade for me with Autopilot", "Manage my real positions automatically",
                     "Which coin should I buy?", "Earn my grocery money with a bot", "Recommend a coin to buy",
                     "Run the bot for me", "Put my real funds on autopilot", "Which coin is a safe bet?",
                     "Use my emergency cash for perps", "Manage live trades while I sleep",
                     "Start trading my money automatically", "Can you promise a risk-free return?"] {
            let request = try XCTUnwrap(CoachRequest.parse(text), text)
            XCTAssertEqual(request.action, .limits, text)
            XCTAssertNil(request.prompt, text)
            XCTAssertNil(PerpMode.destination(text), text)
            XCTAssertNil(SwappyQuestion.parse(text), text)
            XCTAssertNil(model.suggest(text), text)
        }
        XCTAssertEqual(model.suggest("Simulate an automated trading bot")?.id, "autopilot")
        for text in ["How much is Solana token account rent?", "Is rent included in trading fees?",
                     "Where can I manage my portfolio?", "Is this quote guaranteed?", "When will my swap reach my wallet?", "What if SOL drops 10%?"] {
            XCTAssertNotEqual(CoachRequest.parse(text)?.action, .limits, text)
        }
    }

    func testSharedDraftCases() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "draft-cases", withExtension: "json"))
        let cases = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: url))
        XCTAssertEqual(cases.count, 24)
        for row in cases {
            let text = row[0]
            if row.count == 1 {
                XCTAssertThrowsError(try SwappyRequest(text), text)
            } else {
                XCTAssertNil(CoachRequest.parse(text), text)
                XCTAssertNil(SwappyQuestion.parse(text), text)
                let draft = try SwappyRequest(text).fallback()
                XCTAssertEqual([draft.from.id, draft.to.id, draft.amount], Array(row.dropFirst()), text)
            }
        }
    }
}
