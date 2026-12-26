package com.mixtape.mixtape_deck

import android.content.Context
import android.content.SharedPreferences

/**
 * Playback settings shared by the Flutter bridge (writes) and the playback
 * service (reads + listens). They live in native SharedPreferences, so the
 * service already knows them when it starts without the app screen (Bluetooth
 * button, media card).
 */
object PlaybackPrefs {
    const val FILE = "mixtapezz_playback"

    const val MIX = "mix"               // Boolean: play together with other apps
    const val CF = "cf"                 // Boolean: crossfade on
    const val CF_MS = "cf_ms"           // Int: crossfade length in ms
    const val MONO = "mono"             // Boolean: mono audio
    const val NIGHTCORE = "nightcore"   // Boolean: Nightcore play mode (128% speed, pitch +2)
    const val NIGHTCORE_PID = "nightcore_pid" // Int: process that switched Nightcore on
    // Audiomod: the speed / pitch used while the mod is on (the NIGHTCORE flag
    // above is the on/off switch for the whole mod, Nightcore is just 128 / +2).
    const val MOD_SPEED = "mod_speed"   // Int: play speed in percent (50..200)
    const val MOD_PITCH = "mod_pitch"   // Int: pitch in semitones (-12..12)
    const val BASS = "bass"             // Int: bass boost 0..100 (%)
    const val GAIN = "gain"             // Int: volume boost 0..9 (dB)
    const val SLEEP_END = "sleep_end"   // Long: epoch ms when the sleep timer fires, 0 = off
    const val SLEEP_LAST = "sleep_last" // Boolean: let the current song finish first

    /** Read by the audio processor on the audio thread. */
    @Volatile
    var mono: Boolean = false

    /** Bass boost 0..100, read by [BassBoostProcessor] on the audio thread. */
    @Volatile
    var bass: Int = 0

    fun prefs(ctx: Context): SharedPreferences =
        ctx.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    /** Nightcore only lives as long as the app does: switch it off for good. */
    fun resetNightcore(ctx: Context) {
        val p = prefs(ctx)
        if (p.getBoolean(NIGHTCORE, false)) {
            p.edit().putBoolean(NIGHTCORE, false).remove(NIGHTCORE_PID).apply()
        }
    }

    /**
     * If Nightcore was switched on by an earlier process (the app was swiped
     * away and killed since), it is switched off before anybody reads it.
     */
    fun dropStaleNightcore(ctx: Context) {
        val p = prefs(ctx)
        if (p.getBoolean(NIGHTCORE, false) &&
            p.getInt(NIGHTCORE_PID, -1) != android.os.Process.myPid()
        ) {
            resetNightcore(ctx)
        }
    }
}
