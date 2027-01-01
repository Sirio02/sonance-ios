package io.github.sirio02.sonance.tv

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** The vectors of docs/design/tv-link.md: the phone's tests check the same bytes. */
class WireTest {
    private class Vector(val message: Message, hex: String) {
        val bytes = bytesOf(hex)
    }

    private val vectors = listOf(
        Vector(Message.Hello(1, 48_000, 2, 1), "534e010008000000010080bb00000201"),
        Vector(Message.Welcome(1, 25, 150, "AFTMM"), "534e02000d00000001001900960000004146544d4d"),
        Vector(
            Message.Audio(96_000, shortArrayOf(0, -1, 32767, -32768)),
            "534e03001000000000770100000000000000ffffff7f0080",
        ),
        Vector(Message.State(96_000, 123.5f, 200f, true), "534e04001400000000770100000000000000f7420000484301000000"),
        Vector(Message.Ping(7, 1_234_567_890_123), "534e06000c00000007000000cb04fb711f010000"),
        Vector(
            Message.Pong(7, 1_234_567_890_123, 987_654_321_000),
            "534e07001400000007000000cb04fb711f01000068f3c8f4e5000000",
        ),
        Vector(
            Message.Stats(987_654_321_000, 91_200, 7_200, 0, 48, 96, 598),
            "534e08002400000068f3c8f4e50000004064010000000000201c000000000000300000006000000056020000",
        ),
        Vector(Message.Key(Wire.KEY_NEXT), "534e09000100000002"),
    )

    @Test
    fun encodesEveryVector() {
        for (vector in vectors) assertArrayEquals(vector.message.toString(), vector.bytes, Wire.encode(vector.message))
    }

    @Test
    fun decodesEveryVector() {
        for (vector in vectors) assertSame(vector.message, decode(vector.bytes).single())
    }

    @Test
    fun putsTogetherMessagesCutAnywhere() {
        val all = vectors.fold(ByteArray(0)) { bytes, vector -> bytes + vector.bytes }
        for (size in 1..all.size) {
            val decoder = Wire.Decoder()
            val received = mutableListOf<Message>()
            for (piece in all.toList().chunked(size)) decoder.feed(piece.toByteArray()) { received += it }
            assertEquals("pieces of $size", vectors.size, received.size)
            vectors.zip(received).forEach { (vector, message) -> assertSame(vector.message, message) }
        }
    }

    @Test
    fun readsOnlyTheLengthGiven() {
        val received = mutableListOf<Message>()
        Wire.Decoder().feed(bytesOf("534e0900010000000253"), 9) { received += it }
        assertEquals(listOf<Message>(Message.Key(2)), received)
    }

    @Test
    fun carriesThePicture() {
        val png = ByteArray(5_000) { it.toByte() }
        assertSame(Message.Art(png), decode(Wire.encode(Message.Art(png))).single())
    }

    @Test
    fun skipsAnUnknownType() {
        val received = decode(bytesOf("534e7f0003000000010203" + "534e7f0000000000" + "534e09000100000003"))
        assertEquals(listOf<Message>(Message.Key(3)), received)
    }

    @Test
    fun keepsThePartItKnowsOfALongerPayload() {
        assertEquals(listOf<Message>(Message.Key(1)), decode(bytesOf("534e090003000000010909")))
    }

    @Test
    fun anUnknownPlayedFrameIsAllOnes() {
        val bytes = Wire.encode(Message.Stats(0, Wire.UNKNOWN_FRAME, 0, 0, 0, 0, 0))
        assertTrue((16 until 24).all { bytes[it] == 0xFF.toByte() })
    }

    @Test
    fun refusesWhatBreaksTheRules() {
        val broken = mapOf(
            "magic" to "534f090001000000",
            "length over the limit" to "534e030001004000",
            "length with the top bit" to "534e0300ffffffff",
            "short hello" to "534e0100020000000100",
            "half a frame of audio" to "534e03000a00000000000000000000000000",
        )
        for ((name, hex) in broken) assertThrows(name, WireException::class.java) { decode(bytesOf(hex)) }
    }

    @Test
    fun acceptsTheLongestPayload() {
        assertTrue(decode(bytesOf("534e050000004000")).isEmpty())
    }

    private fun decode(bytes: ByteArray): List<Message> {
        val received = mutableListOf<Message>()
        Wire.Decoder().feed(bytes) { received += it }
        return received
    }

    private fun assertSame(expected: Message, actual: Message) {
        when {
            expected is Message.Audio && actual is Message.Audio -> {
                assertEquals(expected.firstFrame, actual.firstFrame)
                assertArrayEquals(expected.samples, actual.samples)
            }
            expected is Message.Art && actual is Message.Art -> assertArrayEquals(expected.png, actual.png)
            else -> assertEquals(expected, actual)
        }
    }
}

private fun bytesOf(hex: String): ByteArray = hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
