# Updates without reinstalling

HES updates itself: **System → Updates & backup → UPDATE NOW** downloads the newest
`build-N` release from this repository and opens Android's installer, which installs it
**over** the old app. Level, quests, addons and settings stay. HES checks once a day and
shows a `[SYSTEM] NEW VERSION AVAILABLE` notice when a build is out.

## Why updates used to need an uninstall

Android installs an APK over an existing app only when both are signed with the **same key**.
CI had no permanent key, so every build was signed with a new throwaway key and Android
refused it ("App not installed"). Two fixes:

1. **A permanent key in repository secrets.** Add these at
   *Settings → Secrets and variables → Actions → New repository secret*:

   | Secret | Value |
   |---|---|
   | `ANDROID_KEYSTORE_BASE64` | the keystore file, base64 on one line |
   | `ANDROID_KEYSTORE_PASSWORD` | keystore password |
   | `ANDROID_KEY_ALIAS` | `hes` |
   | `ANDROID_KEY_PASSWORD` | key password |

   Make a key with
   `keytool -genkeypair -keystore hes-release.jks -storetype PKCS12 -alias hes -keyalg RSA -keysize 4096 -validity 36500`
   and `base64 -w0 hes-release.jks`. **Keep the keystore and password safe**: losing them means
   one more uninstall for every phone.
2. **A rising version code.** CI builds with `--build-number 1000+run_number`, so every build is
   newer than the one before it.

## The one last reinstall

Phones that have a build signed with an old throwaway key need one final reinstall:

1. In the old HES: **System → Updates & backup → BACKUP TO DOWNLOADS**. (The updater does this
   on its own and tells you when the new build has a different key.)
2. Uninstall HES, install the new APK.
3. **System → Updates & backup → RESTORE FROM FILE** and pick `Downloads/HES-backup-….json`.

From then on, every update installs in place.
