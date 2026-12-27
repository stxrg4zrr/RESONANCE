package com.mixtape.mixtape_deck

import android.content.ComponentName
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter <-> PlaybackService. Same role as Tape Eater's PlayerController.kt:
 * a MediaController connected to the service's session. Dart only sends
 * commands and shows state; the player itself lives in the service.
 */
class PlayerBridge(
    private val ctx: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, Player.Listener {

    private val channel = MethodChannel(messenger, "mixtapezz/player")
    private val main = Handler(Looper.getMainLooper())

    private var controller: MediaController? = null
    private var future: ListenableFuture<MediaController>? = null
    private val pending = ArrayList<(MediaController) -> Unit>()

    private var visible = true
    private var disposed = false

    // Tell Dart when a play count changed, so "Most played" updates live.
    private val playsPrefs = ctx.applicationContext.getSharedPreferences(
        PlayCounts.FILE, Context.MODE_PRIVATE
    )
    private val playsListener =
        android.content.SharedPreferences.OnSharedPreferenceChangeListener { _, _ ->
            if (visible) main.post { send("plays", null) }
        }

    private val tick = object : Runnable {
        override fun run() {
            val c = controller
            if (disposed || !visible || c == null || !c.isPlaying) return
            send("pos", mapOf("p" to c.currentPosition, "d" to durationOf(c)))
            main.postDelayed(this, 250)
        }
    }

    init {
        channel.setMethodCallHandler(this)
        playsPrefs.registerOnSharedPreferenceChangeListener(playsListener)
        NativeLog.sink = { line -> main.post { send("log", line) } }
        connect()
    }

    // ------------------------------------------------------------ connection

    private fun connect() {
        if (disposed || future != null) return
        try {
            val token = SessionToken(ctx, ComponentName(ctx, PlaybackService::class.java))
            val f = MediaController.Builder(ctx, token)
                .setListener(object : MediaController.Listener {
                    override fun onDisconnected(controller: MediaController) {
                        NativeLog.add("bridge: controller DISCONNECTED, reconnecting")
                        this@PlayerBridge.controller = null
                        future = null
                        main.postDelayed({ connect() }, 300)
                    }
                })
                .buildAsync()
            future = f
            f.addListener({
                try {
                    val c = f.get()
                    controller = c
                    c.addListener(this)
                    NativeLog.add("bridge: controller connected (items=${c.mediaItemCount})")
                    val todo = ArrayList(pending)
                    pending.clear()
                    todo.forEach { it(c) }
                    pushState()
                    updateTicker()
                } catch (e: Throwable) {
                    NativeLog.add("bridge: controller connect FAILED: $e")
                    future = null
                    main.postDelayed({ connect() }, 1000)
                }
            }, ContextCompat.getMainExecutor(ctx))
        } catch (e: Throwable) {
            NativeLog.add("bridge: connect EXCEPTION: $e")
            future = null
        }
    }

    private fun withController(block: (MediaController) -> Unit) {
        val c = controller
        if (c != null) {
            try {
                block(c)
            } catch (e: Throwable) {
                NativeLog.add("bridge: command EXCEPTION: $e")
            }
        } else {
            pending.add(block)
            connect()
        }
    }

    fun setVisible(v: Boolean) {
        visible = v
        if (v) {
            pushState()
            send("plays", null) // counts may have changed while the screen was off
        }
        updateTicker()
    }

    fun dispose() {
        disposed = true
        main.removeCallbacks(tick)
        NativeLog.sink = null
        channel.setMethodCallHandler(null)
        playsPrefs.unregisterOnSharedPreferenceChangeListener(playsListener)
        try {
            controller?.removeListener(this)
        } catch (_: Throwable) {
        }
        future?.let { MediaController.releaseFuture(it) }
        controller = null
        future = null
    }

    // ----------------------------------------------------------------- state

    private fun durationOf(c: Player): Long {
        val d = c.duration
        return if (d == C.TIME_UNSET || d < 0) -1L else d
    }

    private fun stateName(c: Player): String = when (c.playbackState) {
        Player.STATE_IDLE -> "idle"
        Player.STATE_BUFFERING -> "buffering"
        Player.STATE_READY -> "ready"
        Player.STATE_ENDED -> "ended"
        else -> "?"
    }

    /** What the play / pause button should show. */
    private fun isActive(c: Player): Boolean =
        c.playWhenReady &&
            (c.playbackState == Player.STATE_BUFFERING || c.playbackState == Player.STATE_READY)

    private fun stateMap(c: MediaController, withIds: Boolean): Map<String, Any?> {
        val count = c.mediaItemCount
        val m = HashMap<String, Any?>()
        m["playing"] = isActive(c)
        m["state"] = stateName(c)
        m["count"] = count
        m["index"] = if (count == 0) -1 else c.currentMediaItemIndex
        m["p"] = c.currentPosition
        m["d"] = durationOf(c)
        m["shuffle"] = c.shuffleModeEnabled
        m["repeat"] = c.repeatMode
        if (withIds) m["ids"] = (0 until count).map { c.getMediaItemAt(it).mediaId }
        return m
    }

    private fun pushState() {
        val c = controller ?: return
        send("state", stateMap(c, false))
    }

    private fun updateTicker() {
        main.removeCallbacks(tick)
        val c = controller
        if (!disposed && visible && c != null && c.isPlaying) main.post(tick)
    }

    private fun send(method: String, args: Any?) {
        if (disposed) return
        try {
            channel.invokeMethod(method, args)
        } catch (_: Throwable) {
        }
    }

    override fun onEvents(player: Player, events: Player.Events) {
        pushState()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        updateTicker()
    }

    // -------------------------------------------------------------- commands

    private fun startPlay(c: MediaController) {
        if (c.playbackState == Player.STATE_ENDED) c.seekTo(0, 0L)
        if (c.playbackState == Player.STATE_IDLE && c.mediaItemCount > 0) c.prepare()
        c.play()
    }

    @Suppress("UNCHECKED_CAST")
    private fun parseItems(call: MethodCall): List<MediaItem> {
        val raw = call.argument<List<Map<String, Any?>>>("items") ?: return emptyList()
        return raw.map { m ->
            val md = MediaMetadata.Builder()
                .setTitle(m["title"] as? String)
                .setArtist(m["artist"] as? String)
                .setAlbumTitle(m["album"] as? String)
            (m["art"] as? String)?.let { md.setArtworkUri(Uri.parse(it)) }
            MediaItem.Builder()
                .setMediaId(m["id"] as String)
                .setUri(Uri.parse(m["uri"] as String))
                .setMediaMetadata(md.build())
                .build()
        }
    }

    private fun int(call: MethodCall, key: String, def: Int = 0): Int =
        call.argument<Number>(key)?.toInt() ?: def

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setQueue" -> {
                val items = parseItems(call)
                val start = int(call, "start")
                val shuffle = call.argument<Boolean>("shuffle") ?: false
                withController { c ->
                    NativeLog.add("bridge: setQueue n=${items.size} start=$start shuffle=$shuffle")
                    c.setShuffleModeEnabled(shuffle)
                    c.setMediaItems(items, start, 0L)
                    c.prepare()
                    c.play()
                }
                result.success(null)
            }
            "play" -> {
                withController { startPlay(it) }
                result.success(null)
            }
            "pause" -> {
                withController { it.pause() }
                result.success(null)
            }
            "toggle" -> {
                withController { c -> if (isActive(c)) c.pause() else startPlay(c) }
                result.success(null)
            }
            "stop" -> {
                withController { c ->
                    c.stop()
                    c.clearMediaItems()
                }
                result.success(null)
            }
            "next" -> {
                withController { c -> if (c.hasNextMediaItem()) c.seekToNextMediaItem() }
                result.success(null)
            }
            "previous" -> {
                // Restarts the song after 3 s, otherwise goes to the previous one.
                withController { it.seekToPrevious() }
                result.success(null)
            }
            "seekTo" -> {
                val ms = call.argument<Number>("ms")?.toLong() ?: 0L
                withController { it.seekTo(ms) }
                result.success(null)
            }
            "jumpTo" -> {
                val i = int(call, "index")
                withController { c ->
                    if (i in 0 until c.mediaItemCount) {
                        c.seekTo(i, 0L)
                        startPlay(c)
                    }
                }
                result.success(null)
            }
            "setShuffle" -> {
                val on = call.argument<Boolean>("on") ?: false
                withController { it.setShuffleModeEnabled(on) }
                result.success(null)
            }
            "setRepeat" -> {
                val mode = int(call, "mode")
                withController { it.setRepeatMode(mode) }
                result.success(null)
            }
            "addItems" -> {
                val items = parseItems(call)
                val at = int(call, "at", -1)
                withController { c ->
                    if (at < 0 || at > c.mediaItemCount) c.addMediaItems(items)
                    else c.addMediaItems(at, items)
                }
                result.success(null)
            }
            "removeAt" -> {
                val i = int(call, "index")
                withController { c -> if (i in 0 until c.mediaItemCount) c.removeMediaItem(i) }
                result.success(null)
            }
            "move" -> {
                val from = int(call, "from")
                val to = int(call, "to")
                withController { c ->
                    if (from in 0 until c.mediaItemCount && to in 0 until c.mediaItemCount) {
                        c.moveMediaItem(from, to)
                    }
                }
                result.success(null)
            }
            // Loudness of bass / mids / highs for the Audiomod glow.
            "getLevels" -> {
                result.success(LevelMeter.read())
            }
            "getPlayCounts" -> {
                result.success(PlayCounts.json(ctx))
            }
            "getPlayback" -> {
                // Settings -> Playback settings / Sleep timer live in native prefs
                // (the service reads them too).
                PlaybackPrefs.dropStaleNightcore(ctx)
                val p = PlaybackPrefs.prefs(ctx)
                result.success(
                    mapOf(
                        "mix" to p.getBoolean(PlaybackPrefs.MIX, false),
                        "cf" to p.getBoolean(PlaybackPrefs.CF, false),
                        "cfMs" to p.getInt(PlaybackPrefs.CF_MS, 3000),
                        "mono" to p.getBoolean(PlaybackPrefs.MONO, false),
                        "nightcore" to p.getBoolean(PlaybackPrefs.NIGHTCORE, false),
                        "modSpeed" to p.getInt(PlaybackPrefs.MOD_SPEED, 128),
                        "modPitch" to p.getInt(PlaybackPrefs.MOD_PITCH, 2),
                        "bass" to p.getInt(PlaybackPrefs.BASS, 0),
                        "gain" to p.getInt(PlaybackPrefs.GAIN, 0),
                        "sleepEnd" to p.getLong(PlaybackPrefs.SLEEP_END, 0L),
                        "sleepLast" to p.getBoolean(PlaybackPrefs.SLEEP_LAST, false),
                        "now" to System.currentTimeMillis(),
                    )
                )
            }
            "setPlayback" -> {
                val e = PlaybackPrefs.prefs(ctx).edit()
                call.argument<Boolean>("mix")?.let { e.putBoolean(PlaybackPrefs.MIX, it) }
                call.argument<Boolean>("cf")?.let { e.putBoolean(PlaybackPrefs.CF, it) }
                call.argument<Number>("cfMs")?.let { e.putInt(PlaybackPrefs.CF_MS, it.toInt()) }
                call.argument<Boolean>("mono")?.let { e.putBoolean(PlaybackPrefs.MONO, it) }
                // Audiomod speed / pitch go in before the on/off flag.
                call.argument<Number>("modSpeed")?.let {
                    e.putInt(PlaybackPrefs.MOD_SPEED, it.toInt().coerceIn(50, 200))
                }
                call.argument<Number>("modPitch")?.let {
                    e.putInt(PlaybackPrefs.MOD_PITCH, it.toInt().coerceIn(-12, 12))
                }
                call.argument<Boolean>("nightcore")?.let {
                    e.putBoolean(PlaybackPrefs.NIGHTCORE, it)
                    // remember which app process switched it on (reset when that process is gone)
                    if (it) e.putInt(PlaybackPrefs.NIGHTCORE_PID, android.os.Process.myPid())
                    else e.remove(PlaybackPrefs.NIGHTCORE_PID)
                }
                call.argument<Number>("bass")?.let { e.putInt(PlaybackPrefs.BASS, it.toInt().coerceIn(0, 100)) }
                call.argument<Number>("gain")?.let { e.putInt(PlaybackPrefs.GAIN, it.toInt().coerceIn(0, 9)) }
                call.argument<Boolean>("sleepLast")?.let { e.putBoolean(PlaybackPrefs.SLEEP_LAST, it) }
                // Sleep timer: minutes from now (0 = turn off). Written last so the
                // "finish the song" flag is already in place when the timer is armed.
                call.argument<Number>("sleepMinutes")?.let {
                    val min = it.toLong()
                    e.putLong(
                        PlaybackPrefs.SLEEP_END,
                        if (min <= 0L) 0L else System.currentTimeMillis() + min * 60_000L
                    )
                }
                e.apply()
                result.success(null)
            }
            "getState" -> {
                withController { c -> result.success(stateMap(c, true)) }
            }
            else -> result.notImplemented()
        }
    }
}
