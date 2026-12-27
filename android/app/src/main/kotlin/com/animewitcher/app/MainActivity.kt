package com.animewitcher.app

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.speech.RecognizerIntent
import android.util.Rational
import android.view.View
import androidx.core.content.FileProvider
import com.gopeed.libgopeed.InvokeResultListener
import com.gopeed.libgopeed.Libgopeed
import com.gopeed.libgopeed.TaskEventListener
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

class MainActivity : FlutterActivity() {
    // Impeller's SurfaceProducer external-texture path corrupts video
    // presentation on Android TV sets with Mali GPUs (audio plays,
    // picture is black with glitch bands). Disable Impeller only on
    // leanback devices; phones keep it. Shell args are read before the
    // engine starts, so this must be decided natively here.
    @Suppress("DEPRECATION")
    override fun getFlutterShellArgs(): FlutterShellArgs {
        val args = super.getFlutterShellArgs()
        if (packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)) {
            args.add("--enable-impeller=false")
        }
        return args
    }

    private val CHANNEL = "com.animewitcher.app.player/pip"
    private val TV_CHANNEL = "com.animewitcher.app/tv_channel"
    private val PLAYER_CHANNEL = "com.animewitcher.app/external_player"
    private val VOICE_CHANNEL = "com.animewitcher.app/voice_search"
    private val LIBGOPEED_CHANNEL = "com.animewitcher.app/libgopeed"

    // TV voice search: the recognizer activity's result returns here.
    // Arbitrary but unlikely to collide with a plugin's request code.
    private val VOICE_REQUEST_CODE = 22083
    private var pendingVoiceResult: MethodChannel.Result? = null

    private val episodeOrientation = EpisodeOrientationStream(this)
    private var pipChannel: MethodChannel? = null
    private var isPlaying = false
    private var pipSessionActive = false
    private var pipEnabled = true
    private var pipWidth = 16
    private var pipHeight = 9

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        EventChannel(messenger, "com.animewitcher.app.player/episode_orientation")
            .setStreamHandler(episodeOrientation)

        val libgopeedTaskQueue = messenger.makeBackgroundTaskQueue()
        val libgopeedChannel = MethodChannel(
            messenger,
            LIBGOPEED_CHANNEL,
            StandardMethodCodec.INSTANCE,
            libgopeedTaskQueue,
        )
        libgopeedChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    try {
                        result.success(Libgopeed.start(call.argument<String>("cfg")))
                    } catch (error: Exception) {
                        result.error("ERROR", error.message, null)
                    }
                }
                "stop" -> {
                    Libgopeed.stop()
                    result.success(null)
                }
                "getApiServerState" -> result.success(Libgopeed.getAPIServerState())
                "startApiServer" -> result.success(Libgopeed.startAPIServer())
                "stopApiServer" -> result.success(Libgopeed.stopAPIServer())
                "restartApiServer" -> result.success(Libgopeed.restartAPIServer())
                "invoke" -> {
                    try {
                        Libgopeed.invokeAsync(
                            call.argument<String>("method") ?: "",
                            call.argument<String>("path") ?: "",
                            call.argument<String>("query") ?: "",
                            call.argument<String>("body") ?: "",
                            call.argument<Number>("requestID")?.toLong() ?: 0L,
                            object : InvokeResultListener {
                                override fun onResult(requestID: Long, success: Boolean, payload: String?) {
                                    runOnUiThread {
                                        if (success) {
                                            result.success(payload ?: "")
                                        } else {
                                            result.error("ERROR", payload ?: "InvokeAsync failed", null)
                                        }
                                    }
                                }
                            },
                        )
                    } catch (error: Exception) {
                        result.error("ERROR", error.message, null)
                    }
                }
                "subscribeTaskEvents" -> {
                    try {
                        val mask = call.argument<Number>("mask")?.toLong() ?: 0L
                        if (mask == 0L) {
                            Libgopeed.subscribeTaskEvents(0L, null)
                        } else {
                            Libgopeed.subscribeTaskEvents(
                                mask,
                                object : TaskEventListener {
                                    override fun onTaskEvent(payload: String?) {
                                        runOnUiThread {
                                            libgopeedChannel.invokeMethod("taskEvent", payload ?: "")
                                        }
                                    }
                                },
                            )
                        }
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("ERROR", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Official Android PiP: Activity.enterPictureInPictureMode +
        // PictureInPictureParams (API 26+), with setAutoEnterEnabled on
        // Android 12 so Home / gesture navigation can enter PiP.
        // https://developer.android.com/develop/ui/views/picture-in-picture
        pipChannel = MethodChannel(messenger, CHANNEL)
        pipChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "enterPip" -> {
                    applyPipArguments(call.arguments)
                    pipSessionActive = true
                    result.success(enterPipNow())
                }
                "updatePip", "setPipState" -> {
                    applyPipArguments(call.arguments)
                    refreshPipParams()
                    result.success(null)
                }
                "isPipAvailable" -> result.success(isPipSupported())
                else -> result.notImplemented()
            }
        }

        // Android TV Channel
        MethodChannel(messenger, TV_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "createTvChannel" -> {
                    TvChannelUtils.createTvChannel(this)
                    result.success(null)
                }
                "addPrograms" -> {
                    Thread {
                        val channelId = TvChannelUtils.getChannelId(this, getString(R.string.app_name))
                        if (channelId != null) {
                             val items = call.argument<List<Map<String, Any>>>("programs") ?: emptyList()
                             TvChannelUtils.addPrograms(this, channelId, items)
                             runOnUiThread { result.success(null) }
                        } else {
                             TvChannelUtils.createTvChannel(this)
                             val newId = TvChannelUtils.getChannelId(this, getString(R.string.app_name))
                             if (newId != null) {
                                  val items = call.argument<List<Map<String, Any>>>("programs") ?: emptyList()
                                  TvChannelUtils.addPrograms(this, newId, items)
                                  runOnUiThread { result.success(null) }
                             } else {
                                  runOnUiThread { result.error("NO_CHANNEL", "Channel not found and creation failed", null) }
                             }
                        }
                    }.start()
                }
                "deleteStoredPrograms" -> {
                    Thread {
                        TvChannelUtils.deleteStoredPrograms(this)
                        runOnUiThread { result.success(null) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }

        // External Player Channel — uses native Intent to avoid Uri.parse() issues
        MethodChannel(messenger, PLAYER_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "launchVideoInPlayer") {
                val videoUrl = call.argument<String>("url") ?: run {
                    result.error("INVALID_ARGS", "url is required", null)
                    return@setMethodCallHandler
                }
                val packageName = call.argument<String>("package")
                val mimeType = call.argument<String>("mimeType") ?: "video/*"
                val title = call.argument<String>("title")

                try {
                    val uri = if (videoUrl.startsWith("file://") || (videoUrl.startsWith("/") && File(videoUrl).exists())) {
                        val filePath = if (videoUrl.startsWith("file://")) {
                            videoUrl.substring(7)
                        } else {
                            videoUrl
                        }
                        FileProvider.getUriForFile(this, "${applicationContext.packageName}.fileProvider", File(filePath))
                    } else {
                        Uri.parse(videoUrl)
                    }

                    val intent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, mimeType)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        if (!packageName.isNullOrEmpty()) setPackage(packageName)
                        if (!title.isNullOrEmpty()) {
                            putExtra("title", title)
                            putExtra("android.intent.extra.TITLE", title)
                        }
                    }
                    startActivity(intent)
                    result.success(true)
                } catch (e: android.content.ActivityNotFoundException) {
                    result.success(false) // Player not installed / not found
                } catch (e: Exception) {
                    result.error("LAUNCH_ERROR", e.message, null)
                }
            } else {
                result.notImplemented()
            }
        }

        // Voice Search Channel (TV) — system recognizer activity via
        // RecognizerIntent. The recognizer app owns the microphone, so
        // no RECORD_AUDIO permission is needed here; Dart only ever
        // receives the recognized text (or null when the user backs
        // out). Dart probes "isAvailable" first and hides the mic
        // button entirely on sets without a recognizer.
        MethodChannel(messenger, VOICE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "isAvailable" -> result.success(isVoiceSearchAvailable())
                "recognize" -> startVoiceRecognition(
                    call.argument<String>("prompt"),
                    result
                )
                else -> result.notImplemented()
            }
        }
    }

    private fun voiceRecognitionIntent(prompt: String?): Intent {
        return Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            // Free-form dictation, not web-search phrasing: titles are
            // spoken as plain phrases.
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
            )
            // Arabic first (the catalogue is searched in Arabic), with
            // English offered as an additional language for recognizers
            // that support bilingual input — the extra is undocumented
            // and simply ignored where unsupported. If ar-EG itself is
            // unsupported, ONLY_RETURN_LANGUAGE_PREFERENCE=false lets
            // the recognizer fall back to the device language instead
            // of failing outright.
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "ar-EG")
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, "ar-EG")
            putExtra(RecognizerIntent.EXTRA_ONLY_RETURN_LANGUAGE_PREFERENCE, false)
            putExtra(
                "android.speech.extra.ADDITIONAL_LANGUAGES",
                arrayOf("en-US")
            )
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
            if (!prompt.isNullOrEmpty()) {
                putExtra(RecognizerIntent.EXTRA_PROMPT, prompt)
            }
        }
    }

    private fun isVoiceSearchAvailable(): Boolean {
        // Needs the matching <queries> entry in the manifest, or
        // package visibility hides the recognizer on Android 11+.
        return voiceRecognitionIntent(null)
            .resolveActivity(packageManager) != null
    }

    @Suppress("DEPRECATION") // startActivityForResult, as in onActivityResult
    private fun startVoiceRecognition(prompt: String?, result: MethodChannel.Result) {
        if (pendingVoiceResult != null) {
            result.error("ALREADY_RUNNING", "Voice recognition already in progress", null)
            return
        }
        if (!isVoiceSearchAvailable()) {
            result.error("UNAVAILABLE", "No speech recognizer on this device", null)
            return
        }
        pendingVoiceResult = result
        try {
            startActivityForResult(voiceRecognitionIntent(prompt), VOICE_REQUEST_CODE)
        } catch (e: android.content.ActivityNotFoundException) {
            pendingVoiceResult = null
            result.error("UNAVAILABLE", e.message, null)
        } catch (e: Exception) {
            pendingVoiceResult = null
            result.error("RECOGNIZE_ERROR", e.message, null)
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // Plugins still get every result, ours included.
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != VOICE_REQUEST_CODE) return
        val pending = pendingVoiceResult ?: return
        pendingVoiceResult = null
        if (resultCode != Activity.RESULT_OK) {
            // Backing out of the recognizer (and, on some sets, saying
            // nothing) is a cancellation, not an error: Dart stays
            // silent and keeps the current query.
            pending.success(null)
            return
        }
        val text = data
            ?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            ?.firstOrNull { it.isNotBlank() }
            ?.trim()
        if (text.isNullOrEmpty()) {
            pending.error("NO_MATCH", "Recognizer returned no text", null)
        } else {
            pending.success(text)
        }
    }

    private fun applyPipArguments(raw: Any?) {
        val args = raw as? Map<*, *> ?: return
        (args["isPlaying"] as? Boolean)?.let { isPlaying = it }
        (args["active"] as? Boolean)?.let { pipSessionActive = it }
        (args["enabled"] as? Boolean)?.let { pipEnabled = it }
        intArg(args, "width")?.let { if (it > 0) pipWidth = it }
        intArg(args, "height")?.let { if (it > 0) pipHeight = it }
    }

    private fun intArg(args: Map<*, *>, key: String): Int? {
        return when (val raw = args[key]) {
            is Int -> raw
            is Long -> raw.toInt()
            is Double -> raw.toInt()
            is Float -> raw.toInt()
            else -> null
        }
    }

    private fun isPipSupported(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun shouldAutoEnterPip(): Boolean {
        return pipSessionActive && pipEnabled && isPlaying && isPipSupported()
    }

    private fun pipAspectRatio(): Rational {
        val ratio = pipWidth.toDouble() / pipHeight.toDouble()
        val min = 1.0 / 2.39
        val max = 2.39
        return when {
            ratio < min -> Rational(100, 239)
            ratio > max -> Rational(239, 100)
            else -> Rational(pipWidth, pipHeight)
        }
    }

    private fun sourceRectHint(): Rect {
        val hint = Rect()
        findViewById<View>(android.R.id.content)?.getGlobalVisibleRect(hint)
        if (hint.width() <= 0 || hint.height() <= 0) {
            window.decorView.getGlobalVisibleRect(hint)
        }
        return hint
    }

    private fun buildPipParams(): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(pipAspectRatio())
            .setSourceRectHint(sourceRectHint())
            .setActions(createPipActions())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(shouldAutoEnterPip())
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    private fun refreshPipParams() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !isPipSupported()) return
        try {
            setPictureInPictureParams(buildPipParams())
        } catch (_: IllegalStateException) {
        } catch (_: IllegalArgumentException) {
        }
    }

    private fun enterPipNow(): Boolean {
        if (!isPipSupported() || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        if (isInPictureInPictureMode) return true
        return try {
            enterPictureInPictureMode(buildPipParams())
        } catch (_: IllegalStateException) {
            false
        } catch (_: IllegalArgumentException) {
            false
        }
    }
    
    // Action Constants
    private val ACTION_MEDIA_CONTROL = "media_control"
    private val EXTRA_CONTROL_TYPE = "control_type"
    private val CONTROL_TYPE_PLAY = 1
    private val CONTROL_TYPE_PAUSE = 2
    private val CONTROL_TYPE_REWIND = 3
    private val CONTROL_TYPE_FORWARD = 4

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == ACTION_MEDIA_CONTROL) {
                val type = intent.getIntExtra(EXTRA_CONTROL_TYPE, 0)
                val method = when (type) {
                    CONTROL_TYPE_PLAY -> "play"
                    CONTROL_TYPE_PAUSE -> "pause"
                    CONTROL_TYPE_REWIND -> "seekBackward"
                    CONTROL_TYPE_FORWARD -> "seekForward"
                    else -> null
                }
                if (method != null) {
                    pipChannel?.invokeMethod(method, null)
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val filter = IntentFilter(ACTION_MEDIA_CONTROL)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                registerReceiver(receiver, filter)
            }
        }
    }

    override fun onDestroy() {
        // Never leave Dart awaiting a recognizer that can no longer
        // report back; the reply is best-effort if the engine is gone.
        try {
            pendingVoiceResult?.error("UNAVAILABLE", "Activity destroyed", null)
        } catch (_: Exception) {
        }
        pendingVoiceResult = null
        episodeOrientation.stop()
        pipSessionActive = false
        super.onDestroy()
        try {
            unregisterReceiver(receiver)
        } catch (_: Exception) {
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Android 12+ uses setAutoEnterEnabled instead of this callback.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return
        if (shouldAutoEnterPip()) {
            enterPipNow()
        }
    }

    private fun mediaControlIntent(controlType: Int): Intent {
        return Intent(ACTION_MEDIA_CONTROL).apply {
            setPackage(packageName)
            putExtra(EXTRA_CONTROL_TYPE, controlType)
        }
    }

    private fun createPipActions(): List<RemoteAction> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return emptyList()

        val actions = mutableListOf<RemoteAction>()
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

        val rewindPendingIntent = PendingIntent.getBroadcast(
            this, CONTROL_TYPE_REWIND, mediaControlIntent(CONTROL_TYPE_REWIND), flags
        )
        actions.add(
            RemoteAction(
                Icon.createWithResource(this, R.drawable.ic_replay_10),
                "Rewind",
                "Rewind 10s",
                rewindPendingIntent
            )
        )

        val playPauseReqCode = if (isPlaying) CONTROL_TYPE_PAUSE else CONTROL_TYPE_PLAY
        val playPausePendingIntent = PendingIntent.getBroadcast(
            this, playPauseReqCode, mediaControlIntent(playPauseReqCode), flags
        )
        val playPauseTitle = if (isPlaying) "Pause" else "Play"
        val playPauseIconIdx = if (isPlaying) R.drawable.ic_pause else R.drawable.ic_play_arrow
        actions.add(
            RemoteAction(
                Icon.createWithResource(this, playPauseIconIdx),
                playPauseTitle,
                playPauseTitle,
                playPausePendingIntent
            )
        )

        val forwardPendingIntent = PendingIntent.getBroadcast(
            this, CONTROL_TYPE_FORWARD, mediaControlIntent(CONTROL_TYPE_FORWARD), flags
        )
        actions.add(
            RemoteAction(
                Icon.createWithResource(this, R.drawable.ic_forward_10),
                "Forward",
                "Forward 10s",
                forwardPendingIntent
            )
        )

        return actions
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: android.content.res.Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipChannel?.invokeMethod("pipModeChanged", isInPictureInPictureMode)
        refreshPipParams()
    }
}
