package io.github.sirio02.sonance.tv

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.net.InetAddress
import java.net.Socket
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class LinkServerTest {
    private val events = LinkedBlockingQueue<String>()
    private val ports = LinkedBlockingQueue<Int>()

    private val server = LinkServer(0, object : LinkServer.Handler {
        override fun listening(port: Int?) {
            if (port != null) ports.add(port)
        }

        override fun connected() {
            events.add("connected")
        }

        override fun hello(message: Message.Hello): Message.Welcome {
            events.add("hello ${message.sampleRate}")
            return Message.Welcome(1, 25, 150, "TV")
        }

        override fun received(message: Message) {
            events.add("received")
        }

        override fun stats() = Message.Stats(1, 2, 3, 4, 5, 6, 7)

        override fun disconnected() {
            events.add("disconnected")
        }
    })

    /** A phone that reads one message at a time. */
    private class Phone(port: Int) {
        val socket = Socket(InetAddress.getLoopbackAddress(), port).apply { soTimeout = 5_000 }
        private val decoder = Wire.Decoder()
        private val received = ArrayDeque<Message>()

        fun send(message: Message) = socket.getOutputStream().write(Wire.encode(message))

        /** Null when the television has closed. */
        fun read(): Message? {
            val one = ByteArray(1)
            while (received.isEmpty()) {
                val count = try {
                    socket.getInputStream().read(one)
                } catch (problem: java.net.SocketTimeoutException) {
                    throw problem
                } catch (ignored: IOException) {
                    -1
                }
                if (count < 0) return null
                decoder.feed(one, count) { received.addLast(it) }
            }
            return received.removeFirst()
        }

        /** The next message that is not one of the numbers sent every second. */
        fun answer(): Message? = generateSequence { read() }.firstOrNull { it !is Message.Stats }
    }

    private fun event() = events.poll(5, TimeUnit.SECONDS)

    @After
    fun stop() = server.stop()

    @Test
    fun greetsAnswersAndLetsANewPhoneIn() {
        server.start()
        val port = checkNotNull(ports.poll(5, TimeUnit.SECONDS))
        val first = Phone(port)
        assertEquals("connected", event())
        first.send(Message.Hello(1, 44_100, 2, 1))
        assertEquals(Message.Welcome(1, 25, 150, "TV"), first.answer())
        assertEquals("hello 44100", event())

        first.send(Message.Ping(9, 123))
        val pong = first.answer() as Message.Pong
        assertEquals(9, pong.id)
        assertEquals(123L, pong.phoneClock)
        server.sendKey(Wire.KEY_NEXT)
        assertEquals(Message.Key(Wire.KEY_NEXT), first.answer())
        assertTrue(first.read() is Message.Stats)

        val second = Phone(port)
        assertEquals("disconnected", event())
        assertEquals("connected", event())
        assertEquals(null, first.answer())
        second.send(Message.Hello(1, 48_000, 2, 1))
        assertEquals(Message.Welcome(1, 25, 150, "TV"), second.answer())
        first.socket.close()
        second.socket.close()
    }

    @Test
    fun closesOnABrokenMessage() {
        server.start()
        val phone = Phone(checkNotNull(ports.poll(5, TimeUnit.SECONDS)))
        phone.socket.getOutputStream().write(ByteArray(8))
        assertEquals(null, phone.read())
        phone.socket.close()
    }
}
