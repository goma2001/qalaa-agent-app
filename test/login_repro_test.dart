import 'package:agent/call_service.dart';
import 'package:agent/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('real app tree renders login with Arabic localizations',
      (tester) async {
    tester.view.physicalSize = const Size(936, 2048);
    tester.view.devicePixelRatio = 2.34;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(QalaaAgentApp(state: AppState()));
    await tester.pump();
    // let restoreSession's post-frame callback run
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('تسجيل الدخول'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('دخول'), findsOneWidget);
  });
}
