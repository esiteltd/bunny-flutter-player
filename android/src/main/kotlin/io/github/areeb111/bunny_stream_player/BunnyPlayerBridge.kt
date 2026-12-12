package io.github.areeb111.bunny_stream_player

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.lang.ref.WeakReference
import net.bunny.api.BunnyStreamApi
import net.bunny.api.BunnyStreamConfig
import net.bunny.api.BunnyStreamIntegrator
import net.bunny.api.StreamApi

/**
 * Process-wide glue between the plugin (Flutter side) and [BunnyPlayerActivity] (native side).
 * Both live in the same process, so a singleton is enough. All state is touched on the main
 * thread only.
 */
internal object BunnyPlayerBridge {
    private const val INTEGRATOR_NAME = "bunny_stream_player_flutter"
    private const val INTEGRATOR_VERSION = "0.1.0"

    private val mainHandler = Handler(Looper.getMainLooper())

    /** Event sink of the attached Flutter engine, if anyone listens. */
    var eventSink: EventChannel.EventSink? = null

    /** The player Activity currently showing, used by `dismiss`. */
    var currentActivity: WeakReference<BunnyPlayerActivity>? = null

    /** Result of the last player session, written by the Activity right before it finishes. */
    var lastResult: Map<String, Any?>? = null

    /**
     * One SDK instance per (libraryId, accessKey). `BunnyStreamApi.create` instances are
     * independent of the process-default one, so several libraries can be played in one app.
     * They are kept for the process lifetime (cheap, and avoids releasing an instance that a
     * still-finishing load coroutine might be using).
     */
    private val instances = HashMap<String, StreamApi>()

    @Synchronized
    fun streamApi(context: Context, libraryId: Long, accessKey: String?): StreamApi {
        val key = "$libraryId|${accessKey.orEmpty()}"
        return instances.getOrPut(key) {
            BunnyStreamApi.create(
                context.applicationContext,
                BunnyStreamConfig(
                    accessKey = accessKey,
                    libraryId = libraryId,
                    integrator = BunnyStreamIntegrator(INTEGRATOR_NAME, INTEGRATOR_VERSION),
                ),
            )
        }
    }

    /** Emits an event map on the Flutter event channel (main thread, best effort). */
    fun emit(
        event: String,
        videoId: String?,
        positionMs: Long? = null,
        durationMs: Long? = null,
        message: String? = null,
    ) {
        val payload = HashMap<String, Any?>()
        payload["event"] = event
        payload["videoId"] = videoId
        if (positionMs != null) payload["positionMs"] = positionMs
        if (durationMs != null) payload["durationMs"] = durationMs
        if (message != null) payload["message"] = message
        val send = Runnable {
            try {
                eventSink?.success(payload)
            } catch (_: Throwable) {
                // Engine went away mid-flight; events are best effort.
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) send.run() else mainHandler.post(send)
    }
}
