package com.example.mesh_chat_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/**
 * Foreground service that keeps the app process (and its Flutter engine,
 * see [MeshEngine]) alive while the screen is off, the app is in the
 * background or its activity was closed. This is what lets the phone keep
 * relaying for others and show notifications for new messages.
 *
 * It does no work itself: BLE runs in the app as usual. It holds **no**
 * permanent wake lock: Bluetooth wakes the CPU when packets arrive, and the
 * Dart side takes short timed wake locks while traffic flows (see
 * `MeshEngine.keepAwake`). The persistent notification is required by
 * Android for foreground services.
 */
class MeshRelayService : Service() {

    companion object {
        private const val CHANNEL_ID = "mesh_relay"
        private const val NOTIFICATION_ID = 7071

        fun start(context: Context) {
            val intent = Intent(context, MeshRelayService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, MeshRelayService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        createChannel()
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
        } else {
            0
        }
        ServiceCompat.startForeground(this, NOTIFICATION_ID, buildNotification(), type)
        // If the system kills the process, don't restart the service
        // without the Flutter engine: the app restarts it on next launch.
        return START_NOT_STICKY
    }

    private fun buildNotification(): Notification {
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_message)
            .setContentTitle("Mesh Chat is active")
            .setContentText("Receiving and relaying encrypted messages nearby")
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(open)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Mesh relay", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shown while the phone stays connected to the mesh in the background"
                    setShowBadge(false)
                }
            )
        }
    }
}
