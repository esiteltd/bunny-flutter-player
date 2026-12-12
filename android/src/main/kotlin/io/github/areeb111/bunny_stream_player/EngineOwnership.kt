package io.github.areeb111.bunny_stream_player

/**
 * The Bunny Android SDK plays through one process-wide engine (`DefaultBunnyPlayer.getInstance`,
 * a singleton shared by every `BunnyStreamPlayer` view). The last view that loads a video takes
 * over the engine's single state-listener slot and output surface, and a view that goes away
 * calls `stop()` on the shared engine. Two players at once therefore cannot work: the older one
 * would freeze on a black frame without being told, and tearing it down later would stop the
 * newer one.
 *
 * This registry makes that explicit: whoever is about to start playback [claim]s the engine, and
 * the previous owner is told first ([Owner.onReplaced]) so it can tear its SDK view down *before*
 * the new one starts (the teardown stops the engine, which is harmless at that point).
 *
 * A *temporary* claim (the full-screen `BunnyPlayerActivity` opened by `play()`) suspends the
 * previous owner instead: it is told `onReplaced(temporary = true)` and gets
 * [Owner.onEngineReturned] when the temporary owner [release]s the engine. If somebody else claims
 * the engine in between, the suspended owner is told it was replaced for good.
 *
 * Main thread only.
 */
internal object EngineOwnership {
    interface Owner {
        /**
         * Another player is taking the engine. Release the SDK view now. [temporary] = the
         * full-screen player borrows it and [onEngineReturned] follows when it is done.
         */
        fun onReplaced(temporary: Boolean)

        /** The temporary owner that suspended this one released the engine. */
        fun onEngineReturned() = Unit
    }

    var current: Owner? = null
        private set

    /** The owner suspended by a temporary claim, waiting for [Owner.onEngineReturned]. */
    var suspended: Owner? = null
        private set

    fun claim(owner: Owner, temporary: Boolean = false) {
        val previous = current
        val waiting = suspended
        if (previous === owner) return
        current = owner
        if (temporary) {
            // Only one level: an owner already suspended by an earlier claim is replaced for good.
            suspended = previous
            if (waiting != null && waiting !== previous) waiting.onReplaced(temporary = false)
            previous?.onReplaced(temporary = true)
        } else {
            suspended = null
            previous?.onReplaced(temporary = false)
            if (waiting != null && waiting !== owner && waiting !== previous) {
                waiting.onReplaced(temporary = false)
            }
        }
    }

    fun isOwner(owner: Owner): Boolean = current === owner

    /** Gives the engine up; a suspended owner gets it back. */
    fun release(owner: Owner) {
        if (current !== owner) return
        current = null
        val waiting = suspended
        suspended = null
        waiting?.onEngineReturned()
    }

    /** [owner] goes away for good: release the engine and drop it from the waiting slot. */
    fun forget(owner: Owner) {
        if (suspended === owner) suspended = null
        if (current === owner) {
            current = null
            val waiting = suspended
            suspended = null
            waiting?.onEngineReturned()
        }
    }
}
