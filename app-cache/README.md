# Century Decor Studio

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## API authentication

Production profile reads and writes use the Ustaad API authenticated with the
Firebase ID token. The API stores name, email, phone, address, mother tongue,
and occupation in PostgreSQL, and the app mirrors the result to its device
database. The runtime database lives at
`getDatabasesPath()/app.db` (on the iOS simulator, the app data container's
`Documents/app.db`). The bundled `assets/db/app.db` is the seed copied when the
app first opens the database.

For a separate deployment that implements `/auth/login`, `/auth/refresh`, and
`/users/me`, set `--dart-define=API_BASE_URL=https://your-api-host` when running
or building Flutter. That deployment uses its own access and refresh tokens.

## Release signing

Android release APKs and bundles require the existing Play upload key for
`com.centurydecorstudio`. For a first release, use the upload key enrolled for
this app. Debug builds continue to use Android's debug signing configuration.

Use the ignored `android/key.properties` file with the keys `storeFile`,
`storePassword`, `keyAlias`, and `keyPassword`. Resolve relative keystore paths
from `android/`. CI can inject the values as `CENTURY_ANDROID_KEYSTORE`,
`CENTURY_ANDROID_STORE_PASSWORD`, `CENTURY_ANDROID_KEY_ALIAS`, and
`CENTURY_ANDROID_KEY_PASSWORD`. Environment values take precedence. Keep
credentials and keystore bytes in the CI secret store.

Build with `flutter build appbundle --release`. Check the signing certificate
against Play Console and test OTP on the release distribution. Firebase phone
authentication needs the applicable Android signing fingerprints, including
the Play app-signing certificate when Play re-signs delivered APKs.
