package com.albatariq.app

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

class ProviderOnlineService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!ProviderAlerts.hasSession(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        val incoming = intent?.takeIf { it.action == ACTION_RING }
        // Workshops stay connected. A customer alert only needs the service long
        // enough to open the screen, without the "waiting for requests" notice.
        val transient = incoming != null && !ProviderAlerts.isProvider(this)
        startAsForeground(incoming)
        if (incoming != null) {
            ProviderAlerts.presentFromService(this, incoming)
        }
        if (transient) {
            if (Build.VERSION.SDK_INT >= 24) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        if (ProviderAlerts.isProvider(this) && ProviderAlerts.hasSession(this)) ensure(applicationContext)
        super.onTaskRemoved(rootIntent)
    }

    private fun startAsForeground(incoming: Intent?) {
        val notification = ProviderAlerts.foregroundNotification(this, incoming)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(
                ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MANIFEST,
            )
        } else {
            startForeground(ID, notification)
        }
    }

    companion object {
        const val ACTION_ENSURE = "com.albatariq.app.ENSURE_PROVIDER_ONLINE"
        const val ACTION_RING = "com.albatariq.app.RING_PROVIDER_OFFER"
        const val ID = 42
        private const val LOG_TAG = "ProviderOnline"

        fun ensure(context: Context) {
            if (!ProviderAlerts.hasSession(context)) return
            start(context, Intent(context, ProviderOnlineService::class.java).setAction(ACTION_ENSURE))
        }

        fun ring(context: Context, incoming: Intent) {
            start(
                context,
                Intent(context, ProviderOnlineService::class.java).apply {
                    action = ACTION_RING
                    incoming.extras?.let { putExtras(it) }
                },
            )
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ProviderOnlineService::class.java))
        }

        fun restore(context: Context) = ensure(context)

        private fun start(context: Context, intent: Intent) {
            val app = context.applicationContext
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    app.startForegroundService(intent)
                } else {
                    app.startService(intent)
                }
            } catch (e: RuntimeException) {
                Log.w(LOG_TAG, "Could not keep provider online", e)
            }
        }
    }
}
