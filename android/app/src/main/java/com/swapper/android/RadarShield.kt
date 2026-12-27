package com.swapper.android

import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.serialization.json.*
import java.time.Instant

internal data class RadarShield(
    val slot: Long, val at: Instant, val matches: Boolean, val mintControl: String, val freezeControl: String,
    val supply: String, val program: String, val decimals: Int, val metadata: String?, val extensions: List<String>
) {
    fun stale(now: Instant) = at > now || at <= now.minusSeconds(300)
    fun conflict(token: RadarToken) = matches && (
        token.mintControl != "Unknown" && token.mintControl != mintControl ||
        token.freezeControl != "Unknown" && token.freezeControl != freezeControl)

    val blocked: String? get() = when {
        !matches -> "The token program or decimals differ from Jupiter. Refresh the token."
        "nonTransferable" in extensions -> notes.getValue("nonTransferable")
        else -> null
    }

    companion object {
        val notes = mapOf(
            "nonTransferable" to "This mint does not allow transfers.",
            "transferFeeConfig" to "Transfer fees may reduce the amount received.",
            "transferHook" to "A transfer hook can apply extra rules or block a transfer.",
            "permanentDelegate" to "A permanent delegate may move or burn tokens.",
            "defaultAccountState" to "New token accounts may start frozen.",
            "pausableConfig" to "Transfers can be paused.",
            "unreviewed" to "Some token extensions were not assessed."
        )

        // Only an explicit JSON null proves the absence of an authority. Missing fields fail the check.
        private fun control(key: JsonElement): String {
            if (key == JsonNull) return "Disabled"
            require(Radar.mint(key.strictText()))
            return "Active"
        }

        suspend fun check(token: RadarToken, now: () -> Instant, read: suspend (String) -> String): RadarShield {
            require(Radar.mint(token.id) && !token.stale(now()))
            suspend fun rpc(method: String, params: JsonArray): JsonElement {
                currentCoroutineContext().ensureActive()
                val body = buildJsonObject {
                    put("jsonrpc", "2.0")
                    put("method", method)
                    put("id", method)
                    put("params", params)
                }
                val reply = Json.parseToJsonElement(read(body.toString())).jsonObject
                currentCoroutineContext().ensureActive()
                require(reply.text("jsonrpc") == "2.0" && reply.text("id") == method && "error" !in reply)
                return reply.getValue("result")
            }
            val account = rpc("getAccountInfo", buildJsonArray {
                add(token.id)
                addJsonObject { put("commitment", "finalized"); put("encoding", "jsonParsed") }
            }).jsonObject
            val slot = account.obj("context").long("slot")
            val value = account.obj("value")
            val program = value.text("owner")
            val data = value.obj("data")
            val space = data.int("space")
            val parsed = data.obj("parsed")
            val info = parsed.obj("info")
            val decimals = info.int("decimals")
            val supply = info.text("supply")
            require(slot in 1..9_007_199_254_740_991L && value["executable"] == JsonPrimitive(false))
            require(data.text("program") == Radar.programs[program] && parsed.text("type") == "mint")
            require(info["isInitialized"] == JsonPrimitive(true) && decimals in 0..18)
            require(supply.length in 1..20 && supply.toULongOrNull()?.toString() == supply)
            require(space == value.int("space") && (space == 82 || data.text("program") == "spl-token-2022" && space >= 166))
            val entries = if (space == 82 && "extensions" !in info) emptyList() else info.array("extensions")
            require(entries.size <= 64 && entries.isEmpty() == (space == 82))
            val names = entries.map {
                val name = it.jsonObject.text("extension")
                require(name.isNotBlank())
                name
            }
            require(names.toSet().size == names.size)
            val metadata = when {
                "tokenMetadata" in names -> "Metadata on mint"
                "metadataPointer" in names -> "Metadata pointer present"
                else -> null
            }
            val tags = names.filterNot { it == "tokenMetadata" || it == "metadataPointer" }
                .map { if (it in notes) it else "unreviewed" }.distinct()
            val mint = control(info.getValue("mintAuthority"))
            val freeze = control(info.getValue("freezeAuthority"))
            val time = rpc("getBlockTime", buildJsonArray { add(slot) }).jsonPrimitive
            require(!time.isString)
            val snapshot = RadarShield(slot, Instant.ofEpochSecond(time.long),
                program == token.program && decimals == token.decimals, mint, freeze,
                supply.toBigDecimal().movePointLeft(decimals).wire(),
                if (Radar.programs[program] == "spl-token") "SPL Token" else "Token-2022", decimals, metadata, tags)
            val checked = now()
            require(!token.stale(checked) && !snapshot.stale(checked))
            return snapshot
        }
    }
}
