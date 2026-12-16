# Turns Calling — Privacy Policy & Security Architecture

**Effective Date:** December 2, 2026

Turns Calling processes communication data locally on your device and connects only to endpoints you explicitly configure or authorize:

1. **Credentials & Local Storage**: SIP account passwords and optional balance API tokens are encrypted at rest using **Android Keystore AES-256-GCM** (`turns_calling_master_aes_key`) inside app-private storage.
2. **Google Account & Google Drive Backup**: Account linking uses Jetpack Credential Manager and Google OAuth (`drive.appdata`, `drive.file`). Turns Calling never requests, accesses, or stores your Google password. Cloud backups and `.tcbak` files are encrypted client-side with AES-256-GCM using your chosen passphrase before leaving the device.
3. **Contacts, Call Logs, & SMS**: Accessed strictly when you grant the corresponding Android runtime permissions (`READ_CONTACTS`, `READ_CALL_LOG`, `READ_SMS`, `SEND_SMS`, `READ_PHONE_STATE`) to display unified history, assign SIM/SIP line preferences, and place calls or messages you initiate.
4. **Call Recordings**: Stored strictly in app-private storage (`filesDir/recordings/`). Users are responsible for complying with local call-recording consent laws.
5. **Network & Updates**: Remote balance queries and update checks require HTTPS with standard platform TLS certificate verification.
6. **Data Deletion**: You may permanently delete all SIP accounts, messages, call history, recordings, preferences, and Keystore keys at any time via **Settings → Delete All App Data**.
