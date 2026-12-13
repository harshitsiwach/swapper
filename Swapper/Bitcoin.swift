import BigInt
import Foundation

// WalletConnect's bip122 sendTransfer leaves coin selection, change, signing
// and broadcast to the wallet. Payment checks use only the selected address.
struct BitcoinTransfer: Equatable {
    static let chain = "bip122:000000000019d6689c085ae165831e93"
    static let supply: UInt64 = 2_100_000_000_000_000
    let account: String
    let recipientAddress: String
    let satoshis: UInt64

    init(order: LocalOrder, account: String) throws {
        guard order.fromId == "bitcoin.btc", order.acceptsDeposit(),
              AddressValidator.isBitcoinAddress(account), AddressValidator.isBitcoinAddress(order.depositAddress),
              account.lowercased() != order.depositAddress.lowercased(),
              let value = UInt64(try Amounts.baseUnitsString(order.amountIn, decimals: 8)),
              value > 0, value <= Self.supply else { throw WalletError.invalid }
        self.account = account
        recipientAddress = order.depositAddress
        satoshis = value
    }

    var payload: [String: String] {
        ["account": account, "recipientAddress": recipientAddress, "amount": String(satoshis)]
    }

    static func validID(_ value: String) -> Bool {
        value.utf8.count == 64 && value.allSatisfy { $0.isASCII && $0.isHexDigit } && value.contains { $0 != "0" }
    }

    func estimate(confirmed: [UInt64], rate: UInt64) throws -> NetworkCost {
        guard (1...100_000).contains(rate) else { throw WalletError.rpc }
        // Approximate a standard payment plus change. The approving wallet may
        // choose different inputs, a different script or a different fee rate.
        func outputSize(_ address: String) -> UInt64 {
            if address.hasPrefix("1") { return 34 }
            if address.hasPrefix("3") { return 32 }
            return address.count == 42 ? 31 : 43
        }
        let inputSize: UInt64
        if account.hasPrefix("1") { inputSize = 149 }
        else if account.hasPrefix("3") { inputSize = 92 }
        else if account.lowercased().hasPrefix("bc1p") { inputSize = 58 }
        else if account.count == 42 { inputSize = 69 }
        else { throw WalletError.network } // Unknown witness script cost.
        var size = 11 + outputSize(recipientAddress) + outputSize(account)
        var available: BigUInt = 0
        for (index, value) in confirmed.sorted(by: >).enumerated() {
            size += inputSize
            if index == 252 { size += 2 }
            available += BigUInt(value)
            let fee = BigUInt(size) * BigUInt(rate)
            if available >= BigUInt(satoshis) + fee {
                return NetworkCost(fee: fee, rent: 0, symbol: "BTC", decimals: 8)
            }
        }
        throw WalletError.bitcoinFunds
    }
}

// Portfolio-only. Do not decode or retain wallet public keys or derivation paths.
struct BitcoinAddresses: Hashable {
    struct Entry: Codable { let address: String }
    let account: String
    let addresses: [String]

    init(account: String, entries: [Entry]) throws {
        guard (1...50).contains(entries.count), AddressValidator.isBitcoinAddress(account),
              entries.allSatisfy({ AddressValidator.isBitcoinAddress($0.address) }) else { throw WalletError.network }
        func normalized(_ value: String) -> String {
            value.hasPrefix("BC1") ? value.lowercased() : value
        }
        let distinct = Set(entries.map { normalized($0.address) })
        guard distinct.contains(normalized(account)) else { throw WalletError.network }
        self.account = account
        addresses = distinct.sorted()
    }
}

struct BitcoinRPC {
    let fetch: RPCTransport.Fetch
    struct Output: Decodable {
        struct Status: Decodable { let confirmed: Bool }
        let txid: String
        let vout: UInt32
        let value: UInt64
        let status: Status
    }
    private struct Rates: Decodable { let halfHourFee: UInt64 }

    private let primary = "mempool.space"
    private let backup = "blockstream.info"

    private func data(_ host: String, _ path: String) async throws -> Data {
        guard let url = URL(string: "https://\(host)/api/" + path) else { throw WalletError.invalid }
        return try await fetch(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8))
    }

    private func get<T: Decodable>(_ host: String, _ path: String) async throws -> T {
        let bytes = try await data(host, path)
        guard let result = try? JSONDecoder().decode(T.self, from: bytes) else { throw WalletError.rpc }
        return result
    }

    private func read<T>(_ block: (String) async throws -> T) async throws -> T {
        try await RPCTransport.read(primary, backup: backup) { host in
            if host == backup {
                let genesis = try await data(host, "block-height/0")
                guard String(decoding: genesis, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                        == "000000000019d6689c085ae165831e934ff763ae46a2a6c172b3f1b60a8ce26f" else { throw WalletError.network }
            }
            return try await block(host)
        }
    }

    func recommendedRate() async throws -> UInt64 {
        try await read { host in try await feeRate(host) }
    }

    private func feeRate(_ host: String) async throws -> UInt64 {
        if host == primary {
            let rates: Rates = try await get(host, "v1/fees/recommended")
            return rates.halfHourFee
        }
        // Esplora reports fractional sat/vB. Round a three-block estimate up.
        let rates: [String: Decimal] = try await get(host, "fee-estimates")
        guard var rate = rates["3"], rate > 0, rate <= 100_000 else { throw WalletError.rpc }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &rate, 0, .up)
        return NSDecimalNumber(decimal: rounded).uint64Value
    }

    static func confirmed(_ outputs: [Output]) throws -> [UInt64] {
        var seen = Set<String>()
        var remaining = BitcoinTransfer.supply
        return try outputs.filter(\.status.confirmed).map { output in
            guard BitcoinTransfer.validID(output.txid), output.value <= remaining,
                  seen.insert("\(output.txid.lowercased()):\(output.vout)").inserted else { throw WalletError.rpc }
            remaining -= output.value
            return output.value
        }
    }

    func coins(_ address: String) async throws -> [UInt64] {
        guard AddressValidator.isBitcoinAddress(address) else { throw WalletError.invalid }
        return try await read { host in try await Self.confirmed(get(host, "address/\(address)/utxo")) }
    }

    func portfolio(_ group: BitcoinAddresses) async throws -> WalletBalance {
        try await read { host in
            // A failed read invalidates the entire set. Check outpoints globally,
            // so two responses cannot silently count the same coin twice.
            var outputs: [Output] = []
            for start in stride(from: 0, to: group.addresses.count, by: 3) {
                try Task.checkCancellation()
                try await withThrowingTaskGroup(of: [Output].self) { tasks in
                    for address in group.addresses.dropFirst(start).prefix(3) {
                        tasks.addTask { try await get(host, "address/\(address)/utxo") }
                    }
                    for try await batch in tasks { outputs.append(contentsOf: batch) }
                }
            }
            return WalletBalance(units: BigUInt(try Self.confirmed(outputs).reduce(0, +)), decimals: 8)
        }
    }

    func review(_ order: LocalOrder, sender: String) async throws -> DepositReview {
        let transfer = try BitcoinTransfer(order: order, account: sender)
        let cost = try await read { host in
            async let rate = feeRate(host)
            async let outputs = Self.confirmed(get(host, "address/\(sender)/utxo"))
            return try await transfer.estimate(confirmed: outputs, rate: rate)
        }
        return DepositReview(order: order, sender: sender, transfer: .bitcoin(transfer), cost: cost, checkedAt: Date())
    }
}
