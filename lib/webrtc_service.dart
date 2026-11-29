import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

/// WebRTC audio for one call, following the web admin protocol exactly
/// (see CONTRACT.md):
///
/// - The CLIENT creates the offer; the agent is the answerer.
/// - Signaling goes through the app WebSocket as
///   `{type:"signal", callId, to:"client", data:{answer|candidate}}`
///   and arrives as `{type:"signal", callId, from:"client", data:{offer|candidate}}`.
/// - ICE servers are STUN-only, same as the web client.
///
/// v1.2.6: the offer/answer exchange survives a WS drop. The last answer
/// and every local candidate sent so far are kept, so they can be
/// re-sent after a reconnect (see [resendAnswer]); ICE connection state
/// is reported through [onIceConnectionState] so a call that never
/// connects is visible on the call screen instead of silent dead air.
class WebRtcService {
  WebRtcService({
    required this.onSignalSend,
    this.onIceConnectionState,
    Future<MediaStream> Function(Map<String, dynamic>)? acquireMedia,
    Future<RTCPeerConnection> Function(Map<String, dynamic>, Map<String, dynamic>)? createConnection,
  })  : _acquireMedia = acquireMedia ??
            ((constraints) =>
                navigator.mediaDevices.getUserMedia(constraints)),
        _createConnection = createConnection ?? createPeerConnection;

  /// Called with the `data` map to forward to the client over WS.
  final void Function(Map<String, dynamic> data) onSignalSend;

  /// Fires on every ICE connection-state change (checking → connected →
  /// disconnected/failed …). The app shows it on the call screen.
  final void Function(RTCIceConnectionState state)? onIceConnectionState;

  final Future<MediaStream> Function(Map<String, dynamic>) _acquireMedia;
  final Future<RTCPeerConnection> Function(Map<String, dynamic>, Map<String, dynamic>) _createConnection;

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  bool _muted = false;
  bool _speaker = false;

  /// Set once the client's offer has been applied.
  bool _hasRemoteDescription = false;

  /// The last answer we created (v1.2.6) — re-sent after a WS reconnect.
  Map<String, dynamic>? _lastAnswer;

  /// Local ICE candidates already sent (v1.2.6) — re-sent with the answer.
  final List<Map<String, dynamic>> _sentCandidates = [];

  /// Candidates that arrived before the remote description was set.
  final List<RTCIceCandidate> _pendingCandidates = [];

  bool get isMuted => _muted;
  bool get isSpeakerOn => _speaker;
  bool get hasPeer => _pc != null;

  /// True once the client's offer has been applied (i.e. the peer
  /// connection is past the offer stage). While false after an accept,
  /// the app asks the client for the offer again.
  bool get hasRemoteDescription => _hasRemoteDescription;

  /// True once we have created an answer for the current call.
  bool get hasAnswer => _lastAnswer != null;

  static const Map<String, dynamic> _config = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ],
  };

  /// Acquire the microphone and create the peer connection.
  /// Must run BEFORE POST /api/calls/:id/accept (web admin order).
  /// Throws if the mic permission is denied.
  Future<void> prepare() async {
    await dispose();
    _localStream = await _acquireMedia({
      'audio': true,
      'video': false,
    });
    _pc = await _createConnection(_config, {});
    for (final track in _localStream!.getAudioTracks()) {
      _pc!.addTrack(track, _localStream!);
    }
    _pc!.onIceCandidate = (candidate) {
      if (candidate.candidate != null && candidate.candidate!.isNotEmpty) {
        final map = {
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        };
        // v1.2.6: remember what we sent, so a reconnect can re-send it.
        if (_sentCandidates.length < 50) _sentCandidates.add(map);
        onSignalSend({'candidate': map});
      }
    };
    // v1.2.6: report ICE state so a call that never connects is visible.
    _pc!.onIceConnectionState = (state) {
      onIceConnectionState?.call(state);
    };
    // Remote audio plays through the phone automatically (audio-only call).
    _pc!.onTrack = (_) {};
    // A speakerphone failure must never kill mic setup (and must not
    // break unit tests, which have no platform channel).
    try {
      await Helper.setSpeakerphoneOn(false);
    } catch (_) {}
    _speaker = false;
  }

  /// Handle one incoming `signal` data map from the client.
  Future<void> handleSignal(Map<String, dynamic> data) async {
    final pc = _pc;
    if (pc == null) return;
    try {
      if (data['offer'] != null) {
        final offer = data['offer'] as Map<String, dynamic>;
        await pc.setRemoteDescription(
          RTCSessionDescription(
            offer['sdp'] as String,
            offer['type'] as String,
          ),
        );
        final answer = await pc.createAnswer();
        await pc.setLocalDescription(answer);
        _lastAnswer = {'sdp': answer.sdp, 'type': answer.type};
        onSignalSend({'answer': _lastAnswer});
        _hasRemoteDescription = true;
        for (final c in _pendingCandidates) {
          await pc.addCandidate(c);
        }
        _pendingCandidates.clear();
      } else if (data['candidate'] != null) {
        final c = data['candidate'] as Map<String, dynamic>;
        final candidate = RTCIceCandidate(
          c['candidate'] as String?,
          c['sdpMid'] as String?,
          (c['sdpMLineIndex'] as num?)?.toInt(),
        );
        if (_hasRemoteDescription) {
          await pc.addCandidate(candidate);
        } else {
          _pendingCandidates.add(candidate);
        }
      }
    } catch (_) {
      // A bad signal frame must never kill the call screen; the peer
      // stays usable and the next frame is processed normally.
    }
  }

  /// Re-send the last answer plus every local candidate gathered so far
  /// (v1.2.6). Called after a WS reconnect during an active call: the
  /// client's offer may have been lost, or our answer may never have
  /// reached it. No-op when no answer exists yet.
  void resendAnswer() {
    final answer = _lastAnswer;
    if (_pc == null || answer == null) return;
    onSignalSend({'answer': answer});
    for (final c in _sentCandidates) {
      onSignalSend({'candidate': c});
    }
  }

  Future<void> setMuted(bool muted) async {
    _muted = muted;
    final stream = _localStream;
    if (stream != null) {
      for (final track in stream.getAudioTracks()) {
        track.enabled = !muted;
      }
    }
  }

  Future<void> setSpeaker(bool on) async {
    _speaker = on;
    try {
      await Helper.setSpeakerphoneOn(on);
    } catch (_) {}
  }

  Future<void> dispose() async {
    _pendingCandidates.clear();
    _sentCandidates.clear();
    _lastAnswer = null;
    _hasRemoteDescription = false;
    try {
      await _pc?.close();
    } catch (_) {}
    _pc = null;
    try {
      _localStream?.getTracks().forEach((t) => t.stop());
      await _localStream?.dispose();
    } catch (_) {}
    _localStream = null;
    _muted = false;
    _speaker = false;
  }
}

/// Arabic label for an ICE connection state, shown on the call screen
/// (v1.2.6) so the agent can see whether audio is actually connecting.
String iceConnectionStateLabel(RTCIceConnectionState state) {
  switch (state) {
    case RTCIceConnectionState.RTCIceConnectionStateChecking:
      return 'جارٍ الاتصال…';
    case RTCIceConnectionState.RTCIceConnectionStateConnected:
    case RTCIceConnectionState.RTCIceConnectionStateCompleted:
      return 'متصل';
    case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
      return 'انقطع الاتصال — جارٍ إعادة المحاولة…';
    case RTCIceConnectionState.RTCIceConnectionStateFailed:
    case RTCIceConnectionState.RTCIceConnectionStateClosed:
      return 'تعذّر الاتصال';
    case RTCIceConnectionState.RTCIceConnectionStateNew:
    case RTCIceConnectionState.RTCIceConnectionStateCount:
      return 'جارٍ الاتصال…';
  }
}
