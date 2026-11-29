import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:agent/api.dart';
import 'package:agent/call_service.dart';
import 'package:agent/screens/call_screens.dart';
import 'package:agent/theme.dart';
import 'package:agent/webrtc_service.dart';

/// WebRTC retry machinery (v1.2.6) — the answer/candidate retention and
/// re-send, the ICE-state reporting, and the need-offer guard.
///
/// The fake peer connection / media stream below stand in for the real
/// flutter_webrtc plugin (which needs a platform channel): the service
/// takes both as injectable factories, so the retry logic itself is
/// fully testable here. The real two-phone audio path can still only be
/// proven on the user's HONOR.
class FakePeerConnection implements RTCPeerConnection {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #setRemoteDescription:
      case #setLocalDescription:
      case #addCandidate:
      case #close:
      case #dispose:
        return Future.value();
      case #createAnswer:
        return Future.value(
          RTCSessionDescription('v=0\r\nfake-answer', 'answer'),
        );
      case #addTrack:
        return Future.value();
    }
    return null;
  }

  // Real interface members (plain fields): the service assigns its
  // callbacks here, and the test fires them through these fields.
  @override
  void Function(RTCIceCandidate)? onIceCandidate;
  @override
  void Function(RTCIceConnectionState)? onIceConnectionState;
  @override
  void Function(RTCTrackEvent)? onTrack;

  void fireIceCandidate(RTCIceCandidate candidate) =>
      onIceCandidate?.call(candidate);

  void fireIceState(RTCIceConnectionState state) =>
      onIceConnectionState?.call(state);
}

class FakeMediaStream implements MediaStream {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #getAudioTracks:
      case #getTracks:
        return <MediaStreamTrack>[];
      case #dispose:
        return Future.value();
    }
    return null;
  }
}

void main() {
  // AppState() creates an AudioPlayer (ringtone); the audioplayers
  // plugin has no platform channel in unit tests, so its async init
  // would throw a MissingPluginException into whichever test happens
  // to be running. Mock both channels to no-ops for this file.
  setUp(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in [
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => null,
      );
    }
  });

  group('iceConnectionStateLabel', () {
    test('maps every ICE state to an Arabic label', () {
      expect(
        iceConnectionStateLabel(
          RTCIceConnectionState.RTCIceConnectionStateChecking,
        ),
        'جارٍ الاتصال…',
      );
      expect(
        iceConnectionStateLabel(
          RTCIceConnectionState.RTCIceConnectionStateConnected,
        ),
        'متصل',
      );
      expect(
        iceConnectionStateLabel(
          RTCIceConnectionState.RTCIceConnectionStateCompleted,
        ),
        'متصل',
      );
      expect(
        iceConnectionStateLabel(
          RTCIceConnectionState.RTCIceConnectionStateDisconnected,
        ),
        contains('انقطع'),
      );
      expect(
        iceConnectionStateLabel(
          RTCIceConnectionState.RTCIceConnectionStateFailed,
        ),
        'تعذّر الاتصال',
      );
      expect(
        iceConnectionStateLabel(
          RTCIceConnectionState.RTCIceConnectionStateClosed,
        ),
        'تعذّر الاتصال',
      );
    });
  });

  group('WebRtcService retry', () {
    test('offer → answer stored; resendAnswer re-sends answer + candidates',
        () async {
      final sent = <Map<String, dynamic>>[];
      final iceStates = <RTCIceConnectionState>[];
      final pc = FakePeerConnection();
      final service = WebRtcService(
        onSignalSend: (data) => sent.add(data),
        onIceConnectionState: (s) => iceStates.add(s),
        acquireMedia: (_) async => FakeMediaStream(),
        createConnection: (_, __) async => pc,
      );

      expect(service.hasRemoteDescription, isFalse);
      expect(service.hasAnswer, isFalse);
      service.resendAnswer();
      expect(sent, isEmpty, reason: 'nothing to re-send before an answer');

      await service.prepare();

      // A gathered local candidate is sent AND remembered.
      pc.fireIceCandidate(
        RTCIceCandidate('candidate:1 1 udp 1 1.2.3.4 5000 typ host', '0', 0),
      );
      expect(sent.where((m) => m['candidate'] != null).length, 1);

      // The client's offer produces exactly one answer.
      await service.handleSignal({
        'offer': {'sdp': 'v=0\r\nfake-offer', 'type': 'offer'},
      });
      expect(service.hasRemoteDescription, isTrue);
      expect(service.hasAnswer, isTrue);
      final answers = sent.where((m) => m['answer'] != null).toList();
      expect(answers.length, 1);
      expect(answers.first['answer']['type'], 'answer');

      // Reconnect: the answer and the earlier candidate go out again.
      sent.clear();
      service.resendAnswer();
      expect(sent.where((m) => m['answer'] != null).length, 1);
      expect(sent.where((m) => m['candidate'] != null).length, 1);

      // ICE state changes are forwarded to the listener.
      pc.fireIceState(RTCIceConnectionState.RTCIceConnectionStateConnected);
      expect(
        iceStates,
        contains(RTCIceConnectionState.RTCIceConnectionStateConnected),
      );

      await service.dispose();
      expect(service.hasAnswer, isFalse);
      sent.clear();
      service.resendAnswer();
      expect(sent, isEmpty, reason: 'dispose clears the stored answer');
    });
  });

  group('AppState.needsOffer', () {
    test('true only while a call is active and no offer arrived', () {
      final state = AppState();
      expect(state.needsOffer, isFalse, reason: 'no active call');
      state.activeCall = CallDto(
        id: 7,
        clientName: 'عميل',
        clientPhone: '+966500000007',
        department: 'tech',
        status: 'active',
      );
      expect(state.needsOffer, isTrue);
    });
  });

  group('CallScreen ICE label', () {
    testWidgets('shows the ICE state line under the timer', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = AppState();
      state.activeCall = CallDto(
        id: 7,
        clientName: 'عميل',
        clientPhone: '+966500000007',
        department: 'tech',
        status: 'active',
      );
      state.iceStateText = 'جارٍ الاتصال…';

      await tester.pumpWidget(
        MaterialApp(
          theme: QalaaTheme.dark,
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: CallScreen(state: state),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('جارٍ الاتصال…'), findsOneWidget);
    });
  });
}
