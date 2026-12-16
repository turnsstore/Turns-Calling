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
4. **In-App Updates**: Defaults to `https://turnscalling.gt.tc/TurnsCalling/update.json` (and fallback `update.apk`) with SHA-256 checksum verification. Note: `REQUEST_INSTALL_PACKAGES` is declared for self-hosted APK updates and should be removed for Google Play Store builds.

## Platform & Hardware Limitations
- **Dual SIM Calling & SMS**: Physical dual SIM slots, carrier names, and cellular SMS require a real Android device with active SIM cards and granted Phone/SMS permissions.
- **Call Recording**: Android 9+ restricts two-way PSTN cellular call recording at the OS level; Turns Calling supports real two-way audio recording on VoIP/SIP calls (`.wav`) and local voice notes (`.m4a`) with explicit legal consent confirmation.

## Building & Testing
```bash
gradle :app:assembleDebug
gradle :app:testDebugUnitTest
```
For release APK signing, provide `KEYSTORE_PATH`, `STORE_PASSWORD`, and `KEY_PASSWORD` environment variables and run `gradle :app:assembleRelease`.
