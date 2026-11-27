# Agent app — release APK build status: BLOCKED in this sandbox

**Date:** 2026-11-27 ~21:00 Asia/Riyadh
**App code status:** DONE and verified (see below). **No APK exists yet** —
the release build cannot run in this sandbox VM. Nothing was deployed to
the live server; `~/workspace/qalaa-call/server.js` and `public/` were not
touched.

## What is done and verified

- `CONTRACT.md` — API + WebSocket contract, sourced from `server.js` /
  `public/admin.js` (auth, `/api/agents/me`, status PATCH, departments
  PATCH always 403, availability, accept/reject/end, history, WS
  `call:ringing` routing, WebRTC answerer signaling, post-call auto-break).
- Full app: login, home (owner-assigned departments, active-department
  picker, available/busy/break toggle), foreground-service ringing,
  full-screen incoming call, WebRTC in-call screen, history, logout.
  Arabic RTL, dark `#0B1220` + green `#22C55E`.
- `flutter analyze` — clean ("No issues found!").
- `flutter test` — model unit tests 3/3 + contract test end-to-end
  against a LOCAL test server (login → me → departments 403 → status
  toggle → WS availability → client creates call → `call:ringing` to the
  right agent → accept → end → history → reject → logout).
- Release keystore created: `~/workspace/keystores/qalaa-agent-release.jks`
  (alias `qalaa-agent`, RSA 2048). Certificate SHA-256 fingerprint:
  `AE:A8:85:8F:FF:FD:A2:CE:17:65:C6:D9:F3:AA:E2:86:F5:96:48:B9:CC:E7:8F:86:F1:8E:88:8B:4D:85:A8:33`
  Password ONLY in `~/workspace/keystores/qalaa-agent-release.README`
  (mode 600). No keystore/password files inside `agent-app/`.
- FCM for killed-app ringing is out of v1 (documented in README):
  v1 rings while the app runs/backgrounded via the foreground service.

## The blocker (exact)

`flutter build apk --release` fails in this sandbox every time (4 attempts,
3 different Gradle errors, same root cause). The Gradle daemon starts and
listens, the Gradle client connects, dispatches the build — and the daemon
**never receives it**: its log shows no incoming connection, it sits idle,
the client times out after ~8–14 s with "The first result from the daemon
was empty" / "A new daemon was started but could not be connected to".

Proved with a minimal Java reproduction (`/tmp/ipc/Daemon2.java` +
`Client2.java`): a Java process spawns a child JVM that binds a
`ServerSocket` on `127.0.0.1`; the parent connects OK (TCP handshake
completes), but the child's `accept()` **never fires** and the read times
out. Same result on the real interface `198.19.0.2`, and the same symptom
with a Java client → Python server. Same-process loopback (threads) works;
**cross-process TCP accept is broken in this sandbox cell**.

Workarounds tried and exhausted:
- Gradle `-Xmx8G` → `-Xmx3G` (first failure was the template's 8 GB heap
  on a 6 GB VM; the daemon now starts, but the IPC failure remains).
- `org.gradle.daemon=false`, fresh `GRADLE_USER_HOME`, stale daemon
  registry cleared, output redirected to a file (no pipes).
- `/etc/hosts` remap of localhost → read-only bind mount, cannot edit.
- Fresh network namespace (`unshare -n`, `bwrap --unshare-user
  --unshare-net`): `ip link set lo up` → "Operation not permitted"
  (no `CAP_NET_ADMIN` even inside a user namespace).
- Gradle 8.12 has no in-process build mode; `--no-daemon` still forks a
  daemon, so there is no local Gradle path around this.

## How to get the APK (the way forward — updated 2026-11-28)

Build in **GitHub Actions** — the project's normal route for Flutter
(LAMMA/Salaty ship this way). The workflow is already written:
`.github/workflows/build-apk.yml` (repo root = `agent-app/`).

**No GitHub secrets are needed.** The CI build produces an UNSIGNED
release APK (the workflow fails the run if the APK comes out signed, so
a debug-signed APK can never slip through), and the APK is signed
locally afterwards with the v1 keystore below. The old secrets flow
(keystore restored from `ANDROID_KEYSTORE_BASE64` / `KEYSTORE_PASSWORD` /
`KEY_PASSWORD`) was removed 2026-11-28 — do not re-add it.

1. Create a **private** repo (e.g. `goma2001/qalaa-agent-app`) and push
   the contents of `~/workspace/qalaa-call/agent-app/` to `main`.
   (The GitHub App token cannot create user repos via the API — 403 —
   so the repo must be created from the browser. The push goes through
   the GitHub connector's `push-files` with the manifest at
   `/tmp/qalaa-agent-manifest`; 7 binary files are stored as `.b64` and
   restored in CI by `tool/restore_binaries.sh`.)
2. Run the workflow (Actions → Build agent APK → Run workflow, or push
   to `main`). It runs analyze + tests, builds the UNSIGNED release APK,
   and uploads `qalaa-agent-apk` as an artifact. Download it.
3. Sign locally with the v1 keystore (never commit it, never put its
   password in chat/task text — pass it via a mode-600 file):
   `zipalign` then `apksigner sign --ks ~/workspace/keystores/qalaa-agent-release.jks`
   (tools in `~/workspace/android-sdk/build-tools/35.0.0/`).
   Verify the signature fingerprint equals the v1 fingerprint above
   (`apksigner verify --print-certs`).
4. Verify on the phone: install over nothing (first install), check the
   launcher icon "قلعة نت الموظف", log in with a real agent account.

## Still needed after the APK exists (real-device test)

Owner creates a test agent in `/admin`, installs the APK on the HONOR
400 Pro, logs in, goes available, and a test call is placed from `/call`
— the phone must ring with the customer name/number, accept must connect
audio both ways, end must work, and the post-call break must show.
No device test has happened yet: everything above is code-checked only.
