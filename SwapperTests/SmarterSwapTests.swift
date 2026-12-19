import XCTest
@testable import Swapper

final class SmarterSwapTests: XCTestCase {
    func testAssistantAnswersOnlyExplicitQuestionsAndWithholdsPartialTotals() throws {
        XCTAssertEqual(SwappyQuestion.parse("How much Bitcoin do I own?"), .balance("BTC"))
        XCTAssertNil(SwappyQuestion.parse("Show my portfolio then send 1 ETH"))
        let eth = try XCTUnwrap(AssetRegistry.asset(id: "ethereum.eth"))
        let usd = try XCTUnwrap(AssetRegistry.asset(id: "base.usdc"))
        let rows = [Holding(asset: usd, balance: WalletBalance(units: 2_000_000, decimals: 6)),
                    Holding(asset: eth, balance: WalletBalance(units: 500_000_000_000_000, decimals: 18))]
        let rates = MarketSnapshot(rates: ["USD": "1", "ETH": "0.0005", "USDC": "1"], checkedAt: now)
        XCTAssertEqual(SwappyAnswer.portfolio(.portfolio, rows: rows, prices: rates, now: now).title, "Estimated value: $3.00")
        XCTAssertEqual(SwappyAnswer.portfolio(.largestNetwork, rows: rows, prices: rates, now: now).title, "Highest value: Base")
        XCTAssertEqual(SwappyAnswer.portfolio(.stablecoins, rows: rows, prices: rates, now: now).lines.count, 1)
        let partial = [rows[0], Holding(asset: eth, balance: nil)]
        XCTAssertEqual(SwappyAnswer.portfolio(.largestNetwork, rows: partial, prices: rates, now: now).title, "No network ranking")
        XCTAssertEqual(SwappyAnswer.portfolio(.portfolio, rows: rows, prices: rates, now: now.addingTimeInterval(91)).title,
                       "Incomplete balance check")
    }

    func testExplanationsDoNotInferDeliveryOrReuseExpiredQuotes() throws {
        let q = try quote()
        let lines = SwappyAnswer.quote(q, fees: false, now: now).lines.joined()
        XCTAssertTrue(lines.contains("1995.000001 USDC") && lines.contains("fee in ETH"))
        XCTAssertTrue(SwappyAnswer.quote(q, fees: true, now: now.addingTimeInterval(600)).lines.isEmpty)
        let pending = SwappyAnswer.order(status: "awaiting_deposit", pendingPayment: true, refreshFailed: true)
        XCTAssertTrue(pending.lines[0].contains("Don't pay twice") && pending.note.contains("failed"))
        XCTAssertTrue(SwappyAnswer.order(status: "refunded", pendingPayment: false, refreshFailed: false)
            .lines[0].contains("not a delivery"))
    }

    func testDeviceExtractionOrSimulatorFallback() async throws {
        #if canImport(FoundationModels) && !targetEnvironment(simulator)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_LOCAL_MODEL"] == "1")
        guard #available(iOS 26.0, *) else { throw XCTSkip("Foundation Models needs iOS 26") }
        let request = try SwappyRequest(SwappyRequest.example)
        let response = try await Swappy.extract(request)
        XCTAssertEqual(response, request.draft)
        #else
        let result = try await Swappy.prepare(SwappyRequest.example)
        XCTAssertEqual(result.engine, "Local commands")
        XCTAssertEqual(result.draft.amount, "100")
        #endif
    }

    func testRateProviders() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_RATES"] == "1")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for network in FeeNetwork.all {
                group.addTask {
                    do {
                        let value = try await ChainRPC.feeRate(network.id)
                        if network.id != "solana" { XCTAssertGreaterThan(value, 0, network.id) }
                    } catch { XCTFail("Rate provider \(network.id): \(error)") }
                }
            }
            try await group.waitForAll()
        }
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func quote() throws -> QuoteResponse {
        let expiry = now.addingTimeInterval(600).ISO8601Format()
        func entry(_ venue: String, _ output: String, input: String = "1", status: String = "quoted") -> String {
            """
            {"best":false,"status":"\(status)","quote":{"from":"ethereum.eth","to":"base.usdc",
            "amount_in":"\(input)","estimated_amount_out":"\(output)","expires_at":"\(expiry)",
            "route":[{"type":"venue","venue":"\(venue)","from":"ethereum.eth","to":"base.usdc"}]}}
            """
        }
        let data = """
        {"id":"selected","from":"ethereum.eth","to":"base.usdc","amount_in":"1.0",
        "estimated_amount_out":"1995.000001","expires_at":"\(expiry)",
        "route":[{"type":"venue","venue":"winner","from":"ethereum.eth","to":"base.usdc"}],
        "quote_candidates":{"single_hop":{"candidates":[null,{"status":"failed"},
        \(entry("relay", "1995")), \(entry("relay", "1995")), \(entry("bad", "4000", input: "2")),
        \(entry("gross", "3000", status: "failed")), \(entry("excess", "2200.0000001"))]},
        "multi_hop":{"rank":{"routes":[{"estimated_amount_out":"3000"}]},"routes":[\(entry("other", "1990"))]}}}
        """
        return try JSONDecoder().decode(QuoteResponse.self, from: Data(data.utf8))
    }

    func testComparesOnlyDistinctLiveNetOutputsForRequestedAmount() throws {
        let quote = try quote()
        let rows = RateComparison.ranked(quote, decimals: 6, now: now)
        XCTAssertEqual(rows.map(\.path.venues), [["winner"], ["relay"], ["other"]])
        XCTAssertEqual(rows.first?.units, 1_995_000_001)
        XCTAssertTrue(RateComparison.ranked(quote, decimals: 6, now: now.addingTimeInterval(601)).isEmpty)
    }

    func testImpactUsesFreshUnroundedTokensPerDollar() throws {
        let q = try quote()
        let prices = MarketSnapshot(rates: ["ETH": "0.0005", "USDC": "1"], checkedAt: now)
        XCTAssertEqual(prices.impact(q, at: now), "-0.25%")
        XCTAssertNil(prices.impact(q, at: now.addingTimeInterval(91)))
        XCTAssertNil(MarketSnapshot(rates: ["ETH": "0.0005"], checkedAt: now).impact(q, at: now))
    }

    func testQRIsAddressOnlyAndRespectsExplicitNetwork() {
        let address = "0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed"
        XCTAssertEqual(AddressQR.parse("ethereum:\(address)@8453", chain: "base"), address)
        for bad in ["ethereum:\(address)@1", "ethereum:\(address)@8453?value=1",
                    address + "/transfer", "solana:\(address)", "https://example.com",
                    "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913"] {
            XCTAssertNil(AddressQR.parse(bad, chain: "base"), bad)
        }
        let btc = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        XCTAssertEqual(AddressQR.parse("bitcoin:\(btc)", chain: "bitcoin"), btc)
        XCTAssertNil(AddressQR.parse("bitcoin:\(btc)?amount=1", chain: "bitcoin"))
        XCTAssertNil(AddressQR.parse("solana:So11111111111111111111111111111111111111112", chain: "solana"))
    }

    @MainActor
    func testGasWatchIgnoresPriorRequestsAndFiresOnceAfterRestart() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let network = FeeNetwork(id: "base")
        let gas = GasTracker(defaults: defaults)
        XCTAssertNil(network.threshold("0.0000000001"))
        gas.set(network, limit: network.threshold("0.000000123"))
        let oldID = gas.watches["base"]?.id
        gas.set(network, limit: network.threshold("0.000000122"))
        let restored = GasTracker(defaults: defaults)
        let id = try XCTUnwrap(restored.watches["base"]?.id)
        XCTAssertNil(restored.record(120, network: network, watchID: oldID))
        XCTAssertNil(restored.record(123, network: network, watchID: id))
        XCTAssertNotNil(restored.record(122, network: network, watchID: id))
        XCTAssertNil(restored.record(119, network: network, watchID: id))
        XCTAssertTrue(GasTracker(defaults: defaults).active.isEmpty)
    }

    func testGasRateUsesCheckedNetworkAndNoAccount() async throws {
        let value = try await ChainRPC.feeRate("base") { request in
            XCTAssertEqual(request.url?.absoluteString, "https://mainnet.base.org/")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            XCTAssertEqual((body["params"] as? [Any])?.count, 0)
            let method = try XCTUnwrap(body["method"] as? String)
            XCTAssertTrue(["eth_chainId", "eth_gasPrice"].contains(method))
            return Data("{\"result\":\"\(method == "eth_chainId" ? "0x2105" : "0x7b")\"}".utf8)
        }
        XCTAssertEqual(value, 123)
    }

    func testGroundedExtractionAndNoModelFallback() throws {
        let draft = try SwappyRequest(SwappyRequest.example).fallback()
        XCTAssertEqual(draft.pair, SwapPair(fromId: "base.usdc", toId: "solana.sol"))
        XCTAssertEqual(draft.amount, "100")
        let request = try SwappyRequest("How much SOL would I get for 100 USDC on Base?")
        XCTAssertEqual(try request.validate(fromID: "base.usdc", toID: "solana.sol", amount: "100"), draft)
        XCTAssertThrowsError(try request.validate(fromID: "ethereum.usdc", toID: "solana.sol", amount: "100"))
        XCTAssertThrowsError(try request.validate(fromID: "base.usdc", toID: "solana.sol", amount: "200"))
        XCTAssertEqual(try SwappyRequest("0.123456789012345678 ETH on Base to SOL").fallback().amount, "0.123456789012345678")
    }

    func testReceivingAmountCannotReverseASwapInstruction() throws {
        for input in ["Swap SOL for 0.01 BTC", "Trade BTC for 1 SOL", "Quote BTC for 1 SOL",
                      "Swap SOL with 0.01 BTC", "How much BTC would I swap for 1 SOL?"] {
            XCTAssertThrowsError(try SwappyRequest(input), input)
        }
        let draft = try SwappyRequest("Trade 1 SOL for BTC").draft
        XCTAssertEqual(draft.pair, SwapPair(fromId: "solana.sol", toId: "bitcoin.btc"))
        XCTAssertEqual(try SwappyRequest("How much BTC would I get for 1 SOL?").draft, draft)
    }

    func testSwappyRejectsAmbiguityUnsupportedPrecisionAndPayments() {
        for bad in ["Swap 1 ETH to SOL", "Swap 1 ETH on Base to USDC", "Swap 1 FAKE to SOL",
                    "Swap 0.0000001 USDC on Base to SOL", "Swap $100 ETH on Base to SOL",
                    "Swap 1 SOL to SOL", "Swap 1 SOL to BTC and sign", "Send 1 SOL to BTC",
                    "Swap 1 SOL to BTC to 0x1111111111111111111111111111111111111111",
                    "Create order for 1 SOL to BTC", "Swap 1 SOL to 2 BTC"] {
            XCTAssertThrowsError(try SwappyRequest(bad), bad)
        }
    }

    func testDraftNeedsAnExplicitSendAmountAndCompleteNetworkNames() throws {
        for input in ["Swap 1 SOL to BTC on", "Swap 1 SOL on get to BTC", "Swap 1 SOL on to BTC",
                      "Swap 1 Solana on SOL to BTC", "How much BTC on my would I get for 1 SOL?",
                      "Get 1 SOL for BTC", "I want 1 SOL for BTC", "Quote me 1 SOL to receive for BTC"] {
            XCTAssertThrowsError(try SwappyRequest(input), input)
        }
        let draft = try SwappyRequest("Swap 1 SOL from Solana to BTC on Bitcoin").fallback()
        XCTAssertEqual(try SwappyRequest("How much BTC on Bitcoin can I receive using 1 SOL on Solana?").fallback(), draft)
    }
}
