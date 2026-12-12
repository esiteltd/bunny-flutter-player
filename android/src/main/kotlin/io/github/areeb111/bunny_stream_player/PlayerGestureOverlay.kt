package io.github.areeb111.bunny_stream_player

import android.content.Context
import android.graphics.Color
import android.graphics.Rect
import android.media.AudioManager
import android.os.SystemClock
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.widget.FrameLayout
import androidx.media3.ui.PlayerView
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Container that hosts the SDK's player view and adds YouTube-style gestures on top of it,
 * without taking touches the SDK's own controls need:
 *
 * - It never consumes a touch that starts on a visible SDK control (any small clickable view,
 *   e.g. play / replay / forward / settings buttons) or on the SDK's bottom control bar
 *   (`exo_bottom_bar`, which holds the seek bar). If that bar cannot be found, the bottom 56 dp
 *   are excluded instead.
 * - It only *observes* touches through [onInterceptTouchEvent] until it recognizes one of its own
 *   gestures, so single taps (show / hide controls) and seek-bar drags reach the SDK unchanged.
 *
 * Gestures:
 * - Double tap on the left / right [GestureMath.SIDE_ZONE_FRACTION] of the view seeks by
 *   -/+ [seekStepMs]. Further taps on the same side within 700 ms stack (+10, +20, ...).
 * - Vertical swipe in the center zone while [fullscreen]: down = exit fullscreen. Swipe up anywhere
 *   while inline = enter fullscreen (only when [fullscreenSwipe] is on).
 * - While [fullscreen] (and [levelGestures] on): vertical drag on the left zone changes the window
 *   brightness, on the right zone the media volume, each with a small indicator.
 *
 * Double-tap detection is done here rather than with [android.view.GestureDetector], because the
 * stacking taps of a seek run (single taps that must be swallowed before the SDK sees them) and
 * the per-zone rules don't fit its callbacks; the timeouts and slops are the same
 * [ViewConfiguration] values it uses.
 */
internal class PlayerGestureOverlay(context: Context) : FrameLayout(context) {

    interface Host {
        /**
         * One double-tap seek step of [stepMs] (signed). [totalMs] is the running total of the
         * current streak (+10000, +20000, ...). The host seeks and reports it.
         */
        fun onSeekStep(stepMs: Long, totalMs: Long)

        /** A fullscreen swipe: `true` = enter (swipe up inline), `false` = exit (swipe down). */
        fun onFullscreenSwipe(enter: Boolean)

        /** The SDK's player view (a media3 [PlayerView]), or `null` when none is showing. */
        fun playerView(): PlayerView?

        /** Window whose brightness the brightness swipe changes. */
        fun window(): Window?
    }

    private enum class Mode { IDLE, WATCHING, IGNORED, SEEK_TAP, DRAG }

    var host: Host? = null
    var doubleTapSeek = true
    var seekStepMs = PlayerViewParams.DEFAULT_SEEK_STEP_MS
        set(value) {
            field = value
            accumulator = SeekAccumulator(value)
        }
    var swipeGestures = true

    /** Swipe up / down to enter / exit fullscreen (off inside the full-screen Activity). */
    var fullscreenSwipe = true

    /** Brightness / volume drags (only while [fullscreen]). */
    var levelGestures = true

    var fullscreen = false
        set(value) {
            if (field == value) return
            field = value
            if (!value) {
                resetBrightness()
                levelIndicator.hideNow()
            }
        }

    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop.toFloat()
    private val doubleTapSlop = ViewConfiguration.get(context).scaledDoubleTapSlop.toFloat()
    private val doubleTapTimeout = ViewConfiguration.getDoubleTapTimeout().toLong()

    private var accumulator = SeekAccumulator(seekStepMs)
    private val rippleView = SeekRippleView(context)
    private val levelIndicator = LevelIndicatorView(context)
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager

    private var mode = Mode.IDLE
    private var downX = 0f
    private var downY = 0f
    private var downZone = Zone.CENTER
    private var moved = false
    private var dragKind = DragKind.NONE
    private var dragStartLevel = 0f

    // Last completed single tap (for double-tap detection).
    private var lastTapUpAt: Long? = null
    private var lastTapX = 0f
    private var lastTapY = 0f
    private var lastTapZone: Zone? = null

    private var brightnessChanged = false
    private val tmpRect = Rect()

    init {
        setBackgroundColor(Color.BLACK)
        addView(rippleView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(
            levelIndicator,
            LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
                gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                topMargin = dp(24f).toInt()
            },
        )
    }

    /** Adds the SDK player view below the gesture feedback views. */
    fun setContent(view: View?) {
        for (i in childCount - 1 downTo 0) {
            val child = getChildAt(i)
            if (child !== rippleView && child !== levelIndicator) removeViewAt(i)
        }
        if (view != null) {
            addView(view, 0, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        }
        resetGesture()
    }

    fun release() {
        resetGesture()
        rippleView.hideNow()
        levelIndicator.hideNow()
        resetBrightness()
    }

    // region Touch handling

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean = process(ev)

    override fun onTouchEvent(ev: MotionEvent): Boolean {
        process(ev)
        // Nobody below wanted the touch (or we took it over): keep receiving the gesture so that
        // taps can still be counted for double-tap detection.
        return true
    }

    override fun requestDisallowInterceptTouchEvent(disallowIntercept: Boolean) {
        // A child (the seek bar while scrubbing) asked us to keep out: stop watching this gesture.
        if (disallowIntercept && mode == Mode.WATCHING) mode = Mode.IGNORED
        super.requestDisallowInterceptTouchEvent(disallowIntercept)
    }

    /** Returns `true` when this gesture is (now) ours. */
    private fun process(ev: MotionEvent): Boolean {
        val now = SystemClock.uptimeMillis()
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> return onDown(ev, now)
            MotionEvent.ACTION_POINTER_DOWN -> {
                // Multi-touch (pinch etc.) is not ours.
                if (mode == Mode.WATCHING) mode = Mode.IGNORED
                return mode == Mode.SEEK_TAP || mode == Mode.DRAG
            }
            MotionEvent.ACTION_MOVE -> return onMove(ev)
            MotionEvent.ACTION_UP -> return onUp(ev, now)
            MotionEvent.ACTION_CANCEL -> {
                val ours = mode == Mode.SEEK_TAP || mode == Mode.DRAG
                if (mode == Mode.DRAG) endDrag(ev, cancelled = true)
                mode = Mode.IDLE
                return ours
            }
        }
        return mode == Mode.SEEK_TAP || mode == Mode.DRAG
    }

    private fun onDown(ev: MotionEvent, now: Long): Boolean {
        downX = ev.x
        downY = ev.y
        moved = false
        dragKind = DragKind.NONE
        downZone = GestureMath.zoneFor(ev.x, width)

        // Checked before the control hit-test on purpose: the first tap of a double tap usually
        // brings the SDK controls up (or the controls are still fading out during a seek run), so
        // the second tap may land on a button that was not there when the gesture began. The first
        // tap itself was only counted if it did not start on a control.
        if (doubleTapSeek && downZone != Zone.CENTER && host?.playerView() != null) {
            val inRun = accumulator.isActive(now)
            val doubleTap = GestureMath.isDoubleTap(
                lastTapUpAt, lastTapX, lastTapY, lastTapZone,
                now, ev.x, ev.y, downZone,
                doubleTapTimeout, doubleTapSlop,
            )
            if (inRun || doubleTap) {
                mode = Mode.SEEK_TAP
                lastTapUpAt = null
                seekStep(downZone, ev.x, ev.y, now)
                return true
            }
        }
        if (downZone == Zone.CENTER) accumulator.reset()

        if (isOnControl(ev.x, ev.y)) {
            mode = Mode.IGNORED
            lastTapUpAt = null
            accumulator.reset()
            return false
        }
        mode = Mode.WATCHING
        return false
    }

    private fun onMove(ev: MotionEvent): Boolean {
        when (mode) {
            Mode.WATCHING -> {
                val dx = ev.x - downX
                val dy = ev.y - downY
                if (!moved && (dx * dx + dy * dy) > touchSlop * touchSlop) moved = true
                val kind = GestureMath.classifyDrag(
                    dx, dy, touchSlop, downZone, fullscreen,
                    swipeGestures, fullscreenSwipe, levelGestures,
                ) ?: return false
                if (kind == DragKind.NONE) {
                    mode = Mode.IGNORED
                    return false
                }
                startDrag(kind)
                return true
            }
            Mode.DRAG -> {
                updateDrag(ev)
                return true
            }
            Mode.SEEK_TAP -> return true
            else -> return false
        }
    }

    private fun onUp(ev: MotionEvent, now: Long): Boolean {
        val result = when (mode) {
            Mode.WATCHING -> {
                if (!moved) {
                    lastTapUpAt = now
                    lastTapX = ev.x
                    lastTapY = ev.y
                    lastTapZone = downZone
                } else {
                    lastTapUpAt = null
                }
                false
            }
            Mode.DRAG -> {
                endDrag(ev, cancelled = false)
                true
            }
            Mode.SEEK_TAP -> true
            else -> {
                lastTapUpAt = null
                false
            }
        }
        mode = Mode.IDLE
        return result
    }

    private fun resetGesture() {
        mode = Mode.IDLE
        lastTapUpAt = null
        accumulator.reset()
    }

    /**
     * True when the touch starts on something the SDK must keep: its bottom bar (seek bar and
     * buttons) while visible, or any small clickable control.
     */
    private fun isOnControl(x: Float, y: Float): Boolean {
        val playerView = host?.playerView() ?: return false
        val bar: View? = playerView.findViewById(androidx.media3.ui.R.id.exo_bottom_bar)
        if (bar == null) {
            if (GestureMath.inBottomBand(y, height, dp(56f))) return true
        } else if (bar.isShown && bar.height > 0 && isDescendant(bar)) {
            tmpRect.set(0, 0, bar.width, bar.height)
            offsetDescendantRectToMyCoords(bar, tmpRect)
            if (y >= tmpRect.top - dp(8f)) return true
        }
        return hitsSmallClickable(playerView, x, y)
    }

    private fun hitsSmallClickable(group: ViewGroup, x: Float, y: Float): Boolean {
        val maxArea = width.toLong() * height.toLong() / 2L
        for (i in group.childCount - 1 downTo 0) {
            val child = group.getChildAt(i)
            if (!child.isShown || child.width == 0 || child.height == 0) continue
            tmpRect.set(0, 0, child.width, child.height)
            offsetDescendantRectToMyCoords(child, tmpRect)
            if (!tmpRect.contains(x.toInt(), y.toInt())) continue
            val area = child.width.toLong() * child.height.toLong()
            if (child.isClickable && area < maxArea) return true
            if (child is ViewGroup && hitsSmallClickable(child, x, y)) return true
        }
        return false
    }

    private fun isDescendant(view: View): Boolean {
        var parent = view.parent
        while (parent != null) {
            if (parent === this) return true
            parent = parent.parent
        }
        return false
    }

    // endregion

    // region Double-tap seek

    private fun seekStep(zone: Zone, x: Float, y: Float, now: Long) {
        val delta = accumulator.register(zone, now)
        host?.playerView()?.hideController()
        rippleView.show(zone, accumulator.totalMs, x, y)
        host?.onSeekStep(delta, accumulator.totalMs)
    }

    // endregion

    // region Drags

    private fun startDrag(kind: DragKind) {
        mode = Mode.DRAG
        dragKind = kind
        lastTapUpAt = null
        accumulator.reset()
        when (kind) {
            DragKind.BRIGHTNESS -> {
                dragStartLevel = currentBrightness()
                showBrightness(dragStartLevel)
            }
            DragKind.VOLUME -> {
                dragStartLevel = currentVolume()
                showVolume(dragStartLevel)
            }
            else -> Unit
        }
    }

    private fun updateDrag(ev: MotionEvent) {
        val dy = ev.y - downY
        val span = max(height * 0.8f, dp(200f))
        when (dragKind) {
            DragKind.BRIGHTNESS -> {
                val level = GestureMath.levelAfterDrag(dragStartLevel, dy, span)
                setBrightness(level)
                showBrightness(level)
            }
            DragKind.VOLUME -> {
                val level = GestureMath.levelAfterDrag(dragStartLevel, dy, span)
                setVolume(level)
                showVolume(level)
            }
            else -> Unit
        }
    }

    private fun endDrag(ev: MotionEvent, cancelled: Boolean) {
        when (dragKind) {
            DragKind.BRIGHTNESS, DragKind.VOLUME -> levelIndicator.scheduleHide()
            DragKind.FULLSCREEN_SWIPE -> if (!cancelled) {
                val threshold = max(dp(56f), height * 0.12f)
                when (GestureMath.fullscreenSwipeResult(ev.y - downY, threshold, fullscreen)) {
                    1 -> host?.onFullscreenSwipe(true)
                    -1 -> host?.onFullscreenSwipe(false)
                }
            }
            DragKind.NONE -> Unit
        }
        dragKind = DragKind.NONE
    }

    private fun currentBrightness(): Float {
        val window = host?.window() ?: return 0.5f
        val value = window.attributes.screenBrightness
        if (value >= 0f) return value
        return try {
            Settings.System.getInt(context.contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255f
        } catch (_: Exception) {
            0.5f
        }
    }

    private fun setBrightness(level: Float) {
        val window = host?.window() ?: return
        val attrs = window.attributes
        attrs.screenBrightness = level.coerceIn(0.01f, 1f)
        window.attributes = attrs
        brightnessChanged = true
    }

    /** Hands brightness back to the system setting (leaving fullscreen, release). */
    fun resetBrightness() {
        if (!brightnessChanged) return
        brightnessChanged = false
        val window = host?.window() ?: return
        val attrs = window.attributes
        attrs.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
        window.attributes = attrs
    }

    private fun currentVolume(): Float {
        val am = audioManager ?: return 0f
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return 0f
        return am.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() / max
    }

    private fun setVolume(level: Float) {
        val am = audioManager ?: return
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return
        val index = (level * max).roundToInt().coerceIn(0, max)
        if (index == am.getStreamVolume(AudioManager.STREAM_MUSIC)) return
        try {
            am.setStreamVolume(AudioManager.STREAM_MUSIC, index, 0)
        } catch (_: SecurityException) {
            // Do Not Disturb can refuse volume changes.
        }
    }

    private fun showBrightness(level: Float) {
        levelIndicator.show(
            R.drawable.bunny_stream_player_ic_brightness,
            level,
            context.getString(R.string.bunny_stream_player_brightness),
        )
    }

    private fun showVolume(level: Float) {
        // Show the real (stepped) volume, not the finger position.
        val shown = if (audioManager != null) currentVolume() else level
        levelIndicator.show(
            if (shown <= 0f) R.drawable.bunny_stream_player_ic_volume_off
            else R.drawable.bunny_stream_player_ic_volume,
            shown,
            context.getString(R.string.bunny_stream_player_volume),
        )
    }

    // endregion

    private fun dp(value: Float): Float =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, resources.displayMetrics)
}
