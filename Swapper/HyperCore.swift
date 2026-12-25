import BigInt
import CryptoSwift
import Foundation
import PrivySDK
import struct WalletConnectSigner.EthereumSignature

// HyperCore signs ordered MessagePack, not JSON. Derive both representations
// from one fixed schema; a Swift Dictionary cannot preserve the signing order.
private enum ActionField {
    case map([(String, Self)]), list([Self]), text(String), integer(Int), flag(Bool)

    var json: Any {
        switch self {
        case .map(let fields): Dictionary(uniqueKeysWithValues: fields.map { ($0.0, $0.1.json) })
        case .list(let values): values.map(\.json)
        case .text(let text): text
        case .integer(let value): value
        case .flag(let value): value
        }
    }

    func pack(into buffer: inout Data) throws {
        switch self {
        case .map(let fields):
            guard fields.count < 16 else { throw PerpError() }
            buffer.append(0x80 + UInt8(fields.count))
            for (key, field) in fields {
                try Self.text(key).pack(into: &buffer)
                try field.pack(into: &buffer)
            }
        case .list(let values):
            guard values.count < 16 else { throw PerpError() }
            buffer.append(0x90 + UInt8(values.count))
            for value in values { try value.pack(into: &buffer) }
        case .text(let text):
            guard let length = UInt8(exactly: text.utf8.count) else { throw PerpError() }
            if length < 32 { buffer.append(0xa0 + length) }
            else { buffer.append(contentsOf: [0xd9, length]) }
            buffer.append(contentsOf: text.utf8)
        case .integer(let value):
            guard (0...65535).contains(value) else { throw PerpError() }
            if value < 128 { buffer.append(UInt8(value)) }
            else if value < 256 { buffer.append(contentsOf: [0xcc, UInt8(value)]) }
            else { buffer.append(contentsOf: [0xcd, UInt8(value >> 8), UInt8(value & 255)]) }
        case .flag(let value): buffer.append(value ? 0xc3 : 0xc2)
        }
    }
}

struct HyperAction {
    private let action: ActionField
    private let source: String
    private let connection: Data
    private let nonce: Int
    let expires: Int

    static func validID(_ id: String) -> Bool {
        id.utf8.count == 34 && id.range(of: #"^0x[0-9a-f]{32}\z"#, options: .regularExpression) != nil
    }

    private static func word(_ value: Int) -> Data {
        withUnsafeBytes(of: UInt64(value).bigEndian) { Data($0) }
    }

    init(net: PerpNet, asset: Int, leverage: Int, quote: PerpQuote?, id: String, nonce: Int) throws {
        guard Self.validID(id), (0...1999).contains(asset), (1...8_640_000_000_000_000).contains(nonce) else { throw PerpError() }
        self.nonce = nonce
        expires = nonce + 45_000
        source = net == .testnet ? "b" : "a"
        if let q = quote {
            guard q.row.net == net, q.row.id == asset, q.leverage == leverage, perpWalletCoins.contains(q.row.coin),
                  q.limit > 0, q.size > 0, q.closing || (1...3).contains(leverage) else { throw PerpError() }
            let order = ActionField.map([
                ("a", .integer(asset)), ("b", .flag(q.buy)), ("p", .text(q.limit.perpString)),
                ("s", .text(q.size.perpString)), ("r", .flag(q.closing)),
                ("t", .map([("limit", .map([("tif", .text("Ioc"))]))])), ("c", .text(id))
            ])
            action = .map([("type", .text("order")), ("orders", .list([order])), ("grouping", .text("na"))])
        } else {
            guard (1...3).contains(leverage) else { throw PerpError() }
            action = .map([("type", .text("updateLeverage")), ("asset", .integer(asset)),
                           ("isCross", .flag(false)), ("leverage", .integer(leverage))])
        }
        var wire = Data()
        try action.pack(into: &wire)
        wire.append(Self.word(nonce))
        wire.append(contentsOf: [0, 0]) // No vault; expiresAfter is present.
        wire.append(Self.word(expires))
        connection = RelayCrypto().keccak256(wire)
    }

    func request(address: String) throws -> EthereumRpcRequest {
        guard AddressValidator.isEVMAddress(address) else { throw PerpError() }
        let typed = EthereumRpcRequest.EIP712TypedData(
            domain: .init(name: "Exchange", version: "1", chainId: 1337,
                          verifyingContract: "0x" + String(repeating: "0", count: 40)),
            primaryType: "Agent",
            types: [
                "EIP712Domain": [.init("name", type: "string"), .init("version", type: "string"),
                                 .init("chainId", type: "uint256"), .init("verifyingContract", type: "address")],
                "Agent": [.init("source", type: "string"), .init("connectionId", type: "bytes32")]
            ],
            message: ["source": source, "connectionId": "0x" + connection.toHexString()]
        )
        return try .ethSignTypedDataV4(address: address, typedData: typed)
    }

    // RelayCrypto hashes the EIP-712 preimage once inside recoverPubKey.
    var preimage: Data {
        let crypto = RelayCrypto()
        func hash(_ string: String) -> Data { crypto.keccak256(Data(string.utf8)) }
        var domain = hash("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)")
        domain.append(hash("Exchange"))
        domain.append(hash("1"))
        domain.append(Data(count: 24))
        domain.append(Self.word(1337))
        domain.append(Data(count: 32))
        let agent = hash("Agent(string source,bytes32 connectionId)") + hash(source) + connection
        return Data([0x19, 0x01]) + crypto.keccak256(domain) + crypto.keccak256(agent)
    }

    func verifiedBody(signature: String, user: String) throws -> Data {
        guard signature.utf8.count == 132, signature.hasPrefix("0x"), signature.dropFirst(2).allSatisfy(\.isHexDigit)
        else { throw PerpError() }
        let bytes = Data(hex: signature)
        guard bytes.count == 65, let last = bytes.last, [0, 1, 27, 28].contains(last) else { throw PerpError() }
        let sig = EthereumSignature(serialized: bytes)
        let crypto = RelayCrypto()
        let key = try crypto.recoverPubKey(signature: sig, message: preimage)
        guard "0x" + crypto.keccak256(key).suffix(20).toHexString() == user else {
            throw PerpError("Signature did not match the reviewed Privy wallet.")
        }
        let proof: PerpJSON = ["r": "0x" + sig.r.toHexString(), "s": "0x" + sig.s.toHexString(), "v": Int(sig.v) + 27]
        return try JSONSerialization.data(withJSONObject: [
            "action": action.json, "nonce": nonce, "expiresAfter": expires, "signature": proof
        ])
    }
}
