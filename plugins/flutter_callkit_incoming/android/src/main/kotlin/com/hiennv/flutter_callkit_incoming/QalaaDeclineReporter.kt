package com.hiennv.flutter_callkit_incoming

import android.content.BroadcastReceiver
import android.content.Context
import android.util.Log
import java.net.HttpURLConnection
import java.net.URL

/**
 * Qalaa Net fork (v1.2.4): reports a CallKit decline to the Qalaa server.
 *
 * Why this exists: when the app is fully killed, declining from the
 * CallKit UI (notification button or full-screen activity) goes through
 * [CallkitIncomingBroadcastReceiver]'s DECLINE branch, which only clears
 * the local UI and sends a Flutter event that has nowhere to go — no
 * engine is running, so the event is dropped and the server keeps the
 * call 'ringing' forever while the client waits. The plugin's own
 * recovery (`CallkitConnection.triggerDeclineRecovery`) is dead code here:
 * it is only called from `markDeclined`, and `markDeclined` is never
 * reached in this app because there is no Telecom connection
 * (MANAGE_OWN_CALLS is not granted, so `driveTelecomConnection`
 * returns early). The plugin's background-Dart route
 * (`onBackgroundMessage` + `CallkitBackgroundExecutor`) cannot help
 * either: the background engine is created bare, with no plugin
 * registration, so the dispatcher's `getBackgroundHandler` call throws
 * MissingPluginException and the user callback never runs.
 *
 * So the decline is reported from right here, in the receiver, which
 * runs even when the app is killed (manifest-registered receiver):
 *
 * 1. Persist a decline nonce FIRST (SharedPreferences file
 *    `FlutterSharedPreferences`, keys `flutter.qalaa_pending_decline_*` —
 *    the same file the Dart `shared_preferences` plugin reads, so the
 *    FCM background handler and the main isolate can both consume it
 *    without a MethodChannel; the background isolate has no Activity).
 *    The nonce is the fallback record: if the POST below fails, the
 *    Dart side reconciles it (FCM re-push within ~45 s, or next app
 *    start).
 * 2. POST `POST /api/calls/:id/reject` on a background thread, holding
 *    the receiver alive with `goAsync()` (network on the receiver's
 *    thread would throw NetworkOnMainThreadException, and the process
 *    may die once `onReceive` returns).
 *
 * The auth token is read through flutter_secure_storage 9.2.4's own
 * `read("qalaa_token")` via reflection. That is deliberate: the app
 * stores the token with v9's default options, where
 * `encryptedSharedPreferences` is OFF — the token is a Base64 AES blob
 * in plain SharedPreferences, decrypted by the plugin's own storage
 * cipher. Reimplementing that decryption here would duplicate (and
 * drift from) the plugin's crypto; calling its `read()` reuses the
 * exact decryption and tracks the format automatically within v9.
 * Coupling (documented, not hidden): if the app upgrades
 * flutter_secure_storage to v10 (new storage layer), this lookup must
 * be re-verified — and a failure here is SAFE: the call returns null,
 * the nonce stays, and the Dart fallbacks (FCM re-push, app-start
 * reconcile) still report the decline.
 *
 * Terminal HTTP codes (nonce cleared): 2xx = rejected; 404/409 = the
 * call is already gone; 403 = the call was re-assigned to another agent
 * after the decline — our decline must not kill their ring. Any other
 * outcome (no token, IO error, 5xx) keeps the nonce for the fallbacks.
 */
object QalaaDeclineReporter {
    private const val TAG = "QalaaDecline"

    private const val BASE_URL = "https://qalaa.ap-vpn.com"

    // Nonce store: the Dart shared_preferences file, so both the FCM
    // background isolate and the main isolate can read it. Keys carry
    // the "flutter." prefix the shared_preferences plugin applies.
    private const val PREFS_FILE = "FlutterSharedPreferences"
    private const val NONCE_KEY = "flutter.qalaa_pending_decline_nonce"
    private const val NONCE_AT_KEY = "flutter.qalaa_pending_decline_at"

    private const val TOKEN_KEY = "qalaa_token"

    // The receiver's goAsync window is ~10 s on modern Android; keep
    // the POST well inside it (the server normally answers in <500 ms).
    private const val CONNECT_TIMEOUT_MS = 4000
    private const val READ_TIMEOUT_MS = 4000

    /**
     * Called from the DECLINE branch of [CallkitIncomingBroadcastReceiver].
     * Never throws; always finishes [pendingResult].
     */
    fun reportDecline(
        context: Context,
        data: android.os.Bundle,
        pendingResult: BroadcastReceiver.PendingResult?,
    ) {
        val callId = try {
            Data.fromBundle(data).id
        } catch (e: Exception) {
            Log.w(TAG, "cannot parse declined call: ${e.message}")
            null
        }
        if (callId.isNullOrEmpty()) {
            try {
                pendingResult?.finish()
            } catch (_: Exception) {
            }
            return
        }
        val appContext = context.applicationContext
        writeNonce(appContext, callId)
        Thread {
            try {
                if (postReject(appContext, callId)) {
                    clearNonce(appContext, callId)
                }
            } catch (e: Exception) {
                Log.w(TAG, "decline report failed for $callId: ${e.message}")
            } finally {
                try {
                    pendingResult?.finish()
                } catch (_: Exception) {
                }
            }
        }.start()
    }

    private fun writeNonce(context: Context, callId: String) {
        try {
            context
                .getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
                .edit()
                .putString(NONCE_KEY, callId)
                .putLong(NONCE_AT_KEY, System.currentTimeMillis())
                .apply()
        } catch (e: Exception) {
            Log.w(TAG, "cannot write decline nonce: ${e.message}")
        }
    }

    /** Clears the nonce only when it still belongs to [callId]. */
    fun clearNonce(context: Context, callId: String) {
        try {
            val prefs = context.getSharedPreferences(PREFS_FILE, Context.MODE_PRIVATE)
            if (prefs.getString(NONCE_KEY, null) != callId) return
            prefs.edit().remove(NONCE_KEY).remove(NONCE_AT_KEY).apply()
        } catch (e: Exception) {
            Log.w(TAG, "cannot clear decline nonce: ${e.message}")
        }
    }

    /**
     * POSTs the reject. Returns true when the outcome is terminal
     * (nonce may be cleared) and false when it must be retried by the
     * Dart fallbacks (no token, IO error, 5xx).
     */
    private fun postReject(context: Context, callId: String): Boolean {
        val token = readToken(context) ?: return false
        var conn: HttpURLConnection? = null
        try {
            conn = URL("$BASE_URL/api/calls/$callId/reject").openConnection()
                as HttpURLConnection
            conn.requestMethod = "POST"
            conn.connectTimeout = CONNECT_TIMEOUT_MS
            conn.readTimeout = READ_TIMEOUT_MS
            conn.setRequestProperty("Authorization", "Bearer $token")
            conn.setRequestProperty("Content-Type", "application/json")
            val code = conn.responseCode
            Log.d(TAG, "reject $callId -> HTTP $code")
            return code in 200..299 || code == 404 || code == 409 || code == 403
        } catch (e: Exception) {
            Log.w(TAG, "reject POST failed for $callId: ${e.message}")
            return false
        } finally {
            try {
                conn?.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Reads the agent session token through flutter_secure_storage
     * 9.2.4's own `read()` — see the class doc for why reflection is
     * used instead of reimplementing the plugin's storage cipher.
     * Returns null on any failure (caller keeps the nonce).
     */
    private fun readToken(context: Context): String? {
        return try {
            val clazz = Class.forName(
                "com.it_nomads.fluttersecurestorage.FlutterSecureStorage",
            )
            val ctor = clazz.getDeclaredConstructor(
                Context::class.java,
                Map::class.java,
            )
            ctor.isAccessible = true
            val store = ctor.newInstance(
                context.applicationContext,
                emptyMap<String, Any>(),
            )
            val read = clazz.getMethod("read", String::class.java)
            (read.invoke(store, TOKEN_KEY) as? String)
                ?.takeIf { it.isNotEmpty() }
        } catch (e: Exception) {
            Log.w(TAG, "cannot read auth token: ${e.message}")
            null
        }
    }
}
