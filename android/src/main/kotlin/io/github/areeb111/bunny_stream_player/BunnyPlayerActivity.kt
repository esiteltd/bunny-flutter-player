package io.github.areeb111.bunny_stream_player

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.TextUtils
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.OnBackPressedCallback
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.ui.PlayerView
import java.lang.ref.WeakReference
import net.bunny.bunnystreamplayer.ui.BunnyStreamPlayer
import net.bunny.bunnystreamplayer.ui.widget.BunnyPlayerView

/**
 * Immersive full-screen Activity hosting the Bunny Stream SDK's native player view
 * ([BunnyStreamPlayer]). Started by [BunnyStreamPlayerPlugin] for `play`; its result (position,
 * duration, completed) is returned to Flutter when it finishes.
 */
class BunnyPlayerActivity : AppCompatActivity() {

    companion object {
        private const val TAG = "BunnyPlayerActivity"

        /**
         * Engine owner token for the full-screen player (see [EngineOwnership]). Claimed by the
         * plugin right before the Activity starts; a newer player replacing it closes the Activity.
         */
        internal val EngineOwner = object : EngineOwnership.Owner {
            override fun onReplaced(temporary: Boolean) {
                BunnyPlayerBridge.currentActivity?.get()?.onReplaced()
            }
        }

        const val EXTRA_LIBRARY_ID = "bunny.libraryId"
        const val EXTRA_VIDEO_ID = "bunny.videoId"
        const val EXTRA_ACCESS_KEY = "bunny.accessKey"
        const val EXTRA_TOKEN = "bunny.token"
        const val EXTRA_EXPIRES = "bunny.expires"
        const val EXTRA_START_POSITION_MS = "bunny.startPositionMs"
        const val EXTRA_TITLE = "bunny.title"

        const val RESULT_POSITION_MS = "bunny.result.positionMs"
        const val RESULT_DURATION_MS = "bunny.result.durationMs"
        const val RESULT_COMPLETED = "bunny.result.completed"

        private const val POLL_INTERVAL_MS = 250L
        private const val PROGRESS_EVENT_INTERVAL_MS = 1_000L
        private const val OVERLAY_HIDE_DELAY_MS = 3_000L
        private const val END_TOLERANCE_MS = 500L

        fun intent(
            context: Context,
            libraryId: Long,
            videoId: String,
            accessKey: String?,
            token: String?,
            expires: Long?,
            startPositionMs: Long?,
            title: String?,
        ): Intent = Intent(context, BunnyPlayerActivity::class.java).apply {
            putExtra(EXTRA_LIBRARY_ID, libraryId)
            putExtra(EXTRA_VIDEO_ID, videoId)
            accessKey?.let { putExtra(EXTRA_ACCESS_KEY, it) }
            token?.let { putExtra(EXTRA_TOKEN, it) }
            expires?.let { putExtra(EXTRA_EXPIRES, it) }
            startPositionMs?.let { putExtra(EXTRA_START_POSITION_MS, it) }
            title?.let { putExtra(EXTRA_TITLE, it) }
        }

        fun resultToMap(data: Intent?): Map<String, Any?>? {
            if (data == null || !data.hasExtra(RESULT_COMPLETED)) return null
            return mapOf(
                "positionMs" to data.getLongExtra(RESULT_POSITION_MS, -1L).takeIf { it >= 0 },
                "durationMs" to data.getLongExtra(RESULT_DURATION_MS, -1L).takeIf { it > 0 },
                "completed" to data.getBooleanExtra(RESULT_COMPLETED, false),
            )
        }
    }

    private lateinit var player: BunnyStreamPlayer
    private lateinit var overlay: LinearLayout
    private lateinit var gestures: PlayerGestureOverlay
    private var bunnyPlayerView: BunnyPlayerView? = null

    /** Another player took the shared engine; the engine no longer reflects this session. */
    private var replaced = false
    private var videoId: String = ""

    private val handler = Handler(Looper.getMainLooper())

    private var pendingStartPositionMs: Long? = null
    private var lastPositionMs: Long? = null
    private var lastDurationMs: Long? = null
    private var completed = false
    private var lastProgressEventAt = 0L
    private var lastReportedPlaying: Boolean? = null
    private var resultSet = false

    private val pollRunnable = object : Runnable {
        override fun run() {
            poll()
            handler.postDelayed(this, POLL_INTERVAL_MS)
        }
    }

    private val hideOverlayRunnable = Runnable { setOverlayVisible(false) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val libraryId = intent.getLongExtra(EXTRA_LIBRARY_ID, 0L)
        val id = intent.getStringExtra(EXTRA_VIDEO_ID)
        if (savedInstanceState != null || libraryId <= 0L || id.isNullOrBlank()) {
            // Recreated after process death: the Flutter call that started us is gone, so there
            // is nobody to hand a result to. Don't leave an orphan player behind.
            super.finish()
            return
        }
        videoId = id
        BunnyPlayerBridge.currentActivity = WeakReference(this)
        EngineOwnership.claim(EngineOwner)
        BunnyPlayerBridge.lastResult = null

        val accessKey = intent.getStringExtra(EXTRA_ACCESS_KEY)
        val token = intent.getStringExtra(EXTRA_TOKEN)
        val expires = if (intent.hasExtra(EXTRA_EXPIRES)) intent.getLongExtra(EXTRA_EXPIRES, 0L) else null
        val title = intent.getStringExtra(EXTRA_TITLE)
        pendingStartPositionMs = intent.getLongExtra(EXTRA_START_POSITION_MS, 0L).takeIf { it > 0L }

        enterImmersiveMode()
        buildUi(title)

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                finish()
            }
        })

        player.bunny = BunnyPlayerBridge.streamApi(this, libraryId, accessKey)
        player.onPlayingChanged = { playing -> if (!replaced) onPlayingChanged(playing) }
        player.onPlaybackError = { message ->
            if (!replaced) BunnyPlayerBridge.emit("error", videoId, lastPositionMs, lastDurationMs, message)
        }
        player.playVideo(
            videoId = videoId,
            libraryId = libraryId,
            videoTitle = title.orEmpty(),
            token = token,
            expires = expires,
        )

        BunnyPlayerBridge.emit("opened", videoId)
        handler.post(pollRunnable)
        showOverlayTemporarily()
    }

    // region UI

    private fun buildUi(title: String?) {
        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        player = BunnyStreamPlayer(this)
        bunnyPlayerView = player.findChild<BunnyPlayerView>()

        // Same gesture overlay as the inline view: double-tap seek, and brightness / volume
        // swipes. No swipe-to-leave-fullscreen here (the close button and back do that).
        gestures = PlayerGestureOverlay(this).apply {
            fullscreen = true
            fullscreenSwipe = false
            levelGestures = true
            host = object : PlayerGestureOverlay.Host {
                override fun onSeekStep(stepMs: Long, totalMs: Long) = seekBy(stepMs)
                override fun onFullscreenSwipe(enter: Boolean) = Unit
                override fun playerView(): PlayerView? = bunnyPlayerView
                override fun window(): Window? = this@BunnyPlayerActivity.window
            }
            setContent(player)
        }
        root.addView(
            gestures,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )

        val pad = dp(8)
        overlay = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundResource(R.drawable.bunny_stream_player_top_scrim)
            setPadding(pad, pad, pad, dp(24))
        }

        val close = ImageButton(this).apply {
            setImageResource(R.drawable.bunny_stream_player_ic_close)
            setBackgroundResource(R.drawable.bunny_stream_player_close_bg)
            contentDescription = "Close"
            setOnClickListener { finish() }
        }
        overlay.addView(close, LinearLayout.LayoutParams(dp(40), dp(40)))

        if (!title.isNullOrBlank()) {
            val titleView = TextView(this).apply {
                text = title
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                setShadowLayer(4f, 0f, 1f, Color.BLACK)
            }
            overlay.addView(
                titleView,
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginStart = dp(12)
                    marginEnd = dp(12)
                },
            )
        }

        root.addView(
            overlay,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            ),
        )

        // Keep the close button clear of display cutouts / rounded corners.
        ViewCompat.setOnApplyWindowInsetsListener(overlay) { v, insets ->
            val safe = insets.getInsets(
                WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.systemBars(),
            )
            v.setPadding(pad + safe.left, pad + safe.top, pad + safe.right, dp(24))
            insets
        }

        setContentView(root)
    }

    private fun enterImmersiveMode() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        WindowCompat.getInsetsController(window, window.decorView).apply {
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(WindowInsetsCompat.Type.systemBars())
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        // Dialogs / popups (quality, speed menus) can bring the bars back; hide them again.
        if (hasFocus && !isInPip()) {
            WindowCompat.getInsetsController(window, window.decorView)
                .hide(WindowInsetsCompat.Type.systemBars())
        }
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_DOWN && !isInPip()) showOverlayTemporarily()
        return super.dispatchTouchEvent(ev)
    }

    private fun showOverlayTemporarily() {
        setOverlayVisible(true)
        handler.removeCallbacks(hideOverlayRunnable)
        handler.postDelayed(hideOverlayRunnable, OVERLAY_HIDE_DELAY_MS)
    }

    private fun setOverlayVisible(visible: Boolean) {
        if (!::overlay.isInitialized) return
        val target = if (visible) 1f else 0f
        if (visible) overlay.visibility = View.VISIBLE
        overlay.animate().cancel()
        overlay.animate().alpha(target).setDuration(200).withEndAction {
            if (!visible) overlay.visibility = View.GONE
        }.start()
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics,
        ).toInt()

    // endregion

    // region Playback state

    private fun seekBy(deltaMs: Long) {
        if (replaced) return
        val duration = safe { player.getDuration() } ?: 0L
        val position = safe { player.getCurrentPosition() } ?: 0L
        safe { player.seekTo(GestureMath.seekTarget(position, deltaMs, duration)) }
        readPlayerState()
    }

    /**
     * A newer player (an inline view) took the shared engine. Let go of it right away: removing
     * the SDK view stops the engine now, before the new player starts, rather than in onDestroy
     * after it has. Then report and close.
     */
    internal fun onReplaced() {
        if (replaced) return
        captureResult()
        replaced = true
        handler.removeCallbacks(pollRunnable)
        if (::gestures.isInitialized) gestures.setContent(null)
        BunnyPlayerBridge.emit(
            "error", videoId, lastPositionMs, lastDurationMs, BunnyPlayerPlatformView.REPLACED_MESSAGE,
        )
        finish()
    }

    private fun onPlayingChanged(playing: Boolean) {
        if (playing) applyPendingStartPosition()
        readPlayerState()
        if (playing == lastReportedPlaying) return
        lastReportedPlaying = playing
        if (playing) {
            completed = false
            BunnyPlayerBridge.emit("playing", videoId, lastPositionMs, lastDurationMs)
        } else if (!checkCompleted()) {
            BunnyPlayerBridge.emit("paused", videoId, lastPositionMs, lastDurationMs)
        }
    }

    private fun poll() {
        if (!::player.isInitialized || replaced) return
        val duration = safe { player.getDuration() } ?: 0L
        if (duration > 0L) applyPendingStartPosition()
        readPlayerState()
        val playing = safe { player.isPlaying() } == true
        val now = SystemClock.elapsedRealtime()
        if (playing && now - lastProgressEventAt >= PROGRESS_EVENT_INTERVAL_MS) {
            lastProgressEventAt = now
            BunnyPlayerBridge.emit("progress", videoId, lastPositionMs, lastDurationMs)
        }
        if (!playing) checkCompleted()
    }

    /** VOD `playVideo` has no start-position parameter, so seek once the media is prepared. */
    private fun applyPendingStartPosition() {
        val start = pendingStartPositionMs ?: return
        val duration = safe { player.getDuration() } ?: 0L
        if (duration <= 0L) return
        pendingStartPositionMs = null
        safe { player.seekTo(start.coerceAtMost(duration - 1_000L).coerceAtLeast(0L)) }
    }

    /** Updates the last known position/duration from the engine (ignores torn-down values). */
    private fun readPlayerState() {
        if (!::player.isInitialized || replaced) return
        val duration = safe { player.getDuration() } ?: 0L
        if (duration > 0L) {
            lastDurationMs = duration
            // Don't report 0 while a start seek is still pending.
            if (pendingStartPositionMs == null) {
                lastPositionMs = (safe { player.getCurrentPosition() } ?: 0L).coerceIn(0L, duration)
            }
        }
    }

    /** Emits `completed` once when playback has reached the end. */
    private fun checkCompleted(): Boolean {
        val pos = lastPositionMs ?: return false
        val dur = lastDurationMs ?: return false
        if (dur <= 0L || pos < dur - END_TOLERANCE_MS) return false
        if (!completed) {
            completed = true
            BunnyPlayerBridge.emit("completed", videoId, pos, dur)
        }
        return true
    }

    private inline fun <T> safe(block: () -> T): T? =
        try {
            block()
        } catch (t: Throwable) {
            Log.w(TAG, "player call failed: ${t.message}")
            null
        }

    // endregion

    // region Lifecycle / result

    private fun captureResult() {
        if (!::player.isInitialized || replaced) return
        readPlayerState()
        checkCompleted()
        val result = mapOf(
            "positionMs" to (pendingStartPositionMs ?: lastPositionMs),
            "durationMs" to lastDurationMs,
            "completed" to completed,
        )
        BunnyPlayerBridge.lastResult = result
    }

    override fun finish() {
        if (!resultSet && ::player.isInitialized) {
            resultSet = true
            captureResult()
            val data = Intent().apply {
                (pendingStartPositionMs ?: lastPositionMs)?.let { putExtra(RESULT_POSITION_MS, it) }
                lastDurationMs?.let { putExtra(RESULT_DURATION_MS, it) }
                putExtra(RESULT_COMPLETED, completed)
            }
            setResult(RESULT_OK, data)
        }
        super.finish()
    }

    override fun onPause() {
        // Capture while the view is still attached (detaching stops the engine).
        captureResult()
        super.onPause()
    }

    override fun onStop() {
        super.onStop()
        // The user closed the picture-in-picture window: end the session.
        if (isInPip() && !isFinishing) finish()
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (isInPictureInPictureMode) {
            if (::gestures.isInitialized) gestures.release()
            handler.removeCallbacks(hideOverlayRunnable)
            if (::overlay.isInitialized) overlay.visibility = View.GONE
        } else {
            enterImmersiveMode()
            showOverlayTemporarily()
        }
    }

    private fun isInPip(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isInPictureInPictureMode

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        val wasCurrent = BunnyPlayerBridge.currentActivity?.get() === this
        if (::gestures.isInitialized) {
            gestures.release()
            // Detach the SDK view now: its detach stops the shared engine, and that must happen
            // before an inline view waiting for the engine (released below) reloads, not when the
            // window is torn down after onDestroy.
            gestures.setContent(null)
        }
        if (wasCurrent) {
            BunnyPlayerBridge.currentActivity = null
            EngineOwnership.release(EngineOwner)
        }
        super.onDestroy()
        if (wasCurrent) {
            BunnyPlayerBridge.emit("closed", videoId, lastPositionMs, lastDurationMs)
        }
    }

    // endregion
}
