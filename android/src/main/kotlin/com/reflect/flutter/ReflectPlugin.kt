package com.reflect.flutter

import android.app.Activity
import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import org.json.JSONObject
import org.json.JSONArray
import java.net.HttpURLConnection
import java.net.URL
import java.nio.charset.StandardCharsets
import java.util.Locale
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class ReflectPlugin : FlutterPlugin, MethodCallHandler, ActivityAware,
    EventChannel.StreamHandler {

    private lateinit var channel: MethodChannel
    private lateinit var deepLinkChannel: EventChannel
    private lateinit var context: Context
    private var activity: Activity? = null
    private var deepLinkSink: EventChannel.EventSink? = null

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private var appKey: String = ""
    private var companyKey: String? = null
    private var baseUrl: String = "https://reflect.bablu147147.workers.dev"
    private var debug: Boolean = false
    private var initialized: Boolean = false
    private var installUuid: String = ""
    private var userId: String? = null
    private var userProperties: JSONObject? = null
    private var advertisingConsent: Boolean = true
    private val globalProperties: HashMap<String, Any> = HashMap()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "com.reflect.sdk/channel")
        channel.setMethodCallHandler(this)
        deepLinkChannel = EventChannel(binding.binaryMessenger, "com.reflect.sdk/deep_links")
        deepLinkChannel.setStreamHandler(this)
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
    }
    override fun onCancel(arguments: Any?) { deepLinkSink = null }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "initialize" -> {
                if (initialized) { result.success(null); return }
                appKey = call.argument<String>("appKey") ?: ""
                companyKey = call.argument<String>("companyKey")
                debug = call.argument<Boolean>("debug") ?: false
                val url = call.argument<String>("baseUrl")
                if (!url.isNullOrEmpty()) baseUrl = url
                if (call.argument<Boolean>("requireAdvertisingConsent") == true) {
                    advertisingConsent = false
                }
                installUuid = getOrCreateInstallUuid()
                initialized = true
                trackEventInternal("app_open", null)
                log("Initialized — appKey=$appKey installUuid=$installUuid")
                result.success(null)
            }
            "trackEvent" -> {
                val name = call.argument<String>("eventName") ?: ""
                val props = call.argument<String>("properties")
                trackEventInternal(name, props)
                result.success(null)
            }
            "trackRevenue" -> {
                handleTrackRevenue(call, result)
            }
            "trackPurchase" -> {
                handleTrackPurchase(call, result)
            }
            "trackSubscription" -> {
                handleTrackSubscription(call, result)
            }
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
            "setAdvertisingConsent" -> {
                advertisingConsent = call.argument<Boolean>("granted") ?: true
                result.success(null)
            }
            "requestIosTracking" -> {
                result.success("unavailable")
            }
            "getInstallUuid" -> result.success(installUuid)
            "getAttribution" -> {
                val prefs = getPrefs()
                result.success(prefs.getString("attribution_json", null))
            }
            "updateConversionValue" -> {
                result.success("{\"success\":true}")
            }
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
            "deleteUserData" -> {
                handleDeleteUserData(result)
            }
            "setEnabled" -> result.success(null)
            "flush" -> { log("flush"); result.success(null) }
            else -> result.notImplemented()
        }
    }

    private fun handleTrackRevenue(call: MethodCall, result: Result) {
        if (!initialized) { result.success(null); return }
        val amount = call.argument<Double>("amount") ?: 0.0
        val currency = call.argument<String>("currency") ?: "USD"
        val txn = call.argument<String>("transactionId")
        val product = call.argument<String>("productId")
        val type = call.argument<String>("revenueType")
        val props = JSONObject().apply {
            put("revenue_amount", amount)
            put("revenue_currency", currency)
            txn?.let { put("transaction_id", it) }
            product?.let { put("product_id", it) }
            type?.let { put("revenue_type", it) }
        }
        trackEventInternal("revenue", props.toString())
        result.success(null)
    }

    private fun handleTrackPurchase(call: MethodCall, result: Result) {
        if (!initialized) { result.success(null); return }
        val props = JSONObject().apply {
            put("product_id", call.argument<String>("productId") ?: "")
            put("price", call.argument<Double>("price") ?: 0.0)
            put("currency", call.argument<String>("currency") ?: "USD")
            call.argument<String>("transactionId")?.let { put("transaction_id", it) }
            call.argument<String>("receiptData")?.let { put("receipt_data", it) }
        }
        trackEventInternal("purchase", props.toString())
        result.success(null)
    }

    private fun handleTrackSubscription(call: MethodCall, result: Result) {
        if (!initialized) { result.success(null); return }
        val props = JSONObject().apply {
            put("product_id", call.argument<String>("productId") ?: "")
            put("price", call.argument<Double>("price") ?: 0.0)
            put("currency", call.argument<String>("currency") ?: "USD")
            put("is_trial", call.argument<Boolean>("isTrial") ?: false)
            call.argument<String>("transactionId")?.let { put("transaction_id", it) }
            call.argument<String>("receiptData")?.let { put("receipt_data", it) }
        }
        trackEventInternal("subscribe", props.toString())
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
                // Clear local data
                getPrefs().edit().clear().apply()
                userId = null
                userProperties = null
                synchronized(globalProperties) { globalProperties.clear() }
                android.os.Handler(android.os.Looper.getMainLooper()).post {
                    result.success(code in 200..299)
                }
            } catch (e: Exception) {
                log("deleteUserData error: ${e.message}")
                android.os.Handler(android.os.Looper.getMainLooper()).post {
                    result.success(false)
                }
            }
        }
    }

    private fun trackEventInternal(eventName: String, propertiesJson: String?) {
        if (!initialized) return
        executor.execute {
            try {
                val payload = JSONObject().apply {
                    put("app_key", appKey)
                    put("event_name", eventName)
                    put("event_id", UUID.randomUUID().toString().replace("-", ""))
                    put("event_ts_ms", System.currentTimeMillis())
                    put("install_uuid", installUuid)
                    put("sdk_version", "flutter-1.2.0")
                    put("platform", "android")
                    userId?.let { put("user_id", it) }
                    companyKey?.let { put("company_key", it) }

                    val device = JSONObject().apply {
                        put("os", "android")
                        put("os_version", Build.VERSION.RELEASE)
                        put("model", Build.MODEL)
                        put("manufacturer", Build.MANUFACTURER)
                        put("locale", Locale.getDefault().toString())
                        put("timezone", java.util.TimeZone.getDefault().id)
                    }
                    if (advertisingConsent) {
                        getGaid()?.let { device.put("gaid", it) }
                    }
                    put("device", device)

                    // Merge global properties first, then event properties override
                    val mergedProps = JSONObject()
                    synchronized(globalProperties) {
                        for ((k, v) in globalProperties) {
                            mergedProps.put(k, v)
                        }
                    }
                    propertiesJson?.let {
                        val eventProps = JSONObject(it)
                        val keys = eventProps.keys()
                        while (keys.hasNext()) {
                            val k = keys.next()
                            mergedProps.put(k, eventProps.get(k))
                        }
                    }
                    if (mergedProps.length() > 0) put("properties", mergedProps)
                    userProperties?.let { put("user_properties", it) }
                }
                sendEvent(payload)
            } catch (e: Exception) {
                log("trackEvent error: ${e.message}")
            }
        }
    }

    private fun sendEvent(payload: JSONObject) {
        try {
            val url = URL("$baseUrl/event")
            val conn = url.openConnection() as HttpURLConnection
            conn.requestMethod = "POST"
            conn.setRequestProperty("Content-Type", "application/json")
            conn.connectTimeout = 10000
            conn.readTimeout = 10000
            conn.doOutput = true
            conn.outputStream.use { os ->
                os.write(payload.toString().toByteArray(StandardCharsets.UTF_8))
            }
            val code = conn.responseCode
            log("Event sent: ${payload.optString("event_name")} → $code")
            conn.disconnect()
        } catch (e: Exception) {
            log("Network error: ${e.message}")
        }
    }

    private fun getOrCreateInstallUuid(): String {
        val prefs = getPrefs()
        var uuid = prefs.getString("install_uuid", null)
        if (uuid == null) {
            uuid = UUID.randomUUID().toString().replace("-", "")
            prefs.edit().putString("install_uuid", uuid).apply()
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
                if (!limited) {
                    info.javaClass.getMethod("getId").invoke(info) as? String
                } else null
            } else null
        } catch (_: Exception) { null }
    }

    private fun getPrefs(): SharedPreferences =
        context.getSharedPreferences("reflect_sdk", Context.MODE_PRIVATE)

    private fun log(msg: String) {
        if (debug) android.util.Log.d("Reflect", msg)
    }
}
