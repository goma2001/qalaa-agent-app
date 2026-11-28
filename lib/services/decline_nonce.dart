import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// A record of a CallKit decline that happened while the app was killed.
///
/// When the app is fully closed, declining from the CallKit UI runs only
/// the plugin's native receiver — no Dart code runs. The vendored
/// plugin's native reporter ([QalaaDeclineReporter] in the fork) writes
/// this nonce to the shared_preferences file
/// (`FlutterSharedPreferences`, keys `flutter.qalaa_pending_decline_*`)
/// and then tries to POST the reject itself. If that native POST fails
/// (no token, no network), the nonce survives and the Dart side
/// reconciles it:
///
/// * the FCM background handler drains it on the next ring re-push
///   (the server re-rings every ~45 s), and
/// * [consumePendingDecline] is called once on the first snapshot after
///   a cold start, so a decline is never lost even if the app stays
///   closed for a long time.
///
/// The nonce is the *positive evidence* of a decline. That matters:
/// a call the server still shows ringing but the plugin no longer has
/// is NOT, on its own, a decline — a foreground WS ring never enters
/// the plugin store, and a snapshot can arrive before the FCM re-push
/// re-adds the call. Rejecting on that signal alone would kill calls
/// the agent never declined. So the reconcile only ever rejects a call
/// whose id is in a stored nonce.
class DeclineNonce {
  DeclineNonce._();

  /// Key in the shared_preferences file (the `flutter.` prefix is the
  /// one the shared_preferences plugin applies; the native reporter
  /// writes the same full key).
  static const String nonceKey = 'qalaa_pending_decline_nonce';
  static const String nonceAtKey = 'qalaa_pending_decline_at';

  /// Reads the stored nonce (call id), or null when there is none.
  /// Callers must [reload] first: the Dart plugin caches preferences
  /// in memory, and the nonce may have been written by the native
  /// receiver while the Dart side was not running.
  static Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final id = prefs.getString(nonceKey);
    return (id == null || id.isEmpty) ? null : id;
  }

  /// Clears the stored nonce (only when it still belongs to [callId]).
  static Future<void> clear(String callId) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(nonceKey) != callId) return;
    await prefs.remove(nonceKey);
    await prefs.remove(nonceAtKey);
  }

  /// Pure: this ring push is the re-ring of the declined call — do not
  /// re-show the CallKit UI for it. The server re-pushes FCM roughly
  /// every 45 s while a call rings, so without this check a declined
  /// call would pop back up on the agent's screen. Call ids are unique
  /// per call, so a matching id is always the same call.
  static bool isReRingOfDeclinedCall({
    required String? nonceCallId,
    required String incomingCallId,
  }) {
    return nonceCallId != null &&
        nonceCallId.isNotEmpty &&
        nonceCallId == incomingCallId;
  }

  /// Pure decision: should the app POST a reject for [callId]?
  ///
  /// * [nonceCallId] — the stored decline nonce, or null.
  /// * [ringingCallIds] — the call ids the server currently shows as
  ///   ringing for this agent (from the queue snapshot).
  /// * [pluginCallIds] — the call ids the CallKit plugin currently
  ///   holds (from `activeCalls()`).
  ///
  /// Returns true only when the nonce names this call, the server
  /// still shows it ringing for me, and the plugin no longer holds it
  /// (the decline already dismissed the CallKit UI). The last guard
  /// protects a legitimate ring that is still on screen.
  static bool shouldReconcile({
    required String? nonceCallId,
    required String callId,
    required Set<String> ringingCallIds,
    required Set<String> pluginCallIds,
  }) {
    if (nonceCallId == null || nonceCallId != callId) return false;
    if (!ringingCallIds.contains(callId)) return false;
    if (pluginCallIds.contains(callId)) return false;
    return true;
  }
}

/// Consumes a pending decline nonce: POSTs the reject for it (via
/// [postReject]) when the server still shows the call ringing for this
/// agent and the plugin no longer holds it. The nonce is cleared on a
/// terminal outcome (200/404/409/403 — see [rejectCall] handling) and
/// kept on a transient failure so the next layer retries it.
///
/// [postReject] must return true when the reject is done or no longer
/// needed, false when it must be retried later. [readPluginCallIds]
/// returns the ids the plugin currently holds; on error it should
/// return an empty set (which is safe — the nonce + server-ringing
/// checks still gate the reject).
Future<void> consumePendingDecline({
  required Set<String> ringingCallIds,
  required Future<Set<String>> Function() readPluginCallIds,
  required Future<bool> Function(String callId) postReject,
}) async {
  final nonceCallId = await DeclineNonce.read();
  if (nonceCallId == null) return;
  late final Set<String> pluginCallIds;
  try {
    pluginCallIds = await readPluginCallIds();
  } catch (_) {
    pluginCallIds = <String>{};
  }
  if (!DeclineNonce.shouldReconcile(
    nonceCallId: nonceCallId,
    callId: nonceCallId,
    ringingCallIds: ringingCallIds,
    pluginCallIds: pluginCallIds,
  )) {
    // The call is gone from the server (ended/answered elsewhere) or
    // still on screen — either way the nonce is stale.
    if (!ringingCallIds.contains(nonceCallId)) {
      await DeclineNonce.clear(nonceCallId);
    }
    return;
  }
  final done = await postReject(nonceCallId);
  if (done) await DeclineNonce.clear(nonceCallId);
}
