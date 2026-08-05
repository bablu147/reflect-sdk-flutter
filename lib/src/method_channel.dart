import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'types.dart';
import 'event_validator.dart';

class _PrivacyEvent<T> {
  const _PrivacyEvent(this.epoch, this.value);

  final int epoch;
  final T value;
}

/// Platform channel implementation for Reflect SDK.
class ReflectMethodChannel {
  static const MethodChannel _channel =
      MethodChannel('com.reflect.sdk/channel');
  static const EventChannel _deepLinkChannel =
      EventChannel('com.reflect.sdk/deep_links');
  static const EventChannel _attributionChannel =
      EventChannel('com.reflect.sdk/attribution');

  static bool _initialized = false;
  static bool _nativeInitialized = false;
  static bool _enabled = false;
  static bool _debug = false;
  // Fail closed until initialize() has synchronized the native source of truth.
  static String _consentState = 'denied';
  static int _consentEpoch = 0;
  static int _enabledEpoch = 0;
  static int _privacyEpoch = 0;
  static bool _preInitConsentDenied = false;
  static bool _preInitDisabled = false;
  static Future<void>? _initializationFuture;
  static Completer<void>? _nativeReady;
  static String? _email;
  static StreamSubscription<dynamic>? _deepLinkSubscription;
  static StreamSubscription<dynamic>? _attributionSubscription;
  static final StreamController<_PrivacyEvent<DeepLinkData>>
      _deepLinkController =
      StreamController<_PrivacyEvent<DeepLinkData>>.broadcast();
  static final StreamController<_PrivacyEvent<AttributionData>>
      _attributionController =
      StreamController<_PrivacyEvent<AttributionData>>.broadcast();

  static bool get _canCollect =>
      _initialized && _enabled && _consentState == 'granted';

  static bool _canReturnSensitive(int token) =>
      token == _privacyEpoch && _canCollect;

  static void _clearDartMeasurementState() {
    _email = null;
    debugEventLog.clear();
  }

  /// Initialize the native SDK.
  static Future<void> initialize(ReflectConfig config) {
    if (_initialized) return Future<void>.value();
    final inFlight = _initializationFuture;
    if (inFlight != null) return inFlight;

    final initialization = _initialize(config);
    _initializationFuture = initialization;
    return initialization;
  }

  static Future<void> _initialize(ReflectConfig config) async {
    _debug = config.debug ?? false;
    _nativeInitialized = false;
    _enabled = false;
    _consentState = 'denied';
    final consentSyncToken = _consentEpoch;
    final enabledSyncToken = _enabledEpoch;
    final ready = Completer<void>();
    _nativeReady = ready;
    final nativeConfig = config.toJson();
    if (_preInitConsentDenied) nativeConfig['initialConsent'] = 'denied';
    if (_preInitDisabled) nativeConfig['initialEnabled'] = false;

    try {
      await _channel.invokeMethod('initialize', nativeConfig);
      _nativeInitialized = true;
      ready.complete();

      // Native persistence is authoritative only if no newer Dart privacy
      // transition began while these asynchronous reads were in flight.
      String? nativeConsent;
      bool? nativeEnabled;
      try {
        nativeConsent = await _channel.invokeMethod<String>('getConsent');
      } catch (_) {
        nativeConsent = null;
      }
      try {
        nativeEnabled = await _channel.invokeMethod<bool>('isEnabled');
      } catch (_) {
        nativeEnabled = null;
      }
      if (_consentEpoch == consentSyncToken) {
        _consentState = nativeConsent == 'granted' ? 'granted' : 'denied';
      }
      if (_enabledEpoch == enabledSyncToken) {
        _enabled = nativeEnabled == true;
      }
      _initialized = true;

      if (config.captureCrashes) _installCrashHandlers();

      // Listen for deep link events from native (direct + deferred).
      _deepLinkSubscription ??= _deepLinkChannel
          .receiveBroadcastStream()
          .listen(_handleNativeDeepLink, onError: (_) {});

      // Listen for attribution updates pushed from native (server-resolved).
      _attributionSubscription ??= _attributionChannel
          .receiveBroadcastStream()
          .listen(_handleNativeAttribution, onError: (_) {});

      _log('Initialized with appKey: ${config.appKey}');
    } finally {
      if (!ready.isCompleted) ready.complete();
      if (!_initialized) {
        _enabled = false;
        _consentState = 'denied';
        _initializationFuture = null;
      }
    }
  }

  static Future<bool> _waitForNative() async {
    if (_nativeInitialized) return true;
    final ready = _nativeReady;
    if (ready == null) return false;
    await ready.future;
    return _nativeInitialized;
  }

  static void _handleNativeDeepLink(dynamic event) {
    if (!_canCollect || event is! Map) return;
    final privacyToken = _privacyEpoch;
    try {
      _deepLinkController.add(_PrivacyEvent(
        privacyToken,
        DeepLinkData.fromJson(Map<String, dynamic>.from(event)),
      ));
    } catch (_) {
      // Ignore malformed native callbacks; never leak a partial payload.
    }
  }

  static void _handleNativeAttribution(dynamic event) {
    if (!_canCollect || event is! Map) return;
    final privacyToken = _privacyEpoch;
    try {
      _attributionController.add(_PrivacyEvent(
        privacyToken,
        AttributionData.fromJson(Map<String, dynamic>.from(event)),
      ));
    } catch (_) {
      // Ignore malformed native callbacks; never leak a partial payload.
    }
  }

  @visibleForTesting
  static void handleNativeDeepLinkForTesting(dynamic event) =>
      _handleNativeDeepLink(event);

  @visibleForTesting
  static void handleNativeAttributionForTesting(dynamic event) =>
      _handleNativeAttribution(event);

  @visibleForTesting
  static Future<void> resetForTesting() async {
    try {
      await _deepLinkSubscription?.cancel();
    } catch (_) {}
    try {
      await _attributionSubscription?.cancel();
    } catch (_) {}
    _deepLinkSubscription = null;
    _attributionSubscription = null;
    _initialized = false;
    _nativeInitialized = false;
    _enabled = false;
    _debug = false;
    _consentState = 'denied';
    _consentEpoch = 0;
    _enabledEpoch = 0;
    _privacyEpoch = 0;
    _preInitConsentDenied = false;
    _preInitDisabled = false;
    _initializationFuture = null;
    _nativeReady = null;
    _clearDartMeasurementState();
  }

  /// Track a named event with client-side validation.
  static Future<void> trackEvent(
      String eventName, Map<String, dynamic>? properties,
      {Map<String, dynamic>? partnerParameters,
      Map<String, dynamic>? callbackParameters,
      String? callbackId,
      String? deduplicationId}) async {
    if (!_canCollect) return;
    final privacyToken = _privacyEpoch;
    final result = EventValidator.validate(eventName, properties);
    if (!result.isValid) {
      _log('Event validation failed: ${result.error}');
      return;
    }
    final cleaned = result.cleanedProperties ?? properties;
    // A per-event properties.email wins because `email` is set before spreading
    // `cleaned`. The entire method is consent-gated above.
    // (consent_state is NOT injected here — native stamps it on the top-level
    // envelope as the single source of truth, avoiding a Dart/native desync.)
    final props = <String, dynamic>{
      if (_email != null) 'email': _email,
      if (cleaned != null) ...cleaned,
    };
    await _channel.invokeMethod('trackEvent', {
      'eventName': eventName,
      'properties': jsonEncode(props),
      if (partnerParameters != null)
        'partnerParams': jsonEncode(partnerParameters),
      if (callbackParameters != null)
        'callbackParams': jsonEncode(callbackParameters),
      if (callbackId != null) 'callbackId': callbackId,
      if (deduplicationId != null) 'deduplicationId': deduplicationId,
    });
    if (!_canReturnSensitive(privacyToken)) return;
    debugEventLog.insert(0, eventName);
    if (debugEventLog.length > 50) debugEventLog.removeLast();
    _log('trackEvent: $eventName');
  }

  /// Newest-first ring buffer of tracked event names, for ReflectDebugOverlay.
  static final List<String> debugEventLog = <String>[];

  /// Push a label into the debug ring buffer (newest-first, capped).
  static void _pushLog(String label) {
    debugEventLog.insert(0, label);
    if (debugEventLog.length > 50) debugEventLog.removeLast();
    _log(label);
  }

  /// Live SDK-state snapshot for diagnostics / the debug overlay. Merges the
  /// native `getDebugState` (queue, session, consent, backoff, presence flags —
  /// PII-safe) with Dart-side facts (recent events, attribution). Programmatic
  /// (usable in tests/CI) — the overlay widget is just a renderer.
  static Map<String, dynamic> _baseDebugSnapshot() => <String, dynamic>{
        'dartSdkVersion': sdkVersion,
        'initialized': _initialized,
        'recentEvents': List<String>.from(debugEventLog),
      };

  static Future<Map<String, dynamic>> debugSnapshot() async {
    final out = _baseDebugSnapshot();
    if (!_canCollect) return out;
    final privacyToken = _privacyEpoch;
    try {
      final native = await _channel.invokeMethod<Map>('getDebugState');
      if (!_canReturnSensitive(privacyToken)) return _baseDebugSnapshot();
      final sensitive = <String, dynamic>{};
      native?.forEach((k, v) => sensitive[k.toString()] = v);
      final attr = await getAttribution();
      if (!_canReturnSensitive(privacyToken)) return _baseDebugSnapshot();
      if (attr != null) {
        sensitive['attribution'] = {
          'type': attr.type,
          'partner': attr.partner,
          'campaign': attr.campaign,
        };
      }
      out.addAll(sensitive);
    } catch (_) {
      if (!_canReturnSensitive(privacyToken)) return _baseDebugSnapshot();
      // Diagnostics are best-effort.
    }
    return out;
  }

  /// Global partner parameters (forwarded to integration partners).
  static Future<void> setPartnerParameter(String key, String value) async {
    if (!_canCollect) return;
    await _channel
        .invokeMethod('setPartnerParameter', {'key': key, 'value': value});
  }

  static Future<void> unsetPartnerParameter(String key) async {
    if (!_initialized) return;
    await _channel.invokeMethod('unsetPartnerParameter', {'key': key});
  }

  static Future<void> clearPartnerParameters() async {
    if (!_initialized) return;
    await _channel.invokeMethod('clearPartnerParameters');
  }

  /// SDK version (synchronous; keep in lockstep with the native SDK_VERSION).
  static String get sdkVersion => 'flutter-1.7.2';

  /// Whether initialize() has completed (synchronous).
  static bool get isInitialized => _initialized;

  /// Whether the native SDK enabled/suppression latch is open. Consent is a
  /// separate gate, so this can be true while consent is denied.
  static Future<bool> isEnabled() async {
    if (!_initialized) return false;
    final token = _enabledEpoch;
    try {
      final nativeEnabled =
          await _channel.invokeMethod<bool>('isEnabled') == true;
      if (_enabledEpoch == token) _enabled = nativeEnabled;
    } catch (_) {
      if (_enabledEpoch == token) _enabled = false;
    }
    return _enabled;
  }

  /// Track a revenue event.
  static Future<void> trackRevenue(RevenueParams params) async {
    if (!_canCollect) return;
    final privacyToken = _privacyEpoch;
    await _channel.invokeMethod('trackRevenue', params.toJson());
    if (!_canReturnSensitive(privacyToken)) return;
    _pushLog('revenue ${params.amount} ${params.currency}');
  }

  /// Track a purchase event with optional receipt data.
  static Future<void> trackPurchase(PurchaseParams params) async {
    if (!_canCollect) return;
    final privacyToken = _privacyEpoch;
    await _channel.invokeMethod('trackPurchase', params.toJson());
    if (!_canReturnSensitive(privacyToken)) return;
    _pushLog('purchase ${params.productId}');
  }

  /// Verify a purchase receipt server-side; returns a typed result (no event).
  static Future<ReflectVerificationResult> verifyPurchase(
      PurchaseParams params) async {
    if (!_canCollect) {
      return const ReflectVerificationResult(
          ReflectVerificationStatus.failed, 0, 'collection_blocked');
    }
    final privacyToken = _privacyEpoch;
    final m =
        await _channel.invokeMethod<Map>('verifyPurchase', params.toJson());
    if (!_canReturnSensitive(privacyToken)) {
      return const ReflectVerificationResult(
          ReflectVerificationStatus.failed, 0, 'collection_blocked');
    }
    return ReflectVerificationResult.fromMap(m ?? const {});
  }

  /// Verify a receipt AND track the purchase, stamping `verification_status`.
  /// The purchase is tracked REGARDLESS of the verification result (Unity parity).
  static Future<ReflectVerificationResult> verifyAndTrackPurchase(
      PurchaseParams params) async {
    final result = await verifyPurchase(params);
    final merged = <String, dynamic>{
      ...?params.extraProperties,
      'verification_status': result.status.unityName,
    };
    await trackPurchase(PurchaseParams(
      productId: params.productId,
      price: params.price,
      currency: params.currency,
      transactionId: params.transactionId,
      receiptData: params.receiptData,
      purchaseToken: params.purchaseToken,
      orderId: params.orderId,
      signature: params.signature,
      salesRegion: params.salesRegion,
      deduplicationId: params.deduplicationId,
      extraProperties: merged,
    ));
    return result;
  }

  /// STICKY push-token setter — sets the envelope field only; does NOT fire a
  /// `_push_token` event (that's [registerPushToken]).
  static Future<void> setPushToken(String token) async {
    if (!_canCollect) return;
    await _channel.invokeMethod('setPushToken', {'token': token});
  }

  /// Set a Play Integrity / attestation token, attached as the
  /// `X-Reflect-Integrity-Token` header on the signed `/event` path.
  static Future<void> setIntegrityToken(String? token) async {
    if (!_initialized || (token != null && !_canCollect)) return;
    await _channel.invokeMethod('setIntegrityToken', {'token': token});
  }

  /// Track a subscription event.
  static Future<void> trackSubscription(SubscriptionParams params) async {
    if (!_canCollect) return;
    final privacyToken = _privacyEpoch;
    await _channel.invokeMethod('trackSubscription', params.toJson());
    if (!_canReturnSensitive(privacyToken)) return;
    _pushLog('subscribe ${params.productId}');
  }

  /// Track mediated ad revenue (fires an `_ad_impression` event).
  static Future<void> trackAdRevenue(AdRevenueParams params) async {
    if (!_canCollect) return;
    final privacyToken = _privacyEpoch;
    await _channel.invokeMethod('trackAdRevenue', params.toJson());
    if (!_canReturnSensitive(privacyToken)) return;
    _pushLog(
        'ad_revenue ${params.revenue} ${params.currency} (${params.source})');
  }

  /// Set the user ID.
  static Future<void> setUserId(String userId) async {
    if (!_canCollect) return;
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
    if (!_canCollect) {
      _email = null;
      return;
    }
    _email = email;
  }

  /// Clear the sticky email so it stops attaching to future events.
  static Future<void> clearEmail() async {
    _email = null;
  }

  /// Set user-level properties.
  static Future<void> setUserProperties(Map<String, dynamic> properties) async {
    if (!_canCollect) return;
    await _channel.invokeMethod(
        'setUserProperties', {'properties': jsonEncode(properties)});
  }

  /// Set a global property.
  static Future<void> setGlobalProperty(String key, dynamic value) async {
    if (!_canCollect) return;
    await _channel
        .invokeMethod('setGlobalProperty', {'key': key, 'value': value});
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
    if (!_canCollect) return;
    await _channel.invokeMethod('trackEvent', {
      'eventName': '_set_audience',
      'properties': jsonEncode({'tags': tags}),
    });
  }

  /// Set the user's data-collection consent state. The value is attached
  /// to every event as `consent_state` ("granted" or "denied").
  static Future<void> setConsent(bool granted) async {
    final token = ++_consentEpoch;
    ++_privacyEpoch;
    if (!granted) {
      // Close the Dart gate and erase wrapper-owned PII before crossing the
      // asynchronous native boundary. A rejected native call must not reopen it.
      _consentState = 'denied';
      _clearDartMeasurementState();
      if (!_initialized && _initializationFuture == null) {
        _preInitConsentDenied = true;
      }
    }
    if (!await _waitForNative()) return;

    try {
      await _channel.invokeMethod('setConsent', {'granted': granted});
      if (_consentEpoch == token) {
        _consentState = granted ? 'granted' : 'denied';
      }
    } catch (_) {
      if (granted && _consentEpoch == token) _consentState = 'denied';
      rethrow;
    }
    if (_consentEpoch == token) {
      _log('Consent state set to $_consentState');
    }
  }

  /// Returns the current consent state — "granted" or "denied".
  static String getConsent() => _consentState;

  /// Grant or revoke advertising ID consent.
  static Future<void> setAdvertisingConsent(bool granted) async {
    if (!_initialized || (granted && !_canCollect)) return;
    await _channel.invokeMethod('setAdvertisingConsent', {'granted': granted});
  }

  /// Set a customer-owned device identifier, attached to every event as
  /// `external_device_id` for cross-system reconciliation.
  static Future<void> setExternalDeviceId(String externalDeviceId) async {
    if (!_canCollect) return;
    await _channel.invokeMethod(
        'setExternalDeviceId', {'externalDeviceId': externalDeviceId});
  }

  /// Per-partner third-party-sharing override (Unity parity).
  static Future<void> setPartnerSharing(
      String partner, String key, Object value) async {
    if (!_canCollect) return;
    await _channel.invokeMethod(
        'setPartnerSharing', {'partner': partner, 'key': key, 'value': value});
  }

  /// Opt the user in/out of partner data sharing. Sent as `third_party_sharing`
  /// on every event.
  static Future<void> setThirdPartySharing(bool enabled) async {
    if (!_initialized || (enabled && !_canCollect)) return;
    await _channel.invokeMethod('setThirdPartySharing', {'enabled': enabled});
  }

  /// Request iOS ATT permission.
  static Future<String> requestIosTracking() async {
    if (!_canCollect) return 'unavailable';
    final privacyToken = _privacyEpoch;
    final result = await _channel.invokeMethod<String>('requestIosTracking');
    if (!_canReturnSensitive(privacyToken)) return 'unavailable';
    return result ?? 'unavailable';
  }

  /// Get the persistent install UUID.
  static Future<String> getInstallUuid() async {
    if (!_canCollect) return '';
    final privacyToken = _privacyEpoch;
    final result = await _channel.invokeMethod<String>('getInstallUuid');
    if (!_canReturnSensitive(privacyToken)) return '';
    return result ?? '';
  }

  /// Get attribution data.
  static Future<AttributionData?> getAttribution() async {
    if (!_canCollect) return null;
    final privacyToken = _privacyEpoch;
    final result = await _channel.invokeMethod<String>('getAttribution');
    if (!_canReturnSensitive(privacyToken)) return null;
    return _parseAttribution(result);
  }

  /// Force a fresh attribution check; return as soon as it resolves or after [timeout].
  /// Resolve/unshorten a tracking URL via /deeplink/resolve.
  static Future<String?> resolveDeepLink(String url) async {
    if (!_canCollect) return null;
    final privacyToken = _privacyEpoch;
    final result =
        await _channel.invokeMethod<String>('resolveDeepLink', {'url': url});
    return _canReturnSensitive(privacyToken) ? result : null;
  }

  /// App-driven deep-link injection: route a URL the host captured itself through
  /// the SDK's deep-link handling (fires `deep_link_opened` + the onDeepLink stream).
  static Future<void> handleDeepLink(String url) async {
    if (!_canCollect) return;
    await _channel.invokeMethod('handleDeepLink', {'url': url});
  }

  /// The last deep link the SDK handled (cold/warm/deferred), or null.
  static Future<String?> getLastDeepLink() async {
    if (!_canCollect) return null;
    final privacyToken = _privacyEpoch;
    final result = await _channel.invokeMethod<String>('getLastDeepLink');
    return _canReturnSensitive(privacyToken) ? result : null;
  }

  static Future<AttributionData?> getAttributionWithTimeout(
      Duration timeout) async {
    if (!_canCollect) return null;
    final privacyToken = _privacyEpoch;
    final result = await _channel.invokeMethod<String>(
        'getAttributionWithTimeout', {'timeoutMs': timeout.inMilliseconds});
    if (!_canReturnSensitive(privacyToken)) return null;
    return _parseAttribution(result);
  }

  static AttributionData? _parseAttribution(String? result) {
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
    if (!_canCollect) {
      return const ConversionValueResult(
          success: false, error: 'collection_blocked');
    }
    final privacyToken = _privacyEpoch;
    final result =
        await _channel.invokeMethod<String>('updateConversionValue', {
      'fineValue': fineValue,
      'coarseValue': coarseValue,
      'lockWindow': lockWindow,
    });
    if (!_canReturnSensitive(privacyToken)) {
      return const ConversionValueResult(
          success: false, error: 'collection_blocked');
    }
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
    if (!_canCollect) return null;
    final privacyToken = _privacyEpoch;
    final result = await _channel.invokeMethod<String>('getInitialDeepLink');
    if (!_canReturnSensitive(privacyToken)) return null;
    if (result == null || result.isEmpty) return null;
    try {
      return DeepLinkData.fromJson(jsonDecode(result) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Stream of deep link events.
  static Stream<DeepLinkData> get onDeepLink => _deepLinkController.stream
      .where((event) => _canReturnSensitive(event.epoch))
      .map((event) => event.value);

  /// Stream of attribution updates pushed from native once the server resolves
  /// (or changes) this install's attribution. Requires `signingSecret`.
  static Stream<AttributionData> get onAttributionChanged =>
      _attributionController.stream
          .where((event) => _canReturnSensitive(event.epoch))
          .map((event) => event.value);

  /// GDPR — delete all user data.
  static Future<bool> deleteUserData() async {
    final consentToken = ++_consentEpoch;
    final enabledToken = ++_enabledEpoch;
    final privacyToken = ++_privacyEpoch;
    // A deletion request is an immediate local stop signal. Clear before the
    // await and repeat in finally so rejection/transport failure cannot retain
    // wrapper-owned identity or reopen collection.
    _consentState = 'denied';
    _enabled = false;
    _clearDartMeasurementState();
    if (!await _waitForNative()) return false;
    try {
      return await _channel.invokeMethod<bool>('deleteUserData') == true;
    } finally {
      if (_consentEpoch == consentToken) _consentState = 'denied';
      if (_enabledEpoch == enabledToken) _enabled = false;
      if (_privacyEpoch == privacyToken) _clearDartMeasurementState();
    }
  }

  /// Register a push notification token with the server.
  /// Defaults provider to "apns" on iOS and "fcm" on Android.
  static Future<void> registerPushToken(String token,
      {String? provider}) async {
    if (!_canCollect) return;
    final privacyToken = _privacyEpoch;
    await _channel.invokeMethod('registerPushToken', {
      'token': token,
      'provider': provider,
    });
    if (!_canReturnSensitive(privacyToken)) return;
    _log('registerPushToken: provider=${provider ?? "(auto)"}');
  }

  /// Enable or disable the SDK.
  static Future<void> setEnabled(bool enabled) async {
    final token = ++_enabledEpoch;
    ++_privacyEpoch;
    if (!enabled) {
      _enabled = false;
      if (!_initialized && _initializationFuture == null) {
        _preInitDisabled = true;
      }
    }
    // Enabled/suppressed and consent are independent native controls. Allow an
    // app to remove suppression while consent remains denied; collection stays
    // closed until a separate grant, but that future grant can then activate.
    if (!await _waitForNative()) return;
    try {
      await _channel.invokeMethod('setEnabled', {'enabled': enabled});
      if (_enabledEpoch == token) _enabled = enabled;
    } catch (_) {
      if (enabled && _enabledEpoch == token) _enabled = false;
      rethrow;
    }
  }

  /// Pause/resume network transmission. While offline, events are still tracked
  /// and queued on-device; nothing is sent until called with `false`.
  static Future<void> setOfflineMode(bool offline) async {
    if (!_initialized || (!offline && !_canCollect)) return;
    await _channel.invokeMethod('setOfflineMode', {'offline': offline});
  }

  /// Flush pending events immediately.
  static Future<void> flush() async {
    if (!_canCollect) return;
    await _channel.invokeMethod('flush');
  }

  static bool _crashHandlersInstalled = false;

  /// Capture uncaught Dart/Flutter errors as a `_crash` event, CHAINING any
  /// existing handlers so the host app's own reporting still runs. Mirrors the
  /// Unity SDK's automatic crash capture.
  static void _installCrashHandlers() {
    if (_crashHandlersInstalled) return;
    _crashHandlersInstalled = true;
    final prevFlutter = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      _trackCrash(details.exceptionAsString(), details.stack?.toString());
      prevFlutter?.call(details);
    };
    final prevPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      _trackCrash(error.toString(), stack.toString());
      return prevPlatform?.call(error, stack) ?? false;
    };
  }

  static void _trackCrash(String message, String? stack) {
    if (!_canCollect) return;
    try {
      _channel.invokeMethod('trackEvent', {
        'eventName': '_crash',
        'properties': jsonEncode(<String, dynamic>{
          'message': message.length > 500 ? message.substring(0, 500) : message,
          if (stack != null && stack.isNotEmpty)
            'stack': stack.length > 2000 ? stack.substring(0, 2000) : stack,
          'fatal': true,
        }),
      });
    } catch (_) {}
  }

  static void _log(String msg) {
    if (_debug) {
      // ignore: avoid_print
      print('[Reflect] $msg');
    }
  }
}
