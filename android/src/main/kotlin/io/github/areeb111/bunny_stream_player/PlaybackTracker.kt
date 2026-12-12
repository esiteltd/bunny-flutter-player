package io.github.areeb111.bunny_stream_player

/** The few engine reads/writes the tracker needs (implemented over `BunnyStreamPlayer`). */
internal interface PlayerProbe {
    fun durationMs(): Long
    fun positionMs(): Long
    fun isPlaying(): Boolean
    fun seekTo(positionMs: Long)
    fun pause()
}

/**
 * Turns polled engine state and play-state callbacks into the contract's events for one video:
 * `ready` once the duration is known, `playing` / `paused` on change, `progress` at most every
 * [progressIntervalMs] while playing and `completed` once. Also applies the start position (the
 * SDK's VOD `playVideo` has none) once the media is prepared, the same way BunnyPlayerActivity
 * does, and honors `autoPlay = false` (the SDK always starts playing).
 *
 * Main thread only. [emit] receives (event, positionMs, durationMs).
 */
internal class PlaybackTracker(
    private val probe: PlayerProbe,
    startPositionMs: Long?,
    autoPlay: Boolean,
    private val emit: (event: String, positionMs: Long?, durationMs: Long?) -> Unit,
    private val progressIntervalMs: Long = 1_000L,
    private val endToleranceMs: Long = 500L,
) {
    var pendingStartPositionMs: Long? = startPositionMs?.takeIf { it > 0L }
        private set
    var lastPositionMs: Long? = null
        private set
    var lastDurationMs: Long? = null
        private set
    var completed = false
        private set
    var isPlaying = false
        private set

    private var pauseOnStart = !autoPlay
    private var readyEmitted = false
    private var lastReportedPlaying: Boolean? = null
    private var lastProgressAt = Long.MIN_VALUE

    /** Best known position, including a start position that has not been applied yet. */
    val positionMs: Long? get() = pendingStartPositionMs ?: lastPositionMs

    fun onPlayingChanged(playing: Boolean, now: Long) {
        if (playing && maybePauseOnStart()) return
        if (playing) applyPendingStartPosition()
        readState()
        if (playing) maybeEmitReady()
        isPlaying = playing
        if (playing == lastReportedPlaying) return
        lastReportedPlaying = playing
        if (playing) {
            // `completed` stays set: it is sent once per loaded video, even after a replay.
            lastProgressAt = now
            emit("playing", lastPositionMs, lastDurationMs)
        } else if (!checkCompleted()) {
            emit("paused", positionMs, lastDurationMs)
        }
    }

    fun poll(now: Long) {
        val duration = probe.durationMs()
        if (duration > 0L) {
            if (maybePauseOnStart()) return
            applyPendingStartPosition()
        }
        readState()
        maybeEmitReady()
        val playing = probe.isPlaying()
        isPlaying = playing
        if (playing && (lastProgressAt == Long.MIN_VALUE || now - lastProgressAt >= progressIntervalMs)) {
            lastProgressAt = now
            emit("progress", lastPositionMs, lastDurationMs)
        }
        if (!playing) checkCompleted()
    }

    /**
     * The host already paused the engine before it started (`autoPlay = false`), so a later
     * `playing` is the user's and must not be paused again.
     */
    fun startPausedByHost() {
        pauseOnStart = false
    }

    /** `autoPlay = false`: the SDK starts playback by itself, so pause it as soon as it does. */
    private fun maybePauseOnStart(): Boolean {
        if (!pauseOnStart) return false
        if (probe.durationMs() <= 0L && !probe.isPlaying()) return false
        pauseOnStart = false
        probe.pause()
        applyPendingStartPosition()
        readState()
        maybeEmitReady()
        lastReportedPlaying = false
        isPlaying = false
        return true
    }

    private fun applyPendingStartPosition() {
        val start = pendingStartPositionMs ?: return
        val duration = probe.durationMs()
        if (duration <= 0L) return
        pendingStartPositionMs = null
        probe.seekTo(start.coerceAtMost(duration - 1_000L).coerceAtLeast(0L))
    }

    private fun readState() {
        val duration = probe.durationMs()
        if (duration <= 0L) return
        lastDurationMs = duration
        // Don't report 0 while a start seek is still pending.
        if (pendingStartPositionMs == null) {
            lastPositionMs = probe.positionMs().coerceIn(0L, duration)
        }
    }

    private fun maybeEmitReady() {
        if (readyEmitted) return
        val duration = lastDurationMs ?: return
        readyEmitted = true
        emit("ready", positionMs, duration)
    }

    /** Emits `completed` once per video when playback has reached the end. */
    private fun checkCompleted(): Boolean {
        val pos = lastPositionMs ?: return false
        val dur = lastDurationMs ?: return false
        if (dur <= 0L || pos < dur - endToleranceMs) return false
        if (!completed) {
            completed = true
            emit("completed", pos, dur)
        }
        return true
    }
}
