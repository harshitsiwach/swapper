import XCTest
@testable import Swapper

final class MemeRadarTests: XCTestCase {
    private let mint = "8qbHbw2BbbTHBW1sbeqakYXVKRQM8Ne7pLK7m6CVfeR"
    private let other = "CktRuQ2mttgRGkXJtyksdKHjUdc2C4TgDzyB98oEzy8"
    private let usd = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"

    func testOnlyExactRadarCommandsOpenTheReadOnlyTool() throws {
        let tool = try XCTUnwrap(SwappyIntelligence.shared?.tools.first { $0.title == "Meme Radar" })
        for text in [tool.command, "Show me meme coins", "Open meme radar", "New Solana tokens", "Exit preview",
                     "Open Swappy Shield", "Show me Swappy Shield"] {
            let request = try XCTUnwrap(CoachRequest.parse(text))
            XCTAssertEqual(request.action, .radar)
            XCTAssertNil(request.prompt)
            XCTAssertThrowsError(try SwappyRequest(text))
        }
        for text in ["Exit preview then send SOL", "Meme Radar \(mint)", "Open meme radar and buy BTC", "Swappy Shield then buy BTC"] {
            XCTAssertNotEqual(CoachRequest.parse(text)?.action, .radar)
        }
    }

    func testTickerAndMintAreDistinctAndCannotAddQueryParameters() {
        XCTAssertEqual(Radar.query(" $bean "), "BEAN")
        XCTAssertEqual(Radar.query(mint), mint)
        for text in [usd, String(repeating: "1", count: 32), String(repeating: "z", count: 44),
                     "\(mint),\(other)", "\(mint)&taker=x", "send SOL"] {
            XCTAssertNil(Radar.query(text))
            XCTAssertNil(RadarFeed.search(text).path)
        }
    }

    func testCorruptedStorageIsUnavailableAndDoesNotMakeARequest() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defer { defaults.removeObject(forKey: Radar.key) }
        defaults.set([mint, mint], forKey: Radar.key)
        XCTAssertNil(Radar.saved(defaults))
        XCTAssertNil(RadarFeed.saved([mint, mint]).path)
        defaults.set([other, mint], forKey: Radar.key)
        XCTAssertEqual(Radar.saved(defaults), [other, mint])
    }

    func testReportedGraduationAndFirstPoolAgeRequireTheirOwnCurrentEvidence() throws {
        let checked = try Date("2026-12-25T12:00:00Z", strategy: .iso8601)
        let row = """
        {"id":"\(mint)","name":"Test Bean","symbol":"BEAN","launchpad":"pump.fun","decimals":6,
         "tokenProgram":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb","updatedAt":"2026-12-25T12:00:00Z",
         "firstPool":{"id":"\(other)","createdAt":"2026-11-25T12:00:00Z"},"createdAt":"2026-11-21T12:00:00Z",
         "graduatedAt":"2026-12-18T12:00:00Z","graduatedPool":"\(other)","audit":{"devBalancePercentage":0},"mcap":123.45}
        """
        let raw = Data("[\(row)]".utf8)
        let token = try XCTUnwrap(RadarFeed.graduated.rows(raw, at: checked).first)
        XCTAssertEqual(try RadarFeed.older.rows(raw, at: checked), [token])
        XCTAssertEqual(token.creator, 0)
        XCTAssertEqual(token.cap, 123.45)
        XCTAssertEqual(token.firstPoolId, other)
        XCTAssertEqual(token.graduatedPoolId, other)
        XCTAssertNotEqual(token.created, token.pool)
        XCTAssertEqual(try RadarFeed.search("name:test bean").rows(raw, at: checked), [token])
        XCTAssertEqual(RadarFeed.search("name:Test Bean").path, "/tokens/v2/search?query=Test%20Bean")
        XCTAssertNil(RadarFeed.search("name:\(mint)").path)
        XCTAssertNil(RadarFeed.search("name:Test&amount=1").path)
        XCTAssertNil(RadarFeed.paper.path)
        for (key, value) in [(other, mint), ("12-18", "12-17"), ("graduatedAt", "unknown"),
                             ("11-25", "12-19"), ("12-18", "12-26"), ("12-25", "12-24")] {
            let data = Data("[\(row.replacingOccurrences(of: key, with: value))]".utf8)
            XCTAssertTrue(try RadarFeed.graduated.rows(data, at: checked).isEmpty)
        }
        let younger = Data("[\(row.replacingOccurrences(of: "11-25", with: "11-26"))]".utf8)
        XCTAssertTrue(try RadarFeed.older.rows(younger, at: checked).isEmpty)
    }

    func testSeparatesDuplicateTickersAndPreservesMissingAuditAndVolume() throws {
        let now = try Date("2026-12-25T12:00:01Z", strategy: .iso8601)
        let row = """
        {"id":"\(mint)","symbol":"$BEAN","decimals":6,"launchpad":"pump.fun",
         "tokenProgram":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb","usdPrice":1.340000001e-9,
         "updatedAt":"2026-12-25T12:00:00.000001234Z","organicScore":72.93,
         "stats1h":{"numBuys":0,"buyVolume":3,"priceChange":-0.25},
         "audit":{"topHoldersPercentage":112,"freezeAuthorityDisabled":false}}
        """
        let data = Data("[null,\(row),\(row),\(row.replacingOccurrences(of: mint, with: other))]".utf8)
        let rows = try RadarFeed.search("BEAN").rows(data, at: now)
        XCTAssertEqual(rows.map(\.id), [mint, other])
        XCTAssertEqual(try RadarFeed.saved([other]).rows(data, at: now).map(\.id), [other])
        let token = try XCTUnwrap(rows.first)
        XCTAssertEqual(token.price, Decimal(string: "0.000000001340000001"))
        XCTAssertEqual(token.buys, 0)
        XCTAssertNil(token.volume)
        XCTAssertNil(token.concentration)
        XCTAssertEqual(token.mintControl, "Unknown")
        XCTAssertEqual(token.freezeControl, "Active")
        XCTAssertEqual(Radar.percent(token.move), "-0.25%")
        XCTAssertEqual(token.score, Decimal(string: "72.93"))
        XCTAssertFalse(token.stale(now))
        XCTAssertTrue(token.stale(now.addingTimeInterval(301)))
        XCTAssertNil(try RadarFeed.recent.rows(data, at: now.addingTimeInterval(-2)).first?.updated)
        XCTAssertNil(AssetRegistry.asset(id: "solana." + mint))
    }

    func testJupiterFlagIsReportedByPresenceNotTruthiness() throws {
        let data = Data("""
        [{"id":"\(mint)","symbol":"BEAN","decimals":6,"launchpad":"pump.fun",
          "tokenProgram":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb","audit":{"isSus":false},"isVerified":true}]
        """.utf8)
        let token = try XCTUnwrap(RadarFeed.recent.rows(data, at: now).first)
        XCTAssertTrue(token.flagged)
        XCTAssertEqual(token.verification(now), "Verification unknown")
    }

    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private var account: String {
        """
        {"jsonrpc":"2.0","id":"getAccountInfo","result":{"context":{"slot":441},"value":{
        "executable":false,"owner":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb","space":350,
        "data":{"space":350,"program":"spl-token-2022","parsed":{"type":"mint","info":{
        "isInitialized":true,"decimals":6,"supply":"18446744073709551615","mintAuthority":"\(other)","freezeAuthority":null,
        "extensions":[{"extension":"transferHook"},{"extension":"tokenMetadata"},{"extension":"futureType"}]}}}}}}
        """
    }

    private func shieldToken() throws -> RadarToken {
        let data = Data("""
        [{"id":"\(mint)","symbol":"BEAN","decimals":6,"launchpad":"pump.fun","updatedAt":"\(now.ISO8601Format())",
          "tokenProgram":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb","audit":{"freezeAuthorityDisabled":false}}]
        """.utf8)
        return try XCTUnwrap(RadarFeed.recent.rows(data, at: now).first)
    }

    func testShieldReadsOnlyTheFinalizedMintAndItsSlot() async throws {
        let token = try shieldToken()
        var calls: [NSDictionary] = []
        let result = try await RadarShield.check(token, now: { now }) { body in
            calls.append(try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? NSDictionary))
            return Data((calls.count == 1 ? account : #"{"jsonrpc":"2.0","id":"getBlockTime","result":1790000000}"#).utf8)
        }
        XCTAssertEqual(calls, [
            ["jsonrpc": "2.0", "id": "getAccountInfo", "method": "getAccountInfo",
             "params": [mint, ["commitment": "finalized", "encoding": "jsonParsed"]] as [Any]],
            ["jsonrpc": "2.0", "id": "getBlockTime", "method": "getBlockTime", "params": [441]]
        ])
        XCTAssertEqual(result.mintControl, "Active")
        XCTAssertEqual(result.freezeControl, "Disabled")
        XCTAssertEqual(result.supply, "18446744073709.551615")
        XCTAssertEqual(result.program, "Token-2022")
        XCTAssertEqual(result.metadata, "Metadata on mint")
        XCTAssertEqual(result.extensions, ["transferHook", "unreviewed"])
        XCTAssertTrue(result.conflict(token))
        XCTAssertNil(result.blocked)
        XCTAssertTrue(result.stale(now.addingTimeInterval(300)))
        XCTAssertTrue(result.stale(now.addingTimeInterval(-1)))
    }

    func testShieldRejectsIncompleteAccountsAndStaleSlotsAndSurfacesMismatches() async throws {
        let token = try shieldToken()
        func check(_ value: String, seconds: Int = 1_790_000_000) async throws -> RadarShield {
            try await RadarShield.check(token, now: { now }) { body in
                if String(decoding: body, as: UTF8.self).contains("getAccountInfo") { return Data(value.utf8) }
                return Data(#"{"jsonrpc":"2.0","id":"getBlockTime","result":\#(seconds)}"#.utf8)
            }
        }
        for (a, b) in [("getAccountInfo", "other"), ("freezeAuthority", "absent"), (other, "bad"),
                       ("isInitialized", "other"), ("spl-token-2022", "spl-token"), ("\"mint\"", "\"account\""),
                       ("18446744073709551615", "18446744073709551616"), ("extensions", "missing"),
                       ("futureType", "transferHook"), ("futureType", " "),
                       ("\"executable\":false", "\"executable\":true")] {
            let result = try? await check(account.replacingOccurrences(of: a, with: b))
            XCTAssertNil(result, a)
        }
        for seconds in [1_789_999_700, 1_790_000_001] {
            let result = try? await check(account, seconds: seconds)
            XCTAssertNil(result)
        }
        for (a, b) in [("\"decimals\":6", "\"decimals\":9"), ("transferHook", "nonTransferable")] {
            let result = try await check(account.replacingOccurrences(of: a, with: b))
            XCTAssertNotNil(result.blocked)
        }
        let stale = try? await RadarShield.check(token, now: { now.addingTimeInterval(300) }) { _ in
            XCTFail("Stale tokens must not trigger a request"); return Data()
        }
        XCTAssertNil(stale)
    }

    private func previewClient(transaction: String = "null") -> RadarClient {
        let host = "https://api.jup.ag/swap/v2/order?"
        let entry = "inputMint=\(usd)&outputMint=\(mint)&amount=25000000"
        let exit = "inputMint=\(mint)&outputMint=\(usd)&amount=9007199254740993"
        return RadarClient(interval: 0, fetch: { [mint, usd] url in
            let first = url.absoluteString == host + entry
            guard first || url.absoluteString == host + exit else { throw URLError(.badURL) }
            return Data("""
            {"inputMint":"\(first ? usd : mint)","outputMint":"\(first ? mint : usd)",
             "inAmount":"\(first ? "25000000" : "9007199254740993")","outAmount":"\(first ? "9007199254740993" : "24123456")",
             "mode":"ultra","swapMode":"ExactIn","router":"metis","transaction":\(first ? "null" : transaction)}
            """.utf8)
        })
    }

    func testReturnUsesExactBaseUnitsAndNeverAWallet() async throws {
        let result = try await previewClient().preview(mint, size: 25)
        XCTAssertEqual(result.returned, "24.123456")
        XCTAssertEqual(result.difference, "-0.876544")
        XCTAssertEqual(result.change, "-3.51%")
        XCTAssertEqual(Amounts.fromUnits(result.units, decimals: 6), "9007199254.740993")
    }

    @MainActor
    func testPaperUsesStoredUnitsAndRejectsExpiredPreviewsAndDamagedStorage() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defer { defaults.removeObject(forKey: RadarPaperBook.key) }
        let checked = Date()
        let data = Data("""
        [{"id":"\(mint)","symbol":"BEAN","decimals":6,"updatedAt":"\(checked.ISO8601Format())",
          "tokenProgram":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb"}]
        """.utf8)
        let token = try XCTUnwrap(RadarFeed.search(mint).rows(data, at: checked).first)
        let preview = try await previewClient().preview(mint, size: 25)
        XCTAssertNil(RadarPosition(token, preview: preview, now: preview.expires))
        let book = RadarPaperBook(defaults: defaults)
        book.track(token, preview: preview)
        let restored = RadarPaperBook(defaults: defaults)
        let entry = try XCTUnwrap(restored.entries?.first)
        XCTAssertEqual(entry.units, "9007199254740993")
        let account = self.account
        let client = RadarClient(interval: 0, solana: { body in
            if String(decoding: body, as: UTF8.self).contains("getAccountInfo") { return Data(account.utf8) }
            return Data(#"{"jsonrpc":"2.0","id":"getBlockTime","result":\#(Int(checked.timeIntervalSince1970))}"#.utf8)
        }) { [mint, usd] url in
            if url.absoluteString == "https://api.jup.ag/tokens/v2/search?query=\(mint)" { return data }
            XCTAssertEqual(url.absoluteString, "https://api.jup.ag/swap/v2/order?inputMint=\(mint)&outputMint=\(usd)&amount=9007199254740993")
            return Data("""
            {"inputMint":"\(mint)","outputMint":"\(usd)","inAmount":"9007199254740993","outAmount":"26000001",
             "mode":"ultra","swapMode":"ExactIn","router":"metis","transaction":null}
            """.utf8)
        }
        let exit = try await client.paperExit(entry)
        XCTAssertEqual(exit.difference, "+1.000001")
        defaults.set(try JSONEncoder().encode([entry, entry]), forKey: RadarPaperBook.key)
        restored.remove(entry)
        let broken = RadarPaperBook(defaults: defaults)
        XCTAssertNil(broken.entries)
        broken.resetUnreadable()
        XCTAssertEqual(broken.entries, [])
    }

    func testRefusesTransactionInsteadOfReturningAValue() async throws {
        do {
            _ = try await previewClient(transaction: "\"unsigned\"").preview(mint, size: 25)
            XCTFail("A transaction must not be accepted as a price check")
        } catch RadarError.exit {}
    }
}
