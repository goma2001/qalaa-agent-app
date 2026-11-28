import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'call_service.dart';
import 'overlay_main.dart';
import 'screens/call_screens.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'services/fcm_service.dart';
import 'theme.dart';

/// Qalaa Net — agent app (Android).
///
/// Startup is intentionally light: the first frame renders immediately and
/// the saved session is restored afterwards (5 s timeout, falls back to
/// the login screen). No permission dialog runs before the first frame.
/// Firebase init is local config only (google-services.json) and fast.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  // FCM (v1.2.0): data messages arriving while the app is killed or
  // backgrounded are handled in a background isolate (see fcm_service.dart).
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  Foreground.init();
  final appState = AppState();
  FlutterForegroundTask.addTaskDataCallback((data) {
    if (data == 'heartbeat') appState.onTaskHeartbeat();
  });
  runApp(QalaaAgentApp(state: appState));
}

/// Floating overlay entry point (flutter_overlay_window): a separate
/// FlutterEngine showing the castle button over other apps. It shares no
/// state with main() — the two sides talk only through overlay messages.
@pragma('vm:entry-point')
void overlayMain() {
  runApp(const OverlayApp());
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
      // TextField (and other Material widgets) need MaterialLocalizations.
      // The app is Arabic-first, but the default delegates only support
      // English — without these, MaterialLocalizations.of(context) is null
      // and every TextField throws "Null check operator used on a null
      // value" (v1.1.0/v1.1.1 grey-box bug, found via the v1.1.1
      // diagnostic screenshot).
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ar'), Locale('en')],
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
