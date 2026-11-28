import 'package:agent/api.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pure model tests — no server needed.
void main() {
  test('AgentUser parses publicUser, servedDepartments from department', () {
    final tech = AgentUser.fromJson({
      'id': 3,
      'name': 'أحمد',
      'username': 'ahmed',
      'role': 'agent',
      'active': true,
      'department': 'tech',
      'status': 'available',
      'break_until': 0,
    });
    expect(tech.servedDepartments, ['tech']);
    expect(tech.isOwner, false);

    final both = AgentUser.fromJson({
      'id': 4,
      'name': 'سارة',
      'username': 'sara',
      'role': 'agent',
      'active': 1,
      'department': 'both',
      'status': 'busy',
    });
    expect(both.servedDepartments, ['tech', 'billing']);
    expect(both.status, 'busy');
  });

  test('CallDto parses callDTO, tolerates null customer/rating', () {
    final c = CallDto.fromJson({
      'id': 12,
      'client_name': 'عميل اختبار',
      'client_phone': '+966500000000',
      'department': 'billing',
      'status': 'ringing',
      'agent_id': 3,
      'agent_name': 'أحمد',
      'created_at': '2026-11-27T20:00:00.000Z',
      'duration_sec': 0,
      'inquiry': 'النت بطيء',
      'vip': true,
      'customer': {
        'name': 'عميل اختبار',
        'balance': 150,
        'vip': true,
      },
      'rating': null,
    });
    expect(c.id, 12);
    expect(c.departmentName, 'حسابات وفواتير');
    expect(c.vip, true);
    expect(c.customerBalance, 150);
    expect(c.ratingStars, null);
    expect(c.createdDateTime?.year, 2026);
  });

  test('CallDto parses the full customer record (v1.2.4)', () {
    final c = CallDto.fromJson({
      'id': 12,
      'client_name': 'عميل اختبار',
      'client_phone': '+966500000000',
      'department': 'billing',
      'status': 'ringing',
      'agent_id': 3,
      'vip': true,
      'customer': {
        'id': 5,
        'name': 'عميل اختبار',
        'phone': '+966500000000',
        'username': 'user1',
        'package': 'باقة 100 ميجا',
        'balance': 150,
        'ip': '192.168.1.10',
        'broadcast_device': 'برج 1',
        'status': 'مفعل',
        'statement': 'حتى 17 ابريل',
        'server_name': 'سيرفر 2',
        'vip': true,
      },
    });
    expect(c.hasCustomer, true);
    expect(c.customerName, 'عميل اختبار');
    expect(c.customerBalance, 150);
    expect(c.customerPackage, 'باقة 100 ميجا');
    expect(c.customerServer, 'سيرفر 2');
    expect(c.customerStatus, 'مفعل');
    expect(c.customerStatement, 'حتى 17 ابريل');
    expect(c.customerIp, '192.168.1.10');
    expect(c.customerBroadcastDevice, 'برج 1');
    expect(c.customerUsername, 'user1');
    expect(c.vip, true);
  });

  test('CallDto hasCustomer is false without a customer record', () {
    final c = CallDto.fromJson({
      'id': 13,
      'client_name': 'زائر',
      'client_phone': '+966500000002',
      'department': 'tech',
      'status': 'ringing',
    });
    expect(c.hasCustomer, false);
    expect(c.customerName, null);
    expect(c.customerBalance, null);
  });

  test('ApiError carries the server message', () {
    final e = ApiError('هذه المكالمة من قسم آخر', statusCode: 403);
    expect(e.toString(), 'هذه المكالمة من قسم آخر');
    expect(e.statusCode, 403);
  });
}
