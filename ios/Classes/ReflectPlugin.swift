import Flutter
import UIKit
import ReflectCore   // the shared, wrapper-agnostic engine (standalone pod)

// ─────────────────────────────────────────────────────────────────────────────
//  Thin Flutter bridge over the shared, platform-agnostic ReflectCore engine.
//
//  ALL SDK logic (sessions, queue, signing, batching, retry, dedup, device
//  collection, deep links, attribution) lives in ReflectCore — the same engine
//  the Unity + React Native wrappers will bind to. This class ONLY translates
//  between Flutter's MethodChannel/EventChannel/app-delegate hooks and the core's
//  command-dispatch (handle) + listener surface.
// ─────────────────────────────────────────────────────────────────────────────

/// Buffers one stream event until Dart subscribes (used for the attribution
/// EventChannel; the deep-link channel buffers inline on the plugin).
class ReflectSinkHolder: NSObject, FlutterStreamHandler {
    var sink: FlutterEventSink?
    var pending: Any?
    func onListen(withArguments _: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        if let p = pending { events(p); pending = nil }
        return nil
    }
    func onCancel(withArguments _: Any?) -> FlutterError? { sink = nil; return nil }
}

public class ReflectPlugin: NSObject, FlutterPlugin, FlutterStreamHandler, ReflectListener {

    private let core = ReflectCore()
    private var deepLinkSink: FlutterEventSink?
    private var pendingDeepLink: Any?
    let attributionHandler = ReflectSinkHolder()

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "com.reflect.sdk/channel", binaryMessenger: registrar.messenger())
        let deepLinkChannel = FlutterEventChannel(name: "com.reflect.sdk/deep_links", binaryMessenger: registrar.messenger())
        let instance = ReflectPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        registrar.addApplicationDelegate(instance)   // receive openURL + Universal Links
        deepLinkChannel.setStreamHandler(instance)
        let attributionChannel = FlutterEventChannel(name: "com.reflect.sdk/attribution", binaryMessenger: registrar.messenger())
        attributionChannel.setStreamHandler(instance.attributionHandler)
        instance.core.setListener(instance)   // forward core's streams onto the channels
    }

    // MARK: - MethodChannel → core command-dispatch

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        core.handle(method: call.method, args: call.arguments as? [String: Any]) { value in
            if value is ReflectNotImplemented {
                result(FlutterMethodNotImplemented)
            } else if let e = value as? ReflectError {
                result(FlutterError(code: e.code, message: e.message, details: e.details))
            } else {
                result(value)
            }
        }
    }

    // MARK: - ReflectListener → EventChannels (core dispatches these on the main thread)

    public func onDeepLink(_ data: Any) {
        if let s = deepLinkSink {
            s(data)
        } else {
            pendingDeepLink = retainedDeepLink(data)
        }
    }
    public func onAttribution(_ data: Any) {
        if let s = attributionHandler.sink {
            s(data)
        } else {
            attributionHandler.pending = retainedAttribution(data)
        }
    }

    // MARK: - deep-link EventChannel (StreamHandler)

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        deepLinkSink = events
        if let p = pendingDeepLink { events(p); pendingDeepLink = nil }
        return nil
    }
    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        deepLinkSink = nil
        return nil
    }

    // MARK: - App-delegate hooks (Flutter-specific) → core.handleIncomingURL

    public func application(_ application: UIApplication, open url: URL,
                            options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        core.handleIncomingURL(url)
        return false   // observe only — don't claim exclusive handling from other plugins
    }

    public func application(_ application: UIApplication, continue userActivity: NSUserActivity,
                            restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        if userActivity.activityType == NSUserActivityTypeBrowsingWeb, let url = userActivity.webpageURL {
            core.handleIncomingURL(url)
        }
        return false
    }

    public func application(_ application: UIApplication,
                            didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Cold launch: stash the launch URL so getInitialDeepLink can return it
        // (the stream sink isn't connected this early).
        if let url = launchOptions?[.url] as? URL {
            UserDefaults.standard.set(
                urlWithoutQueryOrFragment(url.absoluteString),
                forKey: "reflect_launch_url"
            )
        }
        if let acts = launchOptions?[.userActivityDictionary] as? [AnyHashable: Any] {
            for (_, v) in acts {
                if let a = v as? NSUserActivity, a.activityType == NSUserActivityTypeBrowsingWeb,
                   let url = a.webpageURL {
                    UserDefaults.standard.set(
                        urlWithoutQueryOrFragment(url.absoluteString),
                        forKey: "reflect_launch_url"
                    )
                }
            }
        }
        return true
    }

    private func retainedDeepLink(_ data: Any) -> [String: Any]? {
        guard var retained = data as? [String: Any] else { return nil }
        if let url = retained["url"] as? String {
            retained["url"] = urlWithoutQueryOrFragment(url)
        }
        if let path = retained["path"] as? String {
            retained["path"] = urlWithoutQueryOrFragment(path)
        }
        for key in clickContextKeys { retained.removeValue(forKey: key) }
        if let params = retained["params"] as? [String: Any] {
            retained["params"] = params.filter { $0.key == "campaign" || $0.key == "partner" }
        } else {
            retained["params"] = [String: Any]()
        }
        return retained
    }

    private func retainedAttribution(_ data: Any) -> [String: Any]? {
        guard var retained = data as? [String: Any] else { return nil }
        for key in clickContextKeys { retained.removeValue(forKey: key) }
        return retained
    }

    private func urlWithoutQueryOrFragment(_ url: String) -> String {
        let query = url.firstIndex(of: "?") ?? url.endIndex
        let fragment = url.firstIndex(of: "#") ?? url.endIndex
        return String(url[..<min(query, fragment)])
    }

    private var clickContextKeys: Set<String> {
        [
            "clickId", "click_id", "ext_click_id", "clickid",
            "sub1", "sub2", "sub3", "sub4", "sub5",
        ]
    }
}
