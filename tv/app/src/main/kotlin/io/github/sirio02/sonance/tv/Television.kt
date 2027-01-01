package io.github.sirio02.sonance.tv

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.util.Log
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import kotlin.math.roundToInt

/** What the phone's messages do here. [showArt] is called on a thread of its own, [framesPerSecond] on the link's. */
class Television(
    private val showArt: (Bitmap) -> Unit,
    private val framesPerSecond: () -> Float,
) : LinkServer.Handler {
    @Volatile
    var sound: Sound? = null
        private set

    @Volatile
    var isConnected = false
        private set

    /** Null while the port is not open. */
    @Volatile
    var port: Int? = null
        private set

    // A picture takes a good part of a second on the older stick: the sound cannot wait for it.
    private val painter = Executors.newSingleThreadExecutor()

    /** After the link has been stopped. Does not wait. */
    fun close() {
        sound?.letGo()
        painter.shutdown()
    }

    override fun listening(port: Int?) {
        this.port = port
    }

    override fun connected() {
        isConnected = true
    }

    override fun hello(message: Message.Hello): Message.Welcome {
        if (message.channels != 2 || message.format != 1 || message.sampleRate !in 8_000L..192_000L) {
            throw WireException("sound of an unknown kind")
        }
        sound?.finish()
        sound = Sound(message.sampleRate.toInt()).also { it.start() }
        return Message.Welcome(Wire.VERSION, Build.VERSION.SDK_INT, Sound.TARGET_MILLIS, Build.MODEL)
    }

    override fun received(message: Message) {
        val sound = sound ?: return
        when (message) {
            is Message.Audio -> {
                if (message.firstFrame < 0) throw WireException("frame out of range")
                sound.queue.push(message.firstFrame, message.samples)
            }
            is Message.State -> {
                sound.queue.setPlaying(message.playing)
                sound.record.add(message)
            }
            is Message.Art -> try {
                painter.execute { paint(message.png) }
            } catch (ignored: RejectedExecutionException) {
                // The screen is going away.
            }
            else -> Unit // the television's own messages mean nothing here
        }
    }

    override fun stats(): Message.Stats? {
        val sound = sound ?: return null
        val now = System.nanoTime()
        val counts = sound.queue.counts()
        return Message.Stats(
            televisionClock = now,
            playedFrame = sound.playedFrame(now),
            bufferedFrames = counts.buffered,
            underruns = counts.underruns + sound.trackUnderruns,
            droppedFrames = counts.dropped,
            insertedFrames = counts.inserted,
            framesPerSecondTimesTen = (framesPerSecond() * 10).roundToInt().coerceIn(0, 0xFFFF),
        )
    }

    override fun disconnected() {
        isConnected = false
        sound?.finish()
        sound = null
    }

    private fun paint(png: ByteArray) {
        try {
            val options = BitmapFactory.Options()
            options.inJustDecodeBounds = true
            BitmapFactory.decodeByteArray(png, 0, png.size, options)
            val side = maxOf(options.outWidth, options.outHeight)
            if (side <= 0) return
            options.inJustDecodeBounds = false
            options.inSampleSize = 1
            while (side / options.inSampleSize > MAX_SIDE) options.inSampleSize *= 2
            BitmapFactory.decodeByteArray(png, 0, png.size, options)?.let(showArt)
        } catch (problem: OutOfMemoryError) {
            Log.w("SonanceTV", "the record's picture does not fit", problem)
        }
    }

    private companion object {
        /** The screen is 1080 lines high, whatever the television. */
        const val MAX_SIDE = 1600
    }
}
