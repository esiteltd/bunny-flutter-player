package io.github.areeb111.bunny_stream_player

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

internal class PlayerArgsTest {

    @Test
    fun videoConfig_parsesFullMap() {
        val cfg = VideoConfig.fromMap(
            mapOf(
                "libraryId" to 123,
                "videoId" to " abc ",
                "accessKey" to " key ",
                "token" to "tok",
                "expires" to 1_700_000_000L,
                "referer" to "https://example.com",
                "headers" to mapOf("X-A" to "1"),
                "startPositionMs" to 42_000,
                "title" to "Title",
            ),
        )!!
        assertEquals(123L, cfg.libraryId)
        assertEquals("abc", cfg.videoId)
        assertEquals("key", cfg.accessKey)
        assertEquals("tok", cfg.token)
        assertEquals(1_700_000_000L, cfg.expires)
        assertEquals(42_000L, cfg.startPositionMs)
        assertEquals("Title", cfg.title)
        assertEquals("https://example.com", cfg.referer)
        assertTrue(cfg.hasHeaders)
    }

    @Test
    fun videoConfig_blankOptionalsBecomeNull() {
        val cfg = VideoConfig.fromMap(
            mapOf(
                "libraryId" to 1L,
                "videoId" to "v",
                "accessKey" to "  ",
                "token" to "",
                "startPositionMs" to 0,
                "headers" to emptyMap<String, String>(),
            ),
        )!!
        assertNull(cfg.accessKey)
        assertNull(cfg.token)
        assertNull(cfg.startPositionMs)
        assertNull(cfg.expires)
        assertFalse(cfg.hasHeaders)
    }

    @Test
    fun videoConfig_rejectsInvalid() {
        assertNull(VideoConfig.fromMap(null))
        assertNull(VideoConfig.fromMap(mapOf("libraryId" to 1)))
        assertNull(VideoConfig.fromMap(mapOf("libraryId" to 0, "videoId" to "v")))
        assertNull(VideoConfig.fromMap(mapOf("libraryId" to -5, "videoId" to "v")))
        assertNull(VideoConfig.fromMap(mapOf("libraryId" to 1, "videoId" to "   ")))
        assertNull(VideoConfig.fromMap(mapOf("libraryId" to "1", "videoId" to "v")))
    }

    @Test
    fun viewParams_defaults() {
        for (args in listOf(null, emptyMap<String, Any?>(), "not a map")) {
            val p = PlayerViewParams.fromArgs(args)
            assertNull(p.config)
            assertTrue(p.autoPlay)
            assertTrue(p.doubleTapSeek)
            assertEquals(10_000L, p.seekStepMs)
            assertTrue(p.swipeGestures)
            assertFalse(p.fullscreen)
        }
    }

    @Test
    fun viewParams_parsesAll() {
        val p = PlayerViewParams.fromArgs(
            mapOf(
                "config" to mapOf("libraryId" to 9, "videoId" to "x"),
                "autoPlay" to false,
                "doubleTapSeek" to false,
                "seekStepMs" to 5_000,
                "swipeGestures" to false,
                "fullscreen" to true,
            ),
        )
        assertEquals(VideoConfig(libraryId = 9L, videoId = "x"), p.config)
        assertFalse(p.autoPlay)
        assertFalse(p.doubleTapSeek)
        assertEquals(5_000L, p.seekStepMs)
        assertFalse(p.swipeGestures)
        assertTrue(p.fullscreen)
    }

    @Test
    fun viewParams_invalidConfigAndStepFallBack() {
        val p = PlayerViewParams.fromArgs(
            mapOf("config" to mapOf("videoId" to "x"), "seekStepMs" to 0),
        )
        assertNull(p.config)
        assertEquals(10_000L, p.seekStepMs)
    }
}
