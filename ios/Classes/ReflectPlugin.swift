import Flutter
import UIKit
import AdSupport

#if canImport(AppTrackingTransparency)
import AppTrackingTransparency
#endif

#if canImport(StoreKit)
import StoreKit
#endif

#if canImport(AdServices)
import AdServices
#endif

#if canImport(Network)
import Network
#endif

#if canImport(CoreTelephony)
import CoreTelephony
#endif

import CryptoKit

/// Minimal FlutterStreamHandler that buffers one event until Dart subscribes —
/// used for the attribution channel (the plugin itself handles deep links).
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

public class ReflectPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {

    private static let channelName = "com.reflect.sdk/channel"
    private static let deepLinkChannelName = "com.reflect.sdk/deep_links"
    // Bump in lockstep with pubspec.yaml. Wire form: "flutter-<version>".
    private static let sdkVersion = "flutter-1.6.0"
    private static let sessionGapMs = 30 * 60 * 1000   // new session after 30 min in bg
    // Durable event queue (Adjust-style): persist before send, drain head-first,
    // delete only on 2xx/permanent-4xx, retry with backoff otherwise.
    private static let queueFileName = "reflect_queue.jsonl"
    private static let maxQueue = 1000
    private static let baseBackoffMs: Int64 = 1000
    private static let maxBackoffMs: Int64 = 3_600_000

    private enum SendResult { case success, retry, drop }

    private var appKey = ""
    private var companyKey: String?
    private var baseUrl = "https://api.reflect.cloud"
    private var environment = "production"
    private var debug = false
    private var initialized = false
    private var installUuid = ""
    private var userId: String?
    private var pushToken: String?
    private var externalDeviceId: String?
    private var consentState = "granted"
    private var thirdPartySharing: NSNumber?
    private var ffCoppa = false
    private var isForegroundState = true
    private var signingSecret: String?
    private var lastAttributionCheckMs: Int64 = 0
    private var requireAdConsentLatch = false
    // Session manager state.
    private var sessionStartMs: Int64 = 0
    private var sessionCount: Int64 = 0
    private var lastBackgroundMs: Int64 = 0
    // UIKit values snapshotted on the MAIN thread at init (UIKit accessors are
    // main-thread-only; buildDevice runs on a background queue).
    private var snapScreenW = 0
    private var snapScreenH = 0
    private var snapScreenDensityDpi = 0
    private var snapDeviceType = "phone"
    private var snapSystemVersion = ""
    private var snapIdfv: String?
    private var snapIdfa: String?
    private var cachedAttStatus: String?
    private var uikitSnapshotted = false
    private var userProperties: [String: Any]?
    private var advertisingConsent = true
    private var deepLinkSink: FlutterEventSink?
    private var pendingDeferredDeepLink: Any?
    let attributionHandler = ReflectSinkHolder()
    private let queue = OperationQueue()
    private var globalProperties: [String: Any] = [:]
    private let globalLock = NSLock()

    // Durable event queue state.
    private var eventQueue: [String] = []
    private let queueLock = NSLock()
    private var sending = false
    private let sendLock = NSLock()
    private var drainBackoffMs: Int64 = 0
    private var lastRetryAfterMs: Int64 = 0
    private var pathMonitorStarted = false

    override init() {
        super.init()
        queue.maxConcurrentOperationCount = 1
        loadQueue()
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
        let deepLinkChannel = FlutterEventChannel(name: deepLinkChannelName, binaryMessenger: registrar.messenger())
        let instance = ReflectPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        deepLinkChannel.setStreamHandler(instance)
        let attributionChannel = FlutterEventChannel(name: "com.reflect.sdk/attribution", binaryMessenger: registrar.messenger())
        attributionChannel.setStreamHandler(instance.attributionHandler)
    }

    // MARK: - FlutterStreamHandler

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        deepLinkSink = events
        if let p = pendingDeferredDeepLink { events(p); pendingDeferredDeepLink = nil }
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        deepLinkSink = nil
        return nil
    }

    // MARK: - FlutterPlugin

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any]

        switch call.method {
        case "initialize":
            handleInitialize(args: args, result: result)
        case "trackEvent":
            let name = args?["eventName"] as? String ?? ""
            let props = args?["properties"] as? String
            trackEventInternal(eventName: name, propertiesJson: props, referral: nil)
            result(nil)
        case "trackRevenue":
            handleTrackRevenue(args: args, result: result)
        case "trackPurchase":
            handleTrackPurchase(args: args, result: result)
        case "trackSubscription":
            handleTrackSubscription(args: args, result: result)
        case "trackAdRevenue":
            handleTrackAdRevenue(args: args, result: result)
        case "setUserId":
            userId = args?["userId"] as? String
            result(nil)
        case "clearUserId":
            userId = nil
            result(nil)
        case "setUserProperties":
            if let json = args?["properties"] as? String,
               let data = json.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                userProperties = dict
            }
            result(nil)
        case "setGlobalProperty":
            if let key = args?["key"] as? String, let value = args?["value"] {
                globalLock.lock()
                globalProperties[key] = value
                globalLock.unlock()
            }
            result(nil)
        case "unsetGlobalProperty":
            if let key = args?["key"] as? String {
                globalLock.lock()
                globalProperties.removeValue(forKey: key)
                globalLock.unlock()
            }
            result(nil)
        case "clearGlobalProperties":
            globalLock.lock()
            globalProperties.removeAll()
            globalLock.unlock()
            result(nil)
        case "setConsent":
            let granted = args?["granted"] as? Bool ?? true
            consentState = granted ? "granted" : "denied"
            // Deny → suppress ad-id; grant → restore unless requireAdvertisingConsent
            // gated it (then leave it to setAdvertisingConsent).
            if !granted { advertisingConsent = false }
            else if !requireAdConsentLatch { advertisingConsent = true }
            result(nil)
        case "setExternalDeviceId":
            externalDeviceId = args?["externalDeviceId"] as? String
            result(nil)
        case "setThirdPartySharing":
            if let enabled = args?["enabled"] as? Bool { thirdPartySharing = NSNumber(value: enabled) }
            result(nil)
        case "setAdvertisingConsent":
            advertisingConsent = args?["granted"] as? Bool ?? true
            result(nil)
        case "registerPushToken":
            // The token rides the envelope (top-level push_token) on every
            // subsequent event; the server promotes it to a column.
            pushToken = args?["token"] as? String
            result(nil)
        case "requestIosTracking":
            handleRequestIosTracking(result: result)
        case "getInstallUuid":
            result(installUuid)
        case "getAttribution":
            let attr = UserDefaults.standard.string(forKey: "reflect_attribution_json")
            result(attr)
        case "updateConversionValue":
            handleUpdateConversionValue(args: args, result: result)
        case "getInitialDeepLink":
            handleGetInitialDeepLink(result: result)
        case "deleteUserData":
            handleDeleteUserData(result: result)
        case "setEnabled":
            result(nil)
        case "flush":
            scheduleDrain(0)
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - Method Handlers

    private func handleInitialize(args: [String: Any]?, result: FlutterResult) {
        if initialized { result(nil); return }

        appKey = args?["appKey"] as? String ?? ""
        companyKey = args?["companyKey"] as? String
        debug = args?["debug"] as? Bool ?? false
        if let env = args?["environment"] as? String, !env.isEmpty { environment = env }
        ffCoppa = args?["coppaCompliant"] as? Bool ?? false
        signingSecret = args?["signingSecret"] as? String
        lastAttributionCheckMs = Int64(UserDefaults.standard.integer(forKey: "reflect_attr_watermark"))

        if let url = args?["baseUrl"] as? String, !url.isEmpty {
            baseUrl = url
        }

        if args?["requireAdvertisingConsent"] as? Bool == true {
            requireAdConsentLatch = true
            advertisingConsent = false
        }
        // Pre-init consent, applied BEFORE the install/open events fire.
        if let ic = args?["initialConsent"] as? String {
            if ic == "denied" { consentState = "denied"; advertisingConsent = false }
            else if ic == "granted" { consentState = "granted" }
        }

        // Snapshot main-thread-only UIKit values now (handleInitialize runs on
        // the platform/main thread), so buildDevice never touches UIKit off-thread.
        snapshotUIKit()
        registerForegroundObservers()
        installUuid = getOrCreateInstallUuid()
        initialized = true

        registerConnectivityDrain()
        scheduleDrain(0)   // flush any events persisted by a prior session

        // Session tracking: init runs in the foreground, so start a session now.
        sessionCount = Int64(UserDefaults.standard.integer(forKey: "reflect_session_count"))
        lastBackgroundMs = nowMs()
        startSession()

        // First launch → fire app_install (carrying the AdServices attribution
        // token for deterministic-ish attribution). Every launch → app_open.
        let defaults = UserDefaults.standard
        let firstLaunch = !defaults.bool(forKey: "reflect_install_reported")
        if firstLaunch {
            defaults.set(true, forKey: "reflect_install_reported")
            trackEventInternal(eventName: "app_install", propertiesJson: nil, referral: adServicesReferral())
        }
        trackEventInternal(eventName: "app_open", propertiesJson: nil, referral: nil)

        // Server-resolved data flows back to the app (mirrors Unity): deferred
        // deep link on first launch, attribution once per session.
        if firstLaunch {
            DispatchQueue.global(qos: .utility).async { [weak self] in self?.resolveDeferredDeepLink() }
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in self?.attributionCheck() }

        log("Initialized — appKey=\(appKey) installUuid=\(installUuid) firstLaunch=\(firstLaunch)")
        result(nil)
    }

    /// Apple AdServices attribution token (iOS 14.3+). The server exchanges it
    /// with Apple's API for campaign data — its deterministic iOS analog of the
    /// Android Play Install Referrer. Forwarded as referral.attribution_token.
    private func adServicesReferral() -> [String: Any]? {
        #if canImport(AdServices)
        if #available(iOS 14.3, *) {
            if let token = try? AAAttribution.attributionToken() {
                return ["source": "adservices", "attribution_token": token]
            }
        }
        #endif
        return nil
    }

    private func handleTrackRevenue(args: [String: Any]?, result: FlutterResult) {
        if !initialized { result(nil); return }
        let amount = args?["amount"] as? Double ?? 0.0
        let currency = args?["currency"] as? String ?? "USD"
        var top: [String: Any] = ["revenue": amount, "currency": currency]
        if let txn = args?["transactionId"] as? String { top["transaction_id"] = txn }
        if let product = args?["productId"] as? String { top["product_id"] = product }
        var props: [String: Any] = ["revenue_amount": amount, "revenue_currency": currency]
        if let type = args?["revenueType"] as? String { props["revenue_type"] = type }
        emitJsonEvent("revenue", props, top)
        result(nil)
    }

    private func handleTrackPurchase(args: [String: Any]?, result: FlutterResult) {
        if !initialized { result(nil); return }
        emitJsonEvent("purchase", purchaseProps(args), revenueTopLevel(args))
        result(nil)
    }

    private func handleTrackSubscription(args: [String: Any]?, result: FlutterResult) {
        if !initialized { result(nil); return }
        var top = revenueTopLevel(args)
        top["is_subscription"] = true
        var props = purchaseProps(args)
        props["is_trial"] = args?["isTrial"] as? Bool ?? false
        emitJsonEvent("subscribe", props, top)
        result(nil)
    }

    private func handleTrackAdRevenue(args: [String: Any]?, result: FlutterResult) {
        if !initialized { result(nil); return }
        // Top-level revenue/currency → revenue_usd; ad dims in props (rollup reads
        // props.ad_network / props.ad_placement).
        let top: [String: Any] = [
            "revenue": args?["revenue"] as? Double ?? 0.0,
            "currency": args?["currency"] as? String ?? "USD",
        ]
        var props: [String: Any] = ["source": args?["source"] as? String ?? ""]
        if let n = args?["adNetwork"] as? String { props["ad_network"] = n }
        if let p = args?["adPlacement"] as? String { props["ad_placement"] = p }
        if let u = args?["adUnit"] as? String { props["ad_unit"] = u }
        if let i = args?["impressions"] as? Int { props["impressions"] = i }
        emitJsonEvent("_ad_impression", props, top)
        result(nil)
    }

    /// Promoted top-level revenue columns shared by purchase/subscribe.
    private func revenueTopLevel(_ args: [String: Any]?) -> [String: Any] {
        var top: [String: Any] = [
            "revenue": args?["price"] as? Double ?? 0.0,
            "currency": args?["currency"] as? String ?? "USD",
        ]
        if let txn = args?["transactionId"] as? String { top["transaction_id"] = txn }
        if let product = args?["productId"] as? String { top["product_id"] = product }
        if let dedup = args?["deduplicationId"] as? String { top["deduplication_id"] = dedup }
        return top
    }

    /// Store receipt fields (kept in props; used for server-side verification).
    private func purchaseProps(_ args: [String: Any]?) -> [String: Any] {
        var props: [String: Any] = [
            "product_id": args?["productId"] as? String ?? "",
            "price": args?["price"] as? Double ?? 0.0,
            "currency": args?["currency"] as? String ?? "USD",
        ]
        if let receipt = args?["receiptData"] as? String { props["receipt_data"] = receipt }
        if let t = args?["purchaseToken"] as? String { props["purchase_token"] = t }
        if let o = args?["orderId"] as? String { props["order_id"] = o }
        if let s = args?["signature"] as? String { props["signature"] = s }
        if let r = args?["salesRegion"] as? String { props["sales_region"] = r }
        return props
    }

    private func emitJsonEvent(_ name: String, _ props: [String: Any], _ topLevel: [String: Any]?) {
        if let data = try? JSONSerialization.data(withJSONObject: props),
           let json = String(data: data, encoding: .utf8) {
            trackEventInternal(eventName: name, propertiesJson: json, referral: nil, topLevel: topLevel)
        }
    }

    private func handleRequestIosTracking(result: @escaping FlutterResult) {
        #if canImport(AppTrackingTransparency)
        if #available(iOS 14, *) {
            ATTrackingManager.requestTrackingAuthorization { status in
                switch status {
                case .authorized:    result("authorized")
                case .denied:        result("denied")
                case .restricted:    result("restricted")
                case .notDetermined: result("not_determined")
                @unknown default:    result("not_determined")
                }
            }
            return
        }
        #endif
        result("unavailable")
    }

    private func handleUpdateConversionValue(args: [String: Any]?, result: @escaping FlutterResult) {
        let fineValue = args?["fineValue"] as? Int ?? 0
        let coarseValue = args?["coarseValue"] as? String
        let lockWindow = args?["lockWindow"] as? Bool ?? false

        if #available(iOS 16.1, *) {
            var coarse: SKAdNetwork.CoarseConversionValue = .low
            if coarseValue == "medium" { coarse = .medium }
            else if coarseValue == "high" { coarse = .high }
            SKAdNetwork.updatePostbackConversionValue(fineValue, coarseValue: coarse, lockWindow: lockWindow) { error in
                if let error = error {
                    result("{\"success\":false,\"error\":\"\(error.localizedDescription)\"}")
                } else {
                    result("{\"success\":true,\"method\":\"SKAdNetwork4\"}")
                }
            }
            return
        }

        if #available(iOS 15.4, *) {
            SKAdNetwork.updatePostbackConversionValue(fineValue) { error in
                if let error = error {
                    result("{\"success\":false,\"error\":\"\(error.localizedDescription)\"}")
                } else {
                    result("{\"success\":true,\"method\":\"SKAdNetwork3\"}")
                }
            }
            return
        }

        if #available(iOS 14.0, *) {
            SKAdNetwork.registerAppForAdNetworkAttribution()
            SKAdNetwork.updateConversionValue(fineValue)
            result("{\"success\":true,\"method\":\"SKAdNetwork2\"}")
            return
        }

        result("{\"success\":false,\"error\":\"skan_not_available\"}")
    }

    private func handleGetInitialDeepLink(result: FlutterResult) {
        guard let urlString = UserDefaults.standard.string(forKey: "reflect_launch_url"),
              let url = URL(string: urlString) else {
            result(nil)
            return
        }
        var dl: [String: Any] = ["url": url.absoluteString, "path": url.path, "isDeferred": false]
        var params: [String: String] = [:]
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let queryItems = comps.queryItems {
            for item in queryItems { params[item.name] = item.value ?? "" }
        }
        dl["params"] = params
        // Insert only when present — boxing a nil Optional into [String: Any]
        // makes the dict invalid JSON, so JSONSerialization would throw and the
        // whole deep link would be silently dropped. Dart reads these as String?.
        if let c = params["click_id"] { dl["clickId"] = c }
        if let c = params["campaign"] { dl["campaign"] = c }
        if let p = params["partner"]  { dl["partner"] = p }
        if let data = try? JSONSerialization.data(withJSONObject: dl),
           let json = String(data: data, encoding: .utf8) {
            result(json)
        } else { result(nil) }
    }

    private func handleDeleteUserData(result: @escaping FlutterResult) {
        queue.addOperation { [weak self] in
            guard let self = self else { result(false); return }
            var body: [String: Any] = ["app_key": self.appKey, "install_uuid": self.installUuid]
            if let uid = self.userId { body["user_id"] = uid }
            guard let bodyData = try? JSONSerialization.data(withJSONObject: body),
                  let url = URL(string: "\(self.baseUrl)/privacy/delete") else {
                DispatchQueue.main.async { result(false) }
                return
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
            request.timeoutInterval = 10
            let task = URLSession.shared.dataTask(with: request) { _, response, _ in
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                UserDefaults.standard.removeObject(forKey: "reflect_install_uuid")
                UserDefaults.standard.removeObject(forKey: "reflect_attribution_json")
                self.userId = nil
                self.userProperties = nil
                self.pushToken = nil
                self.externalDeviceId = nil
                self.globalLock.lock()
                self.globalProperties.removeAll()
                self.globalLock.unlock()
                DispatchQueue.main.async { result(code >= 200 && code < 300) }
            }
            task.resume()
        }
    }

    // MARK: - Event Tracking

    private func trackEventInternal(eventName: String, propertiesJson: String?, referral: [String: Any]?,
                                    topLevel: [String: Any]? = nil) {
        if !initialized { return }
        queue.addOperation { [weak self] in
            guard let self = self else { return }
            var payload: [String: Any] = [
                "app_key": self.appKey,
                "event_name": eventName,
                "event_id": UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                "event_ts_ms": Int64(Date().timeIntervalSince1970 * 1000),
                "install_uuid": self.installUuid,
                "sdk_version": ReflectPlugin.sdkVersion,
                "platform": "ios",
                "environment": self.environment,
                "is_foreground": self.isForegroundState,
                "consent_state": self.consentState
            ]
            if self.ffCoppa { payload["ff_coppa"] = true }
            if let tps = self.thirdPartySharing { payload["third_party_sharing"] = tps.boolValue }
            if let att = self.attStatusString() { payload["att_status"] = att }
            if let v = self.appVersionName() { payload["app_version"] = v }
            if let userId = self.userId { payload["user_id"] = userId }
            if let token = self.pushToken { payload["push_token"] = token }
            if let ext = self.externalDeviceId { payload["external_device_id"] = ext }
            // Promoted top-level fields (revenue/currency/transaction_id/...).
            if let topLevel = topLevel { for (k, v) in topLevel { payload[k] = v } }

            payload["device"] = self.buildDevice()
            if let referral = referral { payload["referral"] = referral }

            var merged: [String: Any] = [:]
            self.globalLock.lock()
            for (k, v) in self.globalProperties { merged[k] = v }
            self.globalLock.unlock()
            if let json = propertiesJson,
               let data = json.data(using: .utf8),
               let props = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                for (k, v) in props { merged[k] = v }
            }
            if !merged.isEmpty { payload["properties"] = merged }
            if let userProps = self.userProperties { payload["user_properties"] = userProps }

            if let data = try? JSONSerialization.data(withJSONObject: payload),
               let json = String(data: data, encoding: .utf8) {
                self.enqueue(json)
            }
        }
    }

    // MARK: - Durable event queue (persist → drain → retry)

    private func queueFileURL() -> URL? {
        let fm = FileManager.default
        guard let dir = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent(ReflectPlugin.queueFileName)
    }

    private func loadQueue() {
        guard let url = queueFileURL(),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        queueLock.lock()
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            eventQueue.append(String(line))
        }
        queueLock.unlock()
    }

    /// Caller MUST hold queueLock.
    private func persistQueueLocked() {
        guard let url = queueFileURL() else { return }
        let text = eventQueue.joined(separator: "\n")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func enqueue(_ payload: String) {
        queueLock.lock()
        eventQueue.append(payload)
        while eventQueue.count > ReflectPlugin.maxQueue { eventQueue.removeFirst() }
        persistQueueLocked()
        queueLock.unlock()
        scheduleDrain(0)
    }

    private func scheduleDrain(_ delayMs: Int64) {
        let deadline = DispatchTime.now() + .milliseconds(Int(delayMs))
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: deadline) { [weak self] in
            self?.drain()
        }
    }

    private func beginSending() -> Bool {
        sendLock.lock(); defer { sendLock.unlock() }
        if sending { return false }
        sending = true
        return true
    }
    private func endSending() { sendLock.lock(); sending = false; sendLock.unlock() }

    // Runs on a background dispatch queue (via scheduleDrain), decoupled from the
    // event-build OperationQueue. beginSending() keeps exactly one in flight.
    private func drain() {
        if !initialized { return }
        if !beginSending() { return }
        var releaseGuard = true
        defer { if releaseGuard { endSending() } }
        while true {
            queueLock.lock()
            let head = eventQueue.first
            queueLock.unlock()
            guard let payload = head else { break }
            switch postBatch(payload) {
            case .success, .drop:
                queueLock.lock()
                if !eventQueue.isEmpty { eventQueue.removeFirst() }
                persistQueueLocked()
                queueLock.unlock()
                drainBackoffMs = 0
            case .retry:
                drainBackoffMs = nextBackoff(drainBackoffMs, lastRetryAfterMs)
                endSending()            // release before scheduling the retry
                releaseGuard = false
                scheduleDrain(drainBackoffMs)
                return
            }
        }
    }

    private func nextBackoff(_ current: Int64, _ retryAfter: Int64) -> Int64 {
        if retryAfter > 0 { return min(retryAfter, ReflectPlugin.maxBackoffMs) }
        let base = current <= 0 ? ReflectPlugin.baseBackoffMs : min(current * 2, ReflectPlugin.maxBackoffMs)
        let jitter = Int64(Double(base) * (0.5 + Double.random(in: 0...0.5)))
        return max(jitter, ReflectPlugin.baseBackoffMs)
    }

    /// POST one event and classify: success=2xx (delete), drop=permanent 4xx
    /// (malformed → delete), retry=429/408/5xx/network/timeout (keep + backoff,
    /// honoring Retry-After). Blocks the calling background op via a semaphore.
    private func postBatch(_ payload: String) -> SendResult {
        lastRetryAfterMs = 0
        guard let url = URL(string: "\(baseUrl)/event/batch"),
              let body = payload.data(using: .utf8) else { return .drop }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("flutter", forHTTPHeaderField: "X-Reflect-Platform")
        request.setValue(ReflectPlugin.sdkVersion, forHTTPHeaderField: "X-Reflect-Sdk")
        request.httpBody = body
        request.timeoutInterval = 15
        var outcome: SendResult = .retry
        let sem = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: request) { [weak self] _, response, error in
            defer { sem.signal() }
            if error != nil { outcome = .retry; return }
            guard let http = response as? HTTPURLResponse else { outcome = .retry; return }
            let code = http.statusCode
            if code == 429 || code == 503 {
                self?.lastRetryAfterMs = self?.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After")) ?? 0
            }
            switch code {
            case 200..<300: outcome = .success
            case 408, 429, 500..<600: outcome = .retry
            case 400..<500: outcome = .drop
            default: outcome = .retry
            }
        }
        task.resume()
        sem.wait()
        return outcome
    }

    private func parseRetryAfter(_ header: String?) -> Int64 {
        guard let h = header?.trimmingCharacters(in: .whitespaces), let secs = Int64(h) else { return 0 }
        return min(secs * 1000, ReflectPlugin.maxBackoffMs)
    }

    private func registerConnectivityDrain() {
        #if canImport(Network)
        if pathMonitorStarted { return }
        pathMonitorStarted = true
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            if path.status == .satisfied {
                self?.drainBackoffMs = 0
                self?.scheduleDrain(0)   // connectivity returned — drain now
            }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
        #endif
    }

    // MARK: - Server-resolved data: deferred deep link + attribution (mirrors Unity)

    /// Resolve a deferred deep link via POST /deeplink/resolve. Emits the
    /// resolved link on the onDeepLink stream with isDeferred = true.
    private func resolveDeferredDeepLink() {
        let bodyDict: [String: Any] = ["app_key": appKey, "install_uuid": installUuid]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyDict),
              let body = String(data: bodyData, encoding: .utf8) else { return }
        let sig = (signingSecret?.isEmpty == false) ? hmacHex(body, signingSecret!) : nil
        guard let resp = httpJson("\(baseUrl)/deeplink/resolve", "POST", body, sig),
              let data = resp.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let path = obj["deep_link_path"] as? String, !path.isEmpty else { return }

        var params: [String: String] = [:]
        if let p = obj["deep_link_params"] as? [String: Any] {
            for (k, v) in p { params[k] = "\(v)" }
        }
        var map: [String: Any] = ["url": path, "path": path, "isDeferred": true, "params": params]
        if let c = params["click_id"] { map["clickId"] = c }
        if let c = params["campaign"] { map["campaign"] = c }
        if let pr = params["partner"] { map["partner"] = pr }
        emitDeepLink(map)
    }

    /// Poll GET /attribution/check (HMAC-signed query) once per session. On a
    /// newer attribution row, persist it (so getAttribution works) + the
    /// watermark, and push onAttributionChanged. Needs signingSecret.
    private func attributionCheck() {
        guard let secret = signingSecret, !secret.isEmpty else { return }
        let encoded = installUuid.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? installUuid
        let query = "install_uuid=\(encoded)&since=\(lastAttributionCheckMs)"
        guard let resp = httpJson("\(baseUrl)/attribution/check?\(query)", "GET", nil, hmacHex(query, secret)),
              let data = resp.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (obj["changed"] as? Bool) == true,
              let d = obj["data"] as? [String: Any] else { return }

        let attributedAt = (d["attributed_at_ms"] as? Int64) ?? Int64((d["attributed_at_ms"] as? Double) ?? 0)
        if attributedAt > lastAttributionCheckMs {
            lastAttributionCheckMs = attributedAt
            UserDefaults.standard.set(Int(attributedAt), forKey: "reflect_attr_watermark")
        }

        // Map server fields → AttributionData keys (type/partner/campaign/clickId).
        var map: [String: Any] = [:]
        if let t = d["attribution_type"] as? String { map["type"] = t }
        if let p = d["partner_slug"] as? String { map["partner"] = p }
        if let c = d["campaign_name"] as? String { map["campaign"] = c }
        if let ci = d["click_id"] as? String { map["clickId"] = ci }

        if let pdata = try? JSONSerialization.data(withJSONObject: map),
           let pstr = String(data: pdata, encoding: .utf8) {
            UserDefaults.standard.set(pstr, forKey: "reflect_attribution_json")
        }
        emitAttribution(map)
    }

    private func emitDeepLink(_ map: [String: Any]) {
        DispatchQueue.main.async {
            if let sink = self.deepLinkSink { sink(map) } else { self.pendingDeferredDeepLink = map }
        }
    }

    private func emitAttribution(_ map: [String: Any]) {
        DispatchQueue.main.async {
            if let sink = self.attributionHandler.sink { sink(map) } else { self.attributionHandler.pending = map }
        }
    }

    /// GET/POST JSON, blocking via semaphore on the calling background queue.
    /// Returns the response body on 2xx, else nil.
    private func httpJson(_ urlStr: String, _ method: String, _ body: String?, _ signature: String?) -> String? {
        guard let url = URL(string: urlStr) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(ReflectPlugin.sdkVersion, forHTTPHeaderField: "X-Reflect-Sdk")
        if !appKey.isEmpty { req.setValue(appKey, forHTTPHeaderField: "X-Reflect-App-Key") }
        if let s = signature { req.setValue(s, forHTTPHeaderField: "X-Reflect-Signature") }
        if let b = body { req.httpBody = b.data(using: .utf8) }
        req.timeoutInterval = 15
        var out: String?
        let sem = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: req) { data, response, _ in
            defer { sem.signal() }
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode), let data = data else { return }
            out = String(data: data, encoding: .utf8)
        }
        task.resume()
        sem.wait()
        return out
    }

    private func hmacHex(_ data: String, _ secret: String) -> String {
        let key = SymmetricKey(data: Data(secret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(data.utf8), using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Device snapshot

    private func buildDevice() -> [String: Any] {
        // hardwareModel()/uname + Locale/TimeZone/Bundle are thread-safe; the
        // UIKit-derived values come from the main-thread snapshot (snapshotUIKit).
        var device: [String: Any] = [
            "os": "ios",
            "os_version": snapSystemVersion,
            "device_model": hardwareModel(),
            "device_manufacturer": "Apple",
            "device_brand": "Apple",
            "device_type": snapDeviceType,
            "locale": Locale.current.identifier,
            "language": Locale.current.languageCode ?? "",
            "timezone": TimeZone.current.identifier,
            "tz_offset_min": TimeZone.current.secondsFromGMT() / 60,
            "is_emulator": isSimulator(),
            "screen_width": snapScreenW,
            "screen_height": snapScreenH,
            "screen_density": snapScreenDensityDpi,   // DPI (scale*160), matches the rest of the fleet
            "total_ram_mb": Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024)),
        ]
        if let region = Locale.current.regionCode { device["country"] = region }
        #if canImport(CoreTelephony)
        // mcc/mnc where still exposed (deprecated iOS 16+, returns 65535 then).
        if let carrier = CTTelephonyNetworkInfo().subscriberCellularProvider {
            if let name = carrier.carrierName, !name.isEmpty { device["carrier"] = name }
            if let mcc = carrier.mobileCountryCode, mcc != "65535" { device["mcc"] = mcc }
            if let mnc = carrier.mobileNetworkCode, mnc != "65535" { device["mnc"] = mnc }
        }
        #endif

        if let info = Bundle.main.infoDictionary {
            if let v = info["CFBundleShortVersionString"] as? String { device["app_version"] = v }
            if let b = info["CFBundleVersion"] as? String { device["app_version_code"] = Int(b) ?? b }
        }
        if let bundleId = Bundle.main.bundleIdentifier { device["app_bundle_id"] = bundleId }
        device["install_source"] = "app_store"

        // IDFA from the main-thread snapshot (refreshIdfa); never read ATT /
        // ASIdentifierManager off-thread here.
        if advertisingConsent, consentState != "denied", let idfa = snapIdfa {
            device["idfa"] = idfa
        }
        // idfv is a quasi-identifier — suppress on consent denial.
        if consentState != "denied", let idfv = snapIdfv {
            device["idfv"] = idfv
        }
        return device
    }

    /// Hardware identifier, e.g. "iPhone15,2" — richer than UIDevice.model
    /// ("iPhone"), matching what Adjust/MMPs collect for device targeting.
    private func hardwareModel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let id = mirror.children.reduce("") { acc, el in
            guard let value = el.value as? Int8, value != 0 else { return acc }
            return acc + String(UnicodeScalar(UInt8(value)))
        }
        return id.isEmpty ? UIDevice.current.model : id
    }

    private func isSimulator() -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    // MARK: - Helpers

    private func appVersionName() -> String? {
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    /// ATT status as a wire string — returns the value cached on the main thread
    /// (snapshotUIKit + didBecomeActive), never reading ATT off-thread.
    private func attStatusString() -> String? { return cachedAttStatus }

    /// Read the (main-thread-only) UIKit/ATT values once and cache them so the
    /// background buildDevice never touches UIKit off-thread (UB / stale 0s).
    private func snapshotUIKit() {
        let bounds = UIScreen.main.bounds.size
        let scale = UIScreen.main.scale
        snapScreenW = Int(bounds.width * scale)
        snapScreenH = Int(bounds.height * scale)
        snapScreenDensityDpi = Int(scale * 160)
        snapDeviceType = UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone"
        snapSystemVersion = UIDevice.current.systemVersion
        snapIdfv = UIDevice.current.identifierForVendor?.uuidString
        uikitSnapshotted = true
        refreshAttStatus()
        refreshIdfa()
    }

    /// IDFA read on the main thread (ATT/ASIdentifierManager are read here, never
    /// in the background buildDevice). Refreshed on each activation since ATT auth
    /// can change after the prompt. buildDevice still gates on advertisingConsent.
    private func refreshIdfa() {
        if #available(iOS 14, *) {
            #if canImport(AppTrackingTransparency)
            snapIdfa = (ATTrackingManager.trackingAuthorizationStatus == .authorized)
                ? ASIdentifierManager.shared().advertisingIdentifier.uuidString : nil
            #endif
        } else {
            snapIdfa = ASIdentifierManager.shared().isAdvertisingTrackingEnabled
                ? ASIdentifierManager.shared().advertisingIdentifier.uuidString : nil
        }
    }

    private func refreshAttStatus() {
        #if canImport(AppTrackingTransparency)
        if #available(iOS 14, *) {
            switch ATTrackingManager.trackingAuthorizationStatus {
            case .authorized:    cachedAttStatus = "authorized"
            case .denied:        cachedAttStatus = "denied"
            case .restricted:    cachedAttStatus = "restricted"
            case .notDetermined: cachedAttStatus = "not_determined"
            @unknown default:    cachedAttStatus = "not_determined"
            }
        }
        #endif
    }

    private func nowMs() -> Int64 { return Int64(Date().timeIntervalSince1970 * 1000) }

    // MARK: - Session manager (feeds aggregates_sessions)

    private func startSession() {
        sessionCount += 1
        UserDefaults.standard.set(Int(sessionCount), forKey: "reflect_session_count")
        sessionStartMs = nowMs()
        emitJsonEvent("session_start", ["session_count": sessionCount], nil)
    }

    private func endSession() {
        if sessionStartMs <= 0 { return }
        let lengthMs = nowMs() - sessionStartMs
        sessionStartMs = 0
        emitJsonEvent("session_end", ["session_length_ms": lengthMs, "session_count": sessionCount], nil)
    }

    /// Foreground/background observers drive both is_foreground and the session
    /// manager. ATT status is refreshed on each activation (it changes after the
    /// ATT prompt). Observers registered once at init on the main thread.
    private func registerForegroundObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isForegroundState = true
            self.refreshAttStatus()
            self.refreshIdfa()
            let now = self.nowMs()
            if self.lastBackgroundMs > 0 && now - self.lastBackgroundMs > Int64(ReflectPlugin.sessionGapMs) {
                self.startSession()
            } else if self.sessionStartMs <= 0 {
                self.sessionStartMs = now   // brief switch — continue active stint
            }
        }
        nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.isForegroundState = false
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isForegroundState = false
            self.endSession()
            self.lastBackgroundMs = self.nowMs()
        }
    }

    private func getOrCreateInstallUuid() -> String {
        let defaults = UserDefaults.standard
        if let uuid = defaults.string(forKey: "reflect_install_uuid") { return uuid }
        let uuid = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        defaults.set(uuid, forKey: "reflect_install_uuid")
        return uuid
    }

    private func log(_ msg: String) {
        if debug { print("[Reflect] \(msg)") }
    }
}
