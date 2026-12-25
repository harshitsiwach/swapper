import Foundation
import Security
import SolanaSwift
import TweetNacl

enum SolanaWallet: String, Codable, CaseIterable {
    case phantom = "Phantom", solflare = "Solflare", backpack = "Backpack"

    var callbackHost: String { rawValue.lowercased() }
    var callbackBase: String { "swapper-ios://\(callbackHost)" }
    var host: String {
        switch self {
        case .phantom: return "phantom.com"
        case .solflare: return "solflare.com"
        case .backpack: return "backpack.app"
        }
    }
    var keyField: String {
        (self == .backpack ? "wallet" : callbackHost) + "_encryption_public_key"
    }
}

// Only channel credentials live here. The existing Keychain slot and absent
// provider field both predate multi-wallet support and belong to Phantom.
struct SolanaSession: Codable {
    let address: String
    private let providerID: SolanaWallet?
    var provider: SolanaWallet { providerID ?? .phantom }
    private let session: String
    private let encryptionKey: String
    private let shared: Data

    struct Connection {
        private let pair: (publicKey: Data, secretKey: Data)
        let provider: SolanaWallet
        init(provider: SolanaWallet) throws {
            self.provider = provider
            pair = try NaclBox.keyPair()
        }

        func link(id: UUID) throws -> URL {
            try SolanaSession.link("connect", provider: provider, id: id, fields: [
                // Phantom validates the app identity against the callback scheme.
                "app_url": provider == .phantom ? provider.callbackBase : "https://github.com/harshitsiwach/swapper",
                "dapp_encryption_public_key": Base58.encode(pair.publicKey),
                "cluster": "mainnet-beta"
            ])
        }

        func accept(_ url: URL, id: UUID) throws -> SolanaSession {
            let fields = try SolanaSession.fields(url, provider: provider, id: id)
            let peer = try SolanaSession.decode(fields[provider.keyField], length: 32)
            let shared = try NaclBox.before(publicKey: peer, secretKey: pair.secretKey)
            let payload = try SolanaSession.open(fields, key: shared)
            guard let address = payload["public_key"], AddressValidator.isSolanaWallet(address),
                  let token = payload["session"], !token.isEmpty else { throw WalletError.invalid }
            return SolanaSession(address: address, providerID: provider, session: token,
                                 encryptionKey: Base58.encode(pair.publicKey), shared: shared)
        }
    }

    func link(id: UUID, transaction: Data?) throws -> URL {
        var payload = ["session": session]
        if let transaction { payload["transaction"] = Base58.encode(transaction) }
        let nonce = try NaclUtil.secureRandomData(count: 24)
        let box = try NaclSecretBox.secretBox(message: JSONEncoder().encode(payload), nonce: nonce, key: shared)
        return try Self.link(transaction == nil ? "disconnect" : "signTransaction", provider: provider, id: id, fields: [
            "dapp_encryption_public_key": encryptionKey, "nonce": Base58.encode(nonce), "payload": Base58.encode(box)
        ])
    }

    func signed(_ url: URL, id: UUID) throws -> Data {
        let payload = try Self.open(Self.fields(url, provider: provider, id: id), key: shared)
        guard let encoded = payload["transaction"], encoded.utf8.count <= 1700 else { throw WalletError.invalid }
        let bytes = Data(Base58.decode(encoded))
        guard Base58.encode(bytes) == encoded else { throw WalletError.invalid }
        return bytes
    }

    private static func link(_ method: String, provider: SolanaWallet, id: UUID, fields: [String: String]) throws -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = provider.host
        components.path = "/ul/v1/" + method
        var params = fields
        params["redirect_link"] = "\(provider.callbackBase)/\(id.uuidString)"
        components.percentEncodedQuery = params.map { name, value in
            name + "=" + (value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        }.joined(separator: "&")
        guard let url = components.url else { throw WalletError.invalid }
        return url
    }

    private static func fields(_ url: URL, provider: SolanaWallet, id: UUID) throws -> [String: String] {
        guard url.scheme == "swapper-ios", url.host == provider.callbackHost, url.path == "/\(id.uuidString)",
              url.user == nil, url.password == nil, url.port == nil, url.fragment == nil,
              url.absoluteString.utf8.count < 8192,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            throw WalletError.invalid
        }
        var fields = [String: String]()
        for item in items {
            guard fields[item.name] == nil, let value = item.value else { throw WalletError.invalid }
            fields[item.name] = value
        }
        if let code = fields["errorCode"] {
            guard code == "4001", fields["data"] == nil else { throw WalletError.uncertain }
            throw WalletError.rejected
        }
        return fields
    }

    private static func decode(_ encoded: String?, length: Int) throws -> Data {
        guard let encoded, encoded.utf8.count <= 48 else { throw WalletError.invalid }
        let data = Data(Base58.decode(encoded))
        guard data.count == length, Base58.encode(data) == encoded else { throw WalletError.invalid }
        return data
    }

    private static func open(_ fields: [String: String], key: Data) throws -> [String: String] {
        let nonce = try decode(fields["nonce"], length: 24)
        guard let data = fields["data"], data.utf8.count <= 4096 else { throw WalletError.invalid }
        let box = Data(Base58.decode(data))
        guard box.count >= 16 else { throw WalletError.invalid }
        let decrypted = try NaclSecretBox.open(box: box, nonce: nonce, key: key)
        return try JSONDecoder().decode([String: String].self, from: decrypted)
    }

    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.swapper.ios.wallet", kSecAttrAccount: "phantom"]
    }

    // Existence only, without returning session data. Treat a locked keychain as a return visit.
    static var hasStoredSession: Bool {
        SecItemCopyMatching(query as CFDictionary, nil) != errSecItemNotFound
    }

    static func load() -> SolanaSession? {
        var query = query
        query[kSecReturnData] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(SolanaSession.self, from: data)
    }

    static func save(_ session: SolanaSession?) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw WalletError.invalid }
        guard let session else { return }
        var item = query
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData] = try JSONEncoder().encode(session)
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw WalletError.invalid }
    }
}
