# Changelog — Turns Calling

All notable changes to this app. Format loosely follows [Keep a Changelog](https://keepachangelog.com/);
versioning is `major.minor.patch` with a monotonic `versionCode`.

Distribution note: the shipped sideload package id is **`com.turns.calling.v2`** (kept so the build can be
installed alongside an older `com.turns.calling` copy that was signed with a different key). The Play
release, when it happens, should use the original `com.turns.calling` id and the `my-upload-key.jks` signer.

---

## [1.3.5] — versionCode 24

New call-recording options and a new storage-management feature. `applicationId` unchanged
(`app.turnscalling.cyou`), `versionCode` 24 > 23, `versionName` 1.3.5. Same upload key as 1.3.4
(certificate SHA-256 `bbd268ccba25a532c0e5283f4631dafb7e67ff9495f0d182ee938b5fd5f2832a`), so 1.3.5
installs straight over 1.3.4 without uninstalling.

### New options
- **Record which SIM calls: All calls / Incoming only / Outgoing only.**
  Persisted in DataStore (`sim_record_direction`), exposed in Settings under the SIM recording
  section, and included in `.tcbak` backups. Enforced in both recording entry points:
  `InCallBridge` uses `Call.Details.callDirection` (API 29+) or the ringing flag (older APIs);
  `SimCallStateMonitor` infers direction from whether `RINGING` preceded `OFFHOOK` (it still never
  starts recording on `RINGING`). Skipped calls are logged under `TurnsRec`
  (`SIM auto-record skipped by direction filter …`).
- **Auto-delete recordings: Never / 7 / 30 / 90 days.**
  New `RecordingRetentionCleaner` removes vault rows and their files once they are older than the
  chosen window. It runs at app start (after orphan recovery), immediately when the setting is
  changed, and logs `Retention cleanup (Nd): deleted N recording(s), freed N byte(s)` under
  `TurnsRec`. Only files inside the app's private storage (`filesDir`, `filesDir/recordings`,
  `filesDir/self_test`) can be deleted. Stale self-test clips are pruned too. Set to "Never" by
  default so existing recordings are never deleted silently.
- **Recording storage summary** in Settings: number of vault recordings and total size, so the
  retention choice can be made with facts.
- **New "Test recording" flow (1.3.4) unchanged**, as is the SIM audio-source fallback chain.

### Under the hood
- `SimRecordDirection` and `RecordingRetention` added to `RecordingSettings.kt`; `AutoRecordSettings`
  carries `simDirection`; `SettingsDataStore` / `UserSettings` / `RecordingSettingsMigration` and
  `.tcbak` export/import updated (missing fields in old backups default to `ALL` / `OFF`).
- `AppContainer.recordingRetentionCleaner` wired in `TurnsApplication`; ViewModel setters
  `setSimRecordDirection` / `setRecordingRetention`.
- Unit tests extended in `RecordingSourceFallbackTest` for direction/retention defaults and round trips.

---

## [1.3.6] — versionCode 24 (versionCode unchanged on request)

Phase 2 of the static audit: **5 High, 12 Medium and 8 Low** findings fixed; no schema, DataStore key,
backup format, applicationId, signing config or versionCode change. Version name only: 1.3.6.
`minSdk 24`, `targetSdk 35` (unchanged).

### Security / data safety
- **Inbound SIP source check (HIGH).** `SipProtocolEngine.handleIncomingSip` now drops UDP requests
  whose source address is not the configured proxy/registrar (`session.remoteHost`) and logs
  `Request Rejected`. TCP/TLS is already bound to the proxy socket. (No digest auth — see deferred.)
- **TCP/TLS frame buffer bounded (HIGH).** `MAX_SIP_HEADER_BYTES = 32 KB`, `MAX_SIP_BODY_BYTES = 256 KB`,
  `MAX_SIP_FRAME_BYTES = 288 KB`; oversize header/`Content-Length` closes the transport instead of
  growing `ByteArrayOutputStream` until OOM.
- **Auto-backup key (HIGH).** `AutoBackupWorker` now encrypts with a random 192-bit device key sealed
  by the Android Keystore (`backups/.auto_backup_key`), falling back to the old derivation only when
  the Keystore is unavailable. Write is atomic (`*.tmp` + rename) and failures return `Result.retry()`
  instead of a fake success. Old auto-backup files remain restorable with their original passphrase.
- **No plaintext credential fallback in app (MEDIUM).** `AppContainer.cryptoManager` is constructed
  with `allowInsecureFallback = false`, so debug builds no longer persist `JVM:` Base64 blobs on
  Keystore failure. (`decryptWithKeystore` still reads legacy `JVM:` blobs for existing data.)
- **Truecaller host check (LOW).** `isTruecallerHost` parses the URL host and requires
  `truecaller.com` or `*.truecaller.com` instead of a substring match.
- **Vault delete confinement (LOW).** `RecordingVaultManager.deleteRecording` only deletes files whose
  canonical path is inside `filesDir` (matches `RecordingRetentionCleaner`).

### SIP / VoIP
- **Hold/resume desync (MEDIUM).** New explicit `SipProtocolEngine.setHold(Boolean)`;
  `TurnsConnectionService.onHold()/onUnhold()` call it instead of flipping shared state. `toggleHold()`
  remains for the in-call UI.
- **Dialog field races (MEDIUM).** Writes to `remoteTag` / `remoteContact` / `lastInviteRequest` from
  the reader coroutine and hold flow are now under `dialogLock`.
- **Registration 4xx terminal (MEDIUM).** 4xx responses other than 408/423 stop the automatic retry
  loop (initial REGISTER, recovery, re-REGISTER) and log `Registration Rejected` instead of retrying
  every 30 s forever.
- **Provisional transaction set (MEDIUM).** A 1xx is only tracked when its `Via` branch belongs to a
  pending transaction (no unbounded growth from spoofed 100/180).
- **Long-call wake lock (MEDIUM).** `acquireCallWakeLock()` no longer uses the 15-minute timeout;
  the lock is released in `cleanupCallState()` as before.
- **Push wake-up preview (MEDIUM).** A push-only RINGING state (no dialog, previously un-answerable
  and ringing forever) now expires after `incomingRingTimeoutMs` (60 s) and clears its wake lock.

### Recording
- **Stop-during-verification race (HIGH).** `SimCallRecorder` adds an atomic stop generation:
  `stop()`/`cancel()`/service-destroy bump it and `start()` aborts after the (up to ~10 s) source
  verification if a stop arrived, releasing the AudioRecord and deleting the empty WAV instead of
  leaving the microphone recording a finished call.
- **No main-thread `MediaPlayer.prepare()` (MEDIUM).** `RecordingSelfTest` and
  `RecordingVaultManager.togglePlay` now use `prepareAsync()` + `OnPreparedListener`; errors release
  the player.

### Data / backup
- **Backup truncation (MEDIUM).** New `CallHistoryDao.getAllForBackup()` (no `LIMIT 300`) used by
  `.tcbak` export; previously only the newest 300 calls were ever backed up.
- **Duplicate restores (MEDIUM).** Restoring the same `.tcbak` twice no longer duplicates SIP accounts
  (matched on username+domain+port+transport) or call history (matched on number+timestamp+type).
- **Room destructive migration scoped (HIGH, partial).** `fallbackToDestructiveMigration()` replaced
  by `fallbackToDestructiveMigrationFrom(1)` — only a schema-v1 database can be rebuilt destructively;
  v2→v3 uses the existing migration. A true `MIGRATION_1_2` still needs the v1 schema (see deferred).
- **Balance worker resilience (MEDIUM).** Each account/API is wrapped in `runCatching`; one failure
  no longer aborts the remaining balance refreshes.

### UI / i18n / build
- **Bangla translations (LOW).** All 30 missing strings added to `values-bn/strings.xml`.
- **Lint gate (MEDIUM).** `abortOnError = true`, `checkReleaseBuilds = true`; the 31 pre-existing
  errors were fixed (30 `MissingTranslation`, 1 `MissingPermission`).
- **IncomingCallActivity (LOW).** `collectAsStateWithLifecycle` everywhere; `BackHandler` minimises
  the call screen instead of finishing it while ringing.
- **MainActivity (LOW).** `historyInitialFilter`, `pendingLookupQuery`, `lastMicPromptCallId`,
  `askedLaunchSipPerms` now use `rememberSaveable`.
- **SIP action receiver (LOW).** Alerts/notification are cancelled only for `ACTION_ANSWER` /
  `ACTION_REJECT`, not for unrelated broadcasts.
- **Notification permission guards (LOW).** `SipForegroundService` "lines paused" notification and
  `CallbackReminderWorker` check `POST_NOTIFICATIONS` on Android 13+.

### Deferred (see BUGS.md → 1.3.6)
- `MIGRATION_1_2` (needs the v1 schema dump), full inbound SIP Digest authentication (product
  decision), `CAMERA` permission for the flash alert, permission rationale/settings fallback UX,
  `targetSdk 36`, and all device-dependent checks.

---

## [1.3.4] — versionCode 23

Two release blockers fixed: the "App not installed as package conflicts" error and silent SIM call recordings.
`applicationId` is unchanged (`app.turnscalling.cyou`); `versionCode` 23 > 22; `versionName` 1.3.4.

### Install / signing
- **One signing config for debug and release.** Both build types use `signingConfigs.release`, which reads
  `keystore.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`) from the project root.
  No passwords are hardcoded in Gradle; env vars `KEYSTORE_PATH` / `STORE_PASSWORD` / `KEY_ALIAS` /
  `KEY_PASSWORD` remain as a CI fallback. Removed the old `debugConfig` keystore and any
  `applicationIdSuffix` so debug and release are interchangeable.
- **v1 + v2 + v3 signatures enabled.** `enableV1Signing/enableV2Signing/enableV3Signing = true`
  (v4 off). Because AGP skips the v1 JAR signature when `minSdk >= 24`, `build_release.sh` zipaligns
  and re-signs with `apksigner` using the same key, then runs `apksigner verify --verbose --print-certs`.
- **Version file no longer mutated by `assembleRelease`.** Removed the `finalizedBy(bumpAppVersion)`
  hook that rewrote `app/version.properties` after every build (which made a 1.3.3 tree report 1.3.4).
  `app/version.properties` is now `versionCode=23`, `1.3.4`. Use `:app:bumpAppVersion` explicitly.
- **Upgrade note:** builds 1.3.2/1.3.3 were signed with the debug key, so installing 1.3.4 over them
  still fails once with "package conflicts". Uninstall the old build once; all later updates signed
  with the same `my-upload-key.jks` install over the top.
- `keystore.properties`, `*.jks`, `*.keystore` added to `.gitignore`; `keystore.properties.example`
  documents the expected keys.

### SIM (cellular) call recording — "no sound" fix
- **Root cause:** 1.3.3 opened the first `AudioRecord` that reported `STATE_INITIALIZED`
  (`VOICE_RECOGNITION` → `MIC` → `VOICE_COMMUNICATION`, 16 kHz) and wrote it to WAV without checking
  whether it delivered any samples. During a cellular call the modem owns the downlink, `VOICE_CALL`
  was never even attempted, and the allowed sources returned digital silence (or only the local
  microphone pointed at an earpiece the mic cannot hear) — so the file existed but had no far-end audio.
- **Fallback chain with verification** (`AudioSourceFallback`, `SimCallRecorder`):
  `VOICE_CALL` → `VOICE_DOWNLINK + VOICE_UPLINK` (two records mixed) → `VOICE_RECOGNITION` →
  `VOICE_COMMUNICATION` → `MIC`. Each attempt is opened, listened to for up to 2 s and kept only when
  peak amplitude ≥ 2; silent/refused sources are released and the next is tried. The pre-roll heard
  during verification is prepended to the file. Everything is logged under tag `TurnsRec`.
- **MIC fallback audio work** (`RecordingAudioRouter`): forces `MODE_IN_CALL` + speakerphone on
  (+ `setCommunicationDevice` on API 31), raises `STREAM_VOICE_CALL` to max, asks Telecom to route the
  call to the speaker (`InCallBridge`), disables AEC / NoiseSuppressor / AGC on the capture session,
  and restores mode/route/volume on stop.
- **Foreground service** (`RecordingForegroundService`, type `microphone|phoneCall`, persistent
  notification). `FOREGROUND_SERVICE_MICROPHONE` / `FOREGROUND_SERVICE_PHONE_CALL` were already declared
  in the manifest; the service is now registered with `foregroundServiceType="microphone|phoneCall"`.
  On service destroy / process kill the active capture is flushed synchronously (AudioRecord released,
  WAV header rewritten + fsync, vault row inserted).
- **OFFHOOK trigger** (`SimCallStateMonitor`): `TelephonyCallback` on API 31+ (legacy
  `PhoneStateListener` below), starts on `CALL_STATE_OFFHOOK` and stops on `IDLE`; never on `RINGING`.
  Acts as a fallback when Turns Calling is not the default dialer; `InCallBridge` still starts on
  `Call.STATE_ACTIVE` and the two are de-duplicated.
- **Settings:** new "Recording source (SIM calls)" choice — Auto / Force MIC + Speaker / Force
  VOICE_CALL — persisted in DataStore (and included in `.tcbak` backups), plus a **Test recording
  (5 s)** button that records with the live chain and plays the clip back.
- **One-time speakerphone dialog** explaining why the loudspeaker is needed.
- **Runtime permissions:** enabling SIM auto-record now requests `RECORD_AUDIO`, `READ_PHONE_STATE`,
  `READ_CALL_LOG` and (Android 13+) `POST_NOTIFICATIONS`; the call-state monitor re-registers when
  `READ_PHONE_STATE` is granted.
- **Battery / OEM reliability:** reliability guide is now OEM-specific for Xiaomi/Redmi (MIUI/HyperOS),
  Oppo/Realme/OnePlus (ColorOS), Vivo/iQOO and Samsung, with vendor autostart intents and the standard
  battery-optimisation exemption prompt.
- **Format:** lossless 16-bit PCM WAV, mono; 44.1 kHz preferred for MIC, 16 kHz for call sources, with
  16/8 kHz fallbacks.
- **Target SDK:** 35 (minSdk stays 24), compileSdk 36.
- **Honest limitation (also in README):** on stock non-rooted devices Android does not expose the
  cellular downlink. The MIC + loudspeaker path works on many phones but some ROMs (several
  Pixel/AOSP-derived Android 10+ builds, stricter on Android 14+) block or mute microphone capture
  during a cellular call. In that case the app reports the failure instead of saving silence, and no
  third-party app can capture the far end without root or system privileges.

---

## [1.3.3] — versionCode 22

Brand refresh: the launcher icon and the in-app logo now use the new "futuristic telecom connectivity"
emblem supplied by the product owner. No functional code touched.

- Regenerated every launcher density (`mdpi 48` … `xxxhdpi 192`) for both the square and the round
  icon: the artwork is trimmed to its circular bounds, masked with an anti-aliased circle and placed
  on the app's navy→cobalt gradient so there are no white corners on any launcher.
- Adaptive icon (Android 8+): `ic_launcher_background` is now a vector gradient that matches the
  emblem, and `ic_telecom_logo` is supplied per density (`66/99/132/198/264 px`) so the foreground
  layer stays sharp inside the 66dp safe zone.
- In-app brand logo (`turns_calling_brand_logo`, Dashboard / Settings / More hub) regenerated at
  `128…512 px` with a transparent background.
- Notification small icons keep using `@mipmap/ic_launcher`, so status-bar/alerts pick up the new mark
  automatically (monochrome tinting applies as before).

---

## [1.3.2] — versionCode 21

Redmi Note 12 (MIUI 14 / HyperOS) reliability pass. No behaviour removed; `applicationId`,
`minSdk`, `targetSdk`, Room schema and every DataStore key are unchanged.

### Added

- **`DeviceReliability`** (`core/util/DeviceReliability.kt`): detects Xiaomi/Redmi/POCO, reports the
  battery-optimisation state, and opens the vendor screens with guarded intents
  (`Autostart` → power keeper → app details fallback, so no `ActivityNotFoundException` on ROMs
  where the component moved).
- **"Background reliability (Xiaomi/Redmi)"** entry in Settings with a dialog that links straight to
  *Allow background* (battery exemption) and *Autostart settings*, plus the two steps that have no
  intent — the recents padlock and "display pop-up windows while running in background".
- `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` manifest permission (only used to open the system dialog).

### Why this matters on this device

MIUI/HyperOS freezes non-exempt apps, so on a Redmi Note 12 the SIP registration shell was killed a
few minutes after the screen went off — calls stopped ringing and auto-record never ran. Nothing in
the app could fix that from code alone; the user must grant the exemption, and the app now asks for it
in the right place instead of failing silently.

### Added — in-call voice changer for both call types

- The in-call voice picker was rendered only `if (session.isSip)`, so a cellular call had no voice
  option at all. It is now shown for **every** active call.
- **SIP/VoIP:** unchanged and live — the preset is applied to the captured PCM before µ-law/A-law
  encoding, so the other party hears the changed voice in real time.
- **SIM:** the preset is applied to the captured audio on its way into the recording
  (`SimCallRecorder` → `VoiceChanger` at the negotiated 16 kHz/8 kHz rate), so the saved vault file has
  the effect. The live uplink is **not** modified: Android exposes no API for a third-party app to
  inject audio into a cellular call (that needs root or a system-signed dialer), and the UI says so
  instead of pretending otherwise (`voice_changer_sim_hint`, EN + BN).
- The selection is remembered per call and re-applied by both paths
  (`SipProtocolEngine.setVoiceProfile` + `InCallBridge.setVoiceProfile`).

### Documentation

- Added `MANUAL_TEST_CHECKLIST_1.3.2.md` with device-specific steps for Android 13/14/15 and MIUI/HyperOS.
- Bangla strings added for the new entry and dialog.

---

## [1.3.1] — versionCode 20

Bug-fix release for the two user reports: **"auto call recording does nothing"** and **"the app
closes around calls"**. No feature removed; `applicationId`, `minSdk`, `targetSdk`, Room schema and
every existing DataStore key are unchanged (recordings, settings and backups survive the update).

### Critical — recording never started (auto-record)

- **Auto-record lived in the UI layer.** `TurnsViewModel.kt` only fired when its collector was alive
  **and** `call.isSip` **and** `state == ACTIVE`. A call answered from the notification,
  from `IncomingCallActivity`, or with the UI closed/killed was never recorded.
  *Fixed:* the decision moved into `SipProtocolEngine` (`AutoRecordCoordinator` +
  `_activeCall` collector). It now starts on every activation path (incoming 200 OK, outgoing 200 OK,
  delayed-offer ACK) with or without the UI, and is idempotent per call id.
- **Duplicate trigger in the ViewModel** (`TurnsViewModel.kt` ~L379-391) would have double-started
  the recorder once the engine also did it (truncating the file). Removed; `lastAutoRecordedCallId`
  is gone.
- **`SipProtocolEngine.toggleCallRecording()` ran `RandomAccessFile` on the caller thread with no
  error handling** — a full disk or a revoked permission crashed the process. It now returns
  `Boolean`, runs on `Dispatchers.IO`, and never throws.
- **`cleanupCallState()` called `rtpAudioEngine.stopAll()`, which closed the WAV and discarded the
  handle**, so a call that ended via BYE while recording produced no file and no vault row. The
  recording is now detached before teardown and finalised on IO (`finaliseRecordingForTeardown`).

### Added — cellular (SIM) auto-record, best effort

- **New `SimCallRecorder`** (`core/recording/SimCallRecorder.kt`) captures SIM calls with
  `AudioRecord`, trying `VOICE_RECOGNITION` → `MIC` → `VOICE_COMMUNICATION` at 16 kHz then 8 kHz.
  Android does not expose the cellular downlink to third-party apps and blocks `VOICE_CALL` /
  `VOICE_DOWNLINK`, so this is honest best effort: **your voice always, the other party only when the
  call is on speaker (or the device mixes audio acoustically)**. No accessibility abuse, no root, no
  hidden APIs.
- `InCallBridge` starts it when a Telecom call reaches `STATE_ACTIVE` (works with the UI closed),
  stops and indexes it on `DISCONNECTED`/`onCallRemoved`, and sets `ActiveCallSession.isRecording`
  from the real recorder state instead of the previous hard-coded `false`.
- Recordings go to the same vault with `callSource = "SIM"`.
- Optional `Switch SIM calls to speaker while recording` (`auto_record_sim_speaker`, default off) asks
  Telecom for `ROUTE_SPEAKER`; never forced.
- If a device refuses all sources, the user gets **one** in-app notice + one notification, the switch
  state is accurate, and the call continues.

### Changed — settings UI

- Renamed **"Auto-Record SIP VoIP Calls"** to **"Auto-Record Calls"**, split into:
  `Auto-record VoIP/SIP calls` (`auto_record_sip`, **unchanged key**) and
  `Auto-record SIM calls (best effort)` (`auto_record_sim`, new), plus the honesty hint
  "May capture only your voice unless speaker is on on some devices".
- Bangla strings added for every new label/dialog (`values-bn/strings.xml`).
- Turning either switch **ON** now: shows the recording-consent dialog if
  `recordingConsentAccepted == false` (with the "laws vary / you must obtain consent" notice), then
  requests `RECORD_AUDIO`; **if the permission is denied the switch is forced back OFF** with an
  explanation instead of silently never recording.
- `BackupRepository` writes/restores `autoRecordSimCalls` + `autoRecordSimSpeaker` and still uses the
  legacy `autoRecordSipCalls` field, so pre-1.3.1 `.tcbak` files restore correctly.

### Fixed — crash safety of the recording path

- **New `WavFileWriter`** writes a *valid* 44-byte header at start (previously 44 zero bytes), refreshes
  it with the real data length every 5 s and on stop, `fd.sync()`s each refresh, and closes with a
  final header. An interrupted recording is now playable instead of a zeroed stub.
- Every `startRecording`/`stopRecording`/save call is wrapped in `runCatching` with logging; failures
  set `isRecording = false`, post a non-crashing notification, and let the call continue.
- Guards for **double start** (the previous file is closed, never truncated silently),
  **stop without start** (no-op) and **stop during teardown**.
- `RecordingVaultManager` and `RtpAudioEngine` scopes now carry `CoroutineExceptionHandler`s.

### Fixed — "app closes around calls"

- **`SipForegroundService` had no `onTimeout()`** while registering as `dataSync`, which Android 15+
  caps and then kills the process for (**BUGS.md C3**). Added
  `onTimeout(startId, fgsType)`: with a live call it re-promotes to `phoneCall|microphone`, otherwise
  it stops cleanly and posts a "SIP lines paused" notification.
- **Foreground type re-chosen per situation**: idle shell = `specialUse` (declared subtype in the
  manifest, not time-capped) on Android 14+, `dataSync` only on Android 11–13 where it is not capped;
  an active call adds `phoneCall|microphone` (permission-checked). `startForeground` now degrades
  (typed → microphone-only → untyped) instead of throwing.
- **Re-promotion on call start**: `SipForegroundService.promoteForActiveCall()` is called when a call
  becomes ACTIVE and when recording starts, so the MICROPHONE type is declared before the mic is used
  in the background (Android 14+ otherwise silences/blocks it).
- **`ForegroundServiceStartNotAllowedException`** (and siblings) are caught in
  `SipForegroundService.startService()`/`promoteForActiveCall()`; the app no longer crashes when the
  service is started from the background and falls back to a high-priority notification.
- Manifest: `foregroundServiceType="phoneCall|microphone|dataSync|specialUse"`,
  `FOREGROUND_SERVICE_SPECIAL_USE` permission and the `PROPERTY_SPECIAL_USE_FGS_SUBTYPE` property.

### Added — diagnostics

- **`CrashLogger`** (`core/util/CrashLogger.kt`): `Thread.setDefaultUncaughtExceptionHandler` writes
  app version, Android API/release, device model, thread and stack trace to `filesDir/crash_logs/`,
  keeps the last 10, redacts phone numbers / SIP URIs / credentials, then **delegates to the previous
  handler** so the platform behaviour is unchanged.
- **"Share crash log"** button in Settings (privacy card) using the existing FileProvider; it reports
  "No crash log found" instead of failing silently.
- **Orphan recording recovery** (`core/recording/RecordingRecovery.kt`) runs at app start: scans
  `filesDir/recordings/*.wav`, repairs headers from the real file size and inserts missing rows into
  the vault (this is what makes 1.3.0's interrupted files appear again).

### Fixed — general crash sweep

- `InCallBridge` scope: `Dispatchers.Main.immediate` + `CoroutineExceptionHandler`; SIM capture runs
  entirely inside `runCatching` so a Telecom callback can never throw.
- `SipProtocolEngine` calls `SipForegroundService.promoteForActiveCall` inside `runCatching`-guarded
  paths; all new file I/O is on `Dispatchers.IO`.
- `RecordingVaultManager` playback ticker and `RtpAudioEngine` jobs already guarded; both now report
  uncaught failures to logcat instead of killing the scope silently.

### Tests

- New `app/src/test/java/app/turnscalling/CallRecordingTests.kt` — 17 cases covering: auto-record
  fires once per call (repeated ACTIVE transitions), disabled switch, missing permission, throwing
  recorder, unreadable settings, `startRecording` failure returning `false` without throwing,
  stop-without-start, double start, provisional WAV header, interrupted-file header, header repair
  from file size, repair of a damaged rate, and `auto_record_sip` migration/backup key compatibility.
- Full suite (`./gradlew :app:testDebugUnitTest`) green.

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
