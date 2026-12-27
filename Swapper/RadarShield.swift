import Foundation

struct RadarShield {
    let slot: Int
    let at: Date
    let matches: Bool
    let mintControl, freezeControl: String
    let supply, program: String
    let decimals: Int
    let metadata: String?
    let extensions: [String]

    static let notes = [
        "nonTransferable": "This mint does not allow transfers.",
        "transferFeeConfig": "Transfer fees may reduce the amount received.",
        "transferHook": "A transfer hook can apply extra rules or block a transfer.",
        "permanentDelegate": "A permanent delegate may move or burn tokens.",
        "defaultAccountState": "New token accounts may start frozen.",
        "pausableConfig": "Transfers can be paused.",
        "unreviewed": "Some token extensions were not assessed."
    ]

    var blocked: String? {
        if !matches { return "The token program or decimals differ from Jupiter. Refresh the token." }
        return extensions.contains("nonTransferable") ? Self.notes["nonTransferable"] : nil
    }

    func stale(_ now: Date) -> Bool { !(0..<300).contains(now.timeIntervalSince(at)) }

    func conflict(_ token: RadarToken) -> Bool {
        matches && ((token.mintControl != "Unknown" && token.mintControl != mintControl) ||
                    (token.freezeControl != "Unknown" && token.freezeControl != freezeControl))
    }

    // A required field containing null means disabled. An omitted field fails decoding.
    private struct Authority: Decodable {
        let label: String
        init(from decoder: Decoder) throws {
            let field = try decoder.singleValueContainer()
            if field.decodeNil() { label = "Disabled"; return }
            guard Radar.mint(try field.decode(String.self)) else { throw RadarError.shield }
            label = "Active"
        }
    }

    private struct Account: Decodable {
        struct Context: Decodable { let slot: Int }
        struct Value: Decodable { let owner: String; let executable: Bool; let space: Int; let data: Payload }
        struct Payload: Decodable { let program: String; let space: Int; let parsed: Parsed }
        struct Parsed: Decodable { let type: String; let info: Info }
        struct Entry: Decodable { let `extension`: String }
        struct Info: Decodable {
            let isInitialized: Bool
            let decimals: Int
            let supply: String
            let mintAuthority, freezeAuthority: Authority
            let extensions: [Entry]?
        }
        let context: Context
        let value: Value
    }

    private struct Reply<T: Decodable>: Decodable {
        let id: String
        let result: T
        enum CodingKeys: String, CodingKey { case id, jsonrpc, result, error }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            guard !fields.contains(.error), try fields.decode(String.self, forKey: .jsonrpc) == "2.0" else {
                throw RadarError.shield
            }
            id = try fields.decode(String.self, forKey: .id)
            result = try fields.decode(T.self, forKey: .result)
        }
    }

    static func check(_ token: RadarToken, now: () -> Date = Date.init,
                      read: (Data) async throws -> Data) async throws -> Self {
        guard Radar.mint(token.id), !token.stale(now()) else { throw RadarError.shield }
        func rpc<T: Decodable>(_ method: String, _ params: [Any]) async throws -> T {
            try Task.checkCancellation()
            let body = try JSONSerialization.data(withJSONObject: [
                "jsonrpc": "2.0", "id": method, "method": method, "params": params
            ])
            let reply = try JSONDecoder().decode(Reply<T>.self, from: await read(body))
            try Task.checkCancellation()
            guard reply.id == method else { throw RadarError.shield }
            return reply.result
        }
        let account: Account = try await rpc("getAccountInfo", [
            token.id, ["commitment": "finalized", "encoding": "jsonParsed"]
        ])
        let slot = account.context.slot, value = account.value, data = value.data, info = data.parsed.info
        guard (1...9_007_199_254_740_991).contains(slot), !value.executable,
              Radar.programs[value.owner] == data.program, data.parsed.type == "mint",
              info.isInitialized, (0...18).contains(info.decimals),
              info.supply.count <= 20, let supply = UInt64(info.supply), String(supply) == info.supply,
              data.space == value.space, data.space == 82 || (data.program == "spl-token-2022" && data.space >= 166)
        else { throw RadarError.shield }
        let entries = info.extensions ?? []
        guard entries.count <= 64, entries.isEmpty == (data.space == 82) else { throw RadarError.shield }
        var names = Set<String>(), tags = [String](), metadata: String?
        for entry in entries {
            let name = entry.extension
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, names.insert(name).inserted
            else { throw RadarError.shield }
            if name == "tokenMetadata" { metadata = "Metadata on mint"; continue }
            if name == "metadataPointer" { metadata = metadata ?? "Metadata pointer present"; continue }
            let tag = notes[name] == nil ? "unreviewed" : name
            if !tags.contains(tag) { tags.append(tag) }
        }
        let seconds: Int = try await rpc("getBlockTime", [slot])
        let snapshot = Self(slot: slot, at: Date(timeIntervalSince1970: TimeInterval(seconds)),
                            matches: value.owner == token.program && info.decimals == token.decimals,
                            mintControl: info.mintAuthority.label, freezeControl: info.freezeAuthority.label,
                            supply: Amounts.fromUnits(info.supply, decimals: info.decimals),
                            program: data.program == "spl-token" ? "SPL Token" : "Token-2022",
                            decimals: info.decimals, metadata: metadata, extensions: tags)
        let checked = now()
        guard !snapshot.stale(checked), !token.stale(checked) else { throw RadarError.shield }
        return snapshot
    }
}
