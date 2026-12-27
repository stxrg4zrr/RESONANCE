package com.mixtape.mixtape_deck

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sqrt

/**
 * Holds the loudness of the audio that is playing right now (bass / mids /
 * highs). The Audiomod glow reads it. Needs NO microphone permission: the
 * numbers come from the player's own audio chain ([LevelAudioProcessor]).
 */
object LevelMeter {
    @Volatile private var low = 0f
    @Volatile private var mid = 0f
    @Volatile private var high = 0f
    @Volatile private var stamp = 0L

    /** Called from the audio thread: keeps the loudest value since the last read. */
    fun push(l: Float, m: Float, h: Float) {
        if (l > low) low = l
        if (m > mid) mid = m
        if (h > high) high = h
        stamp = System.currentTimeMillis()
    }

    /** Called from the UI poll: loudest values since the last call, then reset. */
    fun read(): List<Double> {
        val fresh = System.currentTimeMillis() - stamp < 300L
        val out = if (fresh) listOf(low.toDouble(), mid.toDouble(), high.toDouble())
        else listOf(0.0, 0.0, 0.0)
        low = 0f; mid = 0f; high = 0f
        return out
    }
}

/**
 * Pass-through audio processor (16-bit, mono or stereo) that measures the
 * loudness of three frequency bands for [LevelMeter]. It never changes the sound.
 */
@androidx.annotation.OptIn(UnstableApi::class)
class LevelAudioProcessor : BaseAudioProcessor() {
    private var ch = 2
    private var a1 = 0.02f // low-pass ~ 200 Hz
    private var a2 = 0.2f // low-pass ~ 2 kHz
    private var lp1 = 0f
    private var lp2 = 0f

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT ||
            (inputAudioFormat.channelCount != 1 && inputAudioFormat.channelCount != 2)
        ) return AudioProcessor.AudioFormat.NOT_SET
        ch = inputAudioFormat.channelCount
        val sr = inputAudioFormat.sampleRate.toDouble().coerceAtLeast(8000.0)
        a1 = (1.0 - exp(-2.0 * PI * 200.0 / sr)).toFloat()
        a2 = (1.0 - exp(-2.0 * PI * 2000.0 / sr)).toFloat()
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return
        // measure a read-only copy of the same bytes, then pass them on untouched
        val view = inputBuffer.duplicate().order(java.nio.ByteOrder.nativeOrder())
        var sl = 0f; var sm = 0f; var sh = 0f
        var n = 0
        val frameBytes = 2 * ch
        while (view.remaining() >= frameBytes) {
            val x = if (ch == 2) {
                (view.getShort().toInt() + view.getShort().toInt()) / 65536f
            } else {
                view.getShort().toInt() / 32768f
            }
            lp1 += a1 * (x - lp1)
            lp2 += a2 * (x - lp2)
            val m = lp2 - lp1
            val h = x - lp2
            sl += lp1 * lp1; sm += m * m; sh += h * h
            n++
        }
        if (n > 0) {
            LevelMeter.push(sqrt(sl / n), sqrt(sm / n), sqrt(sh / n))
        }
        replaceOutputBuffer(remaining).put(inputBuffer).flip()
    }

    override fun onReset() {
        lp1 = 0f
        lp2 = 0f
    }
}
