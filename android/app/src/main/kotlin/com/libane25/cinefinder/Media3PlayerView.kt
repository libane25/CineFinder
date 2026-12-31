package com.libane25.cinefinder

import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.View
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import io.flutter.plugin.common.StandardMessageCodec

/**
 * Native Media3 (ExoPlayer) platform view: the smooth primary engine on
 * Android / Android TV. Dart owns all controls; this view only renders
 * video + embedded subtitles and reports state/tracks/errors.
 * media_kit (libmpv) remains the fallback for MKV/ASS/errors (Dart side).
 */
@UnstableApi
class Media3PlayerViewFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        Media3PlayerView(context, messenger, viewId)
}

@UnstableApi
class Media3PlayerView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
) : PlatformView, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val playerView = PlayerView(context).apply {
        useController = false
        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        setKeepContentOnPlayerReset(true)
        setShutterBackgroundColor(android.graphics.Color.BLACK)
    }
    // TV-only tuning; phone keeps the previous player config exactly.
    private val isTv: Boolean =
        (context.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager)
            ?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
    // Debrid playback endpoints (Comet ElfHosted -> RD CDN) redirect
    // and may reject ExoPlayer's default UA; a plain download with
    // CineFinder UA + redirect following worked while streaming sat
    // black at 00:00. Match the downloader, allow cross-protocol
    // redirects, and accept per-stream proxy headers from Dart.
    private val httpFactory = DefaultHttpDataSource.Factory()
        .setUserAgent("CineFinder/1.0 (Android)")
        .setAllowCrossProtocolRedirects(true)
        .setConnectTimeoutMs(15_000)
        .setReadTimeoutMs(30_000)
    private val player: ExoPlayer = ExoPlayer.Builder(
        context,
        DefaultRenderersFactory(context)
            // Hardware decoder fallback instead of failing/stuttering
            // when the first decoder cannot handle a 4K profile.
            .setEnableDecoderFallback(true)
            .setExtensionRendererMode(
                DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF
            )
    )
        .setMediaSourceFactory(DefaultMediaSourceFactory(httpFactory))
        .setHandleAudioBecomingNoisy(true)
        .setLoadControl(
            DefaultLoadControl.Builder()
                .setBufferDurationsMs(15_000, 60_000, 2_500, 5_000)
                .apply {
                    // Buffer by bytes, not just time: 60s of 4K is
                    // hundreds of MB and GC-thrashes / errors after
                    // loading (TV and Astra tablet alike). Byte cap
                    // keeps a cushion without memory pressure.
                    setTargetBufferBytes((if (isTv) 48 else 64) * 1024 * 1024)
                    setPrioritizeTimeOverSizeThresholds(false)
                }
                .build()
        )
        .build()
    private val methodChannel =
        MethodChannel(messenger, "cinefinder/media3/$viewId")
    private val eventChannel =
        EventChannel(messenger, "cinefinder/media3/$viewId/events")
    private var events: EventChannel.EventSink? = null
    private val handler = Handler(Looper.getMainLooper())
    private var disposed = false
    private var lastPositionMs = -1L

    private val ticker = object : Runnable {
        override fun run() {
            if (disposed) return
            val pos = player.currentPosition
            if (player.isPlaying && pos != lastPositionMs) {
                lastPositionMs = pos
                sendState()
            }
            handler.postDelayed(this, 500)
        }
    }

    private val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
            sendState()
            if (state == Player.STATE_ENDED) {
                events?.success(mapOf("type" to "completed"))
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) = sendState()
        override fun onPositionDiscontinuity(
            oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo,
            reason: Int,
        ) = sendState()

        override fun onTracksChanged(tracks: Tracks) = sendTracks(tracks)

        override fun onVideoSizeChanged(videoSize: androidx.media3.common.VideoSize) {
            events?.success(
                mapOf(
                    "type" to "videoSize",
                    "width" to videoSize.width,
                    "height" to videoSize.height,
                )
            )
        }

        override fun onPlayerError(error: PlaybackException) {
            events?.success(
                mapOf(
                    "type" to "error",
                    "message" to (error.message ?: "Media3 playback error"),
                    "code" to error.errorCode,
                    "positionMs" to player.currentPosition,
                )
            )
        }
    }

    init {
        playerView.player = player
        player.addListener(listener)
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
        handler.post(ticker)
    }

    override fun getView(): View = playerView

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
        events = sink
        sendState()
        sendTracks(player.currentTracks)
    }

    override fun onCancel(arguments: Any?) {
        events = null
    }

    private fun sendState() {
        if (disposed) return
        val duration = player.duration
        events?.success(
            mapOf(
                "type" to "state",
                "playing" to player.isPlaying,
                "buffering" to (player.playbackState == Player.STATE_BUFFERING),
                "positionMs" to player.currentPosition.coerceAtLeast(0),
                "durationMs" to if (duration == C.TIME_UNSET) 0L else duration,
                "bufferedMs" to player.bufferedPosition.coerceAtLeast(0),
            )
        )
    }

    private fun sendTracks(tracks: Tracks) {
        if (disposed) return
        fun collect(type: Int): List<Map<String, Any?>> {
            val out = mutableListOf<Map<String, Any?>>()
            var index = 0
            for (group in tracks.groups) {
                if (group.type != type) continue
                for (i in 0 until group.length) {
                    val format = group.getTrackFormat(i)
                    out.add(
                        mapOf(
                            "id" to index.toString(),
                            "language" to format.language,
                            "label" to format.label,
                            "codec" to (format.codecs ?: format.sampleMimeType),
                            "selected" to group.isTrackSelected(i),
                            "channels" to if (format.channelCount > 0)
                                format.channelCount else null,
                            "bitrate" to if (format.bitrate > 0)
                                format.bitrate else null,
                        )
                    )
                    index++
                }
            }
            return out
        }
        events?.success(
            mapOf(
                "type" to "tracks",
                "audio" to collect(C.TRACK_TYPE_AUDIO),
                "subtitle" to collect(C.TRACK_TYPE_TEXT),
            )
        )
    }

    /** Flattened track lookup matching the ids sent to Dart. */
    private fun findTrack(type: Int, flatIndex: Int): Pair<Tracks.Group, Int>? {
        var index = 0
        for (group in player.currentTracks.groups) {
            if (group.type != type) continue
            for (i in 0 until group.length) {
                if (index == flatIndex) return group to i
                index++
            }
        }
        return null
    }

    private fun selectTrack(type: Int, flatIndex: Int) {
        val found = findTrack(type, flatIndex) ?: return
        val (group, i) = found
        player.trackSelectionParameters = player.trackSelectionParameters
            .buildUpon()
            .setTrackTypeDisabled(type, false)
            .setOverrideForType(
                TrackSelectionOverride(group.mediaTrackGroup, i)
            )
            .build()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            result.success(null)
            return
        }
        when (call.method) {
            "open" -> {
                val args = call.arguments as? Map<*, *>
                val url = args?.get("url")?.toString() ?: ""
                val startMs = (args?.get("startMs") as? Number)?.toLong() ?: 0L
                val audioLang = args?.get("audioLanguage")?.toString()
                val subLang = args?.get("subtitleLanguage")?.toString()
                val maxVideoHeight =
                    (args?.get("maxVideoHeight") as? Number)?.toInt() ?: 0
                val headers = (args?.get("headers") as? Map<*, *>)
                    ?.entries
                    ?.associate { it.key.toString() to it.value.toString() }
                    ?: emptyMap()
                httpFactory.setDefaultRequestProperties(
                    headers.filterKeys {
                        !it.equals("User-Agent", ignoreCase = true)
                    }
                )
                headers.entries
                    .firstOrNull { it.key.equals("User-Agent", true) }
                    ?.let { httpFactory.setUserAgent(it.value) }
                    ?: httpFactory.setUserAgent("CineFinder/1.0 (Android)")
                val builder = player.trackSelectionParameters.buildUpon()
                if (maxVideoHeight > 0) {
                    // TV adaptive cap (HLS/DASH renditions). Single
                    // 4K track still plays: Media3 exceeds video
                    // constraints when no other selection exists.
                    builder.setMaxVideoSize(1920, maxVideoHeight)
                    builder.setMaxVideoBitrate(20_000_000)
                }
                if (!audioLang.isNullOrBlank()) {
                    builder.setPreferredAudioLanguage(audioLang)
                }
                if (subLang.isNullOrBlank()) {
                    // No preferred subtitle language: embedded text off;
                    // Dart overlay (external .srt/.vtt) still works.
                    builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                } else {
                    builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                    builder.setPreferredTextLanguage(subLang)
                }
                player.trackSelectionParameters = builder.build()
                val uri = if (url.startsWith("http://") ||
                    url.startsWith("https://") || url.startsWith("content://")
                ) {
                    Uri.parse(url)
                } else {
                    Uri.fromFile(java.io.File(url))
                }
                // Extensionless debrid URLs: tell ExoPlayer the
                // container from the filename hint, or extractor
                // inference can sit buffering with no error.
                val hint = (args?.get("filenameHint")?.toString() ?: "")
                    .lowercase()
                val mime = when {
                    hint.endsWith(".mkv") -> "video/x-matroska"
                    hint.endsWith(".mp4") || hint.endsWith(".m4v") ->
                        "video/mp4"
                    hint.endsWith(".webm") -> "video/webm"
                    hint.endsWith(".m3u8") ->
                        "application/x-mpegURL"
                    hint.endsWith(".mpd") -> "application/dash+xml"
                    else -> null
                }
                val item = MediaItem.Builder().setUri(uri)
                    .apply { if (mime != null) setMimeType(mime) }
                    .build()
                player.setMediaItem(item, startMs)
                player.prepare()
                player.playWhenReady = true
                result.success(null)
            }
            "play" -> { player.play(); result.success(null) }
            "pause" -> { player.pause(); result.success(null) }
            "seek" -> {
                val ms = (call.arguments as? Number)?.toLong() ?: 0L
                player.seekTo(ms.coerceAtLeast(0))
                result.success(null)
            }
            "setRate" -> {
                val rate = (call.arguments as? Number)?.toFloat() ?: 1f
                player.setPlaybackSpeed(rate.coerceIn(0.25f, 3f))
                result.success(null)
            }
            "setVolume" -> {
                val v = (call.arguments as? Number)?.toFloat() ?: 1f
                player.volume = v.coerceIn(0f, 1f)
                result.success(null)
            }
            "setAspect" -> {
                playerView.resizeMode = when (call.arguments?.toString()) {
                    "Fill" -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                    "Stretch" -> AspectRatioFrameLayout.RESIZE_MODE_FILL
                    else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
                }
                result.success(null)
            }
            "setAudioTrack" -> {
                val idx = (call.arguments as? Number)?.toInt() ?: -1
                if (idx >= 0) selectTrack(C.TRACK_TYPE_AUDIO, idx)
                result.success(null)
            }
            "setSubtitleTrack" -> {
                val idx = (call.arguments as? Number)?.toInt() ?: -1
                if (idx < 0) {
                    player.trackSelectionParameters =
                        player.trackSelectionParameters.buildUpon()
                            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
                            .build()
                } else {
                    selectTrack(C.TRACK_TYPE_TEXT, idx)
                }
                result.success(null)
            }
            "stop" -> {
                player.stop()
                player.clearMediaItems()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun dispose() {
        if (disposed) return
        disposed = true
        handler.removeCallbacks(ticker)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        player.removeListener(listener)
        playerView.player = null
        player.release()
    }
}
