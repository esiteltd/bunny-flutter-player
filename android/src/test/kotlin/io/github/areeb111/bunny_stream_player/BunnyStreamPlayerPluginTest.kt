package io.github.areeb111.bunny_stream_player

import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyString
import org.mockito.ArgumentMatchers.eq
import org.mockito.Mockito
import kotlin.test.Test

/*
 * Unit tests of the Kotlin portion of the plugin. Run with `./gradlew testDebugUnitTest`
 * from `example/android/`.
 */
internal class BunnyStreamPlayerPluginTest {

    private fun call(method: String, args: Map<String, Any?>?): MethodChannel.Result {
        val plugin = BunnyStreamPlayerPlugin()
        val result: MethodChannel.Result = Mockito.mock(MethodChannel.Result::class.java)
        plugin.onMethodCall(MethodCall(method, args), result)
        return result
    }

    @Test
    fun play_withoutVideoId_returnsInvalidArguments() {
        val result = call("play", mapOf("libraryId" to 123))
        Mockito.verify(result).error(eq("INVALID_ARGUMENTS"), anyString(), any())
    }

    @Test
    fun play_withNonPositiveLibraryId_returnsInvalidArguments() {
        val result = call("play", mapOf("libraryId" to 0L, "videoId" to "abc"))
        Mockito.verify(result).error(eq("INVALID_ARGUMENTS"), anyString(), any())
    }

    @Test
    fun play_withoutActivity_returnsNoUi() {
        val result = call("play", mapOf("libraryId" to 123L, "videoId" to "abc"))
        Mockito.verify(result).error(eq("NO_UI"), anyString(), any())
    }

    @Test
    fun dismiss_whenNothingShowing_returnsNull() {
        val result = call("dismiss", null)
        Mockito.verify(result).success(null)
    }

    @Test
    fun unknownMethod_isNotImplemented() {
        val result = call("nope", null)
        Mockito.verify(result).notImplemented()
    }
}
