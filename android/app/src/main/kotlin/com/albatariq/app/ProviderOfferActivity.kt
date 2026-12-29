package com.albatariq.app

import android.app.Activity
import android.app.KeyguardManager
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.text.method.DigitsKeyListener
import android.view.Gravity
import android.view.View
import android.view.WindowInsetsController
import android.view.WindowManager
import android.webkit.WebView
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.Source
import java.util.Locale
import kotlin.math.roundToInt

class ProviderOfferActivity : Activity() {
    private val handler = Handler(Looper.getMainLooper())
    private var incoming: ProviderAlerts.Incoming? = null
    private var offerDoc: DocumentSnapshot? = null
    private var offerWatch: ListenerRegistration? = null
    private var secondsLeft = 0
    private var busy = false
    private var live = false

    private lateinit var countdown: TextView
    private lateinit var progress: ProgressBar
    private lateinit var title: TextView
    private lateinit var details: LinearLayout
    private lateinit var price: EditText
    private lateinit var errorText: TextView
    private lateinit var send: Button
    private lateinit var reject: Button

    private val regular by lazy { font("Regular") }
    private val bold by lazy { font("Bold") }

    private val tick = object : Runnable {
        override fun run() {
            if (secondsLeft <= 0) {
                closeAlert()
                return
            }
            countdown.text = "$secondsLeft ث"
            progress.progress = secondsLeft
            secondsLeft--
            handler.postDelayed(this, 1_000)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        showOnLockScreen()
        bind(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        showOnLockScreen()
        bind(intent)
    }

    override fun onDestroy() {
        offerWatch?.remove()
        offerWatch = null
        handler.removeCallbacksAndMessages(null)
        destroyDetailMaps()
        ProviderAlerts.onIncomingDestroyed(this)
        super.onDestroy()
    }

    private fun bind(intent: Intent) {
        val next = ProviderAlerts.bindIncoming(this, intent)
        if (next == null) {
            if (incoming == null) finish()
            return
        }
        if (next.offer.tag == incoming?.offer?.tag) return
        incoming = next
        offerDoc = null
        busy = false
        live = false
        offerWatch?.remove()
        offerWatch = null
        loadOffer(next)
    }

    private fun closeAlert() {
        val current = incoming ?: return finish()
        ProviderAlerts.close(this, current)
        finish()
    }

    private fun loadOffer(target: ProviderAlerts.Incoming) {
        val offer = target.offer
        val db = runCatching { FirebaseFirestore.getInstance() }.getOrNull()
        if (db == null) {
            showLive(target, null)
            return
        }
        ProviderAlerts.findOffer(db, offer).addOnCompleteListener(this) { task ->
            if (incoming?.offer?.tag != offer.tag) return@addOnCompleteListener
            if (!task.isSuccessful) {
                showLive(target, null)
                if (offer.kind == "offer") showError("تعذّر تحميل تفاصيل الطلب. يمكنك إرسال السعر.")
                return@addOnCompleteListener
            }
            val doc = task.result
            if (doc == null || !ProviderAlerts.offerMatches(doc, offer)) {
                closeAlert()
                return@addOnCompleteListener
            }
            showLive(target, doc)
            if (offer.kind == "accepted") loadDeliveryAddress(db, doc, offer)
            offerWatch?.remove()
            offerWatch = doc.reference.addSnapshotListener { snap, _ ->
                if (incoming?.offer?.tag != offer.tag) return@addSnapshotListener
                if (snap != null && !ProviderAlerts.offerMatches(snap, offer)) closeAlert()
            }
        }
    }

    // The address is only on the job, and only readable once it is assigned to this provider.
    private fun loadDeliveryAddress(db: FirebaseFirestore, offerDoc: DocumentSnapshot, offer: ProviderAlerts.Offer) {
        db.collection("jobs").document(offer.jobId).get(Source.SERVER).addOnCompleteListener(this) { task ->
            if (incoming?.offer?.tag != offer.tag) return@addOnCompleteListener
            val job = task.takeIf { it.isSuccessful }?.result ?: return@addOnCompleteListener
            if (!ProviderAlerts.customerPicked(job, offerDoc, offer)) return@addOnCompleteListener
            job.getString("deliveryAddress")?.trim()?.takeIf(String::isNotEmpty)?.let { addDetail("العنوان", it) }
        }
    }

    private fun showLive(target: ProviderAlerts.Incoming, doc: DocumentSnapshot?) {
        if (!live) {
            live = true
            val screen = buildScreen(target)
            setContentView(screen)
            applyLightBars()
            screen.getChildAt(0).requestFocus()
            liftAboveKeyboard(screen)
            handler.removeCallbacks(tick)
            secondsLeft = (ProviderAlerts.SCREEN_MS / 1_000).toInt()
            progress.max = secondsLeft
            handler.post(tick)
            ProviderAlerts.ringIfPending(this, target)
        }
        if (doc == null) return
        offerDoc = doc
        title.text = lockScreenTitle(target, doc)
        val rows = describe(doc)
        destroyDetailMaps()
        details.removeAllViews()
        if (isTowOffer(doc)) addTowMap(doc)
        rows.forEach { (label, value) -> addDetail(label, value) }
    }

    private fun lockScreenTitle(target: ProviderAlerts.Incoming, doc: DocumentSnapshot?): String {
        val fromPush = target.title.trim()
        if (fromPush.isNotEmpty()) return fromPush
        val serviceId = target.serviceId.trim().ifEmpty { doc?.getString("serviceId")?.trim().orEmpty() }
        return when (serviceId) {
            "towing" -> "طلب سطحة"
            "wash" -> "طلب غسيل"
            "oil" -> "طلب تبديل زيت"
            "parts" -> "طلب قطعة"
            "paint" -> "طلب دهان"
            else -> doc?.getString("serviceTitle")?.trim()?.takeIf(String::isNotEmpty) ?: "طلب خدمة"
        }
    }

    private fun describe(doc: DocumentSnapshot): List<Pair<String, String>> {
        fun text(key: String) = doc.getString(key)?.trim().orEmpty()
        val car = listOf(text("carMake"), text("carModel"), text("carYear"))
            .filter(String::isNotEmpty).joinToString(" ")
        val distance = doc.getDouble("distanceKm")?.takeIf { it > 0 }
        val amount = (doc.get("initialPrice") as? Number)?.toLong()?.takeIf { it > 0 }
        val condition = when (val code = text("partCondition")) {
            "oem" -> "أصلي وكالة"
            "aftermarket" -> "تجاري"
            "used" -> "مستعمل تفصيخ"
            else -> code
        }
        val warrantyDays = (doc.get("warrantyDays") as? Number)?.toInt()?.takeIf { it > 0 }
        val warranty = text("warrantyNote").ifEmpty { warrantyDays?.let { "$it يوم" }.orEmpty() }
        val oil = text("serviceId") == "oil" || text("providerKind") == "oilWorkshop"
        if (oil) {
            return listOf(
                "السعر" to (amount?.let { "${grouped(it)} د.ع" } ?: ""),
                "الزيت" to text("oilTypeName").ifEmpty { text("partName") },
                "السيارة" to car.ifEmpty { text("vehicleTypeTitle") },
                "الفلتر" to if (doc.getBoolean("includeOilFilter") == true) "نعم" else "لا",
            ).filter { it.second.isNotEmpty() }
        }
        return listOf(
            "السعر" to (amount?.let { "${grouped(it)} د.ع" } ?: ""),
            "المزوّد" to if (incoming?.offer?.kind == "quote") text("technicianName") else "",
            "القطعة" to text("partName"),
            "الحالة" to condition,
            "الضمان" to warranty,
            "السيارة" to car,
            "الزيت" to text("oilTypeName"),
            "الباقة" to text("washPackageName"),
            "من" to text("pickupLabel"),
            "إلى" to text("dropoffLabel"),
            "ملاحظة" to text("partNote"),
            "المسافة" to (distance?.let { "${"%.1f".format(it)} كم" } ?: ""),
        ).filter { it.second.isNotEmpty() }
    }

    private fun isTowOffer(doc: DocumentSnapshot): Boolean {
        val serviceId = doc.getString("serviceId")?.trim().orEmpty()
            .ifEmpty { incoming?.serviceId?.trim().orEmpty() }
        return serviceId == "towing"
    }

    private fun addTowMap(doc: DocumentSnapshot) {
        val pickup = doc.getGeoPoint("approxLocation") ?: doc.getGeoPoint("pickupLocation")
        val dropoff = doc.getGeoPoint("dropoffLocation")
        if (pickup == null && dropoff == null) return
        val web = WebView(this).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            setBackgroundColor(OUTLINE)
            loadDataWithBaseURL(
                "https://tile.openstreetmap.org",
                towMapHtml(
                    pickup?.latitude,
                    pickup?.longitude,
                    dropoff?.latitude,
                    dropoff?.longitude,
                ),
                "text/html",
                "utf-8",
                null,
            )
        }
        details.addView(
            web,
            LinearLayout.LayoutParams(MATCH, dp(180)).apply {
                topMargin = dp(4)
                bottomMargin = dp(8)
            },
        )
    }

    private fun towMapHtml(
        pickupLat: Double?,
        pickupLng: Double?,
        dropLat: Double?,
        dropLng: Double?,
    ): String {
        fun point(lat: Double?, lng: Double?) =
            if (lat == null || lng == null) "null" else "[$lat,$lng]"
        return """
            <!DOCTYPE html><html><head>
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <link rel="stylesheet" href="https://unpkg.com/leaflet@1.9.4/dist/leaflet.css"/>
            <script src="https://unpkg.com/leaflet@1.9.4/dist/leaflet.js"></script>
            <style>html,body,#m{height:100%;margin:0;background:#e2e8f0}</style>
            </head><body><div id="m"></div><script>
            var pickup=${point(pickupLat, pickupLng)};
            var dropoff=${point(dropLat, dropLng)};
            var map=L.map('m',{zoomControl:false,attributionControl:false});
            L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png',{maxZoom:19}).addTo(map);
            var pts=[];
            if(pickup){L.circleMarker(pickup,{radius:8,color:'#d97706',fillColor:'#f59e0b',fillOpacity:1}).addTo(map);pts.push(pickup);}
            if(dropoff){L.circleMarker(dropoff,{radius:8,color:'#0f172a',fillColor:'#334155',fillOpacity:1}).addTo(map);pts.push(dropoff);}
            if(pts.length===1){map.setView(pts[0],14);}
            else if(pts.length>1){L.polyline(pts,{color:'#0f172a',weight:4}).addTo(map);map.fitBounds(pts,{padding:[18,18]});}
            </script></body></html>
        """.trimIndent()
    }

    private fun submit() {
        val current = incoming ?: return
        if (busy) return
        val amount = price.text.toString().filter(Char::isDigit).toLongOrNull()
        if (amount == null || amount <= 0) {
            showError("أدخل المبلغ بالدينار")
            return
        }
        val offerId = offerDoc?.id ?: current.offer.offerId
        val keyguard = getSystemService(KeyguardManager::class.java)
        val open = {
            ProviderAlerts.openWithPrice(this, current, offerId, amount)
            closeAlert()
        }
        if (keyguard.isKeyguardLocked) {
            keyguard.requestDismissKeyguard(this, object : KeyguardManager.KeyguardDismissCallback() {
                override fun onDismissSucceeded() = open()
            })
        } else {
            open()
        }
    }

    private fun rejectOffer() {
        val current = incoming ?: return
        if (busy) return
        val doc = offerDoc
        if (doc == null) {
            showError("جارٍ تحميل الطلب، حاول بعد لحظة.")
            loadOffer(current)
            return
        }
        setBusy(true)
        doc.reference.update("status", "rejected").addOnCompleteListener(this) { task ->
            if (task.isSuccessful) {
                closeAlert()
            } else {
                setBusy(false)
                showError("تعذّر رفض الطلب. حاول مجدداً.")
            }
        }
    }

    private fun setBusy(value: Boolean) {
        busy = value
        send.isEnabled = !value
        reject.isEnabled = !value
        price.isEnabled = !value
    }

    private fun showError(message: String) {
        errorText.text = message
        errorText.visibility = View.VISIBLE
    }

    private fun font(weight: String): Typeface = runCatching {
        Typeface.createFromAsset(assets, "flutter_assets/assets/fonts/NotoSansArabic-$weight.ttf")
    }.getOrDefault(Typeface.DEFAULT)

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).roundToInt()

    private fun grouped(amount: Long): String = String.format(Locale.US, "%,d", amount)

    private fun shape(fill: Int, radius: Int, stroke: Int? = null) = GradientDrawable().apply {
        setColor(fill)
        cornerRadius = dp(radius).toFloat()
        stroke?.let { setStroke(dp(1), it) }
    }

    private fun label(size: Float, color: Int, heavy: Boolean = false) = TextView(this).apply {
        textSize = size
        setTextColor(color)
        typeface = if (heavy) bold else regular
        includeFontPadding = false
    }

    private fun destroyDetailMaps() {
        if (!this::details.isInitialized) return
        for (i in 0 until details.childCount) {
            (details.getChildAt(i) as? WebView)?.destroy()
        }
    }

    private fun addDetail(name: String, value: String) {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, dp(8), 0, dp(8))
        }
        row.addView(label(14f, INK_SOFT).apply { text = name }, LinearLayout.LayoutParams(dp(72), WRAP))
        row.addView(label(15f, INK, heavy = true).apply { text = value }, LinearLayout.LayoutParams(0, WRAP, 1f))
        details.addView(row)
    }

    private fun buildScreen(target: ProviderAlerts.Incoming): ScrollView {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setPadding(dp(20), dp(28), dp(20), dp(24))
            // Keeps the price field from taking focus and raising the keyboard on open.
            isFocusableInTouchMode = true
        }

        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val quoting = target.offer.kind == "offer"
        header.addView(label(13f, AMBER_TEXT, heavy = true).apply {
            text = ProviderAlerts.badge(target.offer.kind)
            background = shape(AMBER_TINT, 999)
            setPadding(dp(14), dp(7), dp(14), dp(7))
        })
        countdown = label(13f, INK_SOFT, heavy = true).apply {
            gravity = Gravity.CENTER
            setPadding(dp(10), 0, dp(10), 0)
        }
        header.addView(countdown, LinearLayout.LayoutParams(0, WRAP, 1f))
        header.addView(Button(this).apply {
            text = "✕"
            textSize = 16f
            setTextColor(INK)
            contentDescription = "إغلاق التنبيه"
            stateListAnimator = null
            background = shape(RECESSED, 999)
            setPadding(0, 0, 0, 0)
            setOnClickListener { closeAlert() }
        }, LinearLayout.LayoutParams(dp(40), dp(40)))
        root.addView(header)

        progress = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            progressTintList = ColorStateList.valueOf(AMBER)
            progressBackgroundTintList = ColorStateList.valueOf(OUTLINE)
        }
        root.addView(progress, LinearLayout.LayoutParams(MATCH, dp(4)).apply { topMargin = dp(16) })

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = shape(Color.WHITE, 20, OUTLINE)
            elevation = dp(2).toFloat()
            setPadding(dp(18), dp(18), dp(18), dp(12))
        }
        title = label(22f, INK, heavy = true).apply { text = target.title }
        card.addView(title)
        details = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        if (target.body.isNotBlank()) {
            details.addView(label(15f, INK_SOFT).apply {
                text = target.body
                setPadding(0, dp(8), 0, dp(8))
                setLineSpacing(dp(4).toFloat(), 1f)
            })
        }
        card.addView(details, LinearLayout.LayoutParams(MATCH, WRAP).apply { topMargin = dp(10) })
        root.addView(card, LinearLayout.LayoutParams(MATCH, WRAP).apply { topMargin = dp(20) })

        if (quoting) {
            root.addView(label(14f, INK, heavy = true).apply { text = "سعرك للطلب" },
                LinearLayout.LayoutParams(MATCH, WRAP).apply { topMargin = dp(24) })
        }
        price = EditText(this).apply {
            hint = "مثال: 25,000 د.ع"
            // The number listener rejects the separator we insert. Accept it, and keep the numeric keypad.
            keyListener = DigitsKeyListener.getInstance("0123456789,")
            setRawInputType(InputType.TYPE_CLASS_NUMBER)
            textDirection = View.TEXT_DIRECTION_LTR
            textSize = 20f
            typeface = bold
            gravity = Gravity.CENTER
            setTextColor(INK)
            setHintTextColor(HINT)
            background = shape(Color.WHITE, 14, OUTLINE_STRONG)
            setPadding(dp(16), 0, dp(16), 0)
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
                override fun afterTextChanged(s: Editable?) {
                    errorText.visibility = View.GONE
                    val text = s ?: return
                    val digits = text.toString().filter(Char::isDigit).trimStart('0').take(MAX_PRICE_DIGITS)
                    val formatted = digits.toLongOrNull()?.let { grouped(it) }.orEmpty()
                    if (formatted == text.toString()) return
                    text.replace(0, text.length, formatted)
                    setSelection(formatted.length)
                }
            })
        }
        if (quoting) {
            root.addView(price, LinearLayout.LayoutParams(MATCH, dp(56)).apply { topMargin = dp(8) })
        }

        errorText = label(13f, DANGER).apply { visibility = View.GONE }
        root.addView(errorText, LinearLayout.LayoutParams(MATCH, WRAP).apply { topMargin = dp(8) })

        send = Button(this).apply {
            text = when (target.offer.kind) {
                "quote" -> "فتح العرض"
                "accepted" -> "فتح الطلب"
                else -> "إرسال العرض"
            }
            textSize = 16f
            typeface = bold
            isAllCaps = false
            setTextColor(Color.WHITE)
            stateListAnimator = null
            background = shape(SLATE, 14)
            setOnClickListener { if (quoting) submit() else openAlert() }
        }
        root.addView(send, LinearLayout.LayoutParams(MATCH, dp(54)).apply { topMargin = dp(16) })

        reject = Button(this).apply {
            text = "رفض الطلب"
            textSize = 15f
            typeface = bold
            isAllCaps = false
            setTextColor(DANGER)
            stateListAnimator = null
            background = shape(DANGER_TINT, 14)
            setOnClickListener { rejectOffer() }
        }
        if (quoting) {
            root.addView(reject, LinearLayout.LayoutParams(MATCH, dp(50)).apply { topMargin = dp(10) })
        }

        return ScrollView(this).apply {
            isFillViewport = true
            setBackgroundColor(CANVAS)
            addView(root)
        }
    }

    @Suppress("DEPRECATION")
    private fun showOnLockScreen() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        }
        window.addFlags(
            WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD,
        )
        window.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
        window.statusBarColor = CANVAS
        window.navigationBarColor = CANVAS
        window.setSoftInputMode(
            WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
                WindowManager.LayoutParams.SOFT_INPUT_STATE_HIDDEN,
        )
    }

    // Honor does not shrink this window for the keyboard, so the field and
    // the send button end up underneath it. Pad by the covered height and scroll.
    private fun liftAboveKeyboard(screen: ScrollView) {
        val content = screen.getChildAt(0)
        screen.viewTreeObserver.addOnGlobalLayoutListener {
            val visible = Rect()
            screen.getWindowVisibleDisplayFrame(visible)
            val covered = (screen.rootView.height - visible.bottom).coerceAtLeast(0)
            val pad = if (covered > dp(80)) covered + dp(16) else dp(24)
            if (content.paddingBottom == pad) return@addOnGlobalLayoutListener
            content.setPadding(content.paddingLeft, content.paddingTop, content.paddingRight, pad)
            if (covered > dp(80)) screen.post { screen.fullScroll(View.FOCUS_DOWN) }
        }
    }

    private fun openAlert() {
        val current = incoming ?: return
        val offerId = offerDoc?.id ?: current.offer.offerId
        ProviderAlerts.openWithPrice(this, current, offerId, 0)
        closeAlert()
    }

    @Suppress("DEPRECATION")
    private fun applyLightBars() {
        window.decorView.post {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    val light = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                        WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
                    window.insetsController?.setSystemBarsAppearance(light, light)
                } else {
                    window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or
                        View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
                }
            } catch (_: Throwable) {
            }
        }
    }

    private companion object {
        const val MATCH = LinearLayout.LayoutParams.MATCH_PARENT
        const val WRAP = LinearLayout.LayoutParams.WRAP_CONTENT
        const val MAX_PRICE_DIGITS = 10
        val CANVAS = Color.parseColor("#F8FAFC")
        val INK = Color.parseColor("#0B1C30")
        val INK_SOFT = Color.parseColor("#64748B")
        val HINT = Color.parseColor("#94A3B8")
        val SLATE = Color.parseColor("#0F172A")
        val AMBER = Color.parseColor("#F59E0B")
        val AMBER_TINT = Color.parseColor("#FEF3C7")
        val AMBER_TEXT = Color.parseColor("#92400E")
        val OUTLINE = Color.parseColor("#E2E8F0")
        val OUTLINE_STRONG = Color.parseColor("#CBD5E1")
        val RECESSED = Color.parseColor("#F1F5F9")
        val DANGER = Color.parseColor("#EF4444")
        val DANGER_TINT = Color.parseColor("#FEF2F2")
    }
}
