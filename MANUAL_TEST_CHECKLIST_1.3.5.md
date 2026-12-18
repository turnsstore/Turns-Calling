# Manual test checklist — Turns Calling 1.3.5 (versionCode 24)

APK: `TurnsCalling-1.3.5-vc24-release.apk` · Package: `app.turnscalling.cyou`
Logcat filter: `adb logcat -s TurnsRec`

## 0. Package & upgrade
- [ ] `aapt2 dump badging … | grep package:` → `app.turnscalling.cyou`, `versionCode='24'`, `versionName='1.3.5'`.
- [ ] `apksigner verify --min-sdk-version 21 --verbose --print-certs …` → Verifies, v1/v2/v3 = true, 1 signer, cert SHA-256 `bbd268cc…f2832a` (same as 1.3.4).
- [ ] Install **over 1.3.4** (same key) without uninstalling → succeeds, data/settings kept.
- [ ] Fresh install → succeeds; existing 1.3.2/1.3.3 debug-signed users still need one uninstall.

## 1. Record which SIM calls (new)
- [ ] Settings → Auto-Record Calls shows "Record which SIM calls" with All calls / Incoming only / Outgoing only; selection survives restart.
- [ ] Set **Incoming only**: place an outgoing SIM call → logcat prints `SIM auto-record skipped by direction filter (call=OUTGOING, filter=incoming)`, no file in Vault. Incoming SIM call → recorded.
- [ ] Set **Outgoing only**: outgoing SIM call → recorded; incoming SIM call → skipped.
- [ ] Set **All calls** → both recorded.
- [ ] Repeat the incoming/outgoing check with Turns Calling **not** the default dialer (stock dialer answers) → monitor path honours the filter (incoming: RINGING→OFFHOOK recorded; outgoing: skipped when Incoming only).

## 2. Auto-delete recordings + storage summary (new)
- [ ] Settings shows "In vault: N recording(s) • X MB" matching the Vault list.
- [ ] Set **Auto-delete recordings → 7 days**: logcat prints `Retention cleanup (7d): deleted N recording(s), freed N byte(s)`; any vault entries older than 7 days disappear from the Vault and from `filesDir/recordings`.
- [ ] Create a fresh recording (< 1 day old), switch to 7 days → it is **not** deleted.
- [ ] Switch back to **Never** → nothing is deleted on restart.
- [ ] `.tcbak` backup/restore round-trip keeps direction + retention settings (old backups restore with All / Never).

## 3. Regression of 1.3.4 recording fixes
- [ ] Test recording (5 s) records + plays back; `TurnsRec` logs chosen source and peak.
- [ ] Incoming and outgoing SIM call with Auto recording: both voices audible with speakerphone fallback; audio state restored after hang-up.
- [ ] Screen locked call: persistent "Recording call" notification; file saved after hang-up.
- [ ] Android 10 / 12 / 14: FGS starts, recording saved (see `MANUAL_TEST_CHECKLIST_1.3.4.md` sections 8–9 for the full matrix).
