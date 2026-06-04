import Flutter
import UIKit
import AdSupport

#if canImport(AppTrackingTransparency)
import AppTrackingTransparency
#endif

#if canImport(StoreKit)
import StoreKit
#endif

public class ReflectPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {

    private static let channelName = "com.reflect.sdk/channel"
    private static let deepLinkChannelName = "com.reflect.sdk/deep_links"

    private var appKey = ""
    private var companyKey: String?
    private var baseUrl = "https://api.reflect.cloud"
    private var debug = false
    private var initialized = false
    private var installUuid = ""
    private var userId: String?
    private var userProperties: [String: Any]?
    private var advertisingConsent = true
    private var deepLinkSink: FlutterEventSink?
    private let queue = OperationQueue()
    private var globalProperties: [String: Any] = [:]
    private let globalLock = NSLock()

    override init() {
        super.init()
        queue.maxConcurrentOperationCount = 1
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
        let deepLinkChannel = FlutterEventChannel(name: deepLinkChannelName, binaryMessenger: registrar.messenger())
        let instance = ReflectPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        deepLinkChannel.setStreamHandler(instance)
    }

    // MARK: - FlutterStreamHandler

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        deepLinkSink = events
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
            trackEventInternal(eventName: name, propertiesJson: props)
            result(nil)
        case "trackRevenue":
            handleTrackRevenue(args: args, result: result)
        case "trackPurchase":
            handleTrackPurchase(args: args, result: result)
        case "trackSubscription":
            handleTrackSubscription(args: args, result: result)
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
        case "setAdvertisingConsent":
            advertisingConsent = args?["granted"] as? Bool ?? true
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
            log("flush")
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

        if let url = args?["baseUrl"] as? String, !url.isEmpty {
            baseUrl = url
        }

        if args?["requireAdvertisingConsent"] as? Bool == true {
            advertisingConsent = false
        }

        installUuid = getOrCreateInstallUuid()
        initialized = true

        trackEventInternal(eventName: "app_open", propertiesJson: nil)
        log("Initialized — appKey=\(appKey) installUuid=\(installUuid)")
        result(nil)
    }

    private func handleTrackRevenue(args: [String: Any]?, result: FlutterResult) {
        if !initialized { result(nil); return }
        let amount = args?["amount"] as? Double ?? 0.0
        let currency = args?["currency"] as? String ?? "USD"
        var props: [String: Any] = ["revenue_amount": amount, "revenue_currency": currency]
        if let txn = args?["transactionId"] as? String { props["transaction_id"] = txn }
        if let product = args?["productId"] as? String { props["product_id"] = product }
        if let type = args?["revenueType"] as? String { props["revenue_type"] = type }
        if let data = try? JSONSerialization.data(withJSONObject: props),
           let json = String(data: data, encoding: .utf8) {
            trackEventInternal(eventName: "revenue", propertiesJson: json)
        }
        result(nil)
    }

    private func handleTrackPurchase(args: [String: Any]?, result: FlutterResult) {
        if !initialized { result(nil); return }
        var props: [String: Any] = [
            "product_id": args?["productId"] as? String ?? "",
            "price": args?["price"] as? Double ?? 0.0,
            "currency": args?["currency"] as? String ?? "USD",
        ]
        if let txn = args?["transactionId"] as? String { props["transaction_id"] = txn }
        if let receipt = args?["receiptData"] as? String { props["receipt_data"] = receipt }
        if let data = try? JSONSerialization.data(withJSONObject: props),
           let json = String(data: data, encoding: .utf8) {
            trackEventInternal(eventName: "purchase", propertiesJson: json)
        }
        result(nil)
    }

    private func handleTrackSubscription(args: [String: Any]?, result: FlutterResult) {
        if !initialized { result(nil); return }
        var props: [String: Any] = [
            "product_id": args?["productId"] as? String ?? "",
            "price": args?["price"] as? Double ?? 0.0,
            "currency": args?["currency"] as? String ?? "USD",
            "is_trial": args?["isTrial"] as? Bool ?? false,
        ]
        if let txn = args?["transactionId"] as? String { props["transaction_id"] = txn }
        if let receipt = args?["receiptData"] as? String { props["receipt_data"] = receipt }
        if let data = try? JSONSerialization.data(withJSONObject: props),
           let json = String(data: data, encoding: .utf8) {
            trackEventInternal(eventName: "subscribe", propertiesJson: json)
        }
        result(nil)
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
        dl["clickId"] = params["click_id"] as Any
        dl["campaign"] = params["campaign"] as Any
        dl["partner"] = params["partner"] as Any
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
                // Clear local data
                UserDefaults.standard.removeObject(forKey: "reflect_install_uuid")
                UserDefaults.standard.removeObject(forKey: "reflect_attribution_json")
                self.userId = nil
                self.userProperties = nil
                self.globalLock.lock()
                self.globalProperties.removeAll()
                self.globalLock.unlock()
                DispatchQueue.main.async { result(code >= 200 && code < 300) }
            }
            task.resume()
        }
    }

    // MARK: - Event Tracking

    private func trackEventInternal(eventName: String, propertiesJson: String?) {
        if !initialized { return }
        queue.addOperation { [weak self] in
            guard let self = self else { return }
            var payload: [String: Any] = [
                "app_key": self.appKey,
                "event_name": eventName,
                "event_id": UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                "event_ts_ms": Int64(Date().timeIntervalSince1970 * 1000),
                "install_uuid": self.installUuid,
                "sdk_version": "flutter-1.2.0",
                "platform": "ios"
            ]
            if let userId = self.userId { payload["user_id"] = userId }
            if let companyKey = self.companyKey { payload["company_key"] = companyKey }

            var device: [String: Any] = [
                "os": "ios",
                "os_version": UIDevice.current.systemVersion,
                "model": UIDevice.current.model,
                "locale": Locale.current.identifier,
                "timezone": TimeZone.current.identifier
            ]
            if self.advertisingConsent {
                if #available(iOS 14, *) {
                    #if canImport(AppTrackingTransparency)
                    if ATTrackingManager.trackingAuthorizationStatus == .authorized {
                        device["idfa"] = ASIdentifierManager.shared().advertisingIdentifier.uuidString
                    }
                    #endif
                } else {
                    if ASIdentifierManager.shared().isAdvertisingTrackingEnabled {
                        device["idfa"] = ASIdentifierManager.shared().advertisingIdentifier.uuidString
                    }
                }
            }
            if let idfv = UIDevice.current.identifierForVendor?.uuidString {
                device["idfv"] = idfv
            }
            payload["device"] = device

            // Merge global properties first, then event properties override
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

            self.sendEvent(payload: payload)
        }
    }

    private func sendEvent(payload: [String: Any]) {
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        guard let url = URL(string: "\(baseUrl)/event") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        request.timeoutInterval = 10
        let task = URLSession.shared.dataTask(with: request) { [weak self] _, response, _ in
            if let self = self, self.debug,
               let http = response as? HTTPURLResponse {
                self.log("Event sent: \(payload["event_name"] ?? "") → \(http.statusCode)")
            }
        }
        task.resume()
    }

    // MARK: - Helpers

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
