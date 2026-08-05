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

  /// Track a named event with optional [properties] and per-event options:
  /// [partnerParameters] (forwarded to integration partners), [callbackParameters]
  /// (forwarded to your own callback URL), [callbackId] (a correlation id), and
  /// [deduplicationId] (server-side dedup key). Mirrors Unity's ReflectEventOptions.
  static Future<void> trackEvent(
    String eventName, {
    Map<String, dynamic>? properties,
    Map<String, dynamic>? partnerParameters,
    Map<String, dynamic>? callbackParameters,
    String? callbackId,
    String? deduplicationId,
  }) =>
      ReflectMethodChannel.trackEvent(
        eventName,
        properties,
        partnerParameters: partnerParameters,
        callbackParameters: callbackParameters,
        callbackId: callbackId,
        deduplicationId: deduplicationId,
      );

  /// Track a revenue event.
  static Future<void> trackRevenue(RevenueParams params) =>
      ReflectMethodChannel.trackRevenue(params);

  /// Track a purchase event with optional receipt data for validation.
  static Future<void> trackPurchase(PurchaseParams params) =>
      ReflectMethodChannel.trackPurchase(params);

  /// Track a subscription event with optional receipt data.
  static Future<void> trackSubscription(SubscriptionParams params) =>
      ReflectMethodChannel.trackSubscription(params);

  /// Verify a purchase receipt server-side and return a typed
  /// [ReflectVerificationResult]. Does NOT track an event — use
  /// [verifyAndTrackPurchase] to also record the purchase.
  static Future<ReflectVerificationResult> verifyPurchase(
          PurchaseParams params) =>
      ReflectMethodChannel.verifyPurchase(params);

  /// Verify a receipt AND track the purchase, annotating it with the
  /// verification outcome (`verification_status`). The purchase is tracked
  /// regardless of the result. Mirrors the Unity SDK.
  static Future<ReflectVerificationResult> verifyAndTrackPurchase(
          PurchaseParams params) =>
      ReflectMethodChannel.verifyAndTrackPurchase(params);

  /// Track mediated ad revenue (AppLovin MAX / ironSource / AdMob, etc.).
  /// Fires an `_ad_impression` event that feeds the ad-revenue / eCPM reports.
  static Future<void> trackAdRevenue(AdRevenueParams params) =>
      ReflectMethodChannel.trackAdRevenue(params);

  /// Set the user ID for cross-device attribution.
  static Future<void> setUserId(String userId) =>
      ReflectMethodChannel.setUserId(userId);

  /// Clear the user ID (e.g., on logout).
  static Future<void> clearUserId() => ReflectMethodChannel.clearUserId();

  /// Set the user's raw email, attached to future events as `email`. The value
  /// is accepted only while consent is granted; withdrawing consent erases it,
  /// so set it again after a later grant. The server hashes it — pass it raw.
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

  /// Set a global PARTNER parameter forwarded to integration partners on every
  /// event — a tier distinct from properties / callback params. Mirrors Unity's
  /// AddGlobalPartnerParameter.
  static Future<void> setPartnerParameter(String key, String value) =>
      ReflectMethodChannel.setPartnerParameter(key, value);

  /// Remove a single global partner parameter.
  static Future<void> unsetPartnerParameter(String key) =>
      ReflectMethodChannel.unsetPartnerParameter(key);

  /// Remove all global partner parameters.
  static Future<void> clearPartnerParameters() =>
      ReflectMethodChannel.clearPartnerParameters();

  /// The SDK version string, e.g. "flutter-1.7.2" (synchronous).
  static String get sdkVersion => ReflectMethodChannel.sdkVersion;

  /// Whether [initialize] has completed (synchronous).
  static bool get isInitialized => ReflectMethodChannel.isInitialized;

  /// Whether the native enabled/suppression latch is open — false after
  /// [deleteUserData] or `setEnabled(false)`. Consent is reported separately by
  /// [getConsent], so this can remain true while consent is denied.
  static Future<bool> isEnabled() => ReflectMethodChannel.isEnabled();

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

  /// Per-partner third-party-sharing override — e.g. `setPartnerSharing('meta',
  /// 'share', false)`. Records a per-partner setting and fires a
  /// `_third_party_sharing` event carrying the full per-partner map.
  static Future<void> setPartnerSharing(
          String partner, String key, Object value) =>
      ReflectMethodChannel.setPartnerSharing(partner, key, value);

  /// Request iOS App Tracking Transparency (ATT) permission.
  /// Returns status: "authorized", "denied", "restricted",
  /// "not_determined", or "unavailable" (on Android).
  static Future<String> requestIosTracking() =>
      ReflectMethodChannel.requestIosTracking();

  /// Get the persistent install UUID assigned by Reflect.
  static Future<String> getInstallUuid() =>
      ReflectMethodChannel.getInstallUuid();

  /// Get the current attribution data (cached). Returns null if not yet attributed.
  static Future<AttributionData?> getAttribution() =>
      ReflectMethodChannel.getAttribution();

  /// Force a fresh attribution check and return as soon as it resolves, or the
  /// cached value after [timeout]. Use when you need the freshest attribution
  /// (e.g. to branch onboarding) rather than the cached [getAttribution].
  static Future<AttributionData?> getAttributionWithTimeout(
          {Duration timeout = const Duration(seconds: 3)}) =>
      ReflectMethodChannel.getAttributionWithTimeout(timeout);

  /// Update the SKAN conversion value (iOS only, no-op on Android).
  /// `fineValue` must be 0–63 (SKAdNetwork range); out-of-range is rejected.
  static Future<ConversionValueResult> updateConversionValue(
    int fineValue, {
    String? coarseValue,
    bool lockWindow = false,
  }) {
    if (fineValue < 0 || fineValue > 63) {
      return Future.value(const ConversionValueResult(
          success: false, error: 'fine_value_out_of_range'));
    }
    return ReflectMethodChannel.updateConversionValue(
      fineValue,
      coarseValue: coarseValue,
      lockWindow: lockWindow,
    );
  }

  /// Get the deep link that opened the app (if any).
  static Future<DeepLinkData?> getInitialDeepLink() =>
      ReflectMethodChannel.getInitialDeepLink();

  /// Unshorten/resolve a short or branded tracking URL into its real destination
  /// via the Reflect server. Returns the resolved URL/path, or null.
  static Future<String?> resolveDeepLink(String url) =>
      ReflectMethodChannel.resolveDeepLink(url);

  /// Feed the SDK a deep link your app captured itself (e.g. from your own router
  /// or a third-party deep-link plugin) so it's tracked + surfaced on [onDeepLink].
  static Future<void> handleDeepLink(String url) =>
      ReflectMethodChannel.handleDeepLink(url);

  /// The last deep link the SDK handled (cold / warm / deferred), or null.
  static Future<String?> getLastDeepLink() =>
      ReflectMethodChannel.getLastDeepLink();

  /// Stream of deep link events received while the app is running (direct +
  /// server-resolved deferred deep links, the latter with `isDeferred = true`).
  static Stream<DeepLinkData> get onDeepLink => ReflectMethodChannel.onDeepLink;

  /// Stream that fires when the server resolves or changes this install's
  /// attribution (network / campaign / click). Requires
  /// `ReflectConfig.signingSecret`. Mirrors the Unity SDK's OnAttributionUpdated.
  static Stream<AttributionData> get onAttributionChanged =>
      ReflectMethodChannel.onAttributionChanged;

  /// Request GDPR deletion of all user data. Clears local state
  /// and sends a deletion request to the server.
  static Future<bool> deleteUserData() => ReflectMethodChannel.deleteUserData();

  /// Register a push notification token with the Reflect server.
  ///
  /// [token] is the device push token (APNs or FCM).
  /// [provider] is "apns" or "fcm". If omitted, defaults to "apns" on iOS
  /// and "fcm" on Android.
  static Future<void> registerPushToken(String token, {String? provider}) =>
      ReflectMethodChannel.registerPushToken(token, provider: provider);

  /// Sticky push-token setter: stamps `push_token` on every subsequent event
  /// WITHOUT firing a `_push_token` event (contrast [registerPushToken], which
  /// also fires the event). Use when you only want the envelope field.
  static Future<void> setPushToken(String token) =>
      ReflectMethodChannel.setPushToken(token);

  /// Supply a Play Integrity / app-attestation token. It rides the signed
  /// `/event` requests as the `X-Reflect-Integrity-Token` header (Unity parity).
  /// Pass null to clear.
  static Future<void> setIntegrityToken(String? token) =>
      ReflectMethodChannel.setIntegrityToken(token);

  /// Enable or disable the SDK at runtime.
  static Future<void> setEnabled(bool enabled) =>
      ReflectMethodChannel.setEnabled(enabled);

  /// Pause/resume sending. Offline mode keeps tracking + queuing events but holds
  /// them on-device until set back online (mirrors the Unity SDK's SetOfflineMode).
  /// In-memory only — resets to online on the next launch.
  static Future<void> setOfflineMode(bool offline) =>
      ReflectMethodChannel.setOfflineMode(offline);

  /// Force-flush any buffered events immediately.
  static Future<void> flush() => ReflectMethodChannel.flush();

  /// A live snapshot of SDK state for diagnostics — SDK/version, queue size,
  /// session counters, consent, backoff, recent events, attribution, and
  /// identifier *presence* flags (never the raw ids). Drives [ReflectDebugOverlay]
  /// but is also usable programmatically (tests, support tooling). Gate any UI
  /// that shows it behind `kDebugMode`.
  static Future<Map<String, dynamic>> debugSnapshot() =>
      ReflectMethodChannel.debugSnapshot();
}
