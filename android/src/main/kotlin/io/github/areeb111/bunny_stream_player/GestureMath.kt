package io.github.areeb111.bunny_stream_player

import kotlin.math.abs
import kotlin.math.hypot

/** Horizontal zone of the player a touch landed in. */
internal enum class Zone { LEFT, CENTER, RIGHT }

/** What a vertical drag does, decided once the drag passes the touch slop. */
internal enum class DragKind { NONE, BRIGHTNESS, VOLUME, FULLSCREEN_SWIPE }

/**
 * Pure gesture geometry and bookkeeping, kept free of Android types so it can be unit tested.
 */
internal object GestureMath {
    /** Left / right zone width as a fraction of the view width (double-tap seek). */
    const val SIDE_ZONE_FRACTION = 0.35f

    fun zoneFor(x: Float, width: Int): Zone {
        if (width <= 0) return Zone.CENTER
        val left = width * SIDE_ZONE_FRACTION
        val right = width - left
        return when {
            x < left -> Zone.LEFT
            x > right -> Zone.RIGHT
            else -> Zone.CENTER
        }
    }

    /**
     * True when a second tap at ([x], [y], [zone]) at [now] completes a double tap with the
     * previous tap that ended at [prevUpAt] (`null` when there is none).
     */
    fun isDoubleTap(
        prevUpAt: Long?,
        prevX: Float,
        prevY: Float,
        prevZone: Zone?,
        now: Long,
        x: Float,
        y: Float,
        zone: Zone,
        timeoutMs: Long,
        slopPx: Float,
    ): Boolean {
        if (prevUpAt == null || prevZone == null) return false
        if (zone == Zone.CENTER || zone != prevZone) return false
        if (now - prevUpAt > timeoutMs) return false
        return hypot(x - prevX, y - prevY) <= slopPx
    }

    /** True when the touch at [y] lies in the excluded bottom band of [heightPx] px. */
    fun inBottomBand(y: Float, viewHeight: Int, bandPx: Float): Boolean =
        viewHeight > 0 && y >= viewHeight - bandPx

    /**
     * Decides what a drag of ([dx], [dy]) from a touch in [zone] means, or returns `null` while it
     * is still undecided (inside the slop, or not mostly vertical).
     */
    fun classifyDrag(
        dx: Float,
        dy: Float,
        slopPx: Float,
        zone: Zone,
        fullscreen: Boolean,
        swipeGestures: Boolean,
        fullscreenSwipe: Boolean,
        levelGestures: Boolean,
    ): DragKind? {
        if (abs(dy) < slopPx && abs(dx) < slopPx) return null
        // Mostly horizontal: not ours.
        if (abs(dy) <= abs(dx)) return DragKind.NONE
        if (!swipeGestures) return DragKind.NONE
        if (fullscreen) {
            return when (zone) {
                Zone.LEFT -> if (levelGestures) DragKind.BRIGHTNESS else DragKind.NONE
                Zone.RIGHT -> if (levelGestures) DragKind.VOLUME else DragKind.NONE
                Zone.CENTER -> if (fullscreenSwipe) DragKind.FULLSCREEN_SWIPE else DragKind.NONE
            }
        }
        // Inline: only an upward swipe means something (enter fullscreen).
        return if (fullscreenSwipe && dy < 0) DragKind.FULLSCREEN_SWIPE else DragKind.NONE
    }

    /**
     * Fullscreen swipe result once the finger is lifted after moving [dy] px:
     * +1 = enter fullscreen, -1 = exit fullscreen, 0 = nothing.
     */
    fun fullscreenSwipeResult(dy: Float, thresholdPx: Float, fullscreen: Boolean): Int = when {
        !fullscreen && dy <= -thresholdPx -> 1
        fullscreen && dy >= thresholdPx -> -1
        else -> 0
    }

    /**
     * New 0..1 level after dragging [dyPx] (negative = up = louder / brighter) from [start],
     * where a drag over [spanPx] px covers the full range.
     */
    fun levelAfterDrag(start: Float, dyPx: Float, spanPx: Float): Float {
        if (spanPx <= 0f) return start.coerceIn(0f, 1f)
        return (start - dyPx / spanPx).coerceIn(0f, 1f)
    }

    /** Clamped seek target. [durationMs] <= 0 means unknown (only the lower bound applies). */
    fun seekTarget(positionMs: Long, deltaMs: Long, durationMs: Long): Long {
        val target = (positionMs + deltaMs).coerceAtLeast(0L)
        return if (durationMs > 0L) target.coerceAtMost(durationMs) else target
    }

    /**
     * Radius of the circle whose right-most point sits at [zoneWidth] from the edge and which
     * passes through both corners of that edge of a view [height] tall (the YouTube-like arc).
     */
    fun arcRadius(zoneWidth: Float, height: Float): Float {
        if (zoneWidth <= 0f) return 0f
        return (height * height / 4f + zoneWidth * zoneWidth) / (2f * zoneWidth)
    }
}

/**
 * Stacks consecutive double-tap seeks: taps on the same side within [windowMs] of the previous
 * one add another step (+10 s, +20 s, ...). A tap on the other side starts a new run.
 */
internal class SeekAccumulator(
    private val stepMs: Long,
    private val windowMs: Long = DEFAULT_WINDOW_MS,
) {
    companion object {
        const val DEFAULT_WINDOW_MS = 700L
    }

    var side: Zone? = null
        private set
    var totalMs: Long = 0L
        private set
    private var lastTapAt: Long = Long.MIN_VALUE

    fun isActive(now: Long): Boolean =
        side != null && now - lastTapAt <= windowMs

    /** Registers one seek step on [zone] (LEFT / RIGHT) and returns its signed delta. */
    fun register(zone: Zone, now: Long): Long {
        require(zone != Zone.CENTER) { "seek taps are LEFT or RIGHT" }
        if (!isActive(now) || zone != side) {
            side = zone
            totalMs = 0L
        }
        val delta = if (zone == Zone.LEFT) -stepMs else stepMs
        totalMs += delta
        lastTapAt = now
        return delta
    }

    fun reset() {
        side = null
        totalMs = 0L
        lastTapAt = Long.MIN_VALUE
    }
}
