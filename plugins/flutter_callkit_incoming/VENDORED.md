# Vendored flutter_callkit_incoming 3.1.6 (Qalaa Net fork)

This is a vendored copy of the `flutter_callkit_incoming` package, version
**3.1.6**, taken from the pub cache
(`~/.pub-cache/hosted/pub.dev/flutter_callkit_incoming-3.1.6`). It is used
as a path dependency (`plugins/flutter_callkit_incoming`) so the app can
patch the plugin's native Android behaviour — behaviour the published
package does not expose.

## What was left out

- `example/` (399 KB) and `images/` (4.6 MB screenshots) — not needed to
  build the app.
- Everything else is the upstream package as published, except the patches
  listed below.

## Patches (all marked `Qalaa (v1.2.4 fork)` in the code)

1. **Killed-app decline reaches the server**
   (`android/src/main/kotlin/com/hiennv/flutter_callkit_incoming/`):
   - New `QalaaDeclineReporter.kt`: on decline, writes a decline nonce
     to SharedPreferences (`FlutterSharedPreferences`,
     `flutter.qalaa_pending_decline_nonce` / `..._at`), then POSTs
     `POST /api/calls/:id/reject` on a background thread while holding
     the receiver alive with `goAsync()`. The auth token is read through
     flutter_secure_storage 9.2.4's own `read("qalaa_token")` via
     reflection (see the file's doc comment — the app stores the token
     with v9's default options, where EncryptedSharedPreferences is OFF,
     so the token is a Base64 AES blob decrypted by the plugin's own
     storage cipher). Any failure is safe: the nonce stays and the Dart
     fallbacks (FCM re-push within ~45 s, app-start reconcile) still
     report the decline.
   - `CallkitIncomingBroadcastReceiver.kt`: the DECLINE branch (the
     single choke point for both the notification button and the
     full-screen activity) now calls `QalaaDeclineReporter.reportDecline`
     first. Nothing else in the receiver changed.
   - Why not the plugin's own recovery: `triggerDeclineRecovery` is
     dead code here — it is only called from `markDeclined`, and
     `markDeclined` is never reached because there is no Telecom
     connection (MANAGE_OWN_CALLS is not granted, so
     `driveTelecomConnection` returns early). The plugin's
     background-Dart route (`onBackgroundMessage`) is also dead: the
     background engine is created bare, with no plugin registration.
2. **Inquiry subtitle on the CallKit full-screen activity:**
   - `CallkitIncomingActivity.kt`: new `tvSubtitle` TextView, bound from
     `extra["inquiry"]` (the call's extra map), GONE when empty.
   - `android/src/main/res/layout/activity_callkit_incoming.xml` and
     `layout-w600dp-land/activity_callkit_incoming.xml`: the `tvSubtitle`
     view under `tvNumber`.
   - The inquiry arrives in `extra['inquiry']` from Dart
     (`CallKitService`); the server must include it in the FCM payload
     (one-line change in `sendFcmRing` — not yet deployed; the subtitle
     simply stays hidden until then).

## Binary files

The plugin's 28 PNG drawables are committed as `.b64` text files next
to the PNGs (the GitHub connector is text-only) and restored by
`tool/restore_binaries.sh` in CI before `flutter pub get`. The PNGs are
kept in the repo too, so a local `flutter pub get` works without the
restore step.

## Upgrading

If the app ever upgrades `flutter_callkit_incoming` past 3.1.6, re-apply
the two patches above to the new version and re-verify them against the
new native source — especially the DECLINE branch and the
`CallkitConnection`/`driveTelecomConnection` flow. If the app upgrades
`flutter_secure_storage` to v10 (new storage layer), re-verify
`QalaaDeclineReporter.readToken` — a failure there is safe (nonce
fallbacks), but the fast native POST would stop working.
