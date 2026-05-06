import 'package:flutter/material.dart';
import 'package:reflect_sdk/reflect_sdk.dart';

const appKey = 'YOUR_APP_KEY'; // Replace with your Reflect app key

void main() {
  runApp(const ReflectExampleApp());
}

class ReflectExampleApp extends StatelessWidget {
  const ReflectExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Reflect SDK Demo',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0E13),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF238636),
          surface: Color(0xFF161B22),
        ),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String _installUuid = '';
  AttributionData? _attribution;
  DeepLinkData? _deepLink;
  final List<String> _log = [];

  void _addLog(String msg) {
    setState(() {
      _log.insert(0, '[${TimeOfDay.now().format(context)}] $msg');
      if (_log.length > 50) _log.removeLast();
    });
  }

  @override
  void initState() {
    super.initState();
    _initSdk();
  }

  Future<void> _initSdk() async {
    // 1. Initialize SDK
    await Reflect.initialize(const ReflectConfig(
      appKey: appKey,
      debug: true,
    ));
    _addLog('SDK initialized');

    // 2. Get install UUID
    final uuid = await Reflect.getInstallUuid();
    setState(() => _installUuid = uuid);
    _addLog('Install UUID: $uuid');

    // 3. Listen for deep links
    Reflect.onDeepLink.listen((data) {
      setState(() => _deepLink = data);
      _addLog('Deep link: ${data.url}');
    });

    // 4. Check initial deep link
    final initialDl = await Reflect.getInitialDeepLink();
    if (initialDl != null) {
      setState(() => _deepLink = initialDl);
      _addLog('Initial deep link: ${initialDl.url}');
    }

    // 5. Get attribution
    final attr = await Reflect.getAttribution();
    if (attr != null) {
      setState(() => _attribution = attr);
      _addLog('Attribution: ${attr.type} via ${attr.partner}');
    }
  }

  void _trackLevelComplete() {
    Reflect.trackEvent('level_complete', properties: {
      'level': 5,
      'score': 12500,
      'time_s': 42,
    });
    _addLog('Tracked: level_complete');
  }

  void _trackPurchase() {
    Reflect.trackRevenue(RevenueParams(
      amount: 4.99,
      currency: 'USD',
      productId: 'com.example.gems_pack_1',
      transactionId: 'txn_${DateTime.now().millisecondsSinceEpoch}',
      revenueType: 'purchase',
    ));
    _addLog('Tracked: revenue \$4.99 USD');
  }

  Future<void> _updateSkan() async {
    final result = await Reflect.updateConversionValue(
      15,
      coarseValue: 'medium',
    );
    _addLog('SKAN update: ${result.success ? "OK" : result.error}');
  }

  void _setUser() {
    Reflect.setUserId('user_12345');
    Reflect.setUserProperties({'tier': 'premium', 'level': 42});
    _addLog('Set user: user_12345 (premium, level 42)');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text('Reflect SDK Demo',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Flutter', style: TextStyle(fontSize: 14, color: Colors.grey[600])),
            const SizedBox(height: 20),

            // Status card
            _buildCard('Status', [
              _mono('UUID: ${_installUuid.isEmpty ? "loading..." : _installUuid}'),
              _mono('Attribution: ${_attribution != null ? "${_attribution!.type} / ${_attribution!.partner}" : "none"}'),
              _mono('Deep link: ${_deepLink != null ? _deepLink!.url : "none"}'),
            ]),

            // Actions card
            _buildCard('Track Events', [
              _btn('Track: level_complete', _trackLevelComplete),
              _btn('Track: revenue \$4.99', _trackPurchase),
              _btn('Update SKAN CV: 15', _updateSkan),
              _btn('Set User ID', _setUser),
              _btn('Flush', () {
                Reflect.flush();
                _addLog('Flushed');
              }, color: const Color(0xFF333333)),
            ]),

            // Log card
            _buildCard('Log', [
              if (_log.isEmpty)
                Text('No events yet',
                    style: TextStyle(fontSize: 11, color: Colors.grey[700], fontFamily: 'monospace')),
              ..._log.map((entry) => Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(entry,
                        style: TextStyle(fontSize: 11, color: Colors.grey[600], fontFamily: 'monospace')),
                  )),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(String title, List<Widget> children) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF30363D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white)),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  Widget _mono(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(text,
          style: TextStyle(fontSize: 12, color: Colors.grey[500], fontFamily: 'monospace')),
    );
  }

  Widget _btn(String label, VoidCallback onPressed, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: color ?? const Color(0xFF238636),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
          ),
          child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}
