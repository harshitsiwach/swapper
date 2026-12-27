import CryptoKit
import SolanaSwift
import TweetNacl
import UIKit
import struct WalletConnectPairing.AppMetadata
import struct WalletConnectSign.Request
import struct WalletConnectSign.Session
import struct WalletConnectSign.Response
import struct WalletConnectSign.SessionNamespace
import struct WalletConnectUtils.Account
import struct WalletConnectUtils.WalletConnectURI
import XCTest
@testable import Swapper

// In-memory peer. Neither proposal settlement nor dispatch reaches a live relay.
@MainActor
private final class DepositPeer {
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    let address = "0x1111111111111111111111111111111111111111"
    let order = LocalOrder(localId: "fixture", orderId: UUID().uuidString, quoteId: UUID().uuidString,
                           fromId: "ethereum.eth", toId: "base.usdc", fromKind: nil, toKind: nil,
                           amountIn: "0.000000000000000001", estimatedOut: "1", hopCount: 1, status: "awaiting_deposit",
                           depositAddress: "0x2222222222222222222222222222222222222222",
                           depositDeadline: Date().addingTimeInterval(600).ISO8601Format(),
                           toAddress: "0x3333333333333333333333333333333333333333", createdAt: Date(),
                           vaultId: UUID().uuidString, riftCreatedAt: Date().ISO8601Format())
    var sessions = [Session]()
    var revoked = [String]()
    var requests = [Request]()
    var onRequest: ((Request) throws -> Void)?
    lazy var relay = WalletConnectBridge(defaults: defaults, sessions: { [unowned self] in sessions },
        transmit: { [unowned self] request in
            requests.append(request)
            try onRequest?(request)
        }, revoke: { [unowned self] topic in
            revoked.append(topic)
            sessions.removeAll { $0.topic == topic }
        })

    init() throws {
        let read = try approval(topic: "read", pairing: "accounts", methods: ["eth_accounts", "eth_chainId"])
        sessions.append(read)
        relay.listen(uri("accounts"), choice: .qr) { if case .failure = $0 { XCTFail("Read pairing failed") } }
        relay.settled(read)
    }

    func uri(_ topic: String) -> WalletConnectURI {
        WalletConnectURI(topic: topic, symKey: "fixture", relay: .init(protocol: "irn", data: nil))
    }

    func approval(topic: String, pairing: String, chain: Int = 1, address: String? = nil,
                  methods: Set<String> = ["eth_sendTransaction"]) throws -> Session {
        let peer = AppMetadata(name: "Fixture", description: "", url: "", icons: [],
                               redirect: try .init(native: "example://wallet", universal: nil))
        let account = try XCTUnwrap(Account("eip155:\(chain):\(address ?? self.address)"))
        let namespace = SessionNamespace(accounts: [account], methods: methods, events: [])
        return Session(topic: topic, pairingTopic: pairing, peer: peer, requiredNamespaces: [:],
                       namespaces: ["eip155": namespace], sessionProperties: nil, scopedProperties: nil,
                       expiryDate: Date().addingTimeInterval(300))
    }

    func authorize(_ approval: Session) throws {
        let scope = try relay.scope(for: order, sender: address)
        var outcome: Result<Void, Error>?
        relay.listen(uri(approval.pairingTopic), choice: .qr, deposit: scope) { outcome = $0 }
        sessions.append(approval)
        relay.settled(approval)
        try XCTUnwrap(outcome).get()
    }

    let read: RPCTransport.Fetch = { request in
        let values = ["eth_chainId": "0x1", "eth_call": "0x", "eth_estimateGas": "0x5208",
                      "eth_gasPrice": "0x1", "eth_getBalance": "0x10000"]
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        let value = try XCTUnwrap(values[try XCTUnwrap(body["method"] as? String)])
        return try JSONSerialization.data(withJSONObject: ["result": value])
    }
}

@MainActor
private final class PrivyPeer: PrivyWalletClient {
    private let signer = Curve25519.Signing.PrivateKey()
    let pair: PrivyAccounts
    var signedIn = false
    var accounts: PrivyAccounts? { didSet { signedIn = accounts != nil; onChange?(accounts) } }
    var interruptSetup = false
    var onOpen: (() -> Void)?
    var onChange: ((PrivyAccounts?) -> Void)?
    var opened = [Bool]()
    var requests = 0
    var onSend: ((EVMTransfer) throws -> String)?
    var onSign: (() -> Void)?
    var onPerpSign: ((HyperAction) async throws -> String)?
    var network = 1

    init(_ address: String) throws {
        pair = try XCTUnwrap(PrivyAccounts(owner: "fixture", ethereum: address,
                                          solana: Base58.encode(signer.publicKey.rawRepresentation)))
    }

    func open(createMissing: Bool) async throws -> PrivyAccounts? {
        opened.append(createMissing)
        onOpen?()
        if signedIn, accounts == nil {
            guard createMissing else { throw WalletError.invalid }
            accounts = pair
        }
        return accounts
    }
    func requestCode(email: String) async throws { XCTAssertEqual(email, "user@example.test") }
    func verify(email: String, code: String) async throws -> PrivyAccounts {
        guard code == "123456", email == "user@example.test" else { throw WalletError.invalid }
        signedIn = true
        if interruptSetup { throw WalletError.unavailable }
        accounts = pair
        return pair
    }
    func logout() async throws { accounts = nil }
    func perpProvider(for expected: PrivyAccounts) throws -> PrivyPerpProvider {
        XCTAssertEqual(expected, pair)
        return PrivyPerpProvider(chain: { self.network }) { action in
            self.requests += 1
            return try await XCTUnwrap(self.onPerpSign)(action)
        }
    }
    func send(_ transfer: EVMTransfer, from: PrivyAccounts, valid: () -> Bool) async throws -> String {
        XCTAssertEqual(from, pair)
        XCTAssertTrue(valid())
        requests += 1
        return try XCTUnwrap(onSend)(transfer)
    }
    func sign(_ transfer: SolanaTransfer, from: PrivyAccounts) async throws -> Data {
        XCTAssertEqual(from, pair)
        requests += 1
        let message = transfer.unsigned.dropFirst(65)
        let signature = try signer.signature(for: message)
        onSign?()
        return Data([1]) + signature + message
    }
}

final class SwapTests: XCTestCase {
    func testPrivyRequiresSeparatePublicAppAndClientIDs() {
        let app = "app-swapper-test"
        for invalid in [nil, "", "  ", "$(PRIVY_CLIENT_ID)", "your_public_ios_client_id",
                        app, "client with spaces", "client&extra=parameter", "example_secret_value"] {
            XCTAssertNil(PrivySettings(appID: app, clientID: invalid).clientID)
        }
        let ready = PrivySettings(appID: app, clientID: " client-bundled \n")
        XCTAssertEqual(ready.clientID, "client-bundled")
        #if DEBUG || PRIVY_DEVICE_SETUP
        XCTAssertNil(PrivySettings(appID: nil, clientID: nil).localKey)
        XCTAssertNil(ready.localKey)
        XCTAssertEqual(ready.withLocalClient("client-replace").clientID, ready.clientID)
        let local = PrivySettings(appID: app, clientID: nil)
        XCTAssertNotEqual(local.localKey, PrivySettings(appID: "different-project", clientID: nil).localKey)
        XCTAssertEqual(local.withLocalClient("client-ios").appID, app)
        XCTAssertEqual(local.withLocalClient("client-ios").clientID, "client-ios")
        #endif
    }

    @MainActor
    func testPrivyLoginRestoresReadAccessOnlyAndLogoutClearsBothAccounts() async throws {
        let f = try DepositPeer()
        let client = try PrivyPeer(f.address)
        let wallets = WalletStore(relay: nil, privy: client, preferences: f.defaults)
        let email = "user@example.test"
        await wallets.performPrivy(.open)
        await wallets.performPrivy(.send(email))
        await wallets.performPrivy(.verify(email, "654321"))
        XCTAssertFalse(wallets.connected)
        XCTAssertNotNil(wallets.error)
        await wallets.performPrivy(.verify(email, "123456"))
        XCTAssertEqual(wallets.privyAccounts, client.pair)
        XCTAssertTrue(WalletStore.hasWalletHistory(in: f.defaults), "Bypass onboarding before a wallet restore starts")
        let restored = WalletStore(relay: nil, privy: client, preferences: f.defaults)
        XCTAssertNil(restored.privyAccounts)
        XCTAssertEqual(client.opened, [true])
        await restored.restoreSavedPrivy()
        await restored.restoreSavedPrivy()
        XCTAssertEqual(client.opened, [true, false])
        XCTAssertEqual(restored.address(for: try XCTUnwrap(AssetRegistry.asset(id: "base.eth"))), f.address)
        XCTAssertEqual(restored.solanaAddress, client.pair.solana)
        XCTAssertNil(restored.bitcoinAccount)
        XCTAssertEqual(client.requests, 0)
        await restored.performPrivy(.logout)
        XCTAssertNil(restored.solanaAddress)
        XCTAssertTrue(restored.evmAccounts.isEmpty)
        XCTAssertFalse(restored.connected)
    }

    @MainActor
    func testVerifiedPrivySessionCanFinishWalletSetupWithoutAnotherCode() async throws {
        let f = try DepositPeer()
        let client = try PrivyPeer(f.address)
        let wallets = WalletStore(relay: nil, privy: client, preferences: f.defaults)
        client.interruptSetup = true
        let verified = await wallets.performPrivy(.verify("user@example.test", "123456"))
        XCTAssertFalse(verified)
        XCTAssertTrue(wallets.privySessionOnly)
        XCTAssertFalse(wallets.connected)
        XCTAssertNil(wallets.solanaAddress)
        XCTAssertTrue(wallets.evmAccounts.isEmpty)
        await wallets.performPrivy(.restore)
        XCTAssertTrue(wallets.privySessionOnly)
        XCTAssertNil(wallets.privyAccounts)
        await wallets.performPrivy(.open)
        XCTAssertEqual(client.opened, [false, true])
        XCTAssertEqual(wallets.privyAccounts, client.pair)
        XCTAssertFalse(wallets.privySessionOnly)
        XCTAssertNil(wallets.error)
        XCTAssertEqual(client.requests, 0)
    }

    @MainActor
    func testCancelledPrivyLoginCannotAttachALateWallet() async throws {
        let f = try DepositPeer()
        let client = try PrivyPeer(f.address)
        let wallets = WalletStore(relay: nil, privy: client, preferences: f.defaults)
        client.onOpen = { [weak wallets] in wallets?.cancelRequest() }
        let opened = await wallets.performPrivy(.open)
        XCTAssertFalse(opened)
        client.accounts = client.pair
        XCTAssertTrue(wallets.privySessionOnly)
        XCTAssertFalse(wallets.connected)
        XCTAssertFalse(wallets.busy)
        XCTAssertNil(wallets.privyAccounts)
        await wallets.performPrivy(.logout)
        XCTAssertFalse(wallets.privySessionOnly)
        XCTAssertFalse(client.signedIn)
        XCTAssertEqual(client.requests, 0)
    }

    @MainActor
    func testPrivyPerpsSharesThePromptLockAndRejectsLateOrChangedSessions() async throws {
        let peer = try DepositPeer()
        let client = try PrivyPeer(peer.address)
        let wallets = WalletStore(relay: nil, privy: client, preferences: peer.defaults)
        XCTAssertThrowsError(try wallets.perpSigner())
        client.accounts = client.pair
        await wallets.performPrivy(.open)
        let original = try wallets.perpSigner()
        let action = try HyperAction(net: .testnet, asset: 3, leverage: 2, quote: nil,
                                     id: "0x" + String(repeating: "12", count: 16), nonce: 1_700_000_000_000)
        client.onPerpSign = { [weak wallets] _ in
            XCTAssertTrue(wallets?.busy == true)
            XCTAssertThrowsError(try wallets?.perpSigner())
            wallets?.interruptPrivyReview()
            await Task.yield()
            return "late-result"
        }
        do {
            _ = try await original.sign(1, action, { true })
            XCTFail("An interrupted signature was accepted")
        } catch {}
        XCTAssertFalse(wallets.busy)
        XCTAssertFalse(original.current())
        let second = try wallets.perpSigner()
        client.onPerpSign = { [weak client] _ in
            client?.network = 8453
            return "wrong-network"
        }
        do {
            _ = try await second.sign(1, action, { true })
            XCTFail("Chain change during the prompt was ignored")
        } catch {}
        XCTAssertFalse(wallets.busy)
        client.accounts = nil
        client.accounts = client.pair
        await wallets.performPrivy(.open)
        XCTAssertFalse(second.current())
        XCTAssertEqual(client.requests, 2)
    }

    @MainActor
    func testPrivyBindsPreviewToSessionAndReservesBeforeSendingExactEvmPayload() async throws {
        let f = try DepositPeer()
        let client = try PrivyPeer(f.address)
        let wallets = WalletStore(relay: nil, privy: client, preferences: f.defaults)
        let store = GameStore(defaults: f.defaults)
        XCTAssertTrue(store.addOrder(f.order))
        let asset = try XCTUnwrap(AssetRegistry.asset(id: f.order.fromId))
        client.accounts = client.pair
        await wallets.performPrivy(.open)
        let stale = try await wallets.prepareDeposit(f.order, asset: asset, sender: f.address, store: store, fetch: f.read)
        client.accounts = nil
        client.accounts = client.pair
        await wallets.performPrivy(.open)
        do {
            try await wallets.send(stale, asset: asset, store: store) { true }
            XCTFail("A reconnect must not reactivate a preview")
        } catch WalletError.invalid {}
        XCTAssertTrue(store.activeOrder?.acceptsDeposit() == true)
        let hash = "0x" + String(repeating: "c", count: 64)
        client.onSend = { transfer in
            XCTAssertTrue(GameStore(defaults: f.defaults).activeOrder?.walletPending == true)
            let rpc = try PrivyWallet.request(for: transfer)
            XCTAssertEqual(rpc.method, "eth_sendTransaction")
            let data = Data(try XCTUnwrap(rpc.params.first).utf8)
            XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: data),
                           ["chainId": "0x1", "from": f.address, "to": f.order.depositAddress, "data": "0x", "value": "0x1"])
            return hash
        }
        let review = try await wallets.prepareDeposit(f.order, asset: asset, sender: f.address, store: store, fetch: f.read)
        XCTAssertEqual(client.requests, 0)
        try await wallets.send(review, asset: asset, store: store) { true }
        XCTAssertEqual(store.activeOrder?.submittedTx, hash)
        XCTAssertNil(store.activeOrder?.depositTx)
        do {
            try await wallets.send(review, asset: asset, store: store) { true }
            XCTFail("Reused a consumed Privy preview")
        } catch WalletError.invalid {}
        XCTAssertEqual(client.requests, 1)
    }

    @MainActor
    func testPrivyWalletReplacementDuringSendLeavesTheOriginalOrderLocked() async throws {
        let f = try DepositPeer()
        let client = try PrivyPeer(f.address)
        client.accounts = client.pair
        let wallets = WalletStore(relay: nil, privy: client, preferences: f.defaults)
        await wallets.performPrivy(.restore)
        let store = GameStore(defaults: f.defaults)
        XCTAssertTrue(store.addOrder(f.order))
        let asset = try XCTUnwrap(AssetRegistry.asset(id: f.order.fromId))
        let review = try await wallets.prepareDeposit(f.order, asset: asset, sender: f.address, store: store, fetch: f.read)
        client.onSend = { [unowned client] _ in
            client.accounts = PrivyAccounts(owner: client.pair.owner, ethereum: f.address, solana: client.pair.solana,
                                           solanaID: "replacement")
            return "0x" + String(repeating: "a", count: 64)
        }
        do {
            try await wallets.send(review, asset: asset, store: store) { true }
            XCTFail("An unverified session cannot complete the handoff")
        } catch WalletError.uncertain {}
        XCTAssertNil(wallets.privyAccounts)
        let saved = GameStore(defaults: f.defaults).activeOrder
        XCTAssertTrue(saved?.walletPending == true)
        XCTAssertNil(saved?.submittedTx)
        XCTAssertEqual(client.requests, 1)
    }

    @MainActor
    func testPrivyDeclineStaysLockedAcrossRestart() async throws {
        let f = try DepositPeer()
        let client = try PrivyPeer(f.address)
        client.accounts = client.pair
        client.onSend = { _ in throw WalletError.rejected }
        let wallets = WalletStore(relay: nil, privy: client, preferences: f.defaults)
        await wallets.performPrivy(.restore)
        let store = GameStore(defaults: f.defaults)
        XCTAssertTrue(store.addOrder(f.order))
        let asset = try XCTUnwrap(AssetRegistry.asset(id: f.order.fromId))
        let review = try await wallets.prepareDeposit(f.order, asset: asset, sender: f.address, store: store, fetch: f.read)
        do {
            try await wallets.send(review, asset: asset, store: store) { true }
            XCTFail("A refusal is not a submission")
        } catch WalletError.uncertain {}
        let restored = GameStore(defaults: f.defaults)
        XCTAssertTrue(restored.activeOrder?.walletPending == true)
        XCTAssertThrowsError(try restored.reservePayment(f.order))
        XCTAssertEqual(client.requests, 1)
    }

    @MainActor
    func testPrivySolanaChecksTheSignedMessageAndStopsAfterAnInterruption() async throws {
        for interrupted in [true, false] {
            let f = try DepositPeer()
            let client = try PrivyPeer(f.address)
            client.accounts = client.pair
            let store = GameStore(defaults: f.defaults)
            let asset = try XCTUnwrap(AssetRegistry.asset(id: "solana.sol"))
            let order = LocalOrder(localId: "sol", orderId: UUID().uuidString, quoteId: UUID().uuidString,
                                   fromId: asset.id, toId: "base.usdc", fromKind: nil, toKind: nil,
                                   amountIn: "0.000000001", estimatedOut: "1", hopCount: 1, status: "awaiting_deposit",
                                   depositAddress: "AudWhsmisRbaSm9SnDTa4VfyiPV9iEmBqw2MkDQRNG7E",
                                   depositDeadline: f.order.depositDeadline, toAddress: f.address, createdAt: Date(),
                                   vaultId: UUID().uuidString, riftCreatedAt: Date().ISO8601Format())
            XCTAssertTrue(store.addOrder(order))
            var broadcasts = 0
            let wallets = WalletStore(relay: nil, privy: client, preferences: f.defaults) { bytes, signature in
                XCTAssertTrue(store.activeOrder?.walletPending == true)
                XCTAssertEqual(Base58.encode(bytes.subdata(in: 1..<65)), signature)
                broadcasts += 1
            }
            await wallets.performPrivy(.restore)
            client.onSign = { [weak wallets] in
                XCTAssertTrue(store.activeOrder?.walletPending == true)
                if interrupted { wallets?.interruptPrivyReview() }
            }
            let review = try await wallets.prepareDeposit(order, asset: asset, sender: client.pair.solana, store: store) { request in
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
                let result: Any
                switch body["method"] as? String {
                case "getGenesisHash": result = "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d"
                case "getBalance": result = ["value": 10000]
                case "getLatestBlockhash": result = ["value": ["blockhash": "11111111111111111111111111111111"]]
                case "getFeeForMessage": result = ["value": 5000]
                case "simulateTransaction":
                    result = ["value": ["err": NSNull(), "preBalances": [10000], "postBalances": [4999]] as [String: Any]]
                default: throw WalletError.invalid
                }
                return try JSONSerialization.data(withJSONObject: ["result": result])
            }
            do {
                try await wallets.send(review, asset: asset, store: store) { true }
                XCTAssertFalse(interrupted)
            } catch WalletError.uncertain { XCTAssertTrue(interrupted) }
            XCTAssertEqual(client.requests, 1)
            XCTAssertEqual(broadcasts, interrupted ? 0 : 1)
            XCTAssertEqual(store.activeOrder?.walletPending, interrupted)
        }
    }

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
        let schemes = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String])
        for (choice, scheme) in [(WalletChoice.metamask, "metamask"), (.rainbow, "rainbow"), (.bifrost, "bifrostwallet")] {
            let link = try XCTUnwrap(choice.pairingURL(uri))
            XCTAssertEqual(link.scheme, scheme)
            XCTAssertTrue(schemes.contains(scheme))
            XCTAssertEqual(link.host, "wc")
            XCTAssertEqual(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
                           [URLQueryItem(name: "uri", value: uri)])
        }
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
        func approval(_ topic: String, method: String? = nil, ttl: TimeInterval = 60) -> Session {
            let namespace = SessionNamespace(accounts: [account],
                                             methods: method.map { [$0] } ?? ["eth_accounts", "eth_chainId"], events: [])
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
        sessions = [approval("active", method: "eth_sendTransaction")]
        XCTAssertNil(restored.session)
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
                                     methods: ["getAccountAddresses"], events: ["bip122_addressesChanged"])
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
        func approval(_ topic: String, _ namespace: String, _ caip: String, _ methods: Set<String>) throws -> Session {
            let account = try XCTUnwrap(Account(caip))
            let scope = SessionNamespace(accounts: [account], methods: methods, events: [])
            return Session(topic: topic, pairingTopic: uri.topic, peer: peer, requiredNamespaces: [:],
                           namespaces: [namespace: scope], sessionProperties: nil, scopedProperties: nil,
                           expiryDate: Date().addingTimeInterval(120))
        }
        let eth = "0x1111111111111111111111111111111111111111"
        let evm = try approval("existing", "eip155", "eip155:1:\(eth)", ["eth_accounts", "eth_chainId"])
        let valid = try approval("active", "bip122", "\(BitcoinTransfer.chain):\(btc)", ["getAccountAddresses"])
        let invalid = try approval("testnet", "bip122", "bip122:00000000da84f2bafbbc53dee25a72ae:\(btc)", ["getAccountAddresses"])
        let broad = try approval("wrong", "bip122", "\(BitcoinTransfer.chain):\(btc)", ["getAccountAddresses", "sendTransfer"])
        var revoked = [String]()
        let relay = WalletConnectBridge(defaults: defaults, sessions: { [valid, evm, invalid, broad] }, revoke: { revoked.append($0) })
        relay.listen(uri, choice: .google) { _ in }
        relay.settled(evm)
        for bad in [invalid, broad] {
            relay.listen(uri, choice: .bitcoinQR) { result in
                if case .success = result { XCTFail("Unsupported Bitcoin session") }
            }
            relay.settled(bad)
            XCTAssertNil(relay.bitcoinAddress)
        }
        relay.listen(uri, choice: .bifrost) { _ in }
        relay.settled(valid)
        XCTAssertEqual(relay.bitcoinAddress, btc)
        XCTAssertTrue(relay.supportsDiscovery)
        let invoice = bitcoinInvoice(amount: "0.00010001")
        let deposit = try relay.scope(for: invoice, sender: btc)
        XCTAssertFalse(relay.permits(invoice, sender: btc))
        XCTAssertEqual(try WalletConnectBridge.proposal(bitcoin: true)["bip122"]?.methods, ["getAccountAddresses"])
        XCTAssertEqual(try WalletConnectBridge.proposal(bitcoin: true, deposit: deposit)["bip122"]?.methods, ["sendTransfer"])
        XCTAssertEqual(relay.address(1), eth)
        XCTAssertEqual(relay.choice, .google)
        XCTAssertEqual(relay.bitcoinChoice, .bifrost)
        XCTAssertEqual(WalletChoice.bifrost.pairingURL("wc:fixture")?.absoluteString, "bifrostwallet://wc?uri=wc%3Afixture")
        relay.disconnect(bitcoin: true)
        XCTAssertEqual(revoked, ["testnet", "wrong", "active"])
        XCTAssertNil(relay.bitcoinAddress)
        XCTAssertEqual(relay.address(1), eth)
    }

    @MainActor
    func testReownDepositRequiresFreshPairingAndPinsBothSessionsAndTheWholeInvoice() throws {
        let f = try DepositPeer()
        let relay = f.relay
        XCTAssertEqual(try WalletConnectBridge.proposal(bitcoin: false)["eip155"]?.methods, ["eth_accounts", "eth_chainId"])
        let scope = try relay.scope(for: f.order, sender: f.address)
        let proposal = try XCTUnwrap(WalletConnectBridge.proposal(bitcoin: false, deposit: scope)["eip155"])
        XCTAssertEqual(proposal.chains?.map(\.absoluteString), ["eip155:1"])
        XCTAssertEqual(proposal.methods, ["eth_sendTransaction"])
        XCTAssertFalse(relay.permits(f.order, sender: f.address))
        let grant = try f.approval(topic: "deposit", pairing: "permission")
        relay.listen(f.uri("permission"), choice: .qr, deposit: scope) { _ in XCTFail("Cancelled access") }
        relay.stopWaiting()
        relay.settled(grant)
        XCTAssertEqual(f.revoked, [grant.topic])
        for bad in [try f.approval(topic: "other-chain", pairing: "p1", chain: 8453),
                    try f.approval(topic: "other-account", pairing: "p2", address: f.order.depositAddress),
                    try f.approval(topic: "broad", pairing: "p3", methods: ["personal_sign", "eth_sendTransaction"]),
                    try f.approval(topic: "read-only", pairing: "p4", methods: ["eth_chainId", "eth_accounts"])] {
            XCTAssertThrowsError(try f.authorize(bad))
            XCTAssertFalse(relay.permits(f.order, sender: f.address))
        }
        try f.authorize(try f.approval(topic: "once", pairing: "p5"))
        XCTAssertTrue(relay.permits(f.order, sender: f.address))
        XCTAssertFalse(relay.permits(f.order, sender: f.order.depositAddress))
        var changed = f.order
        changed.amountIn = "0.02"
        XCTAssertFalse(relay.permits(changed, sender: f.address))
        changed = f.order
        changed.vaultId = UUID().uuidString
        XCTAssertFalse(relay.permits(changed, sender: f.address))
        changed = f.order
        changed.walletPending = true
        XCTAssertFalse(relay.permits(changed, sender: f.address))
        let restored = WalletConnectBridge(defaults: f.defaults, sessions: { f.sessions }, revoke: { _ in })
        XCTAssertEqual(restored.address(1), f.address)
        XCTAssertFalse(restored.permits(f.order, sender: f.address))
        relay.sessionChanged("read")
        XCTAssertFalse(relay.permits(f.order, sender: f.address))
        XCTAssertEqual(f.revoked.last, "once")
        try f.authorize(try f.approval(topic: "next", pairing: "p6"))
        let original = f.sessions[0]
        f.sessions[0] = try f.approval(topic: "read", pairing: "changed", methods: ["eth_accounts", "eth_chainId"])
        XCTAssertFalse(relay.permits(f.order, sender: f.address))
        f.sessions[0] = original
        relay.sessionChanged("next")
        XCTAssertFalse(relay.permits(f.order, sender: f.address))
        XCTAssertTrue(f.requests.isEmpty)
        XCTAssertFalse(f.revoked.contains("read"))
    }

    @MainActor
    func testReownHandoffLocksBeforeSendingMatchesResponsesAndConsumesAccess() async throws {
        let f = try DepositPeer()
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = GameStore(defaults: f.defaults, ordersURL: file)
        XCTAssertTrue(store.addOrder(f.order))
        let wallets = WalletStore(relay: f.relay)
        let asset = try XCTUnwrap(AssetRegistry.asset(id: f.order.fromId))
        let checked = expectation(description: "Only the reviewed payload reached the fake wallet")
        f.onRequest = { request in
            XCTAssertTrue(GameStore(defaults: f.defaults, ordersURL: file).activeOrder?.walletPending == true)
            XCTAssertEqual(request.topic, "one-use")
            XCTAssertEqual(request.method, "eth_sendTransaction")
            XCTAssertEqual(request.chainId.absoluteString, "eip155:1")
            let payload = try request.params.get([[String: String]].self)
            XCTAssertEqual(payload, [["from": f.address, "to": f.order.depositAddress, "value": "0x1",
                                      "chainId": "0x1", "data": "0x"]])
            checked.fulfill()
        }
        try f.authorize(try f.approval(topic: "one-use", pairing: "access"))
        let review = try await wallets.prepareDeposit(f.order, asset: asset, sender: f.address, store: store, fetch: f.read)
        let attempt = Task { try await wallets.send(review, asset: asset, store: store) { true } }
        await fulfillment(of: [checked], timeout: 4)
        let request = try XCTUnwrap(f.requests.first)
        XCTAssertFalse(f.relay.permits(f.order, sender: f.address))
        let hash = "0x" + String(repeating: "a", count: 64)
        func respond(_ topic: String, _ chain: Int, wrongID: Bool = false) throws {
            let id = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request.id), options: .fragmentsAllowed)
            let object: [String: Any] = ["topic": topic, "chainId": "eip155:\(chain)", "result": hash,
                                         "id": wrongID ? 0 : id]
            f.relay.received(try JSONDecoder().decode(Response.self, from: JSONSerialization.data(withJSONObject: object)))
        }
        try respond("read", 1)
        try respond("one-use", 8453)
        try respond("one-use", 1, wrongID: true)
        XCTAssertTrue(wallets.busy)
        XCTAssertTrue(store.activeOrder?.walletPending == true)
        try respond("one-use", 1)
        try await attempt.value
        try respond("one-use", 1)
        XCTAssertEqual(GameStore(defaults: f.defaults, ordersURL: file).activeOrder?.submittedTx, hash)
        XCTAssertNil(store.activeOrder?.depositTx)
        XCTAssertEqual(f.revoked, ["one-use"])
        do {
            try await wallets.send(review, asset: asset, store: store) { true }
            XCTFail("Reused preview")
        } catch WalletError.invalid {}
        XCTAssertEqual(f.requests.count, 1)
    }

    @MainActor
    func testRejectedReownTransferStaysLockedAfterRestartButKeepsReadAccess() async throws {
        let f = try DepositPeer()
        let store = GameStore(defaults: f.defaults)
        XCTAssertTrue(store.addOrder(f.order))
        let wallets = WalletStore(relay: f.relay)
        let asset = try XCTUnwrap(AssetRegistry.asset(id: f.order.fromId))
        try f.authorize(try f.approval(topic: "declined", pairing: "permission"))
        let review = try await wallets.prepareDeposit(f.order, asset: asset, sender: f.address, store: store, fetch: f.read)
        f.onRequest = { [unowned f] request in
            let id = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request.id), options: .fragmentsAllowed)
            let object: [String: Any] = ["topic": request.topic, "chainId": request.chainId.absoluteString,
                                         "id": id, "result": ["code": 4001, "message": "Declined"]]
            f.relay.received(try JSONDecoder().decode(Response.self, from: JSONSerialization.data(withJSONObject: object)))
        }
        do {
            try await wallets.send(review, asset: asset, store: store) { true }
            XCTFail("A refusal is not a submission")
        } catch WalletError.rejected {}
        let restored = GameStore(defaults: f.defaults)
        let pending = try XCTUnwrap(restored.activeOrder)
        XCTAssertEqual(pending.walletPending, true)
        XCTAssertNil(pending.submittedTx)
        XCTAssertThrowsError(try restored.reservePayment(pending))
        XCTAssertEqual(f.relay.address(1), f.address)
        XCTAssertEqual(f.revoked, ["declined"])
        XCTAssertEqual(f.requests.count, 1)
    }

    @MainActor
    func testReownInterruptionAndPermissionChangeCannotReleasePaymentOrRedirectIt() async throws {
        let f = try DepositPeer()
        let store = GameStore(defaults: f.defaults)
        XCTAssertTrue(store.addOrder(f.order))
        let wallets = WalletStore(relay: f.relay)
        let asset = try XCTUnwrap(AssetRegistry.asset(id: f.order.fromId))
        try f.authorize(try f.approval(topic: "first", pairing: "access"))
        let previous = try await wallets.prepareDeposit(f.order, asset: asset, sender: f.address, store: store, fetch: f.read)
        f.relay.sessionChanged("first")
        do {
            try await wallets.send(previous, asset: asset, store: store) { true }
            XCTFail("Changed permission")
        } catch WalletError.invalid {}
        XCTAssertTrue(f.requests.isEmpty)
        XCTAssertTrue(store.activeOrder?.acceptsDeposit() == true)
        try f.authorize(try f.approval(topic: "second", pairing: "new"))
        let review = try await wallets.prepareDeposit(f.order, asset: asset, sender: f.address, store: store, fetch: f.read)
        f.onRequest = { _ in throw URLError(.timedOut) }
        do {
            try await wallets.send(review, asset: asset, store: store) { true }
            XCTFail("A timeout is not a submission")
        } catch WalletError.uncertain {}
        XCTAssertEqual(f.requests.count, 1)
        XCTAssertEqual(f.revoked, ["first", "second"])
        XCTAssertTrue(GameStore(defaults: f.defaults).activeOrder?.walletPending == true)
        XCTAssertThrowsError(try store.reservePayment(f.order))
    }

    private func bitcoinInvoice(amount: String) -> LocalOrder {
        let now = Date()
        return LocalOrder(localId: "local", orderId: UUID().uuidString, quoteId: UUID().uuidString, fromId: "bitcoin.btc",
                          toId: "base.usdc", fromKind: nil, toKind: nil, amountIn: amount, estimatedOut: "10",
                          hopCount: 1, status: "awaiting_deposit", depositAddress: "1BoatSLRHtKNngkdXEeobR76b53LETtpyT",
                          depositDeadline: now.addingTimeInterval(300).ISO8601Format(),
                          toAddress: "0x1111111111111111111111111111111111111111", createdAt: now,
                          vaultId: UUID().uuidString, riftCreatedAt: now.ISO8601Format())
    }

    func testBitcoinConfirmedFundsAndExactWalletRequest() throws {
        let account = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        let recipient = "1BoatSLRHtKNngkdXEeobR76b53LETtpyT"
        var order = bitcoinInvoice(amount: "0.00010001")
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
        let order = bitcoinInvoice(amount: "0.0001")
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

    func testERC20PreflightRequiresSuccessfulCallOfTheReviewedTransfer() async throws {
        let asset = try XCTUnwrap(AssetRegistry.asset(id: "ethereum.usdc"))
        let sender = "0x1111111111111111111111111111111111111111"
        let recipient = "0x2222222222222222222222222222222222222222"
        let now = Date()
        let order = LocalOrder(localId: "fixture", orderId: UUID().uuidString, quoteId: UUID().uuidString,
                               fromId: asset.id, toId: "base.usdc", fromKind: nil, toKind: nil, amountIn: "1.25",
                               estimatedOut: "1.2", hopCount: 1, status: "awaiting_deposit", depositAddress: recipient,
                               depositDeadline: now.addingTimeInterval(600).ISO8601Format(), toAddress: sender,
                               createdAt: now, vaultId: UUID().uuidString, riftCreatedAt: now.ISO8601Format())
        var success = false
        var simulated: [String: String]?
        let read: RPCTransport.Fetch = { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            let value: String
            switch body["method"] as? String {
            case "eth_chainId": value = "0x1"
            case "eth_getBalance": value = "0x10000"
            case "eth_call":
                let call = try XCTUnwrap((body["params"] as? [Any])?.first as? [String: String])
                let data = try XCTUnwrap(call["data"])
                if data == "0x313ce567" { value = "0x6" }
                else if data.hasPrefix("0x70a08231") { value = "0x1312d0" }
                else {
                    simulated = call
                    value = "0x" + String(repeating: "0", count: 63) + (success ? "1" : "0")
                }
            case "eth_estimateGas": value = "0x5208"
            case "eth_gasPrice": value = "0x1"
            default: XCTFail("Unexpected RPC method"); throw WalletError.invalid
            }
            return Data("{\"result\":\"\(value)\"}".utf8)
        }
        do {
            _ = try await ChainRPC.review(order, asset: asset, sender: sender, fetch: read)
            XCTFail("Accepted an ERC-20 transfer returning false")
        } catch WalletError.simulation {}
        success = true
        let review = try await ChainRPC.review(order, asset: asset, sender: sender, fetch: read)
        guard case .evm(let transfer) = review.transfer else { return XCTFail() }
        XCTAssertEqual(transfer.payload, simulated)
        XCTAssertEqual(transfer.to, asset.address?.lowercased())
        XCTAssertTrue(transfer.matches(order, sender: sender))
        var changed = order
        changed.amountIn = "1.250001"
        XCTAssertFalse(transfer.matches(changed, sender: sender))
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
        func cost(_ json: String, amount: UInt64 = 0, rent: UInt64 = 0) throws -> NetworkCost {
            let result = try JSONDecoder().decode(SolanaSimulation.self, from: Data(json.utf8))
            return try .solana(simulation: result, balance: 10_000_000, nativeAmount: .init(amount),
                               messageFee: 5000, rent: rent)
        }
        let spl = #"{"err":null,"fee":5000,"preBalances":[10000000,0],"postBalances":[7955720,2039280]}"#
        XCTAssertEqual(try cost(spl, rent: 2_039_280).summary, "Estimated fee: 0.000005 SOL\nAccount rent: 0.00203928 SOL")
        XCTAssertThrowsError(try cost(spl))
        XCTAssertThrowsError(try cost(spl, rent: 2_039_279))
        let fallback = #"{"err":null,"accounts":[{"owner":"11111111111111111111111111111111","lamports":8995000}]}"#
        XCTAssertEqual(try cost(fallback, amount: 1_000_000).fee, 5000)
        XCTAssertThrowsError(try cost(fallback, amount: 1_000_001))
        let sol = #"{"err":null,"fee":5000,"preBalances":[10000000],"postBalances":[8995000]}"#
        XCTAssertEqual(try cost(sol, amount: 1_000_000).rent, 0)
        XCTAssertThrowsError(try cost(sol, amount: 999_999))
        XCTAssertThrowsError(try cost(sol.replacingOccurrences(of: ":5000", with: ":4999"), amount: 1_000_000))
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

    func testSPLSimulationChecksBothTokenBalancesAndNewAccountRent() async throws {
        let asset = try XCTUnwrap(AssetRegistry.asset(id: "solana.usdc"))
        let mint = try XCTUnwrap(asset.address)
        let sender = "JDB2A9CMeuSUc2MaUvQR3HeLteaLiK6XyVN4r5LErTgD"
        let recipient = "AudWhsmisRbaSm9SnDTa4VfyiPV9iEmBqw2MkDQRNG7E"
        let source = "GDLc4gYprWqacwUnihPUnJKAybmffzoYvAra3QaJ6vTm"
        let target = "9CTpTdYb71wFytHUQeRk1tKDZxUWe9fJuXYhakjVBTWW"
        let now = Date()
        let order = LocalOrder(localId: "spl", orderId: UUID().uuidString, quoteId: UUID().uuidString,
                               fromId: asset.id, toId: "base.usdc", fromKind: nil, toKind: nil,
                               amountIn: "1.25", estimatedOut: "1.24", hopCount: 1, status: "awaiting_deposit",
                               depositAddress: recipient, depositDeadline: now.addingTimeInterval(600).ISO8601Format(),
                               toAddress: "0x1111111111111111111111111111111111111111", createdAt: now,
                               vaultId: UUID().uuidString, riftCreatedAt: now.ISO8601Format())
        func account(_ data: Data, rent: Int = 2_039_280) -> [String: Any] {
            ["data": [data.base64EncodedString(), "base64"], "owner": TokenProgram.id.base58EncodedString, "lamports": rent]
        }
        func token(_ owner: String, _ units: UInt64, rent: Int = 2_039_280) -> [String: Any] {
            var data = Data(Base58.decode(mint) + Base58.decode(owner))
            data.append(contentsOf: withUnsafeBytes(of: units.littleEndian) { Array($0) })
            data.append(Data(count: 165 - data.count))
            data[108] = 1
            return account(data, rent: rent)
        }
        let payer: [String: Any] = ["owner": SystemProgram.id.base58EncodedString, "lamports": 7_955_720]
        var after = [payer, token(sender, 0), token(recipient, 1_250_000)]
        let read: RPCTransport.Fetch = { request in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
            let params = try XCTUnwrap(body["params"] as? [Any])
            let result: Any
            switch body["method"] as? String {
            case "getGenesisHash": result = "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d"
            case "getAccountInfo":
                switch params[0] as? String {
                case mint:
                    var data = Data(count: 82)
                    data[44] = 6
                    data[45] = 1
                    result = ["value": account(data)]
                case source: result = ["value": token(sender, 1_250_000)]
                case target: result = ["value": NSNull()]
                default: throw WalletError.invalid
                }
            case "getBalance": result = ["value": 10_000_000]
            case "getLatestBlockhash": result = ["value": ["blockhash": "11111111111111111111111111111111"]]
            case "getFeeForMessage": result = ["value": 5_000]
            case "getMinimumBalanceForRentExemption":
                XCTAssertEqual(params[0] as? Int, 165)
                result = 2_039_280
            case "simulateTransaction":
                let options = try XCTUnwrap(params[1] as? [String: Any])
                let accounts = try XCTUnwrap(options["accounts"] as? [String: Any])
                XCTAssertEqual(accounts["addresses"] as? [String], [sender, source, target])
                result = ["value": ["err": NSNull(), "accounts": after] as [String: Any]]
            default: throw WalletError.invalid
            }
            return try JSONSerialization.data(withJSONObject: ["result": result])
        }
        let review = try await ChainRPC.review(order, asset: asset, sender: sender, fetch: read)
        XCTAssertEqual(review.cost.rent, 2_039_280)
        for changed in [[payer, token(sender, 1), token(recipient, 1_250_000)],
                        [payer, token(sender, 0), token(recipient, 1_249_999)],
                        [payer, token(sender, 0), token(sender, 1_250_000)],
                        [payer, token(sender, 0), token(recipient, 1_250_000, rent: 1)]] {
            after = changed
            do {
                _ = try await ChainRPC.review(order, asset: asset, sender: sender, fetch: read)
                XCTFail("Accepted inconsistent token account effects")
            } catch WalletError.simulation {}
        }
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
        let identity = try XCTUnwrap(fields.first { $0.name == "app_url" }?.value.flatMap(URL.init(string:)))
        if provider == .phantom {
            XCTAssertEqual(identity.scheme, URL(string: redirect)?.scheme)
        } else {
            XCTAssertEqual(identity.scheme, "https")
        }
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
