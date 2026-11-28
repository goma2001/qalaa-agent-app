# R8 keep rules (v1.1.6, app hardening).
# Manifest-declared components are already kept by R8's built-in manifest
# rules; these are belt-and-braces so a rule change never strips them.
-keep class com.qalaa.agent.MainActivity { *; }
-keep class flutter.overlay.window.flutter_overlay_window.OverlayService { *; }
-keep class com.pravera.flutter_foreground_task.** { *; }
-keep class io.flutter.embedding.** { *; }
