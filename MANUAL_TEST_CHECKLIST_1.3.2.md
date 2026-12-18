# Turns Calling v1.3.2 — Manual Test Checklist (Redmi Note 12 focus)

Everything below is a **manual** check: this build was compiled and unit-tested in a Linux container with
no phone and no emulator (no `/dev/kvm`), so nothing here has been verified at runtime. Please run it in
order — the first section is what actually decides whether the app survives on MIUI/HyperOS.

---

## 0. Before installing

- [ ] Uninstall the existing app **or** make sure the new APK is signed with the same key. A debug-signed
      APK **cannot** update your installed v1.3.0 in place — you will get
      "App not installed / package conflicts" if you try.
- [ ] Settings → About phone: note MIUI/HyperOS version and Android version.
- [ ] `Settings → Apps → Turns Calling → Permissions`: after first launch grant **Microphone**,
      **Phone**, **Contacts** (optional), **Notifications**.

## 1. Xiaomi/Redmi survival setup (do this first, on the device)

Open the app → Settings → **Background reliability (Xiaomi/Redmi)**.

- [ ] Tap **Allow background** → the MIUI battery dialog appears → choose **No restrictions**
      (if the vendor dialog does not open, the app falls back to the system app-info page — set
      *Battery saver* to **No restrictions** there).
- [ ] Tap **Autostart settings** → enable Turns Calling. (If it opens app info instead, find
      *Autostart* in MIUI Settings → Apps → Permissions.)
- [ ] Recents screen → pull the app card down until the **padlock** appears (locks it from being cleared).
- [ ] MIUI Settings → Apps → Manage apps → Turns Calling → **Display pop-up windows while running in
      background** = ON (required for the full-screen incoming-call screen).
- [ ] Optional: MIUI Settings → Battery → App battery saver → Turns Calling → **No restrictions**.

## 2. SIP auto-record — incoming (the main reported bug)

- [ ] Settings → Auto-Record Calls → **Auto-record VoIP/SIP calls** ON.
      First time: the consent dialog must appear. Accept → the Android microphone permission prompt
      must appear → allow.
- [ ] Lock the screen. From another phone, call the SIP number.
- [ ] Answer **from the notification / lock screen**, not from the app.
- [ ] During the call, open the app: the record button must already show **recording**.
- [ ] Hang up → Recordings Vault must contain a **SIP Call • <name>** entry whose duration is close to
      the real call length, and it must **play**.

## 3. SIP auto-record — outgoing

- [ ] With the switch ON, dial a SIP number and let it connect.
- [ ] Vault gets exactly **one** recording (not two — a duplicate would mean the old ViewModel trigger
      came back).

## 4. Deny-permission path

- [ ] Revoke Microphone in Android settings. Toggle auto-record ON.
- [ ] The switch must flip **back OFF** by itself and a message must explain why (no silent no-op, no crash).

## 5. SIM auto-record (best effort)

- [ ] Settings → **Auto-record SIM calls (best effort)** ON (+ optionally *Switch SIM calls to speaker*).
- [ ] Place a normal cellular call, talk for ~20 s **with speaker ON**, hang up.
- [ ] Vault gets a **SIM Call • …** entry, `callSource = SIM`. Expect **both** sides audible with
      speaker on.
- [ ] Repeat **with speaker OFF**: the file must still be created; expect mostly **your own voice**
      (Android gives apps no cellular downlink). This is the documented limitation, not a bug.
- [ ] On a device/ROM that refuses capture entirely: exactly **one** notification/notice appears, the
      call continues normally, and `isRecording` stays false.

## 6. Crash scenarios that used to kill the app

- [ ] **Kill mid-call:** start a recorded SIP call, then `Settings → Apps → Turns Calling → Force stop`.
      Reopen the app → the Vault must contain a **Recovered SIP recording** row and the file must play
      (this is the WAV-header repair + orphan recovery path).
- [ ] **Screen locked for 15+ minutes** with a SIP account registered: call the SIP number — it must
      still ring (proves the foreground service was not killed / re-promoted).
- [ ] **Incoming call while the app was never opened** after a reboot: ring must appear.
- [ ] Call → hold → unhold → change audio route (earpiece/speaker/Bluetooth) repeatedly: no crash.
- [ ] Start recording, then immediately hang up (< 2 s): no crash, no empty/garbage entry in the Vault.

## 7. Diagnostics

- [ ] Settings → **Share crash log**: if a crash occurred you get a share sheet with a `.txt`; if not,
      a toast says "No crash log found".
- [ ] Open the shared file: it must contain app version, Android API, device model, stack trace — and
      **no phone numbers or SIP credentials** (they are redacted).

## 8. Android version notes

| Android | What to look at |
|---|---|
| 13 (MIUI 14, factory build of Note 12 4G) | POST_NOTIFICATIONS prompt must appear; FGS uses `dataSync` (not capped here) |
| 14 (HyperOS 1) | FGS uses `specialUse` while idle, `phoneCall\|microphone` in call; full-screen-intent permission may need to be granted |
| 15/16 | If the system applies a foreground-service time cap, the app must **not** crash: it re-promotes during a call or stops cleanly with a "SIP lines paused" notification (`onTimeout`) |
| All | Battery saver ON is the single most common cause of "calls stopped ringing" — re-check section 1 |

## 9. Known limitations (by design, not bugs)

- Cellular downlink cannot be captured by any third-party app: SIM recordings are microphone-only.
- Recordings live in app-private storage; exporting uses the system share sheet.
- With a different signing key, in-place update is impossible.
