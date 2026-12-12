package io.github.areeb111.bunny_stream_player

/**
 * One video to play, parsed from the `BunnyPlayerConfig.toMap()` map the Dart side sends
 * (`play` arguments, the platform view's `config` creation param and the view's `load` call).
 */
internal data class VideoConfig(
    val libraryId: Long,
    val videoId: String,
    val accessKey: String? = null,
    val token: String? = null,
    val expires: Long? = null,
    val startPositionMs: Long? = null,
    val title: String? = null,
    val referer: String? = null,
    val hasHeaders: Boolean = false,
) {
    companion object {
        const val INVALID_MESSAGE =
            "libraryId (positive integer) and videoId (non-empty string) are required"

        /** Parses a config map, or returns `null` when libraryId / videoId are missing or invalid. */
        fun fromMap(map: Map<*, *>?): VideoConfig? {
            if (map == null) return null
            val libraryId = (map["libraryId"] as? Number)?.toLong()
            val videoId = (map["videoId"] as? String)?.trim()
            if (libraryId == null || libraryId <= 0L || videoId.isNullOrEmpty()) return null
            return VideoConfig(
                libraryId = libraryId,
                videoId = videoId,
                accessKey = (map["accessKey"] as? String)?.trim()?.takeIf { it.isNotEmpty() },
                token = (map["token"] as? String)?.takeIf { it.isNotEmpty() },
                expires = (map["expires"] as? Number)?.toLong(),
                startPositionMs = (map["startPositionMs"] as? Number)?.toLong()?.takeIf { it > 0L },
                title = map["title"] as? String,
                referer = map["referer"] as? String,
                hasHeaders = (map["headers"] as? Map<*, *>)?.isNotEmpty() == true,
            )
        }
    }
}

/** Creation params of the `bunny_stream_player/player_view` platform view. */
internal data class PlayerViewParams(
    val config: VideoConfig? = null,
    val autoPlay: Boolean = true,
    val doubleTapSeek: Boolean = true,
    val seekStepMs: Long = DEFAULT_SEEK_STEP_MS,
    val swipeGestures: Boolean = true,
    val fullscreen: Boolean = false,
) {
    companion object {
        const val DEFAULT_SEEK_STEP_MS = 10_000L

        fun fromArgs(args: Any?): PlayerViewParams {
            val map = args as? Map<*, *> ?: return PlayerViewParams()
            return PlayerViewParams(
                config = VideoConfig.fromMap(map["config"] as? Map<*, *>),
                autoPlay = map["autoPlay"] as? Boolean ?: true,
                doubleTapSeek = map["doubleTapSeek"] as? Boolean ?: true,
                seekStepMs = (map["seekStepMs"] as? Number)?.toLong()?.takeIf { it > 0L }
                    ?: DEFAULT_SEEK_STEP_MS,
                swipeGestures = map["swipeGestures"] as? Boolean ?: true,
                fullscreen = map["fullscreen"] as? Boolean ?: false,
            )
        }
    }
}
