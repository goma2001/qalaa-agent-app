import 'package:agent/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UpdateInfo', () {
    test('parses the server version JSON', () {
      final info = UpdateInfo.fromJson({
        'version': '1.1.4',
        'build': 6,
        'apkUrl': 'https://qalaa.ap-vpn.com/static/agent-app.apk',
        'notes': 'تحديثات جديدة',
      });
      expect(info.version, '1.1.4');
      expect(info.build, 6);
      expect(info.apkUrl, 'https://qalaa.ap-vpn.com/static/agent-app.apk');
      expect(info.notes, 'تحديثات جديدة');
      expect(info.valid, isTrue);
    });

    test('a newer server build is an update, same/older is not', () {
      const info = UpdateInfo(
        version: '1.1.4',
        build: 6,
        apkUrl: 'https://qalaa.ap-vpn.com/static/agent-app.apk',
        notes: '',
      );
      expect(info.isNewerThan(5), isTrue);
      expect(info.isNewerThan(6), isFalse);
      expect(info.isNewerThan(7), isFalse);
    });

    test('invalid payloads are not valid updates', () {
      expect(UpdateInfo.fromJson({}).valid, isFalse);
      expect(
        UpdateInfo.fromJson({'version': '1.1.4', 'build': 6}).valid,
        isFalse,
      );
      expect(
        UpdateInfo.fromJson({
          'version': '1.1.4',
          'build': 0,
          'apkUrl': 'https://qalaa.ap-vpn.com/static/agent-app.apk',
        }).valid,
        isFalse,
      );
    });
  });
}
