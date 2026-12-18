# Turns Calling

**Turns Calling** is a native Kotlin & Jetpack Compose Android unified calling application combining Dual SIM cellular calling, multi-account RFC 3261 SIP/VoIP calling, live SIP balance integration, Dual SIM SMS & RFC 3428 SIP messaging, a local call recording vault, AES-256-GCM encrypted Google Drive & `.tcbak` backup/restore, Bangla (`বাংলা`) & English localization, and verified HTTPS in-app updates.

## Architecture
- **UI**: Jetpack Compose + Material 3 (`TurnsCallingTheme`, System/Dark/Light + Dynamic Colors, adaptive `NavigationBar` / `NavigationRail`, bundled `Space Grotesk`, `Plus Jakarta Sans`, `JetBrains Mono` typography).
- **Telephony & Telecom**: `SubscriptionManager` + `TelecomManager` (`DualSimManager`), self-managed `TurnsConnectionService` (`ConnectionService`), `SmsManager` per subscription ID (`SmsStatusReceiver`).
- **SIP / VoIP Engine**: Pure-Kotlin RFC 3261 SIP stack (`SipProtocolEngine`, `SipMessageCodec`) supporting UDP, TCP, and TLS transports, RFC 2617 MD5 Digest Authentication, SDP Offer/Answer, G.711 PCMU/PCMA RTP audio streaming (`RtpAudioEngine`), RFC 2833 + SIP `INFO` DTMF, Hold/Resume, Bluetooth/Speaker audio routing, and `SipForegroundService` + `IncomingCallActivity`.
- **Storage & Security**: Room Database (`TurnsDatabase`), DataStore Preferences (`SettingsDataStore`), Android Keystore AES-256-GCM credential encryption & PBKDF2 `.tcbak` archive encryption (`KeystoreCryptoManager`), HTTPS URL/input validation (`InputValidator`).
- **Cloud Backup & Push**: Jetpack Credential Manager Google Sign-In, Google Drive REST v3 `appDataFolder` backup/restore (`GoogleDriveBackupApi`), `WorkManager` periodic workers (`BalanceRefreshWorker`, `AutoBackupWorker`), and `TurnsFirebaseMessagingService` for FCM push wake-up.

## Configuration Requirements
1. **Google Sign-In & Drive Backup**: Configure your Google Cloud OAuth 2.0 Web Client ID (`GOOGLE_WEB_CLIENT_ID`) in AI Studio Secrets or `.env` (never commit secrets), and enable the Google Drive API in your Google Cloud Console project with Android package `com.aistudio.turnscalling.vxkrmz` + SHA-1 fingerprint.
2. **Firebase Cloud Messaging (Optional)**: Place your `google-services.json` inside `app/` to enable FCM background SIP wake-up pushes. Without `google-services.json`, direct persistent SIP registration via `SipForegroundService` remains operational.
3. **Live SIP Balance API**: Configure per-account HTTPS balance URL, optional Bearer token, and JSON field path inside the SIP Account editor.
4. **Google Play updates**: The Play-oriented build does not self-install APK updates and does not declare `REQUEST_INSTALL_PACKAGES`. Publish version **v1.3.0** through Google Play Console using a signed Android App Bundle (AAB) or a locally signed release APK for testing.

## Platform & Hardware Limitations
- **Dual SIM Calling & SMS**: Physical dual SIM slots, carrier names, and cellular SMS require a real Android device with active SIM cards and granted Phone/SMS permissions.
- **Call Recording**: Android restricts two-way PSTN cellular call recording at the OS level; Turns Calling supports real two-way audio recording on VoIP/SIP calls (`.wav`), local voice notes (`.m4a`) and best-effort SIM call capture (see *SIM (cellular) call recording* below for what works, and what cannot work without root).

## Signing & building (1.3.4+)

One key signs **both** debug and release builds — there is no `applicationIdSuffix` and no separate
debug keystore — so debug and release APKs install over each other.

1. Put your upload keystore at `my-upload-key.jks` in the project root (alias `upload`).
2. Copy `keystore.properties.example` to `keystore.properties` and fill in `storeFile`,
   `storePassword`, `keyAlias`, `keyPassword`. `keystore.properties` and `*.jks` are in `.gitignore`;
   **no password is stored in `app/build.gradle.kts`** (environment variables `KEYSTORE_PATH`,
   `STORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD` are still accepted as a CI fallback).
3. Build:

```bash
./build_release.sh          # assembleRelease → zipalign → apksigner (v1+v2+v3) → verify
# or
ANDROID_HOME=/path/to/sdk ./gradlew :app:assembleRelease
```

`app/build.gradle.kts` enables v1 + v2 + v3 signing. AGP ignores `enableV1Signing` when
`minSdk >= 24`, so `build_release.sh` re-signs the aligned APK with `apksigner` using the same key to
add the JAR (v1) signature next to v2 and v3. The certificate SHA-256 is printed by the script and
recorded in `SIGNING.md`; it is identical for every build made with that keystore.

### Upgrading from 1.3.2 / 1.3.3 (debug-signed)

`applicationId` is unchanged (`app.turnscalling.cyou`) and `versionCode` is 23 (> 22). The old
1.3.2/1.3.3 test build was signed with the debug key, which has a different certificate from
`my-upload-key.jks`. Android therefore refuses to install 1.3.4 over it with
*"App not installed as package conflicts with an existing package"*. **Uninstall the old build
once**, install 1.3.4, and every later release signed with the same `my-upload-key.jks` updates over
the top normally.

### Version

`app/version.properties` is the single source of truth: `versionCode=24`, `1.3.5`. The old
`assembleRelease.finalizedBy(bumpAppVersion)` hook was removed because it rewrote the file *after*
the build, so the source tree no longer described the APK that had just been produced. Run
`./gradlew :app:bumpAppVersion` explicitly when preparing the next release.

## SIM (cellular) call recording — what 1.3.4 actually does

**Honest summary:** Android does not expose the cellular voice stream to third-party apps. On a
stock, non-rooted phone there is **no guaranteed way** to record both sides of a SIM call. 1.3.4
does the best that is technically possible without root, verifies that it captured sound instead of
writing a silent file, and tells you when the ROM blocks it.

### Audio source fallback chain (in order)

Each source is opened, listened to for up to **2 seconds** and kept only when its peak amplitude is
non-zero. Silent or refused sources are released and the next one is tried. The audio heard during
verification is written to the file, so the start of the call is not lost.

| # | Source | Who can use it | What it captures |
|---|--------|----------------|------------------|
| 1 | `VOICE_CALL` | Rooted, system-signed or privileged apps only. Refused (`SecurityException`) or silent on stock Android. | Clean two-way uplink + downlink from the modem HAL. |
| 2 | `VOICE_DOWNLINK` + `VOICE_UPLINK` (two `AudioRecord`s mixed) | Normally also system-only; a few OEM ROMs allow one leg. | Downlink and/or uplink. |
| 3 | `VOICE_RECOGNITION` | Public. | Some OEMs route it through call audio; otherwise mic only. |
| 4 | `VOICE_COMMUNICATION` | Public. | Call-tuned mic path; often processed for voice-call quality. |
| 5 | `MIC` | Public. | Microphone only → **needs speakerphone** to hear the far end. |

When the chain falls back to `MIC` the app automatically:

- sets `AudioManager.setMode(MODE_IN_CALL)`, `setSpeakerphoneOn(true)` and (API 31+)
  `setCommunicationDevice(builtin speaker)`, and asks Telecom (`InCallService.setAudioRoute`) to
  route the call to the loudspeaker;
- raises `STREAM_VOICE_CALL` to its maximum;
- disables `AcousticEchoCanceler`, `NoiseSuppressor` and `AutomaticGainControl` on the capture
  session (they cancel the loudspeaker playback the mic is trying to record);
- restores the previous mode / route / volume when recording stops or the call ends.

A one-time dialog explains that speakerphone is required; the preference **Settings → Recording
source (SIM calls)** offers `Auto`, `Force MIC + Speaker` and `Force VOICE_CALL`. **Test
recording (5 s)** records with the same chain and plays the clip back.

**New in 1.3.5:** Settings also offers **Record which SIM calls** (`All calls` / `Incoming only` /
`Outgoing only`) and **Auto-delete recordings** (`Never` / `7` / `30` / `90` days). Retention is
enforced at app start and immediately on change by `RecordingRetentionCleaner` (vault row + file;
only paths inside the app's private `filesDir` are deleted), and the current vault count/size is
shown under the selector. Both preferences are stored in DataStore and included in `.tcbak` backups.

### What is guaranteed, and what is not

| Situation | Result |
|-----------|--------|
| Rooted / system ROM, `VOICE_CALL` allowed | Both sides, clean, speaker not needed. |
| Stock non-rooted phone, loudspeaker path allowed | Both sides acoustically (your voice + far end via speaker). Echo/room noise present; you cannot hold the phone to your ear while recording. |
| Stock Android / OEM ROM that mutes or blocks the microphone during a cellular call (common on Android 10+ on several Google/Pixel and AOSP-derived builds, and enforced more strictly on Android 14+) | **No third-party app can capture the far end.** The chain detects silence and fails honestly (`TurnsRec` log + user message) instead of saving an empty file. Fixing this needs root or a system/privileged app — it is a platform restriction, not a bug in this app. |
| Screen locked / app in background | Recording runs in a foreground service (`microphone` + `phoneCall` types) with a persistent notification, started from the OFFHOOK call-state callback (never from RINGING). Battery-optimisation exemption and OEM autostart guidance are provided under **Settings → Battery & background reliability** (Xiaomi/Redmi, Oppo/Realme/OnePlus, Vivo/iQOO, Samsung). On ROMs that still deny background microphone access, recording starts only after the call UI is visible. |

Recording format: 16-bit PCM WAV (lossless), mono, preferring 44.1 kHz for `MIC` and 16 kHz for
call sources, falling back to 16 kHz / 8 kHz. Files live in app-private storage
(`filesDir/recordings`, indexed in the Recordings Vault) so no storage permission is needed on any
API level — MediaStore/scoped storage is not involved and nothing is written to shared storage.

Permissions requested at runtime when SIM auto-record is enabled: `RECORD_AUDIO`,
`READ_PHONE_STATE`, `READ_CALL_LOG`, and `POST_NOTIFICATIONS` on Android 13+. The foreground service
declares `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MICROPHONE` and `FOREGROUND_SERVICE_PHONE_CALL`
(Android 14+), plus `MANAGE_OWN_CALLS` for the `phoneCall` type. `minSdk` is 24; `targetSdk` is 35
(compatible with Android 10 through 15+).

Logcat: filter `adb logcat -s TurnsRec` for chosen source, start result, peak amplitude, fallback
transitions, foreground-service type result and errors.

## Building & Testing

```bash
ANDROID_HOME=/path/to/sdk ./gradlew :app:assembleDebug
ANDROID_HOME=/path/to/sdk ./gradlew :app:testDebugUnitTest
```

