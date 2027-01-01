package io.github.sirio02.sonance.tv

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.view.Choreographer
import android.view.View

/** Turns the record's picture at every frame of the screen, and counts the frames it draws. */
class RecordView(context: Context, private val angleAt: (Long) -> Float) : View(context), Choreographer.FrameCallback {
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
    private val frame = RectF()
    private var own: Bitmap? = null // drawn here until the phone sends its own
    private var art: Bitmap? = null
    private var angle = 0f
    private var isRunning = false

    private var drawn = 0
    private var countedSince = 0L

    /** Measured over the last second. Read by other threads too. */
    @Volatile
    var framesPerSecond = 0f
        private set

    fun setArt(bitmap: Bitmap?) {
        art = bitmap
        invalidate()
    }

    fun start() {
        if (isRunning) return
        isRunning = true
        drawn = 0
        countedSince = System.nanoTime()
        Choreographer.getInstance().postFrameCallback(this)
    }

    fun stop() {
        isRunning = false
        framesPerSecond = 0f
        Choreographer.getInstance().removeFrameCallback(this)
    }

    override fun doFrame(frameTimeNanos: Long) {
        if (!isRunning) return
        angle = angleAt(frameTimeNanos)
        invalidate()
        val now = System.nanoTime()
        val elapsed = now - countedSince
        if (elapsed >= 1_000_000_000L) {
            framesPerSecond = (drawn * 1e9 / elapsed).toFloat()
            drawn = 0
            countedSince = now
        }
        Choreographer.getInstance().postFrameCallback(this)
    }

    override fun onSizeChanged(width: Int, height: Int, oldWidth: Int, oldHeight: Int) {
        val side = minOf(width - paddingLeft - paddingRight, height - paddingTop - paddingBottom)
        if (side <= 0) return
        val left = (width - side) / 2f
        val top = (height - side) / 2f
        frame.set(left, top, left + side, top + side)
        own = press(side)
    }

    override fun onDraw(canvas: Canvas) {
        drawn++
        val picture = art ?: own ?: return
        canvas.save()
        canvas.rotate(angle, frame.centerX(), frame.centerY())
        canvas.drawBitmap(picture, null, frame, paint)
        canvas.restore()
    }

    private fun press(side: Int): Bitmap {
        val bitmap = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val middle = side / 2f
        val pen = Paint(Paint.ANTI_ALIAS_FLAG)
        pen.color = Color.parseColor("#2A221E")
        canvas.drawCircle(middle, middle, middle - 1, pen)
        pen.style = Paint.Style.STROKE
        pen.strokeWidth = maxOf(1f, side / 400f)
        pen.color = Color.parseColor("#463A33")
        for (ring in 0..5) canvas.drawCircle(middle, middle, middle * (0.94f - ring * 0.1f), pen)
        pen.style = Paint.Style.FILL
        pen.color = Color.parseColor("#EFE7D9")
        canvas.drawCircle(middle, middle, middle * 0.34f, pen)
        // Away from the middle, so that the turning is seen.
        pen.color = Color.parseColor("#B4532A")
        canvas.drawCircle(middle, middle * 0.78f, middle * 0.06f, pen)
        pen.color = Color.parseColor("#18120F")
        canvas.drawCircle(middle, middle, middle * 0.03f, pen)
        return bitmap
    }
}
