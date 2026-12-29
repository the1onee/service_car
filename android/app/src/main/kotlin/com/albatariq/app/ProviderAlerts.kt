package com.albatariq.app

import android.app.Activity
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.SoundPool
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import android.provider.Settings
import android.util.Log
import com.google.android.gms.tasks.Task
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.Source
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingReceiver
import org.json.JSONObject
import java.util.UUID
import kotlin.math.roundToInt

class ProviderOfferReceiver : FlutterFirebaseMessagingReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != "com.google.android.c2dm.intent.RECEIVE") {
            super.onReceive(context, intent)
            return
        }
        val extras = intent.extras
        if (extras != null && ProviderAlerts.supported) {
            val message = RemoteMessage(extras)
            val data = message.data.toMutableMap()
            message.notification?.title?.let { data.putIfAbsent("title", it) }
            message.notification?.body?.let { data.putIfAbsent("body", it) }
            val kind = ProviderAlerts.alertKind(data["type"], data["title"])
            if (kind != null) {
                data[ProviderAlerts.KIND_KEY] = kind
                if (ProviderAlerts.receive(context.applicationContext, data)) return
            }
        }
        super.onReceive(context, intent)
    }
}

internal object ProviderAlerts {
    const val CHANNEL = "barrr/provider_alerts"
    const val KIND_KEY = "kind"
    private const val DEFAULT_CHANNEL = "high_importance_channel"
    private const val PROVIDER_CHANNEL = "provider_requests_v2"
    private const val LEGACY_PROVIDER_CHANNEL = "provider_requests_v1"
    private const val CUSTOMER_CHANNEL = "customer_quotes_v2"
    private const val ONLINE_CHANNEL = "provider_online_v1"
    private const val TAG_PREFIX = "barrr.provider:"
    private const val ACTION_OPEN = "com.albatariq.app.OPEN_PROVIDER_OFFER"
    private const val ACTION_INCOMING = "com.albatariq.app.INCOMING_PROVIDER_OFFER"
    private const val PREFS = "barrr.provider.alerts"
    private const val UID = "uid"
    private const val NONCE = "sessionNonce"
    private const val PENDING_OPEN = "pendingOpen"
    private const val CLICK_ID = "clickId"
    private const val LAST_CLICK = "lastClick"
    private const val BATTERY_PROMPTED = "batteryPrompted"
    private const val PRICE = "price"
    private const val PROVIDER = "provider"
    private const val KIND = "kind"
    private const val SOUND_MS = 3_000L
    const val SCREEN_MS = 30_000L
    private const val LOG_TAG = "ProviderAlerts"

    internal data class Offer(
        val jobId: String,
        val offerId: String,
        val recipientUid: String,
        val expiresAtMs: Long,
        val kind: String = "offer",
    ) {
        val expired: Boolean
            get() = expiresAtMs > 0 && expiresAtMs <= System.currentTimeMillis()
        val uri: Uri
            get() = Uri.Builder().scheme("barrr-provider-offer")
                .appendPath(jobId).appendPath(offerId).build()
        val tag: String
            get() = "$TAG_PREFIX$uri"

        fun payload(): Map<String, String> = mapOf(
            "type" to kind, "jobId" to jobId, "offerId" to offerId, "recipientUid" to recipientUid,
        )
    }

    internal data class Incoming(
        val offer: Offer,
        val title: String,
        val body: String,
        val nonce: String,
        val serviceId: String = "",
    )

    val supported: Boolean get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
    private val handler = Handler(Looper.getMainLooper())
    private val stopSound = Runnable { stopIncomingSound() }
    private var rangTag: String? = null
    private var soundUntil = 0L
    private var lastIncoming: Incoming? = null
    private var incomingActivity: Activity? = null
    private var incomingPlayer: MediaPlayer? = null
    private var soundPool: SoundPool? = null
    private var soundStreamId = 0
    private var alarmFocus: AudioFocusRequest? = null
    private var vibrator: Vibrator? = null
    private var alarmAudio: AudioManager? = null
    private var restoredAlarmVolume: Int? = null

    fun canDrawOverlays(context: Context): Boolean = supported && Settings.canDrawOverlays(context)

    fun canUseFullScreenIntent(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 34) return true
        return notifications(context).canUseFullScreenIntent()
    }

    fun isProvider(context: Context): Boolean = preferences(context).getBoolean(PROVIDER, false)

    fun hasSession(context: Context): Boolean =
        preferences(context).getString(UID, null).isNullOrBlank().not() &&
            preferences(context).contains(NONCE)

    fun createChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        fun sound(resId: Int): Uri = Uri.Builder().scheme("android.resource")
            .authority(context.packageName).appendPath("raw")
            .appendPath(context.resources.getResourceEntryName(resId)).build()
        val notify = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
        val alarm = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .setLegacyStreamType(AudioManager.STREAM_ALARM).build()

        val manager = notifications(context)
        manager.deleteNotificationChannel("provider_alarm_v1")
        manager.deleteNotificationChannel("provider_requests_quiet_v1")
        manager.deleteNotificationChannel("customer_quotes_v1")
        manager.createNotificationChannels(listOf(
            NotificationChannel(DEFAULT_CHANNEL, "إشعارات الطلبات", NotificationManager.IMPORTANCE_HIGH).apply {
                enableVibration(true)
            },
            NotificationChannel(LEGACY_PROVIDER_CHANNEL, "طلبات مقدمي الخدمة", NotificationManager.IMPORTANCE_HIGH).apply {
                enableVibration(true)
                setSound(sound(R.raw.offer_penguin), notify)
            },
            NotificationChannel(PROVIDER_CHANNEL, "تنبيه طلب جديد", NotificationManager.IMPORTANCE_HIGH).apply {
                enableVibration(true)
                setSound(sound(R.raw.offer_penguin), alarm)
            },
            NotificationChannel(CUSTOMER_CHANNEL, "عروض الأسعار", NotificationManager.IMPORTANCE_HIGH).apply {
                enableVibration(true)
                setSound(sound(R.raw.offer_penguin), alarm)
            },
            NotificationChannel(ONLINE_CHANNEL, "الورشة متصلة", NotificationManager.IMPORTANCE_LOW).apply {
                description = "تبقى الورشة جاهزة لاستقبال الطلبات بعد إغلاق التطبيق"
                setSound(null, null)
                enableVibration(false)
            },
        ))
    }

    // Only these three alerts open the screen. A status update such as inProgress
    // ("العميل وافق" when the part ships) must never be read as an acceptance.
    fun alertKind(type: String?, title: String?): String? = when (type) {
        "offer", "newOffer", "jobOffer" -> "offer"
        "customerQuote" -> "quote"
        "customerAccepted" -> "accepted"
        null, "" -> if (title?.trim() == "طلب جديد") "offer" else null
        else -> null
    }

    fun setSession(context: Context, uid: String?, provider: Boolean = false) {
        val prefs = preferences(context)
        val current = prefs.getString(UID, null)
        if (current == uid && uid != null && prefs.contains(NONCE)) {
            if (prefs.getBoolean(PROVIDER, false) != provider) {
                prefs.edit().putBoolean(PROVIDER, provider).apply()
            }
            if (provider) ProviderOnlineService.ensure(context) else ProviderOnlineService.stop(context)
            return
        }
        prefs.edit().remove(UID).remove(NONCE).remove(PENDING_OPEN).remove(LAST_CLICK).apply {
            if (uid != null) {
                putString(UID, uid)
                putString(NONCE, UUID.randomUUID().toString())
                putBoolean(PROVIDER, provider)
            }
        }.apply()
        lastIncoming = null
        if (uid == null) incomingActivity?.finish()
        stopIncomingSound()
        if (uid != null) {
            createChannels(context)
            if (provider) ProviderOnlineService.ensure(context) else ProviderOnlineService.stop(context)
        } else {
            ProviderOnlineService.stop(context)
        }
    }

    fun promptBackgroundAccess(activity: Activity): Boolean {
        if (!supported) return false
        val pkg = Uri.parse("package:${activity.packageName}")
        return try {
            val pm = activity.getSystemService(PowerManager::class.java)
            val prefs = preferences(activity)
            if (!pm.isIgnoringBatteryOptimizations(activity.packageName) &&
                !prefs.getBoolean(BATTERY_PROMPTED, false)
            ) {
                prefs.edit().putBoolean(BATTERY_PROMPTED, true).apply()
                activity.startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, pkg))
                true
            } else {
                false
            }
        } catch (_: RuntimeException) {
            false
        }
    }

    fun openIncomingSettings(activity: Activity): Boolean {
        if (!supported) return false
        val pkg = Uri.parse("package:${activity.packageName}")
        return try {
            val pm = activity.getSystemService(PowerManager::class.java)
            when {
                !canDrawOverlays(activity) ->
                    activity.startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, pkg))
                Build.VERSION.SDK_INT >= 34 && !canUseFullScreenIntent(activity) ->
                    activity.startActivity(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, pkg))
                Build.VERSION.SDK_INT >= 31 &&
                    !activity.getSystemService(AlarmManager::class.java).canScheduleExactAlarms() ->
                    activity.startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, pkg))
                !pm.isIgnoringBatteryOptimizations(activity.packageName) ->
                    activity.startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, pkg))
                else ->
                    activity.startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, pkg))
            }
            true
        } catch (_: RuntimeException) {
            false
        }
    }

    // True when the alert was handled here (shown, or deliberately dropped).
    fun receive(context: Context, data: Map<String, String>): Boolean {
        val prefs = preferences(context)
        val sessionUid = prefs.getString(UID, null)
        val nonce = prefs.getString(NONCE, null)
        val kind = data[KIND]
        val jobId = data["jobId"]?.takeIf(String::isNotBlank)
        if (kind == null || jobId == null || sessionUid == null || nonce == null) {
            Log.w(LOG_TAG, "Ignored alert without job or session")
            return false
        }
        // The current staging server sends requests without offerId and recipientUid.
        // The job id then stands in, and findOffer looks up this provider's offer.
        val offerId = data["offerId"]?.takeIf(String::isNotBlank) ?: jobId
        val recipientUid = data["recipientUid"]?.takeIf(String::isNotBlank)
        // Another account used this device; its alert must not show here.
        if (recipientUid != null && recipientUid != sessionUid) {
            Log.w(LOG_TAG, "Ignored $kind $offerId for another account")
            return true
        }
        // Providers get requests and acceptances; customers get quotes only.
        if ((kind == "quote") == prefs.getBoolean(PROVIDER, false)) {
            Log.i(LOG_TAG, "Ignored $kind alert for this account type")
            return true
        }
        val offer = Offer(
            jobId,
            offerId,
            sessionUid,
            data["expiresAtMs"]?.toLongOrNull()?.takeIf { it >= 0 } ?: 0,
            kind,
        )
        if (offer.expired) {
            Log.w(LOG_TAG, "Ignored expired offer $offerId")
            return true
        }
        val incoming = Incoming(
            offer,
            data["title"]?.takeIf(String::isNotBlank) ?: badge(kind),
            data["body"].orEmpty(),
            nonce,
            data["serviceId"].orEmpty(),
        )
        lastIncoming = incoming
        createChannels(context)
        checkLive(offer) { live ->
            if (lastIncoming?.offer?.tag != offer.tag) return@checkLive
            // A request still rings when Firestore is unreachable so it isn't lost;
            // an acceptance must be proven first.
            if (live == false || (live == null && kind == "accepted")) {
                Log.i(LOG_TAG, "Skipped $kind $offerId (live=$live)")
                lastIncoming = null
                return@checkLive
            }
            showIncoming(context, incoming)
        }
        return true
    }

    fun badge(kind: String): String = when (kind) {
        "quote" -> "عرض جديد"
        "accepted" -> "الزبون قبل عرضك"
        else -> "طلب جديد"
    }

    /** The offer document still matches this alert. */
    fun offerMatches(doc: DocumentSnapshot, offer: Offer): Boolean {
        if (!doc.exists() || doc.getString("jobId") != offer.jobId) return false
        val mine = doc.getString("technicianId") == offer.recipientUid
        return when (offer.kind) {
            "quote" -> doc.getString("status") == "submitted"
            "accepted" -> mine && doc.getString("status") == "accepted"
            else -> {
                val expires = doc.getTimestamp("expiresAt")?.toDate()?.time ?: 0L
                mine && doc.getString("status") == "pending" &&
                    (expires <= 0L || expires > System.currentTimeMillis())
            }
        }
    }

    /** The customer picked this offer. An emergency self-win never sets assignedOfferId. */
    fun customerPicked(job: DocumentSnapshot, offerDoc: DocumentSnapshot, offer: Offer): Boolean =
        job.exists() && job.getString("assignedOfferId") == offerDoc.id &&
            job.getString("technicianId") == offer.recipientUid &&
            job.getString("matchingMode") != "emergency"

    /** The offer document, or null when this provider has none for the job. */
    fun findOffer(db: FirebaseFirestore, offer: Offer): Task<DocumentSnapshot?> {
        val offers = db.collection("jobOffers")
        if (offer.offerId != offer.jobId) {
            return offers.document(offer.offerId).get(Source.SERVER)
                .continueWith { task -> task.result?.takeIf(DocumentSnapshot::exists) }
        }
        return offers.whereEqualTo("technicianId", offer.recipientUid)
            .whereEqualTo("jobId", offer.jobId)
            .limit(1)
            .get(Source.SERVER)
            .continueWith { task -> task.result?.documents?.firstOrNull() }
    }

    // null means Firestore could not be reached.
    private fun checkLive(offer: Offer, done: (Boolean?) -> Unit) {
        val db = runCatching { FirebaseFirestore.getInstance() }.getOrNull() ?: return done(null)
        findOffer(db, offer).addOnCompleteListener { task ->
            if (!task.isSuccessful) return@addOnCompleteListener done(null)
            val doc = task.result
            if (doc == null || !offerMatches(doc, offer)) return@addOnCompleteListener done(false)
            if (offer.kind != "accepted") return@addOnCompleteListener done(true)
            db.collection("jobs").document(offer.jobId).get(Source.SERVER).addOnCompleteListener { jobTask ->
                val job = jobTask.takeIf { it.isSuccessful }?.result
                done(job?.let { customerPicked(it, doc, offer) })
            }
        }
    }

    fun presentFromService(context: Context, intent: Intent) {
        val incoming = incomingFrom(intent) ?: lastIncoming ?: return
        if (incoming.offer.expired) return
        lastIncoming = incoming
        try {
            context.startActivity(incomingIntent(context, incoming))
        } catch (e: RuntimeException) {
            Log.w(LOG_TAG, "Could not open offer screen", e)
        }
    }

    fun foregroundNotification(context: Context, incomingIntent: Intent?): Notification {
        createChannels(context)
        val incoming = incomingIntent?.let(::incomingFrom) ?: lastIncoming
        val tap = if (incoming != null && !incoming.offer.expired) {
            pendingIncoming(context, incoming)
        } else {
            PendingIntent.getActivity(
                context,
                0,
                Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                },
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        }
        // Keep this silent. A second high-priority notice shows as another "طلب جديد".
        return Notification.Builder(context, ONLINE_CHANNEL)
            .setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentTitle("متصل وبانتظار الطلبات")
            .setContentText("حسابك نشط. يظهر الطلب الجديد حتى مع إغلاق التطبيق.")
            .setContentIntent(tap)
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }

    fun bindIncoming(activity: Activity, intent: Intent): Incoming? {
        if (intent.action != ACTION_INCOMING) return null
        val incoming = incomingFrom(intent) ?: return null
        val prefs = preferences(activity)
        if (incoming.offer.expired || prefs.getString(UID, null) != incoming.offer.recipientUid) return null
        if (intent.getStringExtra(NONCE) != prefs.getString(NONCE, null)) return null
        if (incomingActivity !== activity) incomingActivity?.finish()
        lastIncoming = incoming
        incomingActivity = activity
        wakeScreen(activity)
        return incoming
    }

    fun ringIfPending(context: Context, incoming: Incoming) {
        startIncomingSound(context, incoming)
    }

    fun onIncomingDestroyed(activity: Activity) {
        if (incomingActivity === activity) incomingActivity = null
    }

    fun close(context: Context, incoming: Incoming) = dismissIncoming(context, incoming.offer)

    fun openWithPrice(context: Context, incoming: Incoming, offerId: String, price: Long) {
        val resolved = incoming.copy(offer = incoming.offer.copy(offerId = offerId))
        try {
            val open = openIntent(context, resolved)
            if (price > 0) open.putExtra(PRICE, price)
            context.startActivity(open)
        } catch (e: RuntimeException) {
            Log.w(LOG_TAG, "Could not open offer in app", e)
        }
    }

    fun recordOpen(context: Context, intent: Intent): Map<String, String>? {
        if (intent.action != ACTION_OPEN) return null
        val prefs = preferences(context)
        val nonce = prefs.getString(NONCE, null) ?: return null
        if (intent.getStringExtra(NONCE) != nonce) return null
        intent.removeExtra(NONCE)
        val clickId = intent.getStringExtra(CLICK_ID) ?: return null
        if (clickId == prefs.getString(LAST_CLICK, null)) return null
        val offer = Offer(
            intent.getStringExtra("jobId") ?: return null,
            intent.getStringExtra("offerId") ?: return null,
            intent.getStringExtra("recipientUid") ?: return null,
            intent.getLongExtra("expiresAtMs", 0),
            intent.getStringExtra("type") ?: "offer",
        )
        if (prefs.getString(UID, null) != offer.recipientUid) return null
        dismissIncoming(context, offer)
        val price = intent.getLongExtra(PRICE, 0).takeIf { it > 0 }
        val payload = offer.payload() + listOfNotNull(price?.let { PRICE to it.toString() })
        val open = JSONObject(payload).put("expiresAtMs", offer.expiresAtMs)
        prefs.edit().putString(PENDING_OPEN, open.toString()).putString(LAST_CLICK, clickId).apply()
        return payload
    }

    fun takePendingOpen(context: Context): Map<String, String>? {
        val prefs = preferences(context)
        val raw = prefs.getString(PENDING_OPEN, null) ?: return null
        prefs.edit().remove(PENDING_OPEN).apply()
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return null
        val offer = runCatching {
            Offer(
                json.getString("jobId"), json.getString("offerId"),
                json.getString("recipientUid"), json.getLong("expiresAtMs"),
                json.optString("type").ifBlank { "offer" },
            )
        }.getOrNull() ?: return null
        if (offer.recipientUid != prefs.getString(UID, null)) return null
        val price = json.optString(PRICE).takeIf(String::isNotBlank)
        return offer.payload() + listOfNotNull(price?.let { PRICE to it })
    }

    private fun dismissIncoming(context: Context, offer: Offer) {
        val incoming = lastIncoming?.takeIf { it.offer.tag == offer.tag } ?: lastIncoming
        lastIncoming = null
        incomingActivity?.finish()
        stopIncomingSound()
        if (incoming != null) cancelAlarmClock(context, incoming)
        if (preferences(context).getBoolean(PROVIDER, false)) ProviderOnlineService.ensure(context)
    }

    private fun incomingFrom(intent: Intent): Incoming? {
        val offer = Offer(
            intent.getStringExtra("jobId") ?: return null,
            intent.getStringExtra("offerId") ?: return null,
            intent.getStringExtra("recipientUid") ?: return null,
            intent.getLongExtra("expiresAtMs", 0),
            intent.getStringExtra("type") ?: "offer",
        )
        return Incoming(
            offer,
            intent.getStringExtra("title")?.takeIf(String::isNotBlank) ?: "",
            intent.getStringExtra("body").orEmpty(),
            intent.getStringExtra(NONCE) ?: return null,
            intent.getStringExtra("serviceId").orEmpty(),
        )
    }

    private fun incomingIntent(context: Context, incoming: Incoming): Intent =
        Intent(context, ProviderOfferActivity::class.java).apply {
            action = ACTION_INCOMING
            addCategory(incoming.offer.tag)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NO_USER_ACTION
            putIncomingExtras(incoming)
        }

    private fun openIntent(context: Context, incoming: Incoming): Intent =
        Intent(context, MainActivity::class.java).apply {
            action = ACTION_OPEN
            addCategory(incoming.offer.tag)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
            putIncomingExtras(incoming)
        }

    private fun Intent.putIncomingExtras(incoming: Incoming) {
        incoming.offer.payload().forEach { (key, value) -> putExtra(key, value) }
        putExtra("expiresAtMs", incoming.offer.expiresAtMs)
        putExtra("title", incoming.title)
        putExtra("body", incoming.body)
        putExtra("serviceId", incoming.serviceId)
        putExtra(NONCE, incoming.nonce)
        putExtra(CLICK_ID, UUID.randomUUID().toString())
    }

    private fun pendingIncoming(context: Context, incoming: Incoming): PendingIntent =
        PendingIntent.getActivity(
            context,
            incoming.offer.uri.hashCode(),
            incomingIntent(context, incoming),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    private fun scheduleAlarmClock(context: Context, incoming: Incoming) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        if (Build.VERSION.SDK_INT >= 31 && !alarms.canScheduleExactAlarms()) return
        val show = pendingIncoming(context, incoming)
        runCatching {
            alarms.setAlarmClock(
                AlarmManager.AlarmClockInfo(System.currentTimeMillis() + 250, show),
                show,
            )
        }.onFailure { Log.w(LOG_TAG, "Could not schedule offer alarm", it) }
    }

    private fun cancelAlarmClock(context: Context, incoming: Incoming) {
        runCatching {
            context.getSystemService(AlarmManager::class.java).cancel(pendingIncoming(context, incoming))
        }
    }

    // The clip is 0.6s; Honor ignores MediaPlayer looping on short files, so we
    // loop with SoundPool and restart MediaPlayer until SOUND_MS elapses.
    private fun startIncomingSound(context: Context, incoming: Incoming): Boolean {
        if (rangTag == incoming.offer.tag && soundUntil > SystemClock.uptimeMillis()) return true
        stopIncomingSound()
        rangTag = incoming.offer.tag
        soundUntil = SystemClock.uptimeMillis() + SOUND_MS
        handler.postDelayed(stopSound, SOUND_MS)
        val app = context.applicationContext
        val audio = app.getSystemService(AudioManager::class.java)
        alarmAudio = audio
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_ALARM)
        val current = audio.getStreamVolume(AudioManager.STREAM_ALARM)
        if (max > 0 && current == 0) {
            restoredAlarmVolume = 0
            runCatching { audio.setStreamVolume(AudioManager.STREAM_ALARM, (max * 0.8).roundToInt().coerceAtLeast(1), 0) }
        }
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .setLegacyStreamType(AudioManager.STREAM_ALARM)
            .build()
        val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
            .setAudioAttributes(attrs)
            .setAcceptsDelayedFocusGain(false)
            .build()
        alarmFocus = focus
        runCatching { audio.requestAudioFocus(focus) }
        val pool = SoundPool.Builder().setMaxStreams(1).setAudioAttributes(attrs).build()
        soundPool = pool
        pool.setOnLoadCompleteListener { loaded, sampleId, status ->
            if (status != 0 || soundPool !== loaded || soundUntil <= SystemClock.uptimeMillis()) return@setOnLoadCompleteListener
            soundStreamId = loaded.play(sampleId, 1f, 1f, 1, -1, 1f)
            if (soundStreamId == 0) startMediaLoop(app, attrs)
        }
        if (pool.load(app, R.raw.offer_penguin, 1) == 0) startMediaLoop(app, attrs)
        startVibrate(app)
        Log.i(LOG_TAG, "Playing offer sound for ${SOUND_MS}ms")
        return true
    }

    private fun startMediaLoop(app: Context, attrs: AudioAttributes) {
        if (incomingPlayer != null || soundUntil <= SystemClock.uptimeMillis()) return
        val started = runCatching {
            incomingPlayer = MediaPlayer().apply {
                setAudioAttributes(attrs)
                setDataSource(app.resources.openRawResourceFd(R.raw.offer_penguin))
                setVolume(1f, 1f)
                setOnCompletionListener { player ->
                    if (soundUntil > SystemClock.uptimeMillis()) {
                        runCatching {
                            player.seekTo(0)
                            player.start()
                        }.onFailure { stopIncomingSound() }
                    } else {
                        stopIncomingSound()
                    }
                }
                setOnErrorListener { _, what, extra ->
                    Log.w(LOG_TAG, "Offer sound error $what $extra")
                    stopIncomingSound()
                    true
                }
                prepare()
                start()
            }
            true
        }.getOrElse {
            Log.w(LOG_TAG, "Could not play incoming offer sound", it)
            incomingPlayer?.release()
            incomingPlayer = null
            false
        }
        if (!started) incomingPlayer = null
    }

    private fun stopIncomingSound() {
        handler.removeCallbacks(stopSound)
        if (soundUntil != 0L) Log.i(LOG_TAG, "Stopped offer sound")
        soundUntil = 0
        incomingPlayer?.runCatching {
            setOnCompletionListener(null)
            if (isPlaying) stop()
            release()
        }
        incomingPlayer = null
        soundPool?.runCatching {
            if (soundStreamId != 0) stop(soundStreamId)
            release()
        }
        soundPool = null
        soundStreamId = 0
        vibrator?.cancel()
        vibrator = null
        alarmFocus?.let { focus ->
            runCatching { alarmAudio?.abandonAudioFocusRequest(focus) }
            alarmFocus = null
        }
        restoredAlarmVolume?.let { volume ->
            runCatching { alarmAudio?.setStreamVolume(AudioManager.STREAM_ALARM, volume, 0) }
            restoredAlarmVolume = null
        }
    }

    private fun startVibrate(context: Context) {
        val device = context.getSystemService(Vibrator::class.java) ?: return
        vibrator = device
        device.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 700, 250, 700, 250, 700), -1))
    }

    @Suppress("DEPRECATION")
    private fun wakeScreen(context: Context) {
        val pm = context.getSystemService(PowerManager::class.java)
        pm.newWakeLock(
            PowerManager.SCREEN_BRIGHT_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP,
            "barrr:incoming",
        ).acquire(SCREEN_MS)
    }

    private fun showIncoming(context: Context, incoming: Incoming) {
        Log.i(LOG_TAG, "Ringing ${incoming.offer.kind} ${incoming.offer.offerId}")
        wakeScreen(context)
        scheduleAlarmClock(context, incoming)
        startIncomingSound(context, incoming)
        // Customers use the same foreground-service launch as workshops. A direct
        // start from the push receiver is blocked while the app is in the background.
        ProviderOnlineService.ring(context, incomingIntent(context, incoming))
        clearExtraNotifications(context)
    }

    private fun clearExtraNotifications(context: Context) {
        val nm = notifications(context)
        nm.activeNotifications.forEach { posted ->
            if (posted.id != ProviderOnlineService.ID) nm.cancel(posted.tag, posted.id)
        }
    }

    private fun preferences(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun notifications(context: Context) = context.getSystemService(NotificationManager::class.java)
}
