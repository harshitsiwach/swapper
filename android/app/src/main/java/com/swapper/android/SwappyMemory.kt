package com.swapper.android

import android.content.Context
import androidx.core.content.edit
import org.json.JSONArray
import org.json.JSONObject

// Missing or unreadable preferences mean off. Only registered markets,
// a briefing style and distinct lesson IDs belong in this record.
internal data class SwappyMemory(
    val favorites: List<Asset> = PulseQuery.supported.take(3),
    val guided: Boolean = true,
    val learned: Set<TradeLesson> = emptySet()
) {
    val valid get() = favorites.isNotEmpty() && favorites.distinct() == favorites && favorites.all { it in PulseQuery.supported }
    val next get() = TradeLesson.entries.firstOrNull { it !in learned }
    fun completed(lesson: TradeLesson) = copy(learned = learned + lesson)

    fun encode(): String {
        require(valid)
        return JSONObject().put("favorites", JSONArray(favorites.map { it.id })).put("guided", guided)
            .put("learned", JSONArray(learned.map { it.name })).toString()
    }

    companion object {
        private const val KEY = "swappy.preferences.v1"

        fun restore(raw: String?): SwappyMemory? = runCatching {
            require(raw != null && raw.length < 2048)
            val obj = JSONObject(raw)
            val ids = obj.getJSONArray("favorites")
            val lessons = obj.getJSONArray("learned")
            val picks = (0 until ids.length()).map { i -> PulseQuery.supported.single { it.id == ids.get(i) } }
            val progress = (0 until lessons.length()).map { TradeLesson.valueOf(lessons.get(it) as String) }.toSet()
            SwappyMemory(picks, obj.get("guided") as Boolean, progress).takeIf { it.valid }
        }.getOrNull()

        fun read(context: Context) = restore(context.getSharedPreferences(KEY, 0).getString(KEY, null))

        fun save(context: Context, value: SwappyMemory?) {
            context.getSharedPreferences(KEY, 0).edit {
                if (value == null) remove(KEY) else putString(KEY, value.encode())
            }
        }
    }
}
