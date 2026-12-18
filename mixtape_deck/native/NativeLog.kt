package com.mixtape.mixtape_deck

import android.content.Context
import android.util.Log
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Log for the native side (service, media session, bridge). Written to
 * files/media_native.log AND forwarded live to the Dart log (Settings ->
 * Playback log) while the app UI is attached, so one log shows both sides.
 */
object NativeLog {
    @Volatile
    var sink: ((String) -> Unit)? = null

    private var file: File? = null
    private val fmt = SimpleDateFormat("HH:mm:ss.SSS", Locale.US)

    @Synchronized
    fun init(ctx: Context) {
        if (file != null) return
        try {
            val f = File(ctx.filesDir, "media_native.log")
            if (f.exists() && f.length() > 400_000) f.delete()
            file = f
        } catch (_: Throwable) {
        }
    }

    @Synchronized
    fun add(msg: String) {
        val line = "${fmt.format(Date())} $msg"
        try {
            Log.d("MixtapeNative", line)
        } catch (_: Throwable) {
        }
        try {
            file?.appendText(line + "\n")
        } catch (_: Throwable) {
        }
        try {
            sink?.invoke(line)
        } catch (_: Throwable) {
        }
    }
}
