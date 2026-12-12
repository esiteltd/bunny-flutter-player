package io.github.areeb111.bunny_stream_player

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class PlaybackTrackerTest {

    private class FakeProbe : PlayerProbe {
        var duration = 0L
        var position = 0L
        var playing = false
        val seeks = mutableListOf<Long>()
        var pauses = 0
        override fun durationMs() = duration
        override fun positionMs() = position
        override fun isPlaying() = playing
        override fun seekTo(positionMs: Long) {
            seeks += positionMs
            position = positionMs
        }
        override fun pause() {
            pauses++
            playing = false
        }
    }

    private val events = mutableListOf<Triple<String, Long?, Long?>>()
    private fun names() = events.map { it.first }

    private fun tracker(probe: FakeProbe, start: Long? = null, autoPlay: Boolean = true) =
        PlaybackTracker(probe, start, autoPlay, { e, p, d -> events += Triple(e, p, d) })

    @Test
    fun readyOnceDurationKnown_thenPlayingAndThrottledProgress() {
        val probe = FakeProbe()
        val t = tracker(probe)
        t.poll(0L)
        assertTrue(events.isEmpty())

        probe.duration = 60_000L
        probe.playing = true
        t.onPlayingChanged(true, 100L)
        assertEquals(listOf("ready", "playing"), names())

        probe.position = 1_000L
        t.poll(600L) // < 1 s after `playing`
        t.poll(1_100L)
        t.poll(1_500L)
        t.poll(2_200L)
        assertEquals(listOf("ready", "playing", "progress", "progress"), names())
    }

    @Test
    fun startPositionAppliedOnceDurationKnown_andReportedMeanwhile() {
        val probe = FakeProbe()
        val t = tracker(probe, start = 30_000L)
        assertEquals(30_000L, t.positionMs)
        t.poll(0L)
        assertTrue(probe.seeks.isEmpty())

        probe.duration = 60_000L
        t.poll(250L)
        assertEquals(listOf(30_000L), probe.seeks)
        assertNull(t.pendingStartPositionMs)
        assertEquals(30_000L, t.lastPositionMs)
        assertEquals(Triple("ready", 30_000L, 60_000L), events.first())
    }

    @Test
    fun startPositionClampedBeforeEnd() {
        val probe = FakeProbe().apply { duration = 10_000L }
        tracker(probe, start = 99_000L).poll(0L)
        assertEquals(listOf(9_000L), probe.seeks)
    }

    @Test
    fun completedOncePerVideo_evenAfterReplay() {
        val probe = FakeProbe().apply { duration = 10_000L; playing = true }
        val t = tracker(probe)
        t.onPlayingChanged(true, 0L)
        probe.position = 10_000L
        probe.playing = false
        t.onPlayingChanged(false, 100L)
        t.poll(200L)
        assertEquals(1, names().count { it == "completed" })
        assertEquals(0, names().count { it == "paused" })

        // Replay to the end again.
        probe.position = 0L
        probe.playing = true
        t.onPlayingChanged(true, 300L)
        probe.position = 10_000L
        probe.playing = false
        t.onPlayingChanged(false, 400L)
        assertEquals(1, names().count { it == "completed" })
    }

    @Test
    fun pausedMidVideo() {
        val probe = FakeProbe().apply { duration = 10_000L; playing = true }
        val t = tracker(probe)
        t.onPlayingChanged(true, 0L)
        probe.position = 4_000L
        probe.playing = false
        t.onPlayingChanged(false, 100L)
        assertEquals(listOf("ready", "playing", "paused"), names())
        assertEquals(4_000L, events.last().second)
    }

    @Test
    fun autoPlayFalsePausesAsSoonAsTheSdkStarts() {
        val probe = FakeProbe()
        val t = tracker(probe, start = 5_000L, autoPlay = false)
        probe.duration = 60_000L
        probe.playing = true
        t.onPlayingChanged(true, 0L)
        assertEquals(1, probe.pauses)
        assertEquals(listOf(5_000L), probe.seeks)
        assertEquals(listOf("ready"), names())

        // Later play by the user is reported normally.
        probe.playing = true
        t.onPlayingChanged(true, 1_000L)
        assertEquals(listOf("ready", "playing"), names())
        assertEquals(1, probe.pauses)
    }
}

internal class PlaybackTrackerHostPauseTest {
    @Test
    fun userPlayAfterHostPausedIsNotPausedAgain() {
        var pauses = 0
        val probe = object : PlayerProbe {
            var playing = false
            override fun durationMs() = 60_000L
            override fun positionMs() = 0L
            override fun isPlaying() = playing
            override fun seekTo(positionMs: Long) = Unit
            override fun pause() { pauses++ }
        }
        val names = mutableListOf<String>()
        val t = PlaybackTracker(probe, null, autoPlay = false, emit = { e, _, _ -> names += e })
        t.startPausedByHost()
        probe.playing = true
        t.onPlayingChanged(true, 0L)
        assertEquals(0, pauses)
        assertEquals(listOf("ready", "playing"), names)
    }
}
