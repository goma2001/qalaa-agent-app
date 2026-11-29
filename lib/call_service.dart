import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vibration/vibration.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api.dart';
import 'services/callkit_service.dart';
import 'services/decline_nonce.dart';
import 'services/fcm_service.dart';
import 'services/overlay_service.dart';
import 'services/update_service.dart';
import 'webrtc_service.dart';

// ---------------------------------------------------------------------------
// Foreground service (Android): keeps the process alive so the WebSocket
// stays connected while the app is backgrounded. The task isolate itself
// only sends a heartbeat; all call logic lives in the main isolate.
// ---------------------------------------------------------------------------

@pragma('vm:entry-point')
void startForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(_QalaaTaskHandler());
}

class _QalaaTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {
    FlutterForegroundTask.sendDataToMain('heartbeat');
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

class Foreground {
  static bool _initialized = false;

  static void init() {
    if (_initialized) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'qalaa_agent_calls',
        channelName: 'استقبال مكالمات قلعة نت',
        channelDescription: 'يبقي التطبيق متصلًا لاستقبال المكالمات',
        channelImportance: NotificationChannelImportance.HIGH,
        priority: NotificationPriority.HIGH,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(15000),
        allowWakeLock: true,
        allowWifiLock: true,
        allowAutoRestart: true,
      ),
    );
    _initialized = true;
  }

  static Future<void> start(String text) async {
    if (await FlutterForegroundTask.isRunningService) return;
    await FlutterForegroundTask.startService(
      notificationTitle: 'قلعة نت — تطبيق الموظف',
      notificationText: text,
      callback: startForegroundCallback,
    );
  }

  static Future<void> update(String text) async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.updateService(notificationText: text);
    }
  }

  static Future<void> stop() async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }
}

// ---------------------------------------------------------------------------
// App state: auth + agent profile + WebSocket + ringing + calls.
// Single source of truth for the UI (ChangeNotifier).
// ---------------------------------------------------------------------------

enum SocketState { disconnected, connecting, connected }

class AppState extends ChangeNotifier {
  AppState({ApiClient? api}) : _api = api ?? ApiClient() {
    overlay = OverlayService(onMessage: _handleOverlayMessage);
    fcm = FcmService(_api);
    webrtc = WebRtcService(
      onSignalSend: (data) {
        final callId = activeCall?.id;
        if (callId == null) return;
        _sendWs({
          'type': 'signal',
          'callId': callId,
          'to': 'client',
          'data': data,
        });
      },
      // v1.2.6: ICE state → visible on the call screen + a log line, so
      // a call that never connects is diagnosable instead of silent.
      onIceConnectionState: (state) {
        iceStateText = iceConnectionStateLabel(state);
        debugPrint('[webrtc] ice: $state');
        notifyListeners();
      },
    );
  }

  final ApiClient _api;
  final _storage = const FlutterSecureStorage();
  late final WebRtcService webrtc;

  // FCM push (v1.2.0): wakes the app for a call even when fully closed.
  // The token is registered after login and on every app start while
  // logged in (tokens rotate); the server sends a data-only ring message.
  late final FcmService fcm;
  bool _fcmListening = false;

  // Incoming-call UI (v1.2.3, flutter_callkit_incoming): full-screen
  // activity + native ringtone for FCM pushes while the app is killed
  // or backgrounded. The main isolate subscribes to its accept/decline/
  // end/timeout events and routes them into the same accept/reject/end
  // machinery as the WS ring and the overlay — no duplicated call logic.
  bool _callkitListening = false;
  StreamSubscription<CallEvent?>? _callkitSub;

  /// A call the user accepted from the CallKit UI while the app was
  /// killed: the server still has it 'ringing' until this session POSTs
  /// the accept. Set from the accept event or from activeCalls() after
  /// login; consumed by the first snapshot that shows the call ringing.
  int? _pendingCallkitAccept;

  /// v1.2.4: a decline from the killed-app CallKit UI writes a nonce
  /// (native reporter in the vendored plugin). The first snapshot after
  /// login reconciles it against the server's ringing list — see
  /// [_reconcilePendingDecline]. Runs once per login.
  bool _declineReconciled = false;

  /// CallKit dismissals we triggered ourselves (endCall/endAllCalls).
  /// The plugin echoes them back as ACTION_CALL_ENDED events (or
  /// ACTION_CALL_DECLINE for a call that was never accepted) — the
  /// event handler must ignore those echoes, or ending one call would
  /// end the just-accepted one. Ids are unique per call, so a stale
  /// entry can never match a later call.
  final Set<int> _callkitDismissedByUs = {};

  // v1.2.1: Android 13+ notification permission state. False = the FCM
  // background handler's notification is silently dropped, so closed-app
  // calls never appear. Defaults true until the home screen checks the
  // real state, so no false warning flashes on a fresh start. The home
  // screen owns the check (permission_handler) and writes it here.
  bool notificationsEnabled = true;

  /// Records the notification-permission state (from the home screen's
  /// permission_handler check) so the warning card can show/hide.
  void setNotificationsEnabled(bool value) {
    if (notificationsEnabled == value) return;
    notificationsEnabled = value;
    notifyListeners();
  }

  // v1.2.6: ICE connection state of the active call, as shown on the
  // call screen ('جارٍ الاتصال…' / 'متصل' / 'تعذّر الاتصال'). Null when
  // there is no active call yet.
  String? iceStateText;

  /// True while the accepted call is still waiting for the client's
  /// offer (v1.2.6) — the app keeps asking for it until it arrives.
  bool get needsOffer => activeCall != null && !webrtc.hasRemoteDescription;

  // Floating overlay button (v1.1.5): a castle button over other apps that
  // shows incoming calls instantly, even when the app is closed.
  late final OverlayService overlay;
  bool overlayEnabled = true;
  bool overlayPermission = false;
  bool _overlayListening = false;

  AgentUser? user;
  String? _token;
  bool busy = false;
  String? error;

  // In-app update (v1.1.4).
  final UpdateService updateService = UpdateService(kBaseUrl);
  String? currentVersion;
  UpdateInfo? availableUpdate;
  bool checkingUpdate = false;
  bool downloadingUpdate = false;
  double downloadProgress = 0;
  String? updateError;

  /// Loads the installed version label once (e.g. "1.1.4 (6)").
  Future<void> loadCurrentVersion() async {
    try {
      currentVersion = await updateService.localVersionLabel();
    } catch (_) {
      currentVersion = null;
    }
    notifyListeners();
  }

  /// Checks the server for a newer build. Silent on failure — the card
  /// shows "تعذّر التحقق" with a retry button.
  Future<void> checkForUpdate() async {
    if (checkingUpdate) return;
    checkingUpdate = true;
    updateError = null;
    notifyListeners();
    try {
      availableUpdate = await updateService.checkForUpdate();
    } catch (_) {
      availableUpdate = null;
      updateError = 'تعذّر التحقق من التحديث — تحقق من الإنترنت وحاول مجددًا.';
    } finally {
      checkingUpdate = false;
      notifyListeners();
    }
  }

  /// Downloads the available update and opens the system installer.
  Future<void> downloadAndInstallUpdate() async {
    final info = availableUpdate;
    if (info == null || downloadingUpdate) return;
    downloadingUpdate = true;
    downloadProgress = 0;
    updateError = null;
    notifyListeners();
    try {
      await updateService.downloadAndInstall(info, (p) {
        downloadProgress = p;
        notifyListeners();
      });
    } catch (e) {
      updateError = e.toString().replaceFirst('Exception: ', '');
    } finally {
      downloadingUpdate = false;
      notifyListeners();
    }
  }

  // -- floating overlay button -------------------------------------------
  // The overlay is a separate FlutterEngine showing a castle button over
  // other apps. The main app owns all call logic; it only pushes state
  // (status / ringing / active / idle) and handles the overlay's taps.

  /// Runs once per login: restores the toggle, checks (never requests) the
  /// overlay permission, and shows the bubble if everything is on.
  Future<void> _initOverlay() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      overlayEnabled = prefs.getBool('qalaa_overlay_enabled') ?? true;
    } catch (_) {}
    if (!_overlayListening) {
      _overlayListening = true;
      overlay.listen();
    }
    if (!overlayEnabled) return;
    overlayPermission = await overlay.isPermissionGranted();
    if (overlayPermission) {
      await overlay.show();
      _pushOverlayStatus();
    }
    notifyListeners();
  }

  /// Home-screen toggle. Turning it on without the permission opens the
  /// system "Display over other apps" page (a user gesture, so it is the
  /// right place to ask). Turning it off hides the bubble.
  Future<void> setOverlayEnabled(bool value) async {
    overlayEnabled = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('qalaa_overlay_enabled', value);
    } catch (_) {}
    if (!value) {
      await overlay.hide();
      notifyListeners();
      return;
    }
    overlayPermission = await overlay.isPermissionGranted();
    if (!overlayPermission) {
      overlayPermission = await overlay.requestPermission();
    }
    if (overlayPermission) {
      await overlay.show();
      _pushOverlayStatus();
    }
    notifyListeners();
  }

  void _pushOverlayStatus() {
    // NOTE (v1.1.6): pushes are gated only on the toggle + permission.
    // They used to also require overlay.isShown, but that flag is
    // process-local memory while the bubble is process-external state —
    // after a restart/re-show the two can desync and every push is then
    // silently skipped while the bubble stays visible. Pushing when no
    // overlay is up is harmless (the plugin call just fails, caught).
    if (!overlayEnabled || !overlayPermission) return;
    unawaited(
      overlay.push(
        OverlayMessage.status(connected: socketState == SocketState.connected),
      ),
    );
  }

  void _pushOverlayRinging(CallDto call) {
    if (!overlayEnabled || !overlayPermission) return;
    unawaited(
      overlay.push(
        OverlayMessage.ringing(
          callId: call.id,
          name: call.clientName,
          phone: call.clientPhone,
          dept: call.department,
        ),
      ),
    );
  }

  void _pushOverlayActive(CallDto call) {
    if (!overlayEnabled || !overlayPermission) return;
    unawaited(
      overlay.push(
        OverlayMessage.active(
          callId: call.id,
          name: call.clientName,
          phone: call.clientPhone,
        ),
      ),
    );
  }

  void _pushOverlayIdle() {
    if (!overlayEnabled || !overlayPermission) return;
    unawaited(overlay.push(OverlayMessage.idle()));
  }

  /// Test the overlay end-to-end from the home card: pushes a fake ringing
  /// call (id -1, never sent to the server) so the user can see whether
  /// the card pops. Accepts/rejects of the fake call from the overlay just
  /// clear it; it also clears itself after 15 s.
  Timer? _overlayTestTimer;
  bool _overlayTestActive = false;

  void testOverlay() {
    if (!overlayEnabled || !overlayPermission) return;
    _overlayTestActive = true;
    _pushOverlayRinging(
      CallDto(
        id: -1,
        clientName: 'مكالمة تجريبية',
        clientPhone: '+966500000001',
        department: activeDept,
        status: 'ringing',
        agentId: user?.id,
      ),
    );
    _overlayTestTimer?.cancel();
    _overlayTestTimer = Timer(const Duration(seconds: 15), () {
      if (_overlayTestActive) {
        _overlayTestActive = false;
        _pushOverlayIdle();
      }
    });
    notifyListeners();
  }

  /// Taps/actions coming back from the overlay window.
  void _handleOverlayMessage(OverlayMessage msg) {
    // The fake test call (id -1) never touches the server: any tap on its
    // card just clears it.
    if (msg.callId == -1) {
      _overlayTestActive = false;
      _overlayTestTimer?.cancel();
      _pushOverlayIdle();
      return;
    }
    switch (msg.kind) {
      case 'open':
        // Bring the main app to the front; it shows the home / call screen.
        try {
          FlutterForegroundTask.launchApp();
        } catch (_) {}
        break;
      case 'accept':
        if (msg.callId != null) unawaited(acceptCall(msg.callId!));
        break;
      case 'reject':
        if (msg.callId != null) unawaited(rejectCall(msg.callId!));
        break;
      case 'end':
        if (msg.callId != null) {
          if (activeCall?.id == msg.callId) {
            unawaited(endActiveCall());
          } else {
            unawaited(endElsewhereCall(msg.callId!));
          }
        }
        break;
    }
  }

  SocketState socketState = SocketState.disconnected;
  WebSocketChannel? _channel;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  bool _wantSocket = false;
  bool _disposed = false;

  /// Owner-assigned departments are in [user]. This is only the LOCAL
  /// display filter for the waiting queue (see CONTRACT.md): when the
  /// assigned department is 'both', picking one here does NOT stop the
  /// server ringing the agent for the other department.
  String activeDept = 'tech';

  List<CallDto> waiting = [];
  List<CallDto> ringing = [];
  List<CallDto> history = [];
  CallDto? incomingCall;
  CallDto? activeCall;

  /// Calls this app session accepted itself (ids). A snapshot re-adopts an
  /// active call only from this set: if the agent accepted on the web admin
  /// (or another device), the app must NOT open an in-call screen for it —
  /// it has no WebRTC session for that call. Those calls show in
  /// [activeElsewhere] instead.
  final Set<int> _acceptedHere = {};

  /// My active calls accepted on another endpoint (web admin or another
  /// device). Shown on the home screen with an End button.
  List<CallDto> activeElsewhere = [];
  DateTime? _ringStartedAt;
  bool accepting = false;

  bool get loggedIn => user != null;
  bool get isAvailable => user?.status == 'available';

  final AudioPlayer _ringPlayer = AudioPlayer();
  Timer? _vibrateTimer;
  bool _ringingNow = false;

  // -- auth ---------------------------------------------------------------

  Future<bool> restoreSession() async {
    String? token;
    try {
      token = await _storage
          .read(key: 'qalaa_token')
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      token = null;
    }
    if (token == null || token.isEmpty) return false;
    _token = token;
    _api.setToken(token);
    try {
      user = await _api.me().timeout(const Duration(seconds: 10));
    } catch (_) {
      await _clearToken();
      return false;
    }
    await _afterLogin();
    return true;
  }

  Future<void> login(String username, String password) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      final res = await _api
          .login(username, password)
          .timeout(const Duration(seconds: 15));
      _token = res.token;
      user = res.user;
      await _storage.write(key: 'qalaa_token', value: res.token);
      await _afterLogin();
    } on ApiError catch (e) {
      error = e.message;
    } on TimeoutException {
      error = 'انتهت مهلة الاتصال بالخادم — تحقق من الإنترنت وحاول مجددًا.';
    } catch (_) {
      error = 'تعذر الاتصال بالخادم — تحقق من الإنترنت وحاول مجددًا.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _afterLogin() async {
    _declineReconciled = false;
    await _loadActiveDept();
    await Foreground.start(_serviceText());
    _wantSocket = true;
    connectSocket();
    // FCM (v1.2.0): register this device's token and listen for foreground
    // ring messages. Background/killed messages go through the top-level
    // handler (fcm_service.dart) and show a notification instead.
    unawaited(fcm.register());
    if (!_fcmListening) {
      _fcmListening = true;
      fcm.listen(_handleFcmRing);
    }
    // CallKit (v1.2.3): accept/decline/end from the full-screen UI, and
    // recovery of an accept that happened while the app was killed.
    // requestFullIntentPermission is a no-op when already granted (the
    // plugin only opens settings when it is off, Android 14+).
    _listenCallkit();
    unawaited(_recoverCallkitAccept());
    unawaited(CallKitService.requestFullIntentPermission());
    unawaited(loadHistory());
    unawaited(loadCurrentVersion());
    unawaited(checkForUpdate());
    unawaited(_initOverlay());
  }

  /// A `call:ringing` FCM data message arrived while the app is in the
  /// foreground. Route it into the SAME ring path as the WS messages —
  /// `_startRing` dedupes by call id, so the WS ring arriving a moment
  /// later never double-rings. A re-ring push (same call id) is also
  /// deduped. Tolerant of missing fields: unknown name/phone just shows
  /// blank until the WS snapshot fills in the real call.
  void _handleFcmRing(Map<String, dynamic> data) {
    final callId = int.tryParse((data['call_id'] ?? '').toString());
    if (callId == null || activeCall != null) return;
    final call = CallDto(
      id: callId,
      clientName: (data['client_name'] ?? '').toString(),
      clientPhone: (data['client_phone'] ?? '').toString(),
      department: (data['department'] ?? 'tech').toString(),
      status: 'ringing',
      agentId: user?.id,
      inquiry: (data['inquiry'] as String?),
    );
    unawaited(_startRing(call));
  }

  // -- CallKit incoming-call UI (v1.2.3) -----------------------------------

  void _listenCallkit() {
    if (_callkitListening) return;
    _callkitListening = true;
    _callkitSub = FlutterCallkitIncoming.onEvent.listen(_handleCallkitEvent);
  }

  /// Accept/decline/end/timeout from the full-screen CallKit UI, routed
  /// into the same machinery as the WS ring and the overlay. Never
  /// duplicates call-state logic — every branch ends in acceptCall,
  /// rejectCall, stopRinging or endActiveCall.
  void _handleCallkitEvent(CallEvent? event) {
    if (event == null) return;
    switch (event) {
      case CallEventActionCallIncoming(:final callKitParams):
        // The CallKit UI is up (and ringing natively) for this call:
        // stop our own ringtone/vibration so the call never double-rings.
        // incomingCall stays set — the in-app screen is still the
        // fallback if the user opens the app instead of answering there.
        final id = CallKitService.callIdOf(callKitParams);
        if (id != null) unawaited(_stopLocalRingAudio(id));
      case CallEventActionCallAccept(:final callKitParams):
        final id = CallKitService.callIdOf(callKitParams);
        if (id == null) return;
        _pendingCallkitAccept = id;
        if (incomingCall?.id == id) {
          _pendingCallkitAccept = null;
          unawaited(_acceptFromCallkit(id));
        }
      // Else the call is not in our state yet (app was killed): the
      // first snapshot that shows it ringing consumes the pending
      // accept (see _applySnapshot).
      case CallEventActionCallDecline(:final callKitParams):
        final id = CallKitService.callIdOf(callKitParams);
        if (id == null) return;
        _pendingCallkitAccept = null;
        if (incomingCall?.id == id) {
          unawaited(rejectCall(id));
        } else if (_callkitDismissedByUs.remove(id)) {
          // Our own dismissal echoed back — nothing to do.
        } else {
          // The app is alive but has no local state for this call (the
          // FCM handler showed the UI before the WS snapshot arrived).
          // The native receiver already tried to POST the reject; try
          // again from here in case that POST failed (e.g. its token
          // read failed), then dismiss the UI. A second POST after a
          // successful native one just gets 409, which is success.
          unawaited(_postRejectQuiet(id));
          unawaited(CallKitService.endCall(id));
        }
      case CallEventActionCallEnded(:final callKitParams):
        final id = CallKitService.callIdOf(callKitParams);
        if (id == null) return;
        // Our own dismissal echoed back — never act on it.
        if (_callkitDismissedByUs.remove(id)) return;
        _pendingCallkitAccept = null;
        if (activeCall?.id == id) {
          unawaited(endActiveCall());
        } else if (incomingCall?.id == id) {
          unawaited(stopRinging());
        }
      case CallEventActionCallTimeout(:final id):
        final callId = int.tryParse(id);
        if (callId == null) return;
        // The 10-minute CallKit window expired but the server still
        // rings: re-show the UI while the call is still ringing here.
        if (incomingCall?.id == callId) {
          unawaited(
            CallKitService.showIncomingCall(
              callId: callId,
              name: incomingCall!.clientName,
              phone: incomingCall!.clientPhone,
              department: incomingCall!.department,
              inquiry: incomingCall!.inquiry,
            ),
          );
        }
      default:
        break;
    }
  }

  /// Accepts a call from the CallKit UI through the normal path (mic,
  /// then POST /api/calls/:id/accept). On failure the server no longer
  /// has the call ringing (accepted/ended elsewhere) — dismiss the
  /// CallKit UI instead of leaving it up.
  Future<void> _acceptFromCallkit(int callId) async {
    final ok = await acceptCall(callId);
    if (!ok) {
      _pendingCallkitAccept = null;
      await _dismissCallkit(callId);
    }
  }

  /// Dismisses the CallKit UI for one call, marking it so the plugin's
  /// echo event is ignored (see [_callkitDismissedByUs]).
  Future<void> _dismissCallkit(int callId) async {
    _callkitDismissedByUs.add(callId);
    await CallKitService.endCall(callId);
  }

  /// Recovers a CallKit accept that happened while the app was killed:
  /// the plugin remembers the accepted call (isAccepted) in its own
  /// store. Runs once after login; the accept itself waits for the first
  /// snapshot that shows the call still ringing (see _applySnapshot),
  /// or runs immediately when the call is already ringing here.
  Future<void> _recoverCallkitAccept() async {
    try {
      final calls = await CallKitService.activeCalls();
      for (final params in calls) {
        if (!params.isAccepted) continue;
        final id = CallKitService.callIdOf(params);
        if (id == null) continue;
        _pendingCallkitAccept = id;
        if (incomingCall?.id == id) {
          _pendingCallkitAccept = null;
          unawaited(_acceptFromCallkit(id));
        }
        break;
      }
    } catch (_) {}
  }

  /// Reconciles a pending decline nonce (v1.2.4): the safety net for a
  /// decline from the killed-app CallKit UI when the native POST failed.
  /// Runs once per login, on the first snapshot. See [DeclineNonce]
  /// for why the nonce — not the plugin's silence — gates the reject.
  Future<void> _reconcilePendingDecline() async {
    try {
      await consumePendingDecline(
        ringingCallIds: ringing.map((c) => c.id.toString()).toSet(),
        readPluginCallIds: () async {
          final calls = await CallKitService.activeCalls();
          return calls
              .map((p) => CallKitService.callIdOf(p))
              .whereType<int>()
              .map((id) => id.toString())
              .toSet();
        },
        postReject: (callId) async {
          final id = int.tryParse(callId);
          if (id == null) return true; // Malformed nonce: drop it.
          return _postRejectQuiet(id);
        },
      );
    } catch (_) {}
  }

  /// POSTs a reject and reports whether the outcome is terminal.
  /// True: 200 (rejected), or 404/409 (call already gone) or 403
  /// (the call was re-assigned to another agent — our decline must
  /// not kill their ring). False: no network, 5xx, or another
  /// transient failure — the caller keeps the nonce for a retry.
  /// Used by the decline reconcile and the CallKit DECLINE event.
  Future<bool> _postRejectQuiet(int callId) async {
    try {
      await _api.rejectCall(callId);
      return true;
    } on ApiError catch (e) {
      return e.statusCode == 404 || e.statusCode == 409 || e.statusCode == 403;
    } catch (_) {
      return false;
    }
  }

  /// already ringing natively. Unlike stopRinging() this keeps
  /// incomingCall set — the in-app screen is still the fallback.
  Future<void> _stopLocalRingAudio(int callId) async {
    if (incomingCall?.id != callId || !_ringingNow) return;
    _vibrateTimer?.cancel();
    _vibrateTimer = null;
    try {
      await _ringPlayer.stop();
    } catch (_) {}
  }

  Future<void> logout() async {
    _wantSocket = false;
    _stopSocket();
    await stopRinging();
    _pendingCallkitAccept = null;
    _declineReconciled = false;
    // CallKit (v1.2.3): dismiss any lingering UI (e.g. the ongoing-call
    // notification of an active call) and mark its echo as ours so the
    // event handler never ends a call on logout.
    if (activeCall?.id != null) {
      _callkitDismissedByUs.add(activeCall!.id);
    }
    unawaited(CallKitService.endAllCalls());
    await overlay.hide();
    await webrtc.dispose();
    // FCM (v1.2.0): clear this device's token on the server so a later
    // login on the same device does not keep pushing to the old agent.
    // Runs before the local token is cleared (it needs the auth header).
    unawaited(fcm.unregister());
    try {
      await _api.logout().timeout(const Duration(seconds: 5));
    } catch (_) {}
    await _clearToken();
    user = null;
    waiting = [];
    ringing = [];
    history = [];
    incomingCall = null;
    activeCall = null;
    await Foreground.stop();
    notifyListeners();
  }

  Future<void> _clearToken() async {
    _token = null;
    _api.setToken(null);
    try {
      await _storage.delete(key: 'qalaa_token');
    } catch (_) {}
  }

  // -- profile / status ---------------------------------------------------

  Future<void> refreshMe() async {
    try {
      user = await _api.me();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setStatus(String status) async {
    if (user == null) return;
    try {
      user = await _api.setStatus(status);
      await Foreground.update(_serviceText());
      notifyListeners();
    } on ApiError catch (e) {
      error = e.message;
      notifyListeners();
    }
  }

  String _serviceText() {
    if (user == null) return 'متصل — بانتظار المكالمات';
    switch (user!.status) {
      case 'available':
        return 'متصل — متاح لاستقبال المكالمات';
      case 'busy':
        return 'متصل — مشغول';
      case 'break':
        return 'متصل — في استراحة';
      default:
        return 'متصل — بانتظار المكالمات';
    }
  }

  // -- active department (LOCAL display filter only) ----------------------

  Future<void> _loadActiveDept() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('qalaa_active_dept');
    final served = user?.servedDepartments ?? const ['tech'];
    if (saved != null && served.contains(saved)) {
      activeDept = saved;
    } else {
      activeDept = served.first;
    }
  }

  Future<void> selectDept(String dept) async {
    if (user != null && !user!.servedDepartments.contains(dept)) return;
    activeDept = dept;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('qalaa_active_dept', dept);
    notifyListeners();
  }

  List<CallDto> get visibleWaiting {
    if (user != null && user!.department == 'both') {
      return waiting.where((c) => c.department == activeDept).toList();
    }
    return waiting;
  }

  // -- history ------------------------------------------------------------

  Future<void> loadHistory() async {
    try {
      history = await _api.history(limit: 100);
      notifyListeners();
    } catch (_) {}
  }

  // -- WebSocket ----------------------------------------------------------

  void connectSocket() {
    if (!_wantSocket || _token == null || _disposed) return;
    _stopSocket();
    socketState = SocketState.connecting;
    notifyListeners();
    try {
      final channel = WebSocketChannel.connect(Uri.parse('$kWsUrl/ws'));
      _channel = channel;
      channel.stream.listen(
        _onWsMessage,
        onError: (_) => _scheduleReconnect(),
        onDone: _scheduleReconnect,
        cancelOnError: true,
      );
      channel.sink.add(
        jsonEncode({'type': 'register', 'role': 'agent', 'token': _token}),
      );
      socketState = SocketState.connected;
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        _sendWs({'type': 'ping'});
      });
      _pushOverlayStatus();
      notifyListeners();
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _sendWs(Map<String, dynamic> msg) {
    try {
      _channel?.sink.add(jsonEncode(msg));
    } catch (_) {
      _scheduleReconnect();
    }
  }

  /// Called from the foreground-task heartbeat (every 15 s).
  void onTaskHeartbeat() {
    if (!_wantSocket) return;
    if (socketState != SocketState.connected) {
      connectSocket();
    } else {
      _sendWs({'type': 'ping'});
    }
  }

  void _scheduleReconnect() {
    _stopSocket(keepWant: true);
    if (!_wantSocket || _disposed) return;
    socketState = SocketState.disconnected;
    _pushOverlayStatus();
    notifyListeners();
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      if (_wantSocket && !_disposed) connectSocket();
    });
  }

  void _stopSocket({bool keepWant = false}) {
    _pingTimer?.cancel();
    _pingTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    if (!keepWant) {
      socketState = SocketState.disconnected;
    }
  }

  void _onWsMessage(dynamic raw) {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw as String) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final type = msg['type'] as String?;
    switch (type) {
      case 'registered':
        _applySnapshot(msg);
        // v1.2.6: reconnected mid-call — the client offer or our answer
        // may have died in the drop. Re-send the answer + candidates;
        // the server also flushes any held offer on re-register.
        if (activeCall != null && _acceptedHere.contains(activeCall!.id)) {
          webrtc.resendAnswer();
        }
        break;
      case 'queue:update':
        _applySnapshot(msg);
        break;
      case 'call:ringing':
        final call = _parseCall(msg);
        if (call != null && user != null && call.agentId == user!.id) {
          _startRing(call);
        }
        _applySnapshotIfPresent(msg);
        break;
      case 'call:new':
        final call = _parseCall(msg);
        if (call != null &&
            call.status == 'ringing' &&
            user != null &&
            call.agentId == user!.id) {
          // Fallback ring path (setRinging sends both call:ringing and
          // call:new); never ring on call:new otherwise.
          _startRing(call);
        }
        unawaited(loadHistory());
        break;
      case 'call:accepted':
        final call = _parseCall(msg);
        if (call != null && incomingCall?.id == call.id) {
          unawaited(stopRinging());
        }
        unawaited(loadHistory());
        break;
      case 'call:ended':
      case 'call:missed':
      case 'call:rejected':
        final call = _parseCall(msg);
        if (call != null && incomingCall?.id == call.id) {
          unawaited(stopRinging());
        }
        if (call != null && activeCall?.id == call.id) {
          unawaited(_remoteCallEnded(call));
        }
        if (call != null) {
          activeElsewhere.removeWhere((c) => c.id == call.id);
          _acceptedHere.remove(call.id);
        }
        unawaited(loadHistory());
        break;
      case 'call:transferred':
      case 'call:rated':
        unawaited(loadHistory());
        break;
      case 'call:long':
        // Long-call badge is shown from the active call timer; nothing
        // extra to do — the flag rides on the next snapshot.
        break;
      case 'signal':
        final callId = (msg['callId'] as num?)?.toInt();
        final data = msg['data'];
        if (callId != null &&
            data is Map<String, dynamic> &&
            activeCall?.id == callId) {
          unawaited(webrtc.handleSignal(data));
        }
        break;
      case 'error':
        error = (msg['error'] as String?) ?? 'خطأ في الاتصال';
        notifyListeners();
        break;
      case 'pong':
        break;
    }
    notifyListeners();
  }

  CallDto? _parseCall(Map<String, dynamic> msg) {
    final c = msg['call'];
    if (c is Map<String, dynamic>) return CallDto.fromJson(c);
    return null;
  }

  void _applySnapshot(Map<String, dynamic> msg) {
    final w = msg['waiting'];
    final r = msg['ringing'];
    final a = msg['active'];
    if (w is List) {
      waiting = w
          .map((e) => CallDto.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    if (r is List) {
      ringing = r
          .map((e) => CallDto.fromJson(e as Map<String, dynamic>))
          .toList();
      // Ring from the snapshot (v1.1.5): if my socket dropped and
      // reconnected while a call was ringing, the live 'call:ringing'
      // message was lost — the snapshot is the only trace of it. Without
      // this the phone stays silent ("sometimes no ring") even though the
      // call is ringing on me. _startRing dedupes by call id, so repeated
      // snapshots never double-ring.
      final myRinging = ringing.where((c) => c.agentId == user?.id).toList();
      if (myRinging.isNotEmpty && activeCall == null) {
        // Re-push on EVERY snapshot (v1.1.6): _startRing's dedupe would
        // suppress all later pushes, so a single lost overlay message
        // meant the card never appeared. The push is idempotent — the
        // overlay just re-renders the same card.
        _pushOverlayRinging(myRinging.first);
        unawaited(_startRing(myRinging.first));
        // CallKit (v1.2.3): the user accepted from the full-screen UI
        // while the app was killed — the server still has the call
        // ringing until this session POSTs the accept.
        final pending = _pendingCallkitAccept;
        if (pending != null && myRinging.any((c) => c.id == pending)) {
          _pendingCallkitAccept = null;
          unawaited(_acceptFromCallkit(pending));
        }
      } else if (incomingCall != null &&
          activeCall?.id != incomingCall!.id &&
          !ringing.any((c) => c.id == incomingCall!.id)) {
        // The ringing call is gone (accepted/ended elsewhere while the
        // socket was down) — stop a stale ringtone.
        unawaited(stopRinging());
      }
      // A pending CallKit accept whose call is ringing nowhere: it was
      // accepted/ended elsewhere — drop it and dismiss the UI.
      if (_pendingCallkitAccept != null &&
          !ringing.any((c) => c.id == _pendingCallkitAccept)) {
        final gone = _pendingCallkitAccept;
        _pendingCallkitAccept = null;
        if (gone != null) unawaited(_dismissCallkit(gone));
      }
      // v1.2.4: decline reconcile (once per login, on the first
      // snapshot with a ringing list). A decline from the killed-app
      // CallKit UI writes a nonce; if the server still shows that
      // call ringing for me and the plugin no longer holds it, POST
      // the reject. The nonce — not the plugin's silence — is the
      // evidence of a decline, so a legitimate ring that simply has
      // not reached the plugin yet is never rejected.
      if (!_declineReconciled && user != null) {
        _declineReconciled = true;
        unawaited(_reconcilePendingDecline());
      }
    }
    if (a is List) {
      final mine = a
          .map((e) => CallDto.fromJson(e as Map<String, dynamic>))
          .where((c) => c.agentId == user?.id)
          .toList();
      // My calls active on another endpoint (accepted on the web admin):
      // home-screen banner only, never the in-call screen.
      activeElsewhere = mine
          .where((c) => !_acceptedHere.contains(c.id))
          .toList();
      // Re-adopt an active call only if THIS app session accepted it, e.g.
      // after a socket reconnect — the peer connection is still alive in
      // this isolate then. Adopting a call accepted elsewhere would open
      // a call screen with no audio.
      if (mine.isNotEmpty && activeCall == null && incomingCall == null) {
        final adopted = mine
            .where((c) => _acceptedHere.contains(c.id))
            .toList();
        if (adopted.isNotEmpty) activeCall = adopted.first;
      }
    }
  }

  void _applySnapshotIfPresent(Map<String, dynamic> msg) {
    if (msg.containsKey('waiting') || msg.containsKey('ringing')) {
      _applySnapshot(msg);
    }
  }

  // -- ringing ------------------------------------------------------------

  Future<void> _startRing(CallDto call) async {
    if (incomingCall?.id == call.id && _ringingNow) return;
    incomingCall = call;
    _ringStartedAt = DateTime.now();
    _ringingNow = true;
    _pushOverlayRinging(call);
    // CallKit (v1.2.3): if the FCM background handler already showed
    // the full-screen UI for this call, it is ringing natively — do not
    // also start the local ringtone/vibration (double ring). The
    // in-app screen still shows when the user opens the app. When the
    // CallKit UI appears a moment AFTER this ring starts, its
    // ACTION_CALL_INCOMING event stops the local audio
    // (_stopLocalRingAudio).
    final callkitUp = await CallKitService.wasShownRecently(call.id);
    if (!callkitUp) {
      try {
        await _ringPlayer.setReleaseMode(ReleaseMode.loop);
        await _ringPlayer.setVolume(1.0);
        await _ringPlayer.play(AssetSource('ringtone.wav'));
      } catch (_) {}
      try {
        if (await Vibration.hasVibrator()) {
          _vibrateTimer?.cancel();
          _vibrateTimer = Timer.periodic(const Duration(milliseconds: 1500), (
            _,
          ) {
            Vibration.vibrate(duration: 500);
          });
          Vibration.vibrate(duration: 500);
        }
      } catch (_) {}
    }
    // Bring the app to the front (best effort — Android may block
    // background launches; the notification tap is the fallback).
    try {
      FlutterForegroundTask.launchApp();
    } catch (_) {}
    await Foreground.update(
      '📞 مكالمة واردة — ${call.clientName} (${call.clientPhone})',
    );
    notifyListeners();
  }

  Future<void> stopRinging() async {
    if (!_ringingNow && incomingCall == null) return;
    final callId = incomingCall?.id;
    _ringingNow = false;
    incomingCall = null;
    _ringStartedAt = null;
    _vibrateTimer?.cancel();
    _vibrateTimer = null;
    if (activeCall != null) {
      _pushOverlayActive(activeCall!);
    } else {
      _pushOverlayIdle();
    }
    try {
      await _ringPlayer.stop();
    } catch (_) {}
    // CallKit (v1.2.3): dismiss the full-screen UI for this call too
    // (it may be up from the FCM push while the WS ring is the one
    // being stopped here). Guarded against the plugin's echo event.
    if (callId != null) unawaited(_dismissCallkit(callId));
    await Foreground.update(_serviceText());
    notifyListeners();
  }

  Duration get ringElapsed {
    if (_ringStartedAt == null) return Duration.zero;
    return DateTime.now().difference(_ringStartedAt!);
  }

  // v1.2.6: while the accepted call has no remote description (the
  // client's offer never arrived — the socket dropped during accept),
  // ask the client for the offer again every 5 s, up to 4 times. The
  // client's own retry loop keeps the offer flowing after that.
  Timer? _needOfferTimer;
  int _needOfferAttempts = 0;
  void _startNeedOfferWatch(int callId) {
    _stopNeedOfferWatch();
    _needOfferAttempts = 0;
    _needOfferTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (activeCall?.id != callId || webrtc.hasRemoteDescription) {
        _stopNeedOfferWatch();
        return;
      }
      _needOfferAttempts++;
      if (_needOfferAttempts > 4) {
        _stopNeedOfferWatch();
        return;
      }
      _sendWs({
        'type': 'signal',
        'callId': callId,
        'to': 'client',
        'data': {'needOffer': true},
      });
    });
  }

  void _stopNeedOfferWatch() {
    _needOfferTimer?.cancel();
    _needOfferTimer = null;
    _needOfferAttempts = 0;
  }

  // -- call actions --------------------------------------------------------

  /// Accept the ringing call. Mic is acquired BEFORE the POST, exactly
  /// like the web admin. Returns false (with [error] set) on failure.
  Future<bool> acceptCall(int callId) async {
    if (accepting) return false;
    accepting = true;
    notifyListeners();
    try {
      await webrtc.prepare();
    } catch (_) {
      error = 'يلزم السماح باستخدام المايك للرد على المكالمة.';
      accepting = false;
      notifyListeners();
      return false;
    }
    try {
      final call = await _api.acceptCall(callId);
      await stopRinging();
      activeCall = call;
      _acceptedHere.add(call.id);
      iceStateText = null;
      _startNeedOfferWatch(call.id);
      accepting = false;
      _pushOverlayActive(call);
      notifyListeners();
      return true;
    } on ApiError catch (e) {
      await webrtc.dispose();
      error = e.message;
      accepting = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> rejectCall(int callId) async {
    await stopRinging();
    try {
      await _api.rejectCall(callId);
    } on ApiError catch (e) {
      // v1.2.4: the native receiver may have already POSTed this
      // reject (killed-app decline) — 409 means "already rejected",
      // 404 the call is gone, 403 it belongs to another agent now.
      // None of those is an error to show the user.
      if (e.statusCode != 404 && e.statusCode != 409 && e.statusCode != 403) {
        error = e.message;
      }
    }
    unawaited(loadHistory());
    notifyListeners();
  }

  Future<void> endActiveCall() async {
    final call = activeCall;
    if (call == null) return;
    try {
      await _api.endCall(call.id);
    } catch (_) {}
    await _finishActiveCall();
  }

  Future<void> _remoteCallEnded(CallDto call) async {
    if (activeCall?.id != call.id) return;
    await _finishActiveCall();
  }

  Future<void> _finishActiveCall() async {
    _stopNeedOfferWatch();
    iceStateText = null;
    final id = activeCall?.id;
    if (id != null) {
      _acceptedHere.remove(id);
      // CallKit (v1.2.3): dismiss the plugin's lingering ongoing-call
      // notification (it appears when the call was accepted from the
      // full-screen UI). Guarded against the echo event.
      unawaited(_dismissCallkit(id));
    }
    activeCall = null;
    await webrtc.dispose();
    _pushOverlayIdle();
    // Ending a call starts the server's post-call auto-break: refresh the
    // profile so the UI shows 'break' until it expires (or the agent taps
    // 'available' to return early).
    await refreshMe();
    unawaited(loadHistory());
    notifyListeners();
  }

  /// End a call of mine that is active on another endpoint (web admin).
  /// The server lets the assigned agent end it from any endpoint.
  Future<void> endElsewhereCall(int callId) async {
    try {
      await _api.endCall(callId);
    } catch (_) {}
    activeElsewhere.removeWhere((c) => c.id == callId);
    _acceptedHere.remove(callId);
    unawaited(loadHistory());
    notifyListeners();
  }

  Future<void> setMuted(bool muted) async {
    await webrtc.setMuted(muted);
    notifyListeners();
  }

  Future<void> setSpeaker(bool on) async {
    await webrtc.setSpeaker(on);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _wantSocket = false;
    _stopNeedOfferWatch();
    _stopSocket();
    unawaited(_callkitSub?.cancel());
    overlay.dispose();
    _vibrateTimer?.cancel();
    unawaited(_ringPlayer.dispose());
    unawaited(webrtc.dispose());
    super.dispose();
  }
}
