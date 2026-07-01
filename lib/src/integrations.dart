import 'reflect.dart';
import 'types.dart';

/// Mediation ad-revenue integration helpers — mirror the Unity SDK's
/// AdMob/MAX/LevelPlay integrations. Call these from your ad SDK's
/// impression-level revenue callbacks; they map the SDK's payload into a
/// Reflect `_ad_impression` event WITHOUT the Reflect SDK taking a hard
/// dependency on any ad package (you pass the values you already get).
///
/// Flutter's mediation packages expose revenue via per-ad Dart callbacks, so —
/// unlike Unity, which compile-time hooks the mediation SDK's static delegates —
/// the host wires the callback ONCE. Copy-paste one-liners:
///
/// ```dart
/// // applovin_max
/// AppLovinMAX.setAdRevenueCallback((ad) => ReflectMax.trackAdRevenue(
///     revenue: ad.revenue, adUnitId: ad.adUnitId, adFormat: ad.adFormat,
///     networkName: ad.networkName, placement: ad.placement,
///     precision: ad.revenuePrecision));
///
/// // google_mobile_ads (per ad's onPaidEvent)
/// ad.onPaidEvent = (ad, value, precision, currency) => ReflectAdMob.trackAdImpression(
///     valueMicros: value, currencyCode: currency, adUnitId: ad.adUnitId,
///     precision: precision.name);
///
/// // ironsource_mediation (LevelPlayImpressionDataListener)
/// onImpressionSuccess: (imp) => ReflectLevelPlay.trackAdRevenue(
///     revenue: imp?.revenue ?? 0, adUnit: imp?.adUnit ?? '',
///     adNetwork: imp?.adNetwork, placement: imp?.placement,
///     precision: imp?.precision);
/// ```

/// AppLovin MAX. Call from `OnAdRevenuePaid` (MAX reports revenue in USD).
class ReflectMax {
  static Future<void> trackAdRevenue({
    required double revenue,
    required String adUnitId,
    required String adFormat,
    String? networkName,
    String? placement,
    String? precision,
  }) =>
      Reflect.trackAdRevenue(AdRevenueParams(
        source: 'applovin_max',
        revenue: revenue,
        currency: 'USD',
        adNetwork: networkName,
        adUnit: adUnitId,
        adPlacement: placement,
        adFormat: adFormat,
        precision: precision,
      ));
}

/// Google AdMob. Call from the paid-event handler — `valueMicros` is in
/// micro-units of `currencyCode` (divide by 1,000,000).
class ReflectAdMob {
  static Future<void> trackAdImpression({
    required int valueMicros,
    required String currencyCode,
    required String adUnitId,
    String? networkName,
    String? adFormat,
    String? placement,
    String? precision,
  }) =>
      Reflect.trackAdRevenue(AdRevenueParams(
        source: 'admob',
        revenue: valueMicros / 1000000.0,
        currency: currencyCode,
        adNetwork: networkName,
        adUnit: adUnitId,
        adPlacement: placement,
        adFormat: adFormat,
        precision: precision,
      ));
}

/// ironSource LevelPlay. Call from the impression-level revenue callback.
class ReflectLevelPlay {
  static Future<void> trackAdRevenue({
    required double revenue,
    required String adUnit,
    String currency = 'USD',
    String? adNetwork,
    String? placement,
    String? adFormat,
    String? precision,
  }) =>
      Reflect.trackAdRevenue(AdRevenueParams(
        source: 'ironsource',
        revenue: revenue,
        currency: currency,
        adNetwork: adNetwork,
        adUnit: adUnit,
        adPlacement: placement,
        adFormat: adFormat,
        precision: precision,
      ));
}
