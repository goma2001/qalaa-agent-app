import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api.dart';
import 'callkit_service.dart';
import 'decline_nonce.dart';

/// FCM push (v1.2.0): wakes the app for an incoming call even when it is
/// fully closed.
///
/// Why this exists at all: the floating overlay button alone CANNOT deliver
/// calls to a closed app — the WebSocket and the ringing live in the main
/// isolate, which dies with the app, and the overlay bubble (a separate
/// engine) stays visible but deaf. A high-priority FCM data message wakes
/// the app process even when it is fully killed, so the call gets through.
///
/// The server sends a DATA-ONLY message (no `notification` block):
/// `{type:'call:ringing', call_id, client_name, client_phone, department,
/// inquiry?}` with Android priority HIGH, collapse key 'call-' plus the
/// call id, ttl 86400s. (`inquiry` is pending a one-line server change
/// in `sendFcmRing` — until then it is simply absent.) The app shows
/// the notification itself — never let FCM display one, so foreground
/// and background stay on one path.

/// Background message handler: runs in its own isolate when a data message
/// arrives while the app is killed or backgrounded.
///
/// v1.2.3: shows the real incoming-call UI (flutter_callkit_incoming)
/// instead of the plain notification — full-screen activity + native
/// ringtone + answer/decline. The plain notification (v1.2.0 path) is
/// kept only as a fallback when CallKit fails to show. Never crashes
/// the isolate: a failed push must never kill the ring.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  final data = message.data;
  if (data['type'] != 'call:ringing') return;
  // v1.2.4: drain a pending decline nonce FIRST. A decline from the
  // killed-app CallKit UI writes the nonce (native reporter in the
  // vendored plugin); the server re-pushes the same call roughly every
  // 45 s, so this push may be its re-ring — POST the reject and do NOT
  // re-show the UI for it. Returns true when this push IS the declined
  // call's re-ring.
  final declinedCall = await FcmService.drainPendingDecline(data);
  if (declinedCall) return;
  final callId = int.tryParse((data['call_id'] ?? '').toString());
  var shown = false;
  if (callId != null) {
    shown = await CallKitService.showIncomingCall(
      callId: callId,
      name: (data['client_name'] ?? '').toString(),
      phone: (data['client_phone'] ?? '').toString(),
      department: (data['department'] ?? 'tech').toString(),
      inquiry: (data['inquiry'] as String?),
    );
  }
  if (!shown) {
    await FcmService.showCallNotification(data);
  }
}

class FcmService {
  FcmService(this._api);

  final ApiClient _api;

  static const _channelId = 'qalaa_calls_fcm';
  static const _channelName = 'مكالمات واردة';
  static const _channelDescription =
      'إشعار فوري بمكالمة واردة حتى والتطبيق مقفول';

  static final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();

  /// Shows the incoming-call notification for an FCM data message.
  /// A pure function of [data] — used by the background handler as the
  /// FALLBACK when CallKit fails to show (v1.2.3), and the only path in
  /// v1.2.0. Tolerant of missing fields (never throws for a malformed
  /// payload).
  static Future<void> showCallNotification(Map<String, dynamic> data) async {
    try {
      if (data['type'] != 'call:ringing') return;
      final callId = int.tryParse((data['call_id'] ?? '').toString()) ?? 0;
      final name = (data['client_name'] ?? '').toString();
      final phone = (data['client_phone'] ?? '').toString();
      final dept = (data['department'] ?? 'tech').toString();
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _notifications.initialize(
        settings: const InitializationSettings(android: androidInit),
      );
      const channel = AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDescription,
        importance: Importance.max,
      );
      await _notifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(channel);
      // The notification id IS the call id: a re-ring (same call) updates
      // the same notification instead of stacking a new one.
      await _notifications.show(
        id: callId,
        title: '📞 مكالمة واردة — $name',
        body: '$phone • ${deptLabel(dept)}',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            channelDescription: _channelDescription,
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.call,
            // Full-screen intent (Android 14+ needs the USE_FULL_SCREEN_INTENT
            // permission, in the manifest): pops the call over the lock
            // screen. If the system blocks it, the notification still shows
            // as a heads-up banner and tapping it opens the app.
            fullScreenIntent: true,
            showWhen: true,
          ),
        ),
        payload: callId.toString(),
      );
    } catch (_) {
      // A notification must never crash the background isolate.
    }
  }

  /// v1.2.1: current system state (no prompt): false when the user denied
  /// the permission or switched notifications off in Settings. The home
  /// screen uses this to show the warning card — without it a denied
  /// permission fails silently forever (the 1.2.0 closed-app test).
  static Future<bool> areNotificationsEnabled() async {
    try {
      return await _notifications
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.areNotificationsEnabled() ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Drains a pending decline nonce (v1.2.4) — see [DeclineNonce].
  /// Returns true when this push is the re-ring of the declined call
  /// (the caller must NOT re-show the CallKit UI for it). A nonce for
  /// a DIFFERENT call is also drained opportunistically: its reject is
  /// posted and the UI for this call shows normally. Never throws; a
  /// failure keeps the nonce for the next layer (the next re-push, or
  /// the app-start reconcile).
  static Future<bool> drainPendingDecline(Map<String, dynamic> data) async {
    try {
      final nonceCallId = await DeclineNonce.read();
      if (nonceCallId == null) return false;
      final incomingId = (data['call_id'] ?? '').toString();
      final isReRing = DeclineNonce.isReRingOfDeclinedCall(
        nonceCallId: nonceCallId,
        incomingCallId: incomingId,
      );
      final posted = await _postRejectForNonce(nonceCallId);
      if (posted) await DeclineNonce.clear(nonceCallId);
      return isReRing;
    } catch (_) {
      return false;
    }
  }

  /// POSTs the reject for a declined call id from the background
  /// isolate. Returns true when the outcome is terminal (200, or
  /// 404/409/403 — the call is already gone or belongs to another
  /// agent) and false when it must be retried later (no token, no
  /// network, 5xx). The token comes from flutter_secure_storage,
  /// which is registered in the FCM background isolate (same as
  /// flutter_local_notifications in the v1.2.0 handler).
  static Future<bool> _postRejectForNonce(String callId) async {
    try {
      final id = int.tryParse(callId);
      if (id == null) return true; // Malformed nonce: drop it.
      const storage = FlutterSecureStorage();
      final token = await storage.read(key: 'qalaa_token');
      if (token == null || token.isEmpty) return false;
      final api = ApiClient()..setToken(token);
      try {
        await api.rejectCall(id);
        return true;
      } on ApiError catch (e) {
        return e.statusCode == 404 ||
            e.statusCode == 409 ||
            e.statusCode == 403;
      }
    } catch (_) {
      return false;
    }
  }

  /// Sends this device's FCM token to the server (after login, and on
  /// every app start while logged in — tokens rotate). Silent on failure:
  /// the WS ring still works without a token.
  ///
  /// NOTE: `getToken` / `onTokenRefresh` are deprecated in
  /// firebase_messaging 17.x in favour of the FID registration APIs
  /// (`register()` + `onRegistered`). The classic registration token is
  /// kept deliberately: the server's FCM send is validated against real
  /// FCM responses for registration tokens, while FID-as-`message.token`
  /// is unverified from here. Revisit when the FID path is proven.
  Future<void> register() async {
    try {
      // ignore: deprecated_member_use
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null && token.isNotEmpty) {
        await _api.registerFcmToken(token);
      }
    } catch (_) {}
  }

  /// Clears the stored token on the server (logout) — best effort.
  Future<void> unregister() async {
    try {
      await _api.registerFcmToken('');
    } catch (_) {}
  }

  /// Foreground messages + token refresh. [onRingData] receives the data
  /// map of every `call:ringing` message that arrives while the app is in
  /// the foreground (background/killed goes through the top-level handler
  /// above, never here).
  void listen(void Function(Map<String, dynamic> data) onRingData) {
    FirebaseMessaging.onMessage.listen((RemoteMessage m) {
      if (m.data['type'] == 'call:ringing') onRingData(m.data);
    });
    // ignore: deprecated_member_use
    FirebaseMessaging.instance.onTokenRefresh.listen(
      (_) => unawaited(register()),
    );
  }
}
