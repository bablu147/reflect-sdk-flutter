import 'package:flutter/material.dart';
import 'package:reflect_sdk/reflect_sdk.dart';

// Filled in per E2E run (disposable sandbox app in prod).
const appKey = '__APP_KEY__';
const companyKey = '__COMPANY_KEY__';
const signingSecret = '__SIGNING_SECRET__';

void main() => runApp(const ReflectExampleApp());

class ReflectExampleApp extends StatefulWidget {
  const ReflectExampleApp({super.key});
  @override
  State<ReflectExampleApp> createState() => _State();
}

class _State extends State<ReflectExampleApp> {
  String _status = 'initializing…';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    await Reflect.initialize(const ReflectConfig(
      appKey: appKey,
      companyKey: companyKey,
      signingSecret: signingSecret,
      debug: true,
    ));
    setState(() => _status = 'initialized');
    // Auto-fire a battery ~2.5s after init (headless E2E — no tap).
    await Future.delayed(const Duration(milliseconds: 2500));
    await Reflect.trackEvent('flt_e2e_event', properties: {'platform': 'flutter', 'n': 1});
    await Reflect.trackEvent('level_completed', properties: {'level': 7, 'score': 42000});
    await Reflect.trackRevenue(
        const RevenueParams(amount: 4.99, currency: 'USD', productId: 'coins_500'));
    await Reflect.trackAdRevenue(const AdRevenueParams(
        source: 'applovin_max', revenue: 0.012, currency: 'USD', impressions: 1));
    await Reflect.setUserId('flt_user_42');
    await Reflect.setAudience(['whales', 'beta']);
    await Reflect.flush();
    setState(() => _status = 'fired event battery');
  }

  @override
  Widget build(BuildContext c) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text('Reflect Flutter E2E\n$_status', textAlign: TextAlign.center),
          ),
        ),
      );
}
