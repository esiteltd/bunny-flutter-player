package io.github.areeb111.bunny_stream_player

import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class EngineOwnershipTest {

    private class Recorder(val log: MutableList<String>, val name: String) : EngineOwnership.Owner {
        override fun onReplaced(temporary: Boolean) {
            // The new owner is already registered when the old one is told.
            val now = (EngineOwnership.current as? Recorder)?.name
            log += if (temporary) "$name suspended (current=$now)" else "$name replaced (current=$now)"
        }

        override fun onEngineReturned() {
            log += "$name returned"
        }
    }

    private val log = mutableListOf<String>()
    private val a = Recorder(log, "a")
    private val b = Recorder(log, "b")
    private val full = Recorder(log, "full")

    @AfterTest
    fun cleanUp() {
        listOf(a, b, full).forEach { EngineOwnership.forget(it) }
    }

    @Test
    fun newestWinsAndOldIsTold() {
        EngineOwnership.claim(a)
        EngineOwnership.claim(a) // re-claim is a no-op
        assertTrue(log.isEmpty())
        EngineOwnership.claim(b)
        assertEquals(listOf("a replaced (current=b)"), log)
        assertTrue(EngineOwnership.isOwner(b))
        assertFalse(EngineOwnership.isOwner(a))
    }

    @Test
    fun releaseOnlyByOwner() {
        EngineOwnership.claim(a)
        EngineOwnership.claim(b)
        EngineOwnership.release(a)
        assertTrue(EngineOwnership.isOwner(b))
        EngineOwnership.release(b)
        assertNull(EngineOwnership.current)
        assertEquals(listOf("a replaced (current=b)"), log)
    }

    @Test
    fun temporaryClaimSuspendsAndReturns() {
        EngineOwnership.claim(a)
        EngineOwnership.claim(full, temporary = true)
        assertEquals(a, EngineOwnership.suspended)
        EngineOwnership.release(full)
        assertEquals(listOf("a suspended (current=full)", "a returned"), log)
        assertNull(EngineOwnership.current)
        assertNull(EngineOwnership.suspended)
    }

    @Test
    fun claimDuringTemporaryReplacesSuspendedForGood() {
        EngineOwnership.claim(a)
        EngineOwnership.claim(full, temporary = true)
        EngineOwnership.claim(b)
        EngineOwnership.release(full) // no-op, b owns it
        assertEquals(
            listOf("a suspended (current=full)", "full replaced (current=b)", "a replaced (current=b)"),
            log,
        )
        assertTrue(EngineOwnership.isOwner(b))
    }

    @Test
    fun suspendedOwnerReclaimingClosesTemporary() {
        EngineOwnership.claim(a)
        EngineOwnership.claim(full, temporary = true)
        EngineOwnership.claim(a)
        EngineOwnership.release(full)
        assertEquals(listOf("a suspended (current=full)", "full replaced (current=a)"), log)
        assertTrue(EngineOwnership.isOwner(a))
    }

    @Test
    fun forgottenSuspendedOwnerIsNotReturned() {
        EngineOwnership.claim(a)
        EngineOwnership.claim(full, temporary = true)
        EngineOwnership.forget(a)
        EngineOwnership.release(full)
        assertEquals(listOf("a suspended (current=full)"), log)
    }
}
