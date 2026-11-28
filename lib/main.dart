import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'call_service.dart';
import 'screens/call_screens.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'theme.dart';

/// Qalaa Net — agent app (Android).
///
/// Startup is intentionally light: the first frame renders immediately and
/// the saved session is restored afterwards (5 s timeout, falls back to
/// the login screen). No permission dialog runs before the first frame.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Diagnostic: in release builds a failing widget is replaced by a plain
  // grey box (RenderErrorBox) with no message. Show the real exception
  // on screen instead, so a build error on a real device can be read
  // from a screenshot (v1.1.0 login form showed the grey box).
  ErrorWidget.builder = (details) {
    return Container(
      color: const Color(0xFF7F1D1D),
      padding: const EdgeInsets.all(12),
      child: Text(
        'خطأ في العرض:\n${details.exception}',
        style: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    );
  };
  Foreground.init();
  final appState = AppState();
  FlutterForegroundTask.addTaskDataCallback((data) {
    if (data == 'heartbeat') appState.onTaskHeartbeat();
  });
  runApp(QalaaAgentApp(state: appState));
}

class QalaaAgentApp extends StatelessWidget {
  const QalaaAgentApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'قلعة نت — الموظف',
      debugShowCheckedModeBanner: false,
      theme: QalaaTheme.dark,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      builder: (context, child) {
        // Arabic-first RTL for every screen (no localization delegates
        // needed — all strings in the app are Arabic).
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: _Root(state: state),
    );
  }
}

class _Root extends StatefulWidget {
  const _Root({required this.state});

  final AppState state;

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  bool _restoring = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await widget.state.restoreSession();
      if (mounted) setState(() => _restoring = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_restoring) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipOval(
                child: Image.asset(
                  'assets/logo.png',
                  width: 84,
                  height: 84,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'قلعة نت',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 20),
              const CircularProgressIndicator(),
            ],
          ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final st = widget.state;
        if (!st.loggedIn) return LoginScreen(state: st);
        if (st.incomingCall != null) return IncomingCallScreen(state: st);
        if (st.activeCall != null) return CallScreen(state: st);
        return HomeScreen(state: st);
      },
    );
  }
}
