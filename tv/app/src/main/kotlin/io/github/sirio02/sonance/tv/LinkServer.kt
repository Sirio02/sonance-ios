package io.github.sirio02.sonance.tv

import java.io.IOException
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * The television's end of docs/design/tv-link.md: it listens, serves one phone at a time and lets a new one take its place.
 * Used once: `start`, then `stop`. No Android in here.
 */
class LinkServer(private val port: Int, private val handler: Handler) {

    /** Called on the threads of the link, for one connection at a time. */
    interface Handler {
        /** The port is open, or (null) it could not be opened and will be tried again. */
        fun listening(port: Int?)

        fun connected()

        /** A new stream. What comes back goes to the phone. */
        fun hello(message: Message.Hello): Message.Welcome

        /** Everything after the first `hello`, pings excepted. */
        fun received(message: Message)

        /** Once a second after `hello`. */
        fun stats(): Message.Stats?

        fun disconnected()
    }

    private val lock = Any()
    private var open = true
    private var server: ServerSocket? = null
    private var current: Connection? = null

    fun start() {
        thread(name = "link-accept") { accept() }
    }

    fun stop() {
        synchronized(lock) {
            open = false
            server?.closeQuietly()
            current?.close()
        }
    }

    fun sendKey(code: Int) {
        synchronized(lock) { current }?.send(Message.Key(code))
    }

    private fun isOpen() = synchronized(lock) { open }

    private fun accept() {
        while (isOpen()) {
            try {
                ServerSocket().use { socket ->
                    socket.reuseAddress = true
                    socket.bind(InetSocketAddress(port))
                    synchronized(lock) {
                        if (!open) return
                        server = socket
                    }
                    handler.listening(socket.localPort)
                    while (true) serve(socket.accept())
                }
            } catch (ignored: IOException) {
                if (isOpen()) {
                    handler.listening(null)
                    Thread.sleep(1000)
                }
            }
        }
    }

    private fun serve(socket: Socket) {
        synchronized(lock) { current }?.let {
            it.close()
            it.join()
        }
        val connection = Connection(socket)
        synchronized(lock) {
            if (!open) {
                socket.closeQuietly()
                return
            }
            current = connection
        }
        connection.start()
    }

    private inner class Connection(private val socket: Socket) {
        private val outbox = LinkedBlockingQueue<ByteArray>(64)
        private var reader: Thread? = null

        @Volatile
        private var greeted = false

        @Volatile
        private var closed = false

        fun start() {
            reader = thread(name = "link-read") { read() }
        }

        fun join() {
            reader?.join(3000)
        }

        fun close() {
            closed = true
            socket.closeQuietly()
        }

        /** Never waits: with a phone that does not read, messages are lost. */
        fun send(message: Message) {
            if (greeted) outbox.offer(Wire.encode(message))
        }

        private fun read() {
            handler.connected()
            try {
                socket.tcpNoDelay = true
                socket.soTimeout = SILENCE_MILLIS
                thread(name = "link-write") { write() }
                val input = socket.getInputStream()
                val bytes = ByteArray(16 * 1024)
                val decoder = Wire.Decoder()
                while (!closed) {
                    val count = input.read(bytes)
                    if (count < 0) break
                    decoder.feed(bytes, count) { if (!closed) receive(it) }
                }
            } catch (ignored: IOException) {
                // Gone, silent for too long, or not speaking this language: the same end.
            } finally {
                close()
                handler.disconnected()
            }
        }

        private fun receive(message: Message) {
            when (message) {
                is Message.Hello -> {
                    val welcome = handler.hello(message)
                    greeted = true
                    send(welcome)
                }
                is Message.Ping -> send(Message.Pong(message.id, message.phoneClock, System.nanoTime()))
                else -> if (greeted) handler.received(message) else throw WireException("hello comes first")
            }
        }

        private fun write() {
            try {
                val output = socket.getOutputStream()
                var nextStats = System.nanoTime() + STATS_NANOS
                while (!closed) {
                    val wait = nextStats - System.nanoTime()
                    if (wait > 0) {
                        outbox.poll(wait, TimeUnit.NANOSECONDS)?.let { output.write(it) }
                    } else {
                        nextStats = maxOf(nextStats + STATS_NANOS, System.nanoTime())
                        if (greeted) handler.stats()?.let { output.write(Wire.encode(it)) }
                    }
                }
            } catch (ignored: IOException) {
                close()
            }
        }
    }

    private fun java.io.Closeable.closeQuietly() {
        try {
            close()
        } catch (ignored: IOException) {
            // It was closing anyway.
        }
    }

    companion object {
        const val PORT = 47800

        /** The phone pings once a second: after this long without a byte it is gone. */
        private const val SILENCE_MILLIS = 10_000
        private const val STATS_NANOS = 1_000_000_000L
    }
}
