import Combine
import CryptoSwift
import Foundation
import Starscream
import UIKit
import WalletConnectNetworking
import WalletConnectPairing
import WalletConnectRelay
import WalletConnectSign
import WalletConnectSigner
import secp256k1

extension WebSocket: @retroactive WebSocketConnecting {}

private struct RelaySocketFactory: WebSocketFactory {
    func create(with url: URL) -> WebSocketConnecting {
        let socket = WebSocket(url: url)
        socket.callbackQueue = DispatchQueue(label: "com.swapper.ios.relay", qos: .utility)
        return socket
    }
}

struct RelayCrypto: CryptoProvider {
    func keccak256(_ data: Data) -> Data {
        Data(SHA3(variant: .keccak256).calculate(for: Array(data)))
    }

    func recoverPubKey(signature: EthereumSignature, message: Data) throws -> Data {
        guard signature.r.count == 32, signature.s.count == 32, signature.v < 4,
              let context = secp256k1_context_create(UInt32(SECP256K1_CONTEXT_VERIFY)) else { throw WalletError.invalid }
        defer { secp256k1_context_destroy(context) }
        var compact = secp256k1_ecdsa_recoverable_signature()
        var key = secp256k1_pubkey()
        var bytes = [UInt8](repeating: 0, count: 65)
        var length = bytes.count
        guard secp256k1_ecdsa_recoverable_signature_parse_compact(context, &compact, signature.r + signature.s, Int32(signature.v)) == 1,
              secp256k1_ecdsa_recover(context, &key, &compact, Array(keccak256(message))) == 1,
              secp256k1_ec_pubkey_serialize(context, &bytes, &length, &key, UInt32(SECP256K1_EC_UNCOMPRESSED)) == 1
        else { throw WalletError.invalid }
        return Data(bytes.dropFirst())
    }
}

@MainActor
final class WalletConnectBridge {
    private let defaults: UserDefaults
    private let sessions: () -> [Session]
    private let revoke: (String) -> Void
    private let transmit: (Request) async throws -> Void
    private var subscriptions = Set<AnyCancellable>()
    private var pairing: (topic: String, choice: WalletChoice, complete: (Result<Void, Error>) -> Void)?
    private var request: Request?
    private var onSend: ((Result<String, Error>) -> Void)?
    private var onDiscovery: ((Result<Void, Error>) -> Void)?
    private var discovered: (topic: String, group: BitcoinAddresses)?
    var onChange: (() -> Void)?

    init(defaults: UserDefaults, sessions: @escaping () -> [Session],
         transmit: @escaping (Request) async throws -> Void = { try await Sign.instance.request(params: $0) },
         revoke: @escaping (String) -> Void) {
        self.defaults = defaults
        self.sessions = sessions
        self.transmit = transmit
        self.revoke = revoke
    }

    convenience init?() {
        guard let project = Bundle.main.object(forInfoDictionaryKey: "WalletConnectProjectID") as? String,
              project.count == 32, project.allSatisfy(\.isHexDigit),
              let group = Bundle.main.object(forInfoDictionaryKey: "WalletAccessGroup") as? String,
              let redirect = try? AppMetadata.Redirect(native: "swapper-ios://wallet", universal: nil) else { return nil }
        Networking.configure(groupIdentifier: group, projectId: project, socketFactory: RelaySocketFactory())
        Pair.configure(metadata: AppMetadata(
            name: "Swapper", description: "Cross-chain swaps via Rift",
            url: "https://github.com/harshitsiwach/swapper",
            icons: ["https://raw.githubusercontent.com/harshitsiwach/swapper/web/public/icons/icon-192.png"],
            redirect: redirect))
        Sign.configure(crypto: RelayCrypto())
        let client = Sign.instance
        self.init(defaults: .standard, sessions: client.getSessions) { topic in
            Task { try? await client.disconnect(topic: topic) }
        }
        client.sessionSettlePublisher.receive(on: DispatchQueue.main).sink { [weak self] event in
            self?.settled(event.session)
        }.store(in: &subscriptions)
        client.sessionRejectionPublisher.receive(on: DispatchQueue.main).sink { [weak self] proposal, _ in
            guard let self, let pairing, proposal.pairingTopic == pairing.topic else { return }
            self.pairing = nil
            pairing.complete(.failure(WalletError.rejected))
        }.store(in: &subscriptions)
        client.sessionsPublisher.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            if portfolioAddresses == nil { discovered = nil }
            onChange?()
        }.store(in: &subscriptions)
        client.sessionEventPublisher.receive(on: DispatchQueue.main).sink { [weak self] event in
            guard let self else { return }
            if bitcoinSession?.topic == event.sessionTopic {
                if event.event.name == "bip122_addressesChanged", event.chainId?.absoluteString == BitcoinTransfer.chain,
                   let previous = portfolioAddresses {
                    // Ignore unsolicited address lists until the user has opted in.
                    let entries = try? event.event.data.get([BitcoinAddresses.Entry].self)
                    updateDiscovery(topic: event.sessionTopic, account: previous.account, entries: entries ?? [])
                }
                if event.event.name == "accountsChanged" { disconnect(bitcoin: true) }
                return
            }
            guard event.event.name == "accountsChanged", session?.topic == event.sessionTopic else { return }
            // Don't assume that a changed account is approved on the old set of chains.
            disconnect()
        }.store(in: &subscriptions)
        client.sessionResponsePublisher.receive(on: DispatchQueue.main).sink { [weak self] response in
            guard let self, let request else { return }
            if request.method == "getAccountAddresses" {
                receivedDiscovery(response)
                return
            }
            guard response.topic == request.topic, response.id == request.id else { return }
            switch response.result {
            case .response(let value):
                if request.method == "sendTransfer" {
                    let result = try? value.get([String: String].self)
                    guard let id = result?["txid"], BitcoinTransfer.validID(id) else {
                        onSend?(.failure(WalletError.uncertain)); return
                    }
                    onSend?(.success(id.lowercased()))
                    return
                }
                guard let hash = try? value.get(String.self) else { onSend?(.failure(WalletError.uncertain)); return }
                onSend?(.success(hash))
            case .error(let error):
                onSend?(.failure(error.code == 4001 || error.code == 5000 ? WalletError.rejected : WalletError.uncertain))
            }
        }.store(in: &subscriptions)
    }

    private let key = "swapper.wallet.topic"
    private let choiceKey = "swapper.wallet.choice"
    private let btcKey = "swapper.wallet.bitcoin.topic"
    private let btcChoiceKey = "swapper.wallet.bitcoin.choice"
    var choice: WalletChoice {
        defaults.string(forKey: choiceKey).flatMap(WalletChoice.init(rawValue:)) ?? .qr
    }

    var bitcoinChoice: WalletChoice {
        defaults.string(forKey: btcChoiceKey) == WalletChoice.bifrost.rawValue ? .bifrost : .bitcoinQR
    }

    var session: Session? { activeSession(key) }
    var bitcoinSession: Session? { activeSession(btcKey) }
    var bitcoinAddress: String? { bitcoinSession.flatMap(Self.bitcoinAddress(in:)) }

    var supportsDiscovery: Bool {
        guard let session = bitcoinSession, let address = Self.bitcoinAddress(in: session) else { return false }
        return session.namespaces.contains { key, scope in
            (key == "bip122" || key == BitcoinTransfer.chain) && scope.methods.contains("getAccountAddresses")
                && scope.accounts.contains { $0.blockchainIdentifier == BitcoinTransfer.chain && $0.address == address }
        }
    }

    var portfolioAddresses: BitcoinAddresses? {
        guard let discovered, bitcoinSession?.topic == discovered.topic, bitcoinAddress == discovered.group.account,
              supportsDiscovery else { return nil }
        return discovered.group
    }

    @discardableResult
    private func updateDiscovery(topic: String, account: String, entries: [BitcoinAddresses.Entry]) -> Bool {
        guard bitcoinSession?.topic == topic, bitcoinAddress == account, supportsDiscovery else { return false }
        discovered = (try? BitcoinAddresses(account: account, entries: entries)).map { (topic, $0) }
        onChange?()
        return discovered != nil
    }

    func forgetAddresses() {
        discovered = nil
        onChange?()
    }

    static func bitcoinAddress(in session: Session) -> String? {
        guard session.expiryDate > Date() else { return nil }
        let addresses = session.namespaces.filter { key, value in
            (key == "bip122" || key == BitcoinTransfer.chain) && value.methods.contains("sendTransfer")
        }.values.flatMap(\.accounts).filter {
            $0.blockchainIdentifier == BitcoinTransfer.chain && AddressValidator.isBitcoinAddress($0.address)
        }.map(\.address)
        return Set(addresses).count == 1 ? addresses.first : nil
    }

    private func activeSession(_ key: String) -> Session? {
        guard let topic = defaults.string(forKey: key) else { return nil }
        return sessions().first { $0.topic == topic && $0.expiryDate > Date() }
    }

    func address(_ chain: Int) -> String? {
        guard let session else { return nil }
        return Self.address(chain, in: session)
    }

    static func address(_ chain: Int, in session: Session) -> String? {
        guard session.expiryDate > Date() else { return nil }
        return session.namespaces.values.filter { $0.methods.contains("eth_sendTransaction") }
            .flatMap(\.accounts).first {
                $0.blockchainIdentifier == "eip155:\(chain)" && AddressValidator.isEVMAddress($0.address)
            }?.address
    }

    func connect(bitcoin: Bool) async throws -> WalletConnectURI {
        if bitcoin {
            guard let chain = Blockchain(BitcoinTransfer.chain) else { throw WalletError.network }
            let namespace = ProposalNamespace(chains: [chain], methods: ["sendTransfer", "getAccountAddresses"],
                                              events: ["bip122_addressesChanged"])
            return try await Sign.instance.connect(namespaces: ["bip122": namespace])
        }
        let chains = EVMNetwork.all.values.sorted { $0.id < $1.id }.compactMap { Blockchain("eip155:\($0.id)") }
        let namespace = ProposalNamespace(chains: chains, methods: ["eth_sendTransaction"],
                                          events: ["chainChanged", "accountsChanged"])
        return try await Sign.instance.connect(namespaces: ["eip155": namespace])
    }

    func listen(_ uri: WalletConnectURI, choice: WalletChoice, completion: @escaping (Result<Void, Error>) -> Void) {
        pairing = (uri.topic, choice, completion)
    }

    func settled(_ approved: Session) {
        // Sign 2.4 still uses pairingTopic to correlate settlement with the requested proposal.
        guard let pairing, approved.pairingTopic == pairing.topic else {
            if approved.topic != session?.topic && approved.topic != bitcoinSession?.topic { revoke(approved.topic) }
            return
        }
        self.pairing = nil
        let bitcoin = pairing.choice.isBitcoin
        let supported = bitcoin ? Self.bitcoinAddress(in: approved) != nil :
            EVMNetwork.all.values.contains(where: { Self.address($0.id, in: approved) != nil })
        guard supported else {
            revoke(approved.topic)
            pairing.complete(.failure(WalletError.network))
            return
        }
        defaults.set(pairing.choice.rawValue, forKey: bitcoin ? btcChoiceKey : choiceKey)
        defaults.set(approved.topic, forKey: bitcoin ? btcKey : key)
        onChange?()
        pairing.complete(.success(()))
    }

    func send(_ transfer: EVMTransfer, completion: @escaping (Result<String, Error>) -> Void) throws {
        guard let session, let chain = Blockchain("eip155:\(transfer.network.id)"),
              address(transfer.network.id) == transfer.from else { throw WalletError.network }
        let request = try Request(topic: session.topic, method: "eth_sendTransaction",
                                  params: AnyCodable([transfer.payload]), chainId: chain)
        submit(request, choice: choice, completion: completion)
    }

    func send(_ transfer: BitcoinTransfer, completion: @escaping (Result<String, Error>) -> Void) throws {
        guard let session = bitcoinSession, let chain = Blockchain(BitcoinTransfer.chain),
              Self.bitcoinAddress(in: session) == transfer.account else { throw WalletError.network }
        let request = try Request(topic: session.topic, method: "sendTransfer",
                                  params: AnyCodable(transfer.payload), chainId: chain)
        submit(request, choice: bitcoinChoice, completion: completion)
    }

    func discover(completion: @escaping (Result<Void, Error>) -> Void) throws {
        guard request == nil, let session = bitcoinSession, let account = bitcoinAddress,
              let chain = Blockchain(BitcoinTransfer.chain), supportsDiscovery else { throw WalletError.network }
        let discovery = try Request(topic: session.topic, method: "getAccountAddresses",
                                    params: AnyCodable(["account": account]), chainId: chain)
        onDiscovery = completion
        submit(discovery, choice: bitcoinChoice)
    }

    func receivedDiscovery(_ response: WalletConnectSign.Response) {
        guard let request, request.method == "getAccountAddresses", response.topic == request.topic,
              response.id == request.id, let finish = onDiscovery else { return }
        onDiscovery = nil
        guard case .response(let value) = response.result, response.chainId == BitcoinTransfer.chain,
              let params = try? request.params.get([String: String].self), let account = params["account"],
              let entries = try? value.get([BitcoinAddresses.Entry].self),
              updateDiscovery(topic: response.topic, account: account, entries: entries) else {
            finish(.failure(WalletError.network)); return
        }
        finish(.success(()))
    }

    private func submit(_ request: Request, choice: WalletChoice, completion: ((Result<String, Error>) -> Void)? = nil) {
        let url = choice.requestURL(id: request.id.string, topic: request.topic)
        self.request = request
        onSend = completion
        Task {
            guard self.request?.id == request.id else { return }
            do {
                try await transmit(request)
                guard self.request?.id == request.id, let url else { return }
                if await UIApplication.shared.open(url) { return }
            } catch { /* A failed handoff cannot prove a payment was cancelled. */ }
            guard self.request?.id == request.id else { return }
            if let completion { completion(.failure(WalletError.uncertain)) }
            else { onDiscovery?(.failure(WalletError.unavailable)) }
        }
    }

    func stopWaiting() {
        pairing = nil
        request = nil
        onSend = nil
        onDiscovery = nil
    }

    func disconnect(bitcoin: Bool = false) {
        let old = bitcoin ? bitcoinSession : session
        if bitcoin { discovered = nil }
        defaults.removeObject(forKey: bitcoin ? btcKey : key)
        defaults.removeObject(forKey: bitcoin ? btcChoiceKey : choiceKey)
        onChange?()
        if let old { revoke(old.topic) }
    }
}
