import XCTest
@testable import Swapper

final class BoardTests: XCTestCase {
    func testAssistantCanChooseOnlyTheChartLensForAnOpenQuestion() async throws {
        let example = "Build me a dashboard tracking BTC, ETH and SOL, including daily price changes, volume and market sentiment."
        let command = try XCTUnwrap(CoachRequest.parse(example))
        XCTAssertEqual(command.action, .boards(MarketBoard(sections: [.volume, .sentiment])))
        XCTAssertNil(command.prompt)
        let response = try await Swappy.coach(command)
        XCTAssertEqual(response.action, command.action)
        let request = try XCTUnwrap(CoachRequest.parse("How risky is SOL this week, build a board"))
        let sol = try XCTUnwrap(PulseQuery.asset("SOL"))
        XCTAssertEqual(request.focused("range"), .boards(MarketBoard(assets: [sol], period: .week, lens: .range)))
        XCTAssertNil(request.focused("send"))
        for text in ["Build a board for DOGE", "BTC news and send 1 ETH", "Show a board and create an alert"] {
            guard case .help = CoachRequest.parse(text)?.action else { return XCTFail(text) }
        }
    }

    func testBuildsOnlyRequestedModulesInOrderAndCanReuseMarketContext() throws {
        let sol = try XCTUnwrap(PulseQuery.asset("SOL"))
        let eth = try XCTUnwrap(PulseQuery.asset("ETH"))
        let text = "make me a weekly board for sol, ethereum and sol with news and sentiment."
        let board = MarketBoard(assets: [sol, eth], period: .week, sections: [.news, .sentiment])
        XCTAssertEqual(BoardIntent.parse(text, previous: nil), .preview(board, chooseLens: false))
        XCTAssertEqual(BoardIntent.parse("make this a board with stories & mood", previous: PulseQuery(assets: [sol, eth], period: .week)),
                       .preview(board, chooseLens: false))
        XCTAssertEqual(BoardIntent.parse("what is trending", previous: nil),
                       .preview(MarketBoard(sections: [.trending], intelFirst: true), chooseLens: false))
        XCTAssertEqual(BoardIntent.parse("my boards", previous: nil), .open)
        XCTAssertEqual(CoachRequest.parse("Show me my boards.")?.action, .boards(nil))
        XCTAssertEqual(CoachRequest.parse("Weekly board: SOL & ETH with news and sentiment")?.action, .boards(board))
        XCTAssertEqual(CoachRequest.parse("Live SOL board: weekly change and 24-hour volume")?.action,
                       .boards(MarketBoard(assets: [sol], period: .week, sections: [.volume])))
        XCTAssertEqual(CoachRequest.parse("Show the stablecoins board with prices only")?.action,
                       .boards(MarketBoard(assets: Array(PulseQuery.supported.suffix(2)), sections: [])))
    }

    func testRefusesUnknownMarketsMixedActionsAndAmbiguousWindows() {
        for text in ["board for doge", "news and swap 1 sol", "board for it", "weekly board for eth today",
                     "board with my private key", "alert me about trending tokens", "save a board for btc"] {
            XCTAssertEqual(BoardIntent.parse(text, previous: nil), .invalid, text)
        }
        XCTAssertNil(BoardIntent.parse("compare btc and sol this week", previous: nil))
    }

    func testSavedLayoutRoundTripRenameDeleteAndStaleEdit() throws {
        let one = SavedBoard(name: "Morning", board: MarketBoard(period: .week, lens: .dip, sections: [.news, .volume], intelFirst: true))
        let two = SavedBoard(name: "Evening", board: MarketBoard(sections: []))
        let library = try XCTUnwrap(BoardLibrary().saving(one)?.saving(two))
        XCTAssertEqual(BoardLibrary.restore(try library.encode())?.entries, [two, one])
        XCTAssertNil(library.saving(SavedBoard(name: "MORNING", board: two.board)))
        let renamed = SavedBoard(name: "Breakfast", board: one.board)
        let edited = try XCTUnwrap(library.saving(renamed, replacing: one))
        XCTAssertEqual(edited.removing(renamed).entries, [two])
        XCTAssertNil(edited.saving(one, replacing: one))
        XCTAssertEqual(library.entries, [two, one])
    }

    func testRejectsDamagedOrUnsupportedSavedLayoutsWithoutPartialRestore() throws {
        let library = try XCTUnwrap(BoardLibrary().saving(SavedBoard(name: "Mix", board: MarketBoard())))
        let text = String(decoding: try library.encode(), as: UTF8.self)
        for replacement in ["bogus", "solana.sol"] {
            XCTAssertNil(BoardLibrary.restore(Data(text.replacingOccurrences(of: "bitcoin.btc", with: replacement).utf8)))
        }
        XCTAssertNil(BoardLibrary.restore(Data("not json".utf8)))
        XCTAssertNil(library.saving(SavedBoard(name: "Empty", board: MarketBoard(assets: []))))
        XCTAssertNil(library.saving(SavedBoard(name: "Long", board: MarketBoard(period: .year))))
        XCTAssertNil(library.saving(SavedBoard(name: "Bad", board: MarketBoard(sections: [.trending, .trending]))))
        XCTAssertEqual(BoardLibrary.restore(nil), BoardLibrary())
    }
}
