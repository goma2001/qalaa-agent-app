import 'package:agent/services/overlay_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OverlayMessage', () {
    test('status / ringing / active / idle round-trip', () {
      expect(
          OverlayMessage.parse(
              OverlayMessage.status(connected: true).encode())?.kind,
          'status');
      expect(
          OverlayMessage.parse(
                  OverlayMessage.status(connected: true).encode())?.connected,
          isTrue);
      final ring = OverlayMessage.ringing(
          callId: 42, name: 'أحمد', phone: '+966500000001', dept: 'billing');
      final parsed = OverlayMessage.parse(ring.encode());
      expect(parsed?.kind, 'ringing');
      expect(parsed?.callId, 42);
      expect(parsed?.name, 'أحمد');
      expect(parsed?.phone, '+966500000001');
      expect(parsed?.dept, 'billing');
      final active =
          OverlayMessage.active(callId: 7, name: 'سارة', phone: '0500000002');
      final parsedActive = OverlayMessage.parse(active.encode());
      expect(parsedActive?.kind, 'active');
      expect(parsedActive?.callId, 7);
      expect(OverlayMessage.parse(OverlayMessage.idle().encode())?.kind,
          'idle');
    });

    test('overlay -> main actions round-trip', () {
      expect(OverlayMessage.parse(OverlayMessage.open().encode())?.kind,
          'open');
      expect(
          OverlayMessage.parse(OverlayMessage.accept(9).encode())?.callId, 9);
      expect(
          OverlayMessage.parse(OverlayMessage.reject(9).encode())?.kind,
          'reject');
      expect(OverlayMessage.parse(OverlayMessage.end(9).encode())?.kind,
          'end');
    });

    test('malformed payloads return null, never throw', () {
      expect(OverlayMessage.parse('not json'), isNull);
      expect(OverlayMessage.parse('{"kind":"ringing"}'), isNull);
      expect(OverlayMessage.parse('{"kind":"status"}'), isNull);
      expect(OverlayMessage.parse('{"kind":"nope","id":1}'), isNull);
      expect(OverlayMessage.parse(42), isNull);
      expect(OverlayMessage.parse(null), isNull);
    });
  });
}
