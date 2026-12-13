import BigInt
import Foundation
import SolanaSwift

struct WalletBalance {
    let units: BigUInt
    let decimals: Int
    var tokenProgram: PublicKey?
    var amount: String { Amounts.fromUnits(String(units), decimals: decimals) }

    func check(_ amount: String, native: Bool) throws {
        guard let required = BigUInt(try Amounts.baseUnitsString(amount, decimals: decimals)),
              native ? units > required : units >= required else { throw WalletError.insufficient }
    }
}

struct NetworkCost {
    let fee: BigUInt
    let rent: BigUInt
    let symbol: String
    let decimals: Int

    var summary: String {
        let gas = Amounts.fromUnits(String(fee), decimals: decimals)
        let extra = rent == 0 ? "" : "\nAccount rent: \(Amounts.fromUnits(String(rent), decimals: decimals)) \(symbol)"
        return "Estimated fee: \(gas) \(symbol)" + extra
    }

    static func evm(native: Asset, gas: String, price: String, balance: BigUInt, value: BigUInt) throws -> NetworkCost {
        func quantity(_ value: String) throws -> BigUInt {
            guard value.hasPrefix("0x"), let units = BigUInt(value.dropFirst(2), radix: 16),
                  units > 0, units.bitWidth <= 256 else { throw WalletError.rpc }
            return units
        }
        guard native.isNative, let decimals = native.decimals else { throw WalletError.invalid }
        let fee = try quantity(gas) * quantity(price)
        guard balance >= value + fee else { throw WalletError.gas(native.ticker) }
        return NetworkCost(fee: fee, rent: 0, symbol: native.ticker, decimals: decimals)
    }

    // The fee payer is the first account. Its simulated debit includes any new
    // associated account, including variable-size Token-2022 accounts.
    static func solana(simulation: SolanaSimulation, nativeAmount: BigUInt) throws -> NetworkCost {
        guard simulation.succeeded else { throw WalletError.simulation }
        guard let before = simulation.preBalances?.first, let after = simulation.postBalances?.first,
              let fee = simulation.fee, fee > 0, before >= after else { throw WalletError.rpc }
        let debit = BigUInt(before - after)
        let expected = nativeAmount + BigUInt(fee)
        guard debit >= expected, nativeAmount == 0 || debit == expected else { throw WalletError.invalid }
        return NetworkCost(fee: BigUInt(fee), rent: debit - expected, symbol: "SOL", decimals: 9)
    }
}

struct SolanaSimulation: Decodable {
    let succeeded: Bool
    let fee: UInt64?
    let preBalances: [UInt64]?
    let postBalances: [UInt64]?

    private enum CodingKeys: CodingKey { case err, fee, preBalances, postBalances }

    init(from decoder: Decoder) throws {
        let result = try decoder.container(keyedBy: CodingKeys.self)
        // Solana errors may be strings or objects. Only explicit null means success.
        succeeded = try result.decodeNil(forKey: .err)
        fee = try result.decodeIfPresent(UInt64.self, forKey: .fee)
        preBalances = try result.decodeIfPresent([UInt64].self, forKey: .preBalances)
        postBalances = try result.decodeIfPresent([UInt64].self, forKey: .postBalances)
    }
}

private final class NoRPCRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum RPCTransport {
    enum Failure: Error { case unavailable }
    typealias Fetch = (URLRequest) async throws -> Data

    static func data(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRPCRedirects())
        guard let http = response as? HTTPURLResponse, response.url == request.url else { throw WalletError.rpc }
        if [408, 429].contains(http.statusCode) || (500...599).contains(http.statusCode) { throw Failure.unavailable }
        guard http.statusCode == 200 else { throw WalletError.rpc }
        return data
    }

    // Restart the entire read on a second provider. Never combine one node's
    // account state with a different node's token metadata or simulation.
    static func read<T>(_ primary: String, backup: String?, operation: (String) async throws -> T) async throws -> T {
        for host in [primary, backup].compactMap({ $0 }) {
            try Task.checkCancellation()
            do { return try await operation(host) }
            catch Failure.unavailable { continue }
            catch let error as URLError where [.timedOut, .cannotFindHost, .cannotConnectToHost,
                                               .networkConnectionLost, .dnsLookupFailed].contains(error.code) {
                continue
            }
        }
        try Task.checkCancellation()
        throw WalletError.rpc
    }
}

// Read public account state separately from Rift. Only broadcast verified Solana responses.
enum ChainRPC {
    private static let solana = "api.mainnet-beta.solana.com"
    private static let backups = [
        "ethereum": "ethereum-rpc.publicnode.com", "base": "base-rpc.publicnode.com",
        "arbitrum": "arbitrum-one-rpc.publicnode.com", "polygon": "polygon-bor-rpc.publicnode.com",
        "bsc": "bsc-rpc.publicnode.com", "gnosis": "gnosis-rpc.publicnode.com",
        "mantle": "mantle-rpc.publicnode.com", "fraxtal": "fraxtal-rpc.publicnode.com",
        "robinhood": "robinhood-rpc.publicnode.com", "ink": "ink.drpc.org", "solana": "solana-rpc.publicnode.com"
    ]
    private struct Fault: Decodable {
        struct Detail: Decodable { let code: Int }
        let error: Detail
    }
    private struct Envelope<T: Decodable>: Decodable { let result: T }
    private struct Value<T: Decodable>: Decodable { let value: T }
    private struct Block: Decodable { let blockhash: String }
    private struct AccountInfo: Decodable {
        let owner: String
        let data: [String]
    }
    private struct TokenBalance: Decodable { let amount: String; let decimals: Int }

    private struct Node {
        let host: String
        let fetch: RPCTransport.Fetch
    }

    private static func call<T: Decodable>(_ node: Node, _ method: String, _ params: [Any]) async throws -> T {
        // URLSession reports "/" for an empty HTTP path. Canonicalise before
        // sending so the strict response URL check still rejects redirects.
        let endpoint = node.host.contains("/") ? node.host : node.host + "/"
        guard let url = URL(string: "https://" + endpoint) else { throw WalletError.rpc }
        var request = URLRequest(url: url, timeoutInterval: method == "sendTransaction" ? 15 : 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": method, "params": params
        ])
        let data = try await node.fetch(request)
        if let fault = try? JSONDecoder().decode(Fault.self, from: data) {
            if [429, -32005].contains(fault.error.code) { throw RPCTransport.Failure.unavailable }
            throw WalletError.rpc
        }
        guard let decoded = try? JSONDecoder().decode(Envelope<T>.self, from: data) else { throw WalletError.rpc }
        return decoded.result
    }

    private static func read<T>(_ chain: String, fetch: @escaping RPCTransport.Fetch,
                                operation: (Node) async throws -> T) async throws -> T {
        let network = EVMNetwork.all[chain]
        guard let primary = network?.rpc ?? (chain == "solana" ? solana : nil) else { throw WalletError.network }
        return try await RPCTransport.read(primary, backup: backups[chain]) { host in
            let node = Node(host: host, fetch: fetch)
            if let network {
                let id: String = try await call(node, "eth_chainId", [])
                guard id.hasPrefix("0x"), Int(id.dropFirst(2), radix: 16) == network.id else { throw WalletError.network }
            } else {
                let hash: String = try await call(node, "getGenesisHash", [])
                guard hash == "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d" else { throw WalletError.network }
            }
            return try await operation(node)
        }
    }

    static func feeRate(_ chain: String, fetch: @escaping RPCTransport.Fetch = RPCTransport.data) async throws -> UInt64 {
        if chain == "bitcoin" {
            let value = try await BitcoinRPC(fetch: fetch).recommendedRate()
            guard value > 0 else { throw WalletError.rpc }
            return value
        }
        return try await read(chain, fetch: fetch) { node in
            if chain == "solana" {
                struct Sample: Decodable { let prioritizationFee: UInt64 }
                let samples: [Sample] = try await call(node, "getRecentPrioritizationFees", [])
                let values = samples.map(\.prioritizationFee).sorted()
                guard !values.isEmpty else { throw WalletError.rpc }
                return values[values.count / 2]
            }
            let raw: String = try await call(node, "eth_gasPrice", [])
            guard raw.hasPrefix("0x"), let value = UInt64(raw.dropFirst(2), radix: 16), value > 0 else {
                throw WalletError.rpc
            }
            return value
        }
    }

    static func balance(_ asset: Asset, owner: String,
                        fetch: @escaping RPCTransport.Fetch = RPCTransport.data) async throws -> WalletBalance {
        guard asset.walletSupported, AddressValidator.isValid(chainId: asset.chain, address: owner) else {
            throw WalletError.invalid
        }
        if asset.id == "bitcoin.btc" {
            let units = try await BitcoinRPC(fetch: fetch).coins(owner).reduce(UInt64(0), +)
            return WalletBalance(units: BigUInt(units), decimals: 8)
        }
        return try await read(asset.chain, fetch: fetch) { node in
            try await balance(asset, owner: owner, node: node)
        }
    }

    private static func balance(_ asset: Asset, owner: String, node: Node) async throws -> WalletBalance {
        if asset.chain == "solana" { return try await solanaBalance(asset, owner: owner, node: node) }
        let raw: String
        let decimals: Int
        if let contract = asset.address?.lowercased() {
            let precision: String = try await call(node, "eth_call", [
                ["to": contract, "data": "0x313ce567"], "latest"
            ])
            guard precision.hasPrefix("0x"), let d = Int(precision.dropFirst(2), radix: 16), (0...77).contains(d),
                  asset.decimals == nil || asset.decimals == d else { throw WalletError.invalid }
            decimals = d
            let balanceOf = "0x70a08231" + String(repeating: "0", count: 24) + owner.dropFirst(2)
            raw = try await call(node, "eth_call", [["to": contract, "data": balanceOf], "latest"])
        } else {
            guard let d = asset.decimals, asset.isNative else { throw WalletError.invalid }
            decimals = d
            raw = try await call(node, "eth_getBalance", [owner, "latest"])
        }
        guard raw.hasPrefix("0x"), let units = BigUInt(raw.dropFirst(2), radix: 16) else { throw WalletError.rpc }
        return WalletBalance(units: units, decimals: decimals)
    }

    private static func solanaBalance(_ asset: Asset, owner: String, node solana: Node) async throws -> WalletBalance {
        guard let address = asset.address else {
            let balance: Value<UInt64> = try await call(solana, "getBalance", [owner, ["commitment": "confirmed"]])
            return WalletBalance(units: BigUInt(balance.value), decimals: 9)
        }
        let config = ["encoding": "base64", "commitment": "confirmed"]
        let info: Value<AccountInfo> = try await call(solana, "getAccountInfo", [address, config])
        let program = try PublicKey(string: info.value.owner)
        guard program == TokenProgram.id || program == Token2022Program.id,
              let encoded = info.value.data.first, let data = Data(base64Encoded: encoded),
              data.count >= 82, data[45] == 1 else { throw WalletError.invalid }
        let decimals = Int(data[44])
        guard decimals <= 77, asset.decimals == nil || asset.decimals == decimals else { throw WalletError.invalid }
        let source = try PublicKey.associatedTokenAddress(walletAddress: PublicKey(string: owner),
                                                         tokenMintAddress: PublicKey(string: address),
                                                         tokenProgramId: program)
        let account: Value<AccountInfo?> = try await call(solana, "getAccountInfo", [source.base58EncodedString, config])
        guard let token = account.value else { return WalletBalance(units: 0, decimals: decimals, tokenProgram: program) }
        guard token.owner == info.value.owner else { throw WalletError.invalid }
        let result: Value<TokenBalance> = try await call(solana, "getTokenAccountBalance", [
            source.base58EncodedString, ["commitment": "confirmed"]
        ])
        guard let units = BigUInt(result.value.amount), result.value.decimals == decimals else { throw WalletError.rpc }
        return WalletBalance(units: units, decimals: decimals, tokenProgram: program)
    }

    static func review(_ order: LocalOrder, asset: Asset, sender: String) async throws -> DepositReview {
        guard order.acceptsDeposit(), order.fromId == asset.id, asset.walletSupported,
              AddressValidator.isValid(chainId: asset.chain, address: sender) else { throw WalletError.invalid }
        if asset.id == "bitcoin.btc" { return try await BitcoinRPC(fetch: RPCTransport.data).review(order, sender: sender) }
        return try await read(asset.chain, fetch: RPCTransport.data) { node in
            try await review(order, asset: asset, sender: sender, node: node)
        }
    }

    private static func review(_ order: LocalOrder, asset: Asset, sender: String, node: Node) async throws -> DepositReview {
        let funds = try await balance(asset, owner: sender, node: node)
        try funds.check(order.amountIn, native: asset.isNative)
        let checkedAt = Date()
        let cost: NetworkCost
        let transfer: DepositReview.Transfer
        if asset.chain == "solana" {
            let tx = try await SolanaTransfer(asset: asset, sender: sender, recipient: order.depositAddress,
                                              amount: order.amountIn, decimals: funds.decimals, program: funds.tokenProgram,
                                              blockhash: blockhash(node))
            // Read-only simulation of these exact unsigned instructions. No signature or broadcast.
            let result: Value<SolanaSimulation> = try await call(node, "simulateTransaction", [
                tx.unsigned.base64EncodedString(), ["encoding": "base64", "commitment": "confirmed", "sigVerify": false]
            ])
            let native = asset.isNative ? try Amounts.baseUnitsString(order.amountIn, decimals: funds.decimals) : "0"
            guard let value = BigUInt(native) else { throw WalletError.invalid }
            cost = try .solana(simulation: result.value, nativeAmount: value)
            transfer = .solana(tx)
        } else {
            let tx = try EVMTransfer(asset: asset, sender: sender, recipient: order.depositAddress,
                                     amount: order.amountIn, decimals: funds.decimals)
            guard let native = AssetRegistry.asset(id: "\(asset.chain).\(asset.chainMeta.nativeSymbol)"),
                  native.isNative else { throw WalletError.invalid }
            let available = asset.isNative ? funds : try await balance(native, owner: sender, node: node)
            guard available.units > tx.value else { throw WalletError.gas(native.ticker) }
            async let gas: String = call(node, "eth_estimateGas", [tx.payload])
            async let price: String = call(node, "eth_gasPrice", [])
            cost = try await .evm(native: native, gas: gas, price: price, balance: available.units, value: tx.value)
            transfer = .evm(tx)
        }
        return DepositReview(order: order, sender: sender, transfer: transfer, cost: cost, checkedAt: checkedAt)
    }

    private static func blockhash(_ node: Node) async throws -> String {
        let result: Value<Block> = try await call(node, "getLatestBlockhash", [["commitment": "confirmed"]])
        return result.value.blockhash
    }

    static func broadcast(_ data: Data, signature: String) async throws {
        let node = Node(host: solana, fetch: RPCTransport.data)
        let result: String = try await call(node, "sendTransaction", [
            data.base64EncodedString(), ["encoding": "base64", "preflightCommitment": "confirmed", "skipPreflight": false]
        ])
        guard result == signature else { throw WalletError.uncertain }
    }
}
