import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Incoming-call UI (v1.2.3) via flutter_callkit_incoming 3.1.6.
///
/// Why CallKit at all: the v1.2.0 FCM background handler posted a
/// flutter_local_notifications notification with fullScreenIntent:true.
/// Android only fires a full-screen intent when the screen is off or
/// locked — while the phone is in use it is just a heads-up banner — and
/// the notification carried no sound, so nothing rang. The 2026-11-29
/// closed-app test proved exactly that (banner arrived, no full screen,
/// no ringtone). flutter_local_notifications 20.1.0 has no CallStyle
/// support, so the real incoming-call UI has to come from this plugin.
///
/// What the plugin actually does on Android (verified in its native
/// source, not guessed from the README):
/// * The notification path (`isFullScreen` false) posts the call
///   notification AND starts a looping ringtone + vibration
///   (`CallkitSoundPlayerManager.play`, called only from
///   `showIncomingNotification`). The full-screen activity is reached
///   through the notification's full-screen intent, which fires only on
///   the lock screen — in use it is a heads-up banner.
/// * The full-screen path (`isFullScreen` true) launches
///   `CallkitIncomingActivity` directly, so the call takes over the
///   screen even while the phone is in use — but it SKIPS the
///   notification entirely, so no ringtone starts, no event is sent to
///   Flutter and the call is not registered.
/// Neither path alone gives full-screen + ringing, so [showIncomingCall]
/// runs BOTH with the same call id: the notification path starts the
/// ringtone, the full-screen path launches the activity. The ringtone
/// stops on every terminal path (accept/decline/end/timeout all run
/// through `clearIncomingNotification` -> sound player `stop()`).
/// * The ringtone is the app's own `assets/ringtone.wav`, shipped as a
///   raw resource `ringtone_default` (`android/app/src/main/res/raw/`
///   as `ringtone_default.mp3`, 48 kbps mono — the 470 KB base64 of the
///   wav exceeded the GitHub CLI's single-argument limit, so the raw
///   resource is the mp3 re-encode of the same 8 s sound). The plugin
///   plays a raw resource by that name, and falls back to the system
///   default ringtone if the resource is missing. One sound for
///   foreground (audioplayers) and background (CallKit) ringing.
/// * The plugin keeps its calls in its own SharedPreferences
///   (`ACTIVE_CALLS`, with `isAccepted`), so a call the user accepted
///   from the CallKit UI while the app was killed is still there after
///   restart — [activeCalls] recovers it. Ended/declined/timed-out calls
///   are removed from that store, so no stale accept can be replayed.
/// * Telecom (the system call UI) is NOT used: it needs the
///   MANAGE_OWN_CALLS permission, which the app does not declare.
///   Documented as a possible future step in CONTRACT.md.
/// * `duration` is the CallKit window (10 min here). The server rings
///   indefinitely and re-pushes FCM every ~45 s, so a re-show on
///   timeout is handled by the app (see [CallKitService] users in
///   call_service.dart), not by a short duration.
class CallKitService {
  /// How long one CallKit UI stays up (ms). The server rings
  /// indefinitely; the app re-shows on timeout while the call still
  /// rings.
  static const int callDurationMs = 600000;

  /// A re-push for a call shown within this window is a no-op: the UI is
  /// already up and ringing. The server re-pushes FCM roughly every
  /// 45 s while a call rings, so without this the full-screen activity
  /// would restart every 45 s. Just under [callDurationMs] so a genuine
  /// timeout can re-show.
  static const Duration reshowWindow = Duration(minutes: 9);

  static String _shownKey(int callId) => 'qalaa_callkit_shown_$callId';

  /// Builds the CallKit params for a ringing call. Pure — unit-tested.
  /// [isFullScreen] selects the native path (see the class doc): false
  /// posts the notification (which starts the ringtone), true launches
  /// the full-screen activity directly. [inquiry] (v1.2.4) is the
  /// client's inquiry text, carried in `extra['inquiry']` so the
  /// vendored plugin's full-screen activity can show it as a subtitle
  /// under the caller name; omitted when empty, so the activity's
  /// subtitle stays GONE. The server must include it in the FCM payload
  /// (one-line change in `sendFcmRing` — until then it is simply absent).
  static CallKitParams buildParams({
    required int callId,
    required String name,
    required String phone,
    required String department,
    String? inquiry,
    bool isFullScreen = false,
  }) {
    return CallKitParams(
      // The plugin id IS the server call id as a string: events and
      // activeCalls() carry it back, so no id map is needed. (The
      // plugin's examples use UUIDs, but nothing in its native code
      // requires one — the id is only a string key + notification id.)
      id: '$callId',
      nameCaller: name.isEmpty ? 'عميل' : name,
      appName: 'قلعة نت',
      handle: phone,
      type: 0,
      duration: callDurationMs,
      extra: <String, dynamic>{
        'callId': callId,
        'department': department,
        if (inquiry != null && inquiry.isNotEmpty) 'inquiry': inquiry,
      },
      // No missed-call notification: the server keeps ringing, so a
      // timeout is not a missed call — the UI is re-shown instead.
      missedCallNotification: const NotificationParams(showNotification: false),
      android: AndroidParams(
        isCustomNotification: true,
        isShowLogo: true,
        logoUrl: 'assets/logo.png',
        ringtonePath: 'ringtone_default',
        backgroundColor: '#0B1220',
        actionColor: '#22C55E',
        textColor: '#FFFFFF',
        incomingCallNotificationChannelName: 'مكالمات واردة',
        missedCallNotificationChannelName: 'مكالمات فائتة',
        isShowFullLockedScreen: true,
        isImportant: true,
        isFullScreen: isFullScreen,
        textAccept: 'قبول',
        textDecline: 'رفض',
      ),
    );
  }

  /// The server call id carried by a CallKit event/params, or null when
  /// it is not one of our calls. The plugin id is the primary source;
  /// `extra['callId']` is the backup.
  static int? callIdOf(CallKitParams params) {
    final fromId = int.tryParse(params.id);
    if (fromId != null) return fromId;
    final extra = params.extra;
    if (extra != null) {
      final v = extra['callId'];
      if (v is int) return v;
      if (v is String) return int.tryParse(v);
    }
    return null;
  }

  /// Shows the full incoming-call UI for a ringing call: full-screen
  /// activity + native ringtone + vibration. Safe to call from the FCM
  /// background isolate (method channels + SharedPreferences are
  /// registered there). Returns false when nothing could be shown, so
  /// the caller can fall back to the plain notification.
  ///
  /// A second push for the same call inside [reshowWindow] is a no-op
  /// (the UI is already up) — the server re-pushes every ~45 s while a
  /// call rings.
  static Future<bool> showIncomingCall({
    required int callId,
    required String name,
    required String phone,
    required String department,
    String? inquiry,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _shownKey(callId);
      final shownAt = prefs.getInt(key);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (shownAt != null && now - shownAt < reshowWindow.inMilliseconds) {
        return true;
      }
      // 1) Notification path: posts the notification AND starts the
      // native ringtone + vibration (the only place the plugin plays
      // it), registers the call, and sends ACTION_CALL_INCOMING to
      // Flutter.
      await FlutterCallkitIncoming.showCallkitIncoming(
        buildParams(
          callId: callId,
          name: name,
          phone: phone,
          department: department,
          inquiry: inquiry,
        ),
      );
      // 2) Full-screen path: launches CallkitIncomingActivity directly,
      // so the call takes over the screen even while the phone is in
      // use. Same call id, so the notification is not duplicated and
      // the activity is not stacked.
      await FlutterCallkitIncoming.showCallkitIncoming(
        buildParams(
          callId: callId,
          name: name,
          phone: phone,
          department: department,
          inquiry: inquiry,
          isFullScreen: true,
        ),
      );
      await prefs.setInt(key, now);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Was the CallKit UI shown for this call recently (possibly from the
  /// background isolate)? The main isolate checks this before starting
  /// its own ringtone, so a call arriving via FCM while the app is
  /// backgrounded never double-rings.
  static Future<bool> wasShownRecently(int callId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final shownAt = prefs.getInt(_shownKey(callId));
      if (shownAt == null) return false;
      return DateTime.now().millisecondsSinceEpoch - shownAt <
          reshowWindow.inMilliseconds;
    } catch (_) {
      return false;
    }
  }

  /// Forgets a shown call (after it was dismissed/answered). The next
  /// push for the same call id — which cannot happen for a finished
  /// call, ids are unique — would show again.
  static Future<void> clearShown(int callId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_shownKey(callId));
    } catch (_) {}
  }

  /// Dismisses the CallKit UI for one call. NOTE: on the native side
  /// this broadcasts ACTION_CALL_DECLINE for a call that was never
  /// accepted, or ACTION_CALL_ENDED for an accepted one — callers in
  /// AppState guard against the echo (see `_callkitDismissedByUs`).
  static Future<void> endCall(int callId) async {
    try {
      await FlutterCallkitIncoming.endCall('$callId');
    } catch (_) {}
    await clearShown(callId);
  }

  /// Dismisses every CallKit UI (logout). Same echo caveat as [endCall].
  static Future<void> endAllCalls() async {
    try {
      await FlutterCallkitIncoming.endAllCalls();
    } catch (_) {}
  }

  /// Calls the plugin currently holds, with `isAccepted` set for a call
  /// the user accepted from the CallKit UI while the app was killed.
  /// Used to recover a pending accept after login.
  static Future<List<CallKitParams>> activeCalls() async {
    try {
      return await FlutterCallkitIncoming.activeCalls();
    } catch (_) {
      return const [];
    }
  }

  /// Asks the system for the full-screen-intent permission (Android 14+).
  /// No-op when it is already granted — the plugin only opens the
  /// settings page when the permission is off. The direct activity
  /// launch does not depend on it, but the lock-screen path does.
  static Future<void> requestFullIntentPermission() async {
    try {
      await FlutterCallkitIncoming.requestFullIntentPermission();
    } catch (_) {}
  }
}
