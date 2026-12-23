package com.libane25.cinefinder

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.util.Log
import android.view.ContextThemeWrapper
import android.net.Uri
import android.view.View
import androidx.mediarouter.app.MediaRouteButton
import androidx.mediarouter.app.MediaRouteChooserDialog
import androidx.mediarouter.app.MediaRouteControllerDialog
import androidx.mediarouter.media.MediaRouteSelector
import com.google.android.gms.cast.CastMediaControlIntent
import com.google.android.gms.cast.MediaInfo
import com.google.android.gms.cast.MediaLoadOptions
import com.google.android.gms.cast.MediaMetadata
import com.google.android.gms.cast.MediaTrack
import com.google.android.gms.cast.framework.CastButtonFactory
import com.google.android.gms.cast.framework.CastContext
import com.google.android.gms.cast.framework.CastOptions
import com.google.android.gms.cast.framework.CastSession
import com.google.android.gms.cast.framework.OptionsProvider
import com.google.android.gms.cast.framework.SessionManagerListener
import com.google.android.gms.cast.framework.SessionProvider
import com.google.android.gms.cast.framework.media.RemoteMediaClient
import com.google.android.gms.common.images.WebImage
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import io.flutter.plugin.common.StandardMessageCodec

/** Default Media Receiver app id (Google's). */
const val CAST_RECEIVER_ID = "CC1AD845"

class CineFinderCastOptionsProvider : OptionsProvider {
    override fun getCastOptions(context: Context): CastOptions {
        return CastOptions.Builder()
            .setReceiverApplicationId(CAST_RECEIVER_ID)
            .build()
    }

    override fun getAdditionalSessionProviders(
        context: Context
    ): List<SessionProvider>? = null
}

/**
 * Chromecast sender: Dart queues media with `load`, native loads it
 * on the current session or as soon as the user picks a device with
 * the Cast button. Local player is paused by Dart on `casting` event.
 */
class CastManager(
    private val context: Context,
    messenger: BinaryMessenger
) : MethodChannel.MethodCallHandler, SessionManagerListener<CastSession> {

    private val channel = MethodChannel(messenger, "cinefinder/cast")
    private var pending: Map<*, *>? = null
    private var listening = false
    // Retained so the picker isn't GC'd while on screen.
    private var pickerDialog: android.app.Dialog? = null

    private fun activity(): Activity? {
        var c: Context? = context
        while (c is ContextWrapper) {
            if (c is Activity) return c
            c = c.baseContext
        }
        return null
    }

    init {
        channel.setMethodCallHandler(this)
    }

    private fun castContext(): CastContext? = try {
        CastContext.getSharedInstance(context)
    } catch (_: Exception) {
        null
    }

    private fun ensureListener() {
        if (listening) return
        val sm = castContext()?.sessionManager ?: return
        sm.addSessionManagerListener(this, CastSession::class.java)
        listening = true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "load" -> {
                ensureListener()
                val args = call.arguments as? Map<*, *>
                if (args == null) {
                    result.success(false)
                    return
                }
                pending = args
                val session = castContext()?.sessionManager?.currentCastSession
                if (session != null && session.isConnected) {
                    loadOn(session, args)
                }
                // true = queued; loads when device picked if not yet.
                result.success(true)
            }
            "stop" -> {
                pending = null
                try {
                    castContext()?.sessionManager?.currentCastSession
                        ?.remoteMediaClient?.stop()
                } catch (_: Exception) {
                }
                result.success(null)
            }
            "showPicker" -> showPicker(result)
            "isCasting" -> {
                val s = castContext()?.sessionManager?.currentCastSession
                result.success(s != null && s.isConnected)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Opens the real device picker. MediaRouteChooserDialog is an
     * AppCompatDialog: with the plain FlutterActivity theme it throws
     * "You need to use a Theme.AppCompat theme" on show() — that was
     * the bug (exception swallowed, Dart toasted, no picker). Wrap
     * the activity in an AppCompat dialog theme, show on UI thread,
     * and report success only once the dialog is actually showing.
     */
    private fun showPicker(result: MethodChannel.Result) {
        val activity = activity()
        if (activity == null || activity.isFinishing) {
            result.success(false)
            return
        }
        activity.runOnUiThread {
            try {
                ensureListener()
                // Init CastContext so discovery/session manager exist.
                castContext()
                val themed = ContextThemeWrapper(
                    activity,
                    R.style.CastPickerTheme
                )
                val selector = MediaRouteSelector.Builder()
                    .addControlCategory(
                        CastMediaControlIntent.categoryForCast(CAST_RECEIVER_ID))
                    .build()
                val session =
                    castContext()?.sessionManager?.currentCastSession
                val dialog: android.app.Dialog =
                    if (session != null && session.isConnected) {
                        // Controller dialog has no routeSelector API;
                        // it controls the already-selected route.
                        MediaRouteControllerDialog(themed)
                    } else {
                        MediaRouteChooserDialog(themed).apply {
                            setRouteSelector(selector)
                        }
                    }
                pickerDialog?.dismiss()
                pickerDialog = dialog
                dialog.setOnDismissListener { pickerDialog = null }
                dialog.show()
                result.success(dialog.isShowing)
            } catch (e: Exception) {
                Log.e("CineFinderCast", "showPicker failed", e)
                result.success(false)
            }
        }
    }

    private fun loadOn(session: CastSession, args: Map<*, *>) {
        val url = args["url"]?.toString() ?: return
        val title = args["title"]?.toString() ?: "CineFinder"
        val poster = args["poster"]?.toString()
        val contentType = args["contentType"]?.toString() ?: "video/mp4"
        val positionMs = (args["positionMs"] as? Number)?.toLong() ?: 0L

        val metadata = MediaMetadata(MediaMetadata.MEDIA_TYPE_MOVIE).apply {
            putString(MediaMetadata.KEY_TITLE, title)
            if (!poster.isNullOrEmpty()) {
                addImage(WebImage(Uri.parse(poster)))
            }
        }
        val tracks = mutableListOf<MediaTrack>()
        val subs = args["subtitles"] as? List<*>
        subs?.forEachIndexed { i, raw ->
            val sub = raw as? Map<*, *> ?: return@forEachIndexed
            val subUrl = sub["url"]?.toString() ?: return@forEachIndexed
            // Cast text tracks must be WebVTT.
            if (!subUrl.lowercase().contains(".vtt")) return@forEachIndexed
            tracks.add(
                MediaTrack.Builder(i.toLong() + 1, MediaTrack.TYPE_TEXT)
                    .setName(sub["label"]?.toString() ?: "Subtitles")
                    .setSubtype(MediaTrack.SUBTYPE_SUBTITLES)
                    .setContentId(subUrl)
                    .setContentType("text/vtt")
                    .setLanguage(sub["lang"]?.toString() ?: "en")
                    .build()
            )
        }
        val mediaInfo = MediaInfo.Builder(url)
            .setStreamType(MediaInfo.STREAM_TYPE_BUFFERED)
            .setContentType(contentType)
            .setMetadata(metadata)
            .apply { if (tracks.isNotEmpty()) setMediaTracks(tracks) }
            .build()
        val options = MediaLoadOptions.Builder()
            .setAutoplay(true)
            .setPlayPosition(positionMs)
            .apply {
                if (tracks.isNotEmpty()) {
                    setActiveTrackIds(longArrayOf(tracks.first().id))
                }
            }
            .build()
        val client: RemoteMediaClient? = session.remoteMediaClient
        client?.load(mediaInfo, options)
        channel.invokeMethod("casting", session.castDevice?.friendlyName)
    }

    override fun onSessionStarted(session: CastSession, sessionId: String) {
        pending?.let { loadOn(session, it) }
    }

    override fun onSessionResumed(session: CastSession, wasSuspended: Boolean) {
        pending?.let { loadOn(session, it) }
    }

    override fun onSessionEnded(session: CastSession, error: Int) {
        channel.invokeMethod("castEnded", null)
    }

    override fun onSessionStarting(session: CastSession) {}
    override fun onSessionStartFailed(session: CastSession, error: Int) {
        channel.invokeMethod("castFailed", error)
    }
    override fun onSessionEnding(session: CastSession) {}
    override fun onSessionResuming(session: CastSession, sessionId: String) {}
    override fun onSessionResumeFailed(session: CastSession, error: Int) {}
    override fun onSessionSuspended(session: CastSession, reason: Int) {}
}

class CastButtonView(context: Context) : PlatformView {
    private val button: MediaRouteButton = MediaRouteButton(context).apply {
        try {
            CastButtonFactory.setUpMediaRouteButton(context, this)
        } catch (_: Exception) {
        }
    }

    override fun getView(): View = button
    override fun dispose() {}
}

class CastButtonViewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        return CastButtonView(context)
    }
}
