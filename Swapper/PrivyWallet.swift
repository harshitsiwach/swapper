import Foundation
import PrivySDK
import enum SolanaSwift.Base58

struct PrivyAccounts: Equatable {
    let owner: String
    let ethereum: String
    let solana: String
    let ethereumID: String?
    let solanaID: String?

    init?(owner: String, ethereum: String, solana: String, ethereumID: String? = nil, solanaID: String? = nil) {
        guard !owner.isEmpty, AddressValidator.isEVMAddress(ethereum),
              AddressValidator.isValid(chainId: "ethereum", address: ethereum),
              AddressValidator.isSolanaWallet(solana) else { return nil }
        self.owner = owner
        self.ethereum = ethereum
        self.solana = solana
        self.ethereumID = ethereumID
        self.solanaID = solanaID
    }
}

@MainActor
protocol PrivyWalletClient: AnyObject {
    var accounts: PrivyAccounts? { get }
    var onChange: ((PrivyAccounts?) -> Void)? { get set }
    func open(createMissing: Bool) async throws -> PrivyAccounts?
    func requestCode(email: String) async throws
    func verify(email: String, code: String) async throws -> PrivyAccounts
    func logout() async throws
    func send(_ transfer: EVMTransfer, from: PrivyAccounts, valid: () -> Bool) async throws -> String
    func sign(_ transfer: SolanaTransfer, from: PrivyAccounts) async throws -> Data
}

@MainActor
final class PrivyWallet: PrivyWalletClient {
    static let shared: PrivyWallet? = {
        func setting(_ name: String) -> String? {
            guard let raw = Bundle.main.object(forInfoDictionaryKey: name) as? String else { return nil }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty || value.contains("$(") ? nil : value
        }
        guard let app = setting("PrivyAppID"), let client = setting("PrivyClientID") else { return nil }
        return PrivyWallet(config: PrivyConfig(appId: app, appClientId: client))
    }()

    private let config: PrivyConfig
    private init(config: PrivyConfig) { self.config = config }
    var onChange: ((PrivyAccounts?) -> Void)?

    // The SDK permits exactly one initialization. A quote-only visit needs none.
    private lazy var sdk: Privy = {
        let sdk = PrivySdk.initialize(config: config)
        let changes = sdk.authStateStream
        Task { [weak self] in
            for await state in changes {
                guard let self else { return }
                self.onChange?(Self.pair(state)?.accounts)
            }
        }
        return sdk
    }()

    private struct Pair {
        let accounts: PrivyAccounts
        let ethereum: EmbeddedEthereumWallet
        let solana: EmbeddedSolanaWallet
    }

    private static func pair(_ state: AuthState) -> Pair? {
        guard case .authenticated(let user) = state else { return nil }
        let eth = user.embeddedEthereumWallets.filter { !$0.imported && $0.hdWalletIndex == 0 && $0.userCanSign }
        let sol = user.embeddedSolanaWallets.filter { !$0.imported && $0.hdWalletIndex == 0 && $0.userCanSign }
        guard eth.count == 1, sol.count == 1,
              let accounts = PrivyAccounts(owner: user.id, ethereum: eth[0].address, solana: sol[0].address,
                                           ethereumID: eth[0].id, solanaID: sol[0].id)
        else { return nil }
        return Pair(accounts: accounts, ethereum: eth[0], solana: sol[0])
    }

    private var pair: Pair? { Self.pair(sdk.getAuthStateWithoutRefresh()) }
    var accounts: PrivyAccounts? { pair?.accounts }

    func open(createMissing: Bool) async throws -> PrivyAccounts? {
        let state = await sdk.getAuthState()
        if case .unauthenticated = state { return nil }
        guard case .authenticated(let user) = state else { throw WalletError.network }
        if createMissing { return try await connect(user) }
        guard let accounts = Self.pair(state)?.accounts else { throw WalletError.invalid }
        return accounts
    }

    func requestCode(email: String) async throws {
        guard case .unauthenticated = await sdk.getAuthState() else { throw WalletError.network }
        try Task.checkCancellation()
        try await sdk.email.sendCode(to: email)
    }

    func verify(email: String, code: String) async throws -> PrivyAccounts {
        let user = try await sdk.email.loginWithCode(code, sentTo: email)
        return try await connect(user)
    }

    private func connect(_ user: PrivyUser) async throws -> PrivyAccounts {
        func current() throws -> PrivyUser {
            try Task.checkCancellation()
            guard case .authenticated(let live) = sdk.getAuthStateWithoutRefresh(), live.id == user.id
            else { throw WalletError.network }
            return live
        }
        if try current().embeddedEthereumWallets.isEmpty {
            _ = try await user.createEthereumWallet(allowAdditional: false)
        }
        if try current().embeddedSolanaWallets.isEmpty {
            _ = try await user.createSolanaWallet(allowAdditional: false)
        }
        guard let accounts, accounts.owner == user.id else { throw WalletError.invalid }
        return accounts
    }

    func logout() async throws {
        if case .authenticated(let user) = await sdk.getAuthState() { await user.logout() }
        guard case .unauthenticated = sdk.getAuthStateWithoutRefresh() else { throw WalletError.network }
    }

    static func request(for tx: EVMTransfer) throws -> EthereumRpcRequest {
        try .ethSendTransaction(transaction: .init(
            from: tx.from, to: tx.to, data: tx.data,
            value: .hexadecimalNumber("0x" + String(tx.value, radix: 16)),
            chainId: .hexadecimalNumber("0x" + String(tx.network.id, radix: 16))))
    }

    func send(_ transfer: EVMTransfer, from expected: PrivyAccounts, valid: () -> Bool) async throws -> String {
        guard let pair, pair.accounts == expected, transfer.from == expected.ethereum else { throw WalletError.network }
        let provider = pair.ethereum.provider
        await provider.switchChain(chainId: transfer.network.id, rpcUrl: "https://" + transfer.network.rpc)
        guard await provider.chainId == transfer.network.id, !Task.isCancelled, accounts == expected, valid()
        else { throw WalletError.network }
        return try await provider.request(Self.request(for: transfer))
    }

    func sign(_ transfer: SolanaTransfer, from expected: PrivyAccounts) async throws -> Data {
        guard !Task.isCancelled, let pair, pair.accounts == expected, Base58.encode(transfer.signer) == expected.solana
        else { throw WalletError.network }
        let result = try await pair.solana.provider.signTransaction(transaction: transfer.unsigned)
        guard accounts == expected, let signed = Data(base64Encoded: result) else { throw WalletError.uncertain }
        return signed
    }
}
