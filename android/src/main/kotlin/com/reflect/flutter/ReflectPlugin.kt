package com.reflect.flutter

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.PluginRegistry
import com.reflect.core.ReflectCore
import com.reflect.core.ReflectListener
import com.reflect.core.ReflectResult

// ─────────────────────────────────────────────────────────────────────────────
//  Thin Flutter bridge over the shared, platform-agnostic ReflectCore engine.
//
//  ALL SDK logic (sessions, queue, signing, batching, retry, dedup, device
//  collection, deep links, attribution) lives in com.reflect.core.ReflectCore —
//  the same engine the Unity + React Native wrappers will bind to. This class
//  ONLY translates between Flutter's MethodChannel/EventChannel and the core's
//  command-dispatch (handle) + listener surface.
// ─────────────────────────────────────────────────────────────────────────────

class ReflectPlugin : FlutterPlugin, MethodCallHandler, ActivityAware,
    EventChannel.StreamHandler {

    private lateinit var core: ReflectCore
    private lateinit var channel: MethodChannel
    private lateinit var deepLinkChannel: EventChannel
    private lateinit var attributionChannel: EventChannel
    private var deepLinkSink: EventChannel.EventSink? = null
    private var attributionSink: EventChannel.EventSink? = null
    private var pendingDeepLink: Any? = null        // buffered until Dart subscribes
    private var pendingAttribution: Any? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var newIntentListener: PluginRegistry.NewIntentListener? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        core = ReflectCore(binding.applicationContext)
        // Forward the core's deep-link / attribution stream onto the EventChannels.
        // Callbacks already arrive on the main thread (core posts via its handler).
        core.setListener(object : ReflectListener {
            override fun onDeepLink(data: Any) {
                val s = deepLinkSink
                if (s != null) s.success(data) else pendingDeepLink = retainedDeepLink(data)
            }
            override fun onAttribution(data: Any) {
                val s = attributionSink
                if (s != null) s.success(data) else pendingAttribution = retainedAttribution(data)
            }
        })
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
        core.start()
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        deepLinkChannel.setStreamHandler(null)
        core.setListener(null)
    }

    @Suppress("UNCHECKED_CAST")
    override fun onMethodCall(call: MethodCall, result: Result) {
        core.handle(call.method, call.arguments as? Map<String, Any?>, object : ReflectResult {
            override fun success(value: Any?) = result.success(value)
            override fun error(code: String, message: String?, details: Any?) =
                result.error(code, message, details)
            override fun notImplemented() = result.notImplemented()
        })
    }

    // Deep-link EventChannel (the attribution channel is wired inline above).
    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        deepLinkSink = events
        pendingDeepLink?.let { events?.success(it); pendingDeepLink = null }
    }
    override fun onCancel(arguments: Any?) { deepLinkSink = null }

    // Activity binding: hand the activity to the core + capture WARM deep links
    // (onNewIntent) — the PluginRegistry hook is Flutter-specific so it stays here.
    override fun onAttachedToActivity(binding: ActivityPluginBinding) = bindActivity(binding)
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = bindActivity(binding)
    override fun onDetachedFromActivity() = unbindActivity()
    override fun onDetachedFromActivityForConfigChanges() = unbindActivity()

    private fun bindActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        core.attachActivity(binding.activity)
        val l = PluginRegistry.NewIntentListener { intent ->
            binding.activity.intent = intent           // so a later getInitialDeepLink sees it
            intent.data?.let { core.handleDeepLinkUri(it) }
            false
        }
        newIntentListener = l
        binding.addOnNewIntentListener(l)
    }

    private fun unbindActivity() {
        newIntentListener?.let { activityBinding?.removeOnNewIntentListener(it) }
        newIntentListener = null
        activityBinding = null
        core.detachActivity()
    }

    private fun retainedDeepLink(data: Any): Any? {
        val source = data as? Map<*, *> ?: return null
        val retained = HashMap<String, Any?>()
        for ((key, value) in source) if (key is String) retained[key] = value
        (retained["url"] as? String)?.let { retained["url"] = urlWithoutQueryOrFragment(it) }
        (retained["path"] as? String)?.let { retained["path"] = urlWithoutQueryOrFragment(it) }
        for (key in CLICK_CONTEXT_KEYS) retained.remove(key)
        val params = retained["params"] as? Map<*, *>
        val safeParams = HashMap<String, Any?>()
        if (params != null) {
            for ((key, value) in params) {
                if (key is String && (key == "campaign" || key == "partner")) {
                    safeParams[key] = value
                }
            }
        }
        retained["params"] = safeParams
        return retained
    }

    private fun retainedAttribution(data: Any): Any? {
        val source = data as? Map<*, *> ?: return null
        val retained = HashMap<String, Any?>()
        for ((key, value) in source) {
            if (key is String && key !in CLICK_CONTEXT_KEYS) retained[key] = value
        }
        return retained
    }

    private fun urlWithoutQueryOrFragment(url: String): String {
        val query = url.indexOf('?').takeIf { it >= 0 } ?: url.length
        val fragment = url.indexOf('#').takeIf { it >= 0 } ?: url.length
        return url.substring(0, minOf(query, fragment))
    }

    companion object {
        private val CLICK_CONTEXT_KEYS = setOf(
            "clickId", "click_id", "ext_click_id", "clickid",
            "sub1", "sub2", "sub3", "sub4", "sub5",
        )
    }
}
