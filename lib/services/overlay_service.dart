import 'dart:async';
import 'dart:convert';

import 'package:flutter_overlay_window/flutter_overlay_window.dart';

/// Floating overlay button (v1.1.5): a small castle button that stays on
/// screen over other apps even when the main app is closed, so an incoming
/// call shows instantly. State flows one way through tiny JSON messages
/// over [FlutterOverlayWindow.shareData] / [overlayListener]:
///
/// main -> overlay: `status` (connected), `ringing` (call card),
/// `active` (in-call chip), `idle` (back to the bubble).
/// overlay -> main: `open` (tap the bubble), `accept` / `reject` / `end`
/// (call id). The main isolate owns all call logic (REST + WebRTC); the
/// overlay is only a remote control + display.
///
/// Every plugin call is guarded: in widget tests (or if the plugin fails)
/// the overlay simply stays off instead of crashing the app.
class OverlayMessage {
  const OverlayMessage._({
    required this.kind,
    this.callId,
    this.connected,
    this.name,
    this.phone,
    this.dept,
  });

  factory OverlayMessage.status({required bool connected}) =>
      OverlayMessage._(kind: 'status', connected: connected);

  factory OverlayMessage.ringing({
    required int callId,
    required String name,
    required String phone,
    required String dept,
  }) =>
      OverlayMessage._(
          kind: 'ringing', callId: callId, name: name, phone: phone, dept: dept);

  factory OverlayMessage.active({
    required int callId,
    required String name,
    required String phone,
  }) =>
      OverlayMessage._(kind: 'active', callId: callId, name: name, phone: phone);

  factory OverlayMessage.idle() => const OverlayMessage._(kind: 'idle');

  factory OverlayMessage.open() => const OverlayMessage._(kind: 'open');

  factory OverlayMessage.accept(int callId) =>
      OverlayMessage._(kind: 'accept', callId: callId);

  factory OverlayMessage.reject(int callId) =>
      OverlayMessage._(kind: 'reject', callId: callId);

  factory OverlayMessage.end(int callId) =>
      OverlayMessage._(kind: 'end', callId: callId);

  final String kind;
  final int? callId;
  final bool? connected;
  final String? name;
  final String? phone;
  final String? dept;

  /// Parse a message received over the overlay channel. Returns null for
  /// anything malformed — never throws.
  static OverlayMessage? parse(dynamic raw) {
    try {
      if (raw is! String) return null;
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return null;
      final kind = map['kind'];
      if (kind is! String) return null;
      int? id;
      final rawId = map['id'];
      if (rawId is int) id = rawId;
      bool? connected;
      final rawConnected = map['connected'];
      if (rawConnected is bool) connected = rawConnected;
      String? str(dynamic v) => v is String ? v : null;
      switch (kind) {
        case 'status':
          if (connected == null) return null;
          return OverlayMessage.status(connected: connected);
        case 'ringing':
          if (id == null) return null;
          return OverlayMessage.ringing(
            callId: id,
            name: str(map['name']) ?? 'عميل',
            phone: str(map['phone']) ?? '',
            dept: str(map['dept']) ?? 'tech',
          );
        case 'active':
          if (id == null) return null;
          return OverlayMessage.active(
            callId: id,
            name: str(map['name']) ?? 'عميل',
            phone: str(map['phone']) ?? '',
          );
        case 'idle':
          return OverlayMessage.idle();
        case 'open':
          return OverlayMessage.open();
        case 'accept':
        case 'reject':
        case 'end':
          if (id == null) return null;
          if (kind == 'accept') return OverlayMessage.accept(id);
          if (kind == 'reject') return OverlayMessage.reject(id);
          return OverlayMessage.end(id);
        default:
          return null;
      }
    } catch (_) {
      return null;
    }
  }

  String encode() {
    final map = <String, dynamic>{'kind': kind};
    if (callId != null) map['id'] = callId;
    if (connected != null) map['connected'] = connected;
    if (name != null) map['name'] = name;
    if (phone != null) map['phone'] = phone;
    if (dept != null) map['dept'] = dept;
    return jsonEncode(map);
  }
}

/// Thin guarded wrapper around flutter_overlay_window. All methods are
/// no-ops (returning false where applicable) when the plugin is unavailable.
class OverlayService {
  OverlayService({required this.onMessage});

  final void Function(OverlayMessage msg) onMessage;

  bool _shown = false;
  StreamSubscription<dynamic>? _sub;

  bool get isShown => _shown;

  /// Check only — never opens Settings.
  Future<bool> isPermissionGranted() async {
    try {
      return await FlutterOverlayWindow.isPermissionGranted();
    } catch (_) {
      return false;
    }
  }

  /// Opens the system "Display over other apps" settings page and returns
  /// true once the permission is granted. Call only from a user gesture
  /// (the home-screen toggle), never automatically at login.
  Future<bool> requestPermission() async {
    try {
      return (await FlutterOverlayWindow.requestPermission()) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Show the idle floating bubble. Safe to call repeatedly; [isShown] is
  /// set only when the platform call succeeds.
  Future<void> show() async {
    try {
      await FlutterOverlayWindow.showOverlay(
        height: 76,
        width: 76,
        alignment: OverlayAlignment.bottomRight,
        flag: OverlayFlag.defaultFlag,
        enableDrag: true,
        positionGravity: PositionGravity.auto,
        overlayTitle: 'قلعة نت الموظف',
        overlayContent: 'زر عائم — متصل وجاهز للمكالمات',
      );
      _shown = true;
    } catch (_) {
      _shown = false;
    }
  }

  Future<void> hide() async {
    try {
      await FlutterOverlayWindow.closeOverlay();
    } catch (_) {}
    _shown = false;
  }

  /// Push a state message to the overlay. Harmless when the overlay is
  /// not showing.
  Future<void> push(OverlayMessage msg) async {
    try {
      await FlutterOverlayWindow.shareData(msg.encode());
    } catch (_) {}
  }

  /// Listen for taps/actions from the overlay. Attach once per login.
  void listen() {
    if (_sub != null) return;
    try {
      _sub = FlutterOverlayWindow.overlayListener.listen((event) {
        final msg = OverlayMessage.parse(event);
        if (msg != null) onMessage(msg);
      });
    } catch (_) {}
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
  }
}
