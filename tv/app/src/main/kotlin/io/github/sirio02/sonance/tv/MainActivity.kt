package io.github.sirio02.sonance.tv

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import java.util.Locale

/** The trial's screen (ADR 0070): the record on the left, the numbers on the right. Everything lives while it is in front. */
class MainActivity : Activity() {
    private val clock = Handler(Looper.getMainLooper())
    private lateinit var record: RecordView
    private lateinit var numbers: TextView
    private var television: Television? = null
    private var server: LinkServer? = null
    private var announcer: Announcer? = null

    private val refresh = object : Runnable {
        override fun run() {
            numbers.text = report()
            clock.postDelayed(this, 500)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        record = RecordView(this) { nanos -> television?.sound?.recordAngle(nanos) ?: 0f }
        numbers = TextView(this).apply {
            typeface = Typeface.MONOSPACE
            gravity = Gravity.CENTER_VERTICAL
            setTextColor(Color.parseColor("#EFE7D9"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
        }
        val edge = (48 * resources.displayMetrics.density).toInt()
        val page = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(Color.parseColor("#18120F"))
            setPadding(edge, edge / 2, edge, edge / 2)
            addView(record, half())
            addView(numbers, half().apply { leftMargin = edge })
        }
        setContentView(page)
        @Suppress("DEPRECATION")
        page.systemUiVisibility = View.SYSTEM_UI_FLAG_FULLSCREEN or
            View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
    }

    private fun half() = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f)

    override fun onStart() {
        super.onStart()
        val television = Television(
            showArt = { bitmap -> runOnUiThread { record.setArt(bitmap) } },
            framesPerSecond = { record.framesPerSecond },
        )
        this.television = television
        server = LinkServer(LinkServer.PORT, television).also { it.start() }
        announcer = Announcer(this).also { it.start(LinkServer.PORT) }
        record.start()
        clock.post(refresh)
    }

    override fun onStop() {
        clock.removeCallbacks(refresh)
        record.stop()
        announcer?.stop()
        server?.stop()
        television?.close()
        announcer = null
        server = null
        television = null
        super.onStop()
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        val key = when (keyCode) {
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_MEDIA_PLAY,
            KeyEvent.KEYCODE_MEDIA_PAUSE -> Wire.KEY_PLAY_PAUSE
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD,
            KeyEvent.KEYCODE_MEDIA_NEXT -> Wire.KEY_NEXT
            KeyEvent.KEYCODE_MEDIA_REWIND,
            KeyEvent.KEYCODE_MEDIA_PREVIOUS -> Wire.KEY_PREVIOUS
            else -> return super.onKeyDown(keyCode, event)
        }
        if (event.repeatCount == 0) server?.sendKey(key)
        return true
    }

    private fun report(): String {
        val television = television ?: return ""
        val device = "${Build.MODEL}, API ${Build.VERSION.SDK_INT}"
        val sound = television.sound
        if (sound == null) {
            val port = television.port?.toString() ?: "non disponibile, riprovo"
            val state = if (television.isConnected) "Telefono collegato, attendo il suono" else "In attesa del telefono"
            return listOf(
                state,
                "",
                "Indirizzo   ${announcer?.address() ?: "nessuna rete"}",
                "Porta       $port",
                "Annuncio    ${announcer?.status ?: ""}",
                "",
                "Quadri/s    ${decimal(record.framesPerSecond)}",
                device,
            ).joinToString("\n")
        }
        val counts = sound.queue.counts()
        val track = sound.trackUnderruns
        return listOf(
            "Telefono collegato",
            "",
            "Frequenza   ${sound.rate} Hz",
            "Riserva     ${counts.buffered * 1000L / sound.rate} ms su ${Sound.TARGET_MILLIS}",
            "Uscita      ${sound.trackFrames * 1000L / sound.rate} ms",
            "Vuoti       ${counts.underruns + track} (rete ${counts.underruns}, uscita $track)",
            "Tolti       ${counts.dropped}",
            "Aggiunti    ${counts.inserted}",
            "Quadri/s    ${decimal(record.framesPerSecond)}",
            device,
            sound.failure?.let { "\nErrore: $it" } ?: "",
        ).joinToString("\n")
    }

    private fun decimal(value: Float) = String.format(Locale.ITALY, "%.1f", value)
}
