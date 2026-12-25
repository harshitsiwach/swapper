package com.swapper.android

import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.json.*
import java.math.BigDecimal
import java.math.RoundingMode

internal val walletPerps = listOf("BTC", "ETH", "SOL")
internal val perpRiskLimit = 100.toBigDecimal()
private const val dayMillis = 86_400_000L

internal data class PerpSetting(val type: String, val leverage: Int) {
    init { require(type in listOf("cross", "isolated") && leverage in 1..100) }
    val label get() = "${leverage}x $type"
}

private fun JsonObject.setting() = obj("leverage").run { PerpSetting(text("type"), int("value")) }
private fun JsonObject.capacities(name: String) = array(name).map {
    it.strictText().perpAmount().also { n -> require(n.signum() >= 0) }
}.also { require(it.size == 2) }

internal data class WalletPosition(
    val coin: String, val side: PerpSide, val size: BigDecimal, val entry: BigDecimal, val setting: PerpSetting,
    val margin: BigDecimal, val pnl: BigDecimal, val funding: BigDecimal, val liquidation: BigDecimal?
)

// A truncated or unsupported history blocks entries, not reducing a position.
internal fun adverseRisk(fills: JsonArray, funding: JsonArray, now: Long): BigDecimal? = runCatching {
    var cost = BigDecimal.ZERO
    for (list in listOf(fills, funding)) {
        require(list.size < 500 && list.all { it.jsonObject.long("time") in (now - dayMillis)..now })
    }
    for (fill in fills) {
        val item = fill.jsonObject
        require(item.text("feeToken") == "USDC")
        cost += item.num("fee").max(BigDecimal.ZERO) - item.num("closedPnl").min(BigDecimal.ZERO)
    }
    for (payment in funding) {
        val item = payment.jsonObject.obj("delta")
        require(item.text("type") == "funding")
        cost -= item.num("usdc").min(BigDecimal.ZERO)
    }
    cost
}.getOrNull()

internal data class PerpAccount(
    val net: PerpNet, val user: String, val coin: String, val checked: Long, val time: Long, val mark: BigDecimal,
    val equity: BigDecimal, val setting: PerpSetting, val available: List<BigDecimal>, val maxSize: List<BigDecimal>,
    val positions: List<WalletPosition>, val openOrders: Int, val rate: BigDecimal, val spent: BigDecimal?
) {
    val position get() = positions.singleOrNull { it.coin == coin }
    fun checkMarket(s: PerpSnapshot, now: Long) {
        s.depth.check(s.row, now)
        perpCheck(s.row.net == net && coin == s.row.coin && coin in walletPerps && freshPerp(checked, now) &&
            freshPerp(time, now) && (mark - s.row.mark).abs() <= s.row.mark * BigDecimal("0.005"),
            "Account or price changed. Refresh and review again.")
    }
    fun checkEntry(row: PerpMarket, leverage: Int) {
        perpCheck(leverage in 1..3 && leverage <= row.max, "Choose 1x to 3x isolated leverage.")
        perpCheck(positions.isEmpty() && openOrders == 0, "Close positions and cancel open orders on Hyperliquid first.")
        perpCheck(equity.signum() > 0, "Use an already-funded account. Swapper does not move collateral.")
        perpCheck(spent != null && spent < perpRiskLimit, "The 24h loss allowance is spent or cannot be verified.")
    }
    fun checkOrder(q: PerpQuote) {
        perpCheck(q.row.net == net && coin == q.row.coin && rate == q.rate, "Market or fees changed. Review again.")
        perpCheck(setting == PerpSetting("isolated", q.leverage), "Review isolated leverage separately first.")
        if (q.closing) {
            val p = position
            perpCheck(p?.side == q.side && p.size == q.size && p.setting == setting, "Position changed. Review a fresh close.")
            return
        }
        checkEntry(q.row, q.leverage)
        val index = if (q.buy) 0 else 1
        val ceiling = q.row.limit(true)
        val value = (q.size * if (q.buy) maxOf(q.limit, ceiling) else ceiling).up()
        val reserve = value.divide(q.leverage.toBigDecimal(), 18, RoundingMode.CEILING) + (value * rate).up()
        perpCheck(maxOf(value, q.notional) <= 250.toBigDecimal(), "Position cap is $250 including price buffer.")
        perpCheck(q.size <= maxSize[index] && reserve <= minOf(equity, available[index]), "Not enough capacity for margin and fees.")
        perpCheck(requireNotNull(spent) + reserve <= perpRiskLimit, "Lower margin to fit the $100 rolling loss allowance.")
    }
}

internal suspend fun PerpFeed.account(net: PerpNet, user: String, coin: String, now: () -> Long) = coroutineScope {
    require(AddressQR.evm(user) && coin in walletPerps)
    val checked = now()
    fun read(type: String) = async {
        info(net, perpRequest(type) {
            put("user", user)
            if (type == "activeAssetData") put("coin", coin)
            if (type == "userFillsByTime" || type == "userFunding") {
                put("startTime", checked - dayMillis); put("endTime", checked)
            }
        })
    }
    val role = read("userRole")
    val mode = read("userAbstraction")
    val state = read("clearinghouseState")
    val active = read("activeAssetData")
    val orders = read("openOrders")
    val fees = read("userFees")
    val fills = read("userFillsByTime")
    val funding = read("userFunding")
    val kind = role.await().jsonObject.text("role")
    perpCheck(kind != "missing", "No Hyperliquid ${net.name.lowercase()} account for this address.")
    perpCheck(kind == "user" && mode.await().strictText() in listOf("disabled", "default"),
        "Use an individual Standard account, not an agent, subaccount, unified or portfolio margin.")
    val desk = state.await().jsonObject
    val asset = active.await().jsonObject
    perpCheck(asset.text("user").lowercase() == user && asset.text("coin") == coin && freshPerp(desk.long("time"), now()))
    val positions = desk.array("assetPositions").map {
        require(it.jsonObject.text("type") == "oneWay")
        it.jsonObject.obj("position").run {
            val size = num("szi")
            require(size.signum() != 0 && text("coin").matches(perpName))
            WalletPosition(text("coin"), if (size.signum() > 0) PerpSide.Long else PerpSide.Short, size.abs(),
                positive("entryPx"), setting(), num("marginUsed"), num("unrealizedPnl"), -obj("cumFunding").num("sinceOpen"),
                if (get("liquidationPx") == JsonNull) null else positive("liquidationPx"))
        }
    }
    val rate = fees.await().jsonObject.num("userCrossRate")
    require(rate.signum() >= 0 && rate <= BigDecimal("0.01") && positions.distinctBy { it.coin }.size == positions.size)
    PerpAccount(net, user, coin, checked, desk.long("time"), asset.positive("markPx"), desk.obj("marginSummary").num("accountValue"),
        asset.setting(), asset.capacities("availableToTrade"), asset.capacities("maxTradeSzs"), positions,
        orders.await().jsonArray.size, rate, adverseRisk(fills.await().jsonArray, funding.await().jsonArray, checked))
}
