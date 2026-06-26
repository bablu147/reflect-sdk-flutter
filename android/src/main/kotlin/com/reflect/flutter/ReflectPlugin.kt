package com.reflect.flutter

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.SharedPreferences
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.telephony.TelephonyManager
import java.io.File
import java.lang.reflect.Proxy
import java.net.URLEncoder
import java.util.concurrent.CountDownLatch
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.InstallReferrerStateListener
import com.google.android.gms.appset.AppSet
import com.google.android.gms.tasks.Tasks
import java.util.concurrent.TimeUnit
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.nio.charset.StandardCharsets
import java.util.Locale
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class ReflectPlugin : FlutterPlugin, MethodCallHandler, ActivityAware,
    EventChannel.StreamHandler {

    companion object {
        // Bump in lockstep with pubspec.yaml. Wire form: "flutter-<version>".
        private const val SDK_VERSION = "flutter-1.6.0"
        private const val PREFS = "reflect_sdk"
        private const val KEY_INSTALL_UUID = "install_uuid"
        private const val KEY_INSTALL_REPORTED = "install_reported"
        private const val KEY_ATTR_JSON = "attribution_json"
        private const val KEY_ATTR_WATERMARK = "attribution_watermark_ms"
        private const val KEY_SESSION_COUNT = "session_count"
        // New session after this long in the background (Adjust default 30 min).
        private const val SESSION_GAP_MS = 30 * 60 * 1000L
        // How long to wait for the Play Install Referrer before firing
        // app_install anyway. Never black-hole the install on a slow/absent
        // referrer service — mirrors the Unity SDK's timeout backstop.
        private const val INSTALL_TIMEOUT_MS = 4000L
        // Durable event queue (Adjust-style): events are persisted to disk
        // BEFORE any network attempt, drained head-first, removed only on a
        // 2xx/permanent-4xx, and retried with exponential backoff otherwise —
        // so app kill / crash / offline never loses an event.
        private const val QUEUE_FILE = "reflect_queue.jsonl"
        private const val MAX_QUEUE = 1000
        private const val BASE_BACKOFF_MS = 1000L
        private const val MAX_BACKOFF_MS = 3_600_000L  // 1h cap per attempt
    }

    private enum class SendResult { SUCCESS, RETRY, DROP }

    private lateinit var channel: MethodChannel
    private lateinit var deepLinkChannel: EventChannel
    private lateinit var attributionChannel: EventChannel
    private lateinit var context: Context
    private var activity: Activity? = null
    private var deepLinkSink: EventChannel.EventSink? = null
    private var attributionSink: EventChannel.EventSink? = null
    private var pendingDeferredDeepLink: Any? = null   // buffered until Dart listens
    private var pendingAttribution: Any? = null

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var appKey: String = ""
    private var companyKey: String? = null
    private var baseUrl: String = "https://api.reflect.cloud"
    private var environment: String = "production"
    private var debug: Boolean = false
    private var initialized: Boolean = false
    private var installUuid: String = ""
    private var userId: String? = null
    private var pushToken: String? = null
    private var externalDeviceId: String? = null
    private var consentState: String = "granted"
    private var thirdPartySharing: Boolean? = null
    private var ffCoppa: Boolean = false
    private var collectImei: Boolean = false
    private var collectOaid: Boolean = false
    private var signingSecret: String? = null
    private var lastAttributionCheckMs: Long = 0L
    private var requireAdConsentLatch: Boolean = false
    // Session manager state.
    private var sessionStartMs: Long = 0L
    private var sessionCount: Long = 0L
    private var lastBackgroundMs: Long = 0L
    private var startedActivityCount: Int = 0
    private var userProperties: JSONObject? = null
    private var advertisingConsent: Boolean = true
    private val globalProperties: HashMap<String, Any> = HashMap()
    private val installFired = AtomicBoolean(false)
    private var installTimeoutRunnable: Runnable? = null

    // Durable event queue state.
    private val queueLock = Any()
    private val eventQueue = ArrayList<String>()      // pending payload JSON, one per slot
    private val sending = AtomicBoolean(false)
    private var drainBackoffMs = 0L
    private var lastRetryAfterMs = 0L
    private var connectivityRegistered = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "com.reflect.sdk/channel")
        channel.setMethodCallHandler(this)
        deepLinkChannel = EventChannel(binding.binaryMessenger, "com.reflect.sdk/deep_links")
        deepLinkChannel.setStreamHandler(this)
        attributionChannel = EventChannel(binding.binaryMessenger, "com.reflect.sdk/attribution")
        attributionChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                attributionSink = events
                pendingAttribution?.let { events?.success(it); pendingAttribution = null }
            }
            override fun onCancel(arguments: Any?) { attributionSink = null }
        })
        loadQueue()   // re-load events persisted by a prior process for re-send
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        deepLinkChannel.setStreamHandler(null)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }
    override fun onDetachedFromActivity() { activity = null }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }
    override fun onDetachedFromActivityForConfigChanges() { activity = null }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        deepLinkSink = events
        pendingDeferredDeepLink?.let { events?.success(it); pendingDeferredDeepLink = null }
    }
    override fun onCancel(arguments: Any?) { deepLinkSink = null }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "initialize" -> {
                if (initialized) { result.success(null); return }
                appKey = call.argument<String>("appKey") ?: ""
                companyKey = call.argument<String>("companyKey")
                debug = call.argument<Boolean>("debug") ?: false
                call.argument<String>("environment")?.let { if (it.isNotEmpty()) environment = it }
                ffCoppa = call.argument<Boolean>("coppaCompliant") ?: false
                collectImei = call.argument<Boolean>("collectImei") ?: false
                collectOaid = call.argument<Boolean>("collectOaid") ?: false
                signingSecret = call.argument<String>("signingSecret")
                val url = call.argument<String>("baseUrl")
                if (!url.isNullOrEmpty()) baseUrl = url
                if (call.argument<Boolean>("requireAdvertisingConsent") == true) {
                    requireAdConsentLatch = true
                    advertisingConsent = false
                }
                // Apply pre-init consent BEFORE the install/open events fire, so a
                // CMP-gated app defaulting to denied doesn't leak ids on event 1.
                call.argument<String>("initialConsent")?.let {
                    if (it == "denied") { consentState = "denied"; advertisingConsent = false }
                    else if (it == "granted") consentState = "granted"
                }
                installUuid = getOrCreateInstallUuid()
                lastAttributionCheckMs = getPrefs().getLong(KEY_ATTR_WATERMARK, 0L)
                initialized = true

                registerConnectivityDrain()
                scheduleDrain(0)   // flush any events persisted by a prior session

                // Session tracking: initialize() runs with the launch activity in
                // the foreground, so start a session now and track fg/bg from here.
                sessionCount = getPrefs().getLong(KEY_SESSION_COUNT, 0L)
                startedActivityCount = 1
                lastBackgroundMs = System.currentTimeMillis()
                startSession()
                registerSessionTracking()

                // First launch → fire app_install (carrying the Play Install
                // Referrer for deterministic attribution). Every launch → app_open.
                val firstLaunch = !getPrefs().getBoolean(KEY_INSTALL_REPORTED, false)
                if (firstLaunch) startInstallFlow()
                trackEventInternal("app_open", null, null)

                // Server-resolved data flows back to the app (mirrors Unity):
                // deferred deep link on first launch, attribution once per session.
                if (firstLaunch) executor.execute { resolveDeferredDeepLink() }
                executor.execute { attributionCheck() }

                log("Initialized — appKey=$appKey installUuid=$installUuid firstLaunch=$firstLaunch")
                result.success(null)
            }
            "trackEvent" -> {
                val name = call.argument<String>("eventName") ?: ""
                val props = call.argument<String>("properties")
                trackEventInternal(name, props, null)
                result.success(null)
            }
            "trackRevenue" -> handleTrackRevenue(call, result)
            "trackPurchase" -> handleTrackPurchase(call, result)
            "trackSubscription" -> handleTrackSubscription(call, result)
            "trackAdRevenue" -> handleTrackAdRevenue(call, result)
            "setUserId" -> {
                userId = call.argument<String>("userId")
                result.success(null)
            }
            "clearUserId" -> {
                userId = null
                result.success(null)
            }
            "setUserProperties" -> {
                val json = call.argument<String>("properties")
                userProperties = json?.let { JSONObject(it) }
                result.success(null)
            }
            "setGlobalProperty" -> {
                val key = call.argument<String>("key") ?: ""
                val value = call.argument<Any>("value")
                if (key.isNotEmpty() && value != null) {
                    synchronized(globalProperties) { globalProperties[key] = value }
                }
                result.success(null)
            }
            "unsetGlobalProperty" -> {
                val key = call.argument<String>("key") ?: ""
                synchronized(globalProperties) { globalProperties.remove(key) }
                result.success(null)
            }
            "clearGlobalProperties" -> {
                synchronized(globalProperties) { globalProperties.clear() }
                result.success(null)
            }
            "setConsent" -> {
                val granted = call.argument<Boolean>("granted") == true
                consentState = if (granted) "granted" else "denied"
                // Deny → suppress ad-id. Grant → restore it for the simple flow,
                // but if requireAdvertisingConsent gated it, leave it to
                // setAdvertisingConsent (don't auto-enable).
                advertisingConsent = when {
                    !granted -> false
                    requireAdConsentLatch -> advertisingConsent
                    else -> true
                }
                result.success(null)
            }
            "setExternalDeviceId" -> {
                externalDeviceId = call.argument<String>("externalDeviceId")
                result.success(null)
            }
            "setThirdPartySharing" -> {
                thirdPartySharing = call.argument<Boolean>("enabled")
                result.success(null)
            }
            "setAdvertisingConsent" -> {
                advertisingConsent = call.argument<Boolean>("granted") ?: true
                result.success(null)
            }
            "registerPushToken" -> {
                // The token rides the envelope (top-level push_token) on every
                // subsequent event; the server promotes it to a column.
                pushToken = call.argument<String>("token")
                result.success(null)
            }
            "requestIosTracking" -> result.success("unavailable")
            "getInstallUuid" -> result.success(installUuid)
            "getAttribution" -> {
                result.success(getPrefs().getString(KEY_ATTR_JSON, null))
            }
            "updateConversionValue" -> result.success("{\"success\":true}")
            "getInitialDeepLink" -> {
                val data = activity?.intent?.data
                if (data != null) {
                    val dl = JSONObject().apply {
                        put("url", data.toString())
                        put("path", data.path)
                        put("isDeferred", false)
                        val params = JSONObject()
                        data.queryParameterNames.forEach { key ->
                            params.put(key, data.getQueryParameter(key))
                        }
                        put("params", params)
                        put("clickId", data.getQueryParameter("click_id"))
                        put("campaign", data.getQueryParameter("campaign"))
                        put("partner", data.getQueryParameter("partner"))
                    }
                    result.success(dl.toString())
                } else {
                    result.success(null)
                }
            }
            "deleteUserData" -> handleDeleteUserData(result)
            "setEnabled" -> result.success(null)
            "flush" -> { scheduleDrain(0); result.success(null) }
            else -> result.notImplemented()
        }
    }

    // ── Install attribution ─────────────────────────────────────────────────

    /** Fetch the Play Install Referrer asynchronously, then fire app_install
     *  with the referral snapshot. A timeout guarantees app_install fires even
     *  if the referrer service is slow or unavailable (organic in that case). */
    private fun startInstallFlow() {
        val timeout = Runnable { fireInstallOnce(null) }
        installTimeoutRunnable = timeout
        mainHandler.postDelayed(timeout, INSTALL_TIMEOUT_MS)
        try {
            val client = InstallReferrerClient.newBuilder(context).build()
            client.startConnection(object : InstallReferrerStateListener {
                override fun onInstallReferrerSetupFinished(responseCode: Int) {
                    var referral: JSONObject? = null
                    try {
                        if (responseCode == InstallReferrerClient.InstallReferrerResponse.OK) {
                            val r = client.installReferrer
                            referral = JSONObject().apply {
                                put("source", "play_install_referrer")
                                put("raw", r.installReferrer)
                                put("click_ts", r.referrerClickTimestampSeconds)
                                put("install_ts", r.installBeginTimestampSeconds)
                            }
                        }
                    } catch (e: Exception) {
                        log("install referrer read error: ${e.message}")
                    }
                    try { client.endConnection() } catch (_: Exception) {}
                    fireInstallOnce(referral)
                }
                override fun onInstallReferrerServiceDisconnected() {}
            })
        } catch (e: Exception) {
            log("install referrer connect error: ${e.message}")
            fireInstallOnce(null)
        }
    }

    private fun fireInstallOnce(referral: JSONObject?) {
        if (!installFired.compareAndSet(false, true)) return
        installTimeoutRunnable?.let { mainHandler.removeCallbacks(it); installTimeoutRunnable = null }
        getPrefs().edit().putBoolean(KEY_INSTALL_REPORTED, true).apply()
        trackEventInternal("app_install", null, referral)
    }

    // ── Session manager (feeds aggregates_sessions) ─────────────────────────

    private fun startSession() {
        sessionCount += 1
        getPrefs().edit().putLong(KEY_SESSION_COUNT, sessionCount).apply()
        sessionStartMs = System.currentTimeMillis()
        trackEventInternal("session_start", JSONObject().put("session_count", sessionCount).toString(), null)
    }

    /** session_end carries session_length_ms — the server sums it into
     *  aggregates_sessions.total_active_ms. */
    private fun endSession() {
        if (sessionStartMs <= 0L) return
        val lengthMs = System.currentTimeMillis() - sessionStartMs
        sessionStartMs = 0L
        trackEventInternal(
            "session_end",
            JSONObject().put("session_length_ms", lengthMs).put("session_count", sessionCount).toString(),
            null,
        )
    }

    private fun registerSessionTracking() {
        val app = context.applicationContext as? android.app.Application ?: return
        app.registerActivityLifecycleCallbacks(object : android.app.Application.ActivityLifecycleCallbacks {
            override fun onActivityStarted(activity: Activity) {
                if (startedActivityCount == 0) {
                    // Returning to the foreground.
                    val now = System.currentTimeMillis()
                    if (lastBackgroundMs > 0L && now - lastBackgroundMs > SESSION_GAP_MS) startSession()
                    else sessionStartMs = now   // brief switch — continue, new active stint
                }
                startedActivityCount++
            }
            override fun onActivityStopped(activity: Activity) {
                startedActivityCount = (startedActivityCount - 1).coerceAtLeast(0)
                if (startedActivityCount == 0) {
                    endSession()
                    lastBackgroundMs = System.currentTimeMillis()
                }
            }
            override fun onActivityCreated(a: Activity, b: android.os.Bundle?) {}
            override fun onActivityResumed(a: Activity) {}
            override fun onActivityPaused(a: Activity) {}
            override fun onActivitySaveInstanceState(a: Activity, b: android.os.Bundle) {}
            override fun onActivityDestroyed(a: Activity) {}
        })
    }

    // ── Revenue / purchase / subscription ───────────────────────────────────

    private fun handleTrackRevenue(call: MethodCall, result: Result) {
        if (!initialized) { result.success(null); return }
        val amount = call.argument<Double>("amount") ?: 0.0
        val currency = call.argument<String>("currency") ?: "USD"
        val txn = call.argument<String>("transactionId")
        val product = call.argument<String>("productId")
        val type = call.argument<String>("revenueType")
        // Promoted columns the server reads top-level.
        val top = JSONObject().apply {
            put("revenue", amount)
            put("currency", currency)
            txn?.let { put("transaction_id", it) }
            product?.let { put("product_id", it) }
        }
        val props = JSONObject().apply {
            put("revenue_amount", amount)        // kept for web-parity / explorer
            put("revenue_currency", currency)
            type?.let { put("revenue_type", it) }
        }
        trackEventInternal("revenue", props.toString(), null, top)
        result.success(null)
    }

    private fun handleTrackPurchase(call: MethodCall, result: Result) {
        if (!initialized) { result.success(null); return }
        val top = revenueTopLevel(call)
        val props = purchaseProps(call)
        trackEventInternal("purchase", props.toString(), null, top)
        result.success(null)
    }

    private fun handleTrackSubscription(call: MethodCall, result: Result) {
        if (!initialized) { result.success(null); return }
        val top = revenueTopLevel(call)
        top.put("is_subscription", true)
        val props = purchaseProps(call).apply {
            put("is_trial", call.argument<Boolean>("isTrial") ?: false)
        }
        trackEventInternal("subscribe", props.toString(), null, top)
        result.success(null)
    }

    /** Promoted top-level revenue columns shared by purchase/subscribe. */
    private fun revenueTopLevel(call: MethodCall): JSONObject = JSONObject().apply {
        put("revenue", call.argument<Double>("price") ?: 0.0)
        put("currency", call.argument<String>("currency") ?: "USD")
        call.argument<String>("transactionId")?.let { put("transaction_id", it) }
        call.argument<String>("productId")?.let { put("product_id", it) }
        call.argument<String>("deduplicationId")?.let { put("deduplication_id", it) }
    }

    /** Store receipt fields (kept in props; used for server-side verification). */
    private fun purchaseProps(call: MethodCall): JSONObject = JSONObject().apply {
        put("product_id", call.argument<String>("productId") ?: "")
        put("price", call.argument<Double>("price") ?: 0.0)
        put("currency", call.argument<String>("currency") ?: "USD")
        call.argument<String>("receiptData")?.let { put("receipt_data", it) }
        call.argument<String>("purchaseToken")?.let { put("purchase_token", it) }
        call.argument<String>("orderId")?.let { put("order_id", it) }
        call.argument<String>("signature")?.let { put("signature", it) }
        call.argument<String>("salesRegion")?.let { put("sales_region", it) }
    }

    private fun handleTrackAdRevenue(call: MethodCall, result: Result) {
        if (!initialized) { result.success(null); return }
        // Top-level revenue/currency so the server computes revenue_usd; ad dims
        // in props (the rollup reads props.ad_network / props.ad_placement).
        val top = JSONObject().apply {
            put("revenue", call.argument<Double>("revenue") ?: 0.0)
            put("currency", call.argument<String>("currency") ?: "USD")
        }
        val props = JSONObject().apply {
            put("source", call.argument<String>("source") ?: "")
            call.argument<String>("adNetwork")?.let { put("ad_network", it) }
            call.argument<String>("adPlacement")?.let { put("ad_placement", it) }
            call.argument<String>("adUnit")?.let { put("ad_unit", it) }
            call.argument<Int>("impressions")?.let { put("impressions", it) }
        }
        trackEventInternal("_ad_impression", props.toString(), null, top)
        result.success(null)
    }

    private fun handleDeleteUserData(result: Result) {
        executor.execute {
            try {
                val url = URL("$baseUrl/privacy/delete")
                val conn = url.openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.setRequestProperty("Content-Type", "application/json")
                conn.connectTimeout = 10000
                conn.readTimeout = 10000
                conn.doOutput = true
                val body = JSONObject().apply {
                    put("app_key", appKey)
                    put("install_uuid", installUuid)
                    userId?.let { put("user_id", it) }
                }
                conn.outputStream.use { os ->
                    os.write(body.toString().toByteArray(StandardCharsets.UTF_8))
                }
                val code = conn.responseCode
                conn.disconnect()
                getPrefs().edit().clear().apply()
                userId = null
                userProperties = null
                pushToken = null
                externalDeviceId = null
                synchronized(globalProperties) { globalProperties.clear() }
                mainHandler.post { result.success(code in 200..299) }
            } catch (e: Exception) {
                log("deleteUserData error: ${e.message}")
                mainHandler.post { result.success(false) }
            }
        }
    }

    // ── Event assembly + transport ──────────────────────────────────────────

    private fun trackEventInternal(
        eventName: String,
        propertiesJson: String?,
        referral: JSONObject?,
        topLevel: JSONObject? = null,
    ) {
        if (!initialized) return
        executor.execute {
            try {
                val payload = JSONObject().apply {
                    put("app_key", appKey)
                    put("event_name", eventName)
                    put("event_id", UUID.randomUUID().toString().replace("-", ""))
                    put("event_ts_ms", System.currentTimeMillis())
                    put("install_uuid", installUuid)
                    put("sdk_version", SDK_VERSION)
                    put("platform", "android")
                    // Envelope (pure-native, resilient signals the server promotes
                    // to columns even if the device block is partial).
                    put("environment", environment)
                    put("is_foreground", isForeground())
                    put("consent_state", consentState)
                    if (ffCoppa) put("ff_coppa", true)
                    thirdPartySharing?.let { put("third_party_sharing", it) }
                    appVersionName()?.let { put("app_version", it) }
                    userId?.let { put("user_id", it) }
                    pushToken?.let { put("push_token", it) }
                    externalDeviceId?.let { put("external_device_id", it) }

                    // Promoted top-level fields (e.g. revenue/currency/transaction_id/
                    // product_id/deduplication_id) — the server reads these as columns.
                    topLevel?.let {
                        val keys = it.keys()
                        while (keys.hasNext()) { val k = keys.next(); put(k, it.get(k)) }
                    }

                    put("device", buildDevice())
                    referral?.let { put("referral", it) }

                    val mergedProps = JSONObject()
                    synchronized(globalProperties) {
                        for ((k, v) in globalProperties) putSafe(mergedProps, k, v)
                    }
                    propertiesJson?.let {
                        val eventProps = JSONObject(it)
                        val keys = eventProps.keys()
                        while (keys.hasNext()) {
                            val k = keys.next()
                            putSafe(mergedProps, k, eventProps.get(k))
                        }
                    }
                    if (mergedProps.length() > 0) put("properties", mergedProps)
                    userProperties?.let { put("user_properties", it) }
                }
                enqueue(payload.toString())
            } catch (e: Exception) {
                log("trackEvent error: ${e.message}")
            }
        }
    }

    // ── Durable event queue (persist → drain → retry) ───────────────────────

    private fun loadQueue() {
        try {
            val f = File(context.filesDir, QUEUE_FILE)
            if (!f.exists()) return
            synchronized(queueLock) {
                f.forEachLine { line -> if (line.isNotBlank()) eventQueue.add(line) }
            }
        } catch (e: Exception) { log("loadQueue: ${e.message}") }
    }

    /** Caller MUST hold queueLock. Atomic rewrite (temp + rename). */
    private fun persistQueueLocked() {
        try {
            val tmp = File(context.filesDir, "$QUEUE_FILE.tmp")
            tmp.writeText(eventQueue.joinToString("\n"))
            tmp.renameTo(File(context.filesDir, QUEUE_FILE))
        } catch (e: Exception) { log("persistQueue: ${e.message}") }
    }

    private fun enqueue(payload: String) {
        synchronized(queueLock) {
            eventQueue.add(payload)
            while (eventQueue.size > MAX_QUEUE) {
                eventQueue.removeAt(0)   // bound growth: drop oldest
                log("queue full — dropped oldest event")
            }
            persistQueueLocked()
        }
        scheduleDrain(0)
    }

    private fun scheduleDrain(delayMs: Long) {
        mainHandler.postDelayed({ executor.execute { drain() } }, delayMs)
    }

    private fun drain() {
        if (!initialized) return
        if (!sending.compareAndSet(false, true)) return   // one in-flight request
        try {
            while (true) {
                val head = synchronized(queueLock) { eventQueue.firstOrNull() } ?: break
                when (postBatch(head)) {
                    SendResult.SUCCESS, SendResult.DROP -> {
                        synchronized(queueLock) {
                            if (eventQueue.isNotEmpty()) eventQueue.removeAt(0)
                            persistQueueLocked()
                        }
                        drainBackoffMs = 0L
                    }
                    SendResult.RETRY -> {
                        // Keep the head; retry the whole queue after a backoff.
                        drainBackoffMs = nextBackoff(drainBackoffMs, lastRetryAfterMs)
                        scheduleDrain(drainBackoffMs)
                        return
                    }
                }
            }
        } finally {
            sending.set(false)
        }
    }

    private fun nextBackoff(current: Long, retryAfterMs: Long): Long {
        if (retryAfterMs > 0) return retryAfterMs.coerceAtMost(MAX_BACKOFF_MS)
        val base = if (current <= 0) BASE_BACKOFF_MS else (current * 2).coerceAtMost(MAX_BACKOFF_MS)
        // Full jitter (50–100% of base) to avoid a thundering herd.
        return (base * (0.5 + Math.random() * 0.5)).toLong().coerceAtLeast(BASE_BACKOFF_MS)
    }

    /** POST one event to /event/batch and classify the outcome. SUCCESS=2xx
     *  (delete), DROP=permanent 4xx (malformed → delete), RETRY=429/408/5xx/
     *  network/timeout (keep + backoff, honoring Retry-After). */
    private fun postBatch(payload: String): SendResult {
        lastRetryAfterMs = 0L
        return try {
            // Canonical unsigned mobile ingestion path: public app_key in body.
            val url = URL("$baseUrl/event/batch")
            val conn = url.openConnection() as HttpURLConnection
            conn.requestMethod = "POST"
            conn.setRequestProperty("Content-Type", "application/json")
            conn.setRequestProperty("X-Reflect-Platform", "flutter")
            conn.setRequestProperty("X-Reflect-Sdk", SDK_VERSION)
            conn.connectTimeout = 10000
            conn.readTimeout = 10000
            conn.doOutput = true
            conn.outputStream.use { os ->
                os.write(payload.toByteArray(StandardCharsets.UTF_8))
            }
            val code = conn.responseCode
            if (code == 429 || code == 503) lastRetryAfterMs = parseRetryAfter(conn.getHeaderField("Retry-After"))
            conn.disconnect()
            log("Event sent → $code")
            when {
                code in 200..299 -> SendResult.SUCCESS
                code == 408 || code == 429 || code in 500..599 -> SendResult.RETRY
                code in 400..499 -> SendResult.DROP   // permanent (e.g. bad shape)
                else -> SendResult.RETRY
            }
        } catch (e: Exception) {
            // Network / timeout / DNS / TLS — recoverable.
            log("Network error (will retry): ${e.message}")
            SendResult.RETRY
        }
    }

    private fun parseRetryAfter(header: String?): Long {
        if (header.isNullOrBlank()) return 0L
        return try { (header.trim().toLong() * 1000L).coerceAtMost(MAX_BACKOFF_MS) }
        catch (_: Exception) { 0L }   // HTTP-date form unsupported — fall back to backoff
    }

    private fun registerConnectivityDrain() {
        if (connectivityRegistered || Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
            cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: android.net.Network) {
                    drainBackoffMs = 0L
                    scheduleDrain(0)   // connectivity returned — drain immediately
                }
            })
            connectivityRegistered = true
        } catch (e: Exception) { log("connectivity callback: ${e.message}") }
    }

    // ── Server-resolved data: deferred deep link + attribution (mirrors Unity) ──

    /** Resolve a deferred deep link via POST /deeplink/resolve (unsigned; signs
     *  the body when a signingSecret is configured, like Unity). Emits the
     *  resolved link on the onDeepLink stream with isDeferred = true. */
    private fun resolveDeferredDeepLink() {
        try {
            val body = JSONObject().apply {
                put("app_key", appKey)
                put("install_uuid", installUuid)
            }.toString()
            val sig = signingSecret?.takeIf { it.isNotEmpty() }?.let { hmacHex(body, it) }
            val resp = httpJson("$baseUrl/deeplink/resolve", "POST", body, sig) ?: return
            val parsed = JSONObject(resp)
            val path = optStr(parsed, "deep_link_path") ?: return   // null → no deferred link
            val params = parsed.optJSONObject("deep_link_params")
            val pmap = HashMap<String, Any?>()
            if (params != null) {
                val keys = params.keys()
                while (keys.hasNext()) { val k = keys.next(); pmap[k] = optStr(params, k) }
            }
            val map = HashMap<String, Any?>()
            map["url"] = path
            map["path"] = path
            map["isDeferred"] = true
            map["params"] = pmap
            map["clickId"] = pmap["click_id"]
            map["campaign"] = pmap["campaign"]
            map["partner"] = pmap["partner"]
            emitDeepLink(map)
        } catch (e: Exception) { log("deferred deeplink resolve: ${e.message}") }
    }

    /** Poll GET /attribution/check (HMAC-signed query) once per session. On a
     *  newer attribution row, persist it (so getAttribution works) + the
     *  watermark, and push onAttributionChanged. Needs signingSecret. */
    private fun attributionCheck() {
        val secret = signingSecret?.takeIf { it.isNotEmpty() } ?: return  // endpoint requires a signature
        try {
            val query = "install_uuid=" + URLEncoder.encode(installUuid, "UTF-8") + "&since=" + lastAttributionCheckMs
            val resp = httpJson("$baseUrl/attribution/check?$query", "GET", null, hmacHex(query, secret)) ?: return
            val parsed = JSONObject(resp)
            if (!parsed.optBoolean("changed", false)) return
            val data = parsed.optJSONObject("data") ?: return

            val attributedAt = data.optLong("attributed_at_ms", 0L)
            if (attributedAt > lastAttributionCheckMs) {
                lastAttributionCheckMs = attributedAt
                getPrefs().edit().putLong(KEY_ATTR_WATERMARK, attributedAt).apply()
            }

            // Map server fields → AttributionData keys (type/partner/campaign/clickId).
            val type     = optStr(data, "attribution_type")
            val partner  = optStr(data, "partner_slug")
            val campaign = optStr(data, "campaign_name")
            val clickId  = optStr(data, "click_id")

            val persist = JSONObject()
            type?.let { persist.put("type", it) }
            partner?.let { persist.put("partner", it) }
            campaign?.let { persist.put("campaign", it) }
            clickId?.let { persist.put("clickId", it) }
            getPrefs().edit().putString(KEY_ATTR_JSON, persist.toString()).apply()

            val map = HashMap<String, Any?>()
            map["type"] = type
            map["partner"] = partner
            map["campaign"] = campaign
            map["clickId"] = clickId
            emitAttribution(map)
        } catch (e: Exception) { log("attribution check: ${e.message}") }
    }

    private fun emitDeepLink(map: Any) {
        mainHandler.post {
            val sink = deepLinkSink
            if (sink != null) sink.success(map) else pendingDeferredDeepLink = map
        }
    }

    private fun emitAttribution(map: Any) {
        mainHandler.post {
            val sink = attributionSink
            if (sink != null) sink.success(map) else pendingAttribution = map
        }
    }

    /** GET/POST JSON. Returns the response body on 2xx, else null. */
    private fun httpJson(urlStr: String, method: String, body: String?, signatureHeader: String? = null): String? {
        return try {
            val conn = URL(urlStr).openConnection() as HttpURLConnection
            conn.requestMethod = method
            conn.setRequestProperty("Content-Type", "application/json")
            conn.setRequestProperty("X-Reflect-Sdk", SDK_VERSION)
            if (appKey.isNotEmpty()) conn.setRequestProperty("X-Reflect-App-Key", appKey)
            signatureHeader?.let { conn.setRequestProperty("X-Reflect-Signature", it) }
            conn.connectTimeout = 15000
            conn.readTimeout = 15000
            if (body != null) {
                conn.doOutput = true
                conn.outputStream.use { it.write(body.toByteArray(StandardCharsets.UTF_8)) }
            }
            val code = conn.responseCode
            val text = if (code in 200..299)
                conn.inputStream.bufferedReader().use { it.readText() } else null
            conn.disconnect()
            text
        } catch (e: Exception) { log("http $method: ${e.message}"); null }
    }

    private fun hmacHex(data: String, secret: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(secret.toByteArray(StandardCharsets.UTF_8), "HmacSHA256"))
        val bytes = mac.doFinal(data.toByteArray(StandardCharsets.UTF_8))
        val sb = StringBuilder(bytes.size * 2)
        for (b in bytes) sb.append(String.format("%02x", b.toInt() and 0xFF))
        return sb.toString()
    }

    private fun optStr(o: JSONObject, key: String): String? {
        if (!o.has(key) || o.isNull(key)) return null
        return o.opt(key)?.toString()
    }

    // ── Device snapshot ─────────────────────────────────────────────────────

    private fun buildDevice(): JSONObject {
        val d = JSONObject()
        try {
            d.put("os", "android")
            d.put("os_version", Build.VERSION.RELEASE ?: "")
            d.put("os_build", Build.DISPLAY ?: "")
            d.put("api_level", Build.VERSION.SDK_INT)
            d.put("device_model", Build.MODEL ?: "")
            d.put("device_manufacturer", Build.MANUFACTURER ?: "")
            d.put("device_brand", Build.BRAND ?: "")
            d.put("hardware_name", Build.HARDWARE ?: "")
            d.put("cpu_arch", Build.SUPPORTED_ABIS?.firstOrNull() ?: "")
            d.put("device_type", deviceType())
            d.put("is_emulator", isEmulator())

            val loc = Locale.getDefault()
            d.put("locale", loc.toString())
            d.put("language", loc.language)
            if (loc.country.isNotEmpty()) d.put("country", loc.country)   // server install rollup groups by device.country
            val tz = java.util.TimeZone.getDefault()
            d.put("timezone", tz.id)
            d.put("tz_offset_min", tz.getOffset(System.currentTimeMillis()) / 60000)

            val dm = context.resources.displayMetrics
            d.put("screen_width", dm.widthPixels)
            d.put("screen_height", dm.heightPixels)
            d.put("screen_density", dm.densityDpi)   // DPI (matches every other Reflect SDK), not the raw scale multiplier
            d.put("ui_mode", uiMode())
            d.put("connection_type", connectionType())

            // total RAM (Meta CAPI extinfo reads device.total_ram_mb).
            try {
                val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
                if (am != null) {
                    val mi = ActivityManager.MemoryInfo()
                    am.getMemoryInfo(mi)
                    d.put("total_ram_mb", mi.totalMem / (1024 * 1024))
                }
            } catch (_: Exception) {}

            try {
                val tm = context.getSystemService(Context.TELEPHONY_SERVICE)
                    as? android.telephony.TelephonyManager
                tm?.networkOperatorName?.let { if (it.isNotEmpty()) d.put("carrier", it) }
                // mcc/mnc from the network operator (first 3 digits = MCC, rest = MNC).
                val op = tm?.networkOperator
                if (op != null && op.length >= 4) {
                    d.put("mcc", op.substring(0, 3))
                    d.put("mnc", op.substring(3))
                }
                tm?.networkCountryIso?.let { if (it.isNotEmpty() && !d.has("country")) d.put("country", it.uppercase()) }
            } catch (_: Exception) {}

            // App / package metadata.
            val pm = context.packageManager
            val pkg = context.packageName
            val pi = pm.getPackageInfo(pkg, 0)
            d.put("app_bundle_id", pkg)
            pi.versionName?.let { d.put("app_version", it) }
            d.put("app_version_code",
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) pi.longVersionCode
                else @Suppress("DEPRECATION") pi.versionCode.toLong())
            d.put("first_install_time", pi.firstInstallTime)
            d.put("last_update_time", pi.lastUpdateTime)
            installerPackage(pm, pkg)?.let { d.put("install_source", it) }

            // Quasi-identifiers — suppressed when consent is denied (the server
            // also scrubs them, but don't collect/transmit in the first place).
            if (consentState != "denied") {
                try {
                    val aid = android.provider.Settings.Secure.getString(
                        context.contentResolver, android.provider.Settings.Secure.ANDROID_ID)
                    if (!aid.isNullOrEmpty()) d.put("android_id", aid)
                } catch (_: Exception) {}
                appSetId()?.let { d.put("app_set_id", it) }
            }

            if (advertisingConsent && consentState != "denied") {
                getGaid()?.let { d.put("gaid", it) }
            }

            // China-market IDs — opt-in + consent-gated (server also scrubs on
            // consent denial). Both reads are cached after the first event.
            if (collectImei && consentState != "denied") collectTelephonyIds(d)
            if (collectOaid && consentState != "denied") collectOaid(d)
        } catch (e: Exception) {
            log("buildDevice error: ${e.message}")
        }
        return d
    }

    // ── China-market IDs (opt-in) ───────────────────────────────────────────

    private var telephonyResolved = false
    private var cachedImei: String? = null
    private var cachedMeid: String? = null
    private var cachedDeviceId: String? = null
    /** IMEI/MEID via TelephonyManager. Needs READ_PHONE_STATE (host app adds it)
     *  and is blocked on Android 10+ (SecurityException → caught). Mirrors the
     *  Unity TelephonyIdsUtil. Resolved once, then cached. */
    private fun collectTelephonyIds(d: JSONObject) {
        if (!telephonyResolved) { resolveTelephonyIds(); telephonyResolved = true }
        cachedImei?.let { d.put("imei", it) }
        cachedMeid?.let { d.put("meid", it) }
        cachedDeviceId?.let { d.put("device_id", it) }
    }

    private fun resolveTelephonyIds() {
        try {
            val tm = context.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                cachedImei = try { tm.imei } catch (_: Throwable) { null }
                cachedMeid = try { tm.meid } catch (_: Throwable) { null }
            } else {
                @Suppress("DEPRECATION")
                run { cachedDeviceId = try { tm.deviceId } catch (_: Throwable) { null } }
            }
        } catch (t: Throwable) {
            log("IMEI/MEID unavailable: ${t.message}")
        }
    }

    private var oaidResolved = false
    private var cachedOaid: String? = null
    /** OAID via the MSA SDK (com.bun.miitmdid), accessed by REFLECTION so there
     *  is no hard dependency — absent SDK → ClassNotFoundException → no-op. The
     *  MSA callback is async; we wait briefly. Mirrors the Unity OaidUtil. */
    private fun collectOaid(d: JSONObject) {
        if (!oaidResolved) { cachedOaid = resolveOaid(); oaidResolved = true }
        cachedOaid?.let { if (it.isNotEmpty()) { d.put("oaid", it); d.put("oaid_src", "msa") } }
    }

    private fun resolveOaid(): String? {
        return try {
            val helperCls   = Class.forName("com.bun.miitmdid.core.MdidSdkHelper")
            val listenerCls = Class.forName("com.bun.miitmdid.interfaces.IIdentifierListener")
            val latch  = CountDownLatch(1)
            val holder = arrayOfNulls<String>(1)
            val proxy = Proxy.newProxyInstance(listenerCls.classLoader, arrayOf(listenerCls)) { _, method, methodArgs ->
                // MSA versions differ: OnSupport(IdSupplier) / onSupport(IdSupplier) /
                // OnSupport(boolean, IdSupplier), and the IdSupplier may be in
                // either the interfaces.* or supplier.* package. Find the arg that
                // exposes getOAID() and call it via its RUNTIME class — robust
                // across all those variants.
                if (method.name.equals("OnSupport", true) || method.name.equals("onSupport", true)) {
                    try {
                        val supplier = methodArgs?.firstOrNull { arg ->
                            arg != null && runCatching { arg.javaClass.getMethod("getOAID") }.isSuccess
                        }
                        if (supplier != null) {
                            holder[0] = supplier.javaClass.getMethod("getOAID").invoke(supplier) as? String
                        }
                    } catch (_: Throwable) {} finally { latch.countDown() }
                }
                null
            }
            val initSdk = helperCls.getMethod("InitSdk", Context::class.java, Boolean::class.javaPrimitiveType, listenerCls)
            initSdk.invoke(null, context, true, proxy)
            latch.await(2, TimeUnit.SECONDS)
            holder[0]
        } catch (t: Throwable) {
            log("OAID unavailable: ${t.message}")
            null
        }
    }

    /** True foreground state for this process (Adjust's foreground/background).
     *  getMyMemoryState is unrestricted for the own process and synchronous. */
    private fun isForeground(): Boolean {
        return try {
            val info = ActivityManager.RunningAppProcessInfo()
            ActivityManager.getMyMemoryState(info)
            info.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE
        } catch (_: Exception) { true }
    }

    private var cachedAppSetId: String? = null
    private var appSetIdResolved: Boolean = false
    /** App Set ID via Play Services AppSet API. Resolved once (the Task is read
     *  with a short blocking await — safe because buildDevice runs on the
     *  background executor) and cached. Null if Play Services is absent. */
    private fun appSetId(): String? {
        if (appSetIdResolved) return cachedAppSetId
        return try {
            val info = Tasks.await(AppSet.getClient(context).appSetIdInfo, 2, TimeUnit.SECONDS)
            cachedAppSetId = info?.id
            appSetIdResolved = true
            cachedAppSetId
        } catch (e: Exception) {
            appSetIdResolved = true   // don't retry every event
            log("appSetId error: ${e.message}")
            null
        }
    }

    private fun deviceType(): String {
        return try {
            val cfg = context.resources.configuration
            if ((cfg.uiMode and Configuration.UI_MODE_TYPE_MASK) == Configuration.UI_MODE_TYPE_TELEVISION) "tv"
            else if (cfg.smallestScreenWidthDp >= 600) "tablet"
            else "phone"
        } catch (_: Exception) { "phone" }
    }

    private fun uiMode(): String {
        return try {
            when (context.resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK) {
                Configuration.UI_MODE_TYPE_TELEVISION -> "tv"
                Configuration.UI_MODE_TYPE_WATCH -> "watch"
                Configuration.UI_MODE_TYPE_CAR -> "car"
                Configuration.UI_MODE_TYPE_DESK -> "desk"
                else -> "normal"
            }
        } catch (_: Exception) { "normal" }
    }

    private fun isEmulator(): Boolean {
        return (Build.FINGERPRINT.startsWith("generic")
            || Build.FINGERPRINT.contains("emulator", true)
            || Build.MODEL.contains("Emulator", true)
            || Build.MODEL.contains("Android SDK built for", true)
            || Build.MANUFACTURER.contains("Genymotion", true)
            || Build.HARDWARE.contains("goldfish", true)
            || Build.HARDWARE.contains("ranchu", true)
            || Build.PRODUCT.contains("sdk_gphone", true))
    }

    private fun connectionType(): String {
        return try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE)
                as? android.net.ConnectivityManager ?: return "unknown"
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val n = cm.activeNetwork ?: return "none"
                val caps = cm.getNetworkCapabilities(n) ?: return "none"
                when {
                    caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                    caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
                    caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                    else -> "other"
                }
            } else {
                @Suppress("DEPRECATION")
                when (cm.activeNetworkInfo?.type) {
                    android.net.ConnectivityManager.TYPE_WIFI -> "wifi"
                    android.net.ConnectivityManager.TYPE_MOBILE -> "cellular"
                    android.net.ConnectivityManager.TYPE_ETHERNET -> "ethernet"
                    else -> "other"
                }
            }
        } catch (_: Exception) { "unknown" }
    }

    private fun installerPackage(pm: android.content.pm.PackageManager, pkg: String): String? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                pm.getInstallSourceInfo(pkg).installingPackageName
            } else {
                @Suppress("DEPRECATION") pm.getInstallerPackageName(pkg)
            }
        } catch (_: Exception) { null }
    }

    private var cachedAppVersion: String? = null
    private fun appVersionName(): String? {
        cachedAppVersion?.let { return it }
        return try {
            val v = context.packageManager.getPackageInfo(context.packageName, 0).versionName
            cachedAppVersion = v
            v
        } catch (_: Exception) { null }
    }

    // ── Helpers ─────────────────────────────────────────────────────────────

    private fun getOrCreateInstallUuid(): String {
        val prefs = getPrefs()
        var uuid = prefs.getString(KEY_INSTALL_UUID, null)
        if (uuid == null) {
            uuid = UUID.randomUUID().toString().replace("-", "")
            prefs.edit().putString(KEY_INSTALL_UUID, uuid).apply()
        }
        return uuid
    }

    private fun getGaid(): String? {
        return try {
            val cls = Class.forName("com.google.android.gms.ads.identifier.AdvertisingIdClient")
            val info = cls.getMethod("getAdvertisingIdInfo", Context::class.java)
                .invoke(null, context)
            if (info != null) {
                val limited = info.javaClass.getMethod("isLimitAdTrackingEnabled").invoke(info) as Boolean
                if (!limited) info.javaClass.getMethod("getId").invoke(info) as? String else null
            } else null
        } catch (_: Exception) { null }
    }

    /** Put a value that may be a Dart List/Map (arriving as java.util.List/Map)
     *  WITHOUT letting one bad value throw and drop the whole event. wrap()
     *  coerces Collections→JSONArray and Maps→JSONObject (API 19+). */
    private fun putSafe(target: JSONObject, key: String, value: Any?) {
        try {
            target.put(key, JSONObject.wrap(value) ?: value?.toString())
        } catch (e: Exception) {
            log("dropped property '$key': ${e.message}")
        }
    }

    private fun getPrefs(): SharedPreferences =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun log(msg: String) {
        if (debug) android.util.Log.d("Reflect", msg)
    }
}
