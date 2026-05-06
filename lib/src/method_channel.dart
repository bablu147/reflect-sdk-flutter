import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'types.dart';

/// Platform channel implementation for Reflect SDK.
class ReflectMethodChannel {
  static const MethodChannel _channel = MethodChannel('com.reflect.sdk/channel');
  static const EventChannel _deepLinkChannel =
      EventChannel('com.reflect.sdk/deep_links');

  static bool _initialized = false;
  static bool _debug = false;
  static final StreamController<DeepLinkData> _deepLinkController =
      StreamController<DeepLinkData>.broadcast();

  /// Initialize the native SDK.
  static Future<void> initialize(ReflectConfig config) async {
    if (_initialized) return;
    _debug = config.debug ?? false;

    await _channel.invokeMethod('initialize', config.toJson());
    _initialized = true;

    // Listen for deep link events from native
    _deepLinkChannel.receiveBroadcastStream().listen((event) {
      if (event is Map) {
        final data = DeepLinkData.fromJson(Map<String, dynamic>.from(event));
        _deepLinkController.add(data);
      }
    });

    _log('Initialized with appKey: ${config.appKey}');
  }

  /// Track a named event.
  static Future<void> trackEvent(
      String eventName, Map<String, dynamic>? properties) async {
    if (!_initialized) return;
    await _channel.invokeMethod('trackEvent', {
      'eventName': eventName,
      'properties': properties != null ? jsonEncode(properties) : null,
    });
    _log('trackEvent: $eventName');
  }

  /// Track a revenue event.
  static Future<void> trackRevenue(RevenueParams params) async {
    if (!_initialized) return;
    await _channel.invokeMethod('trackRevenue', params.toJson());
    _log('trackRevenue: ${params.amount} ${params.currency}');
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

  /// Set user-level properties.
  static Future<void> setUserProperties(
      Map<String, dynamic> properties) async {
    if (!_initialized) return;
    await _channel
        .invokeMethod('setUserProperties', {'properties': jsonEncode(properties)});
  }

  /// Grant or revoke advertising ID consent.
  static Future<void> setAdvertisingConsent(bool granted) async {
    if (!_initialized) return;
    await _channel.invokeMethod('setAdvertisingConsent', {'granted': granted});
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
