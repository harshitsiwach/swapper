package com.swapper.android

import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant

internal sealed interface SwappyQuestion {
    data object Portfolio : SwappyQuestion
    data object Stablecoins : SwappyQuestion
    data object LargestNetwork : SwappyQuestion
    data class Balance(val ticker: String) : SwappyQuestion
    data object Explain : SwappyQuestion
    data object Fees : SwappyQuestion
    data object LastOrder : SwappyQuestion

    fun matches(asset: Asset) = when (this) {
        Portfolio, LargestNetwork -> true
        Stablecoins -> asset.ticker in setOf("USDC", "USDT")
        is Balance -> ticker == asset.ticker
        Explain, Fees, LastOrder -> false
    }

    companion object {
        fun parse(input: String): SwappyQuestion? {
            if (input.length > 180) return null
            val text = input.lowercase().replace("what's", "what is").replace("stable coins", "stablecoins")
                .trim().trimEnd('.', '?', '!').replace(Regex("\\s+"), " ")
            return when (text) {
                "portfolio", "my portfolio", "my balances", "show my portfolio", "show my balances",
                "what is my portfolio worth", "how much is my portfolio worth", "what do i own",
                "what is my balance", "show my holdings" -> Portfolio
                "stablecoins", "my stablecoins", "show my stablecoins", "show me all my stablecoins",
                "how much do i have in stablecoins", "which stablecoins do i own" -> Stablecoins
                "largest network", "top network", "which network holds most of my assets",
                "which network has the most value", "what is my largest network" -> LargestNetwork
                "explain quote", "explain this quote", "explain my quote", "explain this swap", "explain this transaction",
                "explain this route", "explain my swap", "what will i receive", "how does this swap work" -> Explain
                "fees", "explain fees", "explain the fees", "explain my fees", "what are the fees",
                "what fees will i pay", "how much are the fees", "what is included" -> Fees
                "where is my swap", "where is my deposit", "track my swap", "order status", "my last order",
                "explain my last swap", "where is my refund", "why is my swap stuck" -> LastOrder
                else -> {
                    val token = Regex("how much ([a-z]+) do i (?:have|own)").matchEntire(text)?.groupValues?.get(1)
                        ?: Regex("(?:(?:what is my|show my|my) )?([a-z]+) balance").matchEntire(text)?.groupValues?.get(1)
                        ?: return null
                    val aliases = mapOf("ether" to "eth", "ethereum" to "eth", "solana" to "sol", "bitcoin" to "btc")
                    val symbol = (aliases[token] ?: token).uppercase()
                    if (Asset.entries.any { it.ticker == symbol }) Balance(symbol) else null
                }
            }
        }
    }
}

internal data class SwappyAnswer(val title: String, val lines: List<String>, val note: String) {
    companion object {
        val noWallet = SwappyAnswer("No matching wallet", emptyList(),
            "Connect an EVM or Solana wallet on a supported network. Bitcoin deposits use an external wallet.")

        fun lastOrder(record: TrackedOrder?, now: Instant): SwappyAnswer {
            if (record == null) return SwappyAnswer("No saved orders", emptyList(),
                "Quotes and paper trades aren't orders. Open Orders to recover a swap by ID or deposit transaction.")
            val (status, guidance) = record.progress(now)
            return SwappyAnswer(status, listOf(
                "${record.from.ticker} on ${record.from.network} to ${record.to.ticker} on ${record.to.network}.",
                guidance
            ), "Last saved status for the newest order. Open Orders to check with Rift or contact support.")
        }
        fun quote(quote: Quote?, fees: Boolean, now: Instant): SwappyAnswer {
            if (quote == null || quote.expires <= now) return SwappyAnswer("No current quote", emptyList(),
                "Refresh the estimate on the swap screen and ask again.")
            val (from, to) = quote.pair
            val gas = FeeChain.entries.single { it.token.network == from.network }.token.ticker
            val lines = buildList {
                add("For ${quote.amount} ${from.ticker} on ${from.network}, Rift estimates ${quote.output} ${to.ticker} on ${to.network}.")
                if (!fees && quote.hops.isNotEmpty()) add("Route: " + quote.hops.joinToString(" → ") { it.venue })
                add("The estimate already includes ${quote.cost} ${to.ticker} for Rift execution.")
                add("A deposit would also need a separate ${from.network} network fee in $gas. Your wallet shows the final fee.")
            }
            return SwappyAnswer(if (fees) "Fees explained" else "Your route", lines,
                "This is an estimate, not a payment. Prices can change at execution. Review the addresses before you create an order.")
        }

        private fun dollars(amount: BigDecimal) =
            if (amount.signum() > 0 && amount < BigDecimal("0.01")) "<$0.01"
            else "$" + amount.setScale(2, RoundingMode.HALF_UP).toPlainString()

        fun portfolio(question: SwappyQuestion, rows: List<Holding>, rates: Map<String, BigDecimal>): SwappyAnswer {
            val selected = rows.filter { question.matches(it.asset) }
            if (selected.isEmpty()) return noWallet
            val networks = mutableMapOf<String, BigDecimal>()
            var partial = false
            val lines = selected.map { (asset, amount) ->
                val rate = rates[asset.ticker]?.takeIf { it.signum() > 0 }
                // Coinbase quotes token units per dollar, not dollars per token.
                val value = if (amount?.signum() == 0) BigDecimal.ZERO
                    else if (rate != null) amount?.divide(rate, 18, RoundingMode.HALF_UP) else null
                if (value == null) partial = true
                else networks[asset.network] = (networks[asset.network] ?: BigDecimal.ZERO) + value
                val label = "${asset.ticker} on ${asset.network}"
                if (amount == null) "$label · Unavailable"
                else "${amount.toPlainString()} $label · ${value?.let(::dollars) ?: "No USD price"}"
            }
            val note = "Supported assets across approved accounts only. USD values are Coinbase estimates."
            if (partial) return SwappyAnswer("Incomplete balance check", lines,
                "Missing balances or prices. No total or ranking shown. $note")
            val total = networks.values.fold(BigDecimal.ZERO, BigDecimal::add)
            if (question == SwappyQuestion.LargestNetwork && total.signum() > 0) {
                val sorted = networks.entries.sortedByDescending { it.value }
                val tied = sorted.size > 1 && sorted[0].value.compareTo(sorted[1].value) == 0
                return SwappyAnswer(if (tied) "Joint highest value" else "Highest value: ${sorted.first().key}",
                    sorted.map { "${it.key} · ${dollars(it.value)}" }, note)
            }
            return SwappyAnswer("Estimated value: ${dollars(total)}", lines, note)
        }
    }
}
