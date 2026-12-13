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
    @Published private(set) var progress: String?
    @Published private(set) var canCancel = false
    @Published var error: String?

    private let relay = WalletConnectBridge()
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
    var busy: Bool { progress != nil }
    var connected: Bool { evmName != nil || solana != nil || bitcoinName != nil }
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
        let coinbase = self.coinbase
        let session = relay?.session
        return AssetRegistry.all.compactMap { asset in
            guard asset.isNative, let network = EVMNetwork.all[asset.chain],
                  let address = coinbase ?? session.flatMap({ WalletConnectBridge.address(network.id, in: $0) })
            else { return nil }
            return WalletAccount(native: asset, address: address)
        }
    }

    init() {
        if !CoinbaseWalletSDK.isConfigured {
            CoinbaseWalletSDK.configure(callback: URL(string: "swapper-ios://coinbase/wsegue")!)
        }
        relay?.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    func refresh() {
        bitcoinName = bitcoinAccount == nil ? nil : relay?.bitcoinSession?.peer.name
        if coinbase != nil {
            evmName = WalletChoice.coinbase.rawValue
        } else if let relay, let session = relay.session, !evmAccounts.isEmpty {
            evmName = relay.choice.isSocial ? "Reown Wallet" : session.peer.name
        } else {
            evmName = nil
        }
    }

    func address(for asset: Asset) -> String? {
        if asset.id == "bitcoin.btc" { return relay?.bitcoinAddress }
        if asset.chain == "solana" { return solana?.address }
        guard let network = EVMNetwork.all[asset.chain] else { return nil }
        return coinbase ?? relay?.address(network.id)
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

    private func open<T>(_ url: URL, universal: Bool, finish: @escaping (Result<T, Error>) -> Void) {
        UIApplication.shared.open(url, options: [.universalLinksOnly: universal]) { opened in
            if !opened { finish(.failure(WalletError.unavailable)) }
        }
    }

    func connect(_ choice: WalletChoice) async {
        guard !busy else { return }
        if choice.isBitcoin {
            guard bitcoinAccount == nil else { return }
        } else if SolanaWallet(rawValue: choice.rawValue) != nil {
            guard solana == nil else { return }
        } else if evmName != nil { return }
        error = nil
        signingIn = choice.isSocial ? choice : nil
        progress = choice.isSocial ? "Opening Reown Wallet" : "Waiting for \(choice.rawValue)"
        defer { progress = nil; signingIn = nil }
        do {
            switch choice {
            case .phantom, .solflare, .backpack:
                guard let provider = SolanaWallet(rawValue: choice.rawValue) else { throw WalletError.network }
                let connection = try SolanaSession.Connection(provider: provider)
                let session: SolanaSession = try await wait { id, finish in
                    expectedSolana = provider
                    callback = { url in finish(Result { try connection.accept(url, id: id) }) }
                    open(try connection.link(id: id), universal: true, finish: finish)
                }
                try SolanaSession.save(session)
                solana = session
            case .coinbase:
                guard CoinbaseWalletSDK.isCoinbaseWalletInstalled() else { throw WalletError.unavailable }
                UserDefaults.standard.removeObject(forKey: coinbaseKey)
                _ = CoinbaseWalletSDK.shared.resetSession()
                let address: String = try await wait { _, finish in
                    expectingCoinbase = true
                    CoinbaseWalletSDK.shared.initiateHandshake { result, account in
                        guard case .success = result, let address = account?.address,
                              AddressValidator.isEVMAddress(address) else { finish(.failure(WalletError.rejected)); return }
                        finish(.success(address))
                    }
                }
                UserDefaults.standard.set(address, forKey: coinbaseKey)
                refresh()
            case .metamask, .rainbow, .qr, .apple, .google, .email, .bifrost, .bitcoinQR:
                guard let relay else { throw WalletError.unavailable }
                try await wait(seconds: choice.isSocial ? 300 : 120) { id, finish in
                    Task {
                        do {
                            let uri = try await relay.connect(bitcoin: choice.isBitcoin)
                            guard outstanding == id else { return }
                            relay.listen(uri, choice: choice, completion: finish)
                            if choice.isQR {
                                pairingURI = uri.absoluteString
                            } else {
                                guard let url = choice.pairingURL(uri.absoluteString) else { throw WalletError.invalid }
                                if choice.isSocial { progress = "Continue with \(choice.rawValue)" }
                                let opened = await UIApplication.shared.open(url)
                                if !opened { finish(.failure(choice.isSocial ? WalletError.browser : WalletError.unavailable)) }
                            }
                        } catch { finish(.failure(WalletError.relay)) }
                    }
                }
            }
        } catch WalletError.stopped {
            // The user is already back in the picker. A late response can't select this wallet.
        } catch WalletError.timeout {
            self.error = "Connection timed out. Check your network and try connecting again."
        } catch WalletError.rejected {
            self.error = "Connection declined. Try again or choose another wallet."
        } catch { self.error = error.localizedDescription }
    }

    func disconnect(chain: String) {
        guard !busy else { return }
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

    /// Called only after explicit confirmation and a fresh Rift status check.
    func send(_ review: DepositReview, asset: Asset, store: GameStore) async throws {
        guard !busy, asset.walletSupported, asset.id == review.order.fromId else { throw WalletError.invalid }
        let id = review.order.localId
        defer { progress = nil }
        func checkReview() throws {
            guard let current = store.order(localId: id) else { throw WalletError.invalid }
            try review.validate(current: current, account: address(for: asset))
        }

        try checkReview()
        switch review.transfer {
        case .solana(let transaction):
            guard let solana, asset.chain == "solana" else { throw WalletError.network }
            progress = "Approve in \(solana.provider.rawValue)"
            let signed: Data = try await wait { id, finish in
                expectedSolana = solana.provider
                callback = { url in finish(Result { try solana.signed(url, id: id) }) }
                open(try solana.link(id: id, transaction: transaction.unsigned), universal: true, finish: finish)
            }
            let signature = try transaction.verify(signed)
            try checkReview()
            progress = "Submitting to Solana"
            store.updateOrder(localId: id) { $0.submittedTx = signature }
            do { try await ChainRPC.broadcast(signed, signature: signature) }
            catch { throw WalletError.uncertain }
        case .bitcoin(let transfer):
            guard let relay, relay.bitcoinAddress == review.sender,
                  transfer == (try BitcoinTransfer(order: review.order, account: review.sender)) else {
                throw WalletError.network
            }
            progress = relay.bitcoinChoice.isQR ? "Approve on the device that scanned the QR code" : "Approve in Bifrost Wallet"
            try await requestPayment(store: store, id: id) { finish in
                try relay.send(transfer, completion: finish)
            }
        case .evm(let transfer):
            guard transfer.from == review.sender, transfer.network.id == EVMNetwork.all[asset.chain]?.id else {
                throw WalletError.network
            }
            progress = coinbase == nil && relay?.choice == .qr
                ? "Approve on the device that scanned the QR code"
                : "Approve in \(evmName ?? "your wallet")"
            try await requestPayment(store: store, id: id) { finish in
                if coinbase != nil {
                    sendCoinbase(transfer, finish: finish)
                } else if let relay {
                    try relay.send(transfer, completion: finish)
                } else { throw WalletError.unavailable }
            }
        }
    }

    private func requestPayment(store: GameStore, id: String,
                                start: (@escaping (Result<String, Error>) -> Void) throws -> Void) async throws {
        let bitcoin = store.order(localId: id)?.fromId == "bitcoin.btc"
        store.updateOrder(localId: id) { $0.walletPending = true }
        do {
            let hash: String = try await wait { _, finish in try start(finish) }
            let valid = bitcoin ? BitcoinTransfer.validID(hash) :
                hash.range(of: "^0x[0-9a-fA-F]{64}$", options: .regularExpression) != nil
            guard valid else { throw WalletError.uncertain }
            store.updateOrder(localId: id) { $0.submittedTx = hash; $0.walletPending = false }
        } catch {
            // Closing Swapper's prompt doesn't cancel a transaction in a wallet.
            if let failure = error as? WalletError, [.unavailable, .network, .rejected].contains(failure) {
                store.updateOrder(localId: id) { $0.walletPending = false }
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
