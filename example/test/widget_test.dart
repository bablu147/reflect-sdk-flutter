import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:reflect_sdk_example/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sdkChannel = MethodChannel('com.reflect.sdk/channel');
  final calls = <MethodCall>[];

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(sdkChannel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'getConsent':
          return 'granted';
        case 'isEnabled':
          return true;
        default:
          return null;
      }
    });
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(sdkChannel, null);
  });

  testWidgets('initializes and runs the example event battery', (tester) async {
    await tester.pumpWidget(const ReflectExampleApp());
    expect(find.textContaining('initializing'), findsOneWidget);

    await tester.pump();
    expect(find.textContaining('initialized'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2500));
    await tester.pump();

    expect(find.textContaining('fired event battery'), findsOneWidget);
    expect(calls.map((call) => call.method), [
      'initialize',
      'getConsent',
      'isEnabled',
      'trackEvent',
      'trackEvent',
      'trackRevenue',
      'trackAdRevenue',
      'setUserId',
      'trackEvent',
      'flush',
    ]);
  });
}
