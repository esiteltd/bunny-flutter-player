package io.github.areeb111.bunny_stream_player

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class GestureMathTest {

    @Test
    fun zoneFor_splitsAt35Percent() {
        assertEquals(Zone.LEFT, GestureMath.zoneFor(0f, 1000))
        assertEquals(Zone.LEFT, GestureMath.zoneFor(349f, 1000))
        assertEquals(Zone.CENTER, GestureMath.zoneFor(350f, 1000))
        assertEquals(Zone.CENTER, GestureMath.zoneFor(650f, 1000))
        assertEquals(Zone.RIGHT, GestureMath.zoneFor(651f, 1000))
        assertEquals(Zone.RIGHT, GestureMath.zoneFor(999f, 1000))
    }

    @Test
    fun zoneFor_zeroWidthIsCenter() {
        assertEquals(Zone.CENTER, GestureMath.zoneFor(10f, 0))
    }

    @Test
    fun isDoubleTap_requiresSameSideZoneWithinTimeoutAndSlop() {
        fun check(prevUpAt: Long?, prevZone: Zone?, now: Long, x: Float, zone: Zone) =
            GestureMath.isDoubleTap(prevUpAt, 100f, 100f, prevZone, now, x, 100f, zone, 300L, 50f)

        assertTrue(check(1_000L, Zone.LEFT, 1_200L, 110f, Zone.LEFT))
        assertFalse(check(null, Zone.LEFT, 1_200L, 110f, Zone.LEFT), "no previous tap")
        assertFalse(check(1_000L, Zone.LEFT, 1_301L, 110f, Zone.LEFT), "too late")
        assertFalse(check(1_000L, Zone.LEFT, 1_200L, 200f, Zone.LEFT), "too far")
        assertFalse(check(1_000L, Zone.LEFT, 1_200L, 110f, Zone.RIGHT), "other zone")
        assertFalse(check(1_000L, Zone.CENTER, 1_200L, 110f, Zone.CENTER), "center never seeks")
    }

    @Test
    fun inBottomBand() {
        assertTrue(GestureMath.inBottomBand(950f, 1000, 56f))
        assertFalse(GestureMath.inBottomBand(900f, 1000, 56f))
        assertFalse(GestureMath.inBottomBand(10f, 0, 56f))
    }

    private fun classify(
        dx: Float,
        dy: Float,
        zone: Zone,
        fullscreen: Boolean,
        swipe: Boolean = true,
        fullscreenSwipe: Boolean = true,
        levels: Boolean = true,
    ) = GestureMath.classifyDrag(dx, dy, 10f, zone, fullscreen, swipe, fullscreenSwipe, levels)

    @Test
    fun classifyDrag_undecidedInsideSlop() {
        assertNull(classify(3f, 5f, Zone.LEFT, fullscreen = true))
    }

    @Test
    fun classifyDrag_horizontalIsNotOurs() {
        assertEquals(DragKind.NONE, classify(40f, 10f, Zone.LEFT, fullscreen = true))
    }

    @Test
    fun classifyDrag_fullscreenZones() {
        assertEquals(DragKind.BRIGHTNESS, classify(0f, 30f, Zone.LEFT, fullscreen = true))
        assertEquals(DragKind.VOLUME, classify(0f, -30f, Zone.RIGHT, fullscreen = true))
        assertEquals(DragKind.FULLSCREEN_SWIPE, classify(0f, 30f, Zone.CENTER, fullscreen = true))
    }

    @Test
    fun classifyDrag_fullscreenWithoutLevelsOrFullscreenSwipe() {
        assertEquals(DragKind.NONE, classify(0f, 30f, Zone.LEFT, fullscreen = true, levels = false))
        assertEquals(
            DragKind.NONE,
            classify(0f, 30f, Zone.CENTER, fullscreen = true, fullscreenSwipe = false),
        )
    }

    @Test
    fun classifyDrag_inlineOnlySwipeUp() {
        assertEquals(DragKind.FULLSCREEN_SWIPE, classify(0f, -30f, Zone.LEFT, fullscreen = false))
        assertEquals(DragKind.NONE, classify(0f, 30f, Zone.LEFT, fullscreen = false))
        assertEquals(
            DragKind.NONE,
            classify(0f, -30f, Zone.LEFT, fullscreen = false, fullscreenSwipe = false),
        )
    }

    @Test
    fun classifyDrag_swipeGesturesOff() {
        assertEquals(DragKind.NONE, classify(0f, -30f, Zone.CENTER, fullscreen = false, swipe = false))
        assertEquals(DragKind.NONE, classify(0f, 30f, Zone.LEFT, fullscreen = true, swipe = false))
    }

    @Test
    fun fullscreenSwipeResult() {
        assertEquals(1, GestureMath.fullscreenSwipeResult(-100f, 56f, fullscreen = false))
        assertEquals(0, GestureMath.fullscreenSwipeResult(-40f, 56f, fullscreen = false))
        assertEquals(0, GestureMath.fullscreenSwipeResult(100f, 56f, fullscreen = false))
        assertEquals(-1, GestureMath.fullscreenSwipeResult(100f, 56f, fullscreen = true))
        assertEquals(0, GestureMath.fullscreenSwipeResult(-100f, 56f, fullscreen = true))
    }

    @Test
    fun levelAfterDrag_upIncreasesAndClamps() {
        assertEquals(0.75f, GestureMath.levelAfterDrag(0.5f, -100f, 400f))
        assertEquals(0.25f, GestureMath.levelAfterDrag(0.5f, 100f, 400f))
        assertEquals(1f, GestureMath.levelAfterDrag(0.9f, -1000f, 400f))
        assertEquals(0f, GestureMath.levelAfterDrag(0.1f, 1000f, 400f))
        assertEquals(0.5f, GestureMath.levelAfterDrag(0.5f, 100f, 0f))
    }

    @Test
    fun seekTarget_clamps() {
        assertEquals(20_000L, GestureMath.seekTarget(10_000L, 10_000L, 60_000L))
        assertEquals(0L, GestureMath.seekTarget(5_000L, -10_000L, 60_000L))
        assertEquals(60_000L, GestureMath.seekTarget(55_000L, 10_000L, 60_000L))
        assertEquals(70_000L, GestureMath.seekTarget(60_000L, 10_000L, 0L), "unknown duration")
    }

    @Test
    fun arcRadius_passesThroughEdgeCorners() {
        val zoneW = 400f
        val h = 600f
        val r = GestureMath.arcRadius(zoneW, h)
        // Circle center at (zoneW - r, h/2): the corners (0, 0) and (0, h) lie on it.
        val cx = zoneW - r
        val dist = kotlin.math.hypot(0f - cx, 0f - h / 2f)
        assertEquals(r, dist, 0.01f)
        assertEquals(0f, GestureMath.arcRadius(0f, h))
    }
}

internal class SeekAccumulatorTest {

    @Test
    fun stacksOnSameSideWithinWindow() {
        val acc = SeekAccumulator(stepMs = 10_000L, windowMs = 700L)
        assertEquals(10_000L, acc.register(Zone.RIGHT, 0L))
        assertTrue(acc.isActive(500L))
        assertEquals(10_000L, acc.register(Zone.RIGHT, 500L))
        assertEquals(10_000L, acc.register(Zone.RIGHT, 1_100L)) // 600 ms after the previous
        assertEquals(30_000L, acc.totalMs)
        assertEquals(Zone.RIGHT, acc.side)
    }

    @Test
    fun leftIsNegative() {
        val acc = SeekAccumulator(stepMs = 5_000L)
        assertEquals(-5_000L, acc.register(Zone.LEFT, 0L))
        assertEquals(-5_000L, acc.register(Zone.LEFT, 100L))
        assertEquals(-10_000L, acc.totalMs)
    }

    @Test
    fun windowExpiryStartsNewRun() {
        val acc = SeekAccumulator(stepMs = 10_000L, windowMs = 700L)
        acc.register(Zone.RIGHT, 0L)
        assertFalse(acc.isActive(701L))
        acc.register(Zone.RIGHT, 800L)
        assertEquals(10_000L, acc.totalMs)
    }

    @Test
    fun otherSideStartsNewRun() {
        val acc = SeekAccumulator(stepMs = 10_000L)
        acc.register(Zone.RIGHT, 0L)
        acc.register(Zone.RIGHT, 100L)
        assertEquals(-10_000L, acc.register(Zone.LEFT, 200L))
        assertEquals(-10_000L, acc.totalMs)
        assertEquals(Zone.LEFT, acc.side)
    }

    @Test
    fun resetAndInitialState() {
        val acc = SeekAccumulator(stepMs = 10_000L)
        assertFalse(acc.isActive(0L))
        acc.register(Zone.LEFT, 0L)
        acc.reset()
        assertFalse(acc.isActive(1L))
        assertEquals(0L, acc.totalMs)
        assertNull(acc.side)
    }

    @Test
    fun centerIsRejected() {
        assertFailsWith<IllegalArgumentException> {
            SeekAccumulator(stepMs = 10_000L).register(Zone.CENTER, 0L)
        }
    }
}
