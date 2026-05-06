/// Standard event names and typed helpers for the Reflect SDK.
///
/// These match the MMP taxonomy used by AppsFlyer, Adjust, and Firebase Analytics.
/// Use the constants or helper methods to ensure consistent naming.
library;

import 'reflect.dart';

/// Pre-defined event name constants and typed helper methods.
class ReflectStandardEvents {
  ReflectStandardEvents._();

  // ── Lifecycle ─────────────────────────────────────────────────────────────
  static const String appInstall = 'app_install';
  static const String appOpen = 'app_open';
  static const String appFirstOpen = 'app_first_open';
  static const String sessionStart = 'session_start';
  static const String sessionEnd = 'session_end';

  // ── Identity ──────────────────────────────────────────────────────────────
  static const String signUp = 'sign_up';
  static const String login = 'login';

  // ── Onboarding ────────────────────────────────────────────────────────────
  static const String tutorialBegin = 'tutorial_begin';
  static const String tutorialComplete = 'tutorial_complete';

  // ── Progression ───────────────────────────────────────────────────────────
  static const String levelStart = 'level_start';
  static const String levelUp = 'level_up';
  static const String levelComplete = 'level_complete';
  static const String achievementUnlocked = 'achievement_unlocked';

  // ── Content ───────────────────────────────────────────────────────────────
  static const String viewItem = 'view_item';
  static const String search = 'search';
  static const String share = 'share';
  static const String rate = 'rate';

  // ── Commerce ──────────────────────────────────────────────────────────────
  static const String addToCart = 'add_to_cart';
  static const String beginCheckout = 'begin_checkout';
  static const String purchase = 'purchase';
  static const String subscribe = 'subscribe';
  static const String startTrial = 'start_trial';
  static const String trialConverted = 'trial_converted';
  static const String subscriptionRenewed = 'subscription_renewed';
  static const String subscriptionCancelled = 'subscription_cancelled';
  static const String subscriptionRefunded = 'subscription_refunded';

  // ── Advertising ───────────────────────────────────────────────────────────
  static const String adImpression = 'ad_impression';
  static const String adClick = 'ad_click';

  // ── Typed Helpers ─────────────────────────────────────────────────────────

  static Future<void> signUpWith(String method, {Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'method': method, ...?extra};
    return Reflect.trackEvent(signUp, properties: props);
  }

  static Future<void> loginWith(String method, {Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'method': method, ...?extra};
    return Reflect.trackEvent(login, properties: props);
  }

  static Future<void> tutorialCompleted({int? step, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{if (step != null) 'step': step, ...?extra};
    return Reflect.trackEvent(tutorialComplete, properties: props);
  }

  static Future<void> levelStarted(int level, {int? score, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'level': level, if (score != null) 'score': score, ...?extra};
    return Reflect.trackEvent(levelStart, properties: props);
  }

  static Future<void> levelAchieved(int level, {int? score, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'level': level, if (score != null) 'score': score, ...?extra};
    return Reflect.trackEvent(levelUp, properties: props);
  }

  static Future<void> levelCompleted(int level, {int? score, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'level': level, if (score != null) 'score': score, ...?extra};
    return Reflect.trackEvent(levelComplete, properties: props);
  }

  static Future<void> achievement(String achievementId, {Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'achievement_id': achievementId, ...?extra};
    return Reflect.trackEvent(achievementUnlocked, properties: props);
  }

  static Future<void> viewedItem(String contentType, String itemId, {Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'content_type': contentType, 'item_id': itemId, ...?extra};
    return Reflect.trackEvent(viewItem, properties: props);
  }

  static Future<void> searchPerformed(String query, {Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'query': query, ...?extra};
    return Reflect.trackEvent(search, properties: props);
  }

  static Future<void> shared(String contentType, String itemId, {Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'content_type': contentType, 'item_id': itemId, ...?extra};
    return Reflect.trackEvent(share, properties: props);
  }

  static Future<void> rated(double rating, {Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'rating': rating, ...?extra};
    return Reflect.trackEvent(rate, properties: props);
  }

  static Future<void> addedToCart(String sku, double price, String currencyCode, {int quantity = 1, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{
      'sku': sku, 'price': price, 'currency': currencyCode, 'quantity': quantity,
      ...?extra,
    };
    return Reflect.trackEvent(addToCart, properties: props);
  }

  static Future<void> checkoutBegan(double cartValue, String currencyCode, {int? itemCount, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{
      'cart_value': cartValue, 'currency': currencyCode,
      if (itemCount != null) 'item_count': itemCount,
      ...?extra,
    };
    return Reflect.trackEvent(beginCheckout, properties: props);
  }

  static Future<void> trialStarted(String productId, double price, String currencyCode, {String? transactionId, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{
      'product_id': productId, 'price': price, 'currency': currencyCode,
      if (transactionId != null) 'transaction_id': transactionId,
      ...?extra,
    };
    return Reflect.trackEvent(startTrial, properties: props);
  }

  static Future<void> trialConvertedTo(String productId, double price, String currencyCode, {String? transactionId, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{
      'product_id': productId, 'price': price, 'currency': currencyCode,
      if (transactionId != null) 'transaction_id': transactionId,
      ...?extra,
    };
    return Reflect.trackEvent(trialConverted, properties: props);
  }

  static Future<void> subscriptionDidRenew(String productId, double price, String currencyCode, {String? transactionId, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{
      'product_id': productId, 'price': price, 'currency': currencyCode,
      if (transactionId != null) 'transaction_id': transactionId,
      ...?extra,
    };
    return Reflect.trackEvent(subscriptionRenewed, properties: props);
  }

  static Future<void> subscriptionDidCancel(String productId, {String? reason, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{
      'product_id': productId,
      if (reason != null) 'reason': reason,
      ...?extra,
    };
    return Reflect.trackEvent(subscriptionCancelled, properties: props);
  }

  static Future<void> subscriptionDidRefund(String productId, double amount, String currencyCode, {String? transactionId, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{
      'product_id': productId, 'amount': amount, 'currency': currencyCode,
      if (transactionId != null) 'transaction_id': transactionId,
      ...?extra,
    };
    return Reflect.trackEvent(subscriptionRefunded, properties: props);
  }

  static Future<void> adShown(String adNetwork, String adFormat, {double? revenue, String? currencyCode, Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{
      'ad_network': adNetwork, 'ad_format': adFormat,
      if (revenue != null) 'revenue': revenue,
      if (currencyCode != null) 'currency': currencyCode,
      ...?extra,
    };
    return Reflect.trackEvent(adImpression, properties: props);
  }

  static Future<void> adClicked(String adNetwork, String adFormat, {Map<String, dynamic>? extra}) {
    final props = <String, dynamic>{'ad_network': adNetwork, 'ad_format': adFormat, ...?extra};
    return Reflect.trackEvent(adClick, properties: props);
  }
}
