import 'package:flutter/material.dart';
import 'reflect.dart';
import 'method_channel.dart';

/// In-app debug overlay (mirrors the Unity SDK's inspector). Shows live SDK
/// state — version, initialized, enabled — and a feed of recently tracked
/// events, with Flush/Refresh actions. Drop it into your app for debug builds:
///
/// ```dart
/// home: ReflectDebugOverlay.wrap(MyHomePage()),  // gate behind kDebugMode
/// ```
class ReflectDebugOverlay extends StatefulWidget {
  const ReflectDebugOverlay({super.key});

  /// Stacks the overlay (bottom-right) over [child]. The convenient drop-in form.
  static Widget wrap(Widget child) => Stack(
        children: [
          child,
          const Positioned(
            right: 12,
            bottom: 90,
            child: SafeArea(child: ReflectDebugOverlay()),
          ),
        ],
      );

  @override
  State<ReflectDebugOverlay> createState() => _ReflectDebugOverlayState();
}

class _ReflectDebugOverlayState extends State<ReflectDebugOverlay> {
  bool _open = false;
  Map<String, dynamic> _snap = const {};

  Future<void> _refresh() async {
    final s = await Reflect.debugSnapshot();
    if (mounted) setState(() => _snap = s);
  }

  String _v(String k) => '${_snap[k] ?? '—'}';

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: _open ? _panel() : _fab(),
      );

  Widget _fab() => FloatingActionButton.small(
        heroTag: 'reflect_debug_overlay',
        backgroundColor: Colors.deepPurple,
        onPressed: () {
          _refresh();
          setState(() => _open = true);
        },
        child: const Icon(Icons.bug_report, color: Colors.white),
      );

  Widget _panel() => Container(
        width: 280,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Text('Reflect SDK',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white, size: 18),
                  onPressed: () => setState(() => _open = false),
                ),
              ],
            ),
            _row('version', '${Reflect.sdkVersion} / ${_v('sdkVersion')}'),
            _row('enabled', '${_v('trackingEnabled')}  offline:${_v('offlineMode')}'),
            _row('consent', '${_v('consentState')}  ad:${_v('advertisingConsent')}'),
            _row('session', '#${_v('sessionCount')}.${_v('subsessionCount')}  open:${_v('sessionOpen')}'),
            _row('queue', 'q:${_v('queueSize')}  dropped:${_v('droppedCount')}  retry:${_v('headRetryCount')}'),
            _row('attribution', '${(_snap['attribution'] as Map?)?['partner'] ?? 'none'}'),
            const Divider(color: Colors.white24),
            const Text('Recent events',
                style: TextStyle(color: Colors.white70, fontSize: 11)),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: ReflectMethodChannel.debugEventLog.isEmpty
                      ? const [
                          Text('(none yet)',
                              style: TextStyle(color: Colors.white38, fontSize: 11))
                        ]
                      : ReflectMethodChannel.debugEventLog
                          .map((e) => Text(e,
                              style: const TextStyle(
                                  color: Colors.greenAccent,
                                  fontSize: 11,
                                  fontFamily: 'monospace')))
                          .toList(),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                TextButton(
                    onPressed: () => Reflect.flush(),
                    child: const Text('Flush', style: TextStyle(color: Colors.white))),
                TextButton(
                    onPressed: _refresh,
                    child: const Text('Refresh', style: TextStyle(color: Colors.white))),
              ],
            ),
          ],
        ),
      );

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text('$k: $v', style: const TextStyle(color: Colors.white, fontSize: 12)),
      );
}
