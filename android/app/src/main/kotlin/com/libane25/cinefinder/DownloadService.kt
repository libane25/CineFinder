package com.libane25.cinefinder

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Foreground service that exists ONLY while a download is active.
 * Dart starts/updates it on download progress and stops it immediately
 * on pause / complete / cancel — no idle running, no battery drain.
 */
class DownloadService : Service() {
    companion object {
        const val ACTION_PAUSE = "com.libane25.cinefinder.DOWNLOAD_PAUSE"
        const val ACTION_CANCEL = "com.libane25.cinefinder.DOWNLOAD_CANCEL"
        const val EXTRA_ID = "id"
        private const val CHANNEL = "downloads"
        private const val NOTIF_ID = 4201
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PAUSE, ACTION_CANCEL -> {
                // Forward to Dart via MainActivity's receiver; Dart pauses/
                // cancels and stops this service.
                sendBroadcast(Intent(intent.action).apply {
                    setPackage(packageName)
                    putExtra(EXTRA_ID, intent.getStringExtra(EXTRA_ID))
                })
                return START_NOT_STICKY
            }
        }
        val id = intent?.getStringExtra(EXTRA_ID) ?: ""
        val title = intent?.getStringExtra("title") ?: "Downloading"
        val text = intent?.getStringExtra("text") ?: ""
        val percent = intent?.getIntExtra("percent", -1) ?: -1
        val notif = buildNotification(id, title, text, percent)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIF_ID, notif)
        }
        return START_NOT_STICKY
    }

    private fun actionIntent(action: String, id: String, code: Int): PendingIntent {
        val intent = Intent(this, DownloadService::class.java).apply {
            this.action = action
            putExtra(EXTRA_ID, id)
        }
        return PendingIntent.getService(
            this, code, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun buildNotification(id: String, title: String, text: String, percent: Int): Notification {
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Downloads", NotificationManager.IMPORTANCE_LOW)
            )
        }
        val openIntent = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openIntent)
            .addAction(
                Notification.Action.Builder(
                    null, "Pause", actionIntent(ACTION_PAUSE, id, 1)
                ).build()
            )
            .addAction(
                Notification.Action.Builder(
                    null, "Cancel", actionIntent(ACTION_CANCEL, id, 2)
                ).build()
            )
        if (percent >= 0) builder.setProgress(100, percent, false)
        else builder.setProgress(0, 0, true)
        return builder.build()
    }
}
