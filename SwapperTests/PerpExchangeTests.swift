import BigInt
import CryptoSwift
import XCTest
@testable import Swapper

// Expired public @nktkas/hyperliquid + viem vector also exercised by Android.
// Only these in-memory transports may see an account or a signed action.
@MainActor
private final class PerpVenue: PerpFeed, PerpStorage {
    let user = "0xd0d361363754451987db1214d36b4aa397e3f1fa"
    let id = "0x" + String(repeating: "12", count: 16)
    var signature = "0x1bd4cfe8d48e8ce10358756c1451611bdaf8b071e043172a2144964459a455a2" +
        "72f26751820c08b237a67257bf0310310d82cbe90d4cdc174e59e68c242aad051b"
    let start = 1_700_000_000_000
    var clock = 1_700_000_000_000
    var approved = true
    var current = true
    var chain = 1
    var role = "user"
    var setting = "isolated"
    var position = ""
    var available = "1000"
    var loss = "0"
    var old = 0
    var status = #"{"status":"unknownOid"}"#
    var receipt = """
        {"status":"ok","response":{"type":"order","data":{"statuses":[
            {"filled":{"totalSz":"0.00025","avgPx":"50000","oid":12}}]}}}
        """
    var failWrite = false
    var raw: Data?
    var prompts = 0
    var sends = 0
    var afterSign: () -> Void = {}

    func read(_ key: String) throws -> Data? {
        XCTAssertEqual(key, "testnet-\(user)-v1")
        return raw
    }

    func write(_ key: String, previous: Data?, data: Data) throws {
        guard !failWrite, try read(key) == previous else { throw perpStorageError }
        raw = data
    }

    func info(_ net: PerpNet, _ query: PerpJSON) async throws -> Data {
        XCTAssertEqual(net, .testnet)
        if query["user"] != nil { XCTAssertEqual(query["user"] as? String, user) }
        let response: String
        let delisted = #"{"name":"OLD","isDelisted":true}"#
        switch try query.string("type") {
        case "metaAndAssetCtxs":
            response = """
            [{"collateralToken":0,"universe":[\(delisted),\(delisted),\(delisted),
            {"name":"BTC","szDecimals":5,"maxLeverage":40,"marginTableId":40}]},[null,null,null,
            {"midPx":"50000","markPx":"50000","oraclePx":"50000","funding":"0.00001",
            "dayNtlVlm":"2000","openInterest":"5","prevDayPx":"49000"}]]
            """
        case "l2Book":
            response = """
            {"coin":"BTC","time":\(start),"levels":[[{"px":"49999","sz":"2"}],[{"px":"50001","sz":"2"}]]}
            """
        case "userRole": response = "{\"role\":\"\(role)\"}"
        case "userAbstraction": response = "\"disabled\""
        case "clearinghouseState":
            response = """
            {"time":\(start - old),"assetPositions":[\(position)],"marginSummary":{"accountValue":"1000"}}
            """
        case "activeAssetData":
            response = """
            {"user":"\(user)","coin":"BTC","markPx":"50000","leverage":{"type":"\(setting)","value":1},
            "availableToTrade":["\(available)","1000"],"maxTradeSzs":["1","1"]}
            """
        case "userFees": response = #"{"userCrossRate":"0.00045"}"#
        case "userFillsByTime":
            response = """
            [{"time":\(start),"feeToken":"USDC","closedPnl":"\(loss)","fee":"0.01"}]
            """
        case "openOrders", "userFunding": response = "[]"
        case "orderStatus":
            XCTAssertEqual(query["oid"] as? String, id)
            response = status
        default: XCTFail("Unexpected transport"); throw PerpError()
        }
        return Data(response.utf8)
    }

    func exchange() -> PerpExchange {
        let signer = PerpSigner(user: user, current: { self.current }, chain: { self.chain }) { [self] _, action, valid in
            XCTAssertTrue(valid())
            let request = try action.request(address: user)
            XCTAssertEqual(request.method, "eth_signTypedData_v4")
            XCTAssertEqual(request.params.first, user)
            let typed = try perpObject(perpJSON(Data(XCTUnwrap(request.params.last).utf8)))
            let domain = try typed.object("domain"), message = try typed.object("message")
            XCTAssertEqual(try domain.integer("chainId"), 1337)
            XCTAssertEqual(try domain.string("name"), "Exchange")
            XCTAssertEqual(try typed.string("primaryType"), "Agent")
            XCTAssertEqual(try message.string("source"), "b")
            XCTAssertEqual(try message.string("connectionId"), "0x634615ddf269ef751f75205dc22bc5d28f67753dda69573b61ca2a1313535e37")
            XCTAssertEqual(RelayCrypto().keccak256(action.preimage).toHexString(),
                           "d038ad5160a44a89dbd606ec29facb0aa581f13b90d8ae9ff7bf4735e37b6cfc")
            prompts += 1
            afterSign()
            if signature.isEmpty { throw WalletError.rejected }
            return signature
        }
        return PerpExchange(net: .testnet, signer: signer, files: self, foreground: { self.current }, feed: self,
                            released: { _ in self.approved }, send: { [self] net, body in
            XCTAssertEqual(net, .testnet)
            let pending = try JSONDecoder().decode(PerpRecord.self, from: XCTUnwrap(raw))
            XCTAssertTrue(pending.pending)
            let action = try perpObject(perpJSON(body))
            XCTAssertEqual(try action.integer("expiresAfter"), start + 45_000)
            let order = try perpObject(action.object("action").array("orders").first)
            XCTAssertEqual(try order.integer("a"), 3)
            XCTAssertEqual(try order.string("p"), "50250")
            XCTAssertEqual(try order.string("s"), "0.00039")
            XCTAssertEqual(try order.string("c"), pending.id)
            XCTAssertEqual(try order.object("t").object("limit").string("tif"), "Ioc")
            sends += 1
            if receipt.isEmpty { throw URLError(.timedOut) }
            return Data(receipt.utf8)
        }, now: { self.clock }, makeID: { self.id })
    }
}

@MainActor
final class PerpExchangeTests: XCTestCase {
    private let input = PerpInput(margin: "20", leverage: 1)
    private func blocked<T>(_ work: () async throws -> T, line: UInt = #line) async {
        do { _ = try await work(); XCTFail("Unexpected authorization", line: line) } catch {}
    }

    func testTypedOrderAndLeverageVectorsAndSingleDispatch() async throws {
        let venue = PerpVenue(), desk = venue.exchange()
        let isolate = try HyperAction(net: .testnet, asset: 3, leverage: 2, quote: nil, id: venue.id, nonce: venue.start)
        XCTAssertEqual(RelayCrypto().keccak256(isolate.preimage).toHexString(),
                       "85b95c52181fc12818d10f2396592d67bd985ae6194a4286ef788be61c0890b4")
        XCTAssertThrowsError(try isolate.verifiedBody(signature: venue.signature, user: venue.user))
        let review = try await desk.prepare("BTC", action: .open, input: input)
        XCTAssertEqual(venue.prompts, 0)
        XCTAssertNil(venue.raw)
        XCTAssertEqual(review.market.id, 3)
        let fill = try await desk.submit(review)
        XCTAssertTrue(fill.message.hasPrefix("Partial fill"))
        XCTAssertFalse(fill.pending)
        await blocked { try await desk.submit(review) }
        XCTAssertEqual(venue.sends, 1)
        let data = String(decoding: try XCTUnwrap(venue.raw), as: UTF8.self)
        for field in ["signature", "nonce", "connectionId"] { XCTAssertFalse(data.contains(field)) }
    }

    func testContradictoryOrMismatchedFillsStayPending() async throws {
        for extra in [#""error":"Rejected","#, #""resting":{"oid":13},"#, ""] {
            let venue = PerpVenue(), desk = venue.exchange()
            let id = extra.isEmpty ? "0x" + String(repeating: "00", count: 16) : venue.id
            venue.receipt = """
            {"status":"ok","response":{"type":"order","data":{"statuses":[
                {\(extra)"filled":{"totalSz":"0.00025","avgPx":"50000","oid":12,"cloid":"\(id)"}}]}}}
            """
            let review = try await desk.prepare("BTC", action: .open, input: input)
            await blocked { try await desk.submit(review) }
            XCTAssertTrue(try XCTUnwrap(desk.record()).pending)
            await blocked { try await desk.prepare("BTC", action: .open, input: input) }
            XCTAssertEqual(venue.sends, 1)
        }
    }

    func testLostReplySurvivesRestartAndRequiresMatchingFinalStatus() async throws {
        let venue = PerpVenue(), desk = venue.exchange()
        venue.receipt = ""
        let review = try await desk.prepare("BTC", action: .open, input: input)
        await blocked { try await desk.submit(review) }
        let reopened = venue.exchange(), record = try XCTUnwrap(reopened.record())
        XCTAssertTrue(record.pending)
        await blocked { try await reopened.prepare("BTC", action: .open, input: input) }
        await blocked { try await reopened.reconcile(record) }
        venue.status = """
        {"status":"order","order":{"status":"filled","order":{"coin":"BTC","cloid":"\(venue.id)","side":"A",
        "limitPx":"50250","origSz":"0.00039","reduceOnly":false,"tif":"Ioc"}}}
        """
        await blocked { try await reopened.reconcile(record) }
        venue.status = venue.status.replacingOccurrences(of: "\"A\"", with: "\"B\"")
            .replacingOccurrences(of: "filled", with: "cancelRejected")
        await blocked { try await reopened.reconcile(record) }
        XCTAssertTrue(try XCTUnwrap(reopened.record()).pending)
        venue.status = venue.status.replacingOccurrences(of: "cancelRejected", with: "filled")
        try await reopened.reconcile(record)
        XCTAssertFalse(try XCTUnwrap(reopened.record()).pending)
        XCTAssertEqual(venue.sends, 1)
    }

    func testRiskReleaseSessionExpiryAndStorageChecks() async throws {
        let venue = PerpVenue(), desk = venue.exchange()
        func review() async throws -> PerpReview { try await desk.prepare("BTC", action: .open, input: input) }
        venue.approved = false
        await blocked { try await review() }
        venue.approved = true
        venue.role = "agent"
        await blocked { try await review() }
        venue.role = "user"
        venue.old = 20_000
        await blocked { try await review() }
        venue.old = 0
        venue.available = "12"
        await blocked { try await review() }
        venue.available = "1000"
        venue.setting = "cross"
        await blocked { try await review() }
        venue.setting = "isolated"
        let stale = try await review()
        venue.clock += 16_000
        await blocked { try await desk.submit(stale) }
        venue.clock = venue.start
        XCTAssertEqual(venue.prompts, 0)
        let signature = venue.signature
        venue.signature = ""
        await blocked { try await desk.submit(review()) }
        venue.signature = signature
        venue.afterSign = { venue.chain = 8453 }
        await blocked { try await desk.submit(review()) }
        venue.afterSign = { venue.current = false }
        await blocked { try await desk.submit(review()) }
        venue.current = true
        venue.afterSign = { venue.approved = false }
        await blocked { try await desk.submit(review()) }
        venue.approved = true
        venue.afterSign = { venue.failWrite = true }
        await blocked { try await desk.submit(review()) }
        venue.failWrite = false
        venue.afterSign = { venue.loss = "-90" }
        await blocked { try await desk.submit(review()) }
        venue.afterSign = {}
        await blocked { try await review() }
        XCTAssertEqual(venue.prompts, 6)
        XCTAssertEqual(venue.sends, 0)
        XCTAssertNil(venue.raw)
        venue.position = """
        {"type":"oneWay","position":{"coin":"BTC","szi":"-0.0005","entryPx":"52000","marginUsed":"26",
        "unrealizedPnl":"1","liquidationPx":null,"cumFunding":{"sinceOpen":"0"},"leverage":{"type":"isolated","value":1}}}
        """
        let close = try await desk.prepare("BTC", action: .close, input: input)
        XCTAssertTrue(try XCTUnwrap(close.quote).buy)
        XCTAssertTrue(try XCTUnwrap(close.quote).closing)
        desk.invalidate()
        await blocked { try await desk.submit(close) }
        XCTAssertEqual(venue.sends, 0)
    }
}
