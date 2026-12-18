# Play release security hardening report

Date: 2026-12-17

## Source changes

- Disabled the self-hosted APK download/install path in Play builds. The update screen now directs users to Google Play; no installer intent or unknown-sources settings flow remains, and `REQUEST_INSTALL_PACKAGES` is not declared.
- Changed default update endpoints to blank so Play updates are not self-hosted by default.
- Changed the developer portfolio default from HTTP to HTTPS.
- Removed the raw `http://localhost:3000` caller-ID preset and require configured caller-ID/OTP endpoints to use HTTPS.
- Made optional SIP balance-provider HTTP endpoints HTTPS-only while leaving SIP signaling/media transport configuration unchanged.
- Preserved `android:usesCleartextTraffic="false"` and `android:allowBackup="false"`.

## Build result

Release APK build was attempted with `bash ./gradlew :app:assembleRelease --stacktrace`.

It could not start because the environment has no Java runtime configured:

`ERROR: JAVA_HOME is not set and no 'java' command could be found in your PATH.`

The direct `./gradlew` invocation also lacked executable permission (`Permission denied`), so the shell form was used for the actual build attempt. No APK was produced or claimed as Play Protect-cleared.
