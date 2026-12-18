# Turns Calling — signing information (v1.3.6, versionCode 24 — versionCode unchanged per request)

## Important: keystore supplied with this delivery

The source archive `turns_calling_v1_3_3-source.tar.gz` **did not contain `my-upload-key.jks` or
`SIGNING-KEY-INFO.txt`**. To still deliver an installable, consistently signed release APK, a new
upload key was generated for this build:

| Item | Value |
|------|-------|
| Keystore file | `my-upload-key.jks` (project root, gitignored) |
| Key alias | `upload` |
| Key algorithm | RSA 4096, validity 10,950 days |
| Credentials | `keystore.properties` (gitignored; passwords are random, not hardcoded in Gradle) |
| Certificate DN | `CN=Turns Calling, OU=Mobile, O=Turns Calling, L=Singapore, ST=Singapore, C=SG` |
| **Certificate SHA-256** | `bbd268ccba25a532c0e5283f4631dafb7e67ff9495f0d182ee938b5fd5f2832a` |
| Certificate SHA-1 | `100f3d49fdd88ee082438fae6be1204f92ba96dc` |
| Certificate MD5 | `52954eb1e509d6a2f7911645356b3673` |

This SHA-256 is **the same for every build** made with this `my-upload-key.jks` (debug and release
alike). Verify any APK with:

```bash
apksigner verify --verbose --print-certs TurnsCalling-1.3.6-vc24-release.apk
```

### If you have the original `my-upload-key.jks`

Replace `my-upload-key.jks` in the project root, put its real credentials into `keystore.properties`
(`storeFile`, `storePassword`, `keyAlias`, `keyPassword` — the old `SIGNING-KEY-INFO.txt` values),
then rebuild:

```bash
./build_release.sh
```

The certificate SHA-256 printed by the script will now be your original key's fingerprint. Because
that certificate differs from the one used for this delivery APK, testers will have to uninstall
this build once before installing the rebuilt one — after that, updates over the top work as long as
the same keystore is used.

### Why v1 shows `false` in a plain `apksigner verify`

`minSdk` is 24, so `apksigner verify` (evaluating only the schemes relevant to API 24+) reports
`Verified using v1 scheme (JAR signing): false` even though the v1 signature **is** embedded. To prove
all three schemes are present, evaluate down to API 21:

```bash
apksigner verify --min-sdk-version 21 --verbose --print-certs TurnsCalling-1.3.6-vc24-release.apk
# Verifies
# Verified using v1 scheme (JAR signing): true
# Verified using v2 scheme (APK Signature Scheme v2): true
# Verified using v3 scheme (APK Signature Scheme v3): true
```

`build_release.sh` runs both checks. AGP omits the v1 JAR signature when `minSdk >= 24` regardless of
`enableV1Signing`, so the script re-signs the aligned APK with `apksigner --min-sdk-version 23
--v1-signing-enabled true --v2-signing-enabled true --v3-signing-enabled true`.

## Signing configuration in `app/build.gradle.kts`

- `signingConfigs.release` reads `keystore.properties` (project root). No password is written in
  Gradle; `KEYSTORE_PATH` / `STORE_PASSWORD` / `KEY_ALIAS` / `KEY_PASSWORD` env vars remain as a CI
  fallback.
- `buildTypes.release` **and** `buildTypes.debug` both use `signingConfigs.release`; there is no
  `debugConfig` keystore and no `applicationIdSuffix`.
- `enableV1Signing`, `enableV2Signing`, `enableV3Signing` are `true`; v4 is off.
- `keystore.properties`, `*.jks`, `*.keystore` are listed in `.gitignore`.

## Upgrade behaviour

- Package: `app.turnscalling.cyou` (unchanged).
- `versionCode` 24 (`1.3.5`) > 23 (`1.3.4`) > 22 (`1.3.3`) / 21 (`1.3.2`). 1.3.5 installs over 1.3.4 with no uninstall.
- The old 1.3.2/1.3.3 sideload was signed with the **debug** key, which is a different certificate.
  Android will refuse to install 1.3.4 over it once ("App not installed as package conflicts with an
  existing package"). **Uninstall the old build once**, install 1.3.4, and every later update signed
  with the same `my-upload-key.jks` installs over the top without conflict.
