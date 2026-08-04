/// Reflect SDK types for Flutter.
library;

/// Configuration for initializing the Reflect SDK.
class ReflectConfig {
  /// Your app's unique key (from the Reflect admin panel).
  final String appKey;

  /// Company key for multi-tenant setups. Optional.
  final String? companyKey;

  /// Override the default ingestion endpoint.
  final String? baseUrl;

  /// Enable debug logging. Default: false in release, true in debug.
  final bool? debug;

  /// If true, SDK won't collect IDFA/GAID until setAdvertisingConsent(true).
  final bool requireAdvertisingConsent;

  /// Fail-closed GDPR posture: when true and no consent is stored yet, the SDK
  /// starts in the "denied" state. Measurement events are dropped rather than
  /// queued, identifiers are not collected, and nothing is transmitted until
  /// [Reflect.setConsent](true). Default false (open).
  final bool requireConsent;

  /// "production" (default) or "sandbox". Sandbox events are excluded from
  /// billing/revenue server-side — use it for QA/test builds.
  final String? environment;

  /// Mark the app as child-directed (COPPA). Sets the `ff_coppa` flag on every
  /// event so the server can apply child-privacy handling.
  final bool coppaCompliant;

  /// China-market only (Android): collect IMEI/MEID. OPT-IN. Requires the host
  /// app to add the `READ_PHONE_STATE` permission and is blocked by the OS on
  /// Android 10+ for normal apps. Privacy-sensitive — leave false unless you
  /// ship to Chinese stores and have declared it. Adjust parity: AdjustImei.
  /// New-session inactivity threshold in seconds (default 1800 = 30 min). A
  /// foreground after a longer background starts a fresh session.
  final int? sessionThresholdSeconds;

  /// Opt in to LinkMe: read the clipboard ONCE on first launch and, if it holds
  /// an http(s) URL, route it as a deferred deep link (improves deferred match).
  /// Off by default — clipboard reads trigger an OS paste notification.
  final bool linkMeEnabled;

  final bool collectImei;

  /// China-market only (Android): collect OAID via the MSA SDK. OPT-IN.
  /// No-ops unless the `com.bun.miitmdid` SDK is bundled by the host app.
  /// Adjust parity: AdjustOaid.
  final bool collectOaid;

  /// App secret (the app's `hmac_secret`). Required for default/shared_hmac apps.
  /// When set, the SDK HMAC-signs
  /// every event batch and posts to the AUTHENTICATED `/event` endpoint (matching
  /// the Unity SDK), and signs attribution lookups (`/attribution/check`). WITHOUT
  /// it, events post unsigned to `/event/batch`; that fallback works only when
  /// the server app is explicitly configured as `legacy_unsigned`, and install
  /// attribution can't be
  /// surfaced back via [Reflect.onAttributionChanged] / [Reflect.getAttribution]
  /// (deferred deep links still work). Treat as a secret — never commit it.
  final String? signingSecret;

  /// Automatically capture uncaught Dart/Flutter errors as a `_crash` event
  /// (mirrors the Unity SDK). Default: true. Chains any existing error handler.
  final bool captureCrashes;

  /// Max events per HTTP request (Unity BatchSize, default 50). Omit → 50.
  final int? batchSize;

  /// Max events held on-device before the oldest are dropped (default 1000).
  final int? maxQueueSize;

  /// Backstop (seconds) after which `app_install` fires even if device/referrer
  /// collection stalls (Unity default 5). Omit → the platform default.
  final int? installEventTimeoutSeconds;

  /// Periodic-flush cadence in seconds (Unity default 30). A backstop that drains
  /// the queue even with no new events; the SDK still flushes on enqueue + reconnect.
  final int? flushIntervalSeconds;

  /// Auto-resolve a deferred deep link on first launch (default true). Set false
  /// to skip the first-launch `/deeplink/resolve` round-trip.
  final bool? autoResolveDeferredDeepLink;

  /// iOS only: auto-arm SKAdNetwork (register + conversion-value 0) on first
  /// launch (default true). No-op on Android.
  final bool? autoRegisterSkan;

  /// iOS only: automatically present the ATT prompt on launch (default false —
  /// the host app normally controls prompt timing). No-op on Android.
  final bool? autoRequestIosTracking;

  /// Auto-fire `app_open` + session_start/end tracking (default true). Set false
  /// to take manual control of session/open events. `app_install` still fires.
  final bool? autoSessionTracking;

  /// Size of the client-side LRU window that suppresses duplicate events by their
  /// `deduplicationId` before they're queued (Unity default 10). 0 disables.
  final int? eventDeduplicationIdsMaxSize;

  const ReflectConfig({
    required this.appKey,
    this.companyKey,
    this.baseUrl,
    this.debug,
    this.requireAdvertisingConsent = false,
    this.requireConsent = false,
    this.environment,
    this.coppaCompliant = false,
    this.collectImei = false,
    this.collectOaid = false,
    this.linkMeEnabled = false,
    this.sessionThresholdSeconds,
    this.signingSecret,
    this.captureCrashes = true,
    this.initialConsent,
    this.batchSize,
    this.maxQueueSize,
    this.installEventTimeoutSeconds,
    this.flushIntervalSeconds,
    this.autoResolveDeferredDeepLink,
    this.autoRegisterSkan,
    this.autoRequestIosTracking,
    this.autoSessionTracking,
    this.eventDeduplicationIdsMaxSize,
  });

  /// Consent state to apply before the first measurement can run — "granted" |
  /// "denied". When denied, measurement events are dropped and identifiers such
  /// as android_id / app_set_id / idfv / ad-id are not collected until a later
  /// grant. Use it for CMP-gated apps. Defaults to "granted".
  final String? initialConsent;

  Map<String, dynamic> toJson() => {
        'appKey': appKey,
        'companyKey': companyKey,
        'baseUrl': baseUrl,
        'debug': debug,
        'requireAdvertisingConsent': requireAdvertisingConsent,
        'requireConsent': requireConsent,
        'environment': environment,
        'coppaCompliant': coppaCompliant,
        'linkMeEnabled': linkMeEnabled,
        if (sessionThresholdSeconds != null)
          'sessionThresholdSeconds': sessionThresholdSeconds,
        'collectImei': collectImei,
        'collectOaid': collectOaid,
        'signingSecret': signingSecret,
        'initialConsent': initialConsent,
        if (batchSize != null) 'batchSize': batchSize,
        if (maxQueueSize != null) 'maxQueueSize': maxQueueSize,
        if (installEventTimeoutSeconds != null)
          'installEventTimeoutSeconds': installEventTimeoutSeconds,
        if (flushIntervalSeconds != null)
          'flushIntervalSeconds': flushIntervalSeconds,
        if (autoResolveDeferredDeepLink != null)
          'autoResolveDeferredDeepLink': autoResolveDeferredDeepLink,
        if (autoSessionTracking != null)
          'autoSessionTracking': autoSessionTracking,
        if (autoRegisterSkan != null) 'autoRegisterSkan': autoRegisterSkan,
        if (autoRequestIosTracking != null)
          'autoRequestIosTracking': autoRequestIosTracking,
        if (eventDeduplicationIdsMaxSize != null)
          'eventDeduplicationIdsMaxSize': eventDeduplicationIdsMaxSize,
      };
}

/// Revenue event parameters.
class RevenueParams {
  /// Revenue amount (e.g., 4.99).
  final double amount;

  /// ISO 4217 currency code (e.g., "USD").
  final String currency;

  /// Receipt or transaction ID for validation.
  final String? transactionId;

  /// Product identifier.
  final String? productId;

  /// "purchase" | "subscription" | "ad_revenue".
  final String? revenueType;

  const RevenueParams({
    required this.amount,
    required this.currency,
    this.transactionId,
    this.productId,
    this.revenueType,
  });

  Map<String, dynamic> toJson() => {
        'amount': amount,
        'currency': currency,
        'transactionId': transactionId,
        'productId': productId,
        'revenueType': revenueType,
      };
}

/// Purchase event parameters.
class PurchaseParams {
  final String productId;
  final double price;
  final String currency;
  final String? transactionId;
  final String? receiptData;

  /// Google Play purchase token (required for Play server-side verification).
  final String? purchaseToken;

  /// Google Play order id / App Store original transaction id.
  final String? orderId;

  /// Play purchase signature / receipt signature.
  final String? signature;

  /// App Store sales region (price region) — needed for correct FX of revenue.
  final String? salesRegion;

  /// Stable id to deduplicate retries of the same logical purchase server-side.
  final String? deduplicationId;

  final Map<String, dynamic>? extraProperties;

  const PurchaseParams({
    required this.productId,
    required this.price,
    required this.currency,
    this.transactionId,
    this.receiptData,
    this.purchaseToken,
    this.orderId,
    this.signature,
    this.salesRegion,
    this.deduplicationId,
    this.extraProperties,
  });

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'price': price,
        'currency': currency,
        'transactionId': transactionId,
        'receiptData': receiptData,
        'purchaseToken': purchaseToken,
        'orderId': orderId,
        'signature': signature,
        'salesRegion': salesRegion,
        'deduplicationId': deduplicationId,
        'extraProperties': extraProperties,
      };
}

/// Subscription event parameters.
class SubscriptionParams {
  final String productId;
  final double price;
  final String currency;
  final String? transactionId;
  final bool isTrial;
  final String? receiptData;
  final String? purchaseToken;
  final String? orderId;
  final String? signature;
  final String? salesRegion;
  final String? deduplicationId;
  final Map<String, dynamic>? extraProperties;

  const SubscriptionParams({
    required this.productId,
    required this.price,
    required this.currency,
    this.transactionId,
    this.isTrial = false,
    this.receiptData,
    this.purchaseToken,
    this.orderId,
    this.signature,
    this.salesRegion,
    this.deduplicationId,
    this.extraProperties,
  });

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'price': price,
        'currency': currency,
        'transactionId': transactionId,
        'isTrial': isTrial,
        'receiptData': receiptData,
        'purchaseToken': purchaseToken,
        'orderId': orderId,
        'signature': signature,
        'salesRegion': salesRegion,
        'deduplicationId': deduplicationId,
        'extraProperties': extraProperties,
      };
}

/// Ad-revenue (mediation) parameters — fires an `_ad_impression` event.
class AdRevenueParams {
  /// Mediation source, e.g. "applovin_max", "admob", "ironsource".
  final String source;
  final double revenue;
  final String currency;
  final String? adNetwork;
  final String? adUnit;
  final String? adPlacement;
  final int? impressions;

  /// Ad format / type, e.g. "banner", "interstitial", "rewarded" (Unity parity).
  final String? adFormat;

  /// Revenue precision as reported by the mediation SDK, e.g. "exact",
  /// "estimated", "publisher_defined", "undefined" (Unity parity).
  final String? precision;

  const AdRevenueParams({
    required this.source,
    required this.revenue,
    required this.currency,
    this.adNetwork,
    this.adUnit,
    this.adPlacement,
    this.impressions,
    this.adFormat,
    this.precision,
  });

  Map<String, dynamic> toJson() => {
        'source': source,
        'revenue': revenue,
        'currency': currency,
        'adNetwork': adNetwork,
        'adUnit': adUnit,
        'adPlacement': adPlacement,
        'impressions': impressions,
        'adFormat': adFormat,
        'precision': precision,
      };
}

/// Deep link data received on app open.
class DeepLinkData {
  final String url;
  final String? path;
  final Map<String, String> params;
  final String? clickId;
  final String? campaign;
  final String? partner;
  final bool isDeferred;

  const DeepLinkData({
    required this.url,
    this.path,
    this.params = const {},
    this.clickId,
    this.campaign,
    this.partner,
    this.isDeferred = false,
  });

  factory DeepLinkData.fromJson(Map<String, dynamic> json) {
    // Platform channels deliver nested maps as Map<Object?, Object?>, not
    // Map<String, dynamic> — convert defensively rather than hard-casting.
    final rawParams = json['params'];
    return DeepLinkData(
      url: json['url'] as String? ?? '',
      path: json['path'] as String?,
      params: rawParams is Map
          ? rawParams.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''))
          : const {},
      clickId: json['clickId'] as String?,
      campaign: json['campaign'] as String?,
      partner: json['partner'] as String?,
      isDeferred: json['isDeferred'] as bool? ?? false,
    );
  }
}

/// Conversion value update result (SKAN).
class ConversionValueResult {
  final bool success;
  final String? error;
  final String? method;

  const ConversionValueResult({
    required this.success,
    this.error,
    this.method,
  });

  factory ConversionValueResult.fromJson(Map<String, dynamic> json) {
    return ConversionValueResult(
      success: json['success'] as bool? ?? false,
      error: json['error'] as String?,
      method: json['method'] as String?,
    );
  }
}

/// Outcome of a server-side purchase receipt verification (Unity parity:
/// ReflectVerificationStatus — Unknown=0, Verified=1, NotVerified=2, Failed=3).
enum ReflectVerificationStatus { unknown, verified, notVerified, failed }

extension ReflectVerificationStatusName on ReflectVerificationStatus {
  /// The capitalized Unity enum name, used to stamp the `verification_status`
  /// prop on the tracked purchase (matches Unity exactly).
  String get unityName {
    switch (this) {
      case ReflectVerificationStatus.verified:
        return 'Verified';
      case ReflectVerificationStatus.notVerified:
        return 'NotVerified';
      case ReflectVerificationStatus.failed:
        return 'Failed';
      case ReflectVerificationStatus.unknown:
        return 'Unknown';
    }
  }
}

/// Result of [Reflect.verifyPurchase] / [Reflect.verifyAndTrackPurchase].
/// Mirrors Unity's ReflectVerificationResult (Status / Code / Message).
class ReflectVerificationResult {
  final ReflectVerificationStatus status;
  final int code;
  final String message;

  const ReflectVerificationResult(this.status, this.code, this.message);

  factory ReflectVerificationResult.fromMap(Map<dynamic, dynamic> m) {
    final s = m['status'] as String?;
    final status = s == 'verified'
        ? ReflectVerificationStatus.verified
        : s == 'not_verified'
            ? ReflectVerificationStatus.notVerified
            : s == 'failed'
                ? ReflectVerificationStatus.failed
                : ReflectVerificationStatus.unknown;
    return ReflectVerificationResult(
      status,
      (m['code'] as num?)?.toInt() ?? 0,
      (m['message'] as String?) ?? '',
    );
  }
}

/// Attribution data.
class AttributionData {
  final String? type;
  final String? partner;
  final String? campaign;
  final String? clickId;
  final String? adGroup;
  final String? creative;

  const AttributionData({
    this.type,
    this.partner,
    this.campaign,
    this.clickId,
    this.adGroup,
    this.creative,
  });

  factory AttributionData.fromJson(Map<String, dynamic> json) {
    return AttributionData(
      type: json['type'] as String?,
      partner: json['partner'] as String?,
      campaign: json['campaign'] as String?,
      clickId: json['clickId'] as String?,
      adGroup: json['adGroup'] as String?,
      creative: json['creative'] as String?,
    );
  }
}
