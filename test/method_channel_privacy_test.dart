import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reflect_sdk/src/method_channel.dart';
import 'package:reflect_sdk/src/types.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.reflect.sdk/channel');
  final calls = <MethodCall>[];
  String? nativeConsent;
  bool nativeEnabled = true;
  String? rejectedMethod;
  Completer<void>? initializeGate;
  Completer<String?>? consentSyncGate;
  Completer<bool?>? enabledSyncGate;
  Completer<void>? consentGrantGate;
  Completer<void>? consentDenyGate;
  Completer<void>? enableGate;
  Completer<void>? disableGate;
  final deferredResponses = <String, Completer<dynamic>>{};
  final responseValues = <String, dynamic>{};

  Future<void> initialize({bool requireConsent = false}) =>
      ReflectMethodChannel.initialize(
        ReflectConfig(
          appKey: 'test-app',
          captureCrashes: false,
          requireConsent: requireConsent,
        ),
      );

  setUp(() async {
    await ReflectMethodChannel.resetForTesting();
    calls.clear();
    nativeConsent = 'granted';
    nativeEnabled = true;
    rejectedMethod = null;
    initializeGate = null;
    consentSyncGate = null;
    enabledSyncGate = null;
    consentGrantGate = null;
    consentDenyGate = null;
    enableGate = null;
    disableGate = null;
    deferredResponses.clear();
    responseValues.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == rejectedMethod) {
        throw PlatformException(code: 'rejected');
      }
      final deferred = deferredResponses[call.method];
      if (deferred != null) return deferred.future;
      if (responseValues.containsKey(call.method)) {
        return responseValues[call.method];
      }
      switch (call.method) {
        case 'initialize':
          final arguments = Map<String, dynamic>.from(call.arguments as Map);
          if (arguments['initialConsent'] == 'denied') {
            nativeConsent = 'denied';
          }
          if (arguments['initialEnabled'] == false) nativeEnabled = false;
          await initializeGate?.future;
          return null;
        case 'getConsent':
          final gate = consentSyncGate;
          if (gate != null) return gate.future;
          return nativeConsent;
        case 'isEnabled':
          final gate = enabledSyncGate;
          if (gate != null) return gate.future;
          return nativeEnabled;
        case 'setConsent':
          final arguments = Map<String, dynamic>.from(call.arguments as Map);
          await (arguments['granted'] == true
              ? consentGrantGate?.future
              : consentDenyGate?.future);
          nativeConsent = arguments['granted'] == true ? 'granted' : 'denied';
          return null;
        case 'setEnabled':
          final arguments = Map<String, dynamic>.from(call.arguments as Map);
          await (arguments['enabled'] == true
              ? enableGate?.future
              : disableGate?.future);
          nativeEnabled = arguments['enabled'] == true;
          return null;
        default:
          return null;
      }
    });
  });

  tearDown(() async {
    await ReflectMethodChannel.resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('fails closed before and after an invalid native consent sync',
      () async {
    await ReflectMethodChannel.trackEvent('before_initialize', null);
    await ReflectMethodChannel.setUserId('blocked-user');
    await ReflectMethodChannel.setEmail('blocked@example.com');
    expect(calls, isEmpty);
    expect(ReflectMethodChannel.getConsent(), 'denied');

    nativeConsent = null;
    await initialize();

    expect(ReflectMethodChannel.getConsent(), 'denied');
    expect(await ReflectMethodChannel.isEnabled(), isTrue);
    final syncCallCount = calls.length;

    await ReflectMethodChannel.trackEvent(
        'blocked', {'email': 'pii@example.com'});
    await ReflectMethodChannel.trackRevenue(
      const RevenueParams(amount: 1, currency: 'USD'),
    );
    await ReflectMethodChannel.setUserId('blocked-user');
    await ReflectMethodChannel.setUserProperties({'email': 'pii@example.com'});
    await ReflectMethodChannel.setGlobalProperty('email', 'pii@example.com');
    await ReflectMethodChannel.setPartnerParameter('uid', 'blocked-user');
    await ReflectMethodChannel.setExternalDeviceId('blocked-device');
    await ReflectMethodChannel.registerPushToken('blocked-token');
    expect(await ReflectMethodChannel.getInstallUuid(), isEmpty);
    expect(await ReflectMethodChannel.getAttribution(), isNull);
    expect(calls.length, syncCallCount);
  });

  test('pre-init denial and disable gate native automatic startup', () async {
    nativeConsent = 'granted';
    nativeEnabled = true;
    await ReflectMethodChannel.setConsent(false);
    await ReflectMethodChannel.setEnabled(false);
    expect(calls, isEmpty);

    await initialize();
    final initializeCall =
        calls.firstWhere((call) => call.method == 'initialize');
    final initializeArgs =
        Map<String, dynamic>.from(initializeCall.arguments as Map);
    expect(initializeArgs['initialConsent'], 'denied');
    expect(initializeArgs['initialEnabled'], isFalse);
    expect(ReflectMethodChannel.getConsent(), 'denied');
    expect(await ReflectMethodChannel.isEnabled(), isFalse);

    final before = calls.length;
    await ReflectMethodChannel.trackEvent('must_not_start_automatically', null);
    expect(calls.length, before);
  });

  test('requireConsent keeps collection closed without reporting disabled',
      () async {
    nativeConsent = 'denied';
    nativeEnabled = true;
    await initialize(requireConsent: true);

    final initializeCall = calls.firstWhere(
      (call) => call.method == 'initialize',
    );
    final initializeArgs =
        Map<String, dynamic>.from(initializeCall.arguments as Map);
    expect(initializeArgs['requireConsent'], isTrue);
    expect(ReflectMethodChannel.getConsent(), 'denied');
    expect(await ReflectMethodChannel.isEnabled(), isTrue);

    final callsBeforeBlockedEvent = calls.length;
    await ReflectMethodChannel.trackEvent('blocked_without_consent', null);
    expect(calls.length, callsBeforeBlockedEvent);
  });

  test('can remove suppression while consent remains denied', () async {
    nativeConsent = 'denied';
    nativeEnabled = true;
    await initialize(requireConsent: true);

    await ReflectMethodChannel.setEnabled(false);
    expect(await ReflectMethodChannel.isEnabled(), isFalse);

    await ReflectMethodChannel.setEnabled(true);
    expect(await ReflectMethodChannel.isEnabled(), isTrue);
    expect(ReflectMethodChannel.getConsent(), 'denied');
    final callsBeforeBlockedEvent = calls.length;
    await ReflectMethodChannel.trackEvent(
        'still_blocked_without_consent', null);
    expect(calls.length, callsBeforeBlockedEvent);

    await ReflectMethodChannel.setConsent(true);
    await ReflectMethodChannel.trackEvent('allowed_after_separate_grant', null);
    expect(
      calls.where((call) => call.method == 'trackEvent'),
      isNotEmpty,
    );
  });

  test('synchronizes granted consent and permanently clears email on denial',
      () async {
    await initialize();
    expect(ReflectMethodChannel.getConsent(), 'granted');

    await ReflectMethodChannel.setEmail('before@example.com');
    await ReflectMethodChannel.trackEvent('before_denial', null);
    final before = calls.lastWhere((call) => call.method == 'trackEvent');
    final beforeArgs = Map<String, dynamic>.from(before.arguments as Map);
    expect(
      jsonDecode(beforeArgs['properties'] as String),
      containsPair('email', 'before@example.com'),
    );

    await ReflectMethodChannel.setConsent(false);
    await ReflectMethodChannel.setEmail('while-denied@example.com');
    final callsAfterDenial = calls.length;
    await ReflectMethodChannel.trackEvent('while_denied', null);
    expect(calls.length, callsAfterDenial);

    await ReflectMethodChannel.setConsent(true);
    await ReflectMethodChannel.trackEvent('after_regrant', null);
    final after = calls.lastWhere((call) => call.method == 'trackEvent');
    final afterArgs = Map<String, dynamic>.from(after.arguments as Map);
    expect(
      jsonDecode(afterArgs['properties'] as String),
      isNot(contains('email')),
    );
  });

  test('denial and deletion stay locally closed when native rejects', () async {
    await initialize();
    await ReflectMethodChannel.setEmail('denial@example.com');

    rejectedMethod = 'setConsent';
    await expectLater(
      ReflectMethodChannel.setConsent(false),
      throwsA(isA<PlatformException>()),
    );
    expect(ReflectMethodChannel.getConsent(), 'denied');
    final callsAfterRejectedDenial = calls.length;
    await ReflectMethodChannel.trackEvent('blocked_after_denial_error', null);
    expect(calls.length, callsAfterRejectedDenial);

    rejectedMethod = null;
    await ReflectMethodChannel.setConsent(true);
    await ReflectMethodChannel.setEmail('delete@example.com');
    rejectedMethod = 'deleteUserData';
    await expectLater(
      ReflectMethodChannel.deleteUserData(),
      throwsA(isA<PlatformException>()),
    );
    expect(ReflectMethodChannel.getConsent(), 'denied');
    final callsAfterRejectedDelete = calls.length;
    await ReflectMethodChannel.trackEvent('blocked_after_delete_error', null);
    expect(calls.length, callsAfterRejectedDelete);

    // An explicit recovery must not resurrect the email held before deletion.
    rejectedMethod = null;
    await ReflectMethodChannel.setConsent(true);
    await ReflectMethodChannel.setEnabled(true);
    await ReflectMethodChannel.trackEvent('after_explicit_recovery', null);
    final recovered = calls.lastWhere((call) => call.method == 'trackEvent');
    final recoveredArgs = Map<String, dynamic>.from(recovered.arguments as Map);
    expect(
      jsonDecode(recoveredArgs['properties'] as String),
      isNot(contains('email')),
    );
  });

  test('stale grant and enable completions cannot beat newer stop intents',
      () async {
    await initialize();

    consentGrantGate = Completer<void>();
    consentDenyGate = Completer<void>();
    final staleGrant = ReflectMethodChannel.setConsent(true);
    await pumpEventQueue();
    final newerDenial = ReflectMethodChannel.setConsent(false);
    await pumpEventQueue();
    expect(ReflectMethodChannel.getConsent(), 'denied');

    consentDenyGate!.complete();
    await newerDenial;
    consentGrantGate!.complete();
    await staleGrant;
    expect(ReflectMethodChannel.getConsent(), 'denied');

    consentGrantGate = null;
    await ReflectMethodChannel.setConsent(true);
    expect(ReflectMethodChannel.getConsent(), 'granted');

    enableGate = Completer<void>();
    disableGate = Completer<void>();
    final staleEnable = ReflectMethodChannel.setEnabled(true);
    await pumpEventQueue();
    final newerDisable = ReflectMethodChannel.setEnabled(false);
    await pumpEventQueue();

    disableGate!.complete();
    await newerDisable;
    enableGate!.complete();
    await staleEnable;

    final callsBeforeBlockedEvent = calls.length;
    await ReflectMethodChannel.trackEvent('blocked_after_disable_race', null);
    expect(calls.length, callsBeforeBlockedEvent);
  });

  test('privacy stops during initialize are queued and sync cannot reopen them',
      () async {
    initializeGate = Completer<void>();
    consentSyncGate = Completer<String?>();
    enabledSyncGate = Completer<bool?>();

    final initialization = initialize();
    await pumpEventQueue();
    expect(calls.map((call) => call.method), contains('initialize'));

    final denial = ReflectMethodChannel.setConsent(false);
    final disable = ReflectMethodChannel.setEnabled(false);
    final deletion = ReflectMethodChannel.deleteUserData();
    expect(ReflectMethodChannel.getConsent(), 'denied');
    expect(
      calls.map((call) => call.method),
      isNot(contains(anyOf('setConsent', 'setEnabled', 'deleteUserData'))),
    );

    initializeGate!.complete();
    await pumpEventQueue();
    expect(calls.map((call) => call.method), contains('getConsent'));
    expect(calls.map((call) => call.method), isNot(contains('isEnabled')));
    expect(
      calls.map((call) => call.method),
      containsAll(<String>['setConsent', 'setEnabled', 'deleteUserData']),
    );

    consentSyncGate!.complete('granted');
    await pumpEventQueue();
    expect(calls.map((call) => call.method), contains('isEnabled'));
    enabledSyncGate!.complete(true);

    await initialization;
    await denial;
    await disable;
    expect(await deletion, isFalse);

    expect(ReflectMethodChannel.getConsent(), 'denied');
    expect(
      calls.map((call) => call.method),
      containsAll(<String>['setConsent', 'setEnabled', 'deleteUserData']),
    );
    final callsBeforeBlockedEvent = calls.length;
    await ReflectMethodChannel.trackEvent(
        'blocked_after_initialize_race', null);
    ReflectMethodChannel.handleNativeDeepLinkForTesting(
      {'url': 'reflect://blocked-during-init'},
    );
    expect(calls.length, callsBeforeBlockedEvent);
  });

  test('denial redacts every sensitive result that completes after the stop',
      () async {
    await initialize();
    await ReflectMethodChannel.trackEvent('private_debug_event', null);

    for (final method in <String>[
      'getInstallUuid',
      'getAttribution',
      'getAttributionWithTimeout',
      'resolveDeepLink',
      'getLastDeepLink',
      'getInitialDeepLink',
      'requestIosTracking',
      'verifyPurchase',
      'updateConversionValue',
      'getDebugState',
    ]) {
      deferredResponses[method] = Completer<dynamic>();
    }

    final installUuid = ReflectMethodChannel.getInstallUuid();
    final attribution = ReflectMethodChannel.getAttribution();
    final freshAttribution = ReflectMethodChannel.getAttributionWithTimeout(
      const Duration(seconds: 1),
    );
    final resolvedLink =
        ReflectMethodChannel.resolveDeepLink('https://stale.example/link');
    final lastLink = ReflectMethodChannel.getLastDeepLink();
    final initialLink = ReflectMethodChannel.getInitialDeepLink();
    final attStatus = ReflectMethodChannel.requestIosTracking();
    final verification = ReflectMethodChannel.verifyPurchase(
      const PurchaseParams(
        productId: 'private-product',
        price: 9.99,
        currency: 'USD',
        receiptData: 'private-receipt',
      ),
    );
    final conversion = ReflectMethodChannel.updateConversionValue(7);
    final debug = ReflectMethodChannel.debugSnapshot();
    await pumpEventQueue();

    await ReflectMethodChannel.setConsent(false);

    deferredResponses['getInstallUuid']!.complete('stale-install-uuid');
    deferredResponses['getAttribution']!
        .complete('{"partner":"stale-partner"}');
    deferredResponses['getAttributionWithTimeout']!
        .complete('{"partner":"stale-fresh-partner"}');
    deferredResponses['resolveDeepLink']!
        .complete('https://stale.example/resolved');
    deferredResponses['getLastDeepLink']!.complete('reflect://stale-last');
    deferredResponses['getInitialDeepLink']!
        .complete('{"url":"reflect://stale-initial"}');
    deferredResponses['requestIosTracking']!.complete('authorized');
    deferredResponses['verifyPurchase']!.complete({
      'status': 'verified',
      'code': 200,
      'message': 'stale-verification',
    });
    deferredResponses['updateConversionValue']!
        .complete('{"success":true,"method":"stale"}');
    deferredResponses['getDebugState']!.complete({
      'userIdPresent': true,
      'installUuidPresent': true,
    });

    expect(await installUuid, isEmpty);
    expect(await attribution, isNull);
    expect(await freshAttribution, isNull);
    expect(await resolvedLink, isNull);
    expect(await lastLink, isNull);
    expect(await initialLink, isNull);
    expect(await attStatus, 'unavailable');
    expect((await verification).message, 'collection_blocked');
    expect((await conversion).error, 'collection_blocked');
    final debugResult = await debug;
    expect(debugResult['recentEvents'], isEmpty);
    expect(debugResult, isNot(contains('userIdPresent')));
    expect(debugResult, isNot(contains('installUuidPresent')));
  });

  test('deletion redacts an install identifier already in flight', () async {
    await initialize();
    deferredResponses['getInstallUuid'] = Completer<dynamic>();
    final installUuid = ReflectMethodChannel.getInstallUuid();
    await pumpEventQueue();

    expect(await ReflectMethodChannel.deleteUserData(), isFalse);
    deferredResponses['getInstallUuid']!.complete('stale-after-delete');

    expect(await installUuid, isEmpty);
  });

  test('stale delete completion cannot erase a newer profile generation',
      () async {
    await initialize();
    await ReflectMethodChannel.setEmail('old-generation@example.test');
    deferredResponses['deleteUserData'] = Completer<dynamic>();
    final staleDelete = ReflectMethodChannel.deleteUserData();
    await pumpEventQueue();

    await ReflectMethodChannel.setEnabled(true);
    await ReflectMethodChannel.setConsent(true);
    await ReflectMethodChannel.setEmail('fresh-generation@example.test');
    deferredResponses['deleteUserData']!.complete(true);
    expect(await staleDelete, isTrue);

    await ReflectMethodChannel.trackEvent('after_stale_delete', null);
    final event = calls.lastWhere((call) => call.method == 'trackEvent');
    final arguments = Map<String, dynamic>.from(event.arguments as Map);
    expect(
      jsonDecode(arguments['properties'] as String),
      containsPair('email', 'fresh-generation@example.test'),
    );
  });

  test('drops native deep-link and attribution callbacks while denied',
      () async {
    await initialize();
    final deepLinks = <DeepLinkData>[];
    final attributions = <AttributionData>[];
    final deepLinkSubscription =
        ReflectMethodChannel.onDeepLink.listen(deepLinks.add);
    final attributionSubscription =
        ReflectMethodChannel.onAttributionChanged.listen(attributions.add);

    ReflectMethodChannel.handleNativeDeepLinkForTesting(
      {'url': 'reflect://allowed'},
    );
    ReflectMethodChannel.handleNativeAttributionForTesting(
      {'partner': 'allowed'},
    );
    await pumpEventQueue();
    expect(deepLinks.map((value) => value.url), ['reflect://allowed']);
    expect(attributions.map((value) => value.partner), ['allowed']);

    // These callbacks are already queued in Dart when the privacy epoch
    // changes; delivery-time filtering must still drop them.
    ReflectMethodChannel.handleNativeDeepLinkForTesting(
      {'url': 'reflect://queued-before-denial'},
    );
    ReflectMethodChannel.handleNativeAttributionForTesting(
      {'partner': 'queued-before-denial'},
    );
    await ReflectMethodChannel.setConsent(false);
    ReflectMethodChannel.handleNativeDeepLinkForTesting(
      {'url': 'reflect://blocked'},
    );
    ReflectMethodChannel.handleNativeAttributionForTesting(
      {'partner': 'blocked'},
    );
    await pumpEventQueue();
    expect(deepLinks.map((value) => value.url), ['reflect://allowed']);
    expect(attributions.map((value) => value.partner), ['allowed']);

    await deepLinkSubscription.cancel();
    await attributionSubscription.cancel();
  });
}
