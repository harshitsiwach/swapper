import Combine
import CryptoSwift
import Foundation
import UIKit
import WalletConnectNetworking
import WalletConnectPairing
import WalletConnectRelay
import WalletConnectSign
import WalletConnectSigner
import secp256k1

/// Reown's relay socket on URLSession. Callbacks arrive on one serial queue.
final class RelaySocket: NSObject, WebSocketConnecting, URLSessionWebSocketDelegate, @unchecked Sendable {
    var onConnect: (() -> Void)?
    var onDisconnect: ((Error?) -> Void)?
    var onText: ((String) -> Void)?

    private let lock = NSLock()
    private let queue = OperationQueue()
    private var nextRequest: URLRequest
    private var task: URLSessionWebSocketTask?
    private var opened = false

    init(url: URL) {
        nextRequest = URLRequest(url: url)
        if let scheme = url.scheme, let host = url.host {
            nextRequest.setValue("\(scheme)://\(host)", forHTTPHeaderField: "Origin")
        }
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        super.init()
    }

    var request: URLRequest {
        get { lock.withLock { nextRequest } }
        set { lock.withLock { nextRequest = newValue } }
    }

    var isConnected: Bool { lock.withLock { opened } }

    func connect() {
        lock.withLock {
            guard task == nil else { return }
            let session = URLSession(configuration: .default, delegate: self, delegateQueue: queue)
            let next = session.webSocketTask(with: nextRequest)
            next.maximumMessageSize = 16 << 20
            task = next
            next.resume()
            session.finishTasksAndInvalidate()
        }
    }

    func disconnect() {
        guard let active = lock.withLock({ task }), detach(active) else { return }
        active.cancel(with: .normalClosure, reason: nil)
        queue.addOperation { self.onDisconnect?(nil) }
    }

    func write(string: String, completion: (() -> Void)?) {
        guard let active = lock.withLock({ opened ? task : nil }) else { return }
        active.send(.string(string)) { [weak self] error in
            if let error { self?.finish(active, error) } else { completion?() }
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol protocol: String?) {
        let current = lock.withLock {
            guard task === webSocketTask else { return false }
            opened = true
            return true
        }
        guard current else { return }
        onConnect?()
        receive(webSocketTask)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        finish(webSocketTask, nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let task = task as? URLSessionWebSocketTask else { return }
        finish(task, error)
    }

    private func receive(_ active: URLSessionWebSocketTask) {
        active.receive { [weak self] result in
            guard let self, self.lock.withLock({ self.task === active }) else { return }
            switch result {
            case .success(let message):
                if case .string(let text) = message { onText?(text) }
                receive(active)
            case .failure(let error):
                finish(active, error)
            }
        }
    }

    private func detach(_ ended: URLSessionWebSocketTask) -> Bool {
        lock.withLock {
            guard task === ended else { return false }
            task = nil
            opened = false
            return true
        }
    }

    private func finish(_ ended: URLSessionWebSocketTask, _ error: Error?) {
        guard detach(ended) else { return }
        ended.cancel()
        queue.addOperation { self.onDisconnect?(error) }
    }
}

private struct RelaySocketFactory: WebSocketFactory {
    func create(with url: URL) -> WebSocketConnecting { RelaySocket(url: url) }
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
    struct DepositScope {
        let order: LocalOrder
        let sender: String
        let chain: Blockchain
        let choice: WalletChoice
        fileprivate let read: Session
        fileprivate let revision: UUID
        fileprivate let existing: Set<String>
        var method: String { choice.isBitcoin ? "sendTransfer" : "eth_sendTransaction" }
    }

    private struct DepositGrant {
        let scope: DepositScope
        let approval: Session
        let expires: Date
    }

    private let defaults: UserDefaults
    private let sessions: () -> [Session]
    private let revoke: (String) -> Void
    private let transmit: (Request) async throws -> Void
    private var subscriptions = Set<AnyCancellable>()
    private var pairing: (topic: String, choice: WalletChoice, deposit: DepositScope?, expires: Date,
                          complete: (Result<Void, Error>) -> Void)?
    private var grant: DepositGrant?
    private var grantTimeout: Task<Void, Never>?
    private(set) var revision = UUID()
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
        // The SDK can restore an old signing session after an app interruption or upgrade.
        for saved in sessions() where !Self.readOnly(saved, bitcoin: saved.topic == defaults.string(forKey: btcKey)) {
            forgetSession(saved.topic)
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
            if let grant, !valid(grant) { releaseDeposit() }
            onChange?()
        }.store(in: &subscriptions)
        client.sessionUpdatePublisher.receive(on: DispatchQueue.main).sink { [weak self] update in
            self?.sessionChanged(update.sessionTopic)
        }.store(in: &subscriptions)
        client.sessionDeletePublisher.receive(on: DispatchQueue.main).sink { [weak self] topic, _ in
            self?.sessionChanged(topic)
        }.store(in: &subscriptions)
        client.sessionEventPublisher.receive(on: DispatchQueue.main).sink { [weak self] event in
            guard let self else { return }
            if bitcoinSession?.topic == event.sessionTopic {
                if event.event.name == "bip122_addressesChanged", event.chainId?.absoluteString == BitcoinTransfer.chain {
                    sessionChanged(event.sessionTopic)
                    // Ignore unsolicited address lists until the user has opted in.
                    guard let previous = portfolioAddresses else { return }
                    let entries = try? event.event.data.get([BitcoinAddresses.Entry].self)
                    updateDiscovery(topic: event.sessionTopic, account: previous.account, entries: entries ?? [])
                }
                if event.event.name == "accountsChanged" { disconnect(bitcoin: true) }
                return
            }
            if ["accountsChanged", "chainChanged", "bip122_addressesChanged"].contains(event.event.name) {
                sessionChanged(event.sessionTopic)
                // Never choose a new account from an event's data.
                if event.event.name == "accountsChanged", session?.topic == event.sessionTopic { disconnect() }
            }
        }.store(in: &subscriptions)
        client.sessionResponsePublisher.receive(on: DispatchQueue.main).sink { [weak self] response in
            self?.received(response)
        }.store(in: &subscriptions)
    }

    func received(_ response: WalletConnectSign.Response) {
        guard let request, response.topic == request.topic, response.id == request.id,
              response.chainId == request.chainId.absoluteString else { return }
        if request.method == "getAccountAddresses" { receivedDiscovery(response); return }
        guard let finish = onSend else { return }
        stopWaiting()
        switch response.result {
        case .response(let value):
            if request.method == "sendTransfer" {
                guard let id = try? value.get([String: String].self)["txid"], BitcoinTransfer.validID(id) else {
                    finish(.failure(WalletError.uncertain)); return
                }
                finish(.success(id.lowercased()))
            } else {
                guard let hash = try? value.get(String.self), hash.utf8.count == 66,
                      case .hash(let id) = RecoveryQuery(hash) else { finish(.failure(WalletError.uncertain)); return }
                finish(.success(id))
            }
        case .error(let error):
            finish(.failure(error.code == 4001 || error.code == 5000 ? WalletError.rejected : WalletError.uncertain))
        }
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
        guard session.expiryDate > Date(), readOnly(session, bitcoin: true) else { return nil }
        let addresses = session.namespaces.filter { key, value in
            (key == "bip122" || key == BitcoinTransfer.chain) && value.methods.contains("getAccountAddresses") &&
                value.chains?.contains(where: { $0.absoluteString == BitcoinTransfer.chain }) != false
        }.values.flatMap(\.accounts).filter {
            $0.blockchainIdentifier == BitcoinTransfer.chain && AddressValidator.isBitcoinAddress($0.address)
        }.map(\.address)
        return Set(addresses).count == 1 ? addresses.first : nil
    }

    private static func readOnly(_ session: Session, bitcoin: Bool) -> Bool {
        let methods: Set<String> = bitcoin ? ["getAccountAddresses"] : ["eth_accounts", "eth_chainId"]
        return session.namespaces.values.allSatisfy { $0.methods.isSubset(of: methods) }
    }

    private func forgetSession(_ topic: String) {
        for (key, choice) in [(key, choiceKey), (btcKey, btcChoiceKey)] where defaults.string(forKey: key) == topic {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: choice)
        }
        revoke(topic)
    }

    private func activeSession(_ key: String) -> Session? {
        guard let topic = defaults.string(forKey: key), !topic.isEmpty else { return nil }
        return sessions().first { $0.topic == topic && $0.expiryDate > Date() && Self.readOnly($0, bitcoin: key == btcKey) }
    }

    func address(_ chain: Int) -> String? {
        guard let session else { return nil }
        return Self.address(chain, in: session)
    }

    static func address(_ chain: Int, in session: Session) -> String? {
        guard session.expiryDate > Date(), readOnly(session, bitcoin: false) else { return nil }
        let id = "eip155:\(chain)"
        for key in [id, "eip155"] {
            guard let scope = session.namespaces[key], scope.methods.isSuperset(of: ["eth_accounts", "eth_chainId"]),
                  scope.chains?.contains(where: { $0.absoluteString == id }) != false else { continue }
            if let account = scope.accounts.first(where: {
                $0.blockchainIdentifier == id && AddressValidator.isEVMAddress($0.address)
            }) { return account.address }
        }
        return nil
    }

    static func proposal(bitcoin: Bool, deposit: DepositScope? = nil) throws -> [String: ProposalNamespace] {
        if let deposit {
            guard bitcoin == deposit.choice.isBitcoin else { throw WalletError.network }
            let events: Set<String> = bitcoin ? ["bip122_addressesChanged"] : ["chainChanged", "accountsChanged"]
            return [bitcoin ? "bip122" : "eip155": ProposalNamespace(chains: [deposit.chain], methods: [deposit.method], events: events)]
        }
        if bitcoin {
            guard let chain = Blockchain(BitcoinTransfer.chain) else { throw WalletError.network }
            let namespace = ProposalNamespace(chains: [chain], methods: ["getAccountAddresses"],
                                              events: ["bip122_addressesChanged"])
            return ["bip122": namespace]
        }
        let chains = EVMNetwork.all.values.sorted { $0.id < $1.id }.compactMap { Blockchain("eip155:\($0.id)") }
        let namespace = ProposalNamespace(chains: chains, methods: ["eth_accounts", "eth_chainId"],
                                          events: ["chainChanged", "accountsChanged"])
        return ["eip155": namespace]
    }

    func connect(bitcoin: Bool, deposit: DepositScope?) async throws -> WalletConnectURI {
        if let deposit, !current(deposit) { throw WalletError.network }
        return try await Sign.instance.connect(namespaces: Self.proposal(bitcoin: bitcoin, deposit: deposit))
    }

    func listen(_ uri: WalletConnectURI, choice: WalletChoice, deposit: DepositScope? = nil,
                completion: @escaping (Result<Void, Error>) -> Void) {
        guard pairing == nil, request == nil, !uri.topic.isEmpty,
              deposit.map({ $0.choice == choice && current($0) }) ?? true else {
            completion(.failure(WalletError.network)); return
        }
        let ttl: TimeInterval = choice.isSocial && deposit == nil ? 300 : 120
        pairing = (uri.topic, choice, deposit, Date().addingTimeInterval(ttl), completion)
    }

    func settled(_ approved: Session) {
        // Sign 2.4 still uses pairingTopic to correlate settlement with the requested proposal.
        guard let pairing, approved.pairingTopic == pairing.topic else {
            revokeUnselected(approved.topic)
            return
        }
        self.pairing = nil
        guard !approved.topic.isEmpty, pairing.expires > Date(), approved.expiryDate > Date(),
              sessions().contains(where: { $0.topic == approved.topic && $0.pairingTopic == pairing.topic &&
                  $0.namespaces == approved.namespaces && $0.expiryDate > Date() }) else {
            revokeUnselected(approved.topic)
            pairing.complete(.failure(WalletError.network))
            return
        }
        if let scope = pairing.deposit {
            let access = DepositGrant(scope: scope, approval: approved, expires: Date().addingTimeInterval(120))
            guard grant == nil, valid(access) else {
                revokeUnselected(approved.topic)
                pairing.complete(.failure(WalletError.network))
                return
            }
            grant = access
            grantTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
                self?.releaseDeposit()
            }
            onChange?()
            pairing.complete(.success(()))
            return
        }
        let bitcoin = pairing.choice.isBitcoin
        let supported = bitcoin ? Self.bitcoinAddress(in: approved) != nil :
            EVMNetwork.all.values.contains(where: { Self.address($0.id, in: approved) != nil })
        guard supported, approved.topic != session?.topic, approved.topic != bitcoinSession?.topic else {
            revokeUnselected(approved.topic)
            pairing.complete(.failure(WalletError.network))
            return
        }
        releaseDeposit()
        revision = UUID()
        defaults.set(pairing.choice.rawValue, forKey: bitcoin ? btcChoiceKey : choiceKey)
        defaults.set(approved.topic, forKey: bitcoin ? btcKey : key)
        onChange?()
        pairing.complete(.success(()))
    }

    func scope(for order: LocalOrder, sender: String) throws -> DepositScope {
        guard order.acceptsDeposit(), let asset = AssetRegistry.asset(id: order.fromId), asset.walletSupported else {
            throw WalletError.invalid
        }
        let bitcoin = asset.id == "bitcoin.btc"
        let chain: Blockchain?
        if bitcoin {
            guard bitcoinAddress == sender else { throw WalletError.network }
            chain = Blockchain(BitcoinTransfer.chain)
        } else {
            guard let network = EVMNetwork.all[asset.chain], address(network.id) == sender else { throw WalletError.network }
            chain = Blockchain("eip155:\(network.id)")
        }
        guard let chain, let read = bitcoin ? bitcoinSession : session else { throw WalletError.network }
        return DepositScope(order: order, sender: sender, chain: chain, choice: bitcoin ? bitcoinChoice : choice,
                            read: read, revision: revision, existing: Set(sessions().map(\.topic)))
    }

    private func current(_ scope: DepositScope) -> Bool {
        guard scope.revision == revision, scope.order.acceptsDeposit(), scope.read.expiryDate > Date(),
              let active = scope.choice.isBitcoin ? bitcoinSession : session else { return false }
        return active.topic == scope.read.topic && active.pairingTopic == scope.read.pairingTopic &&
            active.namespaces == scope.read.namespaces && (scope.choice.isBitcoin ? bitcoinChoice : choice) == scope.choice
    }

    private func valid(_ access: DepositGrant) -> Bool {
        let scope = access.scope, approval = access.approval
        guard current(scope), access.expires > Date(), approval.expiryDate > Date(),
              !scope.existing.contains(approval.topic), approval.topic != scope.read.topic,
              approval.pairingTopic != scope.read.pairingTopic,
              let active = sessions().first(where: { $0.topic == approval.topic && $0.expiryDate > Date() }),
              active.pairingTopic == approval.pairingTopic, active.namespaces == approval.namespaces else { return false }
        let id = scope.chain.absoluteString
        return !active.namespaces.isEmpty && active.namespaces.allSatisfy { name, namespace in
            (name == id || name == (scope.choice.isBitcoin ? "bip122" : "eip155")) &&
                namespace.methods == [scope.method] && namespace.chains.map({ $0 == [scope.chain] }) != false &&
                !namespace.accounts.isEmpty && namespace.accounts.allSatisfy { account in
                    account.blockchainIdentifier == id && (scope.choice.isBitcoin ? account.address == scope.sender :
                        account.address.lowercased() == scope.sender.lowercased())
                }
        }
    }

    func permits(_ order: LocalOrder, sender: String) -> Bool {
        guard let grant else { return false }
        return grant.scope.order == order && grant.scope.sender == sender && valid(grant)
    }

    func releaseDeposit() {
        guard let old = grant else { return }
        grantTimeout?.cancel()
        grantTimeout = nil
        grant = nil
        revokeUnselected(old.approval.topic)
        onChange?()
    }

    private func revokeUnselected(_ topic: String) {
        guard !topic.isEmpty, topic != defaults.string(forKey: key), topic != defaults.string(forKey: btcKey),
              topic != grant?.approval.topic, topic != request?.topic else { return }
        revoke(topic)
    }

    func sessionChanged(_ topic: String) {
        guard topic == defaults.string(forKey: key) || topic == defaults.string(forKey: btcKey) ||
              topic == grant?.approval.topic || topic == request?.topic else { return }
        revision = UUID()
        releaseDeposit()
        if (topic == defaults.string(forKey: key) || topic == defaults.string(forKey: btcKey)),
           let changed = sessions().first(where: { $0.topic == topic }),
           !Self.readOnly(changed, bitcoin: topic == defaults.string(forKey: btcKey)) {
            forgetSession(topic)
        }
        if let pending = pairing, pending.deposit != nil {
            pairing = nil
            pending.complete(.failure(WalletError.network))
        }
        if let finish = onSend {
            stopWaiting()
            finish(.failure(WalletError.uncertain))
        }
        onChange?()
    }

    func send(_ review: DepositReview, stillValid: @escaping () -> Bool,
              completion: @escaping (Result<String, Error>) -> Void) throws {
        guard request == nil, pairing == nil, let access = grant, permits(review.order, sender: review.sender),
              stillValid() else { throw WalletError.network }
        try review.validate(current: review.order, account: access.scope.sender)
        let params: AnyCodable
        switch review.transfer {
        case .bitcoin(let tx): params = AnyCodable(tx.payload)
        case .evm(let tx): params = AnyCodable([tx.payload])
        case .solana: throw WalletError.network
        }
        let request = try Request(topic: access.approval.topic, method: access.scope.method,
                                  params: params, chainId: access.scope.chain)
        // Spend this grant before yielding to the SDK. Even a refusal needs a new grant.
        grantTimeout?.cancel()
        grantTimeout = nil
        grant = nil
        submit(request, choice: access.scope.choice, valid: {
            stillValid() && self.valid(access) && (try? review.validate(current: review.order, account: access.scope.sender)) != nil
        }, completion: completion)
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

    private func submit(_ request: Request, choice: WalletChoice, valid: @escaping () -> Bool = { true },
                        completion: ((Result<String, Error>) -> Void)? = nil) {
        let url = choice.requestURL(id: request.id.string, topic: request.topic)
        self.request = request
        onSend = completion
        Task {
            guard self.request?.id == request.id else { return }
            guard valid() else {
                stopWaiting()
                completion?(.failure(WalletError.network))
                return
            }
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
        let oneUse = onSend == nil ? nil : request?.topic
        pairing = nil
        request = nil
        onSend = nil
        onDiscovery = nil
        if let oneUse { revokeUnselected(oneUse) }
    }

    func disconnect(bitcoin: Bool = false) {
        let old = bitcoin ? bitcoinSession : session
        if let old { sessionChanged(old.topic) }
        if bitcoin { discovered = nil }
        defaults.removeObject(forKey: bitcoin ? btcKey : key)
        defaults.removeObject(forKey: bitcoin ? btcChoiceKey : choiceKey)
        onChange?()
        if let old { revoke(old.topic) }
    }
}
