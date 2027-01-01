package io.github.sirio02.sonance.tv

import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** The bytes do not follow the link's rules: the connection is closed. */
class WireException(message: String) : IOException(message)

/** The messages of docs/design/tv-link.md. Unsigned 64-bit numbers are kept in a Long with the same bits. */
sealed class Message {
    data class Hello(val version: Int, val sampleRate: Long, val channels: Int, val format: Int) : Message()

    data class Welcome(val version: Int, val apiLevel: Int, val targetMillis: Int, val model: String) : Message()

    /** [samples] are interleaved, left first. */
    class Audio(val firstFrame: Long, val samples: ShortArray) : Message()

    data class State(val frame: Long, val angle: Float, val turn: Float, val playing: Boolean) : Message()

    class Art(val png: ByteArray) : Message()

    data class Ping(val id: Int, val phoneClock: Long) : Message()

    data class Pong(val id: Int, val phoneClock: Long, val televisionClock: Long) : Message()

    /** [playedFrame] is [Wire.UNKNOWN_FRAME] when the system does not say it. */
    data class Stats(
        val televisionClock: Long,
        val playedFrame: Long,
        val bufferedFrames: Int,
        val underruns: Int,
        val droppedFrames: Int,
        val insertedFrames: Int,
        val framesPerSecondTimesTen: Int,
    ) : Message()

    data class Key(val code: Int) : Message()
}

/** The codec: pure, checked against the same bytes as the phone's (WireTest). */
object Wire {
    const val VERSION = 1
    const val HEADER_BYTES = 8
    const val MAX_PAYLOAD_BYTES = 4_194_304
    const val UNKNOWN_FRAME = -1L

    const val KEY_PLAY_PAUSE = 1
    const val KEY_NEXT = 2
    const val KEY_PREVIOUS = 3

    private const val MAGIC_0: Byte = 0x53
    private const val MAGIC_1: Byte = 0x4E

    private const val HELLO = 1
    private const val WELCOME = 2
    private const val AUDIO = 3
    private const val STATE = 4
    private const val ART = 5
    private const val PING = 6
    private const val PONG = 7
    private const val STATS = 8
    private const val KEY = 9

    fun encode(message: Message): ByteArray = when (message) {
        is Message.Hello -> frame(HELLO, 8) {
            putShort(message.version.toShort())
            putInt(message.sampleRate.toInt())
            put(message.channels.toByte())
            put(message.format.toByte())
        }
        is Message.Welcome -> {
            val name = message.model.toByteArray(Charsets.UTF_8)
            frame(WELCOME, 8 + name.size) {
                putShort(message.version.toShort())
                putShort(message.apiLevel.toShort())
                putShort(message.targetMillis.toShort())
                putShort(0)
                put(name)
            }
        }
        is Message.Audio -> frame(AUDIO, 8 + message.samples.size * 2) {
            putLong(message.firstFrame)
            for (sample in message.samples) putShort(sample)
        }
        is Message.State -> frame(STATE, 20) {
            putLong(message.frame)
            putFloat(message.angle)
            putFloat(message.turn)
            putInt(if (message.playing) 1 else 0) // the flags and three zero bytes
        }
        is Message.Art -> frame(ART, message.png.size) { put(message.png) }
        is Message.Ping -> frame(PING, 12) {
            putInt(message.id)
            putLong(message.phoneClock)
        }
        is Message.Pong -> frame(PONG, 20) {
            putInt(message.id)
            putLong(message.phoneClock)
            putLong(message.televisionClock)
        }
        is Message.Stats -> frame(STATS, 36) {
            putLong(message.televisionClock)
            putLong(message.playedFrame)
            putInt(message.bufferedFrames)
            putInt(message.underruns)
            putInt(message.droppedFrames)
            putInt(message.insertedFrames)
            putShort(message.framesPerSecondTimesTen.toShort())
            putShort(0)
        }
        is Message.Key -> frame(KEY, 1) { put(message.code.toByte()) }
    }

    private inline fun frame(type: Int, payloadBytes: Int, fill: ByteBuffer.() -> Unit): ByteArray {
        require(payloadBytes <= MAX_PAYLOAD_BYTES) { "payload too long" }
        val buffer = ByteBuffer.allocate(HEADER_BYTES + payloadBytes).order(ByteOrder.LITTLE_ENDIAN)
        buffer.put(MAGIC_0)
        buffer.put(MAGIC_1)
        buffer.put(type.toByte())
        buffer.put(0)
        buffer.putInt(payloadBytes)
        buffer.fill()
        return buffer.array()
    }

    /** Null for an unknown type. A payload longer than expected is read for the part that is known: a later version may add to it. */
    private fun decode(type: Int, payload: ByteBuffer): Message? = when (type) {
        HELLO -> {
            need(payload, 8)
            Message.Hello(
                version = payload.unsignedShort(),
                sampleRate = payload.getInt().toLong() and 0xFFFF_FFFFL,
                channels = payload.unsignedByte(),
                format = payload.unsignedByte(),
            )
        }
        WELCOME -> {
            need(payload, 8)
            val version = payload.unsignedShort()
            val apiLevel = payload.unsignedShort()
            val target = payload.unsignedShort()
            payload.getShort()
            Message.Welcome(version, apiLevel, target, String(payload.rest(), Charsets.UTF_8))
        }
        AUDIO -> {
            need(payload, 8)
            val firstFrame = payload.getLong()
            if (payload.remaining() % 4 != 0) throw WireException("audio is not made of whole frames")
            val samples = ShortArray(payload.remaining() / 2)
            payload.asShortBuffer().get(samples) // a view keeps the byte order
            Message.Audio(firstFrame, samples)
        }
        STATE -> {
            need(payload, 20)
            Message.State(
                frame = payload.getLong(),
                angle = payload.getFloat(),
                turn = payload.getFloat(),
                playing = payload.get().toInt() and 1 != 0,
            )
        }
        ART -> Message.Art(payload.rest())
        PING -> {
            need(payload, 12)
            Message.Ping(payload.getInt(), payload.getLong())
        }
        PONG -> {
            need(payload, 20)
            Message.Pong(payload.getInt(), payload.getLong(), payload.getLong())
        }
        STATS -> {
            need(payload, 36)
            Message.Stats(
                televisionClock = payload.getLong(),
                playedFrame = payload.getLong(),
                bufferedFrames = payload.getInt(),
                underruns = payload.getInt(),
                droppedFrames = payload.getInt(),
                insertedFrames = payload.getInt(),
                framesPerSecondTimesTen = payload.unsignedShort(),
            )
        }
        KEY -> {
            need(payload, 1)
            Message.Key(payload.unsignedByte())
        }
        else -> null
    }

    private fun need(payload: ByteBuffer, bytes: Int) {
        if (payload.remaining() < bytes) throw WireException("payload too short")
    }

    private fun ByteBuffer.unsignedByte(): Int = get().toInt() and 0xFF

    private fun ByteBuffer.unsignedShort(): Int = getShort().toInt() and 0xFFFF

    private fun ByteBuffer.rest(): ByteArray = ByteArray(remaining()).also { get(it) }

    /** Puts the messages back together from a stream that arrives in pieces of any size. One thread. */
    class Decoder {
        private val header = ByteArray(HEADER_BYTES)
        private var headerFilled = 0
        private var payload = ByteArray(0) // grows to the longest message and is used again
        private var payloadLength = 0
        private var payloadFilled = 0

        /** Calls [receive] for every message that [length] more bytes complete. Throws [WireException]: then the link is over. */
        fun feed(bytes: ByteArray, length: Int = bytes.size, receive: (Message) -> Unit) {
            var at = 0
            while (at < length) {
                if (headerFilled < HEADER_BYTES) {
                    val count = minOf(HEADER_BYTES - headerFilled, length - at)
                    bytes.copyInto(header, headerFilled, at, at + count)
                    headerFilled += count
                    at += count
                    if (headerFilled < HEADER_BYTES) return
                    readHeader()
                }
                val count = minOf(payloadLength - payloadFilled, length - at)
                bytes.copyInto(payload, payloadFilled, at, at + count)
                payloadFilled += count
                at += count
                if (payloadFilled == payloadLength) {
                    headerFilled = 0
                    val whole = ByteBuffer.wrap(payload, 0, payloadLength).order(ByteOrder.LITTLE_ENDIAN)
                    decode(header[2].toInt() and 0xFF, whole)?.let(receive)
                }
            }
        }

        private fun readHeader() {
            if (header[0] != MAGIC_0 || header[1] != MAGIC_1) throw WireException("wrong magic")
            val length = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN).getInt(4).toLong() and 0xFFFF_FFFFL
            if (length > MAX_PAYLOAD_BYTES) throw WireException("payload too long")
            payloadLength = length.toInt()
            payloadFilled = 0
            if (payload.size < payloadLength) payload = ByteArray(payloadLength)
        }
    }
}
