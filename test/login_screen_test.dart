import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:agent/call_service.dart';
import 'package:agent/screens/login_screen.dart';
import 'package:agent/theme.dart';

void main() {
  testWidgets('login form renders fields + button on phone-size screen',
      (tester) async {
    // HONOR 400 Pro screenshot is 936x2048; logical size ~400x875.
    tester.view.physicalSize = const Size(936, 2048);
    tester.view.devicePixelRatio = 2.34;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = AppState();
    await tester.pumpWidget(
      MaterialApp(
        theme: QalaaTheme.dark,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: LoginScreen(state: state),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('تسجيل الدخول'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('دخول'), findsOneWidget);
    expect(find.text('الإصدار 1.2.0 • قلعة نت — تطبيق الموظف'),
        findsOneWidget);
  });
}
