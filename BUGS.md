# BUGS.md — Turns Calling (audit trail)

> **Status as of v1.3.1 (versionCode 20).** This file started as the Phase 0 audit of v1.1.4/1.2.2.
> Line numbers below refer to that snapshot; several items have since been fixed. Check this block
> first, then find the detail section for the original analysis.
>
> **Fixed:** H2 cleartext config (1.2.6), H6 FD leak + H7 mid-call transport teardown (1.2.6),
> T1 stale package assertion + T2 single-`receive()` SIP test (1.2.3), and — in **1.2.8** — the
> update checksum trust (C1), all four API-level breaks A1–A4, the Bluetooth `SecurityException`,
> the `MANAGE_OWN_CALLS` contract, `POST_NOTIFICATIONS` enforcement, the unconditional full-screen
> intent (H11), and the Base64 API-26 fallback (A7). Lint errors went from 20 to 0.
>
> **Fixed in 1.3.1:** **C3** — `SipForegroundService` now implements `onTimeout(startId, fgsType)`,
> re-promotes to `phoneCall|microphone` while a call is live, stops cleanly otherwise, and the idle
> registration shell declares `specialUse` (declared subtype) on Android 14+ instead of the
> time-capped `dataSync`; `startForeground` degrades instead of throwing, and
> `ForegroundServiceStartNotAllowedException` is handled with a notification fallback.
> Also fixed in 1.3.1 (reported bugs, not previously in this file): auto-record only ever ran in the
> ViewModel for SIP calls, `RtpAudioEngine` wrote the WAV header only on stop (unplayable file after a
> crash), `cleanupCallState()` discarded an in-flight recording on BYE, and `toggleCallRecording()`
> did unguarded file I/O on the UI thread.
>
> **Still open, each blocked on a product decision:** C2 destructive migration / missing
> `MIGRATION_1_2`, C4 constant backup passphrase (and the H-series items that need user-facing
> policy, e.g. H3 caller-ID host matching).
>
> Everything below is preserved unedited as the original analysis. Do not treat its line numbers as
> current.

## Original audit — Turns Calling v1.1.4 (com.turns.calling.v2, versionCode 8)

**Phase 0 audit deliverable.** No production code was modified to produce this file.

- **Audited tree:** `/home/accio/work/turns-calling-dec-7-2026-3-13-45-pm`
- **Stack confirmed:** Kotlin 2.4.21, AGP 9.1.1, Compose BOM 2024.09, Room 2.x (DB version 3), WorkManager, DataStore, Firebase Messaging, OkHttp, custom SIP/RTP engine.
- **minSdk 24 / targetSdk 36** (raised from 26 by a previous change set).
- **Method:** full static read of `core/` (sip, telecom, network, database, work, repository, security, preferences, push, util), `feature/` screens, `MainActivity`, `TurnsViewModel`, `TurnsApplication`, manifest; two parallel read-only sub-audits (SIP/Telecom, data/UI); Gradle gates (lint, unit tests) started — see **Gates** below.

**Verification legend**
- **[V]** — I read the exact cited lines myself before writing this entry.
- **[A]** — Reported by the delegated sub-audit; line references cited, but not independently re-read. Will be re-verified before the fix lands (no fix will be written against an unverified claim).

---

## Critical

### C1 — Self-update accepts an APK with no checksum, and installs it regardless [V]
`core/network/AppUpdateManager.kt:196-199` (`checksumMatched = manifest.sha256.isBlank() || ...`), `:118-131` (`probeDirectApkEndpoint` fabricates `versionCode + 1` with `sha256 = ""`), `feature/updates/UpdatesScreen.kt:288-320` (Install button enabled whenever `canInstallPackages()` is true, independent of `verified`).
**Impact:** an attacker controlling the manifest host, DNS, or a Wi-Fi captive portal can deliver any APK and the user taps "Install Update APK". No signing-certificate comparison exists anywhere in the flow, so even a checksum supplied by the same compromised host is meaningless.
**Fix:** refuse to install unless (a) manifest `sha256` is non-blank and matches, and (b) the downloaded APK's signing certificate set equals the installed app's. Show "unverified — installation blocked" instead of an Install button. Remove the direct-APK fallback's fabricated version, or require a detached signature from a pinned key.

### C2 — Room: destructive fallback with a missing migration destroys all user data [V]
`core/database/TurnsDatabase.kt:84-86` (`.addMigrations(MIGRATION_2_3)` + `.fallbackToDestructiveMigration()`), `:24` (`version = 3`), `:43` (only `MIGRATION_2_3` exists; `grep -c MIGRATION_1_2` = 0), `:25` (`exportSchema = false`).
**Impact:** any device at schema v1 loses every table on first launch after update — SIP credentials, call history, notes, recordings index, messages. This directly violates the "do not break user data" constraint.
**Fix:** write `MIGRATION_1_2`, enable `exportSchema = true` with `room.schemaLocation`, delete `fallbackToDestructiveMigration()`, add `MigrationTestHelper` instrumented tests. **Product question Q1 below** decides whether to keep a one-release safety net for v1.

### C3 — Long-lived `dataSync` foreground service with no `onTimeout()` [V] — **FIXED in 1.3.1**
`core/sip/SipForegroundService.kt:311` (registers as `FOREGROUND_SERVICE_TYPE_DATA_SYNC`), no `onTimeout` override in the class (`grep -c onTimeout` = 0).
**Impact:** on Android 15/16 with targetSdk 36, `dataSync` FGS runs are capped (~6 h / 24 h). When the cap is hit the system calls `Service.onTimeout()` and, if the service does not stop itself, throws `RemoteServiceException` and kills the process. Every always-registered SIP line therefore dies with a crash on modern Android.
**Fix:** run the registration shell as `phoneCall` (or `specialUse` with a declared subtype) with the matching `FOREGROUND_SERVICE_*` permission, and implement `onTimeout()` to re-promote or stop cleanly.

### C4 — Auto-backup encrypts SIP passwords with a public value as the key [V]
`core/work/TurnsWorkers.kt:65` (`passphrase = settings.googleAccountEmail ?: "turns-device-auto"`), payload built at `core/repository/BackupRepository.kt:150-155` (contains decrypted SIP passwords and balance tokens).
**Impact:** the `.tcbak` vault in `filesDir/backups` is effectively plaintext: the key is an email address or a constant compiled into the APK. Anyone with file access (root, adb backup, a shared-storage copy, a stolen unlocked phone) can decrypt call credentials.
**Fix:** derive the key per device from `KeystoreCryptoManager` (random key sealed by the Keystore), or require a user passphrase. Never derive from account metadata. Re-encrypt any existing `auto_backup_latest.tcbak`.

---

## High

### H1 — Silent plaintext fallback for Keystore encryption [V]
`core/security/KeystoreCryptoManager.kt:45-56` (`encryptWithKeystore` catch → returns `"JVM:" + base64(plaintext)`), `:58-70` (`decryptWithKeystore` accepts that form).
**Impact:** any Keystore failure (key invalidated by lock-screen change, OEM quirks, JVM fallback leak) silently stores SIP passwords "encrypted" as reversible Base64 in the room DB. The app then reports credentials stored securely.
**Fix:** fail closed — return `Result.failure`, surface an error, never persist plaintext. Keep the JVM path behind an explicit `isTest` hook only.

### H2 — Global cleartext traffic enabled [V]
`app/src/main/AndroidManifest.xml:61,65` (`android:usesCleartextTraffic="true"` + `networkSecurityConfig`), `res/xml/network_security_config.xml:4-8` (`<base-config cleartextTrafficPermitted="true">`), `feature/updates/UpdatesScreen.kt:186-190` (hardcoded `http://app.turnscalling.cyou/...` opened on every update check).
**Impact:** SIP credentials, balance tokens and update traffic can travel unencrypted; a network attacker can also hijack the HTTP update page. Contradicts the HTTPS-only intent that `validateSecureHttpsUrl` tries to enforce.
**Fix:** `cleartextTrafficPermitted="false"` in base-config, allow cleartext only in a `<domain-config>` for explicitly-listed debug/LAN hosts (and only in the debug manifest). Move the update website to HTTPS. Also note OkHttp follows an HTTPS→HTTP redirect unless the client explicitly forbids cleartext — the network config is what actually closes this.

### H3 — Truecaller "trusted host" check is a substring match → token exfiltration [V]
`core/network/CallerIdLookupService.kt:1092-1095` (`url.lowercase().contains("truecaller.com")`), token attached at `:561-570`.
**Impact:** a configured endpoint such as `https://not-truecaller.com.attacker.tld/…` or `https://evil.tld/?truecaller.com` is treated as trusted, and the decrypted bearer token / installation ID is sent to it with a spoofed Truecaller User-Agent.
**Fix:** parse the URL and compare `host == "truecaller.com" || host.endsWith(".truecaller.com")`; attach the token only to validated hosts. Same treatment for any other vendor-specific header.

### H4 — Update defaults are `http://` but the update code rejects anything non-HTTPS [V]
`core/preferences/SettingsDataStore.kt:38-39` (`http://app.turnscalling.cyou/apps/turns-calling/update.json` / `update.apk`), rejected at `core/network/AppUpdateManager.kt:48-52`.
**Impact:** out of the box the updater can never succeed — every check returns "Invalid HTTPS update URL", and the direct-APK probe fails identically. A user sees a broken feature with no hint that the shipped default is the cause.
**Fix:** ship HTTPS defaults (or empty defaults + a clear "configure update endpoint" empty state), and validate on save rather than on check.

### H5 — SIP requests are unauthenticated: anyone who can reach the port can ring the phone and inject messages [A]
`core/sip/SipProtocolEngine.kt:2007-2018` (INVITE branch), `:1983-2004` (MESSAGE written straight to DB).
**Impact:** no digest challenge for inbound INVITE/MESSAGE, no source verification against the registrar. Spoofed calls, caller-ID spoofing, stored spam/phishing messages.
**Fix:** challenge with `401/407` for unauthenticated inbound requests (same mechanism already used for REGISTER), verify the packet source against the configured registrar/proxy, and rate-limit MESSAGE.

### H6 — TCP/TLS connect leaks a socket on failure; frame buffer is unbounded [V]
`core/sip/SipProtocolEngine.kt:295-298` (`tcpSocket = sock` only *after* `connect()`/`startHandshake()`), `:344-352` (no cap on `frameBuf`, `toByteArray()` per read), `:367` (`Content-Length` trusted).
**Impact:** every failed connect leaks an FD (retry loop makes it fatal); a hostile or buggy server sending `Content-Length: 999999999` grows the heap without bound → OOM; the per-read copy is O(n²) CPU.
**Fix:** assign the socket before connecting and close it in a `catch`; cap frames at 64 KB and reconnect on overflow; parse with a bounded buffer.

### H7 — Network handoff tears down the socket that carries the live call [V]
`core/sip/SipProtocolEngine.kt:498` (`sessions.remove(account.id)?.close()` at the top of `registerAccount`), driven from `onNetworkStatusChanged` (`:453-461`).
**Impact:** on Wi-Fi↔mobile switch during a call, registration closes the signalling socket mid-call: the remote BYE arrives at a dead port, in-dialog requests fail, media is never rebridged. Calls silently die exactly when the user moves between networks.
**Fix:** if `currentDialog != null`, rebind (reconnect + re-REGISTER + Contact refresh) without closing the dialog's transport; only replace the session when idle.

### H8 — Credential write path can persist plaintext through the Base64 fallback [V]
(Related to H1, tracked separately because it is reachable from the UI.) `feature/sip/SipAccountsScreen.kt` save path → `KeystoreCryptoManager.encryptWithKeystore` → `"JVM:"` blob stored in `SipAccountEntity.encryptedPassword` (`core/database/Entities.kt:12`).
**Impact:** a device where the Keystore key is invalidated stores SIP credentials in reversible Base64, and the UI still reports "encrypted".
**Fix:** as H1; plus a one-time integrity check at startup that flags any `"JVM:"`-prefixed value and forces re-entry.

### H9 — Call recording is silently lost when the call ends [A]
`core/sip/SipProtocolEngine.kt:2547` (`cleanupCallState` → `rtpAudioEngine.stopAll()` closes the WAV), `:1367,2362` (`saveAnyActiveRecording` runs after, sees `recordingRaf == null` and returns).
**Impact:** a recording made via `toggleCallRecording` (`:1741`) is closed and left on disk as an orphan file, never inserted into `recordingDao` — the user's recording disappears from the library.
**Fix:** stop and persist the recording *before* `cleanupCallState()`, or make `stopAll()` return the artifact and pass it to the saver.

### H10 — Foreground-service start failures are swallowed → the SIP line dies silently [V]
`core/sip/SipForegroundService.kt:95-101` and `:120-128` (`runCatching` around `startForegroundService`, result discarded), `:329-338` (both `startForeground` attempts wrapped in `runCatching`, no handling).
**Impact:** on Android 12+ a background start throws `ForegroundServiceStartNotAllowedException`; the service never starts, `registerAllAutoAccounts()` never runs, nothing retries, and the UI still shows "registered". If `startForeground` itself fails the system raises "did not then call Service.startForeground()".
**Fix:** propagate the failure, fall back to a WorkManager retry, and stop the service cleanly when `startForeground` cannot be satisfied; compute the FGS type from the start reason passed in the Intent instead of sniffing engine state.

### H11 — Full-screen intent used unconditionally on Android 14+ [V]
`core/sip/SipForegroundService.kt:229` (`setFullScreenIntent(fullScreenPi, true)`); the helper `canUseFullScreenIntentCompat()` exists at `:84` but has no call sites.
**Impact:** with targetSdk 36, `USE_FULL_SCREEN_INTENT` is not granted by default for non-dialer apps, so the incoming-call screen never appears over the lock screen — only a heads-up notification. On a locked phone the call is effectively invisible.
**Fix:** gate on `NotificationManager.canUseFullScreenIntent()`; otherwise post a high-priority heads-up with Answer/Decline actions (already implemented for the notification) and keep the ringtone/wake lock.

### H12 — `CallScreeningService` may never respond (blocklist bypass) [A]
`core/telecom/TurnsCallScreeningService.kt:45-68` (2.5 s remote lookup before `respondToCall`), `:73` (`onDestroy` cancels the scope).
**Impact:** a slow lookup or service teardown means `respondToCall` never runs; Android logs a timeout and the call proceeds unfiltered — the spam shield silently fails.
**Fix:** respond immediately with the local decision, then apply any later decision via `TelecomManager.endCall()`; never let scope cancellation suppress the response.

---

## Medium

### M1 — Wake lock expires after 15 minutes; long calls lose CPU [A]
`core/sip/SipProtocolEngine.kt:2607` (`acquire(15 * 60 * 1000L)`, only called at setup `:865,1179,2200`).
**Impact:** any call longer than 15 min loses the partial wake lock → CPU sleep, RTP jitter/starvation, missed BYE, dropped audio.
**Fix:** re-acquire from the keep-alive heartbeat while `_activeCall != null`, release in `cleanupCallState`.

### M2 — Registration retries forever with no terminal state [A]
`core/sip/SipProtocolEngine.kt:613-614` (backoff capped at 30 s, retries on every failure including 403/404 auth errors).
**Impact:** a misconfigured account wakes the radio every 30 s indefinitely, draining battery, with the root cause lost because `appendDiagnostic` keeps only 25 entries (`:2651`).
**Fix:** treat 4xx (except one 401 retry) as terminal → `SipRegistrationState.ERROR`, stop the job, surface it in the UI; capped jittered exponential backoff for transport errors only.

### M3 — `toggleHold()` is a flip, and Telecom applies the result regardless [A]
`core/telecom/TurnsConnectionService.kt:163-171`, engine side `SipProtocolEngine.kt:1670-1679` (rollback on failed re-INVITE).
**Impact:** a failed re-INVITE rolls the engine back while Telecom has already called `setOnHold()`; the next `onUnhold` flips it the wrong way. Telecom state and media state diverge — remote hears silence with the UI showing "resumed".
**Fix:** replace with explicit `setHold(Boolean)`, drive `Connection.setOnHold()/setActive()` from the SIP outcome.

### M4 — Push "incoming call" preview rings forever and cannot be answered [A]
`core/sip/SipProtocolEngine.kt:2481-2499` (sets `_activeCall`, wake lock, ringtone; no `DialogContext`, no ring timeout), `answerIncomingCall` returns early at `:1079` (`incomingInvite ?: return`).
**Impact:** an FCM push with `type=sip_incoming_call` starts an un-answerable ringing UI with a held wake lock until the user force-stops the app.
**Fix:** make it a non-ringing preview, or create a standby dialog and reuse `startIncomingRingTimeout` so it self-clears.

### M5 — `DialogContext` fields mutated off-lock from the reader coroutine [A]
`core/sip/SipProtocolEngine.kt:2017-2018`, `:1869`, `:2450` (non-`@Volatile`, written outside `dialogLock`).
**Impact:** lost ACK/retransmit targets and invisible `remoteTag` updates; on x86/ARM this is a real data race, not theoretical.
**Fix:** confine all dialog mutations to `dialogLock` (or a single actor coroutine).

### M6 — Unbounded `provisionalTransactions` growth from unsolicited 1xx [A]
`core/sip/SipProtocolEngine.kt:1863` (any 1xx branch added), removal only on matching final response `:1911` / `awaitTransaction` finally `:2428`.
**Impact:** spoofed `100 Trying` packets grow the set for the process lifetime; it is also iterated on every retransmit tick.
**Fix:** add only branches present in `pendingTransactions`; cap/expire the set.

### M7 — Flash/blink alert requires CAMERA, which is not declared [V]
`core/telecom/CallAlertsController.kt:446-452` (`cm.setTorchMode`), manifest has no `android.permission.CAMERA` (`grep -c` = 0).
**Impact:** every blink throws `SecurityException`, swallowed by `runCatching` — the feature is dead code and wastes `getCameraCharacteristics` IPC.
**Fix:** declare CAMERA and request it just-in-time, or remove the feature.

### M8 — Mixed thread access to a plain `HashMap` caller-name cache [A]
`core/telecom/TurnsInCallService.kt:40` (`mutableMapOf`), writes from `Dispatchers.IO` at `:117,121`, reads on main at `:300,345`.
**Impact:** stale/blank caller names, `ConcurrentModificationException` on iteration, unbounded growth.
**Fix:** `ConcurrentHashMap` + size cap + clear in `detachService`.

### M9 — Binder-heavy SIM refresh on the main thread [A]
`core/telecom/DualSimManager.kt:175` → `refreshSimSlots()` `:48-163` (per-SIM `getPhoneAccount`, `getPhoneNumber`, roaming checks), called from `TurnsViewModel.kt:663` / `IncomingCallActivity.kt:175`.
**Impact:** hundreds of ms of binder IPC on the UI thread on first call / cold cache → jank and ANR risk on dual-SIM devices.
**Fix:** warm the cache off-main (`refreshSimSlotsSuspend`), never refresh inline from a click handler.

### M10 — `MediaPlayer.prepare()` / `MediaRecorder.prepare()` on the calling thread [V]
`core/repository/RecordingVaultManager.kt:144-155` (`setDataSource` + `prepare()`), `:76-85` (recorder), invoked from `TurnsViewModel.togglePlayRecording` (`:1235`) i.e. main thread.
**Impact:** playback/record start blocks the UI thread for hundreds of ms → visible freeze, StrictMode violation, ANR on slow storage.
**Fix:** `prepareAsync()` + completion listener, or move to `Dispatchers.IO` and publish state back.

### M11 — Legal consent auto-accepted when starting a recording [A]
`feature/recordings/RecordingsVaultScreen.kt:139-141` (`onAcceptConsent(true)` then start immediately).
**Impact:** the consent gate is bypassed; recordings are created without explicit acknowledgement, defeating the compliance banner and the stored consent flag.
**Fix:** require confirmed consent (dialog) before the first recording; persist the timestamp.

### M12 — Backup silently truncates call history [A]
`core/repository/BackupRepository.kt:127` (`.take(500)`) vs `core/database/TurnsDaos.kt:43-44` (`LIMIT 300`).
**Impact:** restores lose everything older than 300 calls; the `.take(500)` hides it.
**Fix:** dedicated unbounded (paged) DAO query for backup + report row counts in the summary.

### M13 — Unbounded DAO flows + missing indices [A]
`core/database/TurnsDaos.kt:97,61,100` (recordings/messages), `core/database/Entities.kt:27-50` (no index on `timestampMillis`, `peerUri`).
**Impact:** full-table scan + sort on every invalidation; the recordings vault and message thread grow without limit into Compose state.
**Fix:** add indices with a migration, `LIMIT`/Paging for both flows.

### M14 — Worker failures reported as success / aborted batches [A]
`core/work/TurnsWorkers.kt:59-74` (`AutoBackupWorker` returns `success()` unconditionally), `:34-36` (`BalanceRefreshWorker` one exception aborts all remaining accounts), `:107-167` (reminder posted without `POST_NOTIFICATIONS` check; scheduling failures swallowed).
**Impact:** silent data-loss risk (failed backups look fine, possible truncated file), stale balances, reminders that never fire on Android 13+.
**Fix:** `Result.retry()` with backoff, per-account `runCatching`, atomic temp-file+rename, permission-aware notification fallback.

### M15 — Update check yanks the user to a browser, on an HTTP URL [V]
`feature/updates/UpdatesScreen.kt:180-192` (`ACTION_VIEW` to `http://app.turnscalling.cyou/apps/turns-calling` inside the check handler).
**Impact:** every "Check for updates" leaves the app, and the hardcoded cleartext host undermines the HTTPS policy.
**Fix:** remove the implicit navigation; keep an explicit "Open release page" affordance on HTTPS.

### M16 — Room schema not exported; no migration tests [V]
`core/database/TurnsDatabase.kt:25` (`exportSchema = false`), no `schemas/` dir, no `androidTest` migration test beyond the stub `ExampleInstrumentedTest`.
**Impact:** hand-written SQL in `MIGRATION_2_3` (`:46-70`) can drift from entities without any build-time signal; failures only appear on real upgrades.
**Fix:** `exportSchema = true`, `room.schemaLocation`, `MigrationTestHelper` tests per version pair.

### M17 — `collectAsState()` on call UI and no back handling [A]
`feature/sip/IncomingCallActivity.kt:49-58` (Room + DataStore collected with `collectAsState`), no `BackHandler` in the activity.
**Impact:** DB reading continues behind the keyguard; back gesture closes the call UI while the dialog keeps ringing (invisible active call).
**Fix:** `collectAsStateWithLifecycle()`, `BackHandler` mapped to an explicit reject/minimize action.

### M18 — Permission flows have no rationale / permanent-denial path [A]
`MainActivity.kt:328-355,371-383,397-407` (`shouldShowRequestPermissionRationale` never consulted).
**Impact:** after "don't ask again" the app silently no-ops, with no route to Settings; SIP setup appears broken.
**Fix:** rationale sheet + `ACTION_APPLICATION_DETAILS_SETTINGS` fallback, tracked per permission group.

---

## Low

- **L1** `core/preferences/SettingsDataStore.kt:43` — `userDisplayName = "Turns User"` doubles as the Direct-VoIP caller handle (`TurnsViewModel.kt:722,1622`), so unconfigured installs call out as a generic alias. Default to empty + first-run prompt. [A]
- **L2** `feature/notes/CallNotesScreen.kt:279-289` — note target saved with only `trim()`, no `validateDialTarget`; reminders/call-back affordances can point at garbage. [A]
- **L3** `feature/sip/SipAccountsScreen.kt:810` — `portStr.toIntOrNull() ?: 5060` silently accepts invalid input. [A]
- **L4** `MainActivity.kt:317-321` — `historyInitialFilter`, `pendingLookupQuery`, `askedLaunchSipPerms` use `remember` not `rememberSaveable`; lost on rotation. [A]
- **L5** `feature/backup/BackupScreen.kt:88` — passphrase only in `remember`; wiped on rotation mid-flow. [A]
- **L6** `app/src/main/AndroidManifest.xml:12` — `ACCESS_WIFI_STATE` declared but never used. [A]
- **L7** `core/sip/SipProtocolEngine.kt:1701` — `remoteMedia?.hasTelephoneEvent != false` is true when SDP is absent (delayed offer), so DTMF goes out as RFC 2833 to a peer that never negotiated it; digits dropped by IVRs. [A]
- **L8** `core/sip/RtpAudioEngine.kt:545-551` — `startRecording()` does `mkdirs()`/file open on the caller thread while holding the lock the 20 ms audio coroutines need → audible glitch at recording start. [A]
- **L9** `core/sip/SipCallActionReceiver.kt:19` — ringtone/notification cancelled before the `when (action)`, so any other broadcast silences a still-ringing call. [A]
- **L10** `core/push/TurnsFirebaseMessagingService.kt:16` — unmanaged `CoroutineScope(Dispatchers.IO)` for the FCM token write (no supervisor job, no error handling). [A]

---

## Lint gate errors (A1-A7) — these break the Android 7 promise

`./gradlew :app:lintDebug` → **13 errors, 90 warnings**, build "successful" only because `app/build.gradle.kts:121` sets `lint { abortOnError = false }`. The errors are real: unguarded API-26/29/30/33 calls on a **minSdk 24** app. All four API sites were read and confirmed unguarded.

### A1 — `AudioTrack.setPerformanceMode` requires API 26 [V]
`core/sip/RtpAudioEngine.kt:244` — inside the `AudioTrack.Builder` chain that ends `.getOrNull()` (`:236-247`).
**Impact:** on Android 7.0/7.1 (API 24/25) this throws `NoSuchMethodError`; because it is wrapped in `runCatching`, the app does **not** crash — the `AudioTrack` is simply `null`, so **calls connect with no audio at all** on Android 7. Silent, total media failure on the OS we just claimed to support.
**Fix:** guard with `if (Build.VERSION.SDK_INT >= 26) setPerformanceMode(...)`; keep the builder chain otherwise unchanged.

### A2 — `InputStream.readNBytes` requires API 33 [V]
`core/network/AppUpdateManager.kt:183` (`targetFile.inputStream().use { it.readNBytes(2) }`).
**Impact:** on Android 7-12 (API 24-32) the magic-byte check throws `NoSuchMethodError`, caught by the surrounding `runCatching` → every update download fails with a generic "Download failed". The self-updater is non-functional on the vast majority of devices.
**Fix:** `val magic = ByteArray(2); input.read(magic)` (available since API 1).

### A3 — `CallScreeningService.CallResponse.Builder.setSilenceCall` requires API 29 [V]
`core/telecom/TurnsCallScreeningService.kt:63`.
**Impact:** on Android 7-9 (API 24-28) the builder throws; `respondToCall` is never reached, so blocked/spam calls are not rejected — the spam shield fails open, and Android logs a screening timeout (see H12).
**Fix:** gate on `SDK_INT >= 29`, keep `setDisallowCall`/`setRejectCall` (API 24) as the baseline behaviour.

### A4 — `Call.Details.getContactDisplayName` requires API 30 [V]
`core/telecom/TurnsInCallService.kt:342` (`call.details?.contactDisplayName`).
**Impact:** on Android 7-10 (API 24-29) `NoSuchMethodError` while resolving the caller name during call setup — this path runs for the in-call UI, so incoming calls can crash or show no caller on those devices.
**Fix:** `if (SDK_INT >= 30) details.contactDisplayName else details.callerDisplayName`, wrapped defensively.

### A5 — `TelecomManager.placeCall` without a permission check [V]
`core/telecom/TurnsConnectionService.kt:79` — lint `MissingPermission`.
**Impact:** if `CALL_PHONE` is revoked (user revokes in Settings, or a restricted profile), `placeCall` throws `SecurityException` and the dial action dies.
**Fix:** `checkSelfPermission(CALL_PHONE)` + graceful fallback to an `ACTION_CALL`/`ACTION_DIAL` intent.

### A6 — Bluetooth device name read without `BLUETOOTH_CONNECT` check [V]
`core/telecom/TurnsInCallService.kt:151` (`audioState.activeBluetoothDevice?.name`) — lint `MissingPermission`.
**Impact:** on Android 12+ without the runtime `BLUETOOTH_CONNECT` grant this throws `SecurityException` while building the call UI.
**Fix:** permission guard + fallback label "Bluetooth" (the elvis default exists, but the throw happens before it).

### A7 — `Base64Compat` JVM fallback is API 26 [V, introduced by the minSdk change]
`core/util/Base64Compat.kt:38,40,43` (`java.util.Base64.*`) — 7 lint errors.
**Impact:** low in practice (`JvmBase64` is a separate object loaded only when `android.util.Base64` is unavailable, i.e. plain JVM tests), but it is lint-red and relies on lazy class loading.
**Fix:** annotate `JvmBase64` with `@RequiresApi(26)` and suppress inside the catch, or enable `coreLibraryDesugaring` (also fixes `java.time` for future code).

### Relevant lint warnings (not errors)
- `InsecureBaseConfiguration` — `res/xml/network_security_config.xml:4` (confirms H2).
- `BatteryLife` — `feature/settings/SettingsScreen.kt:643`: `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` violates Play policy for this use case. Include in Phase 1 item 7.
- `CredentialManagerMisuse` — `core/repository/BackupRepository.kt:67`: `getCredential` without handling `NoCredentialException`.
- Remaining ~86 warnings: icon/adaptive-icon shape, unused resources, Gradle/dependency versions, `UseKtx`, `ObsoleteSdkInt`, `InlinedApi` — cosmetic, batchable.
- **Config defect:** `app/build.gradle.kts:121` `abortOnError = false` means CI can never fail on lint errors. Set it to `true` once A1-A7 are fixed.

---

## Test-suite defects (found by the gate, not in production code)

### T1 — Stale `applicationId` assertion after the package rename [V]
`app/src/test/java/com/example/ExampleRobolectricTest.kt:88` — `assertEquals("com.turns.calling", BuildConfig.APPLICATION_ID)`.
**Failure:** `expected:<com.turns.calling[]> but was:<com.turns.calling[.v2]>`.
**Reason:** the shipping package was changed to `com.turns.calling.v2` to install alongside the already-installed debug build (the "App not installed" / error -7 work). The assertion still encodes the old id.
**Fix (2 lines, test-only):** assert `BuildConfig.APPLICATION_ID.startsWith("com.turns.calling")`, or drive the expected id from the build variant. Keep asserting `app_name == "Turns Calling"`.

### T2 — Test consumes `100 Trying` and then expects the `486` [V]
`app/src/test/java/com/example/ExampleRobolectricTest.kt:867` — `assertEquals(486, rejectMsg.statusCode)`.
**Failure:** `expected:<486> but was:<180>`.
**Reason:** on an incoming INVITE the engine correctly answers `100 Trying` (`SipProtocolEngine.kt:2103`) and then `180 Ringing` (`:2144`). The test reads exactly one datagram (`resp180Pkt`, which is actually the 100), calls `rejectIncomingCallSuspend()`, then reads the next datagram and assumes it is the `486` — but the queued `180` is still in the socket buffer. The engine behaviour is RFC-correct; the test's packet accounting is wrong.
**Fix (test-only):** loop on `receive()` until a datagram with `statusCode == 486` arrives (bounded by the 2.5 s `soTimeout`), discarding/counting provisional responses. Also assert the 100-then-180 sequence explicitly, since that is the behaviour worth locking down.

Neither failure requires a production change. They are listed separately so the "tests green" gate can be claimed honestly after the trivial test fixes in Phase 1 (commit 0).

---

## Audit corrections (your premises vs. the code)

These matter because they change the Phase 1 scope; please confirm:

1. **"Replace the unofficial Truecaller scraping" — there is no scraping and no hardcoded token.** `CallerIdLookupService` queries *device contacts*, a local cache, then a **user-configured** endpoint with a token the user enters (stored encrypted). The real defect is H3 (substring host check leaking that token), not an embedded scraper. Phase 1 item 3 therefore reduces to: extract a `CallerLookupProvider` interface + harden host validation + add offline block/spam lists.
2. **Placeholder defaults** exist but are narrower than described: `http://app.turnscalling.cyou/...` (updates, H4), `http://localhost:3000/search?...` as a **Caller-ID preset** (`CallerLookupService.kt:964`, M-extra below), `"Turns User"` (L1). No `pbx.example.com` was found. The localhost preset is the one that persists a useless endpoint and is accepted by `validateHttpOrHttpsUrl(..., allowPrivateHosts = true)`.
3. **Foreground service types are declared** (`phoneCall|microphone|dataSync` in the manifest) and `startForeground` is type-aware — the defect is the missing `onTimeout()` and swallowed start failures (C3, H10), plus the unconditional full-screen intent (H11).
4. **SIP passwords are already encrypted with Keystore AES-GCM** — the defect is the silent plaintext fallback (H1/H8), not plaintext storage.
5. **Correction to my own earlier claim:** I previously told you "Android 7+ support is verified" after adding minSdk 24. That check only covered `java.util.Base64`, `NotificationChannel` and `AudioFocusRequest`. **Lint has since proven it wrong:** A1 (`setPerformanceMode`, API 26) leaves calls with **no audio on Android 7**, and A2-A4 crash or fail-open on API 24-29. The Android 7-10 range is **not reliable** in the build you currently have; it is now the first Phase 1 item.

---

## Gates (automated)

| Gate | Status |
|---|---|
| `:app:assembleRelease` (R8, minify) | **PASS** — v1.1.4 (versionCode 8) built earlier in this session, 7.2 MB, v2+v3 signed. |
| `:app:lintDebug` | **BUILD SUCCESSFUL (2m43s) — but 13 errors + 90 warnings were reported.** The build passes only because `lint { abortOnError = false }`; treat those 13 as blocking. Full list in **Lint gate errors (A1-A7)** below. |
| `:app:testDebugUnitTest` | **FAIL — 38 tests, 2 failed** (both are defects in the *test code*, not the app: see T1/T2 below). `BUILD FAILED in 1m 56s`. |
| detekt / ktlint | **not configured** in this project (no config files, no Gradle plugin). Recommend adding ktlint as part of Phase 1. |
| `:app:connectedAndroidTest` (Room migration + flows) | **not runnable here** — needs an emulator/device. Provide the Q2 answer below and I will add the tests; you run them, or I add a headless AVD if you want me to attempt it. |

---

## Decisions I need from you before Phase 1

1. **Q1 — Room migration:** do you want a one-release safety net (`fallbackToDestructiveMigrationFrom(1)` only) for devices still on schema v1, or a strict migration with **no** destructive fallback (data loss becomes a hard crash instead)? Recommendation: strict, since you control distribution, plus `MIGRATION_1_2`.
2. **Q2 — Self-update trust model:** (a) SHA-256 from the manifest **plus** APK signing-cert match against the installed app (no pinned key needed), or (b) additionally pin the signing certificate in the app so a compromised host alone cannot push an APK? Recommendation: (b) — it is cheap and closes C1 fully. Note (b) breaks future key rotation unless you add a rotation proof.
3. **Q3 — Update hosting:** should I keep `app.turnscalling.cyou` (switching to HTTPS and a signed manifest), or leave the endpoint blank with an in-app configuration screen until you have TLS hosting? The app cannot verify anything if the host serves plain HTTP.
4. **Q4 — Lookup provider:** for Phase 1 item 3, which providers do you want enabled by default? My proposal: local contacts + offline block/spam list + a user-configured HTTPS endpoint; no third-party vendor as a default.
5. **Q5 — Recording consent:** which jurisdiction's notice text should the consent screen use (one-time vs. every recording; "all parties" wording)? This is legal text I should not invent.
6. **Q6 — Effort/sequencing:** Phase 1 items 1-10 are roughly 25-35 discrete changes; Phase 2 is 10-20× that. Do you want me to land Phase 1 as ~10 small reviewed commits (one per numbered item, each with tests) before any Phase 2 feature? That is my recommendation, and I will not start Phase 2 in the same pass.

---

## Proposed Phase 1 order (dependency-safe)

0. **A1-A7** — API-24 compatibility + permission guards (A1 = no audio on Android 7; A2-A4 break update, screening and caller-name on API 24-29), then set `lint { abortOnError = true }`. *Land first: this is the difference between "installs" and "works" on the OS range you asked for.*
1. **C2 + M16 + M13** — Room: `MIGRATION_1_2`, schema export, indices, drop destructive fallback, migration tests. *Land first: every later change touches storage.*
2. **C1 + H2 + H4 + M15** — update pipeline: HTTPS-only defaults, strict verification (SHA-256 + cert), cleartext lockdown, no browser hijack.
3. **C4 + H1 + H8** — credential/vault crypto: fail-closed Keystore, passphrase or Keystore-sealed backup key, one-time re-encryption migration for existing rows.
4. **C3 + H10 + H11** — foreground services: correct type per start reason, `onTimeout`, start-failure fallback, full-screen-intent gate.
5. **H6 + H7 + M1 + M2 + M5 + M6** — SIP engine robustness: socket/frame bounds, handoff rebind, wake-lock renewal, terminal registration states, lock discipline.
6. **H5 + H12** — inbound authentication and screening response timing (**needs Q4-adjacent policy: challenges may break some PBX setups — I will make it configurable per account**).
7. **H9 + M10 + M11** — recording lifecycle, off-main I/O, consent.
8. **M3 + M4 + M8 + M9** — Telecom state correctness, push preview, thread-safe caches, off-main SIM refresh.
9. **M7 + M12 + M14 + M17 + M18 + L-series** — housekeeping batch.
10. **Phase 1 exit:** CHANGELOG, version bump, lint clean, tests green, manual QA matrix (Wi-Fi / mobile data / Bluetooth / lock screen / doze, Android 7 and 16).

---

*Phase 0 ends here. No production files were modified. Awaiting your approval of this list and answers to Q1-Q6 before Phase 1.*


---

## 1.3.6 audit fix log (Phase 2 — static audit + fixes)

| ID | Severity | Location | Status in 1.3.6 | Note |
|----|----------|----------|-----------------|------|
| H1 | High | `core/database/TurnsDatabase.kt:84-85` | **Partially fixed** | `fallbackToDestructiveMigrationFrom(1)`; strict `MIGRATION_1_2` still open (needs v1 schema dump from a device). |
| H2 | High | `core/sip/SipProtocolEngine.kt` `handleIncomingSip` | **Fixed (source allowlist)** | UDP requests must come from configured `remoteHost`. Digest auth for INVITE/MESSAGE deferred (product decision). |
| H3 | High | `core/sip/SipProtocolEngine.kt` TCP reader | **Fixed** | 32 KB header / 256 KB body / 288 KB frame caps; closes transport on overflow. |
| H4 | High | `core/work/TurnsWorkers.kt` `AutoBackupWorker` | **Fixed** | Random Keystore-sealed device key, atomic write, `Result.retry()` on failure. |
| H5 | High | `core/recording/SimCallRecorder.kt` | **Fixed** | Stop generation aborts start() after verification if the call ended. |
| M1 | Medium | `SipProtocolEngine.kt` `triggerPushIncomingNotificationPreview` | **Fixed** | 60 s expiry clears preview ring + wake lock. |
| M2 | Medium | `SipProtocolEngine.kt` `acquireCallWakeLock` | **Fixed** | Untimed acquire; released in `cleanupCallState()`. |
| M3 | Medium | `SipProtocolEngine.kt` registration loops | **Fixed** | 4xx (except 408/423) terminal. |
| M4 | Medium | `SipProtocolEngine.kt` provisional set | **Fixed** | Only pending branches added. |
| M5 | Medium | `SipProtocolEngine.kt` dialog fields | **Fixed** | Writes under `dialogLock` (remoteTag/remoteContact/lastInviteRequest). |
| M6 | Medium | `TurnsConnectionService.kt` / `SipProtocolEngine.kt` | **Fixed** | Explicit `setHold(Boolean)`. |
| M7 | Medium | `TurnsDaos.kt` / `BackupRepository.kt` | **Fixed** | `getAllForBackup()` without LIMIT 300. |
| M8 | Medium | `BackupRepository.kt` restore | **Fixed** | De-duplicates SIP accounts and call history. |
| M9 | Medium | `TurnsWorkers.kt` `BalanceRefreshWorker` | **Fixed** | Per-account `runCatching`. |
| M10 | Medium | `TurnsApplication.kt` `cryptoManager` | **Fixed** | `allowInsecureFallback = false` in app container. |
| M11 | Medium | `RecordingSelfTest.kt`, `RecordingVaultManager.kt` | **Fixed** | `prepareAsync()` + `OnPreparedListener`. |
| M12 | Medium | `app/build.gradle.kts` lint | **Fixed** | `abortOnError = true`, `checkReleaseBuilds = true`; lint errors 31 → 0. |
| L1 | Low | `CallerIdLookupService.kt` `isTruecallerHost` | **Fixed** | Parsed-host match. |
| L2 | Low | `CallAlertsController.kt` torch | **Open** | Needs product decision: declare CAMERA + runtime request, or remove blink option. |
| L3 | Low | `IncomingCallActivity.kt` | **Fixed** | Lifecycle-aware collection + BackHandler. |
| L4 | Low | `MainActivity.kt` | **Fixed** | `rememberSaveable`. |
| L5 | Low | `MainActivity.kt` permission flow | **Open** | Needs UX work (rationale dialog + settings fallback). |
| L6 | Low | `values-bn/strings.xml` | **Fixed** | 30 translations added. |
| L7 | Low | `SipForegroundService.kt`, `TurnsWorkers.kt` | **Fixed** | POST_NOTIFICATIONS guards. |
| L8 | Low | `SipCallActionReceiver.kt` | **Fixed** | Cancel only on handled actions. |
| L9 | Low | `RecordingVaultManager.kt` `deleteRecording` | **Fixed** | Canonical path confined to `filesDir`. |
| L10 | Low | `app/build.gradle.kts` | **Open** | targetSdk stays 35 pending decision/testing. |

### Needs product decision
1. `MIGRATION_1_2`: obtain v1 schema (install old build, `adb exec-out run-as ...` or schema export) vs accept one-time reset from v1 vs keep `fallbackToDestructiveMigrationFrom(1)` (current).
2. Inbound SIP Digest auth: may break PBXs that do not challenge inbound INVITE/MESSAGE. Options: source allowlist only (current), allowlist + optional digest per account, or strict digest.
3. `CAMERA` permission for flash-on-incoming-call alert.
4. `targetSdk 36` bump (needs device run on Android 16).
5. Permission rationale / "open settings" UX for permanently denied permissions.
