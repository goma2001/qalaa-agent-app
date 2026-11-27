import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

/// Contract test: the app's API layer against a REAL local server.
///
/// Run with the local test server up:
///   cd ~/workspace/qalaa-call
///   DB_PATH=/tmp/qalaa-agent-test.db PORT=3100 node server.js
///   (seed a test agent first — see agent-app/README-TESTING.md or the
///   seed script used by the run; pass its credentials below)
///
///   cd agent-app
///   flutter test --dart-define=QALAA_BASE_URL=http://localhost:3100 \
///     --dart-define=QALAA_TEST_AGENT_USER=testagent \
///     --dart-define=QALAA_TEST_AGENT_PASS=SEEDED_PASSWORD
///
/// This test does NOT touch the live server. It verifies the exact
/// request/response shapes the app depends on (CONTRACT.md) plus the
/// end-to-end ring → accept → end flow over the real WebSocket.
const String baseUrl = String.fromEnvironment(
  'QALAA_BASE_URL',
  defaultValue: 'http://localhost:3100',
);
const String agentUser = String.fromEnvironment(
  'QALAA_TEST_AGENT_USER',
  defaultValue: 'testagent',
);
const String agentPass = String.fromEnvironment(
  'QALAA_TEST_AGENT_PASS',
  defaultValue: '',
);

String get wsUrl {
  if (baseUrl.startsWith('https://')) {
    return '${baseUrl.replaceFirst('https://', 'wss://')}/ws';
  }
  return '${baseUrl.replaceFirst('http://', 'ws://')}/ws';
}

Map<String, String> authHeaders(String token) => {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };

/// Waits for a buffered WS message matching [pred], up to [timeout].
Future<Map<String, dynamic>> waitForMessage(
  List<Map<String, dynamic>> buffer,
  bool Function(Map<String, dynamic> m) pred, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    for (final m in buffer) {
      if (pred(m)) return m;
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  throw TimeoutException(
    'no matching WS message within ${timeout.inSeconds}s; got: '
    '${buffer.map((m) => m['type']).toList()}',
  );
}

void main() {
  test('contract: agent login → ring → accept → end (local server)', () async {
    if (agentPass.isEmpty) {
      fail(
        'QALAA_TEST_AGENT_PASS is empty — seed a test agent on the local '
        'server and pass its password with --dart-define.',
      );
    }
    final phone =
        '+9665${Random().nextInt(90000000) + 10000000}'; // fresh number per run

    // --- 1. Agent login ---------------------------------------------------
    var r = await http.post(
      Uri.parse('$baseUrl/api/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'username': agentUser, 'password': agentPass}),
    );
    expect(r.statusCode, 200, reason: 'agent login: ${r.body}');
    final login = jsonDecode(r.body) as Map<String, dynamic>;
    final token = login['token'] as String;
    expect(token.isNotEmpty, true);
    final agentId = (login['user'] as Map)['id'] as int;
    final headers = authHeaders(token);

    // --- 2. GET /api/agents/me -------------------------------------------
    // First clear any stale post-call auto-break from an earlier run:
    // PATCH available resets break_until=0 (server rule, v14.6).
    r = await http.patch(
      Uri.parse('$baseUrl/api/agents/me/status'),
      headers: headers,
      body: jsonEncode({'status': 'available'}),
    );
    expect(r.statusCode, 200, reason: r.body);
    r = await http.get(Uri.parse('$baseUrl/api/agents/me'), headers: headers);
    expect(r.statusCode, 200, reason: r.body);
    final me = jsonDecode(r.body)['user'] as Map<String, dynamic>;
    expect(me['department'], 'tech');
    expect(me['status'], 'available');

    // --- 3. PATCH /api/agents/me/departments → ALWAYS 403 (v12 rule) -----
    r = await http.patch(
      Uri.parse('$baseUrl/api/agents/me/departments'),
      headers: headers,
      body: jsonEncode({'departments': ['billing']}),
    );
    expect(r.statusCode, 403, reason: 'departments must stay owner-only');

    // --- 4. Status toggle busy → available -------------------------------
    r = await http.patch(
      Uri.parse('$baseUrl/api/agents/me/status'),
      headers: headers,
      body: jsonEncode({'status': 'busy'}),
    );
    expect(r.statusCode, 200, reason: r.body);
    expect(jsonDecode(r.body)['user']['status'], 'busy');
    r = await http.patch(
      Uri.parse('$baseUrl/api/agents/me/status'),
      headers: headers,
      body: jsonEncode({'status': 'available'}),
    );
    expect(r.statusCode, 200, reason: r.body);
    expect(jsonDecode(r.body)['user']['status'], 'available');

    // --- 5. Availability is false until the WS registers ------------------
    r = await http.get(
      Uri.parse('$baseUrl/api/availability?department=tech'),
    );
    expect(r.statusCode, 200);
    expect(jsonDecode(r.body)['available'], false);

    // --- 6. WS register as agent ------------------------------------------
    final channel = WebSocketChannel.connect(Uri.parse(wsUrl));
    final messages = <Map<String, dynamic>>[];
    final sub = channel.stream.listen((raw) {
      try {
        messages.add(jsonDecode(raw as String) as Map<String, dynamic>);
      } catch (_) {}
    });
    channel.sink.add(jsonEncode({
      'type': 'register',
      'role': 'agent',
      'token': token,
    }));
    final registered = await waitForMessage(
      messages,
      (m) => m['type'] == 'registered',
    );
    expect((registered['user'] as Map)['id'], agentId);
    expect(registered.containsKey('waiting'), true);
    expect(registered.containsKey('ringing'), true);

    // Now the agent counts as online.
    r = await http.get(
      Uri.parse('$baseUrl/api/availability?department=tech'),
    );
    expect(jsonDecode(r.body)['available'], true);

    // --- 7. Client creates a call → agent must get call:ringing ----------
    r = await http.post(
      Uri.parse('$baseUrl/api/calls'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'client_name': 'عميل اختبار',
        'client_phone': phone,
        'department': 'tech',
        'inquiry': 'اختبار عقد التطبيق',
      }),
    );
    expect(r.statusCode, 201, reason: 'create call: ${r.body}');
    final call = jsonDecode(r.body)['call'] as Map<String, dynamic>;
    final callId = call['id'] as int;
    expect(call['status'], 'waiting');

    final ringing = await waitForMessage(
      messages,
      (m) =>
          m['type'] == 'call:ringing' &&
          (m['call'] as Map)['id'] == callId,
    );
    expect((ringing['call'] as Map)['agent_id'], agentId);
    expect((ringing['call'] as Map)['client_phone'], phone);

    // --- 8. Accept → active ------------------------------------------------
    r = await http.post(
      Uri.parse('$baseUrl/api/calls/$callId/accept'),
      headers: headers,
    );
    expect(r.statusCode, 200, reason: 'accept: ${r.body}');
    expect(jsonDecode(r.body)['call']['status'], 'active');
    await waitForMessage(
      messages,
      (m) =>
          m['type'] == 'call:accepted' &&
          (m['call'] as Map)['id'] == callId,
    );

    // --- 9. End → ended -----------------------------------------------------
    r = await http.post(
      Uri.parse('$baseUrl/api/calls/$callId/end'),
      headers: headers,
    );
    expect(r.statusCode, 200, reason: 'end: ${r.body}');
    expect(jsonDecode(r.body)['call']['status'], 'ended');

    // Ending a call starts the server's post-call auto-break
    // (postCallBreakMinutes, default 2). Clear it so the second call
    // can be created immediately.
    r = await http.patch(
      Uri.parse('$baseUrl/api/agents/me/status'),
      headers: headers,
      body: jsonEncode({'status': 'available'}),
    );
    expect(r.statusCode, 200, reason: 'clear auto-break: ${r.body}');

    // --- 10. History contains the ended call ------------------------------
    r = await http.get(
      Uri.parse('$baseUrl/api/calls/history?limit=100'),
      headers: headers,
    );
    expect(r.statusCode, 200);
    final calls = jsonDecode(r.body)['calls'] as List;
    final found = calls.where((c) => c['id'] == callId).toList();
    expect(found.length, 1);
    expect(found.first['status'], 'ended');

    // --- 11. Second call → reject ------------------------------------------
    r = await http.post(
      Uri.parse('$baseUrl/api/calls'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'client_name': 'عميل اختبار 2',
        'client_phone': phone,
        'department': 'tech',
        'inquiry': 'اختبار الرفض',
      }),
    );
    expect(r.statusCode, 201, reason: 'create call 2: ${r.body}');
    final call2 = jsonDecode(r.body)['call'] as Map<String, dynamic>;
    final call2Id = call2['id'] as int;
    await waitForMessage(
      messages,
      (m) =>
          m['type'] == 'call:ringing' &&
          (m['call'] as Map)['id'] == call2Id,
    );
    r = await http.post(
      Uri.parse('$baseUrl/api/calls/$call2Id/reject'),
      headers: headers,
    );
    expect(r.statusCode, 200, reason: 'reject: ${r.body}');
    expect(jsonDecode(r.body)['call']['status'], 'rejected');

    // --- 12. Logout ----------------------------------------------------------
    r = await http.post(
      Uri.parse('$baseUrl/api/auth/logout'),
      headers: headers,
    );
    expect(r.statusCode, 200);

    await sub.cancel();
    await channel.sink.close();
  });
}
