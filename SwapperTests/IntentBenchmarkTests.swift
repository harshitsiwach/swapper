import XCTest
@testable import Swapper

final class IntentBenchmarkTests: XCTestCase {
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
