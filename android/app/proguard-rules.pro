# R8 keep rules (v1.1.6, app hardening).
# Manifest-declared components are already kept by R8's built-in manifest
# rules; these are belt-and-braces so a rule change never strips them.
-keep class com.qalaa.agent.MainActivity { *; }
# CallKit incoming-call UI (v1.2.3): the plugin's activities, broadcast
# receiver and service live in its own package — keep them through R8
# (per the plugin README).
-keep class com.hiennv.flutter_callkit_incoming.** { *; }
-keep class flutter.overlay.window.flutter_overlay_window.OverlayService { *; }
-keep class com.pravera.flutter_foreground_task.** { *; }
-keep class io.flutter.embedding.** { *; }

# Play Core (v1.1.6 fix): Flutter's deferred-components support
# (FlutterPlayStoreSplitApplication / PlayStoreDeferredComponentManager)
# references com.google.android.play.core classes, but the library is not a
# dependency of this app and that code never runs. Without these rules R8
# fails the build with missing-class errors (CI run #78).
-dontwarn com.google.android.play.core.**
-keep class com.google.android.play.core.** { *; }
