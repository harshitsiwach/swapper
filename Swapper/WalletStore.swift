import CoinbaseWalletSDK
import Foundation
import UIKit

enum WalletChoice: String, CaseIterable {
    case phantom = "Phantom", coinbase = "Coinbase Wallet"
    case solflare = "Solflare", backpack = "Backpack"
    case bifrost = "Bifrost Wallet", bitcoinQR = "Bitcoin WalletConnect"
    case metamask = "MetaMask", rainbow = "Rainbow", qr = "WalletConnect"
    case apple = "Apple", google = "Google", email = "Email"
    var isBitcoin: Bool { self == .bifrost || self == .bitcoinQR }
    var isQR: Bool { self == .qr || self == .bitcoinQR }

    var appStoreURL: URL? {
        let id: String
        switch self {
        case .coinbase: id = "1278383455"
        case .metamask: id = "1438144202"
        case .rainbow: id = "1457119021"
        case .phantom: id = "1598432977"
        case .solflare: id = "1580902717"
        case .backpack: id = "6445964121"
        case .bifrost: id = "1577198351"
        case .apple, .google, .email, .qr, .bitcoinQR: return nil
        }
        return URL(string: "https://apps.apple.com/app/id\(id)")
    }

    var isSocial: Bool {
        switch self {
        case .apple, .google, .email: return true
        default: return false
        }
    }

    // Match Reown's mobile web wallet handoff. Never follow a URL supplied by a peer.
    private var endpoint: String? {
        switch self {
        case .apple, .google, .email: return "https://web-wallet.walletconnect.org/wc"
        case .metamask: return "metamask://wc"
        case .rainbow: return "rainbow://wc"
        case .bifrost: return "bifrostwallet://wc"
        case .phantom, .solflare, .backpack, .coinbase, .qr, .bitcoinQR: return nil
        }
    }

    var nativeRelayEndpoint: URL? {
        guard !isSocial, let endpoint else { return nil }
        return URL(string: endpoint)
    }

    func pairingURL(_ uri: String) -> URL? {
        guard let endpoint, uri.hasPrefix("wc:"),
              let encoded = uri.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        let provider = isSocial ? "&provider=\(rawValue.lowercased())" : ""
        return URL(string: "\(endpoint)?uri=\(encoded)\(provider)")
    }

    func requestURL(id: String, topic: String) -> URL? {
        guard let endpoint, var url = URLComponents(string: endpoint) else { return nil }
        url.queryItems = [URLQueryItem(name: "requestId", value: id), URLQueryItem(name: "sessionTopic", value: topic)]
        return url.url
    }
}

@MainActor
final class WalletStore: ObservableObject {
    @Published private(set) var solana = SolanaSession.load()
    @Published private(set) var evmName: String?
    @Published private(set) var bitcoinName: String?
    @Published private(set) var discoveringBitcoin = false
    @Published private(set) var pairingURI: String?
    @Published private(set) var signingIn: WalletChoice?
    @Published private(set) var privyAccounts: PrivyAccounts?
    @Published private(set) var privySessionOnly = false
    @Published private(set) var checkingPrivy = false
    @Published private(set) var progress: String?
    @Published private(set) var canCancel = false
    @Published var unavailableWallet: WalletChoice?
    @Published var error: String?

    private let relay: WalletConnectBridge?
    @Published private var privy: PrivyWalletClient?
    private let broadcast: (Data, String) async throws -> Void
    private let preferences: UserDefaults
    private let restoreKey = "swapper.wallet.privy"
    private var privyRevision = 0
    private var previewID: UUID?
    private var perpPrompt: UUID?
    private let coinbaseKey = "swapper.wallet.coinbase"
    private var coinbase: String? {
        guard CoinbaseWalletSDK.shared.isConnected() else { return nil }
        return UserDefaults.standard.string(forKey: coinbaseKey)
    }
    private var callback: ((URL) -> Void)?
    private var expectedSolana: SolanaWallet?
    private var expectingCoinbase = false
    private var cancel: ((WalletError) -> Void)?
    private var outstanding: UUID?
    private var timeout: Task<Void, Never>?

    var supportsRelay: Bool { relay != nil }
    var supportsPrivy: Bool { privy != nil }
    var canOpenPrivy: Bool { privy != nil && evmName == nil && solana == nil && privyAccounts == nil }
    var solanaAddress: String? { privyAccounts?.solana ?? solana?.address }
    var busy: Bool { progress != nil }
    var connected: Bool { evmName != nil || solana != nil || bitcoinName != nil }
    static func hasWalletHistory(in preferences: UserDefaults) -> Bool {
        preferences.dictionaryRepresentation().keys.contains { $0.hasPrefix("swapper.wallet.") }
            || SolanaSession.hasStoredSession
    }
    var supportsDiscovery: Bool { relay?.supportsDiscovery == true }
    var portfolioAddresses: BitcoinAddresses? { relay?.portfolioAddresses }

    func discoverBitcoin() async {
        guard !busy, let relay, relay.supportsDiscovery else { return }
        error = nil
        discoveringBitcoin = true
        progress = relay.bitcoinChoice.isQR ? "Check the device paired with Bitcoin" : "Check your Bitcoin wallet"
        defer { progress = nil; discoveringBitcoin = false }
        do {
            try await wait(seconds: 60) { _, finish in try relay.discover(completion: finish) }
        } catch WalletError.stopped {
            return
        } catch {
            self.error = "Couldn't verify the wallet's Bitcoin addresses. Check the wallet and try again."
        }
    }

    func forgetBitcoinAddresses() { relay?.forgetAddresses() }

    var bitcoinAccount: WalletAccount? {
        guard let address = relay?.bitcoinAddress, let btc = AssetRegistry.asset(id: "bitcoin.btc") else { return nil }
        return WalletAccount(native: btc, address: address)
    }
    var evmAccounts: [WalletAccount] {
        let personal = privyAccounts?.ethereum ?? coinbase
        let session = relay?.session
        return AssetRegistry.all.compactMap { asset in
            guard asset.isNative, let network = EVMNetwork.all[asset.chain],
                  let address = personal ?? session.flatMap({ WalletConnectBridge.address(network.id, in: $0) })
            else { return nil }
            return WalletAccount(native: asset, address: address)
        }
    }

    convenience init() {
        self.init(relay: WalletConnectBridge(), privy: PrivyWallet.shared)
    }

    // A cold start from a market or practice widget isn't a request to sign in.
    func restoreSavedPrivy() async {
        guard canOpenPrivy, !busy, privyAccounts == nil, preferences.bool(forKey: restoreKey) else { return }
        await performPrivy(.restore)
    }

    init(relay: WalletConnectBridge?, privy: PrivyWalletClient? = nil, preferences: UserDefaults = .standard,
         broadcast: @escaping (Data, String) async throws -> Void = ChainRPC.broadcast) {
        self.relay = relay
        self.privy = privy
        self.broadcast = broadcast
        self.preferences = preferences
        if !CoinbaseWalletSDK.isConfigured {
            CoinbaseWalletSDK.configure(callback: URL(string: "swapper-ios://coinbase/wsegue")!)
        }
        relay?.onChange = { [weak self] in self?.refresh() }
        observePrivy()
        refresh()
    }

    #if DEBUG || PRIVY_DEVICE_SETUP
    func useLocalPrivyClient(_ input: String) {
        guard !busy, privy == nil, let client = PrivyWallet.useLocalClient(input) else { return }
        privy = client
        observePrivy()
        error = nil
    }
    #endif

    private func observePrivy() {
        privy?.onChange = { [weak self] accounts in
            guard let self else { return }
            if let existing = self.privyAccounts, accounts != existing {
                self.setPrivy(nil)
                self.error = "Your Privy session changed. Reconnect before reviewing a deposit."
            }
            if !self.checkingPrivy { self.updatePrivySession() }
        }
    }

    // Reading SDK state initializes Privy. Only do so after a login action or SDK event.
    private func updatePrivySession() {
        privySessionOnly = privyAccounts == nil && privy?.signedIn == true
    }

    func refresh() {
        bitcoinName = bitcoinAccount == nil ? nil : relay?.bitcoinSession?.peer.name
        if privyAccounts != nil {
            evmName = "Privy"
        } else if coinbase != nil {
            evmName = WalletChoice.coinbase.rawValue
        } else if let relay, let session = relay.session, !evmAccounts.isEmpty {
            evmName = relay.choice.isSocial ? "Reown Wallet" : session.peer.name
        } else {
            evmName = nil
        }
    }

    func address(for asset: Asset) -> String? {
        if asset.id == "bitcoin.btc" { return relay?.bitcoinAddress }
        if let privyAccounts, privy?.accounts != privyAccounts { return nil }
        if asset.chain == "solana" { return solanaAddress }
        guard let network = EVMNetwork.all[asset.chain] else { return nil }
        return privyAccounts?.ethereum ?? coinbase ?? relay?.address(network.id)
    }

    func usesPrivy(_ asset: Asset) -> Bool {
        privyAccounts != nil && (asset.chain == "solana" || EVMNetwork.all[asset.chain] != nil)
    }

    func interruptPrivyReview() {
        guard privyAccounts != nil else { return }
        privyRevision += 1
        previewID = nil
        cancelPerpSignature()
    }

    func cancelPerpSignature() {
        if perpPrompt != nil { cancelRequest() }
    }

    func perpSigner() throws -> PerpSigner {
        guard !busy, previewID == nil, let pair = privyAccounts, let privy, privy.accounts == pair else {
            throw PerpError("Verify your Privy account before reviewing.")
        }
        let provider = try privy.perpProvider(for: pair)
        let session = privyRevision, prompt = UUID()
        let current = { [weak self] in
            guard let self else { return false }
            return self.privyRevision == session && self.privyAccounts == pair && privy.accounts == pair &&
                self.previewID == nil && (!self.busy || self.perpPrompt == prompt)
        }
        return PerpSigner(user: pair.ethereum.lowercased(), current: current, chain: { await provider.chain() }) {
            [weak self] chain, action, valid in
            guard let self, !self.busy, current(), valid() else { throw WalletError.network }
            self.perpPrompt = prompt
            self.progress = "Signing one Hyperliquid action with Privy"
            defer { self.perpPrompt = nil; self.progress = nil }
            return try await self.waitForPrivy(seconds: 42) {
                guard await provider.chain() == chain, !Task.isCancelled, current(), valid() else { throw WalletError.network }
                let result = try await provider.sign(action)
                guard await provider.chain() == chain, !Task.isCancelled, current(), valid() else { throw WalletError.network }
                return result
            }
        }
    }

    private func setPrivy(_ accounts: PrivyAccounts?) {
        cancelPerpSignature()
        privyRevision += 1
        endDepositReview()
        privyAccounts = accounts
        preferences.set(accounts != nil, forKey: restoreKey)
        refresh()
    }

    enum PrivyAction {
        case restore, open, send(String), verify(String, String), logout
    }

    @discardableResult
    func performPrivy(_ action: PrivyAction) async -> Bool {
        guard !busy, let privy else { return false }
        if privySessionOnly {
            switch action {
            case .send, .verify: return false
            case .open, .restore, .logout: break
            }
        }
        if case .logout = action { setPrivy(nil) }
        else if !canOpenPrivy { return false }
        checkingPrivy = true
        progress = "Checking Privy wallets"
        error = nil
        defer {
            updatePrivySession()
            progress = nil
            checkingPrivy = false
        }
        var failure = "Couldn't verify Privy. Check your connection and try again."
        do {
            let pair: PrivyAccounts?
            switch action {
            case .logout:
                progress = "Signing out of Privy"
                failure = "Disconnected locally. Privy couldn't confirm sign-out. Reconnect and sign out before sharing this device."
                try await waitForPrivy { try await privy.logout() }
                return true
            case .restore:
                pair = try await waitForPrivy { try await privy.open(createMissing: false) }
                if pair == nil { preferences.removeObject(forKey: restoreKey); return false }
            case .open:
                pair = try await waitForPrivy { try await privy.open(createMissing: true) }
                if pair == nil { return true }
            case .send(let email):
                progress = "Requesting a code"
                failure = "Couldn't send a code. Check your email address and try again in a moment."
                try await waitForPrivy { try await privy.requestCode(email: email) }
                return true
            case .verify(let email, let code):
                guard code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw WalletError.invalid }
                progress = "Verifying code and opening wallets"
                failure = "Couldn't verify that code. Check your connection and use the latest code, or request a new one."
                pair = try await waitForPrivy { try await privy.verify(email: email, code: code) }
            }
            guard let pair, canOpenPrivy, privy.accounts == pair else { throw WalletError.network }
            setPrivy(pair)
            return true
        } catch WalletError.stopped { return false }
        catch {
            if case .logout = action { self.error = failure }
            else if privy.signedIn { self.error = "Couldn't open both Privy wallets. Check your connection and try again." }
            else { self.error = failure }
            return false
        }
    }

    private func waitForPrivy<T>(seconds: Int = 90, _ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        var work: Task<Void, Never>?
        defer { work?.cancel() }
        return try await wait(seconds: seconds) { id, finish in
            work = Task {
                guard self.outstanding == id, !Task.isCancelled else { return }
                do { finish(.success(try await operation())) }
                catch { finish(.failure(WalletError.uncertain)) }
            }
        }
    }

    func handle(_ url: URL) {
        guard url.scheme == "swapper-ios", let outstanding else { return }
        if let expectedSolana, url.host == expectedSolana.callbackHost, url.path == "/\(outstanding.uuidString)" {
            callback?(url)
        }
        if url.host == "coinbase", url.path == "/wsegue", expectingCoinbase {
            _ = try? CoinbaseWalletSDK.shared.handleResponse(url)
        }
    }

    func cancelRequest() { cancel?(.stopped) }

    // One wallet prompt at a time; a late callback must not complete a newer order.
    private func wait<T>(seconds: Int = 120, _ start: (UUID, @escaping (Result<T, Error>) -> Void) throws -> Void) async throws -> T {
        let id = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            outstanding = id
            canCancel = true
            let finish: (Result<T, Error>) -> Void = { [weak self] result in
                guard let self, outstanding == id else { return }
                outstanding = nil
                timeout?.cancel()
                timeout = nil
                cancel = nil
                callback = nil
                expectedSolana = nil
                expectingCoinbase = false
                canCancel = false
                pairingURI = nil
                relay?.stopWaiting()
                continuation.resume(with: result)
            }
            cancel = { finish(.failure($0)) }
            timeout = Task {
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                finish(.failure(WalletError.timeout))
            }
            do { try start(id, finish) } catch { finish(.failure(error)) }
        }
    }

    private func open<T>(_ url: URL, onFailure: WalletError, finish: @escaping (Result<T, Error>) -> Void) {
        UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { opened in
            if !opened { finish(.failure(onFailure)) }
        }
    }

    private func pair(_ choice: WalletChoice, deposit: WalletConnectBridge.DepositScope? = nil) async throws {
        guard let relay else { throw WalletError.unavailable }
        try await wait(seconds: choice.isSocial && deposit == nil ? 300 : 120) { id, finish in
            Task {
                do {
                    let uri = try await relay.connect(bitcoin: choice.isBitcoin, deposit: deposit)
                    guard outstanding == id else { return }
                    relay.listen(uri, choice: choice, deposit: deposit, completion: finish)
                    guard outstanding == id else { return }
                    if choice.isQR {
                        pairingURI = uri.absoluteString
                        if deposit == nil { progress = "WalletConnect QR" }
                    } else {
                        guard let url = choice.pairingURL(uri.absoluteString) else { throw WalletError.invalid }
                        if choice.isSocial && deposit == nil { progress = "Continue with \(choice.rawValue)" }
                        let opened = await UIApplication.shared.open(url)
                        if !opened { finish(.failure(choice.isSocial ? WalletError.browser : WalletError.unavailable)) }
                    }
                } catch { finish(.failure(error as? WalletError ?? .relay)) }
            }
        }
    }

    func connect(_ choice: WalletChoice) async {
        guard !busy else { return }
        if choice.isBitcoin {
            guard bitcoinAccount == nil else { return }
        } else if privyAccounts != nil { return }
        else if SolanaWallet(rawValue: choice.rawValue) != nil {
            guard solana == nil else { return }
        } else if evmName != nil { return }
        error = nil
        unavailableWallet = nil
        // Check only the selected native scheme, before creating a private pairing.
        // Solana uses verified universal links; canOpenURL(https:) would only detect Safari.
        if let endpoint = choice.nativeRelayEndpoint, !UIApplication.shared.canOpenURL(endpoint) {
            unavailableWallet = choice
            return
        }
        signingIn = choice.isSocial ? choice : nil
        progress = choice.isSocial ? "Opening Reown Wallet" :
            choice.isQR ? "Preparing WalletConnect QR" : "Waiting for \(choice.rawValue)"
        defer { progress = nil; signingIn = nil }
        do {
            switch choice {
            case .phantom, .solflare, .backpack:
                guard let provider = SolanaWallet(rawValue: choice.rawValue) else { throw WalletError.network }
                let connection = try SolanaSession.Connection(provider: provider)
                let session: SolanaSession = try await wait { id, finish in
                    expectedSolana = provider
                    callback = { url in finish(Result { try connection.accept(url, id: id) }) }
                    open(try connection.link(id: id), onFailure: .unavailable, finish: finish)
                }
                try SolanaSession.save(session)
                solana = session
            case .coinbase:
                guard CoinbaseWalletSDK.getCoinbaseWalletMWPVersion() != nil else { throw WalletError.unavailable }
                UserDefaults.standard.removeObject(forKey: coinbaseKey)
                _ = CoinbaseWalletSDK.shared.resetSession()
                let address: String = try await wait { _, finish in
                    expectingCoinbase = true
                    CoinbaseWalletSDK.shared.initiateHandshake { result, account in
                        if case .failure(CoinbaseWalletSDK.Error.openUrlFailed) = result {
                            finish(.failure(WalletError.unavailable)); return
                        }
                        guard case .success = result, let address = account?.address,
                              AddressValidator.isEVMAddress(address) else { finish(.failure(WalletError.rejected)); return }
                        finish(.success(address))
                    }
                }
                UserDefaults.standard.set(address, forKey: coinbaseKey)
                refresh()
            case .metamask, .rainbow, .qr, .apple, .google, .email, .bifrost, .bitcoinQR:
                try await pair(choice)
            }
        } catch WalletError.stopped {
            // The user is already back in the picker. A late response can't select this wallet.
        } catch WalletError.unavailable where choice.appStoreURL != nil {
            unavailableWallet = choice
        } catch WalletError.timeout {
            self.error = "Connection timed out. Check your network and try connecting again."
        } catch WalletError.rejected {
            self.error = "Connection declined. Try again or choose another wallet."
        } catch { self.error = error.localizedDescription }
    }

    func disconnect(chain: String) {
        guard !busy else { return }
        if chain != "bitcoin", privyAccounts != nil {
            Task { await performPrivy(.logout) }
            return
        }
        endDepositReview()
        error = nil
        if chain == "bitcoin" {
            relay?.disconnect(bitcoin: true)
        } else if chain == "solana" {
            do {
                let link = try solana?.link(id: UUID(), transaction: nil)
                try SolanaSession.save(nil)
                solana = nil
                if let link {
                    UIApplication.shared.open(link, options: [.universalLinksOnly: true])
                }
            } catch { self.error = error.localizedDescription }
        } else {
            if coinbase != nil { _ = CoinbaseWalletSDK.shared.resetSession() }
            UserDefaults.standard.removeObject(forKey: coinbaseKey)
            relay?.disconnect()
            refresh()
        }
    }

    private func usesRelay(_ asset: Asset) -> Bool {
        asset.id == "bitcoin.btc" || (EVMNetwork.all[asset.chain] != nil && privyAccounts == nil && coinbase == nil)
    }

    func needsDepositAccess(_ order: LocalOrder, asset: Asset, sender: String) -> Bool {
        usesRelay(asset) && relay?.permits(order, sender: sender) != true
    }

    func endDepositReview() {
        previewID = nil
        relay?.releaseDeposit()
    }

    func allowDeposit(_ order: LocalOrder, asset: Asset, sender: String, store: GameStore) async throws {
        guard !busy, let relay, usesRelay(asset), asset.id == order.fromId, address(for: asset) == sender,
              store.order(localId: order.id) == order else { throw WalletError.invalid }
        endDepositReview()
        let scope = try relay.scope(for: order, sender: sender)
        progress = "Allow one deposit on \(asset.chainMeta.name). No funds move yet."
        defer { progress = nil }
        try await pair(scope.choice, deposit: scope)
        guard store.order(localId: order.id) == order, address(for: asset) == sender,
              relay.permits(order, sender: sender) else {
            endDepositReview()
            throw WalletError.network
        }
    }

    func prepareDeposit(_ order: LocalOrder, asset: Asset, sender: String, store: GameStore,
                        fetch: @escaping RPCTransport.Fetch = RPCTransport.data) async throws -> DepositReview {
        guard !busy, address(for: asset) == sender, store.order(localId: order.id) == order,
              !needsDepositAccess(order, asset: asset, sender: sender) else { throw WalletError.network }
        previewID = nil
        let revision = relay?.revision
        let session = privyRevision
        let review = try await ChainRPC.review(order, asset: asset, sender: sender, fetch: fetch)
        guard !busy, session == privyRevision, revision == relay?.revision, let current = store.order(localId: order.id),
              !needsDepositAccess(order, asset: asset, sender: sender) else { throw WalletError.network }
        try review.validate(current: current, account: address(for: asset))
        previewID = review.id
        return review
    }

    /// Called only after explicit confirmation and a fresh Rift status check.
    func send(_ review: DepositReview, asset: Asset, store: GameStore, foreground: @escaping () -> Bool) async throws {
        guard !busy, previewID == review.id else { throw WalletError.invalid }
        previewID = nil
        defer { progress = nil; endDepositReview() }
        let id = review.order.id
        guard asset.walletSupported, asset.id == review.order.fromId, foreground(),
              let current = store.order(localId: id),
              !needsDepositAccess(current, asset: asset, sender: review.sender) else { throw WalletError.invalid }
        try review.validate(current: current, account: address(for: asset))
        let viaRelay = usesRelay(asset)
        let embedded = usesPrivy(asset) ? privyAccounts : nil
        let session = privyRevision
        let locked = try store.reservePayment(current)
        func stillLocked() -> Bool {
            guard store.order(localId: id) == locked, self.address(for: asset) == review.sender,
                  self.usesRelay(asset) == viaRelay, self.privyRevision == session, foreground() else { return false }
            // Chain selection can suspend after the payment was reserved.
            return embedded == nil || (try? review.validate(current: current, account: review.sender)) != nil
        }
        do {
            guard stillLocked() else { throw WalletError.network }
            let hash: String
            switch review.transfer {
            case .solana(let transaction):
                guard asset.chain == "solana" else { throw WalletError.network }
                let signed: Data
                if let embedded, let privy {
                    progress = "Signing with Privy"
                    signed = try await waitForPrivy {
                        guard stillLocked() else { throw WalletError.uncertain }
                        return try await privy.sign(transaction, from: embedded)
                    }
                } else if let solana {
                    progress = "Approve in \(solana.provider.rawValue)"
                    signed = try await wait { id, finish in
                        expectedSolana = solana.provider
                        callback = { url in finish(Result { try solana.signed(url, id: id) }) }
                        open(try solana.link(id: id, transaction: transaction.unsigned), onFailure: .uncertain, finish: finish)
                    }
                } else { throw WalletError.network }
                hash = try transaction.verify(signed)
                guard stillLocked() else { throw WalletError.uncertain }
                try review.validate(current: current, account: address(for: asset))
                progress = "Submitting to Solana"
                do { try await broadcast(signed, hash) }
                catch { throw WalletError.uncertain }
            case .evm(let transfer) where embedded != nil:
                guard let privy, let embedded else { throw WalletError.network }
                progress = "Submitting with Privy"
                hash = try await waitForPrivy {
                    guard stillLocked() else { throw WalletError.uncertain }
                    return try await privy.send(transfer, from: embedded, valid: stillLocked)
                }
                guard privyRevision == session, privy.accounts == embedded else { throw WalletError.uncertain }
            case .bitcoin, .evm:
                let bitcoin = asset.id == "bitcoin.btc"
                let choice = bitcoin ? relay?.bitcoinChoice : relay?.choice
                let name = bitcoin ? bitcoinName : evmName
                progress = viaRelay && choice?.isQR == true ? "Approve on the device that scanned the QR code"
                    : "Approve in \(name ?? "your wallet")"
                hash = try await wait { _, finish in
                    if viaRelay, let relay {
                        try relay.send(review, stillValid: stillLocked, completion: finish)
                    } else if case .evm(let transfer) = review.transfer, coinbase == review.sender {
                        sendCoinbase(transfer, finish: finish)
                    } else { throw WalletError.network }
                }
            }
            guard let tx = RecoveryQuery(hash), hash == hash.trimmingCharacters(in: .whitespacesAndNewlines),
                  tx.isTransaction(on: asset.chainMeta.type) else { throw WalletError.uncertain }
            guard store.updateOrder(localId: id, mutate: { $0.submittedTx = tx.value; $0.walletPending = false })
            else { throw WalletError.storage }
        } catch {
            // Only failures before dispatch can release the lock without an unpaid-order check.
            if error as? WalletError == .network, store.order(localId: id) == locked {
                guard store.updateOrder(localId: id, mutate: { $0.walletPending = false }) else { throw WalletError.storage }
            }
            throw error
        }
    }

    private func sendCoinbase(_ tx: EVMTransfer, finish: @escaping (Result<String, Error>) -> Void) {
        expectingCoinbase = true
        let action = Action(jsonRpc: .eth_sendTransaction(
            fromAddress: tx.from, toAddress: tx.to, weiValue: String(tx.value), data: tx.data, nonce: nil,
            gasPriceInWei: nil, maxFeePerGas: nil, maxPriorityFeePerGas: nil, gasLimit: nil,
            chainId: String(tx.network.id), actionSource: nil))
        CoinbaseWalletSDK.shared.makeRequest(Request(actions: [action])) { result in
            guard case .success(let response) = result, let first = response.content.first else {
                finish(.failure(WalletError.uncertain)); return
            }
            switch first {
            case .failure(let error): finish(.failure(error.code == 4001 ? WalletError.rejected : WalletError.uncertain))
            case .success(let value):
                guard let hash = value.decode() as? String else { finish(.failure(WalletError.uncertain)); return }
                finish(.success(hash))
            }
        }
    }
}

struct WalletAccount: Identifiable, Hashable {
    let native: Asset
    let address: String
    var id: String { native.chain }

    func balanceAssets(preferred: Asset?) -> [Asset] {
        if let preferred, preferred.walletSupported, !preferred.isNative, preferred.chain == native.chain {
            return [native, preferred]
        }
        guard let usdc = AssetRegistry.asset(id: "\(native.chain).usdc"), usdc.walletSupported else { return [native] }
        return [native, usdc]
    }
}
