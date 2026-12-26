package com.ddnovelreader

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    private val CHANNEL = "com.ddnovelreader/volume_keys"
    private val SHARE_CHANNEL = "com.ddnovelreader/share_intent"
    private var channel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private var pendingShareIntent: Intent? = null
    private var currentIntentConsumed = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (isShareIntent(intent)) pendingShareIntent = intent
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (isShareIntent(intent)) {
            pendingShareIntent = intent
            currentIntentConsumed = false
            shareChannel?.invokeMethod("onShared", null)
        }
    }

    private fun isShareIntent(intent: Intent?): Boolean {
        if (intent == null) return false
        val action = intent.action ?: return false
        return action == Intent.ACTION_SEND ||
            action == Intent.ACTION_SEND_MULTIPLE ||
            action == Intent.ACTION_VIEW
    }

    private fun copyUriToInbox(uri: Uri): String? {
        return try {
            val inbox = File(filesDir, "shared_inbox")
            if (!inbox.exists()) inbox.mkdirs()
            var name = "shared_${System.currentTimeMillis()}"
            try {
                contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val idx = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) c.getString(idx)?.let { if (it.isNotBlank()) name = it }
                    }
                }
            } catch (_: Exception) {}
            name = name.replace(Regex("[\\\\/:*?\"<>|]"), "_")
            val dst = File(inbox, "${System.currentTimeMillis()}_$name")
            contentResolver.openInputStream(uri)?.use { input ->
                dst.outputStream().use { output -> input.copyTo(output) }
            } ?: return null
            dst.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun extractSharedPaths(intent: Intent?): List<String> {
        if (intent == null) return emptyList()
        val out = ArrayList<String>()
        val action = intent.action
        if (action == Intent.ACTION_SEND) {
            val uri = if (android.os.Build.VERSION.SDK_INT >= 33)
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            else @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
            if (uri != null) copyUriToInbox(uri)?.let { out.add(it) }
            val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            if (out.isEmpty() && !text.isNullOrBlank() && !text.startsWith("http://") && !text.startsWith("https://")) {
                try {
                    val inbox = File(filesDir, "shared_inbox")
                    if (!inbox.exists()) inbox.mkdirs()
                    val dst = File(inbox, "shared_${System.currentTimeMillis()}.txt")
                    dst.writeText(text)
                    out.add(dst.absolutePath)
                } catch (_: Exception) {}
            }
        } else if (action == Intent.ACTION_SEND_MULTIPLE) {
            val uris = if (android.os.Build.VERSION.SDK_INT >= 33)
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            else @Suppress("DEPRECATION") intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            uris?.forEach { u -> copyUriToInbox(u)?.let { out.add(it) } }
        } else if (action == Intent.ACTION_VIEW) {
            intent.data?.let { u -> copyUriToInbox(u)?.let { out.add(it) } }
        }
        return out
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (!flutterEngine.plugins.has(SystemSpeechPlugin::class.java)) {
            flutterEngine.plugins.add(SystemSpeechPlugin())
        }
        if (!flutterEngine.plugins.has(NotificationPermissionPlugin::class.java)) {
            flutterEngine.plugins.add(NotificationPermissionPlugin())
        }
        if (!flutterEngine.plugins.has(DisplayCutoutPlugin::class.java)) {
            flutterEngine.plugins.add(DisplayCutoutPlugin())
        }
        if (!flutterEngine.plugins.has(NetworkConnectivityPlugin::class.java)) {
            flutterEngine.plugins.add(NetworkConnectivityPlugin())
        }
        volumeControlStream = android.media.AudioManager.STREAM_MUSIC
        val logChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.ddnovelreader/debug_log")
        logChannel.setMethodCallHandler { call, _ ->
            if (call.method == "log") {
                android.util.Log.i("DDReader", call.arguments as? String ?: "")
            }
        }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getMediaVolume" -> {
                    val am = getSystemService(AUDIO_SERVICE) as android.media.AudioManager
                    val max = am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)
                    val cur = am.getStreamVolume(android.media.AudioManager.STREAM_MUSIC)
                    result.success(if (max > 0) cur.toDouble() / max else 1.0)
                }
                "setMediaVolume" -> {
                    val v = (call.arguments as Number).toFloat().coerceIn(0f, 1f)
                    val am = getSystemService(AUDIO_SERVICE) as android.media.AudioManager
                    val max = am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)
                    am.setStreamVolume(android.media.AudioManager.STREAM_MUSIC, (v * max).toInt(), 0)
                    result.success(null)
                }
                "setKeepScreenOn" -> {
                    val on = call.arguments as Boolean
                    runOnUiThread {
                        if (on) {
                            window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(null)
                }
                "setScreenBrightness" -> {
                    val v = (call.arguments as Number).toFloat().coerceIn(0.01f, 1f)
                    runOnUiThread {
                        val lp = window.attributes
                        lp.screenBrightness = v
                        window.attributes = lp
                    }
                    result.success(null)
                }
                "resetScreenBrightness" -> {
                    runOnUiThread {
                        val lp = window.attributes
                        lp.screenBrightness = -1f
                        window.attributes = lp
                    }
                    result.success(null)
                }
                "getSystemBrightness" -> {
                    val value = android.provider.Settings.System.getInt(
                        contentResolver, android.provider.Settings.System.SCREEN_BRIGHTNESS, 128)
                    result.success((value / 255.0).coerceIn(0.0, 1.0))
                }
                else -> result.notImplemented()
            }
        }
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL)
        shareChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getSharedFiles" -> {
                    val it = pendingShareIntent ?: if (!currentIntentConsumed) intent else null
                    val paths = if (it != null && isShareIntent(it)) {
                        currentIntentConsumed = true
                        pendingShareIntent = null
                        extractSharedPaths(it)
                    } else emptyList()
                    result.success(paths)
                }
                else -> result.notImplemented()
            }
        }
    }

}
