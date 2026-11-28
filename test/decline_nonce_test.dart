import 'package:agent/services/decline_nonce.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Decline-nonce logic (v1.2.4) — pure decisions + the SharedPreferences
/// round-trip. The native POST itself (QalaaDeclineReporter) and the
/// killed-app end-to-end flow can only be proven on a real phone.
void main() {
  group('DeclineNonce.shouldReconcile', () {
    test('rejects when the nonce names the call, the server still '
        'rings it, and the plugin no longer holds it', () {
      expect(
        DeclineNonce.shouldReconcile(
          nonceCallId: '42',
          callId: '42',
          ringingCallIds: {'42', '43'},
          pluginCallIds: {},
        ),
        true,
      );
    });

    test('never rejects without a nonce', () {
      expect(
        DeclineNonce.shouldReconcile(
          nonceCallId: null,
          callId: '42',
          ringingCallIds: {'42'},
          pluginCallIds: {},
        ),
        false,
      );
    });

    test('never rejects a different call than the nonce names', () {
      expect(
        DeclineNonce.shouldReconcile(
          nonceCallId: '42',
          callId: '43',
          ringingCallIds: {'42', '43'},
          pluginCallIds: {},
        ),
        false,
      );
    });

    test('never rejects when the server no longer rings the call', () {
      expect(
        DeclineNonce.shouldReconcile(
          nonceCallId: '42',
          callId: '42',
          ringingCallIds: {'43'},
          pluginCallIds: {},
        ),
        false,
      );
    });

    test('never rejects a call the plugin still holds '
        '(a legitimate ring on screen)', () {
      expect(
        DeclineNonce.shouldReconcile(
          nonceCallId: '42',
          callId: '42',
          ringingCallIds: {'42'},
          pluginCallIds: {'42'},
        ),
        false,
      );
    });
  });

  group('DeclineNonce.isReRingOfDeclinedCall', () {
    test('true only for the same call id', () {
      expect(
        DeclineNonce.isReRingOfDeclinedCall(
          nonceCallId: '42',
          incomingCallId: '42',
        ),
        true,
      );
      expect(
        DeclineNonce.isReRingOfDeclinedCall(
          nonceCallId: '42',
          incomingCallId: '43',
        ),
        false,
      );
      expect(
        DeclineNonce.isReRingOfDeclinedCall(
          nonceCallId: null,
          incomingCallId: '42',
        ),
        false,
      );
    });
  });

  group('DeclineNonce read/clear', () {
    test('reads and clears the stored nonce', () async {
      SharedPreferences.setMockInitialValues({
        DeclineNonce.nonceKey: '42',
        DeclineNonce.nonceAtKey: 1000,
      });
      expect(await DeclineNonce.read(), '42');
      await DeclineNonce.clear('42');
      expect(await DeclineNonce.read(), null);
    });

    test('clear does not touch a nonce for another call', () async {
      SharedPreferences.setMockInitialValues({
        DeclineNonce.nonceKey: '43',
      });
      await DeclineNonce.clear('42');
      expect(await DeclineNonce.read(), '43');
    });
  });

  group('consumePendingDecline', () {
    test('posts the reject and clears the nonce when the call is '
        'still ringing', () async {
      SharedPreferences.setMockInitialValues({
        DeclineNonce.nonceKey: '42',
      });
      final posted = <String>[];
      await consumePendingDecline(
        ringingCallIds: {'42'},
        readPluginCallIds: () async => <String>{},
        postReject: (id) async {
          posted.add(id);
          return true;
        },
      );
      expect(posted, ['42']);
      expect(await DeclineNonce.read(), null);
    });

    test('keeps the nonce when the POST fails (retry by the next layer)',
        () async {
      SharedPreferences.setMockInitialValues({
        DeclineNonce.nonceKey: '42',
      });
      await consumePendingDecline(
        ringingCallIds: {'42'},
        readPluginCallIds: () async => <String>{},
        postReject: (_) async => false,
      );
      expect(await DeclineNonce.read(), '42');
    });

    test('clears a stale nonce when the server no longer rings the call',
        () async {
      SharedPreferences.setMockInitialValues({
        DeclineNonce.nonceKey: '42',
      });
      final posted = <String>[];
      await consumePendingDecline(
        ringingCallIds: {'43'},
        readPluginCallIds: () async => <String>{},
        postReject: (id) async {
          posted.add(id);
          return true;
        },
      );
      expect(posted, isEmpty);
      expect(await DeclineNonce.read(), null);
    });
  });
}
