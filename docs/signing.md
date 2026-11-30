# Signing

Release builds are signed with a keystore kept outside the repository.

- **SHA-256 fingerprint:** `69:40:44:34:C8:31:52:45:B8:17:69:8C:60:B9:1B:BC:7C:D1:7A:FC:A3:B3:DC:33:E4:5C:76:50:9A:F0:0C:25`

## Create the Keystore

Generate a password first, then run `keytool` and paste it when prompted:

```bash
# Generate a random password to copy
openssl rand -base64 24

# Create the keystore
mkdir -p ~/.android-signing
keytool -genkeypair \
  -keystore ~/.android-signing/yata.jks \
  -alias yata \
  -keyalg RSA \
  -keysize 4096 \
  -validity 10000 \
  -storetype PKCS12 \
  -dname "CN=Clickfling, O=Clickfling, C=CN"

# keytool leaves the file world-readable
chmod 600 ~/.android-signing/yata.jks
```

## Configure Gradle

Create `android/key.properties` using the password set in the previous step. **Ensure this file remains untracked by Git.** Gradle falls back to the debug key if the file is missing.

```properties
storePassword=<password>
keyPassword=<password>
keyAlias=yata
storeFile=/home/<user>/.android-signing/yata.jks
```

`storeFile` requires an absolute path; `~` is not expanded in `.properties` files.

## Build & Verify

```bash
# Build APK or App Bundle
flutter build apk --release        # build/app/outputs/flutter-apk/app-release.apk
flutter build appbundle --release  # build/app/outputs/bundle/release/app-release.aab

# Verify the signing certificate
apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
```

## Backup

You'll need password when verifying:

```bash
mkdir -p ~/backup
tar -czf ~/backup/yata-signing-$(date +%F).tar.gz -C ~/.android-signing yata.jks

# Verify the SHA-256 fingerprint matches the one recorded above
keytool -list -v -keystore ~/.android-signing/yata.jks | grep SHA256:
```

## Rotation

If the signing key is lost or compromised, you must generate a new keystore and update `android/key.properties`.

Because Android enforces signature matching for updates, users with an existing installation will need to uninstall the old version before installing builds signed with the new key.

## GitHub Actions

To sign release APKs in GitHub Actions (`.github/workflows/release.yml`), encode the keystore as a single-line Base64 string:

```bash
# macOS
base64 -i ~/.android-signing/yata.jks | tr -d '\n'

# Linux
base64 -w0 ~/.android-signing/yata.jks
```

Add the following repository secrets under **Settings → Secrets and variables → Actions**:

| Secret | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Base64 output from the command above |
| `ANDROID_STORE_PASSWORD` | Keystore password |
| `ANDROID_KEY_PASSWORD` | Key password |
| `ANDROID_KEY_ALIAS` | `yata` |
