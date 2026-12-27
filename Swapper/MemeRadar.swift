import Foundation
import enum SolanaSwift.Base58

// A public mint is an identifier, never a new Asset or a wallet destination.
enum Radar {
    static let usdc = AssetRegistry.asset(id: "solana.usdc")!
    static let sizes = [10, 25, 100]
    static let limit = 12
    static let programs = [
        "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA": "spl-token",
        "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb": "spl-token-2022"
    ]
    static let key: String = {
        #if DEBUG && targetEnvironment(simulator)
        if let id = ProcessInfo.processInfo.environment["SWAPPER_RADAR_TEST_ID"].flatMap(UUID.init(uuidString:)) {
            return "swapper.radar.test.\(id)"
        }
        #endif
        return "swapper.radar.v1"
    }()

    static func mint(_ id: String) -> Bool {
        guard id != usdc.address, (32...44).contains(id.utf8.count),
              id.range(of: #"^[1-9A-HJ-NP-Za-km-z]+\z"#, options: .regularExpression) != nil else { return false }
        let bytes = Base58.decode(id)
        return bytes.count == 32 && bytes.contains { $0 != 0 } && Base58.encode(bytes) == id
    }

    static func query(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if mint(value) { return value }
        if value.lowercased().hasPrefix("name:") {
            let name = value.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.utf8.count <= 31,
                  name.range(of: #"^[a-zA-Z0-9._-]+(?: [a-zA-Z0-9._-]+){0,3}\z"#, options: .regularExpression) != nil
            else { return nil }
            return "name:" + name
        }
        guard value.range(of: #"^\$?[a-zA-Z][a-zA-Z0-9._-]{0,11}\z"#, options: .regularExpression) != nil else { return nil }
        return value.replacingOccurrences(of: "$", with: "").uppercased()
    }

    static func valid(_ ids: [String]) -> Bool {
        ids.count <= limit && ids.allSatisfy(mint) && Set(ids).count == ids.count
    }

    static func saved(_ defaults: UserDefaults = .standard) -> [String]? {
        guard let value = defaults.object(forKey: key) else { return [] }
        guard let ids = value as? [String], valid(ids) else { return nil }
        return ids
    }

    static func percent(_ value: Decimal?, signed: Bool = true) -> String {
        guard var n = value else { return "Unknown" }
        let sign = n < 0 ? "-" : signed && n > 0 ? "+" : ""
        n = abs(n)
        if n > 0 && n < 0.005 { return sign + "<0.01%" }
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &n, 2, .plain)
        return "\(sign)\(rounded)%"
    }
}

enum RadarFeed: Equatable {
    case recent, graduated, older, trending, saved([String]), search(String), paper

    var discovery: Bool {
        switch self {
        case .recent, .graduated, .older, .trending: true
        default: false
        }
    }

    var path: String? {
        switch self {
        case .paper: return nil
        case .recent: return "/tokens/v2/recent?limit=30"
        case .trending: return "/tokens/v2/toptrending/1h?limit=60"
        case .graduated, .older: return "/tokens/v2/toptraded/24h?limit=100"
        case .saved(let ids):
            guard !ids.isEmpty, Radar.valid(ids) else { return nil }
            return "/tokens/v2/search?query=" + ids.joined(separator: ",")
        case .search(let value):
            guard Radar.query(value) == value else { return nil }
            let term = value.hasPrefix("name:") ? String(value.dropFirst(5)) : value
            return "/tokens/v2/search?query=" + term.replacingOccurrences(of: " ", with: "%20")
        }
    }

    func rows(_ data: Data, at checked: Date) throws -> [RadarToken] {
        guard path != nil else { throw URLError(.badURL) }
        let rows = try JSONDecoder().decode([RadarToken.Record].self, from: data)
        guard rows.count <= 100 else { throw URLError(.badServerResponse) }
        let iso = ISO8601DateFormatter()
        iso.formatOptions.insert(.withFractionalSeconds)
        var matches: [RadarToken] = [], seen = Set<String>()
        for record in rows {
            guard let source = record.source, let token = RadarToken(source, iso: iso, checked: checked) else { continue }
            switch self {
            case .paper: throw URLError(.badURL)
            case .recent, .trending, .graduated, .older:
                guard token.launchpad != nil || source.tags?.contains("meme") == true else { continue }
                if self == .older {
                    guard !token.stale(checked), let pool = token.pool, checked.timeIntervalSince(pool) >= 30 * 86400 else { continue }
                } else if self == .graduated {
                    guard !token.stale(checked), let date = token.graduated, checked.timeIntervalSince(date) <= 7 * 86400 else { continue }
                }
            case .search(let text):
                if text.hasPrefix("name:") {
                    guard source.name?.intelLabel(limit: 64)?.uppercased() == text.dropFirst(5).uppercased() else { continue }
                } else {
                    let label = token.symbol.hasPrefix("$") ? String(token.symbol.dropFirst()) : token.symbol
                    guard Radar.mint(text) ? token.id == text : label.uppercased() == text else { continue }
                }
            case .saved(let ids):
                guard ids.contains(token.id) else { continue }
            }
            if seen.insert(token.id).inserted { matches.append(token) }
        }
        if case .saved(let ids) = self { return ids.compactMap { id in matches.first { $0.id == id } } }
        if self == .graduated { matches.sort { ($0.graduated ?? .distantPast) > ($1.graduated ?? .distantPast) } }
        return matches
    }
}

struct RadarToken: Identifiable, Hashable {
    let id, program, symbol, name: String
    let launchpad: String?
    let decimals: Int
    let checked: Date
    let updated, pool, created, graduated: Date?
    let firstPoolId, graduatedPoolId: String?
    let price, liquidity, move, volume, concentration, score, cap, creator: Decimal?
    let holders, buys, sells: Int?
    let mintControl, freezeControl: String
    let verified: Bool?
    let flagged: Bool

    fileprivate struct Record: Decodable {
        let source: Source?
        init(from decoder: Decoder) { source = try? Source(from: decoder) }
    }

    fileprivate struct Source: Decodable {
        struct Pool: Decodable { let id, createdAt: String? }
        struct Hour: Decodable {
            let priceChange, buyVolume, sellVolume: Decimal?
            let numBuys, numSells: Int?
        }
        struct Audit: Decodable {
            let topHoldersPercentage, devBalancePercentage: Decimal?
            let mintAuthorityDisabled, freezeAuthorityDisabled: Bool?
            let flagged: Bool

            enum CodingKeys: String, CodingKey {
                case topHoldersPercentage, devBalancePercentage, mintAuthorityDisabled, freezeAuthorityDisabled, isSus
            }

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                topHoldersPercentage = try? fields.decode(Decimal.self, forKey: .topHoldersPercentage)
                devBalancePercentage = try? fields.decode(Decimal.self, forKey: .devBalancePercentage)
                mintAuthorityDisabled = try? fields.decode(Bool.self, forKey: .mintAuthorityDisabled)
                freezeAuthorityDisabled = try? fields.decode(Bool.self, forKey: .freezeAuthorityDisabled)
                flagged = fields.contains(.isSus)
            }
        }
        let id, symbol, tokenProgram: String
        let name, launchpad, updatedAt, mintAuthority, freezeAuthority: String?
        let createdAt, graduatedAt, graduatedPool: String?
        let decimals: Int
        let tags: [String]?
        let usdPrice, liquidity, organicScore, mcap: Decimal?
        let holderCount: Int?
        let firstPool: Pool?
        let stats1h: Hour?
        let audit: Audit?
        let isVerified: Bool?
    }

    fileprivate init?(_ row: Source, iso: ISO8601DateFormatter, checked: Date) {
        guard Radar.mint(row.id), Radar.programs[row.tokenProgram] != nil, (0...18).contains(row.decimals),
              let ticker = row.symbol.intelLabel(limit: 18) else { return nil }
        func date(_ text: String?, through limit: Date?) -> Date? {
            guard let text, let limit, (20...30).contains(text.utf8.count), text.hasSuffix("Z"),
                  let at = iso.date(from: text) ?? (try? Date(text, strategy: .iso8601)),
                  at.timeIntervalSince1970 > 0, at <= limit, at.ISO8601Format().prefix(19) == text.prefix(19) else { return nil }
            return at
        }
        func number(_ n: Decimal?, signed: Bool = false, maximum: Decimal = 999_999_999_999_999_999) -> Decimal? {
            guard let n, !n.isNaN, abs(n) <= maximum, signed || n >= 0 else { return nil }
            return n
        }
        func count(_ n: Int?) -> Int? { n.flatMap { (0...999_999_999_999).contains($0) ? $0 : nil } }
        func control(_ key: String?, _ disabled: Bool?) -> String {
            if key?.isEmpty == false || disabled == false { return "Active" }
            return disabled == true ? "Disabled" : "Unknown"
        }
        id = row.id
        program = row.tokenProgram
        symbol = ticker
        name = row.name?.intelLabel(limit: 64) ?? ticker
        launchpad = row.launchpad?.intelLabel(limit: 32)
        decimals = row.decimals
        self.checked = checked
        updated = date(row.updatedAt, through: checked)
        created = date(row.createdAt, through: updated)
        pool = date(row.firstPool?.createdAt, through: updated)
        if pool != nil, let address = row.firstPool?.id, Radar.mint(address), address != row.id {
            firstPoolId = address
        } else { firstPoolId = nil }
        if launchpad != nil, let pool, let at = date(row.graduatedAt, through: updated), at >= pool,
           let address = row.graduatedPool, Radar.mint(address), address != row.id {
            graduated = at
            graduatedPoolId = address
        } else {
            graduated = nil
            graduatedPoolId = nil
        }
        cap = number(row.mcap)
        creator = number(row.audit?.devBalancePercentage, maximum: 100)
        price = number(row.usdPrice)
        liquidity = number(row.liquidity)
        move = number(row.stats1h?.priceChange, signed: true)
        if let buy = number(row.stats1h?.buyVolume), let sell = number(row.stats1h?.sellVolume) {
            volume = buy + sell
        } else { volume = nil }
        concentration = number(row.audit?.topHoldersPercentage, maximum: 100)
        score = number(row.organicScore, maximum: 100)
        holders = count(row.holderCount)
        buys = count(row.stats1h?.numBuys)
        sells = count(row.stats1h?.numSells)
        mintControl = control(row.mintAuthority, row.audit?.mintAuthorityDisabled)
        freezeControl = control(row.freezeAuthority, row.audit?.freezeAuthorityDisabled)
        verified = row.isVerified
        flagged = row.audit?.flagged == true
    }

    func stale(_ now: Date) -> Bool {
        guard let updated else { return true }
        return !(0..<300).contains(now.timeIntervalSince(updated))
    }

    func verification(_ now: Date) -> String {
        guard !stale(now), let verified else { return "Verification unknown" }
        return verified ? "Jupiter verified" : "Unverified"
    }

    static func age(of date: Date?, at now: Date) -> String {
        guard let date else { return "Unknown" }
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "<1m" }
        if minutes < 60 { return "\(minutes)m" }
        return minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d"
    }
}

struct RadarExit {
    let mint: String
    let size: Int
    let units, returned, difference, change, routes: String
    let checked, expires: Date
}

enum RadarError: Error {
    case limited, unavailable, entry, exit, expired, solanaLimited, shield, paper

    var message: String {
        switch self {
        case .limited: "Jupiter is rate limiting requests. Wait a minute before retrying."
        case .unavailable: "Could not load Jupiter data. Check your connection and retry."
        case .entry: "No verified entry quote. The return is unknown, not zero."
        case .exit: "No verified return quote. The return is unknown, not zero."
        case .expired: "Preview expired. Check again for new prices."
        case .solanaLimited: "Solana is rate limiting checks. Wait a minute before retrying."
        case .shield: "Solana controls unknown. Check your connection and try again."
        case .paper: "Exit unknown. Check this mint in Radar and retry."
        }
    }
}

actor RadarClient {
    static let shared: RadarClient = {
        #if DEBUG && targetEnvironment(simulator)
        if let raw = ProcessInfo.processInfo.environment["SWAPPER_RADAR_RESPONSES"],
           let responses = try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8)) {
            return RadarClient(solana: { body in
                let request = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                guard let key = request?["method"] as? String, let value = responses[key] else { throw RadarError.shield }
                return Data(value.utf8)
            }) { url in
                guard let value = responses[url.absoluteString] else { throw RadarError.unavailable }
                return Data(value.utf8)
            }
        }
        #endif
        return RadarClient()
    }()

    private let fetch: (URL) async throws -> Data
    private let solana: (Data) async throws -> Data
    private let interval: TimeInterval
    private var next = Date.distantPast
    private var blocked = Date.distantPast

    init(interval: TimeInterval = 2.1, solana: @escaping (Data) async throws -> Data = RadarClient.readSolana,
         fetch: @escaping (URL) async throws -> Data = RadarClient.download) {
        self.fetch = fetch
        self.solana = solana
        self.interval = interval
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 12
        return URLSession(configuration: config)
    }()

    private static func download(_ url: URL) async throws -> Data {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 9)
        return try await download(request, limit: 512_000, limited: .limited)
    }

    private static func readSolana(_ body: Data) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.mainnet-beta.solana.com/")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await download(request, limit: 64_000, limited: .solanaLimited)
    }

    private static func download(_ request: URLRequest, limit: Int, limited: RadarError) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request, delegate: NoRPCRedirects())
        guard let http = response as? HTTPURLResponse, response.url == request.url else { throw RadarError.unavailable }
        if http.statusCode == 429 { throw limited }
        guard http.statusCode == 200, http.expectedContentLength <= limit else { throw RadarError.unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw RadarError.unavailable }
            data.append(byte)
        }
        return data
    }

    func shield(_ token: RadarToken) async throws -> RadarShield {
        try await RadarShield.check(token, read: solana)
    }

    private func read(_ path: String) async throws -> Data {
        guard let url = URL(string: "https://api.jup.ag" + path) else { throw RadarError.unavailable }
        // Discovery and both quote legs share one keyless allowance.
        while next > Date() { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) }
        try Task.checkCancellation()
        guard blocked <= Date() else { throw RadarError.limited }
        next = Date().addingTimeInterval(interval)
        do {
            let data = try await fetch(url)
            try Task.checkCancellation()
            return data
        } catch RadarError.limited {
            blocked = Date().addingTimeInterval(60)
            throw RadarError.limited
        }
    }

    func load(_ feed: RadarFeed) async throws -> [RadarToken] {
        guard let path = feed.path else { throw RadarError.unavailable }
        return try feed.rows(await read(path), at: Date())
    }

    private func quote(_ from: String, _ to: String, _ units: String, failure: RadarError) async throws -> (String, String) {
        // A GET without taker requests a quote only. Reject even an unsigned transaction.
        do {
            let raw = try await read("/swap/v2/order?inputMint=\(from)&outputMint=\(to)&amount=\(units)")
            guard let q = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  q["inputMint"] as? String == from, q["outputMint"] as? String == to, q["inAmount"] as? String == units,
                  q["mode"] as? String == "ultra", q["swapMode"] as? String == "ExactIn", q["transaction"] is NSNull,
                  q["error"] == nil || q["error"] is NSNull, q["errorCode"] == nil || q["errorCode"] is NSNull,
                  let out = q["outAmount"] as? String, out.utf8.count <= 20,
                  let n = UInt64(out), n > 0, String(n) == out,
                  let router = q["router"] as? String, ["metis", "jupiterz", "dflow", "okx"].contains(router)
            else { throw failure }
            return (out, router)
        } catch RadarError.limited { throw RadarError.limited }
        catch { try Task.checkCancellation(); throw failure }
    }

    func preview(_ mint: String, size: Int) async throws -> RadarExit {
        guard Radar.mint(mint), Radar.sizes.contains(size), let usd = Radar.usdc.address,
              let places = Radar.usdc.decimals else { throw RadarError.unavailable }
        let start = Date()
        let units = try Amounts.baseUnitsString(String(size), decimals: places)
        let (tokens, first) = try await quote(usd, mint, units, failure: .entry)
        return try await quoteReturn(mint, size: size, tokens: tokens, first: first,
                                     since: start, expires: start.addingTimeInterval(30))
    }

    func paperExit(_ position: RadarPosition) async throws -> RadarExit {
        let start = Date()
        guard position.valid, position.opened <= start else { throw RadarError.paper }
        let rows = try await load(.search(position.mint))
        guard rows.count == 1, let token = rows.first, token.id == position.mint, !token.flagged,
              token.program == position.program, token.decimals == position.decimals,
              let updated = token.updated, !token.stale(Date()) else { throw RadarError.paper }
        let evidence = try await shield(token)
        let now = Date()
        let expires = min(start.addingTimeInterval(30), updated.addingTimeInterval(300), evidence.at.addingTimeInterval(300))
        guard evidence.blocked == nil, !evidence.conflict(token), !evidence.stale(now),
              !token.stale(now), now >= start, now < expires
        else { throw RadarError.paper }
        return try await quoteReturn(token.id, size: position.size, tokens: position.units, since: now, expires: expires)
    }

    private func quoteReturn(_ mint: String, size: Int, tokens: String, first: String? = nil,
                             since start: Date, expires: Date) async throws -> RadarExit {
        guard let usd = Radar.usdc.address, let places = Radar.usdc.decimals else { throw RadarError.unavailable }
        let (back, last) = try await quote(mint, usd, tokens, failure: .exit)
        let now = Date()
        guard now >= start, now < expires else { throw RadarError.expired }
        let returned = Amounts.fromUnits(back, decimals: places)
        guard let amount = Decimal(string: returned, locale: Locale(identifier: "en_US_POSIX")) else { throw RadarError.exit }
        let difference = amount - Decimal(size)
        return RadarExit(mint: mint, size: size, units: tokens, returned: returned,
                         difference: (difference > 0 ? "+" : "") + "\(difference)",
                         change: Radar.percent(difference * 100 / Decimal(size)), routes: first.map { "\($0) / \(last)" } ?? last,
                         checked: now, expires: expires)
    }
}
