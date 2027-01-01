package io.github.sirio02.sonance.tv

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTimestamp
import android.media.AudioTrack
import android.os.Build
import android.os.Process
import android.util.Log
import kotlin.math.abs

/**
 * One stream at the loudspeaker: the queue, the record's clock and the system's track, fed by this thread alone. A new
 * `hello` makes a new one.
 */
class Sound(val rate: Int) : Thread("sound") {
    private val blockFrames = rate / BLOCKS_A_SECOND
    val targetFrames = (rate.toLong() * TARGET_MILLIS / 1000).toInt()
    val queue = SoundQueue(rate, targetFrames, blockFrames)
    val record = RecordClock(rate)

    /** The size of the system's track, for the screen; 0 until it is open. */
    @Volatile
    var trackFrames = 0
        private set

    /** Times the track itself was left without sound although the ring had some: this thread came late. */
    @Volatile
    var trackUnderruns = 0
        private set

    @Volatile
    var failure: String? = null
        private set

    /** The track's [frame] at the loudspeaker at [nanos]; [exact] when the system says so, a guess without its delay otherwise. */
    private class Anchor(val frame: Double, val nanos: Long, val exact: Boolean)

    @Volatile
    private var anchor: Anchor? = null

    @Volatile
    private var running = true

    // Of this thread only.
    private val timestamp = AudioTimestamp()
    private var sent = 0L
    private var seenUnderruns = 0

    /** Ends the thread and waits for it, at most half a second. Never from the screen's thread. */
    fun finish() {
        running = false
        join(500)
    }

    /** Ends the thread without waiting. */
    fun letGo() {
        running = false
    }

    /** The stream's frame at the loudspeaker as the system reports it, or unknown. */
    fun playedFrame(nanos: Long): Long {
        val known = anchor ?: return Wire.UNKNOWN_FRAME
        return if (known.exact) frameAt(known, nanos) else Wire.UNKNOWN_FRAME
    }

    fun recordAngle(nanos: Long): Float {
        val known = anchor
        return record.angle(if (known == null) Wire.UNKNOWN_FRAME else frameAt(known, nanos), nanos)
    }

    private fun frameAt(known: Anchor, nanos: Long): Long = queue.streamFrameAt(position(known, nanos).toLong())

    private fun position(known: Anchor, nanos: Long): Double = known.frame + (nanos - known.nanos) * (rate / 1e9)

    override fun run() {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        var track: AudioTrack? = null
        try {
            track = open()
            trackFrames = track.bufferSizeInFrames
            track.play()
            feed(track)
        } catch (problem: RuntimeException) {
            Log.w(TAG, "sound", problem)
            failure = problem.message ?: problem.javaClass.simpleName
        } finally {
            anchor = null
            track?.release()
        }
    }

    private fun open(): AudioTrack {
        val smallest = AudioTrack.getMinBufferSize(
            rate,
            AudioFormat.CHANNEL_OUT_STEREO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        check(smallest > 0) { "frequenza non accettata: $rate" }

        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            attributes.setFlags(AudioAttributes.FLAG_LOW_LATENCY)
        }
        val format = AudioFormat.Builder()
            .setSampleRate(rate)
            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .build()
        val builder = AudioTrack.Builder()
            .setAudioAttributes(attributes.build())
            .setAudioFormat(format)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setBufferSizeInBytes(maxOf(smallest, blockFrames * 2 * BYTES_A_FRAME))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
        }
        val track = builder.build()
        if (track.state != AudioTrack.STATE_INITIALIZED) {
            track.release()
            error("uscita audio non aperta")
        }
        return track
    }

    private fun feed(track: AudioTrack) {
        val block = ShortArray(blockFrames * 2)
        var blocks = 0
        while (running) {
            queue.take(block)
            var from = 0
            while (from < block.size && running) {
                val count = track.write(block, from, block.size - from, AudioTrack.WRITE_BLOCKING)
                check(count >= 0) { "errore $count dell'uscita audio" }
                from += count
            }
            sent += blockFrames
            blocks++
            if (blocks % BLOCKS_A_LOOK == 0) look(track)
        }
    }

    /** Ten times a second: where the track is, and whether it ran dry. */
    private fun look(track: AudioTrack) {
        val now = System.nanoTime()
        val known = anchor
        if (track.getTimestamp(timestamp) && abs(now - timestamp.nanoTime) < STALE_NANOS) {
            val frame = whole(timestamp.framePosition)
            if (frame != null) {
                // A reading moves by a few milliseconds from one time to the next: the line through them is what matters.
                val expected = if (known != null && known.exact) position(known, timestamp.nanoTime) else Double.NaN
                val away = frame - expected
                val next = if (abs(away) < rate / 20) expected + away * 0.1 else frame.toDouble()
                anchor = Anchor(next, timestamp.nanoTime, true)
            }
        } else if (known == null || !known.exact || now - known.nanos > STALE_NANOS) {
            whole(track.playbackHeadPosition.toLong())?.let { anchor = Anchor(it.toDouble(), now, false) }
        }

        val count = track.underrunCount
        if (count > seenUnderruns && queue.isSounding()) trackUnderruns += count - seenUnderruns
        seenUnderruns = count
    }

    /** The system counts on 32 bits: the rest comes from the frames sent. Null when the number makes no sense. */
    private fun whole(position: Long): Long? {
        val behind = (sent - position) and 0xFFFF_FFFFL
        return if (behind <= minOf(sent, rate * 5L)) sent - behind else null
    }

    companion object {
        const val TARGET_MILLIS = 150
        private const val TAG = "SonanceTV"
        private const val BLOCKS_A_SECOND = 200
        private const val BLOCKS_A_LOOK = 20
        private const val BYTES_A_FRAME = 4
        private const val STALE_NANOS = 2_000_000_000L
    }
}
