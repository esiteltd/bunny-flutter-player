package io.github.areeb111.bunny_stream_player

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import net.bunny.api.BunnyCdn

/**
 * Flutter plugin that presents Bunny Stream videos in [BunnyPlayerActivity], a native
 * full-screen Activity hosting the Bunny Stream Android SDK player, and registers the inline
 * player platform view ([BunnyPlayerViewFactory], `bunny_stream_player/player_view`).
 *
 * Works with both `FlutterActivity` and `FlutterFragmentActivity` hosts (plain
 * `startActivityForResult` + [PluginRegistry.ActivityResultListener]).
 */
class BunnyStreamPlayerPlugin :
    FlutterPlugin,
    MethodCallHandler,
    ActivityAware,
    PluginRegistry.ActivityResultListener,
    EventChannel.StreamHandler {

    companion object {
        private const val TAG = "BunnyStreamPlayer"
        private const val CHANNEL = "bunny_stream_player"
        private const val EVENTS_CHANNEL = "bunny_stream_player/events"

        // Must fit in 16 bits for FragmentActivity hosts.
        internal const val REQUEST_CODE = 0xB5B
    }

    private var channel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var applicationContext: Context? = null

    private var activityBinding: ActivityPluginBinding? = null
    private val activity: Activity? get() = activityBinding?.activity

    /** The pending `play` call; completed only when the player Activity finishes. */
    private var pendingResult: Result? = null

    // region FlutterPlugin

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        binding.platformViewRegistry.registerViewFactory(
            BunnyPlayerViewFactory.VIEW_TYPE,
            BunnyPlayerViewFactory(binding.binaryMessenger) { activity },
        )
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
        eventChannel = EventChannel(binding.binaryMessenger, EVENTS_CHANNEL).also {
            it.setStreamHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        channel = null
        eventChannel = null
        BunnyPlayerBridge.eventSink = null
        pendingResult = null
        applicationContext = null
    }

    // endregion

    // region ActivityAware

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() = detachActivity()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivity() = detachActivity()

    private fun detachActivity() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
    }

    // endregion

    // region EventChannel

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        BunnyPlayerBridge.eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        BunnyPlayerBridge.eventSink = null
    }

    // endregion

    // region MethodChannel

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "play" -> play(call, result)
            "dismiss" -> {
                BunnyPlayerBridge.currentActivity?.get()?.finish()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun play(call: MethodCall, result: Result) {
        val config = VideoConfig.fromMap(call.arguments as? Map<*, *>)
        if (config == null) {
            result.error("INVALID_ARGUMENTS", VideoConfig.INVALID_MESSAGE, null)
            return
        }

        if (pendingResult != null || BunnyPlayerBridge.currentActivity?.get() != null) {
            result.error("ALREADY_PLAYING", "A Bunny Stream player is already showing", null)
            return
        }

        val host = activity
        val binding = activityBinding
        if (host == null || binding == null) {
            result.error("NO_UI", "No foreground Activity to present the player from", null)
            return
        }

        // The Android SDK hard-codes the Referer it sends (BunnyCdn.REFERER) on manifest,
        // segment, license and API requests and exposes no hook for custom headers.
        config.referer?.let {
            if (it != BunnyCdn.REFERER) {
                Log.w(TAG, "referer is not configurable on Android; the SDK sends ${BunnyCdn.REFERER}")
            }
        }
        if (config.hasHeaders) {
            Log.w(TAG, "custom headers are not supported by the Bunny Stream Android SDK; ignored")
        }

        // Create (or reuse) the SDK instance now so configuration errors surface synchronously.
        try {
            BunnyPlayerBridge.streamApi(host, config.libraryId, config.accessKey)
        } catch (e: IllegalArgumentException) {
            result.error("INVALID_ARGUMENTS", e.message, null)
            return
        }

        val intent = BunnyPlayerActivity.intent(
            context = host,
            libraryId = config.libraryId,
            videoId = config.videoId,
            accessKey = config.accessKey,
            token = config.token,
            expires = config.expires,
            startPositionMs = config.startPositionMs,
            title = config.title,
        )

        pendingResult = result
        BunnyPlayerBridge.lastResult = null
        // The SDK has one playback engine per process: an active inline player view lets go of
        // it now (it reports `paused`), before this Activity starts, and reloads paused at its
        // position once the Activity closes and releases the engine.
        EngineOwnership.claim(BunnyPlayerActivity.EngineOwner, temporary = true)
        try {
            host.startActivityForResult(intent, REQUEST_CODE)
        } catch (e: Exception) {
            pendingResult = null
            EngineOwnership.release(BunnyPlayerActivity.EngineOwner) // gives an inline view its engine back
            result.error("NO_UI", "Could not start the player: ${e.message}", null)
        }
    }

    // endregion

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        // Normally done in the Activity's onDestroy; covers an Activity that never got that far.
        EngineOwnership.release(BunnyPlayerActivity.EngineOwner)
        val result = pendingResult ?: return true
        pendingResult = null
        val map = BunnyPlayerActivity.resultToMap(data)
            ?: BunnyPlayerBridge.lastResult
            ?: mapOf("positionMs" to null, "durationMs" to null, "completed" to false)
        result.success(map)
        return true
    }
}
