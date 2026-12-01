package com.example.mesh_chat_app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.PowerManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Owns the one Flutter engine of the process.
 *
 * By default a FlutterActivity creates its engine and destroys it with the
 * activity, so pressing Back or swiping the app away would stop the mesh,
 * relaying and message notifications. Here the engine belongs to the
 * process instead: activities attach to it and detach from it, and the Dart
 * side keeps running as long as [MeshRelayService] keeps the process alive.
 */
object MeshEngine {
    private const val WAKE_TAG = "meshchat:traffic"
    private const val MAX_WAKE_MS = 60_000L

    private var engine: FlutterEngine? = null
    private var wakeLock: PowerManager.WakeLock? = null

    /** True once Dart is running (an activity re-attaching to it is "warm"). */
    val isRunning: Boolean get() = engine != null

    fun get(context: Context): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        // The constructor registers all plugins (GeneratedPluginRegistrant).
        val e = FlutterEngine(app)
        registerChannels(app, e)
        e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        engine = e
        return e
    }

    private fun registerChannels(app: Context, e: FlutterEngine) {
        val messenger = e.dartExecutor.binaryMessenger

        // Wi-Fi/Bluetooth Classic links (Android ↔ Android).
        NearbyMeshChannel(app, messenger)

        // Emergency numbers in the AI assistant: open the dialer with the
        // number filled in. ACTION_DIAL needs no CALL_PHONE permission and
        // never places the call by itself.
        MethodChannel(messenger, "meshchat/dial").setMethodCallHandler { call, result ->
            if (call.method != "dial") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val number = call.argument<String>("number") ?: ""
            if (!number.matches(Regex("[0-9+*#]{1,15}"))) {
                result.error("ARG", "Not a phone number", null)
                return@setMethodCallHandler
            }
            try {
                app.startActivity(
                    Intent(Intent.ACTION_DIAL, Uri.parse("tel:$number"))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                result.success(true)
            } catch (ex: Exception) {
                result.success(false) // no dialer (tablet)
            }
        }

        // Background relaying + battery.
        MethodChannel(messenger, "meshchat/background").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> { MeshRelayService.start(app); result.success(true) }
                    "stop" -> {
                        MeshRelayService.stop(app)
                        releaseWakeLock()
                        result.success(true)
                    }
                    "keepAwake" -> {
                        val ms = (call.argument<Number>("ms")?.toLong() ?: 20_000L)
                            .coerceIn(1_000L, MAX_WAKE_MS)
                        keepAwake(app, ms)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (ex: Exception) {
                // e.g. ForegroundServiceStartNotAllowedException
                result.error("SERVICE", ex.message, null)
            }
        }
    }

    /**
     * Keeps the CPU awake for [ms] while mesh packets are flowing in the
     * background, then lets it sleep again. Bluetooth events wake the CPU
     * by themselves, so an idle phone holds no wake lock at all (the old
     * permanent wake lock kept the CPU on 24/7).
     */
    private fun keepAwake(context: Context, ms: Long) {
        val lock = wakeLock ?: run {
            val pm = context.getSystemService(Context.POWER_SERVICE) as PowerManager
            pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_TAG).apply {
                setReferenceCounted(false)
            }.also { wakeLock = it }
        }
        // Re-acquiring a non-reference-counted lock just moves its timeout.
        lock.acquire(ms)
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
    }
}
