package com.swapper.android

import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import kotlinx.serialization.json.*
import java.time.Instant

// A paper entry fixes the virtual cost and exact quantity. Never persist a live quote.
internal data class RadarPosition(
    val mint: String, val program: String, val symbol: String, val units: String,
    val decimals: Int, val size: Int, val opened: Instant
) {
    val valid get() = Radar.mint(mint) && program in Radar.programs && symbol.intelLabel(18) == symbol &&
        decimals in 0..18 && size in Radar.sizes && Radar.validUnits(units) && opened.epochSecond in 1..253_402_300_799L

    companion object {
        const val KEY = Radar.KEY + ".paper"

        fun entry(token: RadarToken, preview: RadarExit, now: Instant = Instant.now()): RadarPosition? {
            if (token.flagged || token.stale(now) || token.id != preview.mint || now < preview.checked ||
                now >= preview.expires || preview.expires > preview.checked.plusSeconds(30)) return null
            return RadarPosition(token.id, token.program, token.symbol, preview.units, token.decimals, preview.size, now)
                .takeIf { it.valid }
        }

        private fun valid(entries: List<RadarPosition>) =
            Radar.valid(entries.map { it.mint }) && entries.all { it.valid }

        fun saved(raw: String?): List<RadarPosition>? {
            if (raw == null) return emptyList()
            if (raw.length > 16_384) return null
            return runCatching {
                Json.parseToJsonElement(raw).jsonArray.map {
                    val row = it.jsonObject
                    RadarPosition(row.text("mint"), row.text("program"), row.text("symbol"), row.text("units"),
                        row.int("decimals"), row.int("size"), Instant.parse(row.text("opened")))
                }.takeIf(::valid)
            }.getOrNull()
        }

        fun encode(entries: List<RadarPosition>): String {
            require(valid(entries))
            return buildJsonArray {
                for (entry in entries) addJsonObject {
                    put("mint", entry.mint)
                    put("program", entry.program)
                    put("symbol", entry.symbol)
                    put("units", entry.units)
                    put("decimals", entry.decimals)
                    put("size", entry.size)
                    put("opened", entry.opened.toString())
                }
            }.toString()
        }
    }
}

internal class RadarPaperBook(private val storage: SharedPreferences) {
    private fun read() = runCatching { RadarPosition.saved(storage.getString(RadarPosition.KEY, null)) }.getOrNull()
    var entries by mutableStateOf(read())
        private set
    var error by mutableStateOf("")
        private set

    fun track(token: RadarToken, preview: RadarExit) {
        val entry = RadarPosition.entry(token, preview)
        val current = entries
        if (entry == null || current == null) {
            error = "Check the round trip again before recording."
            return
        }
        save(listOf(entry) + current)
    }

    fun remove(entry: RadarPosition) {
        entries?.let { save(it - entry) }
    }

    fun resetUnreadable() {
        if (entries == null) save(emptyList())
    }

    private fun save(next: List<RadarPosition>) {
        if (read() != entries || !Radar.valid(next.map { it.mint })) {
            error = "Paper positions changed. Reopen Radar to try again."
            return
        }
        storage.edit { putString(RadarPosition.KEY, RadarPosition.encode(next)) }
        entries = read()
        error = if (entries == next) "" else "Could not save. Check device storage."
    }
}
