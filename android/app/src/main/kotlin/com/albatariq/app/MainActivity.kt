package com.albatariq.app

import android.app.NotificationManager
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var providerChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ProviderAlerts.createChannels(this)
        if (savedInstanceState == null) recordProviderOpen(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        providerChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ProviderAlerts.CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCapabilities" -> result.success(mapOf("androidOverlay" to ProviderAlerts.supported))
                    "canDrawOverlays" -> result.success(ProviderAlerts.canDrawOverlays(this@MainActivity))
                    "openOverlaySettings" -> result.success(ProviderAlerts.openIncomingSettings(this@MainActivity))
                    "areNotificationsEnabled" -> result.success(
                        getSystemService(NotificationManager::class.java).areNotificationsEnabled(),
                    )
                    "openNotificationSettings" -> {
                        startActivity(
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(
                                Settings.EXTRA_APP_PACKAGE,
                                packageName,
                            ),
                        )
                        result.success(true)
                    }
                    "setProviderSession" -> {
                        val args = call.arguments
                        val uid = when (args) {
                            is String -> args
                            is Map<*, *> -> args["uid"] as? String
                            else -> null
                        }
                        val provider = args is Map<*, *> && args["provider"] == true
                        if (uid != null && uid.isBlank()) {
                            result.error("invalid_uid", "Expected a UID or null.", null)
                        } else {
                            ProviderAlerts.setSession(this@MainActivity, uid, provider)
                            if (uid != null) ProviderAlerts.promptBackgroundAccess(this@MainActivity)
                            result.success(null)
                        }
                    }
                    "takePendingOpen" -> result.success(ProviderAlerts.takePendingOpen(this@MainActivity))
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        providerChannel?.setMethodCallHandler(null)
        providerChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        recordProviderOpen(intent)
    }

    private fun recordProviderOpen(intent: Intent?) {
        val open = intent?.let { ProviderAlerts.recordOpen(this, it) } ?: return
        // Flutter drains takePendingOpen on this signal or after a cold start.
        providerChannel?.invokeMethod("openOffer", open)
    }

}
