# Century Decor Studio Flutter and Android audit

Post-cleanup audit · 7 December 2026 · `app-cache`

The cleaned Flutter project has **106 reachable library files, zero analyzer errors or warnings, and 11 passing tests**. The cleanup removed **112 unused Dart library files** against source revision `75f4a98`, including the former onboarding, Home 2, legacy authentication, demo overlays and unused template widgets. The animation directory is excluded from packaging. The remaining cleanup opportunity is registered routes with no matching in-app navigation.

Production release signing is configured in Gradle and still needs to be verified with the enrolled upload key for `com.centurydecorstudio`. Laminate lookup uses the existing direct Design Navigator API as requested. The credential exposure risk associated with that integration remains.

## Release and privacy findings

| Priority | Finding | What remains |
|---|---|---|
| Release gate | **Production signing setup exists.** The release variant requires an explicit keystore and rejects the standard debug alias. The local keystore file is readable, but this audit did not verify the private-key password or match its certificate against Play Console. [Gradle configuration](android/app/build.gradle.kts#L14) · [Signing setup](README.md) | Match the keystore SHA-256 with the Play listing's upload certificate, supply the credentials locally and verify a newly signed bundle. [Google Play signing](https://support.google.com/googleplay/android-developer/answer/9842756) |
| P1 | **The direct laminate client includes a reusable bearer credential.** It keeps SKU, color and category lookup independent of an app-owned proxy. Its privilege and rotation status are unverified. [Design Navigator client](lib/core/network/api_client.dart) | Record the accepted exposure, ask the upstream owner to confirm scope and rotation options, and keep the direct integration working until an authorized replacement exists. |
| P1 | **Protected UI routes have no reactive authentication or profile redirect.** Routing chooses its first page from startup state. Private HTTP requests are checked separately by the Firebase interceptor. [Router](lib/router/router.dart#L23) · [API authentication](lib/core/network/firebase_auth_interceptor.dart) | Verify sign-out, session expiry, account switching and restored navigation. Add an auth/profile redirect if protected pages can persist after session state changes. |
| P1 | **Privacy policy and account deletion are missing from reachable navigation.** The app handles phone numbers, profile data, images and designs. The Android manifest has no explicit backup/data extraction policy. The ownerless legacy image cache is preserved outside the current scoped cache. [Navigation drawer](lib/features/home/presentation/widgets/home_drawer.dart) · [Android manifest](android/app/src/main/AndroidManifest.xml) · [Selected-image cache](lib/db/repositories/selected_images_repository.dart) | Provide a privacy policy and review retention, backups and Play Data safety disclosures. If accounts can be created from the app, provide in-app and web deletion mechanisms. [Google Play user data policy](https://support.google.com/googleplay/android-developer/answer/10144311) |
| P1 | **Network operations can wait indefinitely.** The main API, laminate client and user edits client set connect and receive timeouts to null. Some UI paths still print raw exceptions that can include paths or URLs. [Main API](lib/data/services/api_service.dart#L12) · [Laminate client](lib/core/network/api_client.dart) · [User edits](lib/features/camera_pages/data/services/user_edits_service.dart) · [Export](lib/features/camera_pages/presentation/pages/image_finalize_page.dart#L51) | Add operation-specific timeouts, cancellation and sanitized errors. Test uploads, generation and syncing on a slow or interrupted connection. |
| P2 | **Interrupted Android photo picks are not restored at startup.** Multiple picker paths exist and the app has no `retrieveLostData()` call. Edit routes rely on in-memory file extras. [Startup](lib/main.dart#L26) · [Camera picker](lib/features/camera_pages/presentation/pages/camera_pages_index.dart#L492) · [Router](lib/router/router.dart) | Recover the picker result after Android process death and provide a path back to a valid draft when an image is missing. |
| P2 | **Final Apply debits local credits before optional cloud sync.** SQLite commits the edit and usage debit together. If the subsequent server save fails, the user still has a locally saved edit and debit. Credit enforcement shown in this client is local. [Edit transaction](lib/db/repositories/edit_history_repository.dart#L90) · [Editor](lib/features/camera_pages/presentation/pages/image_edit_page.dart) | Clarify whether credits are install- or account-wide. Make sync status visible and reconcile retries without creating duplicate edits or charges. |
| P2 | **Login exposes support preview actions before a login attempt.** The drawer also uses fixed BSM contact details from a sample constants file. [Login page](lib/features/auth/presentation/pages/login_page.dart#L84) · [Drawer](lib/features/home/presentation/widgets/home_drawer.dart) · [Contact configuration](lib/core/constants/sample_bsm_contact.dart) | Confirm the intended release support flow and verify the contact details with the app owner. |
| P2 | **Startup and release coverage are incomplete.** Firebase, GetStorage and SQLite initialize before `runApp`. Android release lint is disabled. Existing tests cover widgets and auth interception. [Startup](lib/main.dart#L26) · [Release lint](android/app/build.gradle.kts#L96) | Add a recoverable initialization screen, enable release lint, and exercise the signed release on a device. |

## Android permissions and build

The Android source requests camera and network access, explicitly removes broad storage and media permissions and microphone access, and declares camera hardware and autofocus optional. Android 10 and later use MediaStore for the default gallery export. Older Android and user-selected export destinations use the system document picker. The camera page handles missing hardware, denial and return from Settings. [Android manifest](android/app/src/main/AndroidManifest.xml) · [Native gallery export](android/app/src/main/kotlin/com/centurydecorstudio/MainActivity.kt) · [Finalize page](lib/features/camera_pages/presentation/pages/image_finalize_page.dart) · [Camera tests](test/camera_permissions_test.dart)

Gradle built a fresh **218.1 MiB debug APK**. Its 181 Flutter project assets total **35.3 MiB uncompressed** and include the seed database. The cleaned animation folder is absent. The fresh merged release manifest for `com.centurydecorstudio` confirms minimum SDK 24, target SDK 36, optional camera hardware and the absence of broad storage/media and microphone permissions. Target 36 meets the current Play requirement for Android phone app submissions. The release signing check stopped because no signing values were configured in this checkout. No release AAB was produced. [Google Play target API requirements](https://support.google.com/googleplay/android-developer/answer/11926878)

On-device tests are still needed for denial and permanent denial, camera resume, gallery import, shared storage export, provider cancellation, 16 KB page-size devices, and OTP on a Play-signed APK. ADB listed no connected device. Deployed Firebase rules, Play Console settings and live backend contracts were outside verification.

## Pages and navigation

| Flow | Current routes and checks |
|---|---|
| Login and profile | `/login` → Firebase phone OTP → `/otp` → `/profile_setup` or Home. The existing profile view is `/profile`. Both login support preview routes have live buttons. |
| Catalog and tips | Home handles browsing, search, trending, favorites and uploads. The drawer opens `/tips`. `/heart` starts Home in favorites mode. Its production reference outside the router only controls drawer highlighting, and the route is covered by the menu test. |
| Camera and import | Home and color picking can open `/camera`. Camera capture waits for **Use Photo** before uploading. Images used only for color picking stay local. Catalog and imported photos proceed through separate preview routes. |
| Editor | Both app preview flows open `/image_edit_scroll_page`, whose wrapper renders the main `ImageEditPage`. Generation, comparison inside the editor, color selection and finalize remain wired. |
| Export | `/image_finalize` captures the final design and offers share and save. Actual platform picker and gallery behavior still need testing. |
| Remaining route candidates | `/image_edit_page` and `/compare` are registered and require file extras. No production caller outside the router was found. Confirm any supported external or internal deep links before removing these entries. Removing the standalone editor route would not remove the editor class used by the scroll route. |

Source references [Router](lib/router/router.dart) · [Catalog preview](lib/features/camera_pages/presentation/pages/image_preview_page.dart) · [Upload preview](lib/features/camera_pages/presentation/pages/image_upload_preview_page.dart) · [Editor wrapper](lib/features/camera_pages/presentation/pages/image_edit_scroll_page.dart) · [Menu test](test/app_bar_menu_test.dart).

## API and local data inventory

| Service | Current app usage |
|---|---|
| Decor Studio API | Catalog browsing, text and image search, trending, favorites and upload list/delete. New image uploads use initialization, signed storage PUT and completion. Active AI generation uses `/tryon/generate`, and feedback uses `/tryon/feedback` with separate signed file uploads. Fake OTP, older try-on versions and unused product wrappers were removed. |
| User edits | GET and POST `/me/edits` and local history reconciliation. Client auth scopes these requests. Server-side ownership and cross-account handling need staging checks. |
| Design Navigator | Direct SKU, nearest-color and paginated category lookups using the existing integration. The incremental laminate method is still declared with no caller found. |
| Firebase | Phone authentication, ID tokens and cloud profile metadata/photos. Deployed Auth settings, Storage rules, retention and account deletion remain unverified. |
| Local data | SQLite image selection and edit history are scoped by owner in service code. The animation cleanup leaves the packaged seed database in use. GetStorage holds local cache and preferences. |

Source references [Decor Studio API](lib/data/services/api_service.dart) · [Edit service](lib/features/camera_pages/data/services/user_edits_service.dart) · [Laminate endpoints](lib/core/network/apis/laminate_api.dart) · [Cloud profile](lib/data/services/profile_cloud_sync.dart) · [SQLite core](lib/db/db_core.dart).

## Cleanup results and verification

- **Source inventory.** A fresh import/export/part traversal from `lib/main.dart` and test/tool entry points reached all 106 Dart library files. This measures file reachability. Public methods inside reachable files and unlinked registered routes still need call-site review before removal.
- **Assets.** The retired animation directory contains **14.4 MiB** of source files and is excluded from the build. The source copies are still in the repository. The packaged seed database, auth images, room images and laminate data have live references or can be loaded from data-driven paths. Avoid deleting assets in those groups solely by string matching.
- **Quality checks.** Dart analysis emitted **0 errors, 0 warnings and 197 informational lints**. All **11 Flutter tests passed**. The old template counter test was removed because this app has no counter screen.
- **Next release checks.** Verify the upload certificate and sign a new AAB, test a Play internal release and OTP, and run real camera/import/export and account-switch checks. Address the privacy and timeout findings before wider distribution.
