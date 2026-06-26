import 'dart:async';
import 'method_channel.dart';
import 'types.dart';

/// Main entry point for the Reflect SDK.
///
/// Call [Reflect.initialize] first, then use [trackEvent], [trackRevenue],
/// etc. to send data.
class Reflect {
  Reflect._();

  /// Initialize the Reflect SDK. Must be called once before any other calls.
  static Future<void> initialize(ReflectConfig config) =>
      ReflectMethodChannel.initialize(config);

  /// Track a named event with optional properties.
  static Future<void> trackEvent(
    String eventName, {
    Map<String, dynamic>? properties,
  }) =>
      ReflectMethodChannel.trackEvent(eventName, properties);

  /// Track a revenue event.
  static Future<void> trackRevenue(RevenueParams params) =>
      ReflectMethodChannel.trackRevenue(params);

  /// Track a purchase event with optional receipt data for validation.
  static Future<void> trackPurchase(PurchaseParams params) =>
      ReflectMethodChannel.trackPurchase(params);

  /// Track a subscription event with optional receipt data.
  static Future<void> trackSubscription(SubscriptionParams params) =>
      ReflectMethodChannel.trackSubscription(params);

  /// Track mediated ad revenue (AppLovin MAX / ironSource / AdMob, etc.).
  /// Fires an `_ad_impression` event that feeds the ad-revenue / eCPM reports.
  static Future<void> trackAdRevenue(AdRevenueParams params) =>
      ReflectMethodChannel.trackAdRevenue(params);

  /// Set the user ID for cross-device attribution.
  static Future<void> setUserId(String userId) =>
      ReflectMethodChannel.setUserId(userId);

  /// Clear the user ID (e.g., on logout).
  static Future<void> clearUserId() => ReflectMethodChannel.clearUserId();

  /// Set the user's raw email, attached to future events as `email`
  /// (omitted while consent is denied). The server hashes it — pass it raw.
  static Future<void> setEmail(String email) =>
      ReflectMethodChannel.setEmail(email);

  /// Clear the stored email (e.g., on logout).
  static Future<void> clearEmail() => ReflectMethodChannel.clearEmail();

  /// Set user-level properties that attach to all future events.
  static Future<void> setUserProperties(Map<String, dynamic> properties) =>
      ReflectMethodChannel.setUserProperties(properties);

  /// Set a global property merged into every event. Per-event props override.
  static Future<void> setGlobalProperty(String key, dynamic value) =>
      ReflectMethodChannel.setGlobalProperty(key, value);

  /// Remove a single global property.
  static Future<void> unsetGlobalProperty(String key) =>
      ReflectMethodChannel.unsetGlobalProperty(key);

  /// Remove all global properties.
  static Future<void> clearGlobalProperties() =>
      ReflectMethodChannel.clearGlobalProperties();

  /// Tag the current install with audience labels for segmentation.
  static Future<void> setAudience(List<String> tags) =>
      ReflectMethodChannel.setAudience(tags);

  /// Set the user's data-collection consent state ("granted" or "denied").
  /// The value is attached to every event as `consent_state`.
  static Future<void> setConsent(bool granted) =>
      ReflectMethodChannel.setConsent(granted);

  /// Returns the current consent state — "granted" or "denied".
  static String getConsent() => ReflectMethodChannel.getConsent();

  /// Grant or revoke advertising ID (IDFA/GAID) consent.
  static Future<void> setAdvertisingConsent(bool granted) =>
      ReflectMethodChannel.setAdvertisingConsent(granted);

  /// Set a customer-owned device identifier (attached as `external_device_id`).
  static Future<void> setExternalDeviceId(String externalDeviceId) =>
      ReflectMethodChannel.setExternalDeviceId(externalDeviceId);

  /// Opt the user in/out of partner data sharing (`third_party_sharing`).
  static Future<void> setThirdPartySharing(bool enabled) =>
      ReflectMethodChannel.setThirdPartySharing(enabled);

  /// Request iOS App Tracking Transparency (ATT) permission.
  /// Returns status: "authorized", "denied", "restricted",
  /// "not_determined", or "unavailable" (on Android).
  static Future<String> requestIosTracking() =>
      ReflectMethodChannel.requestIosTracking();

  /// Get the persistent install UUID assigned by Reflect.
  static Future<String> getInstallUuid() =>
      ReflectMethodChannel.getInstallUuid();

  /// Get the current attribution data. Returns null if not yet attributed.
  static Future<AttributionData?> getAttribution() =>
      ReflectMethodChannel.getAttribution();

  /// Update the SKAN conversion value (iOS only, no-op on Android).
  static Future<ConversionValueResult> updateConversionValue(
    int fineValue, {
    String? coarseValue,
    bool lockWindow = false,
  }) =>
      ReflectMethodChannel.updateConversionValue(
        fineValue,
        coarseValue: coarseValue,
        lockWindow: lockWindow,
      );

  /// Get the deep link that opened the app (if any).
  static Future<DeepLinkData?> getInitialDeepLink() =>
      ReflectMethodChannel.getInitialDeepLink();

  /// Stream of deep link events received while the app is running (direct +
  /// server-resolved deferred deep links, the latter with `isDeferred = true`).
  static Stream<DeepLinkData> get onDeepLink =>
      ReflectMethodChannel.onDeepLink;

  /// Stream that fires when the server resolves or changes this install's
  /// attribution (network / campaign / click). Requires
  /// `ReflectConfig.signingSecret`. Mirrors the Unity SDK's OnAttributionUpdated.
  static Stream<AttributionData> get onAttributionChanged =>
      ReflectMethodChannel.onAttributionChanged;

  /// Request GDPR deletion of all user data. Clears local state
  /// and sends a deletion request to the server.
  static Future<bool> deleteUserData() =>
      ReflectMethodChannel.deleteUserData();

  /// Register a push notification token with the Reflect server.
  ///
  /// [token] is the device push token (APNs or FCM).
  /// [provider] is "apns" or "fcm". If omitted, defaults to "apns" on iOS
  /// and "fcm" on Android.
  static Future<void> registerPushToken(String token, {String? provider}) =>
      ReflectMethodChannel.registerPushToken(token, provider: provider);

  /// Enable or disable the SDK at runtime.
  static Future<void> setEnabled(bool enabled) =>
      ReflectMethodChannel.setEnabled(enabled);

  /// Force-flush any buffered events immediately.
  static Future<void> flush() => ReflectMethodChannel.flush();
}
