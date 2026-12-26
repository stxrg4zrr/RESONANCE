package com.mixtape.mixtape_deck

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tanh

/**
 * The app's own bass boost (Android's BassBoost effect does little or nothing
 * on many phones): a low shelf, then a limiter and a soft clipper so that a
 * big boost stays loud without harsh clipping. Passes audio through at 0 %.
 */
@androidx.annotation.OptIn(UnstableApi::class)
class BassBoostProcessor : BaseAudioProcessor() {
    // ---- tuning ----
    private val maxDb = 24.0      // shelf gain at 100 % (50 % = half of it)
    private val cornerHz = 110.0  // higher = more punch, lower = more rumble

    private var ch = 2
    private var rate = 44100.0
    private var level = -1
    private var b0 = 1.0; private var b1 = 0.0; private var b2 = 0.0
    private var a1 = 0.0; private var a2 = 0.0
    private val z1 = DoubleArray(2)
    private val z2 = DoubleArray(2)
    private val frame = DoubleArray(2)
    private var preamp = 1.0
    private var env = 0.0
    private var release = 0.999

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT ||
            (inputAudioFormat.channelCount != 1 && inputAudioFormat.channelCount != 2)
        ) return AudioProcessor.AudioFormat.NOT_SET
        ch = inputAudioFormat.channelCount
        rate = inputAudioFormat.sampleRate.toDouble().coerceAtLeast(8000.0)
        release = exp(-1.0 / (0.15 * rate))
        level = -1
        return inputAudioFormat
    }

    private fun update(v: Int) {
        level = v
        val db = maxDb * v / 100.0
        val a = 10.0.pow(db / 40.0)
        val w = 2.0 * PI * cornerHz / rate
        val c = cos(w)
        val k = 2.0 * sqrt(a) * (sin(w) / 2.0 * sqrt(2.0))
        val a0 = (a + 1) + (a - 1) * c + k
        b0 = a * ((a + 1) - (a - 1) * c + k) / a0
        b1 = 2 * a * ((a - 1) - (a + 1) * c) / a0
        b2 = a * ((a + 1) - (a - 1) * c - k) / a0
        a1 = -2 * ((a - 1) + (a + 1) * c) / a0
        a2 = ((a + 1) + (a - 1) * c - k) / a0
        preamp = 10.0.pow(-db * 0.2 / 20.0) // a little headroom
    }

    private fun soft(x: Double): Double {
        val m = abs(x)
        if (m <= 0.75) return x
        val y = 0.75 + 0.249 * tanh((m - 0.75) / 0.249)
        return if (x < 0) -y else y
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return
        val out = replaceOutputBuffer(remaining)
        val v = PlaybackPrefs.bass
        if (v <= 0) {
            z1.fill(0.0); z2.fill(0.0); env = 0.0
            out.put(inputBuffer)
        } else {
            if (v != level) update(v)
            while (inputBuffer.remaining() >= 2 * ch) {
                var peak = 0.0
                for (i in 0 until ch) {
                    val x = inputBuffer.getShort() / 32768.0 * preamp
                    val y = b0 * x + z1[i]
                    z1[i] = b1 * x - a1 * y + z2[i]
                    z2[i] = b2 * x - a2 * y
                    frame[i] = y
                    if (abs(y) > peak) peak = abs(y)
                }
                env = if (peak > env) peak else env * release
                val g = if (env > 1.3) 1.3 / env else 1.0
                for (i in 0 until ch) out.putShort((soft(frame[i] * g) * 32767.0).toInt().toShort())
            }
            if (inputBuffer.hasRemaining()) out.put(inputBuffer)
        }
        out.flip()
    }

    override fun onFlush() {
        z1.fill(0.0); z2.fill(0.0); env = 0.0
    }
}
