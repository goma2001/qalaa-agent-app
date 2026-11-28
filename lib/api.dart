import 'dart:convert';

import 'package:http/http.dart' as http;

/// Base URL of the Qalaa Net call server.
///
/// Default is the live server. Overridden at build/test time with
/// `--dart-define=QALAA_BASE_URL=http://localhost:3100` for local testing.
const String kBaseUrl = String.fromEnvironment(
  'QALAA_BASE_URL',
  defaultValue: 'https://qalaa.ap-vpn.com',
);

String get kWsUrl {
  final base = kBaseUrl;
  if (base.startsWith('https://')) {
    return base.replaceFirst('https://', 'wss://');
  }
  if (base.startsWith('http://')) {
    return base.replaceFirst('http://', 'ws://');
  }
  return base;
}

/// Error thrown when the server answers with `{ "error": "..." }`.
class ApiError implements Exception {
  ApiError(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

String deptLabel(String dept) {
  switch (dept) {
    case 'tech':
      return 'دعم فني';
    case 'billing':
      return 'حسابات وفواتير';
    case 'both':
      return 'كل الأقسام';
    default:
      return dept;
  }
}

String callStatusLabel(String status) {
  switch (status) {
    case 'waiting':
      return 'بانتظار';
    case 'ringing':
      return 'يرن';
    case 'active':
      return 'نشطة';
    case 'ended':
      return 'منتهية';
    case 'missed':
      return 'فائتة';
    case 'rejected':
      return 'مرفوضة';
    case 'cancelled':
      return 'ملغاة';
    default:
      return status;
  }
}

String agentStatusLabel(String status) {
  switch (status) {
    case 'available':
      return 'متاح';
    case 'busy':
      return 'مشغول';
    case 'break':
      return 'استراحة';
    default:
      return status;
  }
}

/// The logged-in user, as returned by POST /api/auth/login and
/// GET /api/agents/me (`publicUser` on the server).
class AgentUser {
  AgentUser({
    required this.id,
    required this.name,
    required this.username,
    required this.role,
    required this.active,
    required this.department,
    required this.status,
    this.breakUntil = 0,
  });

  factory AgentUser.fromJson(Map<String, dynamic> j) {
    return AgentUser(
      id: (j['id'] as num?)?.toInt() ?? 0,
      name: (j['name'] ?? '') as String,
      username: (j['username'] ?? '') as String,
      role: (j['role'] ?? 'agent') as String,
      active: j['active'] == true || j['active'] == 1,
      department: (j['department'] ?? 'both') as String,
      status: (j['status'] ?? 'available') as String,
      breakUntil: (j['break_until'] as num?)?.toInt() ?? 0,
    );
  }

  final int id;
  final String name;
  final String username;
  final String role;
  final bool active;

  /// Owner-assigned department set: 'tech' | 'billing' | 'both' (v12 rule).
  final String department;

  /// 'available' | 'busy' | 'break'.
  final String status;
  final int breakUntil;

  bool get isOwner => role == 'owner';

  /// The departments this agent serves, from the owner-assigned value.
  List<String> get servedDepartments {
    if (department == 'both') return const ['tech', 'billing'];
    return [department];
  }
}

/// One call, as returned by the server (`callDTO`).
class CallDto {
  CallDto({
    required this.id,
    required this.clientName,
    required this.clientPhone,
    required this.department,
    required this.status,
    this.agentId,
    this.agentName,
    this.createdAt,
    this.durationSec = 0,
    this.inquiry,
    this.vip = false,
    this.customerName,
    this.customerBalance,
    this.customerPackage,
    this.customerServer,
    this.customerStatus,
    this.customerStatement,
    this.customerIp,
    this.customerBroadcastDevice,
    this.customerUsername,
    this.ratingStars,
  });

  factory CallDto.fromJson(Map<String, dynamic> j) {
    final customer = j['customer'] as Map<String, dynamic>?;
    final rating = j['rating'] as Map<String, dynamic>?;
    return CallDto(
      id: (j['id'] as num?)?.toInt() ?? 0,
      clientName: (j['client_name'] ?? '') as String,
      clientPhone: (j['client_phone'] ?? '') as String,
      department: (j['department'] ?? 'tech') as String,
      status: (j['status'] ?? '') as String,
      agentId: (j['agent_id'] as num?)?.toInt(),
      agentName: j['agent_name'] as String?,
      createdAt: j['created_at'] as String?,
      durationSec: (j['duration_sec'] as num?)?.toInt() ?? 0,
      inquiry: (j['inquiry'] as String?)?.isEmpty == true
          ? null
          : j['inquiry'] as String?,
      vip: j['vip'] == true,
      customerName: customer?['name'] as String?,
      customerBalance: (customer?['balance'] as num?)?.toDouble(),
      // Full customer record (v1.2.4): the server's customerDTO
      // returns these for a registered caller; all are optional and
      // empty strings when the sheet has no value for the field.
      customerPackage: customer?['package'] as String?,
      customerServer: customer?['server_name'] as String?,
      customerStatus: customer?['status'] as String?,
      customerStatement: customer?['statement'] as String?,
      customerIp: customer?['ip'] as String?,
      customerBroadcastDevice: customer?['broadcast_device'] as String?,
      customerUsername: customer?['username'] as String?,
      ratingStars: (rating?['stars'] as num?)?.toInt(),
    );
  }

  final int id;
  final String clientName;
  final String clientPhone;
  final String department;
  final String status;
  final int? agentId;
  final String? agentName;
  final String? createdAt;
  final int durationSec;
  final String? inquiry;
  final bool vip;
  final String? customerName;
  final double? customerBalance;
  final String? customerPackage;
  final String? customerServer;
  final String? customerStatus;
  final String? customerStatement;
  final String? customerIp;
  final String? customerBroadcastDevice;
  final String? customerUsername;
  final int? ratingStars;

  /// True when the call carries a registered-customer record (any
  /// customer field present and non-empty). The incoming-call screen
  /// shows the customer card only then.
  bool get hasCustomer {
    for (final v in [
      customerName,
      customerPackage,
      customerServer,
      customerStatus,
      customerStatement,
      customerIp,
      customerBroadcastDevice,
      customerUsername,
    ]) {
      if (v != null && v.isNotEmpty) return true;
    }
    return customerBalance != null;
  }

  String get departmentName => deptLabel(department);

  DateTime? get createdDateTime {
    if (createdAt == null) return null;
    return DateTime.tryParse(createdAt!);
  }
}

/// Thin REST client for the endpoints listed in CONTRACT.md.
/// Never logs the token or the password.
class ApiClient {
  ApiClient({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  final http.Client _http;
  String? _token;

  void setToken(String? token) => _token = token;

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (_token != null && _token!.isNotEmpty) 'Authorization': 'Bearer $_token',
  };

  dynamic _decode(http.Response r) {
    dynamic body;
    try {
      body = jsonDecode(r.body);
    } catch (_) {
      body = {};
    }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      final msg = (body is Map && body['error'] is String)
          ? body['error'] as String
          : 'خطأ ${r.statusCode}';
      throw ApiError(msg, statusCode: r.statusCode);
    }
    return body;
  }

  Future<Map<String, dynamic>> _get(String path) async {
    final r = await _http.get(Uri.parse('$kBaseUrl$path'), headers: _headers);
    return _decode(r) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> _post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final r = await _http.post(
      Uri.parse('$kBaseUrl$path'),
      headers: _headers,
      body: body == null ? null : jsonEncode(body),
    );
    return _decode(r) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> _patch(
    String path,
    Map<String, dynamic> body,
  ) async {
    final r = await _http.patch(
      Uri.parse('$kBaseUrl$path'),
      headers: _headers,
      body: jsonEncode(body),
    );
    return _decode(r) as Map<String, dynamic>;
  }

  /// POST /api/auth/login → ({token, user}).
  Future<({String token, AgentUser user})> login(
    String username,
    String password,
  ) async {
    final d = await _post('/api/auth/login', {
      'username': username.trim(),
      'password': password,
    });
    final token = d['token'] as String;
    _token = token;
    return (
      token: token,
      user: AgentUser.fromJson(d['user'] as Map<String, dynamic>),
    );
  }

  /// POST /api/auth/logout (best effort — never throws to the caller).
  Future<void> logout() async {
    try {
      await _post('/api/auth/logout');
    } catch (_) {
      // Session may already be gone; logout is local either way.
    }
    _token = null;
  }

  /// GET /api/agents/me.
  Future<AgentUser> me() async {
    final d = await _get('/api/agents/me');
    return AgentUser.fromJson(d['user'] as Map<String, dynamic>);
  }

  /// PATCH /api/agents/me/status.
  Future<AgentUser> setStatus(String status) async {
    final d = await _patch('/api/agents/me/status', {'status': status});
    return AgentUser.fromJson(d['user'] as Map<String, dynamic>);
  }

  /// GET /api/calls/history?limit=N.
  Future<List<CallDto>> history({int limit = 100}) async {
    final d = await _get('/api/calls/history?limit=$limit');
    final list = (d['calls'] as List?) ?? [];
    return list
        .map((e) => CallDto.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// POST /api/calls/:id/accept.
  Future<CallDto> acceptCall(int callId) async {
    final d = await _post('/api/calls/$callId/accept');
    return CallDto.fromJson(d['call'] as Map<String, dynamic>);
  }

  /// POST /api/calls/:id/reject.
  Future<CallDto> rejectCall(int callId) async {
    final d = await _post('/api/calls/$callId/reject');
    return CallDto.fromJson(d['call'] as Map<String, dynamic>);
  }

  /// POST /api/calls/:id/end (no body in v1 — no disposition prompt).
  Future<CallDto> endCall(int callId) async {
    final d = await _post('/api/calls/$callId/end');
    return CallDto.fromJson(d['call'] as Map<String, dynamic>);
  }

  /// POST /api/agents/me/fcm-token — register this device's FCM token so
  /// ring pushes reach it even when the app is closed (v1.2.0).
  /// '' clears the stored token (logout).
  Future<void> registerFcmToken(String token) async {
    await _post('/api/agents/me/fcm-token', {'fcm_token': token});
  }

  /// GET /api/availability?department=… (self-check).
  Future<bool> departmentAvailable(String department) async {
    final d = await _get('/api/availability?department=$department');
    return d['available'] == true;
  }
}
