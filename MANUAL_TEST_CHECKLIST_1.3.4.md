# Manual test checklist — Turns Calling 1.3.4 (versionCode 23)

APK: `TurnsCalling-1.3.4-vc23-release.apk`
Package: `app.turnscalling.cyou`

Use a test SIM and a second phone. Put `adb logcat -s TurnsRec` in a terminal while testing — every
source attempt, peak amplitude, fallback transition and failure is logged under the `TurnsRec` tag.

## 0. Build / package identity (desktop)

- [ ] `apksigner verify --verbose --print-certs TurnsCalling-1.3.4-vc23-release.apk`
      shows **Verifies**, v1 = true, v2 = true, v3 = true, one signer.
- [ ] Certificate SHA-256 equals the value printed in `SIGNING.md` and in the delivery message.
- [ ] `aapt2 dump badging ... | grep package:` shows `name='app.turnscalling.cyou' versionCode='23' versionName='1.3.4'`.
- [ ] `./gradlew :app:assembleDebug` produces a debug APK with the **same** certificate SHA-256 as the
      release APK (debug and release are interchangeable; no `.debug` suffix).

## 1. Fresh install (no previous Turns Calling on the device)

- [ ] Install `TurnsCalling-1.3.4-vc23-release.apk` from the Files app (allow "install unknown apps").
- [ ] Install completes, app opens, Settings footer shows `Turns Calling v1.3.4 • app.turnscalling.cyou`.
- [ ] Grant Microphone, Phone, Call log, Notifications when asked.
- [ ] Settings → "Battery & background reliability" opens the OEM-specific guide; "Allow background"
      opens the battery-optimisation exemption dialog; "Autostart settings" opens the OEM autostart
      screen (or app details if the ROM has no such activity).

## 2. Update over 1.3.3 / 1.3.2 (the old debug-signed build)

- [ ] With **1.3.3 (vc22) installed**, tap the 1.3.4 APK.
- [ ] Expected on the very first attempt: "App not installed as package conflicts with an existing
      package" — this is the signature change from the old debug key to the release key. This is
      expected **once**; uninstall 1.3.3, then install 1.3.4.
- [ ] After that: install 1.3.4 over 1.3.4 (or any later release signed with the same key) without
      uninstalling — must succeed ("Update").
- [ ] If 1.3.2 was installed **with the same certificate** as 1.3.4 (only possible if that build
      already used this upload key): installing 1.3.4 over it must succeed directly.

## 3. Settings → recording source and test recording

- [ ] Settings → Auto-Record Calls: turning "Auto-record SIM calls" ON for the first time shows the
      one-time "Speakerphone is needed for SIM recording" dialog. Dismissing it and toggling again
      does not show it a second time.
- [ ] "Recording source (SIM calls)" offers Auto / Force MIC + Speaker / Force VOICE_CALL. Selection
      survives an app restart.
- [ ] Tap "Test recording (5 s)":
  - [ ] Status counts down 5 → 1, then playback starts automatically (or a clear error is shown).
  - [ ] Logcat shows `TurnsRec: Self-test: starting …`, one line per refused/silent source, and
        `TurnsRec: Self-test: finished ok=true source=… peak=…`.
  - [ ] Playback is audible. With Force MIC + Speaker, speak near the phone during the test.
  - [ ] "Play again" replays it; "Stop playback" stops it.
- [ ] Select "Force VOICE_CALL" on a stock non-rooted phone and run Test recording: it must fail
      with an honest message (VOICE_CALL refused), not hang or crash.

## 4. Incoming SIM call

- [ ] Lock the screen, call the phone from the second phone.
- [ ] Answer with the Turns Calling in-call UI (or the stock dialer if that is the default).
- [ ] Logcat: `Telephony call state: … -> OFFHOOK` and/or `SIM recording start requested`, followed
      by `source chosen` (e.g. `VOICE_RECOGNITION` or `MIC`) and `SIM recording started`.
- [ ] **While the call is live**, speak and ask the other party to speak. Watch for
      `MIC fallback: speakerphone forced on` (Auto or Force MIC + Speaker).
- [ ] Speakerphone turns on automatically for the MIC fallback, call volume rises, and the other
      party is audible in the room.
- [ ] Hang up. Logcat: `SIM capture loop ended (peak=…)` and `SIM recording saved (… source=…Hz …)`.
- [ ] Recording Vault shows the new SIM call; playback contains **both** voices.
- [ ] After the call, the phone's audio mode/speaker/volume are back to normal (media still plays
      through the earpiece/speaker as before; a follow-up normal call is not stuck on speaker).

## 5. Outgoing SIM call

- [ ] Call the second phone from Turns Calling.
- [ ] Answer on the second phone; check that recording starts (logcat) and the Vault entry plays both
      sides after hang-up.
- [ ] Repeat with Force MIC + Speaker: speaker turns on at connect, both voices in the file.

## 6. Speakerphone on / off during recording

- [ ] Start a recorded call on Auto (MIC fallback). Manually switch the in-call route Speaker → Earpiece
      mid-call: audio still records; the far end gets quieter (acoustic limitation, expected — read
      the README limitation section).
- [ ] Switch back to Speaker: far end audible again in the recording.
- [ ] On a device where VOICE_CALL/VOICE_RECOGNITION is allowed, speaker on/off makes no difference —
      the HAL call stream is recorded regardless.

## 7. Screen locked / app in background

- [ ] Lock the screen, receive a call, answer from the lock screen or notification.
- [ ] Recording starts within a few seconds (logcat prints the chosen source) and the persistent
      "Recording call" notification is visible on the lock screen.
- [ ] Force-stop the app mid-call (or swipe it away): the WAV file is still finalized and appears in
      the Vault after reopening (header repaired by `RecordingRecovery` if needed).
- [ ] With "Battery & background reliability" exemptions applied, a 10-minute call is recorded in full.

## 8. Android version matrix

Run sections 3–5 on each available device/emulator with a real SIM (or a SIP-less cellular call):

| OS | What to verify |
|----|----------------|
| Android 10 (API 29) | FGS starts with `microphone` type; no `POST_NOTIFICATIONS` prompt; recording saved. |
| Android 12 (API 31) | FGS starts from the OFFHOOK callback without `ForegroundServiceStartNotAllowedException`; `TelephonyCallback` (not deprecated PhoneStateListener) is used; recording saved. |
| Android 14 (API 34) | `startForeground(…, MICROPHONE|PHONE_CALL)` accepted; `FOREGROUND_SERVICE_MICROPHONE` + `FOREGROUND_SERVICE_PHONE_CALL` present; test recording + call recording work; notification permission requested on first run. |

## 9. Honest-failure checks (must not lie)

- [ ] On a device/ROM that blocks microphone audio during calls (e.g. some Pixel / stock AOSP builds),
      recording either:
  - [ ] fails with the "every audio source was refused or silent" message, or
  - [ ] saves a file and the logcat honestly reports `peak=0`/silent fallbacks. The README states
        this is a platform limitation that cannot be fixed without root/system privileges.
- [ ] No crash and no ANR in any of the above (check `adb logcat -s AndroidRuntime:E`).
