import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../call_service.dart';
import '../theme.dart';

/// Full-screen incoming-call view: customer name + phone + department,
/// accept / reject. Shows how long the phone has been ringing.
class IncomingCallScreen extends StatefulWidget {
  const IncomingCallScreen({super.key, required this.state});

  final AppState state;

  @override
  State<IncomingCallScreen> createState() => _IncomingCallScreenState();
}

class _IncomingCallScreenState extends State<IncomingCallScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _pulse.dispose();
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: QalaaTheme.bg,
        body: SafeArea(
          child: ListenableBuilder(
            listenable: st,
            builder: (context, _) {
              final call = st.incomingCall;
              if (call == null) {
                return const Center(child: CircularProgressIndicator());
              }
              // v1.2.5: the Accept/Reject buttons live in a FIXED bottom
              // bar OUTSIDE the scrollable area, so they are always
              // fully visible on first paint at any screen height. Only
              // the content above (header, avatar, inquiry, customer
              // card) scrolls. The v1.2.4 scroll-with-Spacer approach
              // failed on the HONOR 400 Pro: the tall content pushed
              // the buttons below the fold and they needed scrolling
              // to reach (user's 2026-11-29 screenshot).
              return Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
                      child: Column(
                        children: [
                          const SizedBox(height: 8),
                          const Text(
                            '📞 مكالمة واردة',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: QalaaTheme.muted,
                            ),
                          ),
                          Text(
                            'يرن منذ ${formatDuration(st.ringElapsed.inSeconds)}',
                            style: const TextStyle(
                              fontSize: 13,
                              color: QalaaTheme.muted,
                            ),
                          ),
                          const SizedBox(height: 20),
                          ScaleTransition(
                            scale: Tween<double>(begin: 1, end: 1.08).animate(
                              CurvedAnimation(
                                parent: _pulse,
                                curve: Curves.easeInOut,
                              ),
                            ),
                            child: avatarCircle(
                              call.clientName,
                              size: 96,
                              fontSize: 40,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            call.clientName,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            call.clientPhone,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: QalaaTheme.text,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              deptBadge(call.department),
                              if (call.vip) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: QalaaTheme.gold.withValues(
                                      alpha: 0.16,
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: QalaaTheme.gold.withValues(
                                        alpha: 0.4,
                                      ),
                                    ),
                                  ),
                                  child: const Text(
                                    '⭐ عميل VIP',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: QalaaTheme.gold,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (call.inquiry != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: QalaaTheme.bg2,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: QalaaTheme.border),
                              ),
                              child: Text(
                                '💬 ${call.inquiry!}',
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  color: QalaaTheme.text,
                                ),
                              ),
                            ),
                          ],
                          if (call.hasCustomer) ...[
                            const SizedBox(height: 12),
                            _customerCard(call),
                          ],
                        ],
                      ),
                    ),
                  ),
                  // Fixed bottom bar: accept / reject + hint. Outside
                  // the scroll view, so always fully visible and
                  // tappable without scrolling.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _roundButton(
                                icon: Icons.call_end,
                                label: 'رفض',
                                color: QalaaTheme.red,
                                onPressed: st.accepting
                                    ? null
                                    : () => st.rejectCall(call.id),
                              ),
                            ),
                            const SizedBox(width: 24),
                            Expanded(
                              child: _roundButton(
                                icon: Icons.call,
                                label: 'قبول',
                                color: QalaaTheme.green,
                                onPressed: st.accepting
                                    ? null
                                    : () async {
                                        final ok = await st.acceptCall(call.id);
                                        if (!ok && context.mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                st.error ??
                                                    'تعذر قبول المكالمة',
                                              ),
                                            ),
                                          );
                                        }
                                      },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'القبول يفتح المايك ويبدأ المكالمة الصوتية.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: QalaaTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Compact customer-data card (v1.2.4): the registered customer's
  /// record from the sheet, under the inquiry box. Hidden entirely
  /// when there is no customer record ([CallDto.hasCustomer]).
  /// Missing values show "—".
  Widget _customerCard(CallDto call) {
    String v(String? s) => (s == null || s.isEmpty) ? '—' : s;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: QalaaTheme.bg2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: QalaaTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '👤 بيانات العميل',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          _cardRow('الاسم المسجل', v(call.customerName)),
          _cardRow('المديونية', formatMoney(call.customerBalance)),
          _cardRow('الباقة', v(call.customerPackage)),
          _cardRow('السيرفر', v(call.customerServer)),
          _cardRow('الحالة', v(call.customerStatus)),
          _cardRow('البيان', v(call.customerStatement)),
        ],
      ),
    );
  }

  Widget _cardRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 13, color: QalaaTheme.muted),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.left,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _roundButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback? onPressed,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 76,
          height: 76,
          child: ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: color,
              foregroundColor: Colors.white,
              shape: const CircleBorder(),
              padding: EdgeInsets.zero,
            ),
            child: Icon(icon, size: 34),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
      ],
    );
  }
}

/// In-call screen: timer, customer info, mute / speaker, end button.
/// The remote audio plays through the earpiece by default.
class CallScreen extends StatefulWidget {
  const CallScreen({super.key, required this.state});

  final AppState state;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  Timer? _tick;
  int _seconds = 0;
  bool _muted = false;
  bool _speaker = false;
  bool _ending = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _seconds++);
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: QalaaTheme.bg,
        body: SafeArea(
          child: ListenableBuilder(
            listenable: st,
            builder: (context, _) {
              final call = st.activeCall;
              if (call == null) {
                return const Center(child: CircularProgressIndicator());
              }
              // v1.2.5: same fix as the incoming screen — the mute /
              // speaker toggles and the End button live in a FIXED
              // bottom bar outside the scrollable area. The old fixed
              // Column with a Spacer overflowed (and cut the End
              // button off) whenever a long inquiry was present.
              return Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                      child: Column(
                        children: [
                          const SizedBox(height: 16),
                          avatarCircle(call.clientName, size: 96, fontSize: 40),
                          const SizedBox(height: 16),
                          Text(
                            call.clientName,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            call.clientPhone,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              fontSize: 19,
                              color: QalaaTheme.muted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 12),
                          deptBadge(call.department),
                          const SizedBox(height: 24),
                          Text(
                            formatDuration(_seconds),
                            style: const TextStyle(
                              fontSize: 44,
                              fontWeight: FontWeight.w300,
                              color: QalaaTheme.text,
                            ),
                          ),
                          const Text(
                            'مكالمة جارية',
                            style: TextStyle(
                              fontSize: 14,
                              color: QalaaTheme.green,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          // v1.2.6: حالة اتصال الصوت (ICE) — تظهر للموظف
                          // إن كان الصوت يتصل فعلًا أم عالقًا بلا صوت.
                          if (st.iceStateText != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              st.iceStateText!,
                              style: TextStyle(
                                fontSize: 13,
                                color: st.iceStateText == 'متصل'
                                    ? QalaaTheme.green
                                    : (st.iceStateText!.startsWith('تعذّر')
                                        ? Colors.red
                                        : QalaaTheme.muted),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                          if (call.inquiry != null) ...[
                            const SizedBox(height: 20),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: QalaaTheme.bg2,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: QalaaTheme.border),
                              ),
                              child: Text(
                                '💬 ${call.inquiry!}',
                                style: const TextStyle(fontSize: 14.5),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  // Fixed bottom bar: mute / speaker toggles + End
                  // button + recording note. Always fully visible.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _toggleButton(
                              icon: _muted ? Icons.mic_off : Icons.mic,
                              label: _muted ? 'كتم المايك' : 'المايك يعمل',
                              active: _muted,
                              onPressed: () async {
                                final next = !_muted;
                                await st.setMuted(next);
                                setState(() => _muted = next);
                              },
                            ),
                            const SizedBox(width: 24),
                            _toggleButton(
                              icon: Icons.volume_up,
                              label: _speaker ? 'مكبر الصوت' : 'سماعة الأذن',
                              active: _speaker,
                              onPressed: () async {
                                final next = !_speaker;
                                await st.setSpeaker(next);
                                setState(() => _speaker = next);
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: _ending
                                ? null
                                : () async {
                                    setState(() => _ending = true);
                                    await st.endActiveCall();
                                  },
                            icon: const Icon(Icons.call_end),
                            label: const Text('إنهاء المكالمة'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: QalaaTheme.red,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'المكالمة مسجلة لضمان جودة الخدمة — تُحفظ 7 أيام فقط.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: QalaaTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _toggleButton({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onPressed,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 64,
          height: 64,
          child: OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              shape: const CircleBorder(),
              padding: EdgeInsets.zero,
              backgroundColor: active
                  ? QalaaTheme.green.withValues(alpha: 0.2)
                  : QalaaTheme.bg2,
              side: BorderSide(
                color: active ? QalaaTheme.green : QalaaTheme.border,
                width: 1.5,
              ),
            ),
            child: Icon(
              icon,
              size: 28,
              color: active ? QalaaTheme.green : QalaaTheme.text,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(fontSize: 12.5)),
      ],
    );
  }
}
