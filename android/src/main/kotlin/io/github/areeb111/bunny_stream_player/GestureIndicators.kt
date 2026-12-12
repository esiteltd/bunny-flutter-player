package io.github.areeb111.bunny_stream_player

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.animation.LinearInterpolator
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import kotlin.math.abs
import kotlin.math.max

private fun View.dpF(value: Float): Float =
    TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, resources.displayMetrics)

/**
 * YouTube-like double-tap seek feedback: a translucent arc on the tapped side, a ripple that
 * grows from the finger, three animated chevrons and an "N seconds" label.
 */
@SuppressLint("ViewConstructor")
internal class SeekRippleView(context: Context) : View(context) {

    companion object {
        private const val ARC_ZONE_FRACTION = 0.4f
        private const val HIDE_DELAY_MS = 700L
        private const val RIPPLE_MS = 450L
        private const val CHEVRON_CYCLE_MS = 750L
    }

    private var side: Zone? = null
    private var totalSeconds = 0L
    private var tapX = 0f
    private var tapY = 0f
    private var rippleProgress = 1f
    private var chevronPhase = 0f

    private val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0x33FFFFFF }
    private val ripplePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
    private val chevronPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        style = Paint.Style.FILL
    }
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textAlign = Paint.Align.CENTER
        typeface = Typeface.DEFAULT_BOLD
        textSize = TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_SP, 13f, resources.displayMetrics,
        )
        setShadowLayer(dpF(2f), 0f, dpF(1f), 0x80000000.toInt())
    }
    private val clip = Path()
    private val chevron = Path()

    private val rippleAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = RIPPLE_MS
        addUpdateListener {
            rippleProgress = it.animatedValue as Float
            invalidate()
        }
    }
    private val chevronAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = CHEVRON_CYCLE_MS
        repeatCount = ValueAnimator.INFINITE
        interpolator = LinearInterpolator()
        addUpdateListener {
            chevronPhase = it.animatedValue as Float
            invalidate()
        }
    }
    private val hideRunnable = Runnable { fadeOut() }

    init {
        isClickable = false
        isFocusable = false
        visibility = GONE
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /** Shows (or updates) the feedback for one more step of a seek run. */
    fun show(zone: Zone, totalMs: Long, x: Float, y: Float) {
        if (zone == Zone.CENTER) return
        side = zone
        totalSeconds = abs(totalMs) / 1000L
        tapX = x
        tapY = y
        animate().cancel()
        alpha = 1f
        visibility = VISIBLE
        rippleAnimator.cancel()
        rippleAnimator.start()
        if (!chevronAnimator.isStarted) chevronAnimator.start()
        removeCallbacks(hideRunnable)
        postDelayed(hideRunnable, HIDE_DELAY_MS)
        invalidate()
    }

    fun hideNow() {
        removeCallbacks(hideRunnable)
        animate().cancel()
        stopAnimations()
        visibility = GONE
        side = null
    }

    private fun fadeOut() {
        animate().alpha(0f).setDuration(150L).withEndAction { hideNow() }.start()
    }

    private fun stopAnimations() {
        rippleAnimator.cancel()
        chevronAnimator.cancel()
    }

    override fun onDetachedFromWindow() {
        hideNow()
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        val zone = side ?: return
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        val zoneW = w * ARC_ZONE_FRACTION
        val r = GestureMath.arcRadius(zoneW, h)
        val cx = if (zone == Zone.LEFT) zoneW - r else w - zoneW + r
        val cy = h / 2f

        canvas.save()
        clip.reset()
        clip.addCircle(cx, cy, r, Path.Direction.CW)
        canvas.clipPath(clip)
        canvas.drawRect(0f, 0f, w, h, arcPaint)
        if (rippleProgress < 1f) {
            ripplePaint.alpha = (0x50 * (1f - rippleProgress)).toInt()
            canvas.drawCircle(tapX, tapY, max(zoneW, h) * (0.15f + rippleProgress), ripplePaint)
        }
        canvas.restore()

        // Chevrons + label, centered in the visible part of the arc.
        val centerX = if (zone == Zone.LEFT) zoneW / 2f else w - zoneW / 2f
        val size = dpF(9f)
        val gap = dpF(3f)
        val totalW = 3 * size + 2 * gap
        val chevronY = cy - dpF(10f)
        for (i in 0 until 3) {
            // Light them in sequence, in the direction of the seek.
            val index = if (zone == Zone.RIGHT) i else 2 - i
            val local = ((chevronPhase * 3f) - index).let { if (it < 0f) it + 3f else it }
            val a = if (local < 1f) 1f - local * 0.6f else 0.4f
            chevronPaint.alpha = (255 * a).toInt().coerceIn(60, 255)
            val left = centerX - totalW / 2f + i * (size + gap)
            chevron.reset()
            if (zone == Zone.RIGHT) {
                chevron.moveTo(left, chevronY - size / 2f)
                chevron.lineTo(left + size, chevronY)
                chevron.lineTo(left, chevronY + size / 2f)
            } else {
                chevron.moveTo(left + size, chevronY - size / 2f)
                chevron.lineTo(left, chevronY)
                chevron.lineTo(left + size, chevronY + size / 2f)
            }
            chevron.close()
            canvas.drawPath(chevron, chevronPaint)
        }
        val label = resources.getQuantityString(
            R.plurals.bunny_stream_player_seek_seconds,
            totalSeconds.toInt(),
            totalSeconds.toInt(),
        )
        canvas.drawText(label, centerX, chevronY + size + dpF(16f), textPaint)
    }
}

/** Small rounded pill with an icon and a progress bar, for brightness / volume swipes. */
@SuppressLint("ViewConstructor")
internal class LevelIndicatorView(context: Context) : LinearLayout(context) {

    companion object {
        private const val HIDE_DELAY_MS = 800L
    }

    private val icon = ImageView(context)
    private val bar = ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal).apply {
        max = 100
        isIndeterminate = false
        progressTintList = ColorStateList.valueOf(Color.WHITE)
        progressBackgroundTintList = ColorStateList.valueOf(0x4DFFFFFF)
    }
    private val hideRunnable = Runnable {
        animate().alpha(0f).setDuration(150L).withEndAction { visibility = GONE }.start()
    }

    init {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        visibility = GONE
        isClickable = false
        background = GradientDrawable().apply {
            setColor(0xB3000000.toInt())
            cornerRadius = dpF(18f)
        }
        val padH = dpF(14f).toInt()
        val padV = dpF(8f).toInt()
        setPadding(padH, padV, padH, padV)
        addView(icon, LayoutParams(dpF(20f).toInt(), dpF(20f).toInt()))
        addView(
            bar,
            LayoutParams(dpF(110f).toInt(), dpF(4f).toInt()).apply { marginStart = dpF(10f).toInt() },
        )
    }

    fun show(iconRes: Int, level: Float, description: String) {
        icon.setImageResource(iconRes)
        contentDescription = description
        bar.progress = (level.coerceIn(0f, 1f) * 100f).toInt()
        removeCallbacks(hideRunnable)
        animate().cancel()
        alpha = 1f
        visibility = VISIBLE
    }

    fun scheduleHide() {
        removeCallbacks(hideRunnable)
        postDelayed(hideRunnable, HIDE_DELAY_MS)
    }

    fun hideNow() {
        removeCallbacks(hideRunnable)
        animate().cancel()
        visibility = GONE
    }
}
