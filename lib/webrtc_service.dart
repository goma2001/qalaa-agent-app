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
class WebRtcService {
  WebRtcService({required this.onSignalSend});

  /// Called with the `data` map to forward to the client over WS.
  final void Function(Map<String, dynamic> data) onSignalSend;

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  bool _muted = false;
  bool _speaker = false;

  /// Set once the client's offer has been applied.
  bool _hasRemoteDescription = false;

  /// Candidates that arrived before the remote description was set.
  final List<RTCIceCandidate> _pendingCandidates = [];

  bool get isMuted => _muted;
  bool get isSpeakerOn => _speaker;
  bool get hasPeer => _pc != null;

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
    _localStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': false,
    });
    _pc = await createPeerConnection(_config, {});
    for (final track in _localStream!.getAudioTracks()) {
      _pc!.addTrack(track, _localStream!);
    }
    _pc!.onIceCandidate = (candidate) {
      if (candidate.candidate != null && candidate.candidate!.isNotEmpty) {
        onSignalSend({
          'candidate': {
            'candidate': candidate.candidate,
            'sdpMid': candidate.sdpMid,
            'sdpMLineIndex': candidate.sdpMLineIndex,
          },
        });
      }
    };
    // Remote audio plays through the phone automatically (audio-only call).
    _pc!.onTrack = (_) {};
    await Helper.setSpeakerphoneOn(false);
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
        onSignalSend({
          'answer': {'sdp': answer.sdp, 'type': answer.type},
        });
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
    await Helper.setSpeakerphoneOn(on);
  }

  Future<void> dispose() async {
    _pendingCandidates.clear();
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
