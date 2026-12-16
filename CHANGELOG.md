# Changelog — Turns Calling

All notable changes to this app. Format loosely follows [Keep a Changelog](https://keepachangelog.com/);
versioning is `major.minor.patch` with a monotonic `versionCode`.

Distribution note: the shipped sideload package id is **`com.turns.calling.v2`** (kept so the build can be
installed alongside an older `com.turns.calling` copy that was signed with a different key). The Play
release, when it happens, should use the original `com.turns.calling` id and the `my-upload-key.jks` signer.

---

## [1.2.8] — versionCode 16

Bug-fix release from a full static analysis of 1.2.7. **Lint errors: 20 → 0.** No feature removed.

### Critical
- **`AppUpdateManager.kt:190` — an absent SHA-256 counted as "verified".**
  `checksumMatched = manifest.sha256.isBlank() || …` meant any host that simply omitted the field
  could push arbitrary code; the update was then marked verified and installed. A blank hash is now a
  hard failure (`expectedSha256.isNotEmpty() && actualSha256.equals(…)`).
- **`RtpAudioEngine.kt:249` — `AudioTrack.setPerformanceMode` (API 26) unguarded.** On Android 7.x the
  builder chain threw `NoSuchMethodError`, so calls had **no audio at all**. Now applied only on API 26+.
- **`AppUpdateManager.kt:183` — `InputStream.readNBytes` (API 33) unguarded.** Verification threw on
  Android 7–12, breaking every update. Replaced with a plain 2-byte `read()`, valid on all APIs.
- **`TurnsCallScreeningService.kt:63` — `setSilenceCall` (API 29) unguarded.** Crashed the screening
  service on Android 7–9 whenever a call was screened. Now applied conditionally.
- **`TurnsInCallService.kt:372` — `Call.Details.getContactDisplayName` (API 30) unguarded.** Killed the
  incoming-call path on Android 7–10. Now guarded.

### High
- **`TurnsInCallService.kt:181` — `CallAudioState.activeBluetoothDevice` read without permission.**
  Threw `SecurityException` while building the in-call audio-route list (permission revocable from
  API 31). Now gated by an inline permission check **and** a real `try/catch (SecurityException)`,
  falling back to the generic "Bluetooth" label.
- **`TurnsConnectionService.kt:58` — `TelecomManager.placeCall/addNewIncomingCall` had no declared
  `MANAGE_OWN_CALLS` contract.** Annotated with `@RequiresPermission` so callers must check instead of
  hitting a silent `SecurityException`.

### Medium
- **`MissedCallNotifier.kt:68,202`** — `@RequiresPermission(POST_NOTIFICATIONS)` on `post`/
  `postSummary`, plus an inline permission gate at the call site in `MissedCallAlerts`, so a blocked
  notification is a known state rather than a silent no-op.
- **`SipForegroundService.kt:229` — full-screen intent posted unconditionally.** Android 14+ can revoke
  that allowance; the existing `canUseFullScreenIntentCompat()` helper is now actually used.
- **`Base64Compat.kt:33`** — the `java.util.Base64` (API 26) fallback is documented and marked
  `@SuppressLint("NewApi")`; `Base64CompatApi24Test` (new, Robolectric `@Config(sdk=[24])`) proves the
  API 24 path uses `android.util.Base64` instead of crashing.

### Low
- `TurnsCallTileService.kt:54` deprecated `startActivityAndCollapse(Intent)` documented on the legacy
  branch (the API 34+ `PendingIntent` overload was already used).
- Bangla translations added for `shortcut_new_call_short/long`, `tile_label`, `history_export_csv`
  (4 `MissingTranslation` errors).

### Verification
- **Lint: 20 errors → 0** (warnings 98 → 97).
- **Unit tests: 101, 0 failures** (`Base64CompatApi24Test` new).
- **R8 release build: successful.**
- Regression-sensitive paths are covered by the existing SIP/Robolectric suites, which still pass.

### Still open — needs a product decision (not touched)
1. `TurnsDatabase.kt:85` destructive migration + missing `MIGRATION_1_2` (no v1 schema available; guessing
   would corrupt real user data).
2. `TurnsWorkers.kt:65` backup passphrase `"turns-device-auto"` (changing the derivation invalidates
   existing backups unless a real secret source is chosen).
3. `SipForegroundService.kt:336` `dataSync` foreground type hits the Android 15 six-hour cap; moving to
   `specialUse` requires a Play Console justification.

---

## [1.2.7] — versionCode 15

### Added — voice changer (in-call + Settings)
Real-time DSP on the captured PCM, inserted in the RTP send loop
(`RtpAudioEngine.startMicSendJob`): the frame is modified **before** it is encoded to µ-law/A-law, so
the far end hears the changed voice and local call recordings capture it too.

Eight presets (`core/audio/VoiceProfile.kt`), all pure data so they are unit-testable:

| Preset | Chain |
|---|---|
| Female | pitch +4 semitones, high-shelf brighten |
| Male | pitch −3, slight darken |
| Child | pitch +7, brighten, 5.2 kHz low-pass |
| Robot | 68 Hz ring modulation (75%) + soft saturation |
| AI | pitch +1, 42 Hz ring (22%), 3.4 kHz band-limit |
| Monster | pitch −9, 26 Hz ring, drive |
| Radio | 3 kHz band-limit + drive |
| Echo | 180 ms delay tap, 35% wet |

- `core/audio/VoiceChanger.kt` — granular two-tap pitch shifter (no FFT, no allocation, in-place),
  ring modulator, high shelf, one-pole low-pass, `tanh` saturation, echo. Returns immediately when the
  profile is `OFF`, so an idle call pays nothing.
- Reachable from **Settings → Calling & Dialpad** (`VoiceChangerPicker`) **and from the in-call
  screen** on SIP calls, so a preset can be swapped mid-call; it applies on the next 20 ms frame.
- Switching presets clears delay lines, and the changer is reset when a call ends, so no artefact
  leaks into the next call.
- Stored in `SettingsDataStore` (`voice_changer_profile`, default `OFF`) — no schema change.
- Bangla + English labels.

### Limitation (by design, also shown in the UI)
A SIM (cellular) call is carried by the modem/OS; its audio never enters the app, so **no voice
changing is possible there without root**. The preset therefore applies to SIP/VoIP calls only, and
the in-call picker is hidden on SIM calls.

### Tests
- `VoiceChangerTest` (10, new): OFF is bit-exact passthrough, every profile stays bounded and
  non-silent, female raises and male lowers zero-crossing rate, robot modulates a steady tone, echo
  repeats at the 1440-sample tap and stays silent before it, unknown ids fall back to OFF, preset
  switch clears state.
- Full suite: **98 tests, 0 failures**.

### Unchanged
No change to the SIP registration fixes, updater trust model, database migrations or the open
Critical/High items in `BUGS.md`.

---

## [1.2.6] — versionCode 14

### Fixed — SIP stuck on "Connecting" / never reaching Registered
- **Digest authentication ignored the server's algorithm.** `SipMessageCodec.buildDigestAuthorization`
  always hashed with MD5 but echoed whatever `algorithm=` the challenge advertised. Against a
  SHA-256 realm (RFC 8760, the default on current FreeSWITCH / OpenSIPS / Kamailio builds) every
  REGISTER was rejected, the engine retried forever, and the status pill never left `REGISTERING`.
  Added `normalizeDigestAlgorithm` / `digestHex` covering MD5, SHA-256 and SHA-512-256.
- **TLS handshake sent no SNI.** `TransportSession.connect()` created an unconnected `SSLSocket` and
  then connected it, so the ClientHello carried no `server_name`. SNI-based SIP virtual hosts dropped
  the connection or answered with the wrong certificate. The socket is now layered onto the connected
  TCP socket with the hostname (`createSocket(raw, domain, port, true)`).
- **A throw inside registration left the state stuck.** Only `connect()` was guarded. An exception in
  `resolveAdvertisedEndpoint`, the digest path or the NAT update ended the coroutine before a
  terminal state was written — no error, no retry, UI frozen on "Connecting". The whole body is now
  wrapped with a terminal state and auto-retry.
- **Registration tore down the transport of a live call** (BUGS.md H7). `registerAccount` called
  `sessions.remove(id)?.close()` unconditionally, so a network switch or re-REGISTER during a call
  killed the socket carrying the dialog: the remote BYE and in-dialog requests went nowhere. It now
  reuses the open session whenever a dialog is running on that account.
- **File-descriptor leak on failed connect** (BUGS.md H6). TCP/TLS sockets were published only after a
  successful connect, so each failure leaked an FD and the retry loop made it fatal. Sockets are now
  assigned first and closed on failure.

### Fixed — Play Protect "app blocked to protect your device"
The build matched a dropper signature: it declared `REQUEST_INSTALL_PACKAGES`, downloaded an APK over
plain HTTP, and installed it itself.
- Removed `REQUEST_INSTALL_PACKAGES` from the manifest. The updater already hands the APK to the
  system installer via `ACTION_VIEW` + FileProvider, so the OS owns the install and consent flow;
  the permission was never required for that path. `canInstallPackages()` now always returns true.
- `network_security_config.xml` is **HTTPS-only** (`cleartextTrafficPermitted="false"`).
- Update manifest / direct APK defaults switched from `http://` to `https://`
  (`SettingsDataStore` and `UpdatesScreen`).

### Tests
- `SipDigestAlgorithmTest` (6, new): algorithm token normalisation, SHA-256 and MD5 known vectors,
  SHA-256 challenge produces a SHA-256 response, algorithm choice actually changes the response,
  proxy challenge uses the same path.
- 43 tests passing (0 failures) across the SIP, Robolectric and core suites.

### Still open
- Play Store still requires the SMS / Call-Log permission declarations to be justified (default
  handler) or dropped — see BUGS.md and the policy note in 1.2.5.
- The remaining Critical/High items in `BUGS.md` (unsafe update trust, destructive DB migration,
  Android 7 audio) are unchanged.

---

## [1.2.5] — versionCode 13

**Scope: applicationId change only.** No feature or behaviour change versus 1.2.4.

### Changed
- **`applicationId` is now `app.turnscalling.cyou`** (was `com.turns.calling.v2`).
  - `namespace` stays `com.example`, so the Kotlin source packages, relative manifest class names
    (`com.example.TurnsApplication`, `com.example.MainActivity`, …) and all `com.example.*` imports are
    unchanged. Only the published identity changed.
  - `res/xml/shortcuts.xml` `targetPackage` updated, otherwise the launcher shortcut would have
    targeted a non-existent package.
  - `ExampleRobolectricTest` no longer asserts the old id.
  - Provider authorities are generated from `${applicationId}` and now read
    `app.turnscalling.cyou.fileprovider` / `.androidx-startup` / `.firebaseinitprovider`.

### Install note
This is a **different app** to `com.turns.calling.v2` from the phone's point of view: it installs
alongside the old one, does not migrate its data, and the old package must be uninstalled manually.

### What this does NOT fix
Play Protect warnings are not caused by the package name. Two things in this build still block a Play
Store release:
1. `READ_SMS` / `SEND_SMS` / `RECEIVE_SMS` / `READ_CALL_LOG` / `WRITE_CALL_LOG` are declared — Play
   requires the app to be the default dialer/SMS handler (or an approved exception) to keep them.
2. `REQUEST_INSTALL_PACKAGES` drives the built-in self-updater — Google Play does not permit a
   Play-distributed app to install its own updates.

The 4 Critical / 12 High defects in `BUGS.md` are also still open.

---

## [1.2.4] — versionCode 12

**Scope: personal missed-call notification.** Additive; no database schema change, no change to the
update pipeline or credential storage. Phase 1 safety fixes remain queued behind BUGS.md approval.

### Added
- **Personal missed-call notification** (`core/telecom/MissedCallNotifier.kt`).
  - Dedicated channel `turns_missed_calls` (importance HIGH, vibration, badge).
  - **One alert per caller** — notification id derived from the number, so a repeat caller updates
    their own alert instead of hiding behind another caller's. Different callers stack under a group
    summary.
  - Title is the resolved caller name, body reads `Missed call · 3:42 PM` or
    `3 missed calls · last 3:42 PM` (repeat calls are counted from `call_history` over a 12 h window).
  - Three actions: **Call back** (opens the dialer prefilled — never dials by itself),
    **Message** (`smsto:`, hidden for SIP URIs which cannot be messaged),
    **Remind in 15 min** (queues the existing `CallbackReminderWorker`).
  - **Privacy by default**: the lock-screen body is masked ("Unlock to see who called") through a
    `setPublicVersion` notification, because a missed-call alert leaks who called you. Preview can be
    opted in per user.
- **`core/telecom/MissedCallAlerts.kt`** — the coordinator. Counts recent misses from Room, honours
  the user preference, and checks whether the OS will actually deliver anything before claiming an
  alert was posted.
- **`core/telecom/MissedCallActionReceiver.kt`** — handles "Remind in 15 min" without opening the UI,
  so it works from the lock screen.
- **`CallHistoryDao.countMissedSince` / `countAllMissedSince`** — read-only count queries (no schema
  change) that make the "3 missed calls" text truthful after a process restart.
- **Settings → Calling & Dialpad**: "Missed call notifications" and "Show caller on lock screen",
  plus an inline warning when the system is blocking this app's notifications.
- Bangla strings for every new label.

### Wired paths
- **SIP**: all three `MISSED` call-log sites in `SipProtocolEngine` now emit `onMissedCall` —
  normal dialog end, 60 s no-answer (`408`), and remote `CANCEL` before answer.
- **Cellular** (`InCallBridge`): a call that reached `RINGING` and disconnected without ever
  connecting is treated as missed, and now also writes its own call-log row (`source = "CELLULAR"`).
  This path previously logged nothing at all. **Cellular alerts only work while this app holds the
  default-dialer role** — otherwise Telecom never hands it the call.

### Tests
- `MissedCallFormatterTest` (14, new) — caller label fallbacks, 1 vs N wording, zero-count clamping,
  masked body never leaking the caller, stable/in-range notification ids, SMS vs SIP routing,
  reminder clamping, summary text.
- 58 unit tests total, 0 failures.

### Known issues (unchanged, still present in 1.2.4)
The 4 Critical and 12 High defects in `BUGS.md` are **not** fixed in this release — including the
Android 7 audio break (`setPerformanceMode`) and the unsafe self-update trust model. Do not treat this
build as the Android 7 fix.

---

## [1.2.3] — versionCode 11

**Scope: additive features only.** No behaviour removed, no database schema change, no change to the
update pipeline or credential storage. Phase 1 safety fixes remain queued behind BUGS.md approval.

### Added
- **Call log CSV export** (`core/util/CallLogCsvExporter.kt`, reachable from History screen → export icon).
  - Header: `timestamp_utc,type,number_or_uri,name,duration_seconds,source,account`.
  - Timestamps are written in **UTC** so exports are comparable across devices and time zones;
    the column is named `timestamp_utc` to make that explicit.
  - Fields are RFC 4180 escaped (quotes doubled, comma/newline/quote-containing fields quoted).
  - Negative durations (unfinished calls) are clamped to `0`.
  - File is written through the Storage Access Framework (`ActivityResultContracts.CreateDocument`),
    so no broad storage permission is requested and the user picks the destination.
- **Quick Settings tile** (`core/telecom/TurnsCallTileService.kt`): place a SIP call straight from the
  notification shade. Uses `startActivityAndCollapse`; on API 34+ the required `PendingIntent`
  overload is used, older versions use the `Intent` overload.
- **Launcher shortcut** (`res/xml/shortcuts.xml`): long-press the app icon → "New call" opens the dialer
  with `ACTION_DIAL`, `targetPackage` pinned to `com.turns.calling.v2`.

### Fixed
- `ExampleRobolectricTest` package assertion now accepts the `com.turns.calling` package family instead
  of the stale pre-rename `com.example` applicationId (audit item T1).
- SIP integration test no longer assumes one `receive()` returns the final response; it drains
  provisional responses (`100 Trying`) until a status ≥ the expected class arrives, which matches what
  the engine actually sends (audit item T2).

### Tests
- 44 unit tests, 0 failures: `CallLogCsvExporterTest` (6, new), `ExampleRobolectricTest` (21),
  `ExampleUnitTest` (1), `TurnsCoreTests` (16).

### Known issues (unchanged, still present in 1.2.3)
The 4 Critical and 12 High defects in `BUGS.md` are **not** fixed in this release. In particular:
self-update still accepts an empty SHA-256, the database still falls back to destructive migration,
the SIP foreground service still uses the `dataSync` type with no `onTimeout`, and several APIs
introduced after API 24 (`setPerformanceMode`, `readNBytes`, `setSilenceCall`, `getContactDisplayName`)
remain unguarded, so **Android 7 audio and auto-update are still broken**. Do not treat this build as
the Android 7 fix.

---

## [1.2.2] — versionCode 10

**Scope of this release: version identity only.** No behaviour changed relative to 1.1.4. The Phase 0
security/robustness fixes are **not** in this build — they are queued behind Phase 1 approval (see BUGS.md).

### Changed
- `versionName` 1.1.4 → **1.2.2**, `versionCode` 8 → **10** (`app/version.properties`).
- Single source of truth: `BuildConfig.VERSION_NAME` / `VERSION_CODE`, which propagates automatically to
  - Settings footer: `Turns Calling v1.2.2 • com.turns.calling.v2 • AES-256-GCM`
  - Updates screen: `Installed Version: 1.2.2 (10)`
  - SIP `User-Agent`: `TurnsCalling/1.2.2 Android`
  - The update manifest comparison (`manifest.versionCode > BuildConfig.VERSION_CODE`)

### Fixed in earlier 1.1.x builds (carried forward, still present in 1.2.2)
- **SIP call correctness (14 defects):** UAS `200 OK` retransmission until ACK; event-correct
  `Record-Route` ordering for incoming dialogs; 60 s no-answer timeout with `408` + missed-call log;
  answer idempotency; RFC 3264-compliant SDP answer that mirrors the negotiated codec/direction;
  `481` for unknown dialogs; re-ACK on duplicate `200 OK`; `ACK` for `487` after `CANCEL`; single-path
  DTMF (no more doubled digits on IVRs); hold-state rollback on failed re-INVITE; RTP socket reuse while
  streaming; race-safe call cleanup; stale-`180` retransmission handling; diagnostic breadcrumbs.
- **In-app call notification:** non-intrusive incoming-call banner with Answer/Decline/Open instead of
  replacing the whole UI; persistent mini call bar on every tab.
- **Call management:** sheet with live state + timer, line/account labels, mute/hold/speaker/end, DTMF
  keypad and recent-activity call-back.
- **Google Dialer home screen option:** search pill, All/Missed/Favorites chips, avatar rows with line
  labels, keypad FAB — switchable in Settings → Home screen style (classic dashboard remains default).
- **Low-RAM (1 GB devices):** `largeHeap` disabled, `PerformanceProfile` with `onTrimMemory` handling,
  reduced list sizes, R8 full mode.
- **Android 7+ installability:** `minSdk` 26 → 24 with API guards for `java.util.Base64`,
  `NotificationChannel` and audio focus.

### Known issues (documented in BUGS.md, awaiting Phase 1)
- **Not reliable on Android 7-10 yet:** `AudioTrack.setPerformanceMode` (API 26), `readNBytes` (API 33),
  `setSilenceCall` (API 29), `getContactDisplayName` (API 30) are unguarded → no audio on Android 7,
  update download fails on API 24-32, spam screening fails open on 24-28, caller name can crash on 24-29.
- Update pipeline can install an APK with no checksum and never verifies the signing certificate.
- Room has no `MIGRATION_1_2` and still uses `fallbackToDestructiveMigration`.
- Auto-backup key derives from the account email; Keystore failures fall back to Base64 "encryption".

### Manual QA for this release
1. Fresh install on Android 7, 11 and 14+ → app opens, Settings shows **v1.2.2**.
2. In-place update from 1.1.4 → `versionCode 10` accepted, data retained.
3. Place one SIP call (registered account) → audio both ways; end → history entry.
4. Receive one SIP call → banner appears while the app is in the foreground; Answer opens in-call UI.

---

## [1.1.4] — versionCode 8
- Low-RAM tuning and `minSdk 24`. Sideload package `com.turns.calling.v2`, release-key signed.

## [1.1.1] — versionCode 5
- Re-signed with the debug certificate so it could update the copy already installed on the device
  (Android rejects updates across different signers, error `-7` / `INSTALL_FAILED_UPDATE_INCOMPATIBLE`).

## [1.1.0] — versionCode 4
- SIP incoming/outgoing call reliability fixes; in-app call notification; call manager; Google Dialer home
  screen option.

## [1.0.2] — versionCode 3
- First debug build delivered for testing.
