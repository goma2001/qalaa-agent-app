# Qalaa Net — Agent App API Contract (v1)

Owner of this file: agent-app build (single writer). Backend is FROZEN for v1 —
the app is a client of the existing server only; nothing in `server.js` is changed.

Base URL: `https://qalaa.ap-vpn.com` · WebSocket: `wss://qalaa.ap-vpn.com/ws`
Local test base: `http://localhost:3100` / `ws://localhost:3100/ws`

Auth: `Authorization: Bearer <token>` on every protected call.
Error shape (all errors): `{ "error": "<arabic message>" }`
with HTTP 401 (not logged in / bad token), 403 (wrong department / not your call /
owner-only), 404 (not found), 409 (wrong call state / already busy).

## REST endpoints used by the app

### POST /api/auth/login
Request JSON: `{ "username": "<string>", "password": "<string>" }`
Response 200: `{ "token": "<opaque session token>", "user": { "id": 1, "username": "...", "name": "...", "role": "agent"|"owner" } }`
Errors: 401 wrong username/password, 403 account suspended.
Notes: sessions are stored in the DB (`sessions` table), no expiry in v1.
The token is the ONLY credential the app stores (flutter_secure_storage).

### POST /api/auth/logout
Auth required. Response: `{ "ok": true }`. Deletes the server-side session.

### GET /api/agents/me
Auth required. Response: `{ "user": <publicUser> }`.
`publicUser`:
```json
{
  "id": 3, "name": "…", "username": "…", "role": "agent",
  "active": true,
  "department": "tech" | "billing" | "both",
  "available_departments": "",           // LEGACY — server no longer reads it. Ignore.
  "status": "available" | "busy" | "break",
  "break_until": 0,                       // epoch ms; >now means auto-break still running
  "telegram_chat_id": ""
}
```
`department` is the OWNER-ASSIGNED department set (v12 rule). It is a single
value: one department, or `"both"`.

### PATCH /api/agents/me/status
Auth required. Request JSON: `{ "status": "available" | "busy" | "break" }`
Response 200: `{ "user": <publicUser> }`. Error 400 for any other value.
Effect: only `available` agents receive new calls. Setting `available` also
clears a pending auto-break (`break_until=0`). Setting it to `available`
triggers the server to assign waiting calls (`tryAssignNext`).

### PATCH /api/agents/me/departments — NEVER CALL (always 403)
The server answers every call with
`403 { "error": "الأقسام يحددها المالك فقط — لا يمكنك تغييرها" }`.
Departments are owner-assigned only (v12). The app MUST NOT offer to change
them and MUST NOT call this endpoint.

### GET /api/availability?department=tech|billing
Public. Response: `{ "department": "tech", "available": true, "agentsOnline": 1 }`.
(Used by the app only as a self-check that the agent counts as online.)

### GET /api/departments/status
Public. Response: `{ "tech": true, "billing": false }`.
(Used by the app only as a self-check.)

### In-app update (v1.1.4) — static files, no API
- `GET /static/agent-app-version.json` (public): `{ "version": "1.1.4", "build": 6,
  "apkUrl": "https://qalaa.ap-vpn.com/static/agent-app.apk", "notes": "..." }`.
  The app compares `build` with its own build number; a higher server
  build means an update is available.
- `GET /static/agent-app.apk` (public): the latest signed release APK. The app
  downloads it and opens the system installer (needs the
  `REQUEST_INSTALL_PACKAGES` permission). Both files live in the server's
  `public/` dir and are updated by the maintainer on every release — no
  server restart needed.

### GET /api/calls/history?limit=100
Auth required. `limit` 1..200 (default 100). Response: `{ "calls": [<callDTO>, …] }`,
newest first. The list is NOT paginated (single array, capped by `limit`).

### POST /api/calls/:id/accept
Auth required. No body. Response 200: `{ "call": <callDTO> }`.
Rules (server-enforced):
- `ringing` + `call.agent_id == me` → becomes `active`. Any other agent: 403
  ("المكالمة معروضة على موظف آخر").
- `waiting` (not yet assigned) → any agent serving the department may accept,
  unless already busy: 409 ("لديك مكالمة نشطة بالفعل").
- Wrong department (non-owner): 403 ("هذه المكالمة من قسم آخر").
- Any other state: 409.
App rule: accept ONLY from the incoming-call screen (call is `ringing` for me).

### POST /api/calls/:id/reject
Auth required. No body. Response 200: `{ "call": <callDTO>, "fallback": true? }`.
Rules: only `waiting`/`ringing`; wrong department: 403; ringing for another
agent: 403. A rejected call becomes `rejected` (creates a ticket + Telegram
missed alert; repeated rejects of one number can auto-block it). Exception:
rejecting a call that was ringing as the *preferred* agent returns it to the
queue instead (`fallback: true`).

### POST /api/calls/:id/end
Auth NOT required by the route (owner/agent/client may end), but the app always
sends the Bearer token. Optional JSON body: `{ "disposition": "resolved" |
"followup" | "field_visit" | "other" | "", "disposition_note": "<≤300 chars>" }`.
Response 200: `{ "call": <callDTO> }`. Active calls end as `ended`;
waiting/ringing end as `cancelled`. 409 if already finished, 403 if it is
another agent's call. v1 sends NO body (no disposition prompt).

## callDTO (the call object — same shape everywhere)
```json
{
  "id": 12, "client_name": "…", "client_phone": "+9665…",
  "department": "tech", "department_name": "دعم فني",
  "status": "waiting" | "ringing" | "active" | "ended" | "missed" | "rejected" | "cancelled",
  "queue_position": 0, "agent_id": 3, "agent_name": "…", "agent_username": "…",
  "created_at": "2026-11-27T…", "answered_at": null, "started_at": null,
  "ended_at": null, "duration_sec": 0, "inquiry": "…",
  "rating": { "stars": 5, "comment": "…" } | null,
  "analysis": { "summary": "…", "sentiment": "satisfied" | "neutral" | "angry", "model": "…", "created_at": "…" } | null,
  "customer": { "id": 1, "name": "…", "phone": "…", "username": "…", "package": "…", "balance": 0, "ip": "…", "broadcast_device": "…", "vip": false } | null,
  "vip": false, "transfer_from_name": null,
  "transcript": { "id": 1, "text": "…", "model": "…", "created_at": "…" } | null,
  "consults": [], "feedback": { "up": 0, "down": 0, "latest": null },
  "longCall": false, "has_photo": false, "has_voice_inquiry": false, "has_transfer_voice": false
}
```
Fields the app USES: id, client_name, client_phone, department,
department_name, status, agent_id, agent_name, created_at, duration_sec,
inquiry, vip, customer (name/balance/vip only), rating (history list).
Fields the app IGNORES (present but unused in v1): transcript, analysis,
consults, feedback, has_photo, has_voice_inquiry, has_transfer_voice,
transfer_from_name, queue_position, longCall.

## WebSocket — wss://qalaa.ap-vpn.com/ws

### Register (first message after open)
App → server: `{ "type": "register", "role": "agent", "token": "<token>" }`
Server → app: `{ "type": "registered", "role": "agent", "user": {id,username,name,role},
"waiting": [<callDTO>], "ringing": [<callDTO>], "active": [<callDTO>], "missed": [<callDTO>] }`
The four lists are the agent's queue snapshot, already filtered to the
departments this agent serves (plus calls assigned to this agent).
Bad token: server replies `{ "type": "error", "error": "توكن غير صالح" }` and
does NOT register the socket (no calls will ever arrive).

### Multi-endpoint (v17.1)
An agent may be connected from the Android app AND the web admin at the
same time. The server keeps one socket set per agent: every socket receives
the agent's events (`call:ringing`, `queue:update`, signals, chat), and
closing one endpoint does not disturb the other — the call is only
re-queued / ended when the agent's LAST socket closes. Accepting on one
endpoint sends `call:accepted` to all of them, so the other stops ringing.
The app must NEVER open its in-call screen for a call accepted elsewhere:
a queue snapshot re-adopts an active call only if this app session accepted
it (its WebRTC session is the only live one); a call active on another
endpoint shows on the home screen with an End button instead.

### Snapshot re-ring (v1.1.5)
A socket drop loses the live `call:ringing` message (WS does not queue).
On every queue snapshot (`registered` / `queue:update`) the app rings for
any `ringing` call assigned to this agent, and stops a stale ringtone when
its ringing call disappears from the snapshot (accepted/ended elsewhere
while the socket was down). `_startRing` dedupes by call id, so repeated
snapshots never double-ring.

### Home screen scrolling (v1.1.7)
The whole home screen is ONE scrollable list (RefreshIndicator +
CustomScrollView, AlwaysScrollableScrollPhysics): header cards, tabs, and
the queue/history items are slivers, so on a short screen every card —
including the overlay card — is reachable by scrolling down. Before this,
the cards sat in a fixed Column with the queue list in an Expanded below,
so the lower cards were pushed below the fold with no way to scroll to
them (the floating-button toggle was unreachable). Pull-to-refresh on the
whole list refreshes the active tab (queue → refreshMe, history →
loadHistory).

### Floating overlay button (v1.1.5)
A small castle button (flutter_overlay_window 1.x) that stays on screen
over other apps even when the main app is closed, so an incoming call shows
instantly. Needs the system `SYSTEM_ALERT_WINDOW` ("Display over other
apps") permission — granted once from the home-screen toggle, never asked
automatically at login. The overlay runs in its own FlutterEngine
(`overlayMain` in main.dart), holds NO token and NO call logic: the main
app pushes state (`status` / `ringing` / `active` / `idle`) and the overlay
sends back taps (`open` / `accept` / `reject` / `end` + call id) as small
JSON messages over `shareData` / `overlayListener`. Accept/reject/end are
executed by the main isolate (REST + WebRTC there); the overlay only
displays. Overlay UI: idle 76×76 bubble (green dot = connected), ringing
320×216 card (name, phone, department, accept/reject), active 248×76 chip
(name + End). Home screen has a "الزر العائم" card with the toggle.

v1.1.6 overlay lessons (bubble visible but the call card never popped):
pushes used to also require `overlay.isShown`, a process-local flag that
can desync from the bubble's real state — pushes are now gated only on the
toggle + permission. The ringing state is re-pushed on EVERY queue
snapshot, because `_startRing` dedupes by call id and a single lost push
meant the card never appeared. The home card has a "جرّب الزرار العائم"
button that pushes a fake ringing call (id -1, never sent to the server;
any tap on it just clears it, auto-clears after 15 s) to prove the channel
end-to-end on the device.

### FCM push notifications (v1.2.0) — the closed-app fix
The overlay alone CANNOT deliver calls to a fully closed app (proven live
2026-11-28: call #40 with the app closed never reached anything while the
bubble stayed visible). The WebSocket and the ringing live in the main
isolate, which dies with the app; the overlay engine has no socket and no
call logic. FCM is the fix: a high-priority data message wakes the app
process even when fully killed.

- Firebase project: `tazkiri-514503` (the existing Tazkiri project — no new
  project). Android app `com.qalaa.agent` ("Qalaa Agent", app id
  `1:751220810772:android:ea7e04e79b83f5f4597301`, no SHA keys).
  `android/app/google-services.json` IS committed (client config, not a
  secret). The Admin SDK service-account JSON is NEVER committed: local
  copy `~/workspace/keystores/qalaa-fcm-service-account.json` (mode 600),
  server copy `/var/www/qalaa-call/firebase-service-account.json`
  (mode 600).
- Server: `users.fcm_token` column (migration on boot, same pattern as
  `telegram_chat_id`). `POST /api/agents/me/fcm-token` (requireAuth,
  body `{fcm_token}`; non-string → 400; `''` clears the token on logout;
  the token never appears in `publicUser` or any response). In `setRinging`,
  after the WS message, the server ALSO sends an FCM HTTP v1 data-only
  message to the agent's stored token (if any): `data =
  {type:'call:ringing', call_id, client_name, client_phone, department}`,
  Android priority HIGH, `collapse_key: 'call-<id>'`, ttl 86400s. Sent on
  every (re-)ring; the collapse key dedupes. The push is fire-and-forget
  wrapped in try/catch — a failed push NEVER breaks the WS ring.
- Server auth: hand-rolled RS256 JWT with `node:crypto` (no new npm
  dependencies): iss = service-account `client_email`, scope
  `firebase.messaging`, aud `oauth2.googleapis.com/token`, exp 1 h;
  POST to the token endpoint, access token cached until expiry; POST to
  `fcm.googleapis.com/v1/projects/<project_id>/messages:send` with
  `project_id` read from the JSON file at boot. Config load order: env
  `FCM_SERVICE_ACCOUNT_PATH`, then `<server-dir>/firebase-service-account.json`,
  then the keystores path. No file found → FCM disabled with a log warning,
  WS ring unaffected. Verified locally with a fake token: FCM answered
  400 `INVALID_ARGUMENT` ("not a valid FCM registration token") — auth +
  send proven end-to-end up to FCM; a real device token is accepted.
- App: `firebase_core` + `firebase_messaging` + `flutter_local_notifications`.
  `Firebase.initializeApp()` in `main()` before `runApp`;
  `FirebaseMessaging.onBackgroundMessage` registered there (top-level
  `@pragma('vm:entry-point')` handler in `lib/services/fcm_service.dart`).
  On login (and every start while logged in) the app POSTs its FCM token
  (`FcmService.register()`); `onTokenRefresh` re-registers. Logout clears
  the stored token (`registerFcmToken('')`).
- Foreground `onMessage` with `type == 'call:ringing'` routes into the
  SAME ring path (`AppState._handleFcmRing` → `_startRing`, deduped by
  call id, skipped while a call is active). Background/killed messages go
  through the top-level handler, which shows a full-screen-intent
  incoming-call notification (channel `qalaa_calls_fcm`, importance max,
  category call, `USE_FULL_SCREEN_INTENT` permission in the manifest).
  Notification id = call id, so a re-ring updates the same notification.
  Tap-to-open only in v1.2.0 — NO Accept/Reject actions on the notification;
  tapping opens the app, WS connects, and the snapshot re-ring shows the
  call screen. The handler is tolerant of missing fields and never throws.
- Known limits: (1) on Android 14+, the full-screen pop needs the system
  "full-screen notifications" grant; if it does not pop on first install,
  the notification still shows as a heads-up banner and the user can tap
  it (enable it in Settings → Apps → قلعة نت الموظف → Notifications).
  (2) Same device, two agents: logging in as agent B overwrites the token
  for B, but A's row keeps the stale token until A logs out (logout clears
  it) — a push could briefly reach the wrong agent's row on a shared
  device. (3) The app uses the classic FCM registration token
  (`getToken`, deprecated in firebase_messaging 17.x in favour of the FID
  `register()`/`onRegistered` APIs) deliberately: the server send is
  validated for registration tokens, while FID-as-`message.token` is
  unverified from here — migrate only once the FID path is proven.

### Server → app messages the app handles
| type | payload | app action |
|---|---|---|
| `call:ringing` | `{ "call": <callDTO> }` | **THE ring signal.** Sent directly to the ONE chosen agent only. Ring iff `call.agent_id == myId`. Show incoming-call screen with client name + phone. |
| `call:new` | `{ "call": <callDTO> }` | A call entered the queue / was re-queued. Refresh queue. ALSO a fallback ring: if `call.status == "ringing"` AND `call.agent_id == myId`, ring (same as `call:ringing`). Never ring on `call:new` otherwise — it also fires for waiting calls and for calls ringing at OTHER agents. |
| `call:accepted` | `{ "call": <callDTO> }` | Stop ringing for that call id. Refresh queue/history. |
| `call:ended` / `call:missed` / `call:rejected` | `{ "call": <callDTO> }` | Stop ringing for that call id. If it is the active call, end the call screen. Refresh history. |
| `call:transferred` | `{ "call": <callDTO> }` | Refresh queue (a transferred call re-rings its target via `call:ringing`). |
| `queue:update` | `{ "waiting": […], "ringing": […], "active": […], "missed": […] }` | Replace the Home queue lists. Already department-filtered for this agent. |
| `signal` | `{ "callId": N, "from": "client", "data": { "offer": {…} } | { "answer": {…} } | { "candidate": {…} } }` | WebRTC signaling from the client. See below. |
| `call:rated` | `{ "call": <callDTO> }` | Refresh history (rating arrived). |
| `call:long` | `{ "call": <callDTO> }` | Long-call badge on the active call (≥ owner-set minutes, default 15). v1: show a small "مكالمة طويلة" badge. |
| `error` | `{ "error": "…" }` | Show/log; if after register, treat as auth failure → back to login. |
| `pong` | — | Reply to the app's `ping`. |

### App → server messages the app sends
| message | when |
|---|---|
| `{ "type": "register", "role": "agent", "token": … }` | on every (re)connect |
| `{ "type": "ping" }` | every 25 s keepalive (server answers `pong`) |
| `{ "type": "signal", "callId": N, "to": "client", "data": { "answer": {…} } }` | WebRTC answer (see below) |
| `{ "type": "signal", "callId": N, "to": "client", "data": { "candidate": {…} } }` | each local ICE candidate |

### WebRTC audio (same protocol as the web admin, `admin.js`)
- ICE servers: `[{ "urls": "stun:stun.l.google.com:19302" }, { "urls": "stun:stun1.l.google.com:19302" }]` — STUN only, NO TURN.
- The CLIENT creates the offer. The AGENT is the answerer: on accept, the app
  gets mic permission, creates `RTCPeerConnection`, adds the mic track, and
  waits for `{type:"signal", data:{offer}}` → `setRemoteDescription(offer)` →
  `createAnswer()` → `setLocalDescription(answer)` → send the answer over WS.
- ICE candidates flow both ways through the same `signal` message.
- Remote audio plays through the phone earpiece/speaker (voice-call audio).
- On accept the app MUST acquire the mic BEFORE POST /accept (web admin order:
  getUserMedia → POST accept → create peer). If mic is denied, do not accept.
- Call flow note: the client sends its offer only after it receives
  `call:accepted`, so the answer is created after the POST returns.

## Ringing semantics — READ THIS (resolved from server.js, not guessed)

How the server picks who rings (`tryAssignNext` + `setRinging`, server.js):
1. A call is offered to the FIRST free agent serving its department, in user-id
   order: WS connected (`agentSockets`) + not busy (`agentBusy`) + status
   `available` + inside shift (if the owner defined shifts; no shifts = always
   in shift) + serves the department.
2. That agent — and only that agent — receives `{type:"call:ringing"}`.
   Every agent serving the department also gets a `call:new` broadcast.
3. Ring timeout is 45 s (`RING_TIMEOUT_MS`). If nobody accepts, the call goes
   back to `waiting` and is offered again to the next free agent — ringing
   repeats indefinitely until the client ends it, closes the page, or an agent
   rejects. So the app MUST stop its ring UI when the call stops being
   `ringing` for me (any of `call:accepted` / `call:ended` / `call:rejected` /
   `call:new` with another `agent_id` / `queue:update` without it).
4. If the agent's WS disconnects while ringing, the server returns the call to
   the queue. If it disconnects mid-call (`active`), the server ENDS the call.
   → the WebSocket must stay alive for the whole shift: Android foreground
   service + auto-reconnect (3 s delay, like the web admin).

### "Active department" picker — what it can and cannot do
- The server has NO per-session department filter. Routing uses ONLY
  `users.department` (owner-assigned: `tech`, `billing`, or `both`).
- If the agent's assigned department is a single one (`tech` or `billing`),
  the server only ever rings them for that department. The picker shows that
  one department (no choice to make).
- If the assigned department is `both`, the server rings the agent for BOTH
  departments. The in-app picker CANNOT stop the other department from
  ringing — there is no endpoint for it (see the 403 above). In the app the
  picker therefore only chooses which department's WAITING QUEUE is shown on
  Home. A call from the other department that the server directs to this agent
  MUST still ring, and the incoming screen shows its department clearly.
- The app must never "silently ignore" a directed ring: ignoring it lets the
  45 s timer expire, delays the customer, and (on reject) creates a ticket.

## Out of scope for v1 (documented, not built)
- FCM push / ringing when the app is fully killed: SHIPPED in v1.2.0 (see
  the FCM section above). Before that: NO Firebase project, NO FCM
  credentials — the app rang only while running or backgrounded.
- Video diagnosis (client camera → agent): web-only in v1, not implemented.
- Consults / three-way calls, tickets, voicemails, callbacks, appointments,
  chat with the client, transfer, quality review, performance stats: NOT in v1.
- Changing departments, creating agents, owner screens: NOT in v1 (owner-only,
  stays in the web admin).

## Contract check (against the live server code, 2026-11-27)
- Mismatches found before building: 1 — the task assumed an agent-side
  "active department" could filter ringing; the code proves routing uses only
  `users.department`. Resolved by documenting the picker as display-only for
  `both` agents (see above) instead of building a fake filter.
- Mismatches found during testing: 1 — ending a call starts the server's
  post-call auto-break (`postCallBreakMinutes`, default 2): the agent's
  status becomes `break` with `break_until` set, so no new calls arrive
  until it expires OR the agent PATCHes `available` (which clears it).
  The app now refreshes `/api/agents/me` after every call end so the UI
  shows the break, and the agent can return early by tapping «متاح».
  (Found by the contract test: the second call creation returned 403
  `noAgent` while the agent was still in auto-break.)

## Notification permission (v1.2.1) — the 1.2.0 closed-app failure

- Live evidence (2026-11-29 ~00:29): 1.2.0 installed (FCM token registered
  for agent 6), server sent the FCM ring push for call #42 with NO error
  logged, and the app rejected the call 34 s later — but only after the
  user opened the app himself. The push reached the phone; the notification
  never appeared.
- Root cause: Android 13+ silently drops a notification when the
  POST_NOTIFICATIONS permission is off. 1.2.0 asked for it ONCE, on the
  home screen's first appearance (`permission_handler`, `_askNotifOnce`),
  and showed NOTHING anywhere when it was off — so the failure was
  invisible. (Battery optimisation, still unconfirmed for this device, is
  the other live suspect; it cannot be checked from the server.)
- Fix: `AppState.notificationsEnabled` (default true until checked) is set
  from `Permission.notification.status` by the home screen on first
  appearance and on every app resume; while false, a red warning card
  («🔔 الإشعارات متوقفة») shows above the overlay card with a button that
  opens the app's system settings page. `FcmService.areNotificationsEnabled`
  (flutter_local_notifications) is the cross-check used by tests.
- Also in 1.2.1: the update card now shows `updateError` even when an
  update is available (it used to hide behind the hasUpdate branch, so a
  failed download looked like a dead button), and `UpdateService` resolves
  a relative `apkUrl` against `baseUrl` (the server's version.json once
  carried "/static/agent-app.apk", which has no host — fixed server-side
  to the absolute URL on 2026-11-29, but the app no longer depends on it).
- **1.2.1 shipping incident (2026-11-29 ~01:03):** the push script crashed
  on `home_screen.dart` (900 s timeout on an unanswered approval, unhandled
  `TimeoutExpired`) after only 5 of 9 files landed — so CI run #103 built
  a PARTIAL 1.2.1 (new `call_service`/`fcm_service`/`update_service`, but
  the OLD home screen: no warning card, old update-error branch, footer
  still "1.2.0"). It was delivered before the gap was spotted. Fix: the
  same code re-shipped as **1.2.2+12** with the full file set; the push
  script now catches timeouts and retries instead of dying.

## Incoming-call UI via CallKit (v1.2.3) — full screen + ringtone

- Live evidence (2026-11-29 ~01:17): the 1.2.2 closed-app test PARTIALLY
  worked — the FCM push arrived with the app fully closed («📞 مكالمة
  واردة — uccucigi — 998668696 • دعم فني») and notifications permission is
  on. The user's verdict: «بيظهر كا اشعار بس ان يملاء الشاشة لا والمفروض
  يكون برنين» — it shows only as a banner, does not take over the
  screen, and there is no ringtone.
- Root cause (verified in the plugin's native source, not the README):
  the v1.2.0 background handler posted a flutter_local_notifications
  notification with fullScreenIntent:true. Android fires a full-screen
  intent only when the screen is off/locked; while the phone is in use it
  is a heads-up banner. And the notification carried no sound, so nothing
  rang. flutter_local_notifications 20.1.0 has no CallStyle support.
- Fix: `flutter_callkit_incoming` 3.1.6 (latest stable, published
  2026-09-22). `CallKitService.showIncomingCall` (called from the FCM
  background handler) shows the incoming call TWICE with the same call
  id — this is deliberate, because neither native path alone gives
  full-screen + ringing:
  1. notification path (`isFullScreen: false`): posts the call
     notification AND starts the looping native ringtone + vibration
     (the plugin's sound player runs ONLY from `showIncomingNotification`),
     registers the call, and sends ACTION_CALL_INCOMING to Flutter;
  2. full-screen path (`isFullScreen: true`): launches
     `CallkitIncomingActivity` directly, so the call takes over the
     screen even while the phone is in use. Same id, so the notification
     is not duplicated and the activity is not stacked.
  The direct launch is subject to Android 10+ background-activity-start
  limits; the app holds SYSTEM_ALERT_WINDOW (granted, for the overlay),
  which is a BAL exemption — provable only on the real phone (see limits).
- Ringtone: the app's own `assets/ringtone.wav`, shipped as the raw
  resource `ringtone_default` (`android/app/src/main/res/raw/` as
  `ringtone_default.mp3` — 48 kbps mono re-encode of the same 8 s sound;
  the wav's 470 KB base64 exceeded the GitHub CLI's single-argument
  limit, so only the mp3 is committed, as `.b64` like the icons,
  restored by `tool/restore_binaries.sh`).
  The plugin plays a raw resource by that name and falls back to the
  system default ringtone if it is missing — so foreground (audioplayers)
  and background (CallKit) ringing are the same sound.
  `duration` is 600000 ms (10 min): the server rings indefinitely, and
  the app re-shows the UI on `actionCallTimeout` while the call still
  rings. No missed-call notification (`missedCallNotification:
  showNotification: false`) — a timeout is not a missed call here.
  A re-push for a call shown within 9 minutes is a no-op (the server
  re-pushes FCM ~every 45 s while a call rings; without this the
  full-screen activity would restart every 45 s).
- Fallback: if CallKit fails to show, the background handler falls back
  to the v1.2.0 plain notification (`FcmService.showCallNotification`).
  The handler never crashes the isolate.
- Event mapping (AppState, `FlutterCallkitIncoming.onEvent`, subscribed
  once in `_afterLogin`):
  - `actionCallIncoming` → stop the LOCAL ringtone/vibration only
    (`_stopLocalRingAudio`); incomingCall stays set so the in-app screen
    is still the fallback.
  - `actionCallAccept` → `acceptCall(id)` (mic, then POST
    `/api/calls/:id/accept`) via `_acceptFromCallkit`. If the app was
    killed, the call is not in state yet: the id is stashed in
    `_pendingCallkitAccept` and the first snapshot showing it ringing
    consumes it (`_applySnapshot`). A failed accept dismisses the
    CallKit UI instead of leaving it up.
  - `actionCallDecline` → `rejectCall(id)` (or dismiss a stale UI).
  - `actionCallEnded` → `endActiveCall()` for the active call,
    `stopRinging()` for the incoming call. Echoes of our own
    dismissals are ignored via `_callkitDismissedByUs` — the plugin
    broadcasts ACTION_CALL_ENDED/ACTION_CALL_DECLINE back when WE call
    `endCall`/`endAllCalls`, and acting on the echo would end the
    just-accepted call.
  - `actionCallTimeout` → re-show the UI while the call still rings.
  - Killed-app accept recovery: after login, `_recoverCallkitAccept`
    reads `activeCalls()` — the plugin stores accepted calls
    (`isAccepted`) in its own SharedPreferences; ended/declined/timed-out
    calls are removed from that store, so no stale accept replays.
- No double ring: `_startRing` skips the local audioplayers ringtone +
  vibration when the CallKit UI was shown for the call recently
  (`CallKitService.wasShownRecently`, a SharedPreferences flag written
  by the background isolate). Foreground WS ringing is unchanged.
- `stopRinging()` and `_finishActiveCall()` also dismiss the CallKit UI
  for their call (guarded); `logout()` clears the pending accept and
  ends all CallKit calls.
- Android changes: MainActivity `launchMode` singleTop → singleInstance
  (plugin README); ProGuard `-keep class
  com.hiennv.flutter_callkit_incoming.** { *; }`; USE_FULL_SCREEN_INTENT
  was already declared. `requestFullIntentPermission()` runs once after
  login — it only opens settings when the permission is off (Android 14+).
- NOT used: Telecom / the system call UI (needs MANAGE_OWN_CALLS,
  not declared) and `setCallConnected` (the native accept flow already
  transitions the ongoing notification). Both are possible future steps,
  not v1.2.3.
- Known limits (only provable on the user's phone): the direct
  full-screen launch under Android's background-activity-start rules;
  the ringtone actually sounding from the raw resource; the accept
  tap waking the app into the call screen end-to-end. The sandbox
  cannot build or run the APK, and CI cannot test the native UI.

## Killed-app decline + client-data card (v1.2.4)

- Root cause (verified in flutter_callkit_incoming 3.1.6 native source,
  not guessed): declining from the CallKit UI while the app is fully
  killed NEVER reaches the server. The decline PendingIntent is an
  EXPLICIT broadcast to the plugin's own CallkitIncomingBroadcastReceiver;
  on decline it calls `driveTelecomConnection` -> `CallkitConnection.
  markDeclined` -> `finishWithCause(REJECTED)`, then `sendEventFlutter(
  DECLINE)` — which goes nowhere because no Flutter engine is running —
  and `removeCall` deletes the call from the plugin store. The server
  keeps the call 'ringing' indefinitely and the client keeps waiting.
  The open-app reject path already worked (rejectCall -> POST
  /api/calls/:id/reject -> server broadcasts call:rejected + sendToClient).
- Why the plugin's own recovery cannot help here:
  - `CallkitConnection.triggerDeclineRecovery` (persist a nonce, then
    start MainActivity while the call is still RINGING, relying on the
    Android 14+ BAL PHONE_CALL exemption) is dead code: it is only
    called from `markDeclined`, and `markDeclined` is NEVER reached in
    this app because there is no Telecom connection — MANAGE_OWN_CALLS
    is not granted, so `driveTelecomConnection` returns early when
    `CallkitConnection.find(parsed.id)` is null. Patching markDeclined
    alone would do nothing.
  - The plugin's background-Dart route (`onBackgroundMessage` +
    `CallkitBackgroundExecutor`) is effectively dead in 3.1.6:
    `CallkitBackgroundExecutor.start` creates a bare FlutterEngine
    with NO plugin registration (no GeneratedPluginRegistrant call
    anywhere in the plugin), so the dispatcher's `getBackgroundHandler`
    invoke would throw MissingPluginException and the user handler
    never runs.
- Chosen route: the plugin is VENDORED (plugins/flutter_callkit_incoming,
  path dependency; see its VENDORED.md) and the DECLINE branch of
  CallkitIncomingBroadcastReceiver — the single choke point for BOTH
  decline surfaces (notification button AND full-screen activity; the
  activity's onDeclineClick sends a DECLINE broadcast to the receiver)
  — now calls the new `QalaaDeclineReporter` first (see that file's doc
  comment for the full reasoning):
  1. Write a decline nonce to SharedPreferences
     (`FlutterSharedPreferences`, keys
     `flutter.qalaa_pending_decline_nonce` / `..._at` — the same file
     the Dart shared_preferences plugin reads, so both the FCM
     background isolate and the main isolate can consume it without a
     MethodChannel, which cannot serve the background isolate).
  2. POST `POST /api/calls/:id/reject` on a background thread while
     holding the receiver alive with `goAsync()` (4 s connect + 4 s
     read timeouts, inside the ~10 s goAsync window). The auth token is
     read through flutter_secure_storage 9.2.4's own `read("qalaa_token")`
     via reflection — deliberate: the app stores the token with v9's
     default options, where `encryptedSharedPreferences` is OFF, so the
     token is a Base64 AES blob decrypted by the plugin's own storage
     cipher; calling its `read()` reuses the exact decryption instead of
     reimplementing (and drifting from) its crypto. Coupling: if the app
     upgrades flutter_secure_storage to v10, re-verify the lookup — a
     failure here is SAFE (null token -> nonce stays -> Dart fallbacks).
  3. Terminal HTTP codes clear the nonce: 2xx, 404/409 (call already
     gone), 403 (the call was re-assigned to another agent — the
     decline must not kill their ring). Anything else keeps it.
- Dart fallbacks (the nonce is the fallback record):
  - FCM background handler (`fcm_service.dart`, `drainPendingDecline`):
    drains the nonce FIRST on any ring push. If the push is the
    re-ring of the declined call (same id — the server re-pushes
    roughly every 45 s), it POSTs the reject and does NOT re-show the
    CallKit UI. A nonce for a different call is also drained
    opportunistically. Latency is bounded by the server's ~45 s
    re-push. The POST uses flutter_secure_storage in the FCM isolate
    (registered there, same as flutter_local_notifications in v1.2.0).
  - App-start reconcile (`call_service.dart`, `_reconcilePendingDecline`,
    once per login on the first snapshot with a ringing list): POSTs
    the reject for the nonce's call when the server still shows it
    ringing for me AND the plugin no longer holds it (see
    `DeclineNonce.shouldReconcile` — unit-tested). The nonce is the
    POSITIVE evidence of a decline: a call the server shows ringing
    but the plugin does not hold is NOT, on its own, a decline — a
    foreground WS ring never enters the plugin store, and a snapshot
    can arrive before the FCM re-push re-adds the call. Rejecting on
    that signal alone would kill calls the agent never declined.
  - When the app is ALIVE, the DECLINE event also POSTs the reject
    from the main isolate (second chance if the native POST failed),
    and `rejectCall` treats 409 as success (the native POST and the
    Dart POST can both land; the second gets 409) instead of flashing
    an error. Echoes of our own dismissals are ignored via
    `_callkitDismissedByUs` (the DECLINE branch now also checks it).
- Client-data card:
  - `CallDto` now parses the full `customer` object from callDTO
    (server customerDTO: name, package, balance, ip, broadcast_device,
    status, statement, server_name, username; the call-level `vip`
    already reflects the customer VIP). `hasCustomer` is true when any
    customer field is present.
  - In-app IncomingCallScreen: a compact card under the inquiry box —
    registered name, balance (formatMoney), package, server, status,
    statement; "—" for missing values; hidden entirely when there is
    no customer record. The screen is now scroll-safe
    (SingleChildScrollView + ConstrainedBox + IntrinsicHeight) so the
    card + a long inquiry cannot overflow a short screen.
  - CallKit full-screen: the vendored activity shows the inquiry as a
    subtitle (`tvSubtitle` under tvNameCaller, GONE when empty), fed by
    `extra['inquiry']` (`CallKitService.buildParams`/`showIncomingCall`
    gain an optional `inquiry` param; the timeout re-show passes it
    too). The server must include `inquiry` in the FCM data payload —
    ONE-LINE change in `sendFcmRing` (`inquiry: call.inquiry || ''`) —
    NOT yet deployed; until then the subtitle simply stays hidden.
    The phone-number field was NOT repurposed for the inquiry.
- Vendoring notes: the plugin's 28 PNG drawables are committed as
  `.b64` text (restored by tool/restore_binaries.sh in CI, like the
  ringtone) and kept as PNGs locally. The vendored pubspec stays at
  3.1.6. If the plugin or flutter_secure_storage is upgraded, re-apply
  and re-verify the patches (see plugins/flutter_callkit_incoming/
  VENDORED.md).
- What still needs a real-device test (cannot be proven in the sandbox
  or CI): the killed-app decline end-to-end (decline from the CallKit
  UI with the app fully closed -> the client must see the rejection
  within seconds, not after ~45 s); the CallKit subtitle rendering
  with a real inquiry (needs the server one-liner deployed first);
  the native token read on the user's HONOR (reflection into
  flutter_secure_storage 9.2.4); the FCM re-push drain when the native
  POST fails (airplane-mode test).

## Fixed bottom bars for the call screens (v1.2.5)

- Root cause (user's 2026-11-29 screenshot): on the in-app
  IncomingCallScreen the green Accept and red Reject buttons were cut
  off at the bottom edge — only their top halves visible, the قبول/رفض
  labels half-cut, scrolling needed to reach them. The v1.2.4
  scroll-with-Spacer layout (`SingleChildScrollView` +
  `ConstrainedBox(minHeight)` + `IntrinsicHeight` + `Spacer`) was
  supposed to pin the buttons to the bottom, but the tall content
  (header + 120px avatar + name + phone + badge + customer card)
  still pushed them below the fold on the HONOR 400 Pro. The
  customer card itself rendered correctly — layout only, card
  content untouched.
- Fix (lib/screens/call_screens.dart): both call screens now use a
  `Column` with an `Expanded` + `SingleChildScrollView` content area
  and a FIXED bottom bar outside the scroll view. Only the content
  scrolls; the buttons are always fully visible on first paint at
  any screen height. IncomingCallScreen: Accept/Reject row + hint in
  the fixed bar. CallScreen had the same latent bug (fixed Column +
  Spacer overflows and cuts the End button whenever a long inquiry
  is present) — fixed the same way: mute/speaker toggles + End
  button + recording note in the fixed bar. Tightening: avatar
  120 -> 96, header/top gaps reduced; card content unchanged.
- Regression test: test/incoming_call_screen_test.dart pumps both
  screens on a 360x640 surface with a long inquiry + full customer
  card and asserts the buttons are fully inside the viewport,
  hittable without scrolling, and NOT inside any Scrollable.
  (No pumpAndSettle: the pulsing avatar animation repeats forever.)
- What still needs a real-device test (cannot be proven in the
  sandbox or CI): button visibility on the user's HONOR screen with
  a real incoming call (the screenshot is the ground truth).

## WebRTC audio survives a WS drop (v1.2.6)

- Root cause (user's 2026-11-29 report + live logs): accepting a call
  from the app gave NO audio either way. The mic is fine (prepare
  succeeded — call #50 accept POST went through 04:14:10 UTC). The
  cause: WebRTC signaling is ONE-SHOT over the WebSocket with no queue
  and no retry on any side — the client (public/call.js startPeer)
  sends the offer ONCE when the call becomes 'active' (guarded by
  `if (pc) return`, never re-sent); the server's sendToAgent silently
  returns if the agent has no socket and silently skips non-OPEN
  sockets — no log, no error to the sender; the app's _sendWs drops
  silently when _channel is null. The app's WS is proven unstable
  (drops/reconnects every ~30-60s), and Nginx shows the app socket
  reconnecting twice right after call #50 (04:14:24 and 04:14:34) —
  the offer most likely died in a socket drop during the call, so the
  peer connection never formed and no media flowed either way. The
  user ended the silent call after 13 seconds.
- Client (public/call.js): the created offer is kept (lastOffer) and
  re-sent every 5 s while the call is active and pc.remoteDescription
  is still null (same offer; no second peer connection); gathered ICE
  candidates are kept (sentCandidates) and re-sent with each retry.
  A `{needOffer:true}` signal from the agent re-sends the offer
  immediately (or creates it if the peer was never started). Once an
  answer arrives (remoteDescription set) the retry stops; a repeated
  answer is never applied twice. The timer is cleared whenever the
  peer closes (closePeer / closePeerKeepPoll).
- App (lib/webrtc_service.dart + lib/call_service.dart): the last
  answer and every local candidate sent are kept; after accept, if no
  remote description has arrived within ~5 s the app sends
  `{type:'signal', to:'client', data:{needOffer:true}}`, retrying up
  to 4 times while the call is active and unanswered
  (AppState.needsOffer). On WS reconnect during an active call
  ('registered' → activeCall accepted here), the app re-sends the
  answer + candidates (WebRtcService.resendAnswer). ICE connection
  state is reported: WebRtcService.onIceConnectionState feeds
  AppState.iceStateText (iceConnectionStateLabel: 'جارٍ الاتصال…' /
  'متصل' / 'انقطع الاتصال — جارٍ إعادة المحاولة…' / 'تعذّر الاتصال')
  shown under the timer on CallScreen, plus a `[webrtc] ice: …`
  debugPrint line — so the next failure is visible instead of silent
  dead air. CallKit/overlay paths untouched.
- Server (server.js): the latest client offer per active call is held
  in an in-memory map (pendingOffers, callId → {offer, at}; pruned
  after 10 min, dropped when the call leaves 'active'). On agent
  re-register the held offer is flushed to the agent (flushPendingOffers).
  Dropped signals are now logged: `[signal] offer held for agent …`
  (offer stored for re-register), `[signal] dropped: agent … has no
  socket, call …` (candidate/answer with no socket),
  `[signal] dropped: client has no socket, call …`. WS ring path and
  accept/reject/end handlers untouched. No DB migration.
- Tests: test/webrtc_retry_test.dart (fake peer connection + media
  stream via the service's injectable factories: offer → one answer
  stored, resendAnswer re-sends answer + candidates, ICE state
  forwarded, dispose clears; iceConnectionStateLabel for every state;
  AppState.needsOffer guard; CallScreen shows the ICE label) and
  tests/v126-signal-retry-test.js (against a local server: offer sent
  with no agent socket is held, then flushed on re-register, and
  flushed again on a second re-register — the offer is kept, not
  consumed).
- What still needs a real-device test (cannot be proven in the sandbox
  or CI): real two-way audio on the user's HONOR with the app, after a
  WS drop during the call; and the ICE label actually changing to
  'متصل' on a live call.
