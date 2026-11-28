import 'package:agent/services/callkit_service.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CallKitService.buildParams (v1.2.3)', () {
    test('carries the server call id as the plugin id', () {
      final params = CallKitService.buildParams(
        callId: 42,
        name: 'أحمد',
        phone: '+966500000001',
        department: 'tech',
      );
      expect(params.id, '42');
      expect(params.nameCaller, 'أحمد');
      expect(params.handle, '+966500000001');
      expect(params.appName, 'قلعة نت');
      expect(params.type, 0);
      expect(params.duration, CallKitService.callDurationMs);
      expect(params.extra?['callId'], 42);
      expect(params.extra?['department'], 'tech');
    });

    test('uses the app ringtone as a raw resource, not the system default', () {
      final params = CallKitService.buildParams(
        callId: 7,
        name: 'عميل',
        phone: '',
        department: 'billing',
      );
      expect(params.android?.ringtonePath, 'ringtone_default');
    });

    test('Arabic accept/decline labels, no missed-call notification', () {
      final params = CallKitService.buildParams(
        callId: 7,
        name: 'عميل',
        phone: '',
        department: 'billing',
      );
      expect(params.android?.textAccept, 'قبول');
      expect(params.android?.textDecline, 'رفض');
      expect(params.missedCallNotification?.showNotification, isFalse);
    });

    test('full-screen variant differs only in isFullScreen', () {
      final normal = CallKitService.buildParams(
        callId: 9,
        name: 'عميل',
        phone: '',
        department: 'tech',
      );
      final full = CallKitService.buildParams(
        callId: 9,
        name: 'عميل',
        phone: '',
        department: 'tech',
        isFullScreen: true,
      );
      expect(normal.android?.isFullScreen, isNot(true));
      expect(full.android?.isFullScreen, isTrue);
      expect(full.id, normal.id);
      expect(full.android?.ringtonePath, normal.android?.ringtonePath);
      expect(full.duration, normal.duration);
    });

    test('empty caller name falls back to عميل', () {
      final params = CallKitService.buildParams(
        callId: 1,
        name: '',
        phone: '',
        department: 'tech',
      );
      expect(params.nameCaller, 'عميل');
    });
  });

  group('CallKitService.callIdOf', () {
    test('parses the plugin id back to the server call id', () {
      final params = CallKitService.buildParams(
        callId: 123,
        name: 'عميل',
        phone: '',
        department: 'tech',
      );
      expect(CallKitService.callIdOf(params), 123);
    });

    test('falls back to extra[callId] when the id is not numeric', () {
      const params = CallKitParams(
        id: 'not-a-number',
        extra: {'callId': 55},
      );
      expect(CallKitService.callIdOf(params), 55);
    });

    test('returns null when neither id nor extra carries a call id', () {
      const params = CallKitParams(id: 'not-a-number');
      expect(CallKitService.callIdOf(params), isNull);
    });
  });

  group('CallKitService.buildParams inquiry (v1.2.4)', () {
    test('carries the inquiry in extra when present', () {
      final params = CallKitService.buildParams(
        callId: 42,
        name: 'أحمد',
        phone: '+966500000001',
        department: 'tech',
        inquiry: 'النت بطيء من أمس',
      );
      expect(params.extra?['inquiry'], 'النت بطيء من أمس');
    });

    test('omits inquiry from extra when empty or absent', () {
      final noInquiry = CallKitService.buildParams(
        callId: 42,
        name: 'أحمد',
        phone: '+966500000001',
        department: 'tech',
      );
      expect(noInquiry.extra?.containsKey('inquiry'), false);
      final empty = CallKitService.buildParams(
        callId: 42,
        name: 'أحمد',
        phone: '+966500000001',
        department: 'tech',
        inquiry: '',
      );
      expect(empty.extra?.containsKey('inquiry'), false);
    });
  });
}
