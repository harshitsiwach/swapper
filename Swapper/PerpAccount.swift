import BigInt
import Foundation

struct PerpSetting: Equatable {
    let isolated: Bool
    let leverage: Int
    var label: String { "\(leverage)x \(isolated ? "isolated" : "cross")" }
}

struct PerpHolding {
    let coin: String
    let side: PerpSide
    let setting: PerpSetting
    let size: BigInt
    let entry: BigInt
    let margin: BigInt
    let pnl: BigInt
    let funding: BigInt
    let liquidation: BigInt?
}

private extension Dictionary where Key == String, Value == Any {
    func setting() throws -> PerpSetting {
        let data = try object("leverage")
        let type = try data.string("type"), leverage = try data.integer("value")
        guard ["cross", "isolated"].contains(type), (1...100).contains(leverage) else { throw PerpError() }
        return PerpSetting(isolated: type == "isolated", leverage: leverage)
    }

    func capacities(_ field: String) throws -> [BigInt] {
        guard let values = self[field] as? [String], values.count == 2 else { throw PerpError() }
        let amounts = try values.map(perpUnits)
        guard amounts.allSatisfy({ $0 >= 0 }) else { throw PerpError() }
        return amounts
    }
}

struct PerpAccount {
    static let riskLimit = 100 * perpScale
    static let day = 86_400_000
    let net: PerpNet
    let user: String
    let coin: String
    let checked: Int
    let time: Int
    let mark: BigInt
    let equity: BigInt
    let setting: PerpSetting
    let available: [BigInt]
    let maxSize: [BigInt]
    let positions: [PerpHolding]
    let openOrders: Int
    let rate: BigInt
    let spent: BigInt?
    var position: PerpHolding? { positions.first { $0.coin == coin } }

    // Profits and rebates do not replenish the allowance. Incomplete history
    // prevents new exposure, but must not block a reduce-only exit.
    static func risk(fills: Data, funding: Data, checked: Int) throws -> BigInt {
        func rows(_ raw: Data) throws -> [PerpJSON] {
            guard let items = try perpJSON(raw) as? [PerpJSON], items.count < 500,
                  try items.allSatisfy({ (checked - day...checked).contains(try $0.integer("time")) })
            else { throw PerpError() }
            return items
        }
        var total = BigInt(0)
        for fill in try rows(fills) {
            guard try fill.string("feeToken") == "USDC" else { throw PerpError() }
            total += try max(0, fill.number("fee")) - min(0, fill.number("closedPnl"))
        }
        for item in try rows(funding) {
            let delta = try item.object("delta")
            guard try delta.string("type") == "funding" else { throw PerpError() }
            total -= try min(0, delta.number("usdc"))
        }
        return total
    }

    func check(_ snapshot: PerpSnapshot, now: Int) throws {
        try snapshot.check(now)
        let row = snapshot.row
        guard net == row.net, coin == row.coin, perpWalletCoins.contains(coin),
              perpFresh(time, now), perpFresh(checked, now), abs(row.mark - mark) * 1000 <= row.mark * 5 else {
            throw PerpError("Account or prices changed. Refresh and review again.")
        }
    }

    func checkEntry(_ row: PerpMarket, leverage: Int) throws {
        guard (1...3).contains(leverage), leverage <= row.maxLeverage else { throw PerpError("Choose 1x to 3x isolated leverage.") }
        guard positions.isEmpty, openOrders == 0 else { throw PerpError("Close positions and cancel open orders on Hyperliquid first.") }
        guard equity > 0 else { throw PerpError("Use an already-funded account. Swapper does not move collateral.") }
        guard let spent, spent < Self.riskLimit else { throw PerpError("The 24h loss allowance is spent or cannot be verified.") }
    }

    func checkOrder(_ q: PerpQuote) throws {
        guard q.row.net == net, q.row.coin == coin, q.rate == rate else { throw PerpError("Market or fee changed. Review again.") }
        guard setting.isolated, setting.leverage == q.leverage else { throw PerpError("Review the isolated setting first.") }
        if q.closing {
            guard let position, position.side == q.side, position.size == q.size, position.setting == setting else {
                throw PerpError("Position changed. Review a fresh close.")
            }
            return
        }
        try checkEntry(q.row, leverage: q.leverage)
        let index = q.buy ? 0 : 1
        let high = q.row.limit(buy: true)
        let exposure = perpCeil(q.size * (q.buy ? max(high, q.limit) : high), perpScale)
        let reserve = perpCeil(exposure, BigInt(q.leverage)) + perpCeil(exposure * rate, perpScale)
        guard max(q.notional, exposure) <= 250 * perpScale else { throw PerpError("The $250 cap includes a price buffer. Reduce margin.") }
        guard q.size <= maxSize[index], reserve <= min(equity, available[index]) else {
            throw PerpError("Not enough capacity for margin and fees.")
        }
        guard let spent, spent + reserve <= Self.riskLimit else { throw PerpError("Lower margin to fit the $100 rolling loss allowance.") }
    }
}

extension PerpFeed {
    func account(_ net: PerpNet, user: String, coin: String, now: () -> Int) async throws -> PerpAccount {
        guard AddressValidator.isEVMAddress(user), perpWalletCoins.contains(coin) else { throw PerpError() }
        let checked = now()
        @Sendable func read(_ type: String) async throws -> Data {
            var request: PerpJSON = ["user": user, "type": type]
            if type == "activeAssetData" { request["coin"] = coin }
            if type == "userFillsByTime" || type == "userFunding" {
                request["startTime"] = checked - PerpAccount.day
                request["endTime"] = checked
            }
            return try await info(net, request)
        }
        async let role = read("userRole")
        async let mode = read("userAbstraction")
        async let state = read("clearinghouseState")
        async let asset = read("activeAssetData")
        async let orders = read("openOrders")
        async let fees = read("userFees")
        async let fills = read("userFillsByTime")
        async let funding = read("userFunding")
        let kind = try await perpObject(perpJSON(role)).string("role")
        guard kind != "missing" else { throw PerpError("No Hyperliquid \(net.rawValue) account for this address.") }
        guard kind == "user", let abstraction = try await perpJSON(mode) as? String, ["disabled", "default"].contains(abstraction)
        else { throw PerpError("Use an individual Standard account. Agents, subaccounts, unified and portfolio margin are not supported.") }
        let desk = try await perpObject(perpJSON(state)), active = try await perpObject(perpJSON(asset))
        let time = try desk.integer("time")
        guard try active.string("user").lowercased() == user, try active.string("coin") == coin,
              let open = try await perpJSON(orders) as? [PerpJSON] else { throw PerpError() }
        let positions = try desk.array("assetPositions").map { raw -> PerpHolding in
            let item = try perpObject(raw), p = try item.object("position")
            let name = try p.string("coin"), size = try p.number("szi")
            guard try item.string("type") == "oneWay", perpCoin(name), size != 0 else { throw PerpError() }
            return try PerpHolding(coin: name, side: size > 0 ? .long : .short, setting: p.setting(), size: abs(size),
                                   entry: p.positive("entryPx"), margin: p.number("marginUsed"), pnl: p.number("unrealizedPnl"),
                                   funding: -p.object("cumFunding").number("sinceOpen"),
                                   liquidation: p["liquidationPx"] is NSNull ? nil : p.positive("liquidationPx"))
        }
        let rate = try await perpObject(perpJSON(fees)).number("userCrossRate")
        let spent = try? await PerpAccount.risk(fills: fills, funding: funding, checked: checked)
        try Task.checkCancellation()
        guard Set(positions.map(\.coin)).count == positions.count, rate >= 0, rate <= perpScale / 100,
              perpFresh(time, now()), perpFresh(checked, now()) else { throw PerpError() }
        return try PerpAccount(net: net, user: user, coin: coin, checked: checked, time: time, mark: active.positive("markPx"),
                               equity: desk.object("marginSummary").number("accountValue"), setting: active.setting(),
                               available: active.capacities("availableToTrade"), maxSize: active.capacities("maxTradeSzs"),
                               positions: positions, openOrders: open.count, rate: rate, spent: spent)
    }
}
