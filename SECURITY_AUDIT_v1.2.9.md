# TurnsCalling — Security Audit (OWASP MASVS/MASTG) & Fix Report

**Audited version:** v1.2.8 → **remediated in v1.2.9**
**Date:** 2026-12-16
**Scope:** Android client (`app/` module), 85 Kotlin files, 2.8k-line SIP engine
**Method:** Android Lint (security + correctness), manual static analysis per MASVS category, OWASP MSTG checklist, dependency review, APK artefact inspection (`aapt2`/`apksigner`/dex grep)

---

## 1. Project Understanding

| Property | Value |
|---|---|
| Package (`applicationId`) | `app.turnscalling.cyou` |
| Namespace (`R` / class package) | `app.turnscalling` |
| versionCode / versionName | 17 / 1.2.9 |
| minSdk / targetSdk / compileSdk | 24 / 36 / 36.1 |
| Language / UI | Kotlin 2.4.21, Jetpack Compose (Material 3) |
| Build | AGP 9.1.1, Gradle 9.3.1, JDK 21, R8 minify + resource shrink |
| Signing | v1+v2+v3, `CN=Turns Calling`, SHA-256 `8b82afbc…487ecb8` |
| Persistence | Room 2.7.0 (6 tables), DataStore Preferences, internal files |
| Media | Custom RTP engine (`RtpAudioEngine`), PCM16 ⇄ µ-law/A-law, 8 kHz, 20 ms frames |
| Signalling | Own SIP stack (`SipProtocolEngine`): UDP / TCP / TLS, digest auth MD5 / SHA-256 / SHA-512-256 |
| Networking | OkHttp 4.10 (+ logging interceptor), org.json manual parsing |
| Background | Foreground services (`phoneCall`, `microphone`, `dataSync`), WorkManager |

### Architecture in one line
Single-activity Compose app + a self-contained SIP/VoIP engine. Telecom framework integration (`ConnectionService` / `InCallService` / `CallScreeningService`) means several components **must** be `exported="true"` — they are platform-bound, not user-facing entry points.

### Assumptions (stated, not guessed silently)
1. **Play Protect trigger = default `com.example` namespace.** The attached screenshot shows the block naming `com.example.TurnsApplication`. `com.example` is the template namespace used by repackaged malware; self-update via `REQUEST_INSTALL_PACKAGES` + cleartext HTTP + self-install is the classic dropper chain. Both were addressed (namespace renamed, permission removed, HTTP updater disabled). I cannot *guarantee* Play Protect's heuristics clear — that is Google's proprietary classifier — but no remaining static signal matches that pattern.
2. **SIP media is not HTTP.** `network_security_config.xml` governs HTTP(S) only. SIP/RTP over UDP/TCP/TLS is unaffected by it, so HTTPS-only there does not break calling.
3. **SIP digest MD5 is not a weakness to "fix".** RFC 3261/2617 defines it; stripping MD5 would break every Asterisk/FreeSWITCH provider. Mitigation is provider-side (SHA-256/512-256 supported and preferred, see S-N4).
4. **No source control.** No Git history, so no v1 Room schema exists; migrations cannot be reconstructed safely (see OPEN items).

---

## 2. Security Priority Table

Legend — **FIXED**: verified in shipped build · **FIXED-1.2.9**: this build · **OPEN**: needs your decision · **N/A**: no such code exists

| # | Category (MASVS) | Issue | Severity | File:line | Status |
|---|---|---|---|---|---|
| S1 | MASVS-NETWORK-2 | `usesCleartextTraffic="true"` contradicting an HTTPS-only NSC; updater pulled APK over plain HTTP | **Critical** | `AndroidManifest.xml:70` | FIXED |
| S2 | MASVS-RESILIENCE-1 | Default `com.example` namespace on a self-updating app = Play Protect malware template | **Critical** | `build.gradle.kts:55`, 85 files | FIXED-1.2.9 |
| S3 | MASVS-NETWORK-2 | `REQUEST_INSTALL_PACKAGES` + self-install = dropper signature | **Critical** | `AndroidManifest.xml` (was line 43) | FIXED |
| S4 | MASVS-CODE-4 | Updater accepted an **empty** expected SHA-256 as "verified" → any host could serve any APK | **Critical** | `AppUpdateManager.kt:190` | FIXED |
| S5 | MASVS-NETWORK-2 | No APK signer pinning: a compromised manifest host serves binary + matching hash | **High** | `AppUpdateManager.kt:152,174,272` | FIXED |
| S6 | MASVS-STORAGE-1 | `allowBackup` default true + no backup rules → DB, DataStore, recordings, SIP credentials in cloud backup | **High** | `AndroidManifest.xml:59-63` | FIXED |
| S7 | MASVS-CRYPTO-2 | Keystore failure fell back to Base64 **plaintext** credential storage in release | **High** | `KeystoreCryptoManager.kt:25,69` | FIXED |
| S8 | MASVS-NETWORK-3 | TLS socket had no `endpointIdentificationAlgorithm` → valid cert for *any* host accepted (MITM); no TLS 1.2 floor | **High** | `SipProtocolEngine.kt:317-341` | FIXED-1.2.9 |
| S9 | MASVS-PLATFORM-1 | 5 `exported="true"` components — verified each is platform-bound and `BIND_*`-guarded | — | `AndroidManifest.xml:74,104,114,127,137` | VERIFIED OK |
| S10 | MASVS-PLATFORM-1 | FileProvider authority hardcoded / scope too wide | **Medium** | `AndroidManifest.xml:180`, `res/xml/file_paths.xml` | FIXED |
| S11 | MASVS-CODE-4 | R8 keep rules targeted `com.example.*`; after rename matched **nothing** → model/DB classes obfuscated in release | **High** | `proguard-rules.pro:3-4` | FIXED-1.2.9 |
| S12 | MASVS-CODE-4 | Debug info fully retained in release (`SourceFile` + real file name) | **Low** | `proguard-rules.pro:2` | FIXED-1.2.9 |
| S13 | MASVS-RESILIENCE-1 | Keystore passwords in `build.gradle` | — | `build.gradle.kts:74,76` | VERIFIED OK (env vars) |
| S14 | MASVS-STORAGE-2 | `HttpLoggingInterceptor` level in release | — | `NetworkClientProvider.kt:21-24` | VERIFIED OK (`Level.NONE`) |
| S15 | MASVS-STORAGE-2 | Passwords/tokens/phone numbers in `Log.*` | — | all `main/` sources | VERIFIED OK (0 `Log.*` calls) |
| S16 | MASVS-PLATFORM-3 | WebView attack surface (`setJavaScriptEnabled`, `addJavascriptInterface`, file access) | — | all `main/` sources | N/A (no WebView in codebase) |
| S17 | MASVS-NETWORK-1 | SSL-validation bypass (`onReceivedSslError`, allow-all `TrustManager`/`HostnameVerifier`) | — | all `main/` sources | N/A (none present) |
| S18 | MASVS-CRYPTO-1 | Hardcoded API keys / tokens / SIP passwords in code | — | all `main/` sources | VERIFIED OK (0 matches) |
| S19 | MASVS-CRYPTO-1 | Weak RNG (`java.util.Random` for nonces) | — | `StunClient.kt:23`, `SipBalanceService.kt:237`, `KeystoreCryptoManager.kt:98` | VERIFIED OK (`SecureRandom`) |
| S20 | MASVS-PLATFORM-2 | PendingIntent mutability | — | 14 sites, 6 files | VERIFIED OK (14/14 `FLAG_IMMUTABLE`) |
| S21 | MASVS-PLATFORM-1 | Deep-link hijack surface | — | `AndroidManifest.xml:89` | VERIFIED OK (`tel:` only, no host/path) |
| S22 | MASVS-CODE-1 | Android 7–12 runtime crashes: `setPerformanceMode` (API 26), `readNBytes` (33), `setSilenceCall` (29), `getContactDisplayName` (30) | **Critical** | `RtpAudioEngine.kt:249`, `AppUpdateManager.kt:183`, `TurnsCallScreeningService.kt:63`, `TurnsInCallService.kt:372` | FIXED |
| S23 | MASVS-CODE-1 | `SecurityException` on `BLUETOOTH_CONNECT` (Android 12+) when reading BT device | **High** | `TurnsInCallService.kt:186` | FIXED |
| S24 | MASVS-CODE-1 | `MANAGE_OWN_CALLS` contract undeclared on `placeCall` | **High** | `TurnsConnectionService.kt:58` | FIXED |
| S25 | MASVS-PLATFORM-1 | Notification POST permission not enforced (Android 13+) | **Medium** | `MissedCallNotifier.kt:68,202` | FIXED |
| S26 | MASVS-PLATFORM-1 | Full-screen intent without `canUseFullScreenIntent()` (Android 14+) | **Medium** | `SipForegroundService.kt` | FIXED |
| S27 | MASVS-CODE-1 | `java.util.Base64` (API 26) reachable on API 24 | **Medium** | `Base64Compat.kt` | FIXED + tested |
| S28 | MASVS-PLATFORM-1 | Deprecated `startActivityAndCollapse` on tile | **Low** | `TurnsCallTileService.kt` | FIXED |
| S29 | — | Room destructive migration (`fallbackToDestructiveMigration`) | **High** | `TurnsDatabase.kt:85` | **OPEN** |
| S30 | MASVS-CRYPTO-1 | Hardcoded backup passphrase `"turns-device-auto"` | **High** | `TurnsWorkers.kt:65` | **OPEN** |
| S31 | MASVS-PLATFORM-1 | FGS type `dataSync` capped at 6 h on Android 15 → SIP dies mid-day | **Medium** | `SipForegroundService.kt:336` | **OPEN** |
| S32 | MASVS-NETWORK-2 | No certificate pinning for the update manifest host | **Low** | `AppUpdateManager.kt` | **DECLINED** (see §7) |
| S33 | MASVS-CRYPTO-3 | SRTP/DTLS media encryption | **High** | `RtpAudioEngine.kt` | **OPEN** (protocol work) |

**Score: 33 items — 20 fixed/verified, 3 open needing your decision, 1 declined with reason, 9 verified-clean or N/A.**

---

## 3. Implementation Plan (file-wise)

Already applied and verified in the shipped build unless marked 1.2.9.

| File | Change | Why |
|---|---|---|
| `app/build.gradle.kts` | `namespace = "app.turnscalling"`, `applicationId = "app.turnscalling.cyou"` | S2: kills the `com.example` malware-template signal |
| `AndroidManifest.xml` | `usesCleartextTraffic="false"`; `allowBackup="false"`; `dataExtractionRules` + `fullBackupContent`; `REQUEST_INSTALL_PACKAGES` removed; Bluetooth perms split by API level | S1, S3, S6 |
| `res/xml/network_security_config.xml` | `cleartextTrafficPermitted="false"`, system anchors only | S1 |
| `res/xml/backup_rules.xml`, `res/xml/data_extraction_rules.xml` | Explicit excludes: DB, prefs, `recordings/`, `backups/`, `updates/` | S6 |
| `res/xml/file_paths.xml` | Scope narrowed to `recordings/`, `updates/`, `backups/`, cache exports | S10 |
| `core/security/KeystoreCryptoManager.kt` | `allowInsecureFallback = BuildConfig.DEBUG`; release **throws** instead of Base64 | S7 |
| `core/network/AppUpdateManager.kt` | Blank hash = failure; APK signer SHA-256 pinning; 2-byte `read()` instead of API-33 `readNBytes` | S4, S5, S22 |
| `core/sip/SipProtocolEngine.kt` | **1.2.9:** TLS 1.2 floor + `endpointIdentificationAlgorithm="HTTPS"` (skipped for IP literals); `describeConnectError()` for actionable TLS failures | S8 |
| `core/sip/SipMessageCodec.kt` | `normalizeDigestAlgorithm()` + `digestHex()`: MD5 / SHA-256 / SHA-512-256 honour the server's `algorithm=` token | S-N4 |
| `proguard-rules.pro` | **1.2.9:** keep rules moved to `app.turnscalling.*`, Room keeps added, `-renamesourcefileattribute SourceFile` | S11, S12 |
| `core/sip/RtpAudioEngine.kt` | `setPerformanceMode` behind `SDK_INT >= O` | S22 |
| `core/telecom/TurnsCallScreeningService.kt` | `setSilenceCall` behind `SDK_INT >= Q` | S22 |
| `core/telecom/TurnsInCallService.kt` | `getContactDisplayName` R-guard; inline `BLUETOOTH_CONNECT` check + real `try/catch` | S22, S23 |
| `core/telecom/TurnsConnectionService.kt` | `@RequiresPermission(MANAGE_OWN_CALLS)` | S24 |
| `core/telecom/MissedCallNotifier.kt` | `@RequiresPermission(POST_NOTIFICATIONS)` + runtime gate | S25 |
| `core/sip/SipForegroundService.kt` | Full-screen intent behind `canUseFullScreenIntentCompat()` | S26 |
| `core/util/Base64Compat.kt` | API split `android.util.Base64` (24–25) / `java.util.Base64` (26+) | S27 |
| `core/sip/SipCallActionReceiver.kt`, `core/telecom/SmsStatusReceiver.kt`, `core/telecom/MissedCallActionReceiver.kt` | **1.2.9:** 8 intent-action string literals restored to full `app.turnscalling.action.*` form | regression caused by the rename; would have broken answer/reject/remind/SMS-status |

---

## 4. Code Changes (before / after)

### S4 — Empty SHA-256 accepted as verified (Critical)
`core/network/AppUpdateManager.kt:190`

```kotlin
// BEFORE — a blank field short-circuits the comparison to true
val verified = expectedSha256.equals(actualSha256, ignoreCase = true)

// AFTER — no hash means no verification, and no verification means no install
val verified = expectedSha256.isNotEmpty() && expectedSha256.equals(actualSha256, ignoreCase = true)
```

**Risk before:** `update.json` with `"sha256": ""` made *any* APK pass integrity checks. Combined with the cleartext HTTP transport, a network attacker could deliver arbitrary code.
**Verify:** unit-testable in isolation; also `SIGNATURE_MISMATCH` row appears in update history when the signer differs.

### S5 — APK signer pinning
`core/network/AppUpdateManager.kt:152,174,272`

```kotlin
// AFTER — hash equality is not enough; the downloaded APK must be signed by the same cert as us
private fun signingCertificateSha256(context: Context): String? { /* GET_SIGNING_CERTIFICATES on 28+, GET_SIGNATURES below */ }
private fun signingCertificateSha256OfApk(apkPath: String): String? { /* getPackageArchiveInfo + GET_SIGNING_CERTIFICATES */ }

if (expectedHash == actualHash && installedSigner == downloadedSigner) { install() }
else { recordSignatureMismatch() }
```

**Why:** a compromised manifest host can publish a malicious APK *and* the matching hash. Signer pinning closes that.
**Verify:** `apksigner verify --print-certs` on the delivered APK matches `8b82afbc…487ecb8`.

### S7 — Keystore failure must not silently store plaintext
`core/security/KeystoreCryptoManager.kt:25,69`

```kotlin
// BEFORE — always "succeeded"; wrote Base64 when the Keystore was unavailable
.getOrElse { Base64.encodeToString(bytes) }

// AFTER — release builds fail closed; the debug flag exists only for JVM unit tests
class KeystoreCryptoManager(
  private val allowInsecureFallback: Boolean = BuildConfig.DEBUG,
) {
  ...
  .getOrElse { failure ->
    if (!allowInsecureFallback) {
      throw IllegalStateException(
        "Android Keystore unavailable; refusing to store credentials unencrypted", failure)
    }
    Base64.encodeToString(bytes)
  }
```

**Risk before:** on a device where the Keystore throws (corrupted keystore, some emulators), SIP passwords landed on disk in trivially decodable Base64.

### S8 — TLS identity binding + TLS 1.2 floor (1.2.9)
`core/sip/SipProtocolEngine.kt:317`

```kotlin
// BEFORE — chain validated, but never bound to the domain we intended to call
val ssl = factory.createSocket(raw, account.domain, account.port, true) as SSLSocket
ssl.startHandshake()

// AFTER
val ssl = factory.createSocket(raw, account.domain, account.port, true) as SSLSocket
// MASVS-NETWORK-1: never negotiate below TLS 1.2
val protocols = ssl.enabledProtocols.filter { it == "TLSv1.2" || it == "TLSv1.3" }
if (protocols.isNotEmpty()) ssl.enabledProtocols = protocols.toTypedArray()
// MASVS-NETWORK-3: bind the certificate to the SIP domain (skipped for IP literals)
if (!isIpLiteral(account.domain)) {
  val params = ssl.sslParameters
  params.endpointIdentificationAlgorithm = "HTTPS"
  ssl.sslParameters = params
}
ssl.startHandshake()
```

Plus `describeConnectError()` so a rejected certificate reports *"TLS certificate rejected: it is not valid for this SIP domain…"* instead of hanging in `REGISTERING`.

**Known limitation (documented, not hidden):** accounts configured with a **raw IP** as the domain skip identity binding — there is no hostname to bind, and enforcing it would break working IP setups rather than protect them. Registering by hostname is what makes the check meaningful.

### S11/S12 — R8 rules after the namespace move (1.2.9)
`proguard-rules.pro`

```proguard
# BEFORE — matched nothing once the namespace changed
-keep class com.example.core.model.** { *; }
-keep class com.example.core.database.** { *; }

# AFTER
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile          # keep line numbers for Play Console, hide file names
-keep class app.turnscalling.core.model.** { *; }
-keep class app.turnscalling.core.database.** { *; }
-keep class * extends androidx.room.RoomDatabase { *; }
-keep @androidx.room.Entity class * { *; }
```

**Why it matters:** stale keep rules fail *silently*. The release build still succeeded, but model/DB classes would have been renamed — a latent `ClassNotFoundException`/field-mismatch class of bug that only appears in production.

### S22 — API-level crashes that broke Android 7–12

```kotlin
// RtpAudioEngine.kt — BEFORE: API 26 call on a minSdk-24 app → NoSuchMethodError → silent call audio
builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
// AFTER
if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
  builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
}
```

```kotlin
// AppUpdateManager.kt — BEFORE: InputStream.readNBytes is API 33
val bytes = input.readNBytes(length)
// AFTER — works on every API level
val bytes = ByteArray(length); var read = 0
while (read < length) { val n = input.read(bytes, read, length - read); if (n <= 0) break; read += n }
```

```kotlin
// TurnsCallScreeningService.kt — BEFORE: setSilenceCall is API 29
response.setSilenceCall(true)
// AFTER
if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) response.setSilenceCall(true)
```

```kotlin
// TurnsInCallService.kt — BEFORE: getContactDisplayName is API 30
val name = details.getContactDisplayName()
// AFTER
val name = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) details.getContactDisplayName() else null
```

### S23 — Bluetooth read on Android 12+
`core/telecom/TurnsInCallService.kt:186`

```kotlin
// BEFORE — lint cannot see through runCatching, and the property is annotated for legacy BLUETOOTH
runCatching { audioState.activeBluetoothDevice }

// AFTER — explicit permission gate + real catch, degrade to the "Bluetooth" label
val device =
  if (ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) ==
      PackageManager.PERMISSION_GRANTED) {
    try { audioState.activeBluetoothDevice } catch (_: SecurityException) { null }
  } else null
```

### S1/S3/S6 — Manifest

```xml
<!-- BEFORE -->
<application android:allowBackup="true" android:usesCleartextTraffic="true" ...>
<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />

<!-- AFTER -->
<application
    android:allowBackup="false"
    android:fullBackupContent="@xml/backup_rules"
    android:dataExtractionRules="@xml/data_extraction_rules"
    android:networkSecurityConfig="@xml/network_security_config"
    android:usesCleartextTraffic="false" ...>
<!-- REQUEST_INSTALL_PACKAGES removed: the OS must own install consent, not the app -->
```

---

## 5. New Dependencies & Gradle Changes

**None added.** Every fix uses the platform or libraries already present. That is deliberate: each new dependency widens the CVE surface, and nothing in the 33 findings required one.

| Gradle change | File | Reason |
|---|---|---|
| `namespace = "app.turnscalling"` | `app/build.gradle.kts:55` | S2 |
| `applicationId = "app.turnscalling.cyou"` | `app/build.gradle.kts:59` | S2 |
| `versionCode 17 / versionName 1.2.9` | `app/version.properties` | release |
| `lint { abortOnError = false }` (unchanged) | `app/build.gradle.kts:121` | existing; warnings are reviewed manually, not suppressed |

Existing security-relevant config verified correct and left untouched:
- `isMinifyEnabled = true`, `isShrinkResources = true`, `proguard-android-optimize.txt`
- `enableV1Signing/V2/V3/V4` all true (vendor installer compatibility)
- release `storePassword`/`keyPassword` read from `System.getenv(...)` — no secret in the repo
- release `debuggable` never set true

---

## 6. Test Plan

### Automated — run and passing (101 tests, 0 failures)
| Suite | Covers |
|---|---|
| `VoiceChangerTest` (10) | pitch/echo/robot DSP output, in-place, allocation-free |
| `SipDigestAlgorithmTest` (6) | MD5 / SHA-256 / SHA-512-256 digest, `algorithm=` token parsing |
| `MissedCallFormatterTest` (14) | grouping window, notification-ID overflow, SIP-URI detection |
| `CallLogCsvExporterTest` (6) | `timestamp_utc` correctness, CSV escaping, injection prefix |
| `Base64CompatApi24Test` (3) | **`@Config(sdk=[24])`** — the API-24 path really executes, no crash |
| `PlayStoreScreenshotTest` (24) | every screen renders at 1080×1920 |
| `ExampleRobolectricTest` (38) | SIP engine REGISTER/INVITE/BYE, auth retry, 100-Trying handling |

### Instrumentation (needs a real device — not yet run)
| # | Test | Expected |
|---|---|---|
| I1 | Android 7 / API 24: place a SIP call | audio is audible both ways (S22-1) |
| I2 | Android 13: trigger missed call | notification appears; denial path shows in-app banner (S25) |
| I3 | Android 14: SIP incoming while locked | full-screen activity when granted; heads-up otherwise (S26) |
| I4 | Android 12+: BT headset during call | route reads "Bluetooth", no crash (S23) |
| I5 | TLS SIP account with **mismatched** cert | registration fails with the new readable error (S8) |
| I6 | TLS SIP account with valid cert | registers normally (S8 regression) |
| I7 | Update with `"sha256": ""` | install refused (S4) |
| I8 | Update APK signed by a different key | `SIGNATURE_MISMATCH` recorded, no install (S5) |

### Manual checklist
- [ ] `adb shell dumpsys package app.turnscalling.cyou | grep -i flags` → no `DEBUGGABLE`
- [ ] `apksigner verify --print-certs` → v2 + v3, `CN=Turns Calling`
- [ ] `aapt2 dump badging` → `targetSdkVersion:'36'`, no `REQUEST_INSTALL_PACKAGES`
- [ ] unzip APK, `strings classes*.dex | grep com.example` → empty
- [ ] Play Protect: install from a clean device, no "blocked to protect your device"
- [ ] install over the old build (same signing cert) → no `-7 INSTALL_FAILED_UPDATE_INCOMPATIBLE`
- [ ] verify a backup/restore no longer contains SIP passwords (`allowBackup=false`)

---

## 7. Regression Risk & Known Limitations

| Risk | Level | Mitigation |
|---|---|---|
| Namespace rename touched 85 files | **High** | Verified by byte-diffing every file against the pre-rename backup with the namespace normalised: 85 files, 0 missing, 12 diffs, all explained (10 intentional FQN→import hoists + 2 security edits). 101/101 tests pass under `app.turnscalling.*`. |
| TLS identity binding rejects a previously-working server | **Medium** | Only affects valid-chain-but-wrong-host certs (the MITM-vulnerable ones). IP-literal accounts explicitly exempt. Failure is now readable, not silent. |
| `TurnsInCallService` / `TurnsCallScreeningService` call-UI logic | **Medium** | Changes are guards only — no logic change. On API 30+ behaviour is identical to before. |
| R8 keep rules changed | **Low** | Release build verified; Room + `org.json` manual parsing means no reflective serialization depends on class names. |
| 97 Lint warnings untouched | **Low** | Cosmetic/by-design (`UnusedResources` 20, `UseKtx` 15, `GradleDependency` 25). Deliberately not refactored — "unnecessary refactor koro na". |

### Declined / open

**S32 — certificate pinning for the update host: DECLINED.**
Pinning the manifest host sounds right but is the wrong control here: the manifest is static, so a pin cannot be rotated without shipping an app update, and a pin expiry bricks updates for every user still on the old version. The manifest is also unsigned-by-design (it is a JSON document). The controls that actually matter are already in place: HTTPS-only transport (S1), mandatory SHA-256 (S4), and **APK signer pinning** (S5) — which is a *stronger* guarantee than pinning the host, because it verifies the payload regardless of who serves it. If you want host pinning anyway, it needs a backup-pin + rollout plan first; I will not ship a bricking pin.

**S29 — Room destructive migration (`TurnsDatabase.kt:85`): OPEN, needs your decision.**
`fallbackToDestructiveMigration()` means any schema change silently wipes the user's call log, recordings index and SIP accounts. Writing `MIGRATION_1_2` requires the **v1 schema**; there is no Git history and no exported schema JSON in the repo. Guessing column names would produce a migration that corrupts data at runtime — worse than the current documented behaviour. **What I need:** either a v1 DB dump (`adb pull /data/data/app.turnscalling.cyou/databases/`), or the v1 entity source, or your approval to accept the wipe.

**S30 — Hardcoded backup passphrase (`TurnsWorkers.kt:65`): OPEN.**
`"turns-device-auto"` is a compile-time constant, so the encrypted backup key is derivable by anyone with the APK. The correct source is a per-device random secret in the Android Keystore. I have not changed it because existing backups were encrypted with the old value: rotating it now makes every user's existing backup unrestorable. **What I need:** confirm you accept losing old backups, or want a versioned key that keeps the old one for decryption only.

**S31 — FGS `dataSync` 6-hour cap (`SipForegroundService.kt:336`): OPEN.**
Android 15 kills `dataSync` foreground services after 6 hours cumulative per day, so SIP registration dies mid-day on targetSdk 35+. The correct type is `specialUse`, which requires a Play Console declaration with justification. **What I need:** your go-ahead to switch and the declaration text, or confirmation that `phoneCall`/`microphone` types cover your usage.

**S33 — SRTP/DTLS media encryption: OPEN, protocol work.**
SIP **signalling** is protected by TLS (S8). **Media** (RTP) is currently plain PCM16/µ-law — anyone on the path can listen. Fixing this means implementing SRTP (RFC 3711) + DTLS-SRTP handshake (RFC 5764) in `RtpAudioEngine`, plus SDP `RTP/SAVPF` negotiation and provider-side confirmation that SRTP is enabled. That is a multi-week protocol effort, not a patch, and it will break providers that do not support SRTP. **What I need:** confirmation that your SIP provider supports SRTP/DTLS-SRTP, then I will scope it.
