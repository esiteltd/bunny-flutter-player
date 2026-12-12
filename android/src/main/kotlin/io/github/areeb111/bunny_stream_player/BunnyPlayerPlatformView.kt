package io.github.areeb111.bunny_stream_player

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.ContextWrapper
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.ContextThemeWrapper
import android.view.View
import android.view.ViewGroup
import android.view.Window
import androidx.media3.ui.PlayerView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import net.bunny.api.BunnyCdn
import net.bunny.bunnystreamplayer.ui.BunnyStreamPlayer
import net.bunny.bunnystreamplayer.ui.widget.BunnyPlayerView

/** Factory for the `bunny_stream_player/player_view` platform view. */
internal class BunnyPlayerViewFactory(
    private val messenger: BinaryMessenger,
    private val activityProvider: () -> Activity?,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {

    companion object {
        const val VIEW_TYPE = "bunny_stream_player/player_view"
    }

    override fun create(context: Context?, viewId: Int, args: Any?): PlatformView {
        val ctx = context ?: activityProvider() ?: error("No context for the player view")
        return BunnyPlayerPlatformView(
            ctx,
            viewId,
            messenger,
            PlayerViewParams.fromArgs(args),
            activityProvider,
        )
    }
}

/**
 * Inline player: the SDK's [BunnyStreamPlayer] inside a [PlayerGestureOverlay], driven over the
 * per-view channel `bunny_stream_player/player_view_<id>` (see doc/player_view_contract.md).
 *
 * The Dart side uses Hybrid Composition, so this view lives in the real Android view hierarchy
 * and the SDK's `SurfaceView` output (needed for Widevine L1) works as is. Flutter resizing the
 * view (inline 16:9 -> full screen) is a plain re-layout: nothing is re-created or reloaded.
 *
 * The SDK view only exists while this view owns the shared engine (see [EngineOwnership]): it is
 * created on [load] and torn down when another player takes over, on [dispose] and on detach.
 */
internal class BunnyPlayerPlatformView(
    context: Context,
    viewId: Int,
    messenger: BinaryMessenger,
    private val params: PlayerViewParams,
    private val activityProvider: () -> Activity?,
) : PlatformView,
    MethodChannel.MethodCallHandler,
    EngineOwnership.Owner,
    Application.ActivityLifecycleCallbacks {

    companion object {
        private const val TAG = "BunnyPlayerView"
        private const val POLL_INTERVAL_MS = 250L
        const val REPLACED_MESSAGE = "replaced by another player"
    }

    // The SDK's controls use AppCompat widgets and menus; the Flutter Activity's theme usually
    // isn't AppCompat. ContextThemeWrapper keeps the Activity reachable through baseContext (the
    // SDK walks the ContextWrapper chain to find it for picture-in-picture).
    private val themedContext = ContextThemeWrapper(context, R.style.BunnyStreamPlayer_Theme)
    private val hostActivity: Activity? = context.findActivity() ?: activityProvider()
    private val channel = MethodChannel(messenger, "bunny_stream_player/player_view_$viewId")
    private val handler = Handler(Looper.getMainLooper())
    private val overlay = PlayerGestureOverlay(themedContext)

    private var player: BunnyStreamPlayer? = null
    private var bunnyPlayerView: BunnyPlayerView? = null
    private var config: VideoConfig? = null
    private var autoPlay = params.autoPlay
    private var tracker: PlaybackTracker? = null
    private var fullscreen = params.fullscreen
    private var disposed = false

    /** Paused because the host Activity stopped; resumed when it starts again. */
    private var pausedByLifecycle = false

    /** The container was detached while playing (the SDK stops the engine then). */
    private var reloadOnAttach = false

    /** The full-screen player borrowed the engine; reload when it is returned. */
    private var suspendedForFullscreen = false

    /** `autoPlay = false`: pause as soon as the engine has built the new player. */
    private var pauseBeforeStart = false

    private val pollRunnable = object : Runnable {
        override fun run() {
            tracker?.poll(SystemClock.uptimeMillis())
            handler.postDelayed(this, POLL_INTERVAL_MS)
        }
    }

    init {
        channel.setMethodCallHandler(this)
        overlay.doubleTapSeek = params.doubleTapSeek
        overlay.seekStepMs = params.seekStepMs
        overlay.swipeGestures = params.swipeGestures
        overlay.fullscreenSwipe = true
        overlay.levelGestures = true
        overlay.fullscreen = fullscreen
        overlay.host = object : PlayerGestureOverlay.Host {
            override fun onSeekStep(stepMs: Long, totalMs: Long) = seekBy(stepMs, totalMs)
            override fun onFullscreenSwipe(enter: Boolean) = requestFullscreen(enter)
            override fun playerView(): PlayerView? = bunnyPlayerView
            override fun window(): Window? = hostActivity?.window
        }
        overlay.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(v: View) = onContainerAttached()
            override fun onViewDetachedFromWindow(v: View) = onContainerDetached()
        })
        hostActivity?.application?.registerActivityLifecycleCallbacks(this)

        params.config?.let { cfg ->
            try {
                load(cfg, params.autoPlay)
            } catch (e: IllegalArgumentException) {
                // Posted: the Dart side only listens once the view has been created.
                handler.post { emit("error", null, null, e.message, videoId = cfg.videoId) }
            }
        }
    }

    override fun getView(): View = overlay

    override fun dispose() = release()

    // region Method channel

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            if (call.method == "dispose") result.success(null)
            else result.error("DISPOSED", "The player view was disposed", null)
            return
        }
        when (call.method) {
            "load" -> {
                val cfg = VideoConfig.fromMap(call.arguments as? Map<*, *>)
                if (cfg == null) {
                    result.error("INVALID_ARGUMENTS", VideoConfig.INVALID_MESSAGE, null)
                    return
                }
                try {
                    // `load` has no autoPlay flag: the creation-time value applies to every load.
                    load(cfg, autoPlay = params.autoPlay)
                    result.success(null)
                } catch (e: IllegalArgumentException) {
                    result.error("INVALID_ARGUMENTS", e.message, null)
                }
            }
            "play" -> {
                play()
                result.success(null)
            }
            "pause" -> {
                pausedByLifecycle = false
                safe { player?.pause() }
                result.success(null)
            }
            "seekTo" -> {
                val pos = (call.argument<Any>("positionMs") as? Number)?.toLong()
                if (pos == null) {
                    result.error("INVALID_ARGUMENTS", "positionMs (integer) is required", null)
                    return
                }
                seekTo(pos)
                result.success(null)
            }
            "getState" -> result.success(state())
            "setFullscreen" -> {
                setFullscreen(call.argument<Boolean>("fullscreen") == true)
                result.success(null)
            }
            "dispose" -> {
                release()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // endregion

    // region Playback

    private fun load(cfg: VideoConfig, autoPlay: Boolean) {
        warnUnsupported(cfg)
        // Validates the config (throws IllegalArgumentException) before anything is torn down.
        val api = BunnyPlayerBridge.streamApi(themedContext, cfg.libraryId, cfg.accessKey)

        config = cfg
        this.autoPlay = autoPlay
        pausedByLifecycle = false
        reloadOnAttach = false
        suspendedForFullscreen = false
        // The SDK always starts playback itself; pause it before the media is prepared.
        pauseBeforeStart = !autoPlay

        // Tell the previous player (inline view or full-screen Activity) first: it tears its SDK
        // view down, which stops the shared engine, before this one starts it.
        EngineOwnership.claim(this)

        // A load fully resets the player: new tracker (completed flag, start seek, `ready`).
        val view = player ?: createSdkView()
        view.bunny = api
        tracker = PlaybackTracker(
            probe = probeFor(view),
            startPositionMs = cfg.startPositionMs,
            autoPlay = autoPlay,
            emit = { event, pos, dur -> emit(event, pos, dur) },
        )
        view.playVideo(
            videoId = cfg.videoId,
            libraryId = cfg.libraryId,
            videoTitle = cfg.title.orEmpty(),
            token = cfg.token,
            expires = cfg.expires,
        )
        handler.removeCallbacks(pollRunnable)
        handler.post(pollRunnable)
    }

    private fun createSdkView(): BunnyStreamPlayer {
        val view = BunnyStreamPlayer(themedContext)
        val inner = view.findChild<BunnyPlayerView>()
        // Fullscreen: the SDK's button opens its own FullScreenPlayerActivity through
        // BunnyPlayerView.fullscreenListener. Replace that listener so the button asks Dart instead
        // (Dart grows this same view, so playback never restarts), and drive the button's icon
        // through BunnyPlayerView.isFullscreen.
        inner?.fullscreenListener = object : BunnyPlayerView.FullscreenListener {
            override fun onFullscreenToggleClicked() = requestFullscreen(!fullscreen)
        }
        inner?.isFullscreen = fullscreen
        view.onPlayingChanged = { playing ->
            if (EngineOwnership.isOwner(this)) {
                tracker?.onPlayingChanged(playing, SystemClock.uptimeMillis())
            }
        }
        view.onPlaybackError = { message ->
            if (EngineOwnership.isOwner(this)) {
                emit("error", tracker?.positionMs, tracker?.lastDurationMs, message)
            }
        }
        // Fired synchronously inside the engine's playVideo, right after it built the player and
        // before `playWhenReady = true`. A posted pause therefore lands after that call returns but
        // long before the media is prepared, so `autoPlay = false` never plays a frame of audio.
        view.onPlayerTypeChanged = {
            if (pauseBeforeStart && EngineOwnership.isOwner(this)) {
                pauseBeforeStart = false
                val forTracker = tracker
                handler.post {
                    if (player === view && tracker === forTracker) {
                        safe { view.pause() }
                        forTracker?.startPausedByHost()
                    }
                }
            }
        }
        player = view
        bunnyPlayerView = inner
        overlay.setContent(view)
        return view
    }

    /** Removes the SDK view. If it was attached, the SDK stops the shared engine on detach. */
    private fun destroySdkView() {
        handler.removeCallbacks(pollRunnable)
        val view = player ?: return
        view.onPlayingChanged = null
        view.onPlaybackError = null
        view.onPlayerTypeChanged = null
        bunnyPlayerView?.fullscreenListener = null
        player = null
        bunnyPlayerView = null
        overlay.setContent(null)
    }

    private fun play() {
        pausedByLifecycle = false
        val view = player
        if (view != null && EngineOwnership.isOwner(this)) {
            safe { view.play() }
            return
        }
        // Replaced by another player (or detached): take the engine back and resume.
        reloadAtLastPosition(autoPlay = true)
    }

    /** Loads the current video again where it was left, e.g. after the full-screen player. */
    private fun reloadAtLastPosition(autoPlay: Boolean) {
        val cfg = config ?: return
        val resumeAt = tracker?.positionMs
        try {
            load(cfg.copy(startPositionMs = resumeAt ?: cfg.startPositionMs), autoPlay = autoPlay)
        } catch (e: IllegalArgumentException) {
            emit("error", resumeAt, tracker?.lastDurationMs, e.message)
        }
    }

    private fun seekTo(positionMs: Long) {
        val view = player ?: return
        if (!EngineOwnership.isOwner(this)) return
        val duration = safe { view.getDuration() } ?: 0L
        safe { view.seekTo(GestureMath.seekTarget(positionMs, 0L, duration)) }
        tracker?.poll(SystemClock.uptimeMillis())
    }

    /** One double-tap step of [stepMs]; `seekGesture.deltaMs` is the streak's running [totalMs]. */
    private fun seekBy(stepMs: Long, totalMs: Long) {
        val view = player ?: return
        if (!EngineOwnership.isOwner(this)) return
        val duration = safe { view.getDuration() } ?: 0L
        val position = safe { view.getCurrentPosition() } ?: 0L
        val target = GestureMath.seekTarget(position, stepMs, duration)
        safe { view.seekTo(target) }
        tracker?.poll(SystemClock.uptimeMillis())
        emit("seekGesture", target, duration.takeIf { it > 0L }, deltaMs = totalMs)
    }

    private fun state(): Map<String, Any?> {
        val t = tracker
        val owner = EngineOwnership.isOwner(this) && player != null
        return mapOf(
            "positionMs" to t?.positionMs,
            "durationMs" to t?.lastDurationMs,
            "isPlaying" to (owner && (safe { player?.isPlaying() } == true)),
        )
    }

    /**
     * Dart is the source of truth: the button icon and gesture mode change only here, never on a
     * tap or swipe (those only emit a request). Repeated calls with the same value do nothing.
     */
    private fun setFullscreen(value: Boolean) {
        if (value == fullscreen) return
        fullscreen = value
        overlay.fullscreen = value
        bunnyPlayerView?.isFullscreen = value
    }

    private fun requestFullscreen(enter: Boolean) {
        emit(if (enter) "fullscreenRequested" else "fullscreenExitRequested", tracker?.positionMs, tracker?.lastDurationMs)
    }

    override fun onReplaced(temporary: Boolean) {
        // Another player took the engine. Let go of the SDK view now, before the new player starts
        // (tearing down later would stop the new playback).
        val t = tracker
        if (player != null) {
            t?.poll(SystemClock.uptimeMillis())
            val wasPlaying = safe { player?.isPlaying() } == true
            destroySdkView()
            if (wasPlaying) emit("paused", t?.positionMs, t?.lastDurationMs)
        }
        pausedByLifecycle = false
        if (temporary) {
            // The full-screen player (`play()`) borrows the engine: this view counts as paused
            // and reloads at its position when the engine comes back (onEngineReturned).
            suspendedForFullscreen = true
        } else {
            suspendedForFullscreen = false
            emit("error", t?.positionMs, t?.lastDurationMs, REPLACED_MESSAGE)
        }
    }

    override fun onEngineReturned() {
        if (!suspendedForFullscreen) return
        // Posted: let the full-screen Activity finish tearing down first.
        handler.post {
            if (disposed || !suspendedForFullscreen) return@post
            suspendedForFullscreen = false
            // Back where it was, paused: the SDK controls show their play button.
            reloadAtLastPosition(autoPlay = false)
        }
    }

    private fun release() {
        if (disposed) return
        disposed = true
        handler.removeCallbacksAndMessages(null)
        hostActivity?.application?.unregisterActivityLifecycleCallbacks(this)
        suspendedForFullscreen = false
        destroySdkView()
        EngineOwnership.forget(this)
        overlay.release()
        tracker = null
        channel.setMethodCallHandler(null)
    }

    // endregion

    // region Attach / lifecycle

    private fun onContainerAttached() {
        if (disposed || !reloadOnAttach) return
        reloadOnAttach = false
        val cfg = config ?: return
        val resumeAt = tracker?.positionMs
        try {
            load(cfg.copy(startPositionMs = resumeAt ?: cfg.startPositionMs), autoPlay = autoPlay)
        } catch (e: IllegalArgumentException) {
            emit("error", resumeAt, tracker?.lastDurationMs, e.message)
        }
    }

    private fun onContainerDetached() {
        // Children detach first, so the SDK has already stopped the engine. Keep the position and
        // reload on the next attach; free the engine for anyone else meanwhile.
        handler.removeCallbacks(pollRunnable)
        overlay.resetBrightness()
        if (disposed || !EngineOwnership.isOwner(this) || player == null) return
        reloadOnAttach = true
        autoPlay = tracker?.isPlaying == true
        destroySdkView()
        EngineOwnership.release(this)
    }

    override fun onActivityStarted(activity: Activity) {
        if (activity !== hostActivity || !pausedByLifecycle) return
        pausedByLifecycle = false
        if (EngineOwnership.isOwner(this)) safe { player?.play() }
    }

    override fun onActivityStopped(activity: Activity) {
        if (activity !== hostActivity || disposed) return
        if (activity.isInPip()) return
        if (!EngineOwnership.isOwner(this)) return
        if (safe { player?.isPlaying() } == true) {
            pausedByLifecycle = true
            safe { player?.pause() }
        }
    }

    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
    override fun onActivityResumed(activity: Activity) = Unit
    override fun onActivityPaused(activity: Activity) = Unit
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
    override fun onActivityDestroyed(activity: Activity) {
        if (activity === hostActivity) release()
    }

    // endregion

    // region Helpers

    private fun emit(
        event: String,
        positionMs: Long?,
        durationMs: Long?,
        message: String? = null,
        deltaMs: Long? = null,
        videoId: String? = config?.videoId,
    ) {
        if (disposed) return
        val payload = HashMap<String, Any?>()
        payload["event"] = event
        payload["videoId"] = videoId
        if (positionMs != null) payload["positionMs"] = positionMs
        if (durationMs != null) payload["durationMs"] = durationMs
        if (message != null) payload["message"] = message
        if (deltaMs != null) payload["deltaMs"] = deltaMs
        val send = Runnable {
            if (disposed) return@Runnable
            try {
                channel.invokeMethod("event", payload)
            } catch (t: Throwable) {
                Log.w(TAG, "event $event not delivered: ${t.message}")
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) send.run() else handler.post(send)
    }

    private fun probeFor(view: BunnyStreamPlayer) = object : PlayerProbe {
        override fun durationMs(): Long = safe { view.getDuration() }?.takeIf { it > 0L } ?: 0L
        override fun positionMs(): Long = safe { view.getCurrentPosition() } ?: 0L
        override fun isPlaying(): Boolean = safe { view.isPlaying() } == true
        override fun seekTo(positionMs: Long) {
            safe { view.seekTo(positionMs) }
        }
        override fun pause() {
            safe { view.pause() }
        }
    }

    private fun warnUnsupported(cfg: VideoConfig) {
        cfg.referer?.let {
            if (it != BunnyCdn.REFERER) {
                Log.w(TAG, "referer is not configurable on Android; the SDK sends ${BunnyCdn.REFERER}")
            }
        }
        if (cfg.hasHeaders) {
            Log.w(TAG, "custom headers are not supported by the Bunny Stream Android SDK; ignored")
        }
    }

    private inline fun <T> safe(block: () -> T): T? =
        try {
            block()
        } catch (t: Throwable) {
            Log.w(TAG, "player call failed: ${t.message}")
            null
        }

    // endregion
}

internal tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext?.findActivity()
    else -> null
}

internal fun Activity.isInPip(): Boolean =
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isInPictureInPictureMode

internal inline fun <reified T : View> ViewGroup.findChild(): T? =
    findChildOfType(this, T::class.java)

internal fun <T : View> findChildOfType(group: ViewGroup, type: Class<T>): T? {
    for (i in 0 until group.childCount) {
        val child = group.getChildAt(i)
        if (type.isInstance(child)) return type.cast(child)
        if (child is ViewGroup) findChildOfType(child, type)?.let { return it }
    }
    return null
}
