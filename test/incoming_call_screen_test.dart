import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:agent/api.dart';
import 'package:agent/call_service.dart';
import 'package:agent/screens/call_screens.dart';
import 'package:agent/theme.dart';

/// v1.2.5 regression test: on a SMALL surface (360x640) with a tall
/// incoming call (long inquiry + full customer card — the exact shape
/// of the user's 2026-11-29 screenshot, where the Accept/Reject
/// buttons were buried below the fold), the buttons must be fully
/// visible and hittable WITHOUT scrolling. The v1.2.4
/// scroll-with-Spacer layout failed this: the tall content pushed
/// the buttons off the bottom edge.
///
/// No pumpAndSettle anywhere here: the pulsing avatar animation
/// repeats forever, so it never settles.
CallDto _tallCall({required String status}) => CallDto(
  id: 99,
  clientName: 'عبدالرحمن أحمد بيهقي',
  clientPhone: '+966501541862',
  department: 'tech',
  status: status,
  inquiry: 'النت مقطوع من الصبح وجربت أعيد تشغيل الراوتر أكثر من مرة وما اشتغل',
  customerName: 'عبدالرحمن أحمد بيهقي',
  customerBalance: 400,
  customerPackage: 'dma',
  customerServer: 'الصرف',
  customerStatus: 'متوقف',
  customerStatement: 'حتى01ابريل',
);

Future<void> _pumpSmallSurface(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('incoming-call Accept/Reject are fully visible and hittable on '
      '360x640 with a long inquiry + customer card', (tester) async {
    await _pumpSmallSurface(tester);

    final state = AppState();
    state.incomingCall = _tallCall(status: 'ringing');

    await tester.pumpWidget(
      MaterialApp(
        theme: QalaaTheme.dark,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: IncomingCallScreen(state: state),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // The customer card still renders (v1.2.4, content unchanged).
    // (The title carries a 👤 prefix and the inquiry a 💬 prefix,
    // so match by substring.)
    expect(find.textContaining('بيانات العميل'), findsOneWidget);
    expect(
      find.textContaining(
        'النت مقطوع من الصبح وجربت أعيد تشغيل الراوتر أكثر من مرة وما اشتغل',
      ),
      findsOneWidget,
    );

    // The round buttons are found by their icons; the قبول/رفض
    // labels sit below the circles, outside the button itself.
    final acceptIcon = find.byIcon(Icons.call);
    final rejectIcon = find.byIcon(Icons.call_end);
    expect(acceptIcon, findsOneWidget);
    expect(rejectIcon, findsOneWidget);

    // Fully inside the 360x640 viewport — not cut off at the bottom.
    final viewport = Offset.zero & const Size(360, 640);
    for (final f in [acceptIcon, rejectIcon]) {
      final rect = tester.getRect(f);
      expect(
        viewport.contains(rect.topLeft),
        isTrue,
        reason: '$f top-left outside the viewport',
      );
      expect(
        viewport.contains(rect.bottomRight),
        isTrue,
        reason: '$f bottom-right outside the viewport',
      );
    }

    // Hittable at their centres without any scrolling (the
    // framework's own hit-test finder).
    expect(acceptIcon.hitTestable(), findsOneWidget);
    expect(rejectIcon.hitTestable(), findsOneWidget);

    // The buttons must NOT live inside a Scrollable — they sit in
    // the fixed bottom bar (this is the regression the test guards).
    expect(
      find.ancestor(of: acceptIcon, matching: find.byType(Scrollable)),
      findsNothing,
    );
    expect(
      find.ancestor(of: rejectIcon, matching: find.byType(Scrollable)),
      findsNothing,
    );
  });

  testWidgets('in-call End button is fully visible and hittable on 360x640 '
      'with a long inquiry', (tester) async {
    await _pumpSmallSurface(tester);

    final state = AppState();
    state.activeCall = _tallCall(status: 'active');

    await tester.pumpWidget(
      MaterialApp(
        theme: QalaaTheme.dark,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: CallScreen(state: state),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final endButton = find.text('إنهاء المكالمة');
    expect(endButton, findsOneWidget);
    final rect = tester.getRect(endButton);
    expect(
      rect.bottom <= 640,
      isTrue,
      reason: 'End button bottom (${rect.bottom}) is below the viewport',
    );
    expect(endButton.hitTestable(), findsOneWidget);
    expect(
      find.ancestor(of: endButton, matching: find.byType(Scrollable)),
      findsNothing,
    );
  });
}
