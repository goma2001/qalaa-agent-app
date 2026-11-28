import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../api.dart';
import '../call_service.dart';
import '../theme.dart';

/// Home screen: availability toggle, assigned departments, waiting queue,
/// call history, logout. The WS connection state is shown at the top.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.state});

  final AppState state;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _tab = 0;
  bool _askedNotif = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _askNotifOnce());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // v1.2.1: the user may grant notifications from Settings — re-read
    // the state when coming back so the warning card hides at once.
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshNotifStatus());
    }
  }

  /// Reads the notification-permission state into AppState (no prompt).
  Future<void> _refreshNotifStatus() async {
    try {
      final status = await Permission.notification.status;
      widget.state.setNotificationsEnabled(
        status.isGranted || status.isLimited,
      );
    } catch (_) {}
  }

  Future<void> _askNotifOnce() async {
    if (_askedNotif) return;
    _askedNotif = true;
    try {
      final status = await Permission.notification.status;
      if (status.isDenied) {
        await Permission.notification.request();
      }
      await _refreshNotifStatus();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipOval(
              child: Image.asset(
                'assets/logo.png',
                width: 34,
                height: 34,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 10),
            const Text('قلعة نت — الموظف'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'تسجيل الخروج',
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('تسجيل الخروج؟'),
                  content: const Text(
                    'سيتوقف استقبال المكالمات حتى تسجّل الدخول مجددًا.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('إلغاء'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('خروج'),
                    ),
                  ],
                ),
              );
              if (ok == true) await widget.state.logout();
            },
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) {
          final st = widget.state;
          final user = st.user;
          if (user == null) {
            return const Center(child: CircularProgressIndicator());
          }
          // The whole home screen is ONE scrollable list (v1.1.7): the
          // cards above used to sit in a fixed Column with the queue list
          // in an Expanded below, so on a short screen the lower cards
          // (update, overlay) were pushed below the fold with NO way to
          // scroll to them — the floating-button toggle was unreachable.
          // Now everything scrolls together: cards, tabs, queue/history.
          return RefreshIndicator(
            onRefresh: () => _tab == 0 ? st.refreshMe() : st.loadHistory(),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: _connectionBar(st)),
                if (st.activeElsewhere.isNotEmpty)
                  SliverToBoxAdapter(child: _elsewhereCard(st)),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _profileCard(st, user),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _statusCard(st),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _deptCard(st, user),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _updateCard(st),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                if (!st.notificationsEnabled) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: _notificationsCard(st),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 12)),
                ],
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _overlayCard(st),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                SliverToBoxAdapter(child: _tabs()),
                if (_tab == 0) _queueSliver(st) else _historySliver(st),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _connectionBar(AppState st) {
    final connected = st.socketState == SocketState.connected;
    final connecting = st.socketState == SocketState.connecting;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: connected
          ? QalaaTheme.green.withValues(alpha: 0.14)
          : QalaaTheme.gold.withValues(alpha: 0.14),
      child: Row(
        children: [
          Icon(
            connected ? Icons.wifi : Icons.wifi_off,
            size: 18,
            color: connected ? QalaaTheme.green : QalaaTheme.gold,
          ),
          const SizedBox(width: 8),
          Text(
            connected
                ? 'متصل بالخادم — جاهز لاستقبال المكالمات'
                : connecting
                    ? 'جارٍ الاتصال بالخادم…'
                    : 'غير متصل — جارٍ إعادة الاتصال…',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: connected ? QalaaTheme.green : QalaaTheme.gold,
            ),
          ),
        ],
      ),
    );
  }

  /// A call of mine that is active on another endpoint (web admin):
  /// show it plainly with an End button, so the agent is never confused
  /// about where the call is being handled.
  Widget _elsewhereCard(AppState st) {
    final c = st.activeElsewhere.first;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '📞 مكالمة جارية على جهاز آخر',
                      style:
                          TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${c.clientName} — ${c.clientPhone} (${c.departmentName})',
                      style: const TextStyle(
                          fontSize: 12.5, color: QalaaTheme.muted),
                    ),
                    const Text(
                      'تم الرد عليها من لوحة الويب — يمكنك إنهاؤها من هنا.',
                      style: TextStyle(
                          fontSize: 12.5, color: QalaaTheme.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () => st.endElsewhereCall(c.id),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: QalaaTheme.red.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: QalaaTheme.red, width: 1.5),
                  ),
                  child: const Text(
                    'إنهاء',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: QalaaTheme.red,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// In-app update box (v1.1.4): current version, check button, and — when
  /// a newer build is on the server — the new version with a download &
  /// install button.
  Widget _updateCard(AppState st) {
    final info = st.availableUpdate;
    final hasUpdate = info != null;
    return Card(
      color: hasUpdate ? QalaaTheme.green.withValues(alpha: 0.12) : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  '🔄 تحديث التطبيق',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                ),
                const Spacer(),
                if (st.currentVersion != null)
                  Text(
                    'الإصدار الحالي: ${st.currentVersion}',
                    style: const TextStyle(
                        fontSize: 12.5, color: QalaaTheme.muted),
                  ),
              ],
            ),
            if (hasUpdate) ...[
              const SizedBox(height: 6),
              Text(
                'يوجد تحديث جديد: ${info.version} (${info.build})',
                style: const TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              if (info.notes.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  info.notes,
                  style: const TextStyle(
                      fontSize: 12.5, color: QalaaTheme.muted),
                ),
              ],
            ] else if (st.updateError == null && !st.checkingUpdate) ...[
              const SizedBox(height: 2),
              const Text(
                'أنت على أحدث إصدار',
                style:
                    TextStyle(fontSize: 12.5, color: QalaaTheme.muted),
              ),
            ],
            // v1.2.1: the error used to hide behind the "update available"
            // branch, so a failed download looked like a dead button.
            if (st.updateError != null) ...[
              const SizedBox(height: 6),
              Text(
                st.updateError!,
                style:
                    const TextStyle(fontSize: 12.5, color: QalaaTheme.red),
              ),
            ],
            const SizedBox(height: 10),
            if (st.downloadingUpdate) ...[
              LinearProgressIndicator(value: st.downloadProgress),
              const SizedBox(height: 6),
              Text(
                'جارٍ تحميل التحديث… ${(st.downloadProgress * 100).round()}%',
                style: const TextStyle(
                    fontSize: 12.5, color: QalaaTheme.muted),
              ),
            ] else if (hasUpdate)
              _updateButton(
                'حدّث الآن',
                QalaaTheme.green,
                st.downloadAndInstallUpdate,
              )
            else
              _updateButton(
                st.checkingUpdate ? 'جارٍ التحقق…' : 'تحقق من التحديث',
                null,
                st.checkingUpdate ? null : st.checkForUpdate,
              ),
          ],
        ),
      ),
    );
  }

  /// Notifications warning card (v1.2.1): Android 13+ silently drops the
  /// FCM call notification when the notification permission is off, so a
  /// closed app never rings — and 1.2.0 showed nothing about it. The card
  /// only shows while the permission is off; the button opens the app's
  /// system settings page, and the card hides when coming back granted.
  Widget _notificationsCard(AppState st) {
    return Card(
      color: QalaaTheme.red.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '🔔 الإشعارات متوقفة',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'لن تصلك المكالمات والتطبيق مقفول — فعّل الإشعارات من إعدادات التطبيق.',
              style: TextStyle(fontSize: 12.5, color: QalaaTheme.muted),
            ),
            const SizedBox(height: 10),
            _updateButton(
              'فتح إعدادات التطبيق',
              QalaaTheme.green,
              () async {
                await openAppSettings();
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Floating overlay button card (v1.1.5): a castle button over other apps
  /// that shows incoming calls instantly, even when the app is closed.
  /// Enabling it without the system permission opens the "Display over
  /// other apps" settings page once.
  Widget _overlayCard(AppState st) {
    final on = st.overlayEnabled;
    final granted = st.overlayPermission;
    return Card(
      color: on && granted ? QalaaTheme.green.withValues(alpha: 0.12) : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  '🏰 الزر العائم',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                ),
                const Spacer(),
                Switch(
                  value: on,
                  onChanged: (v) => st.setOverlayEnabled(v),
                ),
              ],
            ),
            Text(
              on
                  ? (granted
                      ? 'ظاهر فوق أي تطبيق — أخضر يعني متصل، ولو جت مكالمة هتظهر على طول مع زر قبول ورفض.'
                      : 'الإذن غير ممنوح — افتح إعدادات "العرض فوق التطبيقات" من زر التفعيل بالأسفل.')
                  : 'مخفي — فعّله ليظهر فوق أي تطبيق حتى لو قفلت التطبيق.',
              style: const TextStyle(fontSize: 12.5, color: QalaaTheme.muted),
            ),
            if (on && !granted) ...[
              const SizedBox(height: 10),
              _updateButton(
                'منح إذن العرض فوق التطبيقات',
                QalaaTheme.green,
                () => st.setOverlayEnabled(true),
              ),
            ],
            if (on && granted) ...[
              const SizedBox(height: 10),
              _updateButton(
                'جرّب الزرار العائم',
                null,
                st.testOverlay,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _updateButton(String label, Color? fill, VoidCallback? onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: fill?.withValues(alpha: 0.16) ??
              QalaaTheme.border.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: fill ?? QalaaTheme.border,
            width: 1.5,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: fill ?? QalaaTheme.text,
          ),
        ),
      ),
    );
  }

  Widget _profileCard(AppState st, AgentUser user) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            avatarCircle(user.name, size: 52, fontSize: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user.name,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '@${user.username} — ${user.isOwner ? 'المالك' : 'موظف'}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: QalaaTheme.muted,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: st.isAvailable
                    ? QalaaTheme.green.withValues(alpha: 0.14)
                    : QalaaTheme.muted.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                st.isAvailable ? '🟢 متاح' : '🔴 ${agentStatusLabel(user.status)}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: st.isAvailable
                      ? QalaaTheme.green
                      : QalaaTheme.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusCard(AppState st) {
    final status = st.user?.status ?? 'available';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'حالتي',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              '«متاح» فقط هي التي يصلك فيها رنين المكالمات.',
              style: TextStyle(fontSize: 12.5, color: QalaaTheme.muted),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _statusChip(st, 'available', '🟢 متاح', status == 'available'),
                const SizedBox(width: 8),
                _statusChip(st, 'busy', '🔴 مشغول', status == 'busy'),
                const SizedBox(width: 8),
                _statusChip(st, 'break', '☕ استراحة', status == 'break'),
              ],
            ),
            if (st.error != null) ...[
              const SizedBox(height: 10),
              Text(
                st.error!,
                style: const TextStyle(
                  color: QalaaTheme.red,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statusChip(AppState st, String value, String label, bool selected) {
    return Expanded(
      child: InkWell(
        onTap: () => st.setStatus(value),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? QalaaTheme.green.withValues(alpha: 0.18)
                : QalaaTheme.bg2,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? QalaaTheme.green : QalaaTheme.border,
              width: selected ? 2 : 1.5,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: selected ? QalaaTheme.green : QalaaTheme.text,
            ),
          ),
        ),
      ),
    );
  }

  Widget _deptCard(AppState st, AgentUser user) {
    final served = user.servedDepartments;
    final isBoth = user.department == 'both';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'القسم الذي أتابعه الآن',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              isBoth
                  ? 'أقسامك المحددة من المالك: الدعم الفني وحسابات وفواتير. الاختيار هنا لعرض الطابور فقط — الرنين يصل من القسمين حسب توجيه السيرفر.'
                  : 'قسمك المحدد من المالك — الأقسام يحددها المالك فقط من لوحة الإدارة.',
              style: const TextStyle(fontSize: 12.5, color: QalaaTheme.muted),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (served.contains('tech'))
                  Expanded(
                    child: _deptChip(st, 'tech', '🛠️ دعم فني',
                        st.activeDept == 'tech', isBoth),
                  ),
                if (served.contains('tech') && served.contains('billing'))
                  const SizedBox(width: 8),
                if (served.contains('billing'))
                  Expanded(
                    child: _deptChip(st, 'billing', '💳 حسابات وفواتير',
                        st.activeDept == 'billing', isBoth),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _deptChip(
    AppState st,
    String dept,
    String label,
    bool selected,
    bool enabled,
  ) {
    return InkWell(
      onTap: enabled ? () => st.selectDept(dept) : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? QalaaTheme.cyan.withValues(alpha: 0.14)
              : QalaaTheme.bg2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? QalaaTheme.cyan : QalaaTheme.border,
            width: selected ? 2 : 1.5,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: selected ? QalaaTheme.cyan : QalaaTheme.text,
          ),
        ),
      ),
    );
  }

  Widget _tabs() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          _tabButton(0, '📞 الطابور'),
          const SizedBox(width: 8),
          _tabButton(1, '📋 سجل المكالمات'),
        ],
      ),
    );
  }

  Widget _tabButton(int index, String label) {
    final selected = _tab == index;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _tab = index),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? QalaaTheme.green : QalaaTheme.bg2,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? QalaaTheme.green : QalaaTheme.border,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : QalaaTheme.text,
            ),
          ),
        ),
      ),
    );
  }

  Widget _queueSliver(AppState st) {
    final queue = st.visibleWaiting;
    if (queue.isEmpty) {
      return const SliverToBoxAdapter(
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'الطابور فارغ — لا توجد مكالمات بانتظار في قسمك.',
              textAlign: TextAlign.center,
              style: TextStyle(color: QalaaTheme.muted),
            ),
          ),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.all(16),
      sliver: SliverList.builder(
        itemCount: queue.length,
        itemBuilder: (context, i) {
          final c = queue[i];
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  avatarCircle(c.clientName, size: 44, fontSize: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                c.clientName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            if (c.vip)
                              const Text(
                                '⭐ VIP',
                                style: TextStyle(
                                  color: QalaaTheme.gold,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          c.clientPhone,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                            color: QalaaTheme.muted,
                            fontSize: 13,
                          ),
                        ),
                        if (c.inquiry != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            '💬 ${c.inquiry!}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: QalaaTheme.muted,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  deptBadge(c.department),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _historySliver(AppState st) {
    final list = st.history;
    if (list.isEmpty) {
      return SliverToBoxAdapter(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'لا توجد مكالمات بعد.',
                  style: TextStyle(color: QalaaTheme.muted),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => st.loadHistory(),
                  child: const Text('تحديث'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.all(16),
      sliver: SliverList.builder(
        itemCount: list.length,
        itemBuilder: (context, i) {
          final c = list[i];
          final dt = c.createdDateTime;
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  avatarCircle(c.clientName, size: 44, fontSize: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                c.clientName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            statusBadge(c.status),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${c.clientPhone}  •  ${c.departmentName}',
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                            color: QalaaTheme.muted,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (dt != null)
                              '${dt.day}/${dt.month}/${dt.year} — ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}',
                            if (c.durationSec > 0)
                              'المدة ${formatDuration(c.durationSec)}',
                            if (c.ratingStars != null) '★' * c.ratingStars!,
                          ].join('  •  '),
                          style: const TextStyle(
                            color: QalaaTheme.muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
