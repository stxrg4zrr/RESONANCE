package com.mixtape.mixtape_deck

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.media.audiofx.LoudnessEnhancer
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionResult
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

/**
 * Foreground media service (same design as Tape Eater's PlaybackService).
 * It owns the ExoPlayer AND the MediaSession, so the system media card, the
 * lock screen, the notification and Bluetooth buttons talk to the player
 * directly, inside this service. Nothing has to travel through Dart, so a
 * press on the card can no longer be "lost".
 */
@androidx.annotation.OptIn(UnstableApi::class)
class PlaybackService : MediaSessionService() {

    private var mediaSession: MediaSession? = null
    private lateinit var player: ExoPlayer
    private lateinit var prefs: SharedPreferences
    private val handler = Handler(Looper.getMainLooper())

    private val musicAttrs = AudioAttributes.Builder()
        .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
        .setUsage(C.USAGE_MEDIA)
        .build()

    // ---- settings (see PlaybackPrefs) ----
    private var crossfadeOn = false
    private var crossfadeMs = 3000L

    // ---- crossfade: a short-lived second player plays the tail of the old song ----
    private var ghost: ExoPlayer? = null
    private var ghostForId: String? = null
    private var fading = false
    private var fadeToId: String? = null
    private var fadeLen = 0L
    private var lastFadePos = 0L

    // ---- play counter ("Most played"): a song counts as soon as it starts playing ----
    private var countedId: String? = null
    private var countedDone = false
    private var countLastPos = 0L
    private val countRunnable = object : Runnable {
        override fun run() {
            try {
                countTick()
            } catch (e: Throwable) {
                NativeLog.add("play count EXCEPTION: $e")
            }
            if (player.isPlaying) handler.postDelayed(this, 1000)
        }
    }

    private fun startCounting() {
        handler.removeCallbacks(countRunnable)
        if (player.isPlaying) handler.post(countRunnable)
    }

    private fun countTick() {
        val id = player.currentMediaItem?.mediaId ?: return
        val pos = player.currentPosition
        if (id != countedId) {
            countedId = id
            countedDone = false
        } else if (countedDone && pos < 5000L && countLastPos > 10000L) {
            countedDone = false // the same song started over (repeat one / seek to 0)
        }
        countLastPos = pos
        if (!countedDone) {
            // A play counts the moment the song starts, so "Most played"
            // reorders right when you press a song (no waiting).
            if (player.isPlaying) {
                countedDone = true
                PlayCounts.add(this, id)
            }
        }
    }

    // ---- Audiomod sound boost: bass boost (own processor) + volume boost (system effect) ----
    private var loudness: LoudnessEnhancer? = null

    private fun releaseEffects() {
        try { loudness?.release() } catch (_: Throwable) {}
        loudness = null
    }

    private var fxSession = C.AUDIO_SESSION_ID_UNSET

    /** The effects live on the player's audio session; rebuilt whenever it changes. */
    private fun rebuildEffects(session: Int) {
        fxSession = session
        releaseEffects()
        applyFx()
    }

    private fun applyFx() {
        PlaybackPrefs.bass = prefs.getInt(PlaybackPrefs.BASS, 0).coerceIn(0, 100)
        val gain = prefs.getInt(PlaybackPrefs.GAIN, 0).coerceIn(0, 9)
        if (gain == 0) {
            if (loudness != null) releaseEffects()
            return
        }
        if (fxSession == C.AUDIO_SESSION_ID_UNSET) return
        try {
            if (gain > 0 && loudness == null) loudness = LoudnessEnhancer(fxSession)
        } catch (e: Throwable) {
            NativeLog.add("volume boost unavailable: $e")
        }
        try {
            loudness?.let {
                it.setTargetGain(gain * 100) // millibels
                it.setEnabled(gain > 0)
            }
        } catch (e: Throwable) {
            NativeLog.add("volume boost EXCEPTION: $e")
        }
    }

    // ---- speed / pitch changes: at most 4 per second, always the latest values ----
    private var lastModAt = 0L
    private var modPending = false
    private val modRunnable = Runnable {
        modPending = false
        lastModAt = SystemClock.uptimeMillis()
        applyModParams()
    }

    private fun applyModParams() {
        val nc = prefs.getBoolean(PlaybackPrefs.NIGHTCORE, false)
        val params = if (nc) modParams(
            prefs.getInt(PlaybackPrefs.MOD_SPEED, 128),
            prefs.getInt(PlaybackPrefs.MOD_PITCH, 2)
        ) else PlaybackParameters.DEFAULT
        if (player.playbackParameters != params) player.playbackParameters = params
        ghost?.playbackParameters = player.playbackParameters
    }

    /** Dragging a slider sent many changes a second and could stall the audio. */
    private fun scheduleModParams() {
        if (modPending) return
        modPending = true
        val wait = (lastModAt + 250L - SystemClock.uptimeMillis()).coerceAtLeast(0L)
        handler.postDelayed(modRunnable, wait)
    }

    // ---- watchdog: if the song should be playing but the position is frozen, kick it ----
    private var wdPos = -1L
    private var wdSame = 0
    private var wdStage = 0
    private val watchdog = object : Runnable {
        override fun run() {
            try {
                checkStall()
            } catch (e: Throwable) {
                NativeLog.add("watchdog EXCEPTION: $e")
            }
            handler.postDelayed(this, 1500L)
        }
    }

    private fun checkStall() {
        val p = player
        val st = p.playbackState
        val should = p.playWhenReady && st != Player.STATE_IDLE && st != Player.STATE_ENDED &&
            p.playbackSuppressionReason == Player.PLAYBACK_SUPPRESSION_REASON_NONE
        if (!should) {
            wdSame = 0
            return
        }
        val pos = p.currentPosition
        if (pos != wdPos) {
            wdPos = pos; wdSame = 0; wdStage = 0
            return
        }
        wdSame++
        if (wdSame < 3) return // ~4.5 s without moving
        wdSame = 0
        NativeLog.add("STALL detected stage=$wdStage (${snapshot(p)})")
        when (wdStage) {
            0 -> p.seekTo(pos)
            else -> rebuildPlayer()
        }
        wdStage++
    }

    // ---- sleep timer ----
    private var sleepPendingEnd = false
    private var selfClearing = false
    private val sleepRunnable = Runnable { onSleepFired() }

    private val prefListener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        applyPrefs(key)
    }

    /** Every ExoPlayer here (main + crossfade tail) gets the mono processor in its audio chain. */
    private companion object {
        // Audiomod: speed in percent, pitch in semitones (Nightcore = 128 / +2).
        // Audiomack pitch +2 = 2 semitones (one whole tone) = x1.122, and nothing
        // more: the speed is stretched without changing the pitch.
        fun modParams(speedPct: Int, semitones: Int): PlaybackParameters =
            PlaybackParameters(
                speedPct.coerceIn(50, 200) / 100f,
                Math.pow(2.0, semitones.coerceIn(-12, 12) / 12.0).toFloat()
            )
    }

    private fun renderersFactory(): DefaultRenderersFactory =
        object : DefaultRenderersFactory(this) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean
            ): AudioSink? =
                DefaultAudioSink.Builder(context.also {
                    PlaybackPrefs.bass = prefs.getInt(PlaybackPrefs.BASS, 0).coerceIn(0, 100)
                })
                    .setEnableFloatOutput(enableFloatOutput)
                    .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                    .setAudioProcessors(arrayOf<AudioProcessor>(MonoAudioProcessor(), BassBoostProcessor(), LevelAudioProcessor()))
                    .build()
        }

    /** false = like Tape Eater: swiping the app away keeps music that is playing. */
    private val stopWhenSwipedAway = false

    private fun cmdName(c: Int): String = when (c) {
        Player.COMMAND_PLAY_PAUSE -> "PLAY_PAUSE"
        Player.COMMAND_PREPARE -> "PREPARE"
        Player.COMMAND_STOP -> "STOP"
        Player.COMMAND_SEEK_TO_NEXT -> "SEEK_TO_NEXT"
        Player.COMMAND_SEEK_TO_PREVIOUS -> "SEEK_TO_PREVIOUS"
        Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> "SEEK_TO_NEXT_MEDIA_ITEM"
        Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> "SEEK_TO_PREVIOUS_MEDIA_ITEM"
        Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM -> "SEEK_IN_CURRENT_MEDIA_ITEM"
        else -> "#$c"
    }

    private fun snapshot(p: Player): String =
        "playWhenReady=${p.playWhenReady} state=${p.playbackState} " +
            "pos=${p.currentPosition} idx=${p.currentMediaItemIndex}/${p.mediaItemCount}"

    /** The main player with its listener; also used to replace a stuck one. */
    private fun newPlayer(): ExoPlayer {
        player = ExoPlayer.Builder(this, renderersFactory())
            .setAudioAttributes(musicAttrs, /* handleAudioFocus = */ !prefs.getBoolean(PlaybackPrefs.MIX, false))
            .setHandleAudioBecomingNoisy(true) // pause when headphones unplug
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .build()

        player.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                NativeLog.add("player isPlaying=$isPlaying (${snapshot(player)})")
                if (isPlaying) {
                    // A timer that ran out while nothing played must not fire late.
                    if (prefs.getLong(PlaybackPrefs.SLEEP_END, 0L) > 0L) scheduleSleep()
                    startTick()
                    startCounting()
                }
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                NativeLog.add("player state=$playbackState (${snapshot(player)})")
            }

            // Another song started while already playing: count it right away
            // instead of waiting for the next 1 s tick.
            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                if (player.isPlaying) {
                    try {
                        countTick()
                    } catch (e: Throwable) {
                        NativeLog.add("play count EXCEPTION: $e")
                    }
                }
            }

            override fun onAudioSessionIdChanged(audioSessionId: Int) {
                rebuildEffects(audioSessionId)
            }

            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                NativeLog.add("player playWhenReady=$playWhenReady reason=$reason")
                // Pausing in the middle of a crossfade pauses the fading tail too.
                if (fading) ghost?.playWhenReady = playWhenReady
                if (!playWhenReady && sleepPendingEnd) {
                    // The sleep timer waited for the song to end (or the user paused first).
                    sleepPendingEnd = false
                    player.pauseAtEndOfMediaItems = false
                }
            }

            private var errCount = 0
            private var errAt = 0L

            override fun onPlayerError(error: PlaybackException) {
                NativeLog.add("player ERROR ${error.errorCodeName}: ${error.message} (${snapshot(player)})")
                // Never loop forever on a broken file: give up after 4 errors in 5 s.
                val now = System.currentTimeMillis()
                errCount = if (now - errAt < 5000) errCount + 1 else 1
                errAt = now
                if (errCount > 4) {
                    NativeLog.add("player: too many errors, giving up")
                    player.pause()
                    return
                }
                try {
                    if (player.currentPosition < 2000 && player.hasNextMediaItem()) {
                        // Unplayable file right at the start: jump to the next song.
                        player.seekToNextMediaItem()
                    }
                    player.prepare()
                    player.play()
                } catch (e: Throwable) {
                    NativeLog.add("player error recovery FAILED: $e")
                }
            }
        })
        return player
    }

    /**
     * A wedged audio output or playback thread ignores seek / prepare / next
     * until the app is killed. Replace the whole player and keep the queue.
     */
    private fun rebuildPlayer() {
        NativeLog.add("rebuilding player (${snapshot(player)})")
        finishFade("player rebuild")
        dropGhost()
        val old = player
        val items = (0 until old.mediaItemCount).map { old.getMediaItemAt(it) }
        val index = old.currentMediaItemIndex
        val pos = old.currentPosition
        val shuffle = old.shuffleModeEnabled
        val repeat = old.repeatMode
        val play = old.playWhenReady
        val pauseAtEnd = old.pauseAtEndOfMediaItems

        val fresh = newPlayer()
        fresh.shuffleModeEnabled = shuffle
        fresh.repeatMode = repeat
        fresh.pauseAtEndOfMediaItems = pauseAtEnd
        if (items.isNotEmpty()) fresh.setMediaItems(items, index, pos)
        applyModParams()
        mediaSession?.player = fresh
        try {
            old.release() // also drops its listeners
        } catch (e: Throwable) {
            NativeLog.add("old player release: $e")
        }
        rebuildEffects(fresh.audioSessionId)
        fresh.prepare()
        fresh.playWhenReady = play
    }

    override fun onCreate() {
        super.onCreate()
        NativeLog.init(this)
        NativeLog.add("service onCreate")

        // Nightcore from a previous run of the app is switched off right away.
        PlaybackPrefs.dropStaleNightcore(this)
        prefs = PlaybackPrefs.prefs(this)

        // Gapless (0 ms) is simply how this player works: every song in the queue
        // is prepared ahead of time and joined to the previous one with its
        // encoder delay / padding trimmed. There is no switch for it.
        player = newPlayer()

        rebuildEffects(player.audioSessionId)
        handler.postDelayed(watchdog, 3000L)

        // Tapping the notification / media panel opens the app.
        val openApp = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val callback = object : MediaSession.Callback {
            override fun onConnect(
                session: MediaSession,
                controller: MediaSession.ControllerInfo
            ): MediaSession.ConnectionResult {
                NativeLog.add("session onConnect from ${controller.packageName}")
                return MediaSession.ConnectionResult.AcceptedResultBuilder(session).build()
            }

            // Logs every command the OS / the app sends BEFORE it runs, so the
            // log shows exactly what a press on the media card did.
            override fun onPlayerCommandRequest(
                session: MediaSession,
                controller: MediaSession.ControllerInfo,
                playerCommand: Int
            ): Int {
                NativeLog.add(
                    "command ${cmdName(playerCommand)} from ${controller.packageName} " +
                        "(${snapshot(session.player)})"
                )
                return SessionResult.RESULT_SUCCESS
            }
        }

        mediaSession = MediaSession.Builder(this, player)
            .setSessionActivity(openApp)
            .setCallback(callback)
            .build()

        // Small icon shown on the notification / panel artwork corner.
        val provider = DefaultMediaNotificationProvider.Builder(this).build()
        provider.setSmallIcon(R.drawable.ic_notification)
        setMediaNotificationProvider(provider)

        applyPrefs(null)
        prefs.registerOnSharedPreferenceChangeListener(prefListener)
    }

    // ------------------------------------------------------------------ settings

    private fun applyPrefs(key: String?) {
        val mix = prefs.getBoolean(PlaybackPrefs.MIX, false)
        PlaybackPrefs.mono = prefs.getBoolean(PlaybackPrefs.MONO, false)
        crossfadeOn = prefs.getBoolean(PlaybackPrefs.CF, false)
        if (key == null || key == PlaybackPrefs.NIGHTCORE ||
            key == PlaybackPrefs.MOD_SPEED || key == PlaybackPrefs.MOD_PITCH
        ) {
            // Audiomod: play speed + pitch picked in the Audiomod screen.
            // Nightcore is the preset 128% / +2 semitones.
            if (key == null) applyModParams() else scheduleModParams()
        }
        if (key == null || key == PlaybackPrefs.BASS || key == PlaybackPrefs.GAIN) applyFx()
        crossfadeMs = prefs.getInt(PlaybackPrefs.CF_MS, 3000).coerceIn(500, 12000).toLong()

        if (key == null || key == PlaybackPrefs.MIX) {
            // Audio focus off = keep playing together with other apps.
            player.setAudioAttributes(musicAttrs, !mix)
        }
        if (!crossfadeOn) {
            finishFade("crossfade turned off")
            dropGhost()
        } else {
            startTick()
        }
        if (key == null || key == PlaybackPrefs.SLEEP_END || key == PlaybackPrefs.SLEEP_LAST) {
            if (!selfClearing) {
                if (sleepPendingEnd) {
                    sleepPendingEnd = false
                    player.pauseAtEndOfMediaItems = false
                }
                scheduleSleep()
            }
        }
    }

    // --------------------------------------------------------------- sleep timer

    private fun scheduleSleep() {
        handler.removeCallbacks(sleepRunnable)
        val end = prefs.getLong(PlaybackPrefs.SLEEP_END, 0L)
        if (end <= 0L) return
        val delay = end - System.currentTimeMillis()
        if (delay <= 0L) {
            // Ran out while the service was not playing: just clear it.
            clearSleepPref()
            return
        }
        handler.postDelayed(sleepRunnable, delay)
    }

    private fun clearSleepPref() {
        selfClearing = true
        try {
            prefs.edit().putLong(PlaybackPrefs.SLEEP_END, 0L).apply()
        } finally {
            selfClearing = false
        }
    }

    private fun onSleepFired() {
        val last = prefs.getBoolean(PlaybackPrefs.SLEEP_LAST, false)
        clearSleepPref()
        NativeLog.add("sleep timer fired (finishSong=$last) ${snapshot(player)}")
        if (last && player.playWhenReady && player.mediaItemCount > 0) {
            finishFade("sleep timer")
            dropGhost()
            sleepPendingEnd = true
            player.pauseAtEndOfMediaItems = true
        } else {
            player.pause()
        }
    }

    // ----------------------------------------------------------------- crossfade
    //
    // Near the end of a song a second player (the "tail") is started on the same
    // file, while the main player jumps to the next song. Main fades in, tail fades
    // out (equal power), then the tail is released. The media card / notification
    // always follow the main player, which is already on the new song.

    private val ticker = object : Runnable {
        override fun run() {
            try {
                onTick()
            } catch (e: Throwable) {
                NativeLog.add("crossfade tick EXCEPTION: $e")
                finishFade("exception")
                dropGhost()
            }
            if (player.isPlaying && (crossfadeOn || fading)) handler.postDelayed(this, 50)
        }
    }

    private fun startTick() {
        handler.removeCallbacks(ticker)
        if (player.isPlaying && (crossfadeOn || fading)) handler.post(ticker)
    }

    private fun onTick() {
        if (fading) {
            stepFade()
            return
        }
        val p = player
        if (!crossfadeOn || sleepPendingEnd || p.repeatMode == Player.REPEAT_MODE_ONE ||
            !p.hasNextMediaItem()
        ) {
            dropGhost()
            return
        }
        val dur = p.duration
        if (dur == C.TIME_UNSET || dur <= 0L) return
        val len = min(crossfadeMs, dur / 3)
        val remaining = dur - p.currentPosition
        val id = p.currentMediaItem?.mediaId
        if (ghostForId != null && ghostForId != id) dropGhost()
        if (remaining <= 0L || remaining > len + 2000L) return

        if (ghost == null) prepareGhost(id, dur, len)
        val g = ghost ?: return
        if (remaining <= len) {
            if (g.playbackState == Player.STATE_READY) {
                startFade(g, len, remaining, dur)
            } else if (remaining < len / 2) {
                NativeLog.add("crossfade skipped (tail not ready)")
                dropGhost() // plain gapless change instead
                ghostForId = id // do not retry for this song
            }
        }
    }

    private fun prepareGhost(id: String?, dur: Long, len: Long) {
        if (id != null && id == ghostForId) return // already tried for this song
        val item = player.currentMediaItem ?: return
        val g = ExoPlayer.Builder(this, renderersFactory())
            .setAudioAttributes(musicAttrs, false)
            .build()
        g.volume = 1f
        g.playbackParameters = player.playbackParameters
        g.setMediaItem(item)
        g.seekTo(dur - len)
        g.playWhenReady = false
        g.prepare()
        ghost = g
        ghostForId = id
    }

    private fun startFade(g: ExoPlayer, len: Long, remaining: Long, dur: Long) {
        val p = player
        val nextIdx = p.nextMediaItemIndex
        if (nextIdx == C.INDEX_UNSET) return
        fadeToId = p.getMediaItemAt(nextIdx).mediaId
        fadeLen = len
        lastFadePos = 0L
        fading = true
        // The tail was prepared at (dur - len); catch up if we are late.
        if (len - remaining > 150L) g.seekTo(dur - remaining + 30L)
        NativeLog.add("crossfade start len=${len}ms ${snapshot(p)}")
        p.volume = 0f
        g.volume = 1f
        g.playWhenReady = p.playWhenReady
        p.seekToNextMediaItem()
    }

    private fun stepFade() {
        val p = player
        val g = ghost
        if (g == null) {
            finishFade("tail gone")
            return
        }
        val id = p.currentMediaItem?.mediaId
        val pos = p.currentPosition
        // The user skipped / seeked / changed the queue during the fade: stop it.
        if (id != fadeToId || pos < lastFadePos - 400L) {
            finishFade("interrupted")
            return
        }
        lastFadePos = pos
        val x = (pos.toFloat() / fadeLen.toFloat()).coerceIn(0f, 1f)
        p.volume = sin(x * PI.toFloat() / 2f)
        g.volume = cos(x * PI.toFloat() / 2f)
        if (x >= 1f) finishFade(null)
    }

    private fun finishFade(why: String?) {
        if (!fading) return
        fading = false
        fadeToId = null
        player.volume = 1f
        dropGhost()
        if (why != null) NativeLog.add("crossfade stopped: $why")
    }

    private fun dropGhost() {
        val g = ghost ?: return
        ghost = null
        ghostForId = null
        try {
            g.release()
        } catch (_: Throwable) {
        }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? =
        mediaSession

    override fun onTaskRemoved(rootIntent: Intent?) {
        val player = mediaSession?.player
        val idle = player == null || !player.playWhenReady || player.mediaItemCount == 0
        NativeLog.add("service onTaskRemoved idle=$idle stopWhenSwipedAway=$stopWhenSwipedAway")
        // App swiped away from recent apps: Nightcore resets and turns off
        // (the pref listener puts the speed / pitch back to normal).
        PlaybackPrefs.resetNightcore(this)
        if (idle || stopWhenSwipedAway) {
            player?.pause()
            stopSelf()
        }
    }

    override fun onDestroy() {
        NativeLog.add("service onDestroy")
        handler.removeCallbacksAndMessages(null)
        prefs.unregisterOnSharedPreferenceChangeListener(prefListener)
        finishFade(null)
        dropGhost()
        handler.removeCallbacks(watchdog)
        handler.removeCallbacks(modRunnable)
        releaseEffects()
        mediaSession?.run {
            player.release()
            release()
        }
        mediaSession = null
        super.onDestroy()
    }
}
