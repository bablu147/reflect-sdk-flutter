import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'types.dart';
import 'event_validator.dart';

/// Platform channel implementation for Reflect SDK.
class ReflectMethodChannel {
  static const MethodChannel _channel = MethodChannel('com.reflect.sdk/channel');
  static const EventChannel _deepLinkChannel =
      EventChannel('com.reflect.sdk/deep_links');
  static const EventChannel _attributionChannel =
      EventChannel('com.reflect.sdk/attribution');

  static bool _initialized = false;
  static bool _debug = false;
  static String _consentState = 'granted';
  static String? _email;
  static final StreamController<DeepLinkData> _deepLinkController =
      StreamController<DeepLinkData>.broadcast();
  static final StreamController<AttributionData> _attributionController =
      StreamController<AttributionData>.broadcast();

  /// Initialize the native SDK.
  static Future<void> initialize(ReflectConfig config) async {
    if (_initialized) return;
    _debug = config.debug ?? false;

    await _channel.invokeMethod('initialize', config.toJson());
    _initialized = true;

    // Listen for deep link events from native (direct + deferred).
    _deepLinkChannel.receiveBroadcastStream().listen((event) {
      if (event is Map) {
        final data = DeepLinkData.fromJson(Map<String, dynamic>.from(event));
        _deepLinkController.add(data);
      }
    });

    // Listen for attribution updates pushed from native (server-resolved).
    _attributionChannel.receiveBroadcastStream().listen((event) {
      if (event is Map) {
        final data = AttributionData.fromJson(Map<String, dynamic>.from(event));
        _attributionController.add(data);
      }
    });

    _log('Initialized with appKey: ${config.appKey}');
  }

  /// Track a named event with client-side validation.
  static Future<void> trackEvent(
      String eventName, Map<String, dynamic>? properties) async {
    if (!_initialized) return;
    final result = EventValidator.validate(eventName, properties);
    if (!result.isValid) {
      _log('Event validation failed: ${result.error}');
      return;
    }
    final cleaned = result.cleanedProperties ?? properties;
    // Attach the sticky email only when consent isn't denied; a per-event
    // properties.email wins because `email` is set before spreading `cleaned`.
    // (consent_state is NOT injected here — native stamps it on the top-level
    // envelope as the single source of truth, avoiding a Dart/native desync.)
    final props = <String, dynamic>{
      if (_email != null && _consentState != 'denied') 'email': _email,
      if (cleaned != null) ...cleaned,
    };
    await _channel.invokeMethod('trackEvent', {
      'eventName': eventName,
      'properties': jsonEncode(props),
    });
    _log('trackEvent: $eventName');
  }

  /// Track a revenue event.
  static Future<void> trackRevenue(RevenueParams params) async {
    if (!_initialized) return;
    await _channel.invokeMethod('trackRevenue', params.toJson());
    _log('trackRevenue: ${params.amount} ${params.currency}');
  }

  /// Track a purchase event with optional receipt data.
  static Future<void> trackPurchase(PurchaseParams params) async {
    if (!_initialized) return;
    await _channel.invokeMethod('trackPurchase', params.toJson());
    _log('trackPurchase: ${params.productId}');
  }

  /// Track a subscription event.
  static Future<void> trackSubscription(SubscriptionParams params) async {
    if (!_initialized) return;
    await _channel.invokeMethod('trackSubscription', params.toJson());
    _log('trackSubscription: ${params.productId}');
  }

  /// Track mediated ad revenue (fires an `_ad_impression` event).
  static Future<void> trackAdRevenue(AdRevenueParams params) async {
    if (!_initialized) return;
    await _channel.invokeMethod('trackAdRevenue', params.toJson());
    _log('trackAdRevenue: ${params.revenue} ${params.currency}');
  }

  /// Set the user ID.
  static Future<void> setUserId(String userId) async {
    if (!_initialized) return;
    await _channel.invokeMethod('setUserId', {'userId': userId});
  }

  /// Clear the user ID.
  static Future<void> clearUserId() async {
    if (!_initialized) return;
    await _channel.invokeMethod('clearUserId');
  }

  /// Set the sticky raw email attached to future events as `email` (unless
  /// consent is denied). The server hashes it — never hash/normalize here.
  /// Routed purely through the cross-platform property merge in [trackEvent],
  /// so there is no native bridge call.
  static Future<void> setEmail(String email) async {
    _email = email;
  }

  /// Clear the sticky email so it stops attaching to future events.
  static Future<void> clearEmail() async {
    _email = null;
  }

  /// Set user-level properties.
  static Future<void> setUserProperties(
      Map<String, dynamic> properties) async {
    if (!_initialized) return;
    await _channel
        .invokeMethod('setUserProperties', {'properties': jsonEncode(properties)});
  }

  /// Set a global property.
  static Future<void> setGlobalProperty(String key, dynamic value) async {
    if (!_initialized) return;
    await _channel.invokeMethod('setGlobalProperty', {'key': key, 'value': value});
  }

  /// Unset a global property.
  static Future<void> unsetGlobalProperty(String key) async {
    if (!_initialized) return;
    await _channel.invokeMethod('unsetGlobalProperty', {'key': key});
  }

  /// Clear all global properties.
  static Future<void> clearGlobalProperties() async {
    if (!_initialized) return;
    await _channel.invokeMethod('clearGlobalProperties');
  }

  /// Set audience tags.
  static Future<void> setAudience(List<String> tags) async {
    if (!_initialized) return;
    await _channel.invokeMethod('trackEvent', {
      'eventName': '_set_audience',
      'properties': jsonEncode({'tags': tags}),
    });
  }

  /// Set the user's data-collection consent state. The value is attached
  /// to every event as `consent_state` ("granted" or "denied").
  static Future<void> setConsent(bool granted) async {
    _consentState = granted ? 'granted' : 'denied';
    await _channel.invokeMethod('setConsent', {'granted': granted});
    _log('Consent state set to $_consentState');
  }

  /// Returns the current consent state — "granted" or "denied".
  static String getConsent() => _consentState;

  /// Grant or revoke advertising ID consent.
  static Future<void> setAdvertisingConsent(bool granted) async {
    if (!_initialized) return;
    await _channel.invokeMethod('setAdvertisingConsent', {'granted': granted});
  }

  /// Set a customer-owned device identifier, attached to every event as
  /// `external_device_id` for cross-system reconciliation.
  static Future<void> setExternalDeviceId(String externalDeviceId) async {
    await _channel
        .invokeMethod('setExternalDeviceId', {'externalDeviceId': externalDeviceId});
  }

  /// Opt the user in/out of partner data sharing. Sent as `third_party_sharing`
  /// on every event.
  static Future<void> setThirdPartySharing(bool enabled) async {
    await _channel.invokeMethod('setThirdPartySharing', {'enabled': enabled});
  }

  /// Request iOS ATT permission.
  static Future<String> requestIosTracking() async {
    final result = await _channel.invokeMethod<String>('requestIosTracking');
    return result ?? 'unavailable';
  }

  /// Get the persistent install UUID.
  static Future<String> getInstallUuid() async {
    final result = await _channel.invokeMethod<String>('getInstallUuid');
    return result ?? '';
  }

  /// Get attribution data.
  static Future<AttributionData?> getAttribution() async {
    final result = await _channel.invokeMethod<String>('getAttribution');
    if (result == null || result.isEmpty) return null;
    try {
      return AttributionData.fromJson(
          jsonDecode(result) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Update SKAN conversion value (iOS only).
  static Future<ConversionValueResult> updateConversionValue(
    int fineValue, {
    String? coarseValue,
    bool lockWindow = false,
  }) async {
    final result = await _channel.invokeMethod<String>('updateConversionValue', {
      'fineValue': fineValue,
      'coarseValue': coarseValue,
      'lockWindow': lockWindow,
    });
    if (result == null) {
      return const ConversionValueResult(success: false, error: 'no_response');
    }
    try {
      return ConversionValueResult.fromJson(
          jsonDecode(result) as Map<String, dynamic>);
    } catch (_) {
      return const ConversionValueResult(success: false, error: 'parse_error');
    }
  }

  /// Get the deep link that opened the app (if any).
  static Future<DeepLinkData?> getInitialDeepLink() async {
    final result = await _channel.invokeMethod<String>('getInitialDeepLink');
    if (result == null || result.isEmpty) return null;
    try {
      return DeepLinkData.fromJson(
          jsonDecode(result) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Stream of deep link events.
  static Stream<DeepLinkData> get onDeepLink => _deepLinkController.stream;

  /// Stream of attribution updates pushed from native once the server resolves
  /// (or changes) this install's attribution. Requires `signingSecret`.
  static Stream<AttributionData> get onAttributionChanged =>
      _attributionController.stream;

  /// GDPR — delete all user data.
  static Future<bool> deleteUserData() async {
    final result = await _channel.invokeMethod<bool>('deleteUserData');
    // GDPR hygiene: drop the sticky email so a deleted user's address can't
    // ride on any subsequent event (native clears its own identity state).
    _email = null;
    return result ?? false;
  }

  /// Register a push notification token with the server.
  /// Defaults provider to "apns" on iOS and "fcm" on Android.
  static Future<void> registerPushToken(String token,
      {String? provider}) async {
    if (!_initialized) return;
    await _channel.invokeMethod('registerPushToken', {
      'token': token,
      'provider': provider,
    });
    _log('registerPushToken: provider=${provider ?? "(auto)"}');
  }

  /// Enable or disable the SDK.
  static Future<void> setEnabled(bool enabled) async {
    await _channel.invokeMethod('setEnabled', {'enabled': enabled});
  }

  /// Flush pending events immediately.
  static Future<void> flush() async {
    if (!_initialized) return;
    await _channel.invokeMethod('flush');
  }

  static void _log(String msg) {
    if (_debug) {
      // ignore: avoid_print
      print('[Reflect] $msg');
    }
  }
}
