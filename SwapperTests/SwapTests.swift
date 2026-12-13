import CryptoKit
import SolanaSwift
import TweetNacl
import UIKit
import struct WalletConnectPairing.AppMetadata
import struct WalletConnectSign.Session
import struct WalletConnectSign.Response
import struct WalletConnectSign.SessionNamespace
import struct WalletConnectUtils.Account
import struct WalletConnectUtils.WalletConnectURI
import XCTest
@testable import Swapper

final class SwapTests: XCTestCase {
    func testBundledArtworkCoversAssetsNetworksAndRouteVariants() throws {
        var names = Set(RouteVenue.catalog.values.map(\.icon))
        names.formUnion(["WalletSolflare", "WalletBackpack", "WalletBifrost"])
        names.formUnion(RouteToken.icons.values)
        for asset in AssetRegistry.all {
            names.insert(try XCTUnwrap(asset.iconName, asset.id))
            var custom = asset
            custom.custom = true
            XCTAssertNil(custom.iconName)
        }
        for chain in AssetRegistry.chains.keys {
            names.insert(try XCTUnwrap(NetworkBadge(chainId: chain).iconName))
        }
        for name in names {
            XCTAssertNotNil(UIImage(named: name), "Missing artwork: \(name)")
        }
        XCTAssertNil(AssetRegistry.pseudoAsset(id: "unknown.usdc")?.iconName)
        XCTAssertNil(AssetRegistry.asset(id: "base.cbbtc"))
        XCTAssertEqual(RouteVenue.name("new_bridge"), "New Bridge")
    }

    func testRouteKeepsOrderedVenuesAndIgnoresDelivery() throws {
        let json = """
        {"from":"bitcoin.btc","to":"solana.usdc","id":"sample","amount_in":"0.005",
         "estimated_amount_out":"239.01","expires_at":"2030-01-01T00:00:00Z","route":[
          {"type":"venue","venue":"rift_otc"},{"type":"venue","venue":"rift_aggregator"},
          {"type":"venue","venue":"cctp_fast"},{"type":"delivery","amount_out":"239.01"}]}
        """
        let quote = try JSONDecoder().decode(QuoteResponse.self, from: Data(json.utf8))
        XCTAssertEqual(quote.venues.map(RouteVenue.name), ["Rift OTC", "Rift Aggregator", "CCTP Fast"])
        XCTAssertEqual(quote.venues.compactMap { RouteVenue.catalog[$0]?.icon }, ["VenueRift", "VenueRift", "VenueCCTP"])
        XCTAssertEqual(RouteVenue.catalog["relay_bridge"]?.icon, "VenueRelay")
    }

    func testReownHandoffKeepsProviderAndWalletRequestSeparate() throws {
        let uri = "wc:example@2?relay-protocol=irn&expiryTimestamp=12345&methods=eth_sendTransaction"
        for (choice, provider) in [(WalletChoice.apple, "apple"), (.google, "google"), (.email, "email")] {
            let login = try XCTUnwrap(choice.pairingURL(uri))
            XCTAssertEqual(login.scheme, "https")
            XCTAssertEqual(login.host, "web-wallet.walletconnect.org")
            XCTAssertEqual(login.path, "/wc")
            let fields = URLComponents(url: login, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(fields, [URLQueryItem(name: "uri", value: uri), URLQueryItem(name: "provider", value: provider)])
            XCTAssertEqual(choice.requestURL(id: "123", topic: "approved")?.absoluteString,
                           "https://web-wallet.walletconnect.org/wc?requestId=123&sessionTopic=approved")
        }
        XCTAssertEqual(WalletChoice.metamask.pairingURL(uri)?.scheme, "metamask")
        XCTAssertEqual(WalletChoice.rainbow.pairingURL(uri)?.scheme, "rainbow")
        XCTAssertNil(WalletChoice.qr.requestURL(id: "123", topic: "approved"))
        XCTAssertNil(WalletChoice.google.pairingURL("https://example.org/"))
    }

    @MainActor
    func testSocialApprovalCancellationRestorationAndDisconnect() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let uri = WalletConnectURI(topic: "requested", symKey: "fixture", relay: .init(protocol: "irn", data: nil))
        let address = "0x1111111111111111111111111111111111111111"
        let account = try XCTUnwrap(Account("eip155:8453:\(address)"))
        let peer = AppMetadata(name: "Reown", description: "", url: "", icons: [],
                               redirect: try .init(native: "example://wallet", universal: nil))
        func approval(_ topic: String, method: String = "eth_sendTransaction", ttl: TimeInterval = 60) -> Session {
            let namespace = SessionNamespace(accounts: [account], methods: [method], events: [])
            return Session(topic: topic, pairingTopic: uri.topic, peer: peer, requiredNamespaces: [:],
                           namespaces: ["eip155": namespace], sessionProperties: nil, scopedProperties: nil,
                           expiryDate: Date().addingTimeInterval(ttl))
        }
        var sessions = [approval("active")]
        var revoked = [String]()
        func bridge() -> WalletConnectBridge {
            WalletConnectBridge(defaults: defaults, sessions: { sessions }, revoke: { revoked.append($0) })
        }
        let wallet = bridge()
        wallet.listen(uri, choice: .apple) { _ in XCTFail("Cancelled pairing completed") }
        wallet.stopWaiting()
        wallet.settled(approval("late"))
        XCTAssertNil(wallet.session)
        XCTAssertEqual(revoked, ["late"])
        var result: Result<Void, Error>?
        wallet.listen(uri, choice: .google) { result = $0 }
        wallet.settled(approval("unsupported", method: "personal_sign"))
        XCTAssertThrowsError(try XCTUnwrap(result).get())
        XCTAssertNil(wallet.session)
        wallet.listen(uri, choice: .google) { result = $0 }
        wallet.settled(sessions[0])
        try XCTUnwrap(result).get()
        wallet.stopWaiting()
        let restored = bridge()
        XCTAssertEqual(restored.choice, .google)
        XCTAssertEqual(restored.address(8453), address)
        XCTAssertNil(restored.address(1))
        sessions = [approval("active", ttl: -1)]
        XCTAssertNil(restored.address(8453))
        sessions = [approval("active")]
        restored.disconnect()
        XCTAssertEqual(revoked.last, "active")
        XCTAssertNil(bridge().session)
    }

    func testPrecision() throws {
        XCTAssertEqual(try Amounts.baseUnitsString("0.000000000000000001", decimals: 18), "1")
        XCTAssertThrowsError(try Amounts.baseUnitsString("0.0000001", decimals: 6))
        XCTAssertFalse(Amounts.isValid("1e6"))
        XCTAssertFalse(Amounts.isValid("-1"))
        XCTAssertEqual(Amounts.fromUnits("10000000000000000001", decimals: 18), "10.000000000000000001")
        XCTAssertEqual(Amounts.rate(input: "0.05", output: "72.896085"), "1,457.9217")
    }

    @MainActor
    func testBitcoinAddressReadIsOptInAndCannotChangeThePaymentAccount() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let uri = WalletConnectURI(topic: "pairing", symKey: "fixture", relay: .init(protocol: "irn", data: nil))
        let btc = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        let other = "1BoatSLRHtKNngkdXEeobR76b53LETtpyT"
        let peer = AppMetadata(name: "Fixture", description: "", url: "", icons: [],
                               redirect: try .init(native: "example://wallet", universal: nil))
        let scope = SessionNamespace(accounts: [try XCTUnwrap(Account("\(BitcoinTransfer.chain):\(btc)"))],
                                     methods: ["sendTransfer", "getAccountAddresses"], events: ["bip122_addressesChanged"])
        let wallet = Session(topic: "btc", pairingTopic: uri.topic, peer: peer, requiredNamespaces: [:],
                             namespaces: ["bip122": scope], sessionProperties: nil, scopedProperties: nil,
                             expiryDate: Date().addingTimeInterval(120))
        let initial = expectation(description: "First address query")
        let retried = expectation(description: "Second address query")
        var ids: [Any] = []
        let relay = WalletConnectBridge(defaults: defaults, sessions: { [wallet] }, transmit: { request in
            XCTAssertEqual(request.method, "getAccountAddresses")
            XCTAssertEqual(try request.params.get([String: String].self), ["account": btc])
            XCTAssertEqual(request.chainId.absoluteString, BitcoinTransfer.chain)
            ids.append(try JSONSerialization.jsonObject(with: JSONEncoder().encode(request.id), options: .fragmentsAllowed))
            (ids.count == 1 ? initial : retried).fulfill()
        }, revoke: { _ in })
        relay.listen(uri, choice: .bitcoinQR) { _ in }
        relay.settled(wallet)
        XCTAssertTrue(relay.supportsDiscovery)
        XCTAssertTrue(ids.isEmpty)
        XCTAssertNil(relay.portfolioAddresses)
        func response(id: Any, topic: String = "btc") throws -> Response {
            let object: [String: Any] = [
                "id": id, "topic": topic, "chainId": BitcoinTransfer.chain,
                "result": [["address": btc, "path": "ignored"], ["address": other]]
            ]
            return try JSONDecoder().decode(Response.self, from: JSONSerialization.data(withJSONObject: object))
        }
        try relay.discover { _ in XCTFail("Cancelled discovery completed") }
        await fulfillment(of: [initial], timeout: 3)
        XCTAssertEqual(ids.count, 1)
        relay.stopWaiting()
        var approved = false
        try relay.discover { result in if case .success = result { approved = true } }
        await fulfillment(of: [retried], timeout: 3)
        let first = try XCTUnwrap(ids.first)
        let current = try XCTUnwrap(ids.last)
        relay.receivedDiscovery(try response(id: first))
        relay.receivedDiscovery(try response(id: current, topic: "other"))
        XCTAssertFalse(approved)
        XCTAssertNil(relay.portfolioAddresses)
        relay.receivedDiscovery(try response(id: current))
        XCTAssertTrue(approved)
        XCTAssertEqual(relay.portfolioAddresses?.addresses, [other, btc])
        XCTAssertEqual(relay.bitcoinAddress, btc)
        relay.stopWaiting()
        relay.disconnect(bitcoin: true)
        XCTAssertNil(relay.portfolioAddresses)
    }

    @MainActor
    func testBitcoinPairingIsMainnetOnlyAndIndependentOfEVM() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let uri = WalletConnectURI(topic: "btc-pair", symKey: "fixture", relay: .init(protocol: "irn", data: nil))
        let btc = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        let peer = AppMetadata(name: "Bifrost", description: "", url: "", icons: [],
                               redirect: try .init(native: "example://wallet", universal: nil))
        func approval(_ topic: String, _ namespace: String, _ caip: String, _ method: String) throws -> Session {
            let account = try XCTUnwrap(Account(caip))
            let scope = SessionNamespace(accounts: [account], methods: [method], events: [])
            return Session(topic: topic, pairingTopic: uri.topic, peer: peer, requiredNamespaces: [:],
                           namespaces: [namespace: scope], sessionProperties: nil, scopedProperties: nil,
                           expiryDate: Date().addingTimeInterval(120))
        }
        let eth = "0x1111111111111111111111111111111111111111"
        let evm = try approval("existing", "eip155", "eip155:1:\(eth)", "eth_sendTransaction")
        let valid = try approval("active", "bip122", "\(BitcoinTransfer.chain):\(btc)", "sendTransfer")
        let invalid = try approval("testnet", "bip122", "bip122:00000000da84f2bafbbc53dee25a72ae:\(btc)", "sendTransfer")
        var revoked = [String]()
        let relay = WalletConnectBridge(defaults: defaults, sessions: { [valid, evm] }, revoke: { revoked.append($0) })
        relay.listen(uri, choice: .google) { _ in }
        relay.settled(evm)
        for bad in [invalid, try approval("wrong", "bip122", "\(BitcoinTransfer.chain):\(btc)", "signMessage")] {
            relay.listen(uri, choice: .bitcoinQR) { result in
                if case .success = result { XCTFail("Unsupported Bitcoin session") }
            }
            relay.settled(bad)
            XCTAssertNil(relay.bitcoinAddress)
        }
        relay.listen(uri, choice: .bifrost) { _ in }
        relay.settled(valid)
        XCTAssertEqual(relay.bitcoinAddress, btc)
        XCTAssertFalse(relay.supportsDiscovery)
        XCTAssertThrowsError(try relay.discover { _ in XCTFail("Unexpected address request") })
        XCTAssertEqual(relay.address(1), eth)
        XCTAssertEqual(relay.choice, .google)
        XCTAssertEqual(relay.bitcoinChoice, .bifrost)
        XCTAssertEqual(WalletChoice.bifrost.pairingURL("wc:fixture")?.absoluteString, "bifrostwallet://wc?uri=wc%3Afixture")
        relay.disconnect(bitcoin: true)
        XCTAssertEqual(revoked, ["testnet", "wrong", "active"])
        XCTAssertNil(relay.bitcoinAddress)
        XCTAssertEqual(relay.address(1), eth)
    }

    func testBitcoinConfirmedFundsAndExactWalletRequest() throws {
        let account = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        let recipient = "1BoatSLRHtKNngkdXEeobR76b53LETtpyT"
        var order = LocalOrder(localId: "local", orderId: "test", quoteId: nil, fromId: "bitcoin.btc",
                               toId: "base.usdc", fromKind: nil, toKind: nil, amountIn: "0.00010001",
                               hopCount: 1, status: "awaiting_deposit", depositAddress: recipient,
                               depositDeadline: Date().addingTimeInterval(300).ISO8601Format(), createdAt: Date())
        let tx = try BitcoinTransfer(order: order, account: account)
        XCTAssertEqual(tx.payload, ["amount": "10001", "account": account, "recipientAddress": recipient])
        let coin = BitcoinRPC.Output(txid: String(repeating: "a", count: 64), vout: 0,
                                     value: 10_100, status: .init(confirmed: true))
        let pending = BitcoinRPC.Output(txid: coin.txid, vout: 1, value: 90_000, status: .init(confirmed: false))
        XCTAssertThrowsError(try BitcoinRPC.confirmed([coin, coin]))
        let available = try BitcoinRPC.confirmed([coin, pending])
        XCTAssertEqual(available, [10_100])
        XCTAssertThrowsError(try tx.estimate(confirmed: available, rate: 2))
        XCTAssertGreaterThan(try tx.estimate(confirmed: available + [2_000], rate: 2).fee, 0)
        XCTAssertThrowsError(try BitcoinTransfer(order: order, account: recipient))
        order.amountIn = "0.000000001"
        XCTAssertThrowsError(try BitcoinTransfer(order: order, account: account))
        order.amountIn = "0.001"
        order.walletPending = true
        XCTAssertThrowsError(try BitcoinTransfer(order: order, account: account))
        XCTAssertFalse(BitcoinTransfer.validID("0x" + coin.txid))
    }

    func testBitcoinBackupChecksGenesisAndRoundsUpFractionalFeeRate() async throws {
        let account = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        let order = LocalOrder(localId: "local", orderId: "test", quoteId: nil, fromId: "bitcoin.btc",
                               toId: "base.usdc", fromKind: nil, toKind: nil, amountIn: "0.0001",
                               hopCount: 1, status: "awaiting_deposit", depositAddress: "1BoatSLRHtKNngkdXEeobR76b53LETtpyT",
                               depositDeadline: Date().addingTimeInterval(300).ISO8601Format(), createdAt: Date())
        let backup = BitcoinRPC { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "GET")
            if url.host == "mempool.space" { throw URLError(.timedOut) }
            XCTAssertEqual(url.host, "blockstream.info")
            switch url.path {
            case "/api/block-height/0": return Data("000000000019d6689c085ae165831e934ff763ae46a2a6c172b3f1b60a8ce26f".utf8)
            case "/api/fee-estimates": return Data(#"{"3":1.01}"#.utf8)
            case "/api/address/\(account)/utxo":
                let id = String(repeating: "a", count: 64)
                return Data(#"[{"txid":"\#(id)","vout":0,"value":20000,"status":{"confirmed":true}}]"#.utf8)
            default: XCTFail("Unexpected request"); throw WalletError.invalid
            }
        }
        let review = try await backup.review(order, sender: account)
        let expected = try BitcoinTransfer(order: order, account: account).estimate(confirmed: [20_000], rate: 2)
        XCTAssertEqual(review.cost.fee, expected.fee)
        let wrongNetwork = BitcoinRPC { request in
            if request.url?.host == "mempool.space" { throw RPCTransport.Failure.unavailable }
            XCTAssertEqual(request.url?.path, "/api/block-height/0")
            return Data("wrong genesis".utf8)
        }
        do { _ = try await wrongNetwork.coins(account); XCTFail("Accepted wrong Bitcoin network") }
        catch WalletError.network {}
    }

    func testAddressChecks() {
        XCTAssertTrue(AddressValidator.isBitcoinAddress("1BoatSLRHtKNngkdXEeobR76b53LETtpyT"))
        XCTAssertFalse(AddressValidator.isBitcoinAddress("1BoatSLRHtKNngkdXEeobR76b53LETtpyU"))
        XCTAssertTrue(AddressValidator.isBitcoinAddress("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"))
        XCTAssertFalse(AddressValidator.isBitcoinAddress("tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"))
        XCTAssertFalse(AddressValidator.isSolanaWallet(String(repeating: "a", count: 32)))
        XCTAssertFalse(AddressValidator.isSolanaWallet("EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"))
        XCTAssertFalse(AssetRegistry.sameID("solana." + String(repeating: "a", count: 44),
                                           "solana." + String(repeating: "A", count: 44)))
        XCTAssertTrue(AddressValidator.isEVMAddress("0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed"))
        XCTAssertFalse(AddressValidator.isEVMAddress("0x5aAeb6053F3E94C9b9A09f33669435E7Ef1Beaed"))
    }

    func testNativeAndTokenTransfers() throws {
        let sender = "0x1111111111111111111111111111111111111111"
        let recipient = "0x2222222222222222222222222222222222222222"
        let eth = try XCTUnwrap(AssetRegistry.asset(id: "ethereum.eth"))
        let native = try EVMTransfer(asset: eth, sender: sender, recipient: recipient, amount: "1", decimals: 18)
        XCTAssertEqual(native.payload["value"], "0xde0b6b3a7640000")
        XCTAssertEqual(native.to, recipient)
        let usdc = try XCTUnwrap(AssetRegistry.asset(id: "base.usdc"))
        let tx = try EVMTransfer(asset: usdc, sender: sender, recipient: recipient, amount: "1.25", decimals: 6)
        XCTAssertEqual(tx.to, "0x833589fcd6edb6e08f4c7c32d4f71b54bda02913")
        XCTAssertEqual(tx.payload["chainId"], "0x2105")
        XCTAssertEqual(tx.payload["value"], "0x0")
        XCTAssertEqual(tx.data, "0xa9059cbb0000000000000000000000002222222222222222222222222222222222222222" +
                       "00000000000000000000000000000000000000000000000000000000001312d0")
        XCTAssertThrowsError(try EVMTransfer(asset: usdc, sender: sender, recipient: recipient, amount: "1", decimals: 18))
        var untrusted = usdc
        untrusted.custom = true
        XCTAssertThrowsError(try EVMTransfer(asset: untrusted, sender: sender, recipient: recipient, amount: "1", decimals: 6))
    }

    func testGasCheckCountsNativeValueButNotTokenUnits() throws {
        let eth = try XCTUnwrap(AssetRegistry.asset(id: "base.eth"))
        let cost = try NetworkCost.evm(native: eth, gas: "0x5208", price: "0x3b9aca00", balance: 21_000_000_000_000, value: 0)
        XCTAssertEqual(cost.summary, "Estimated fee: 0.000021 ETH")
        XCTAssertThrowsError(try NetworkCost.evm(native: eth, gas: "0x5208", price: "0x3b9aca00",
                                                  balance: 21_000_000_000_000, value: 1)) {
            XCTAssertEqual($0 as? WalletError, .gas("ETH"))
        }
        XCTAssertThrowsError(try NetworkCost.evm(native: eth, gas: "0x5208", price: "0x3b9aca00",
                                                  balance: 20_999_999_999_999, value: 0))
        XCTAssertThrowsError(try NetworkCost.evm(native: eth, gas: "0x", price: "0x1", balance: 50000, value: 0))
    }

    func testFailoverRestartsBalanceReadOnVerifiedNetwork() async throws {
        let asset = try XCTUnwrap(AssetRegistry.asset(id: "base.usdc"))
        var calls = [String]()
        let balance = try await ChainRPC.balance(asset, owner: "0x1111111111111111111111111111111111111111") { request in
            let host = try XCTUnwrap(request.url?.host)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            let method = try XCTUnwrap(body["method"] as? String)
            calls.append("\(host):\(method)")
            if calls.count == 3 { throw URLError(.timedOut) }
            let value = method == "eth_chainId" ? "0x2105" : (calls.count == 6 ? "0x1e8480" : "0x06")
            return Data("{\"result\":\"\(value)\"}".utf8)
        }
        XCTAssertEqual(balance.amount, "2")
        XCTAssertEqual(calls, ["mainnet.base.org:eth_chainId", "mainnet.base.org:eth_call", "mainnet.base.org:eth_call",
                               "base-rpc.publicnode.com:eth_chainId", "base-rpc.publicnode.com:eth_call", "base-rpc.publicnode.com:eth_call"])
    }

    func testFailoverRejectsWrongNetworkAndNonTransientErrors() async throws {
        let sol = try XCTUnwrap(AssetRegistry.asset(id: "solana.sol"))
        var calls = 0
        do {
            _ = try await ChainRPC.balance(sol, owner: "AudWhsmisRbaSm9SnDTa4VfyiPV9iEmBqw2MkDQRNG7E") { request in
                calls += 1
                XCTAssertTrue(String(decoding: request.httpBody!, as: UTF8.self).contains("getGenesisHash"))
                if calls == 1 { throw RPCTransport.Failure.unavailable }
                return Data(#"{"result":"devnet"}"#.utf8)
            }
            XCTFail("Accepted a different genesis")
        } catch WalletError.network {}
        XCTAssertEqual(calls, 2)
        for error in [WalletError.simulation, .network, .invalid, .insufficient] {
            var hosts = [String]()
            do {
                try await RPCTransport.read("first", backup: "second") { host in
                    hosts.append(host)
                    throw error
                }
                XCTFail("Unexpected retry")
            } catch {}
            XCTAssertEqual(hosts, ["first"])
        }
    }

    func testBalancesStayOnTheViewedNetwork() throws {
        let asset = try XCTUnwrap(AssetRegistry.asset(id: "base.eth"))
        let wallet = WalletAccount(native: asset, address: "0x1111111111111111111111111111111111111111")
        XCTAssertEqual(wallet.balanceAssets(preferred: AssetRegistry.asset(id: "base.weth")).map(\.id),
                       ["base.eth", "base.weth"])
        XCTAssertEqual(wallet.balanceAssets(preferred: AssetRegistry.asset(id: "ethereum.usdc")).map(\.id),
                       ["base.eth", "base.usdc"])
    }

    func testSOLSimulationSeparatesTransferFromAccountRent() throws {
        func cost(_ json: String, amount: UInt64 = 0) throws -> NetworkCost {
            let result = try JSONDecoder().decode(SolanaSimulation.self, from: Data(json.utf8))
            return try .solana(simulation: result, nativeAmount: .init(amount))
        }
        let spl = #"{"err":null,"fee":5000,"preBalances":[10000000,0],"postBalances":[7955720,2039280]}"#
        XCTAssertEqual(try cost(spl).summary, "Estimated fee: 0.000005 SOL\nAccount rent: 0.00203928 SOL")
        let sol = #"{"err":null,"fee":5000,"preBalances":[10000000],"postBalances":[8995000]}"#
        XCTAssertEqual(try cost(sol, amount: 1_000_000).rent, 0)
        XCTAssertThrowsError(try cost(sol, amount: 999_999))
        XCTAssertThrowsError(try cost(#"{"err":{"InstructionError":[0,"InsufficientFunds"]}}"#)) {
            XCTAssertEqual($0 as? WalletError, .simulation)
        }
        XCTAssertThrowsError(try cost(#"{"err":null,"fee":5000,"preBalances":[]}"#))
    }

    func testSPLUsesBothAssociatedAccountsAndChecksSignatures() throws {
        let asset = try XCTUnwrap(AssetRegistry.asset(id: "solana.usdc"))
        let tx = try SolanaTransfer(asset: asset, sender: "JDB2A9CMeuSUc2MaUvQR3HeLteaLiK6XyVN4r5LErTgD",
            recipient: "AudWhsmisRbaSm9SnDTa4VfyiPV9iEmBqw2MkDQRNG7E", amount: "1.25", decimals: 6,
            program: TokenProgram.id, blockhash: "11111111111111111111111111111111")
        let decoded = try Transaction.from(data: tx.unsigned)
        XCTAssertEqual(decoded.instructions.count, 2)
        let create = try XCTUnwrap(decoded.instructions.first)
        let transfer = try XCTUnwrap(decoded.instructions.last)
        XCTAssertEqual(create.programId, AssociatedTokenProgram.id)
        XCTAssertEqual(create.data, [1])
        XCTAssertEqual(transfer.programId, TokenProgram.id)
        XCTAssertEqual(transfer.data, [12, 208, 18, 19, 0, 0, 0, 0, 0, 6])
        // Independent web3.js / SPL Token reference vectors.
        XCTAssertEqual(transfer.keys[0].publicKey.base58EncodedString, "GDLc4gYprWqacwUnihPUnJKAybmffzoYvAra3QaJ6vTm")
        XCTAssertEqual(transfer.keys[2].publicKey.base58EncodedString, "9CTpTdYb71wFytHUQeRk1tKDZxUWe9fJuXYhakjVBTWW")
        XCTAssertEqual(create.keys[1].publicKey, transfer.keys[2].publicKey)
        XCTAssertThrowsError(try tx.verify(tx.unsigned))
    }

    func testEncryptedWalletCallbacksAndOfflineSignatures() throws {
        try checkSolanaWallet(.phantom, host: "phantom.com", field: "phantom_encryption_public_key")
        try checkSolanaWallet(.solflare, host: "solflare.com", field: "solflare_encryption_public_key")
        try checkSolanaWallet(.backpack, host: "backpack.app", field: "wallet_encryption_public_key")
    }

    private func checkSolanaWallet(_ provider: SolanaWallet, host: String, field: String) throws {
        let id = UUID()
        let connection = try SolanaSession.Connection(provider: provider)
        let link = try connection.link(id: id)
        XCTAssertEqual(link.host, host)
        XCTAssertEqual(link.path, "/ul/v1/connect")
        let fields = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems)
        let redirect = "swapper-ios://\(provider.rawValue.lowercased())/\(id)"
        XCTAssertEqual(fields.first { $0.name == "redirect_link" }?.value, redirect)
        let key = try XCTUnwrap(fields.first { $0.name == "dapp_encryption_public_key" }?.value)
        let peer = try NaclBox.keyPair()
        let shared = try NaclBox.before(publicKey: Data(Base58.decode(key)), secretKey: peer.secretKey)
        let nonce = try NaclUtil.secureRandomData(count: 24)
        // Ephemeral test signer only. This test never connects to RPC or submits a transaction.
        let signer = Curve25519.Signing.PrivateKey()
        let address = Base58.encode(signer.publicKey.rawRepresentation)
        let payload = try JSONEncoder().encode(["public_key": address, "session": "test-session"])
        let data = try NaclSecretBox.secretBox(message: payload, nonce: nonce, key: shared)
        let query = "\(field)=\(Base58.encode(peer.publicKey))&nonce=\(Base58.encode(nonce))&data=\(Base58.encode(data))"
        let callback = try XCTUnwrap(URL(string: "\(redirect)?\(query)"))
        XCTAssertThrowsError(try connection.accept(callback, id: UUID()))
        let other = provider == .phantom ? "backpack" : "phantom"
        XCTAssertThrowsError(try connection.accept(URL(string: "swapper-ios://\(other)/\(id)?\(query)")!, id: id))
        XCTAssertThrowsError(try connection.accept(URL(string: "\(redirect)?errorCode=4001")!, id: id))
        let session = try connection.accept(callback, id: id)
        XCTAssertEqual(session.address, address)
        let encoded = try JSONEncoder().encode(session)
        let restored = try JSONDecoder().decode(SolanaSession.self, from: encoded)
        XCTAssertEqual(restored.provider, provider)
        XCTAssertEqual(try restored.link(id: id, transaction: nil).host, host)
        if provider == .phantom {
            var old = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            old.removeValue(forKey: "providerID")
            let legacy = try JSONDecoder().decode(SolanaSession.self, from: JSONSerialization.data(withJSONObject: old))
            XCTAssertEqual(legacy.provider, .phantom)
        }
        let sol = try XCTUnwrap(AssetRegistry.asset(id: "solana.sol"))
        let tx = try SolanaTransfer(asset: sol, sender: address, recipient: "AudWhsmisRbaSm9SnDTa4VfyiPV9iEmBqw2MkDQRNG7E",
                                    amount: "0.001", decimals: 9, program: nil, blockhash: "11111111111111111111111111111111")
        let signature = try signer.signature(for: tx.unsigned.dropFirst(65))
        var signed = tx.unsigned
        signed.replaceSubrange(1..<65, with: signature)
        let request = try restored.link(id: id, transaction: tx.unsigned)
        XCTAssertEqual(request.host, host)
        XCTAssertEqual(request.path, "/ul/v1/signTransaction")
        let response = try JSONEncoder().encode(["transaction": Base58.encode(signed)])
        let replyNonce = try NaclUtil.secureRandomData(count: 24)
        let box = try NaclSecretBox.secretBox(message: response, nonce: replyNonce, key: shared)
        let reply = try XCTUnwrap(URL(string: "\(redirect)?nonce=\(Base58.encode(replyNonce))&data=\(Base58.encode(box))"))
        XCTAssertEqual(try tx.verify(restored.signed(reply, id: id)), Base58.encode(signature))
        signed[signed.count - 1] ^= 1
        XCTAssertThrowsError(try tx.verify(signed))
    }
}
