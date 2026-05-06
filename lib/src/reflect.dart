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
  ///
  /// ```dart
  /// await Reflect.initialize(ReflectConfig(
  ///   appKey: 'YOUR_APP_KEY',
  ///   debug: true,
  /// ));
  /// ```
  static Future<void> initialize(ReflectConfig config) =>
      ReflectMethodChannel.initialize(config);

  /// Track a named event with optional properties.
  ///
  /// ```dart
  /// Reflect.trackEvent('level_complete', properties: {'level': 5, 'score': 12500});
  /// ```
  static Future<void> trackEvent(
    String eventName, {
    Map<String, dynamic>? properties,
  }) =>
      ReflectMethodChannel.trackEvent(eventName, properties);

  /// Track a revenue event.
  ///
  /// ```dart
  /// Reflect.trackRevenue(RevenueParams(
  ///   amount: 4.99,
  ///   currency: 'USD',
  ///   productId: 'com.example.gems_100',
  /// ));
  /// ```
  static Future<void> trackRevenue(RevenueParams params) =>
      ReflectMethodChannel.trackRevenue(params);

  /// Set the user ID for cross-device attribution.
  static Future<void> setUserId(String userId) =>
      ReflectMethodChannel.setUserId(userId);

  /// Clear the user ID (e.g., on logout).
  static Future<void> clearUserId() => ReflectMethodChannel.clearUserId();

  /// Set user-level properties that attach to all future events.
  static Future<void> setUserProperties(Map<String, dynamic> properties) =>
      ReflectMethodChannel.setUserProperties(properties);

  /// Grant or revoke advertising ID (IDFA/GAID) consent.
  static Future<void> setAdvertisingConsent(bool granted) =>
      ReflectMethodChannel.setAdvertisingConsent(granted);

  /// Get the persistent install UUID assigned by Reflect.
  static Future<String> getInstallUuid() =>
      ReflectMethodChannel.getInstallUuid();

  /// Get the current attribution data.
  /// Returns null if not yet attributed.
  static Future<AttributionData?> getAttribution() =>
      ReflectMethodChannel.getAttribution();

  /// Update the SKAN conversion value (iOS only, no-op on Android).
  ///
  /// ```dart
  /// final result = await Reflect.updateConversionValue(15, coarseValue: 'medium');
  /// print(result.success); // true
  /// ```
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

  /// Stream of deep link events received while the app is running.
  ///
  /// ```dart
  /// Reflect.onDeepLink.listen((data) {
  ///   Navigator.pushNamed(context, data.path ?? '/');
  /// });
  /// ```
  static Stream<DeepLinkData> get onDeepLink =>
      ReflectMethodChannel.onDeepLink;

  /// Enable or disable the SDK at runtime.
  static Future<void> setEnabled(bool enabled) =>
      ReflectMethodChannel.setEnabled(enabled);

  /// Force-flush any buffered events immediately.
  static Future<void> flush() => ReflectMethodChannel.flush();
}
