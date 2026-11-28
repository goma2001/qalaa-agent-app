import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

import 'services/overlay_service.dart';

/// Floating overlay UI (v1.1.5). Runs in its own FlutterEngine
/// (`overlayMain` in main.dart) over other apps. It holds NO call logic and
/// NO token: every state arrives as an [OverlayMessage] from the main app,
/// and every tap goes back the same way. Sizes must match the window size
/// set by showOverlay / resizeOverlay exactly, or the content overflows.
class OverlayApp extends StatefulWidget {
  const OverlayApp({super.key});

  @override
  State<OverlayApp> createState() => _OverlayAppState();
}

enum _Mode { idle, ringing, active }

class _OverlayAppState extends State<OverlayApp> {
  _Mode _mode = _Mode.idle;
  bool _connected = false;
  bool _accepting = false;
  OverlayMessage? _call;

  StreamSubscription<dynamic>? _sub;

  @override
  void initState() {
    super.initState();
    try {
      _sub = FlutterOverlayWindow.overlayListener.listen((event) {
        final msg = OverlayMessage.parse(event);
        if (msg != null) _apply(msg);
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _resize(int width, int height) async {
    try {
      await FlutterOverlayWindow.resizeOverlay(width, height, true);
    } catch (_) {}
  }

  void _apply(OverlayMessage msg) {
    if (!mounted) return;
    switch (msg.kind) {
      case 'status':
        setState(() => _connected = msg.connected ?? false);
        break;
      case 'ringing':
        _call = msg;
        _accepting = false;
        setState(() => _mode = _Mode.ringing);
        unawaited(_resize(320, 216));
        break;
      case 'active':
        _call = msg;
        _accepting = false;
        setState(() => _mode = _Mode.active);
        unawaited(_resize(248, 76));
        break;
      case 'idle':
        _call = null;
        _accepting = false;
        setState(() => _mode = _Mode.idle);
        unawaited(_resize(76, 76));
        break;
    }
  }

  Future<void> _send(OverlayMessage msg) async {
    try {
      await FlutterOverlayWindow.shareData(msg.encode());
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ar'), Locale('en')],
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Directionality(
          textDirection: TextDirection.rtl,
          child: _body(),
        ),
      ),
    );
  }

  Widget _body() {
    switch (_mode) {
      case _Mode.ringing:
        return _ringingCard();
      case _Mode.active:
        return _activeChip();
      case _Mode.idle:
        return _bubble();
    }
  }

  /// Idle chat-head: castle logo + green (connected) / grey dot.
  Widget _bubble() {
    return SizedBox(
      width: 76,
      height: 76,
      child: Stack(
        children: [
          GestureDetector(
            onTap: () => _send(OverlayMessage.open()),
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: const Color(0xFF0B1220),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF22C55E), width: 2),
                boxShadow: const [
                  BoxShadow(color: Colors.black54, blurRadius: 8),
                ],
              ),
              padding: const EdgeInsets.all(8),
              child: Image.asset('assets/logo.png'),
            ),
          ),
          Positioned(
            bottom: 6,
            right: 6,
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: _connected
                    ? const Color(0xFF22C55E)
                    : const Color(0xFF6B7280),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Incoming-call card over any app: name, phone, department + accept/reject.
  Widget _ringingCard() {
    final call = _call;
    final deptLabel = call?.dept == 'billing' ? 'حسابات وفواتير' : 'دعم فني';
    return SizedBox(
      width: 320,
      height: 216,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0B1220),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF22C55E), width: 1.5),
          boxShadow: const [
            BoxShadow(color: Colors.black54, blurRadius: 12),
          ],
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  '📞 مكالمة واردة',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Colors.white),
                ),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF22C55E),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    deptLabel,
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              call?.name ?? 'عميل',
              style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: Colors.white),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              call?.phone ?? '',
              style: const TextStyle(fontSize: 14, color: Color(0xFF9CA3AF)),
              textDirection: TextDirection.ltr,
            ),
            const Spacer(),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: _accepting
                        ? null
                        : () {
                            setState(() => _accepting = true);
                            _send(OverlayMessage.accept(call?.callId ?? 0));
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF22C55E),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    child: _accepting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : const Text('قبول',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () =>
                        _send(OverlayMessage.reject(call?.callId ?? 0)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFEF4444),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    child: const Text('رفض',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Small in-call chip with an End button.
  Widget _activeChip() {
    final call = _call;
    return SizedBox(
      width: 248,
      height: 76,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0B1220),
          borderRadius: BorderRadius.circular(38),
          border: Border.all(color: const Color(0xFF22C55E), width: 1.5),
          boxShadow: const [
            BoxShadow(color: Colors.black54, blurRadius: 8),
          ],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: Color(0xFF22C55E),
                shape: BoxShape.circle,
              ),
              padding: const EdgeInsets.all(6),
              child: Image.asset('assets/logo.png'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'مكالمة جارية',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Colors.white),
                  ),
                  Text(
                    call?.name ?? '',
                    style: const TextStyle(
                        fontSize: 12, color: Color(0xFF9CA3AF)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            ElevatedButton(
              onPressed: () => _send(OverlayMessage.end(call?.callId ?? 0)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEF4444),
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                minimumSize: Size.zero,
              ),
              child: const Text('إنهاء',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    );
  }
}
