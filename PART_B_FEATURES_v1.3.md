# Part B — Feature Plan (TurnsCalling)

Three features were requested. Their feasibility differs sharply, so I am separating **what is buildable in the app today** from **what physically cannot work without a backend or protocol support**. I will not write code that only *appears* to work — that would violate your own rule ("guess kore code likho na").

| Feature | Client-side today | Blocked on | Status |
|---|---|---|---|
| 3. In-call Voice Changer | Full DSP + UI | nothing | **SHIPPED in 1.2.7**, 3 UI gaps remain (§3.4) |
| 1. Caller ID / verified numbers | Registry + audit log + UI + client enforcement | OTP send/verify endpoint + provider number registry | **BLOCKED on backend** (§1) |
| 2. Calling Tune (ringback) | Library UI, preview, upload, per-contact rule | 183 early-media from provider | **BLOCKED on provider** (§2) |

---

## 1. Feature 1 — Caller ID / Outgoing Number Selection

### 1.1 Why this cannot be client-only
Caller ID is asserted by the **network**, not the handset. Two links must be verified:

1. **Ownership of the number.** Proving the user controls `+8801XXXXXXXXX` requires an SMS/call OTP sent to that number. Only a server that can send OTP — and that holds the provider's credential — can verify it. A client-side "verify" is a boolean in local storage: anyone can flip it, which is exactly the spoofing capability you told me not to build.
2. **Authorization to present that number.** A SIP provider only accepts an asserted caller ID (`From:` / `P-Asserted-Identity`) if the number belongs to the authenticated account. The provider enforces this; the client cannot.

Building Feature 1 client-only would therefore produce an app that shows a dropdown of numbers and *pretends* they are verified. That is a spoofing tool. **So the client work below is real, but it activates only against a real backend.**

### 1.2 Server contract required (you must provide or approve)

| Method | Path | Purpose | Security requirement |
|---|---|---|---|
| `GET` | `/v1/numbers` | list numbers bound to the authenticated account | token-scoped; returns only own numbers |
| `POST` | `/v1/numbers/otp` | send OTP to a requested number | rate-limited (3/hour/number), server picks the code, never echoes it |
| `POST` | `/v1/numbers/verify` | submit OTP, mark number verified | constant-time compare, attempt cap (5), 10-min expiry |
| `POST` | `/v1/calls/authorize` | confirm number may be used as caller ID for this call | returns allow/deny **and** the provider binding; client must call it and obey it |
| `POST` | `/v1/audit/calls` | append audit row | append-only, server-stamped timestamp |

**Single source of truth:** the server. The client caches the list to render the dropdown, but every outgoing call is authorized by `/v1/calls/authorize`. If that call fails, the call does not proceed.

### 1.3 Client-side slice — buildable now, safe by construction

The client model enforces the invariant *"unverified ⇒ not selectable"* independently of the server, so a tampered cache still cannot assert an arbitrary number.

```kotlin
// core/model/VerifiedNumber.kt
package app.turnscalling.core.model

/** A caller ID the backend has confirmed the account owns. `verifiedAt` is absent until OTP succeeds. */
data class VerifiedNumber(
  val e164: String,
  val label: String,
  val isDefault: Boolean,
  val verifiedAt: Long?,
) {
  val isVerified: Boolean get() = verifiedAt != null
}
```

```kotlin
// core/telecom/CallerIdPolicy.kt
package app.turnscalling.core.telecom

import app.turnscalling.core.model.VerifiedNumber

/**
 * The only gate that decides whether a number may be presented as caller ID.
 * Deliberately depends on the *verified* bit, not on user selection, so a stale or
 * tampered dropdown cannot be used to assert a number the account does not own.
 */
object CallerIdPolicy {

  /** Numbers the UI may offer. Unverified entries are never selectable. */
  fun selectable(numbers: List<VerifiedNumber>): List<VerifiedNumber> =
    numbers.filter { it.isVerified && it.e164.isNotBlank() }

  /** Default = server default if verified, else first verified, else none. */
  fun resolve(selectedE164: String?, numbers: List<VerifiedNumber>): VerifiedNumber? {
    val allowed = selectable(numbers)
    if (allowed.isEmpty()) return null
    return allowed.firstOrNull { it.e164 == selectedE164 }
      ?: allowed.firstOrNull { it.isDefault }
      ?: allowed.first()
  }

  /** Client-side precondition. A `true` here still requires server authorize before dialling. */
  fun canDialWith(number: VerifiedNumber?, numbers: List<VerifiedNumber>): Boolean =
    number != null && selectable(numbers).any { it.e164 == number.e164 }
}
```

```kotlin
// core/database/entities — audit log (append-only)
@Entity(tableName = "caller_id_audit")
data class CallerIdAuditEntity(
  @PrimaryKey(autoGenerate = true) val id: Long = 0,
  val fromNumber: String,     // the verified caller ID actually asserted
  val toNumber: String,
  val callStartedAt: Long,
  val callMethod: String,     // SIP / SIM / VOLTE
  val serverAuthRef: String,  // backend authorize response id — empty means unverified call
)

@Dao
interface CallerIdAuditDao {
  @Insert suspend fun append(row: CallerIdAuditEntity): Long
  @Query("SELECT * FROM caller_id_audit ORDER BY callStartedAt DESC LIMIT :limit")
  suspend fun recent(limit: Int = 200): List<CallerIdAuditEntity>
}
```

UI: Material 3 `ExposedDropdownMenuBox` fed **only** from `CallerIdPolicy.selectable(...)`; the selected number is rendered on the call screen above the timer, matching the existing glass styling.

**What I need from you before writing the network layer:** which backend? (Asterisk/FreeSWITCH + custom API, Twilio, or your own service). And which OTP channel — SMS gateway or missed-call-verify. With that, I implement `CallerIdRepository` against the exact shapes.

---

## 2. Feature 2 — Calling Tune (Ringback Tone)

### 2.1 The hard constraint
A ringback tone is played **to the caller, by the network, before the callee answers**. Three consequences:

1. The tune must be audible during the `180 Ringing` / `183 Session Progress` phase, i.e. **early media**. Your SIP provider must allow the callee side to inject audio before `200 OK`.
2. Replacing the provider's tone is a **provider configuration** (Asterisk `Progress()` + `MOH`, FreeSWITCH `ringback`, or Twilio `<Play>` on the dial verb).
3. Against a PSTN destination you get the carrier's tone, full stop — no app can change it.

So the same split applies: the app can *store, preview, validate and upload* a tune, and can *tell the server which tune to use* — but the server/provider plays it.

### 2.2 Client-side slice — buildable now

```kotlin
// core/audio/CallingTune.kt
data class CallingTune(
  val id: String,
  val name: String,
  val source: Source,          // BUILT_IN | USER_UPLOAD
  val localPath: String?,      // cached copy for preview/offline
  val remoteUrl: String?,      // uploaded, validated by server
  val durationMs: Long,
)

enum class Source { BUILT_IN, USER_UPLOAD }

/** Upload limits enforced client-side *and* server-side; the client check is UX, the server check is the control. */
object TuneLimits {
  const val MAX_BYTES = 2L * 1024 * 1024
  const val MAX_DURATION_MS = 30_000L
  val ALLOWED_MIME = setOf("audio/mpeg", "audio/wav", "audio/x-wav", "audio/ogg")

  fun validate(mime: String?, bytes: Long, durationMs: Long): String? = when {
    mime !in ALLOWED_MIME -> "Unsupported format. Use MP3, WAV or OGG."
    bytes > MAX_BYTES -> "File is too large (max 2 MB)."
    durationMs > MAX_DURATION_MS -> "Tune is too long (max 30 seconds)."
    else -> null
  }
}
```

**Fallback (your edge case, handled by design):** playback of a tune is *opt-in at the provider*. If the upload failed, the tune is missing, or the network is poor, the provider simply has no tune configured and plays the normal ringback. There is no state where a call goes silent — the fallback is the provider default, not a client branch. That is why this design is robust in a way a client-side player could not be.

**Copyright warning** — shown before upload, must be accepted:

> আমি নিশ্চিত করছি যে এই অডিও ফাইলটি আমার নিজের তৈরি অথবা ব্যবহারের বৈধ লাইসেন্স আছে। কপিরাইটযুক্ত গান ব্যবহার করলে আইনি দায় ব্যবহারকারীর।
> *I confirm this audio is my own work or properly licensed. Using copyrighted music is the user's legal responsibility.*

Settings screen: list → preview (local `MediaPlayer` on the cached file) → Set → Remove → Restore default, plus an optional per-contact override stored as `contactPreferences.tuneId`.

**What I need:** confirmation that your provider permits early-media/ringback override (Asterisk/FreeSWITCH yes, Twilio via `<Play>` yes, most hosted SIP trunk providers no), plus where uploads should be stored.

---

## 3. Feature 3 — In-call Voice Changer

### 3.1 Status: shipped in v1.2.7, working
| Piece | File | Detail |
|---|---|---|
| DSP | `core/audio/VoiceChanger.kt` | granular two-tap pitch shifter (≈45 ms granule, triangular crossfade), ring modulation, one-pole low-pass, high shelf, `tanh` soft saturation, 180 ms echo tap. In-place, allocation-free — no GC pauses mid-call. |
| Presets | `core/audio/VoiceProfile.kt` | OFF, FEMALE (×1.22), MALE (×0.84), CHILD (×1.42 + LP 5.2 kHz), ROBOT (×1.02 + 68 Hz ring), AI (×1.08 + 42 Hz), MONSTER (×0.62), RADIO (LP 3 kHz + drive), ECHO |
| Audio thread | `core/sip/RtpAudioEngine.kt:449` | `if (!silence) voiceChanger.process(pcmBuf, read)` — runs only when not muted |
| In-call UI | `feature/sip/ActiveCallOverlay.kt:327` | chip picker, `testTag("in_call_voice_picker")` |
| Settings | `feature/settings/SettingsScreen.kt:549` | persistent default profile |
| State | `SettingsDataStore.voiceChangerProfile` | remembered across calls |

**Library choice:** I did **not** add WebRTC APM / Oboe / SoundTouch / TarsosDSP / Superpowered. Reason: the existing pipeline is 8 kHz PCM16 in 20 ms frames inside a hand-rolled RTP loop, all in Kotlin with zero native build. Adding a native DSP library would (a) put a `.so` in the APK for every ABI, growing a 7.5 MB APK substantially, (b) add an NDK/toolchain dependency to CI, and (c) introduce a JNI boundary in the audio callback — the classic source of glitches at 1 GB RAM. The Kotlin DSP achieves the requested effects allocation-free. If you later want formant-preserving pitch shift or true WebRTC AEC, `TarsosDSP` is the smallest step; `Oboe` + `SoundTouch` is the correctness-maximum but needs an NDK build.

### 3.2 Latency reality
The brief asks for **<100 ms**. That number is set by **jitter buffer + network**, not by the effect: the DSP adds **one granule ≈ 45 ms** (pitch shifter floor) and the echo tap adds 180 ms *by design* on the ECHO preset only. On a LAN that lands inside 100 ms; on mobile data the jitter buffer alone can exceed it. So: pitch/robot/child profiles add ~45 ms; the ECHO profile intentionally exceeds 100 ms because that is what an echo is. **This has not been measured on a device yet** — I will not claim a measured latency figure I have not observed.

### 3.3 SIM calls
Effects run on the RTP path only. GSM/VoLTE audio is handled by the platform; no Android API lets an app process it. Currently the picker is **hidden** for SIM calls (`if (session.isSip)`).

### 3.4 Three gaps vs your brief — code below, ready for 1.3.0
1. **Transparency indicator** — nothing on screen says an effect is active.
2. **SIM tooltip** — the button is hidden rather than disabled-with-reason, so users don't learn why.
3. **Terms text** — the impersonation/fraud prohibition is not in the app.

```kotlin
// feature/sip/ActiveCallOverlay.kt — replace `if (session.isSip) { ... }` block
if (session.isSip) {
  Spacer(Modifier.height(10.dp))
  Text(
    stringResource(R.string.voice_changer_in_call),
    style = MaterialTheme.typography.labelMedium,
    color = MaterialTheme.colorScheme.onSurfaceVariant,
  )
  VoiceChangerPicker(
    selected = voiceProfile,
    onSelect = onSetVoiceProfile,
    modifier = Modifier.testTag("in_call_voice_picker"),
  )
  // Transparency: the user and anyone looking at the screen can see an effect is applied.
  if (voiceProfile != VoiceProfile.OFF) {
    Text(
      stringResource(R.string.voice_effect_active, voiceProfileLabel(voiceProfile)),
      style = MaterialTheme.typography.labelSmall,
      color = MaterialTheme.colorScheme.primary,
      modifier = Modifier.testTag("voice_effect_active_indicator"),
    )
  }
} else {
  // SIM calls: visible but disabled, with the reason — hidden controls teach users nothing.
  Text(
    stringResource(R.string.voice_effect_sip_only),
    style = MaterialTheme.typography.labelSmall,
    color = MaterialTheme.colorScheme.onSurfaceVariant,
    modifier = Modifier.testTag("voice_effect_sim_disabled"),
  )
}
```

```xml
<!-- res/values/strings.xml -->
<string name="voice_effect_active">Voice effect on: %1$s</string>
<string name="voice_effect_sip_only">Voice effect শুধু internet call-এ কাজ করে</string>
<string name="voice_changer_terms">Voice effect শুধু নিজের কণ্ঠ পরিবর্তনের জন্য। অন্যকে প্রতারিত করা, পরিচয় জাল করা বা fraud-এ ব্যবহার সম্পূর্ণ নিষিদ্ধ।</string>
```

```kotlin
// feature/settings/SettingsScreen.kt — directly under the existing VoiceChangerPicker
Text(
  stringResource(R.string.voice_changer_terms),
  style = MaterialTheme.typography.labelSmall,
  color = MaterialTheme.colorScheme.onSurfaceVariant,
)
```

**Conflict handling (already correct, verified):** mute path skips DSP (`if (!silence)`), so a muted mic is never processed; audio focus is unchanged by the effect; hold does not stop the audio thread. No new permission is needed — `RECORD_AUDIO` is already declared and granted for calls.

---

## 4. If you want Feature 1 or 2 built today without a backend

There is one honest option, and I will only build it if you explicitly ask:

**Feature 1-lite:** ship the "My Numbers" screen as a **read-only display of the numbers your SIP provider already binds to the account** (fetched from the provider's existing account API — the app already talks to `SipBalanceService`), with the dropdown selecting among *provider-confirmed* numbers only. No OTP, no manual entry, no arbitrary numbers. That is genuinely secure because the authorization comes from the provider, not from a client checkbox — and it satisfies "arbitrary/onno karo number dewar option DIBE NA" by construction.

**Feature 2-lite:** local **preview + file management** only (library, preview, set, remove), clearly labelled "tune playback depends on your SIP provider". No fake claim that the caller hears it.

Both are real features, not theatre. Say which you want and I will implement it.
