package com.mixtape.mixtape_deck

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * How many times each song was played ("Most played" playlist). Counted inside
 * the playback service, so it also works with the screen off or the app closed.
 * Stored as one JSON object: { trackId: [count, lastPlayedEpochMs] }.
 */
object PlayCounts {
    const val FILE = "mixtapezz_plays"
    private const val KEY = "counts"

    @Synchronized
    fun add(ctx: Context, trackId: String) {
        val p = ctx.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        val o = try {
            JSONObject(p.getString(KEY, "{}") ?: "{}")
        } catch (_: Throwable) {
            JSONObject()
        }
        val n = (o.optJSONArray(trackId)?.optInt(0, 0) ?: 0) + 1
        o.put(trackId, JSONArray().put(n).put(System.currentTimeMillis()))
        p.edit().putString(KEY, o.toString()).apply()
    }

    @Synchronized
    fun json(ctx: Context): String =
        ctx.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .getString(KEY, "{}") ?: "{}"
}
