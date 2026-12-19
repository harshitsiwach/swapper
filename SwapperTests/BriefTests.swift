import BigInt
import XCTest
@testable import Swapper

final class BriefTests: XCTestCase {
    func testRepricingAndRecoveredDipAreDistinctFromWalletPL() throws {
        let now = Date()
        let asset = try XCTUnwrap(PulseQuery.asset("SOL"))
        func point(_ hours: Int, _ dollars: Int) -> ValuePoint {
            ValuePoint(date: now.addingTimeInterval(-Double(hours * 3600)), value: BigUInt(dollars) * BigUInt(10).power(18))
        }
        let row = try XCTUnwrap(PulseReading(asset: asset, history: [point(24, 100), point(12, 80), point(1, 99)],
                                             current: point(0, 110), period: .day, now: now))
        let holding = Holding(asset: asset, balance: WalletBalance(units: 1_250_000_000, decimals: 9))
        let move = try XCTUnwrap(BriefMove(holding, rows: [row]))
        XCTAssertEqual(move.current, 13750)
        XCTAssertEqual(move.previous, 12500)
        XCTAssertNil(BriefMove(Holding(asset: asset, balance: nil), rows: [row]))
        XCTAssertNil(BriefMove(holding, rows: []))
        let lesson = CoachRequest.briefingLesson([row])
        XCTAssertEqual(lesson.action, .pulse(PulseQuery(assets: [asset], lens: .dip)))
        XCTAssertNil(lesson.focused("transfer"))
        XCTAssertFalse(try XCTUnwrap(lesson.prompt).contains("SOL"))
    }

    func testBriefOnlyOpensReadOnlySummary() {
        for input in ["Daily brief", "Show my morning briefing", "Give me today's brief"] {
            XCTAssertEqual(CoachRequest.parse(input)?.action, .brief)
            XCTAssertNil(CoachRequest.parse(input)?.prompt)
        }
        XCTAssertNotEqual(CoachRequest.parse("brief and buy SOL")?.action, .brief)
    }
}
