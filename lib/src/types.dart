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
  final bool collectImei;

  /// China-market only (Android): collect OAID via the MSA SDK. OPT-IN.
  /// No-ops unless the `com.bun.miitmdid` SDK is bundled by the host app.
  /// Adjust parity: AdjustOaid.
  final bool collectOaid;

  /// Optional app secret used to HMAC-sign attribution lookups
  /// (`/attribution/check`), mirroring the Unity SDK. WITHOUT it, install
  /// attribution can't be surfaced back to the app via [Reflect.onAttributionChanged]
  /// / [Reflect.getAttribution] (deferred deep links still work). Treat as a
  /// secret — never commit it to source control.
  final String? signingSecret;

  const ReflectConfig({
    required this.appKey,
    this.companyKey,
    this.baseUrl,
    this.debug,
    this.requireAdvertisingConsent = false,
    this.environment,
    this.coppaCompliant = false,
    this.collectImei = false,
    this.collectOaid = false,
    this.signingSecret,
    this.initialConsent,
  });

  /// Consent state to apply to the FIRST events (app_install / app_open) before
  /// `setConsent` can run — "granted" | "denied". When "denied", the SDK does
  /// not collect android_id / app_set_id / idfv / ad-id on those events. Use it
  /// for CMP-gated apps that default to denied. Defaults to "granted".
  final String? initialConsent;

  Map<String, dynamic> toJson() => {
        'appKey': appKey,
        'companyKey': companyKey,
        'baseUrl': baseUrl,
        'debug': debug,
        'requireAdvertisingConsent': requireAdvertisingConsent,
        'environment': environment,
        'coppaCompliant': coppaCompliant,
        'collectImei': collectImei,
        'collectOaid': collectOaid,
        'signingSecret': signingSecret,
        'initialConsent': initialConsent,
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

  const AdRevenueParams({
    required this.source,
    required this.revenue,
    required this.currency,
    this.adNetwork,
    this.adUnit,
    this.adPlacement,
    this.impressions,
  });

  Map<String, dynamic> toJson() => {
        'source': source,
        'revenue': revenue,
        'currency': currency,
        'adNetwork': adNetwork,
        'adUnit': adUnit,
        'adPlacement': adPlacement,
        'impressions': impressions,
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
    return DeepLinkData(
      url: json['url'] as String? ?? '',
      path: json['path'] as String?,
      params: (json['params'] as Map<String, dynamic>?)
              ?.map((k, v) => MapEntry(k, v.toString())) ??
          {},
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
