# Manual test checklist — Turns Calling 1.3.6 (versionCode 24)

APK: `TurnsCalling-1.3.6-vc24-release.apk` · Package: `app.turnscalling.cyou` · cert SHA-256 `bbd268cc…f2832a` (same key as 1.3.4/1.3.5).
Logcat: `adb logcat -s TurnsRec SipProtocolEngine TurnsWork`

## 0. Install / update
- [ ] Install over 1.3.5 without uninstalling → succeeds, accounts/history/recordings/settings preserved.
- [ ] Fresh install → onboarding + permissions work; settings footer shows 1.3.6.
- [ ] `apksigner verify --min-sdk-version 21 --verbose --print-certs` → v1/v2/v3 true, cert unchanged.

## 1. Dual-SIM & SIM recording (regression + new)
- [ ] Dual SIM: place outgoing call on SIM 1, then SIM 2; audio route and hang-up correct on both.
- [ ] Incoming call on SIM 2 while SIM 1 is active → call waiting / reject works, no crash.
- [ ] SIM auto-record (Incoming only / Outgoing only / All) → correct calls recorded, Vault entries play both sides with speakerphone fallback.
- [ ] End a SIM call immediately after connect while logcat shows `trying …` during source verification → **no** orphan recording afterwards (`SIM recording start cancelled during source verification` in log; mic released).
- [ ] Test recording (5 s) → records, plays back; UI stays smooth while preparing playback.

## 2. SIP / VoIP
- [ ] Register over Wi-Fi, place & receive call, hold/unhold twice quickly → remote audio matches UI state; failed hold rolls back consistently.
- [ ] Wi-Fi ↔ mobile data handoff mid-call (where supported): re-REGISTER happens, call survives or fails cleanly; no toast storm.
- [ ] Wrong password account → registration shows ERROR and **stops retrying** (no 30 s loop); log `Registration Rejected`.
- [ ] Long call > 20 min with screen off → audio continues (wake lock no longer expires at 15 min).
- [ ] Push wake-up (FCM) without following INVITE → rings for 60 s then clears (no forever ring).
- [ ] Send an INVITE/MESSAGE from a different LAN address to the UDP port → dropped, log `Request Rejected`, no ring/no message.
- [ ] Bluetooth headset connect during call; switch earpiece/speaker/BT → routes work.

## 3. Backup / restore
- [ ] Settings → auto backup on: file appears in `filesDir/backups/auto_backup_latest.tcbak`; force-stop app mid-write → previous backup intact (atomic rename).
- [ ] Export `.tcbak` with > 300 call history rows → restore on fresh install restores all rows.
- [ ] Restore the same `.tcbak` twice → no duplicate SIP accounts or duplicated call history.
- [ ] Old auto-backup file (1.3.5) still restores with its old passphrase.
- [ ] Google Drive backup/restore round-trip unchanged.

## 4. UI / i18n / notifications
- [ ] Rotate screen on History with a filter selected → filter retained; lookup query retained.
- [ ] Bangla language: Recording settings, speaker dialog, test button, storage summary, direction/retention chips all in Bangla; switch back to English → no missing keys.
- [ ] Incoming call screen: back gesture minimises (call keeps ringing); answer/reject still work.
- [ ] Android 13+ with notifications denied: SIP lines paused / callback reminders do not crash (skipped quietly); SIM recording notification still shows while recording if permission granted.

## 5. Recording vault
- [ ] Play/pause/seek/delete recordings; playback starts smoothly, deleting a playing item stops it.
- [ ] Tamper test (debug only): recording row with path outside filesDir → delete removes row but logs refusal and leaves file.
