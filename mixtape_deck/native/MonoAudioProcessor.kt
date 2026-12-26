package com.mixtape.mixtape_deck

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer

/**
 * Mono audio: left and right speakers play the same audio (the average of both
 * channels). Always sits in the audio chain for 16-bit stereo and just copies
 * the samples while the setting is off, so switching it needs no restart.
 * Anything else (mono files, other encodings) is left untouched.
 */
@androidx.annotation.OptIn(UnstableApi::class)
class MonoAudioProcessor : BaseAudioProcessor() {

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        return if (inputAudioFormat.encoding == C.ENCODING_PCM_16BIT &&
            inputAudioFormat.channelCount == 2
        ) {
            inputAudioFormat
        } else {
            AudioProcessor.AudioFormat.NOT_SET // inactive: pass through
        }
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return
        val out = replaceOutputBuffer(remaining)
        if (!PlaybackPrefs.mono) {
            out.put(inputBuffer)
        } else {
            while (inputBuffer.remaining() >= 4) {
                val l = inputBuffer.getShort().toInt()
                val r = inputBuffer.getShort().toInt()
                val m = ((l + r) shr 1).toShort()
                out.putShort(m)
                out.putShort(m)
            }
            // A frame is always 4 bytes, but never loop forever on odd input.
            if (inputBuffer.hasRemaining()) out.put(inputBuffer)
        }
        out.flip()
    }
}
