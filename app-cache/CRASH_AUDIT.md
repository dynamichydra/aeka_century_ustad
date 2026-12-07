# Century Decor Studio crash and startup audit

7 December 2026 · Android release APK and AAB · `com.centurydecorstudio` version `1.0.1+1`

The signed APK reached the login screen on all three offline cold starts, but every launch logged an **unhandled Flutter exception in the offline snackbar**. The app process stayed alive during the test. The native Firebase app initialized successfully, and native SQLite copied and opened the database on first launch and reopened it on subsequent launches.

## Reproduced offline startup exception

The release APK was installed on a disposable Android API 37 emulator with airplane mode enabled and Wi-Fi disabled. On each cold start, the process reached login and then logged `Null check operator used on a null value`. The stack was consistent:

```text
ScaffoldMessenger.of
TLoaders.customToast                     lib/utils/popups/loaders.dart:11
MyApp.build.<anonymous closure>         lib/main.dart:76
```

The connectivity listener wraps `MaterialApp.router`, so its callback context has no ancestor `ScaffoldMessenger`. An offline event calls the snackbar as soon as the listener receives it. Use a context inside the application messenger or a `scaffoldMessengerKey` with a mounted-state check. Test initial offline launch and losing connectivity after login. The native crash log was empty in this run. [Connectivity listener](lib/main.dart#L73) · [Snackbar helper](lib/utils/popups/loaders.dart#L10)

## Firebase

- **Verified:** Android package, Firebase project ID and Firebase app ID agree between the local Android configuration and Flutter options. The release APK logs successful native Firebase initialization before SQLite startup. [Firebase options](lib/firebase_options.dart) · [Android Firebase config](android/app/google-services.json)
- **OTP is still unverified end to end.** No SMS was requested. For a locally signed APK, register the tested certificate fingerprints in Firebase. For a Play-installed APK, verify the Play app-signing fingerprints as well. Firebase requires SHA-256 for Play Integrity and SHA-1 for the reCAPTCHA fallback. Confirm the Phone provider, SMS region policy, reCAPTCHA and entitlement using a configured test number or an internal Play release. [Firebase phone authentication](https://firebase.google.com/docs/auth/android/phone-auth)
- **Sign-in can leave a stalled UI.** The OTP request future is completed by specific Firebase callbacks, while the automatic-retrieval timeout only records the verification ID. Give the UI request its own bounded failure/retry path and test lost callbacks and aborted reCAPTCHA. [OTP repository](lib/data/repositories/auth_repository.dart#L44)
- **Signed-in startup can wait on profile cloud reads.** An incomplete cached profile triggers profile metadata and photo reads, each with a 30-second timeout, before `runApp`. A device with an existing account and unreliable connectivity may appear stuck on splash. The signed-out emulator run did not exercise this path. Render a startup shell and load or retry cloud profile data after local startup. [Startup](lib/main.dart#L26) · [Profile restore](lib/db/repositories/local_user_profile_repository.dart#L82) · [Cloud timeouts](lib/data/services/profile_cloud_sync.dart#L23)
- **Auth data is persisted twice.** Firebase manages its own session while the app also writes session data, including tokens, to GetStorage. Debug auth traces can contain credentials. Review whether the extra copy is needed and redact debug logs before sharing them. [Auth storage](lib/features/auth/data/auth_storage.dart#L10) · [Auth logging](lib/utils/logging/auth_logger.dart#L8)

## Native SQLite

- **Verified on Android:** The APK contains the same seed database as the workspace. The first emulator launch logged successful copying and opening of the bundled database. Later cold starts opened the existing database and reached login. [Bootstrap](lib/db/db_core.dart#L19)
- **Verified with SQL fixtures:** The seed integrity check passed. A temporary copy accepted current schema creation and an older synthetic user profile/edit schema. Adding the missing columns was repeatable and preserved the fixture records. This exercised SQL on a disposable database. A real upgrade from a previously installed APK and editor-generated writes still need device testing. [Migration helper](lib/db/db_core.dart#L73) · [Edit schema](lib/db/repositories/edit_history_repository.dart#L39) · [Profile schema](lib/db/repositories/local_user_profile_repository.dart#L45)
- **Unrecoverable startup errors are possible.** A deliberately corrupt SQLite fixture failed to open. In app source, SQLite setup errors are rethrown and startup has no Flutter error UI before `runApp`. The seed copy also writes directly to the destination, so process termination during first-run copying can leave an incomplete file that a later launch treats as an existing database. Use a temporary file and atomic rename, surface a startup error with retry, and preserve existing user data when attempting recovery. The corrupt-file crash was inferred from this startup path and was not injected into the release APK. [Database open and seed copy](lib/db/db_core.dart#L19) · [Startup sequence](lib/main.dart#L26)
- **Legacy row parsing can still fail.** Selected-image and edit rows parse stored dates directly. A malformed imported or upgraded row can throw when loading those lists. Handle invalid rows or validate them on migration with a saved-data fixture. [Selected image model](lib/db/models/selected_image_data.dart) · [Edit history model](lib/db/models/edit_history_data.dart)

## Android release and other failure paths

| Check | Result |
|---|---|
| Release signing | The APK signature and AAB signature verified. Both certificates match the local `upload` certificate fingerprint provided for this audit. Enrollment in Play Console remains unverified. |
| Android and native libraries | APK packaging reports minimum API 24 and target API 36. The installed APK passed ZIP alignment verification and all 12 inspected arm64/x86-64 libraries have at least 16 KB ELF load alignment. The emulator used 4 KB pages, so 16 KB runtime validation remains open. [Android page-size guide](https://developer.android.com/guide/practices/page-sizes) |
| App update version | Version name is `1.0.1`, version code is still `1`. If code 1 was previously uploaded for this app, use a higher build number before uploading an update. [Project version](pubspec.yaml#L19) |
| Network and media | Main, laminate and user-edits clients lack connect/receive deadlines. Android picker process-death recovery is still absent. Test offline/slow generation, upload interruption, draft restoration and real camera/export after the snackbar fix. [API service](lib/data/services/api_service.dart#L12) · [Android picker](lib/features/camera_pages/presentation/pages/camera_pages_index.dart) |
| Build warnings | The Kotlin plugin migration warning remains a future compatibility item. Neither it nor the font tree-shaking messages blocked this signed artifact. |
| Automated checks | All 11 Flutter tests passed. Dart analysis reported zero errors and warnings and 197 informational lints. The release emulator found a startup exception that the widget suite missed. |

Fix the offline snackbar first and repeat the signed offline cold-start check with the Flutter log clean. Then verify signed-in startup, OTP and profile restore on an internal Play build, followed by a real upgrade with existing SQLite history. No live OTP, authenticated screens, real camera/export, deployed Firebase Storage rules, or upgrade of an existing user's app were exercised in this audit.
