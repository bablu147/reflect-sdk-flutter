/// Reflect MMP SDK for Flutter.
///
/// Mobile attribution, event tracking, deep linking, and SKAN support.
///
/// ```dart
/// import 'package:reflect_sdk/reflect_sdk.dart';
///
/// await Reflect.initialize(ReflectConfig(appKey: 'YOUR_APP_KEY'));
/// Reflect.trackEvent('level_complete', properties: {'level': 5});
/// Reflect.trackRevenue(RevenueParams(amount: 4.99, currency: 'USD'));
/// ```
library reflect_sdk;

export 'src/types.dart';
export 'src/reflect.dart';
export 'src/standard_events.dart';
export 'src/event_validator.dart';
export 'src/integrations.dart';
export 'src/debug_overlay.dart';
