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

  const ReflectConfig({
    required this.appKey,
    this.companyKey,
    this.baseUrl,
    this.debug,
    this.requireAdvertisingConsent = false,
  });

  Map<String, dynamic> toJson() => {
        'appKey': appKey,
        'companyKey': companyKey,
        'baseUrl': baseUrl,
        'debug': debug,
        'requireAdvertisingConsent': requireAdvertisingConsent,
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

/// Deep link data received on app open.
class DeepLinkData {
  /// The full URL that opened the app.
  final String url;

  /// Parsed path (e.g., "/promo/summer").
  final String? path;

  /// Parsed query parameters.
  final Map<String, String> params;

  /// The click_id if this was a Reflect tracking link.
  final String? clickId;

  /// Campaign name from tracking link.
  final String? campaign;

  /// Partner slug from tracking link.
  final String? partner;

  /// Whether this is a deferred deep link (resolved after install).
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
  /// "deterministic" | "fingerprint" | "organic" | "san"
  final String? type;

  /// Partner slug (e.g., "meta", "tiktok").
  final String? partner;

  /// Campaign name.
  final String? campaign;

  /// Click ID.
  final String? clickId;

  /// Ad group name.
  final String? adGroup;

  /// Creative/ad name.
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
