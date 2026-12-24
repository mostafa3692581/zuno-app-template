# Zuno app template

This repository is a starting point that Zuno fills in for you: it turns a web app into
installable files. Every build runs on **your own GitHub Actions minutes** (free plan:
2,000 minutes a month), so nothing here costs money and the code stays in your repo.

## What you get from a build

Open the **Actions** tab, pick the latest `Build app` run, and download the artifacts:

| Artifact | File | Use it for |
| --- | --- | --- |
| `app-apk` | `<name>.apk` | Install directly on an Android phone (sideloading). |
| `app-aab` | `<name>.aab` | Upload to Google Play Console. |
| `app-exe` | `App-Setup-<version>.exe` | Install on Windows. |

## Where the app code lives

- `www/index.html` — the app itself. Everything the app shows and does is in this file
  (or in files you add next to it under `www/`).
- `electron/main.js` — the Windows window that opens `www/index.html`.
- `package.json` — app name, version, and the Windows installer settings.

## Signing, honestly

Android requires every APK/AAB to be signed. If this repository has no keystore secret,
the workflow generates a **throwaway key for that build**:

- the APK installs fine on a phone;
- the AAB is signed, but the key is thrown away, so **you cannot upload it to Google Play**
  and you cannot update an installed app with a later build (Android refuses a different key).

To own the key, create one and add it as repository secrets (Settings → Secrets and
variables → Actions):

```
keytool -genkeypair -v -keystore my-release.keystore -alias myapp \
  -keyalg RSA -keysize 2048 -validity 10000
base64 -w0 my-release.keystore    # put this in ZUNO_KEYSTORE_B64
```

| Secret | Value |
| --- | --- |
| `ZUNO_KEYSTORE_B64` | the base64 of your keystore file |
| `ZUNO_KEYSTORE_PASSWORD` | the keystore password |
| `ZUNO_KEY_ALIAS` | the key alias (`myapp` above) |
| `ZUNO_KEY_PASSWORD` | the key password (same as the keystore password if you used one) |

With those set, every build is signed with your key and Play uploads work.

## Limits

- One screen, a prototype, a small tool: this works end to end.
- A big app with accounts, a server, a database: it needs more than one HTML file and a
  real backend. Zuno's team layer can write that, but it takes more turns and the result
  still needs testing on a real device.
- The Windows installer is not code-signed, so Windows SmartScreen will warn the first
  time someone runs it ("More info" → "Run anyway").
