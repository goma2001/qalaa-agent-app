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

  test('ApiError carries the server message', () {
    final e = ApiError('هذه المكالمة من قسم آخر', statusCode: 403);
    expect(e.toString(), 'هذه المكالمة من قسم آخر');
    expect(e.statusCode, 403);
  });
}
