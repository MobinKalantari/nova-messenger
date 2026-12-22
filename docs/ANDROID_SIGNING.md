# Android release signing (NOVA Messenger)

Release APK/AAB builds must be signed with your own keystore. This file is a
short guide; keep the keystore and passwords out of git.

1. Create a keystore (run once, from any folder):

```bash
keytool -genkey -v -keystore nova-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias nova
```

2. Create `apps/nova_flutter/android/key.properties`:

```properties
storePassword=<your store password>
keyPassword=<your key password>
keyAlias=nova
storeFile=<absolute or relative path to nova-release.jks>
```

3. Create/edit `apps/nova_flutter/android/app/build.gradle.kts` (or `build.gradle`
   depending on the Flutter template version) to load `key.properties` and set
   `signingConfigs.release`. The `flutter create` template uses `signingConfig = signingConfigs.getByName("debug")`
   by default. Replace it with the release config built from the properties file.

4. Build:

```bash
cd apps/nova_flutter
flutter build apk --release
flutter build appbundle --release
```

Important: the repository does not contain any keystore or password. Losing the
keystore means you cannot publish updates for the same app ID. Back it up
securely.

If you do not create a keystore, `flutter build apk --release` still works but
signs with the debug key. That APK is fine for local testing, not for Google
Play.
