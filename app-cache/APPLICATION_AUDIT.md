# Century Decor Studio Flutter and Android audit

7 December 2026 · Working project `app-cache`

The Android release needs production signing, narrower media permissions, and a recoverable camera flow. The most urgent data issues are a credential-like literal in source, verbose API logging, and edit history queries that can mix local accounts. The application also ships roughly 50 MiB of Flutter assets in the inspected release APK. Several large assets and older implementations are candidates for removal.

This audit covers the current Flutter source and Android wrapper, the existing release APK and merged manifest, Dart analysis, and the Flutter widget suite. The November 26 APK predates the current working changes. UI findings are based on source tracing and widget tests because ADB listed no connected device. Production services, Firebase rules, Play Console declarations, and sibling apps were outside verification. No live requests were sent to app APIs.

## Priority findings

| Priority | Finding and impact | Action |
|---|---|---|
| P0 | **Debug-signed release.** The release Gradle block selects the debug key, and APK signature verification reports `CN=Android Debug`. The package ID is `com.example.century_ai`. [Gradle](android/app/build.gradle.kts#L32) | Configure protected release signing, settle package ID against any existing Firebase and Play listings, and verify the signed AAB and release phone auth. |
| P0 | **Credential-like literal in tracked source.** The commented provider integration contains a secret-shaped value. Its validity was not tested. [Legacy provider code](lib/utils/api/gemini_image_service.dart#L36) | Ask the credential owner to identify and rotate or revoke it if real, review repository exposure, and remove the literal through the normal security process. |
| P1 | **Export requests All Files Access.** Android export asks for special storage access and writes directly under shared storage. The manifest also requests broad image and video reading. Play restricts these permissions and the image import paths already use pickers. [Manifest](android/app/src/main/AndroidManifest.xml#L3) · [Export](lib/features/camera_pages/presentation/pages/image_finalize_page.dart#L152) · [Play permissions policy](https://support.google.com/googleplay/android-developer/answer/16558241) | Use MediaStore for gallery saves on API 29+, the Storage Access Framework for user-selected destinations, and the system picker for imports. Keep only the legacy compatibility permissions proven necessary. [Android shared media guidance](https://developer.android.com/about/versions/14/changes/partial-photo-video-access) |
| P1 | **Camera startup has no recovery screen.** Camera init is launched without handling an empty camera list or initialization denial. The loading screen offers no gallery fallback. The active state has no app lifecycle observer. [Camera initialization](lib/features/camera_pages/presentation/pages/camera_pages_index.dart#L537) · [Loading screen](lib/features/camera_pages/presentation/pages/camera_pages_index.dart#L978) | Show a recoverable permission or hardware error with gallery and retry actions. Release and recreate the controller on relevant lifecycle transitions. |
| P1 | **Local history isolation is incomplete.** Edit rows have an owner and the owner-list query filters by it. The editor and comparison also use furniture/session lookups that omit the owner filter. A shared catalog item can match edits from another account on the same device. The selected-image store is keyed by product ID without an owner predicate. [History repository](lib/db/repositories/edit_history_repository.dart#L118) · [Editor](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L568) · [Comparison](lib/features/camera_pages/presentation/pages/compare_image_page.dart#L72) · [Selected images](lib/db/repositories/selected_images_repository.dart#L53) | Scope private reads, updates, deletes, and file references by current UID. Test two users sequentially on one device, including migrated rows and logout. |
| P1 | **API logs include request and response bodies.** Unconditional log calls include signed upload URLs, request data, image URLs, and local paths. The separate laminate client also prints bodies and responses. [Main API logging](lib/data/services/api_service.dart#L12) · [Signed URL logging](lib/cubit/image_edit/image_edit_cubit.dart#L431) · [Laminate client](lib/core/network/api_client.dart#L26) | Remove signed URLs and personal payloads from logs. Retain sanitized endpoint names, timings, status codes, and correlation IDs. |
| P1 | **Navigation and API auth can fall out of sync.** Login and profile completion choose the router’s initial location, but protected routes have no ongoing redirect. The API interceptor can continue with no bearer token after a token retrieval failure. Backend authorization and the documented unauthenticated fallback still need confirmation. [Router](lib/router/router.dart#L22) · [Auth interceptor](lib/core/network/firebase_auth_interceptor.dart#L10) | Guard protected routes against auth/profile state changes and fail closed for account-scoped operations. Verify backend UID enforcement separately. |
| P1 | **Requests can stall and 401 retry needs correction.** The main Dio instance has no connect or receive deadline. Its queued error interceptor awaits a new call on the same client, which can queue another error behind the first. Replayed multipart bodies also need to be rebuilt if already consumed. [Dio configuration](lib/data/services/api_service.dart#L12) · [Retry](lib/core/network/firebase_auth_interceptor.dart#L46) | Set per-operation deadlines and cancellation. Test failed retries, concurrent refresh, multipart replay, and idempotency for writes. |
| P1 | **Privacy and account controls are missing from the live navigation.** The app collects a phone number, profile details and photos, and can upload design images. The reachable drawer has logout but no identified account deletion or privacy policy action. [Profile cloud sync](lib/data/services/profile_cloud_sync.dart#L14) · [Drawer](lib/features/home/presentation/widgets/home_drawer.dart#L100) | Provide a privacy policy and data lifecycle. If sign-in can create an account in the app, provide discoverable in-app and web deletion paths and verify deletion across Firebase, the API, and local storage. [Google Play user data policy](https://support.google.com/googleplay/android-developer/answer/10144311) |
| P2 | **Final Apply can debit locally while cloud sync fails.** The history row and usage counter commit together, which prevents a local partial debit. The 30-credit counter is SQLite-only in the inspected client, and a failed server save still leaves the debit and local edit in place. [Credit transaction](lib/db/repositories/edit_history_repository.dart#L88) · [Apply sequence](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L4842) | Clarify whether credits are per install or per account. If account-wide, enforce them server-side. Surface local/pending status and sync errors and use an idempotent retry. |
| P2 | **Image import has no Android lost-result recovery.** Multiple image picker paths exist and the code scan found no `retrieveLostData()` call. Some route transitions also require in-memory `File` payloads. [Home picker](lib/features/home/presentation/pages/home.dart#L418) · [Profile picker](lib/features/auth/presentation/pages/profile_setup_page.dart#L138) · [Preview routes](lib/router/router.dart#L127) | Recover interrupted picks at startup and persist draft IDs or reconstructable inputs for long camera and edit flows. |
| P2 | **Preview screens appear in the live login UI.** “Login limit reached” and “No account found” are buttons that open preview routes even before the user attempts login. [Login page](lib/features/auth/presentation/pages/login_page.dart#L84) | Drive these screens from real outcomes, or restrict the preview links to internal builds. |
| P2 | **Startup has no Flutter recovery surface.** Firebase, GetStorage, database initialization and profile loading run before `runApp`. [Startup](lib/main.dart#L28) | Render an early loading/error shell and cover database initialization and migration failures. |
| P2 | **Build quality gates are weak.** Android release lint is disabled and the existing widget suite is red. [Gradle](android/app/build.gradle.kts#L47) · [Smoke test](test/widget_test.dart#L14) | Replace the template counter test with a real app-entry smoke test using injected dependencies. Run Dart analysis, widget tests, release lint and signed AAB inspection in CI. |

## Android configuration and permissions

The stored release manifest declares minimum SDK 24 and target SDK 36. Target 36 meets the current Android phone app submission target. The stored build enables code and resource shrinking. Namespace and app ID use the example package and the inspected artifact reports version `1.0.0+1`. For Play updates, verify the next version code and signing identity against the existing listing. [Target API requirements](https://support.google.com/googleplay/android-developer/answer/11926878)

| Manifest declaration | Observed use and disposition |
|---|---|
| `INTERNET`, `ACCESS_NETWORK_STATE` | API calls, Firebase, image downloads and connectivity state. Keep. |
| `CAMERA`, required `android.hardware.camera.any` | Active camera screen. If gallery-only use is supported, consider optional hardware and test that the effective manifest supports compatible devices. |
| `RECORD_AUDIO` | Merged through a dependency. Still capture sets `enableAudio: false`. Remove from the effective manifest after confirming there is no supported recording feature. |
| `MANAGE_EXTERNAL_STORAGE` | Runtime request in the Android export flow. Replace direct path writes. |
| `WRITE_EXTERNAL_STORAGE` through API 29 and merged `READ_EXTERNAL_STORAGE` | Compatibility paths and library declarations. Recheck exact Android 24–28 needs after moving to scoped storage. |
| `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO` | Broad Android 13+ declarations. Source shows user-selected image imports and saving exports. Validate removal in the rebuilt manifest and test import/export. |
| Google services and signature-scoped receiver permissions | Dependency infrastructure. Review provenance in the merger report and keep permissions required by Firebase and AndroidX. |

The launcher activity is exported. Additional exported components in the merged manifest belong to dependencies and should be reviewed against their intent filters and component-level permissions after rebuilding. The main manifest does not explicitly configure backup/data extraction or cleartext policy. Make a deliberate backup choice for SQLite, private images and preference files. Verify edge-to-edge rendering, keyboard insets, and system back behavior on the target SDK.

## Pages and UI flows

| Flow | Source-traced path and review result |
|---|---|
| Auth | Login → Firebase phone OTP → profile setup or home. Keyboard tests pass for Login and OTP. Exercise auto verification, bad/expired OTP, resend, app resume, network loss, and the release-signed Android build. |
| Profile | Setup and view routes share the same page. The client keeps a local profile and uses Firebase Storage for cloud details and photo. Verify loading from another device, failed photo sync, and account switch isolation. |
| Browse | Home, catalog filters, trending, favorites, uploads, drawer and camera tips. `/heart` opens favorites, `/star` renders regular Home, and `/home_2` registers a second implementation with no regular inbound navigation found. Check pagination and late responses when switching tabs or searches. |
| Capture and import | Camera, gallery and image upload branch into image previews. Test denied/permanently denied permission, no camera, no flash, stop/resume, picker cancellation, low memory and portrait/landscape. |
| Preview | Catalog preview and upload preview pass image, category and identifiers to edit routes. Two routes decode loosely typed map payloads and show a plain error when a file is absent. Use typed route data and add a return path from missing or expired drafts. |
| Edit and compare | Standard and scroll edit routes remain reachable. The main editor combines region selection, laminate/color lookup, generation, compare, undo/redo, feedback, measurement and usage. Test both entry paths with real images, long generation, cancellation, network loss and repeated Apply. Check TalkBack labels, touch target sizes and text scaling for icon-only controls. |
| Finalize | Export and share run from the edited image. Android folder selection attempts to translate a content URI into a filesystem path, which is unreliable for document providers and secondary volumes. Test destination cancellation, existing output names, storage exhaustion, successful gallery visibility and Android Sharesheet behavior. [Folder selection](lib/features/camera_pages/presentation/pages/image_finalize_page.dart#L418) |
| Onboarding and support | Onboarding is registered but bypassed at normal startup. Login support preview links are live. Drawer placeholder screens are cleanup candidates once product ownership is confirmed. |

## API and data inventory

| Client | Calls and user data | Verification focus |
|---|---|---|
| Decor Studio API | Browse by featured, interior, exterior, room, group and product. Similar and trending reads, text search, multipart image search, favorite list/add/remove and upload list/delete. | Confirm response contracts, pagination, cancellation, per-user authorization and status-specific error states. |
| Upload pipeline | `POST /upload/init`, signed storage PUT, then upload completion. The API layer also contains the older multipart `/upload` path. | Set maximum file size and supported types, handle orphaned uploads and check that cancel or retry cannot duplicate completed records. |
| Generation and feedback | Active V4 uses `POST /tryon/generate` with room and pattern images, selection coordinates and optional dimensions. Feedback sends image URLs, IDs and geometry to `/tryon/feedback`, then uploads files to signed URLs. Earlier try-on endpoints remain implemented. | Verify processing disclosure, retention, timeout behavior, URL redaction and recovery when one stage succeeds and another fails. |
| User edits | GET and POST `/me/edits` through a separate service. Upload includes edited image and furniture ID. The editor combines remote and SQLite history. | Verify cloud/local reconciliation, owner filtering, duplicate handling and user-visible sync status. |
| Design Navigator | POST `findBySKUId/search`, `/find-nearest-laminates`, and `findByCategory/paginated`. `laminates/incremental` is declared with no call site found. | Confirm endpoint contracts and keep the local laminate cache bounded. The current GetStorage cache uses 14-day expiry and removes stale entries during reads. |
| Firebase | Phone authentication and Firebase ID tokens, profile metadata/photo under UID-based Storage paths, and reads of original/processed furniture images. | Review deployed Storage rules, token configuration, privacy disclosures, retention, backup policy and deletion. The client source establishes paths and calls. |

Main references [API service](lib/data/services/api_service.dart), [Laminate service](lib/core/network/apis/laminate_api.dart), [User edits service](lib/features/camera_pages/data/services/user_edits_service.dart), [Profile cloud sync](lib/data/services/profile_cloud_sync.dart), [Laminate cache](lib/core/network/cache/laminate_cache_service.dart).

## Unused code and package size

- **Analyzer-confirmed unused declarations.** 54 diagnostics across 14 imports, 13 locals, 10 fields and 17 elements. The appendix gives the file, line, and diagnostic. The camera screen alone includes unused crop and overlay code and a large commented prior implementation.
- **Unreachable file candidates.** A Dart import/export/part walk from `lib/main.dart` reached 111 of 218 Dart files. The 107 others are listed in the appendix. Review legacy `lib/auth/`, `features/home/screens/`, `demo_overlay/`, duplicate themes/constants, template widgets, `lib/scratch.dart`, and placeholder HTTP/AI code first. Reachability here means a source dependency path. Review test, tooling and alternate entry points before deleting.
- **Unused public code inside reachable files.** Examples include legacy fake OTP methods in `ApiService`, the unrouted `imageEdit2` constant, and the incremental laminate client method. Keep versioned upload and try-on code until call sites and fallback behavior are confirmed.
- **Dependency cleanup.** `uuid` and `http_parser` are imported directly without direct declarations. Add them for the current usages. Review runtime dependencies that appear tied to unreachable code, especially `google_generative_ai` and `data_table_2`. Move icon and splash generators into dev dependencies if app imports and generation commands confirm tool-only use.
- **Repository cleanup.** The tracked root `app.db` is empty. Keep the distinct `assets/db/app.db` seed used by the app. Review tracked `data.json`, `large_assets.txt` and `imgs/` design references for repository value. Local `build/` measured 4.3 GB and is already ignored, as are `.dart_tool/` and `.DS_Store`.
- **APK footprint.** The stored universal release APK is approximately 108 MiB. Its packaged Flutter assets are approximately 49.7 MiB uncompressed. The largest groups are `images` (24.4 MiB), `transaparent` (17.4 MiB), and `DECO` (6.1 MiB). Native libraries include arm64, ARMv7 and x86-64. Compare the Play-delivered download size using an AAB before setting a budget.
- **Asset cleanup candidates.** Whole-directory bundle entries include generic commerce and demo animations. Large examples include `creating-product.gif` (6.1 MiB), `uploading-files-from-computer-to-cloud-storage.gif` (2.1 MiB), `sammy-line-travel-backpack-with-passport-and-air-ticket.gif` (1.9 MiB), `sammy-line-workout.gif` (1.1 MiB), and the order-complete Lottie animation (1.1 MiB). Trace symbol and data-driven uses before removing files. Room and laminate images can be loaded through data lookups, so a missing string literal is weak evidence. The manifest also lists `person.svg` and `ai_search.png` individually under an already declared directory.

## Verification and order of work

1. **Release readiness.** Verify production signing and Firebase fingerprints. Replace broad media access and rebuild the merged manifest. Confirm Play Data safety and applicable deletion paths.
2. **Privacy and reliability.** Rotate the credential if real, redact logs, enforce user ownership, and make the camera and auth flows recoverable. Verify denied, revoked and permanently denied permission and account switching in a signed build.
3. **API and editor correctness.** Set timeouts, correct token retries, and validate partial upload and Apply recovery. Test interruption during generation, repeated Apply, failed sync, and delete/restore behavior.
4. **Cleanup and performance.** Remove verified dead code/assets in small changes. Compare the Flutter bundle inventory and Play download estimate, and profile image decoding with large photos and repeated edits.
5. **Coverage.** Add Android integration coverage for OTP, camera/gallery, preview, generate, compare, save/share and sign-out. Cover API 24–28 for any retained legacy path, API 29, API 33–34 and API 36. Include fresh install, upgrade, low memory, offline and accessibility checks.

Dart analysis emitted 58 warnings and 339 infos with zero errors reported. Flutter tests finished **5 passed, 1 failed**. The failed template counter test throws `[core/no-app]` before reaching its assertion. The passing tests cover the app-bar menu, auth keyboard on both screens, and two credit UI cases. The APK signature and archive contents were inspected locally. On-device interactions, backend data behavior, a fresh release build and visual accessibility remain unverified.

## Appendix

### Analyzer unused declarations

- [lib/common/widgets/section/section_header.dart:2](lib/common/widgets/section/section_header.dart#L2) — Unused import: 'package:century_ai/core/constants/colors.dart'.
- [lib/common/widgets/section/section_header.dart:3](lib/common/widgets/section/section_header.dart#L3) — Unused import: 'package:century_ai/core/constants/sizes.dart'.
- [lib/core/constants.dart:1](lib/core/constants.dart#L1) — Unused import: 'package:flutter/material.dart'.
- [lib/cubit/image_edit/image_edit_cubit.dart:16](lib/cubit/image_edit/image_edit_cubit.dart#L16) — Unused import: 'dart:typed_data'.
- [lib/cubit/image_edit/image_edit_cubit.dart:393](lib/cubit/image_edit/image_edit_cubit.dart#L393) — The value of the local variable 'originalImg' isn't used.
- [lib/features/camera_pages/data/services/preview_service.dart:5](lib/features/camera_pages/data/services/preview_service.dart#L5) — The value of the field '_dio' isn't used.
- [lib/features/camera_pages/presentation/pages/camera_pages_index.dart:7](lib/features/camera_pages/presentation/pages/camera_pages_index.dart#L7) — Unused import: 'package:century_ai/features/camera_pages/presentation/widgets/upload_loader_dialog.dart'.
- [lib/features/camera_pages/presentation/pages/camera_pages_index.dart:14](lib/features/camera_pages/presentation/pages/camera_pages_index.dart#L14) — Unused import: 'package:century_ai/cubit/products/products_cubit.dart'.
- [lib/features/camera_pages/presentation/pages/camera_pages_index.dart:16](lib/features/camera_pages/presentation/pages/camera_pages_index.dart#L16) — Unused import: 'package:century_ai/db/models/selected_image_data.dart'.
- [lib/features/camera_pages/presentation/pages/camera_pages_index.dart:17](lib/features/camera_pages/presentation/pages/camera_pages_index.dart#L17) — Unused import: 'package:century_ai/db/repositories/selected_images_repository.dart'.
- [lib/features/camera_pages/presentation/pages/camera_pages_index.dart:721](lib/features/camera_pages/presentation/pages/camera_pages_index.dart#L721) — The declaration '_cropToOverlay' isn't referenced.
- [lib/features/camera_pages/presentation/pages/camera_pages_index.dart:1209](lib/features/camera_pages/presentation/pages/camera_pages_index.dart#L1209) — The declaration '_CaptureOverlay' isn't referenced.
- [lib/features/camera_pages/presentation/pages/compare_image_page.dart:6](lib/features/camera_pages/presentation/pages/compare_image_page.dart#L6) — Unused import: 'package:century_ai/core/constants/image_strings.dart'.
- [lib/features/camera_pages/presentation/pages/compare_image_page.dart:7](lib/features/camera_pages/presentation/pages/compare_image_page.dart#L7) — Unused import: 'package:century_ai/features/camera_pages/data/dummy_data.dart'.
- [lib/features/camera_pages/presentation/pages/compare_image_page.dart:389](lib/features/camera_pages/presentation/pages/compare_image_page.dart#L389) — The declaration '_buildOverlayButtons' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:125](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L125) — The value of the field '_isEditVisible' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:165](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L165) — The value of the field '_isLoadingEdits' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:170](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L170) — The value of the field '_maskFillPath' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:171](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L171) — The value of the field '_maskEdgePath' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:185](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L185) — The value of the field '_containScale' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:843](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L843) — The declaration '_activeCategoriesMap' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:875](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L875) — The declaration '_decodeMaskImage' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:1153](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L1153) — The value of the local variable 'canRedo' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:1524](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L1524) — The declaration '_buildAreaInputSection' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:2242](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L2242) — The value of the local variable 'imgL' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:2243](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L2243) — The value of the local variable 'imgR' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:2244](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L2244) — The value of the local variable 'imgT' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:2245](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L2245) — The value of the local variable 'imgB' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:3006](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L3006) — The value of the local variable 'viewSize' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:3121](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L3121) — The value of the local variable 'horizontalArrowTop' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:3128](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L3128) — The value of the local variable 'verticalArrowLeft' isn't used.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:3259](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L3259) — The declaration '_handleRedo' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:3276](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L3276) — The declaration '_recalculateArea' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:3323](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L3323) — The declaration '_buildDisplayLabel' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:3354](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L3354) — The declaration '_buildInlineEditor' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:3428](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L3428) — The declaration '_buildGeneratingBlock' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:3495](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L3495) — The declaration '_buildDashedBox' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_edit_page.dart:5629](lib/features/camera_pages/presentation/pages/image_edit_page.dart#L5629) — The declaration '_buildPreviewApprovalBar' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_preview_page.dart:51](lib/features/camera_pages/presentation/pages/image_preview_page.dart#L51) — The value of the field '_exploreImages' isn't used.
- [lib/features/camera_pages/presentation/pages/image_preview_page.dart:362](lib/features/camera_pages/presentation/pages/image_preview_page.dart#L362) — The declaration '_handleEdit' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_preview_page.dart:731](lib/features/camera_pages/presentation/pages/image_preview_page.dart#L731) — The declaration '_buildExploreThumbnail' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_preview_page.dart:772](lib/features/camera_pages/presentation/pages/image_preview_page.dart#L772) — The declaration '_buildBoundingBox' isn't referenced.
- [lib/features/camera_pages/presentation/pages/image_upload_preview_page.dart:42](lib/features/camera_pages/presentation/pages/image_upload_preview_page.dart#L42) — The value of the field '_exploreImages' isn't used.
- [lib/features/camera_pages/presentation/pages/image_upload_preview_page.dart:45](lib/features/camera_pages/presentation/pages/image_upload_preview_page.dart#L45) — The value of the field '_isLoading' isn't used.
- [lib/features/camera_pages/presentation/pages/image_upload_preview_page.dart:322](lib/features/camera_pages/presentation/pages/image_upload_preview_page.dart#L322) — The declaration '_handleEdit' isn't referenced.
- [lib/features/camera_pages/services/coordinate_mapper.dart:2](lib/features/camera_pages/services/coordinate_mapper.dart#L2) — Unused import: 'dart:math'.
- [lib/features/home/presentation/pages/home.dart:6](lib/features/home/presentation/pages/home.dart#L6) — Unused import: 'package:century_ai/features/camera_pages/presentation/widgets/upload_loader_dialog.dart'.
- [lib/features/home/presentation/pages/home.dart:12](lib/features/home/presentation/pages/home.dart#L12) — Unused import: 'package:century_ai/db/repositories/selected_images_repository.dart'.
- [lib/features/home/presentation/pages/home.dart:13](lib/features/home/presentation/pages/home.dart#L13) — Unused import: 'package:century_ai/db/models/selected_image_data.dart'.
- [lib/features/home/presentation/pages/home.dart:559](lib/features/home/presentation/pages/home.dart#L559) — The value of the local variable 'isCategorySelected' isn't used.
- [lib/features/home/presentation/pages/home_2.dart:377](lib/features/home/presentation/pages/home_2.dart#L377) — The value of the local variable 'homeState' isn't used.
- [lib/features/home/presentation/pages/home_2.dart:535](lib/features/home/presentation/pages/home_2.dart#L535) — The value of the local variable 'result' isn't used.
- [lib/features/home/presentation/pages/home_2.dart:688](lib/features/home/presentation/pages/home_2.dart#L688) — The value of the local variable 'isCategorySelected' isn't used.
- [lib/features/home/services/home_service.dart:5](lib/features/home/services/home_service.dart#L5) — The value of the field '_dio' isn't used.

### Dart files outside the main import graph

- [lib/auth/bloc/auth_bloc.dart](lib/auth/bloc/auth_bloc.dart)
- [lib/auth/bloc/auth_event.dart](lib/auth/bloc/auth_event.dart)
- [lib/auth/bloc/auth_state.dart](lib/auth/bloc/auth_state.dart)
- [lib/auth/repository/auth_repository.dart](lib/auth/repository/auth_repository.dart)
- [lib/auth/ui/login_page.dart](lib/auth/ui/login_page.dart)
- [lib/common/styles/shadows.dart](lib/common/styles/shadows.dart)
- [lib/common/styles/spacing_styles.dart](lib/common/styles/spacing_styles.dart)
- [lib/common/widgets/appbar/appbar.dart](lib/common/widgets/appbar/appbar.dart)
- [lib/common/widgets/avatar_grid/avatar_grid.dart](lib/common/widgets/avatar_grid/avatar_grid.dart)
- [lib/common/widgets/chips/rounded_choice_chips.dart](lib/common/widgets/chips/rounded_choice_chips.dart)
- [lib/common/widgets/containers/circular_container.dart](lib/common/widgets/containers/circular_container.dart)
- [lib/common/widgets/containers/rounded_container.dart](lib/common/widgets/containers/rounded_container.dart)
- [lib/common/widgets/data_table/data_table.dart](lib/common/widgets/data_table/data_table.dart)
- [lib/common/widgets/data_table/paginated_data_table.dart](lib/common/widgets/data_table/paginated_data_table.dart)
- [lib/common/widgets/horizontal_avatar_list/horizontal_avatar_list.dart](lib/common/widgets/horizontal_avatar_list/horizontal_avatar_list.dart)
- [lib/common/widgets/horizontal_icon_grid/horizontal_icon_grid.dart](lib/common/widgets/horizontal_icon_grid/horizontal_icon_grid.dart)
- [lib/common/widgets/horizontal_icon_grid/horizontal_icon_grid_2.dart](lib/common/widgets/horizontal_icon_grid/horizontal_icon_grid_2.dart)
- [lib/common/widgets/icons/t_circular_icon.dart](lib/common/widgets/icons/t_circular_icon.dart)
- [lib/common/widgets/icons/table_action_icon_buttons.dart](lib/common/widgets/icons/table_action_icon_buttons.dart)
- [lib/common/widgets/images/image_uploader.dart](lib/common/widgets/images/image_uploader.dart)
- [lib/common/widgets/images/t_circular_image.dart](lib/common/widgets/images/t_circular_image.dart)
- [lib/common/widgets/images/t_rounded_image.dart](lib/common/widgets/images/t_rounded_image.dart)
- [lib/common/widgets/inputs/text_field.dart](lib/common/widgets/inputs/text_field.dart)
- [lib/common/widgets/layout/adaptive_grid_view.dart](lib/common/widgets/layout/adaptive_grid_view.dart)
- [lib/common/widgets/layout/grid_view_toggle_bar.dart](lib/common/widgets/layout/grid_view_toggle_bar.dart)
- [lib/common/widgets/loaders/animation_loader.dart](lib/common/widgets/loaders/animation_loader.dart)
- [lib/common/widgets/loaders/button_loader.dart](lib/common/widgets/loaders/button_loader.dart)
- [lib/common/widgets/loaders/circular_loader.dart](lib/common/widgets/loaders/circular_loader.dart)
- [lib/common/widgets/loaders/loader_animation.dart](lib/common/widgets/loaders/loader_animation.dart)
- [lib/common/widgets/login_signup/form_divider.dart](lib/common/widgets/login_signup/form_divider.dart)
- [lib/common/widgets/navigation/app_back_button.dart](lib/common/widgets/navigation/app_back_button.dart)
- [lib/common/widgets/profile/profile.dart](lib/common/widgets/profile/profile.dart)
- [lib/common/widgets/search_input/search_input.dart](lib/common/widgets/search_input/search_input.dart)
- [lib/common/widgets/section/section_header.dart](lib/common/widgets/section/section_header.dart)
- [lib/common/widgets/section/section_list.dart](lib/common/widgets/section/section_list.dart)
- [lib/common/widgets/section_header/section_header.dart](lib/common/widgets/section_header/section_header.dart)
- [lib/common/widgets/section_with_avatars/section_with_avatars.dart](lib/common/widgets/section_with_avatars/section_with_avatars.dart)
- [lib/common/widgets/selectable_avatar/selectable_avatar.dart](lib/common/widgets/selectable_avatar/selectable_avatar.dart)
- [lib/common/widgets/shimmers/shimmer.dart](lib/common/widgets/shimmers/shimmer.dart)
- [lib/common/widgets/texts/page_heading.dart](lib/common/widgets/texts/page_heading.dart)
- [lib/common/widgets/texts/section_heading.dart](lib/common/widgets/texts/section_heading.dart)
- [lib/config/theme.dart](lib/config/theme.dart)
- [lib/core/constants/constants.dart](lib/core/constants/constants.dart)
- [lib/core/constants/text_strings.dart](lib/core/constants/text_strings.dart)
- [lib/core/constants.dart](lib/core/constants.dart)
- [lib/core/services/image_composite_service.dart](lib/core/services/image_composite_service.dart)
- [lib/core/theme/app_theme.dart](lib/core/theme/app_theme.dart)
- [lib/core/theme/widget_themes/widget_themes.dart](lib/core/theme/widget_themes/widget_themes.dart)
- [lib/cubit/avatar/avatar_cubit.dart](lib/cubit/avatar/avatar_cubit.dart)
- [lib/cubit/avatar/avatar_state.dart](lib/cubit/avatar/avatar_state.dart)
- [lib/data/models/avatar_model.dart](lib/data/models/avatar_model.dart)
- [lib/data/repositories/avatar_repository.dart](lib/data/repositories/avatar_repository.dart)
- [lib/db/db_helper.dart](lib/db/db_helper.dart)
- [lib/features/camera_pages/demo_overlay/overlay_composition_engine.dart](lib/features/camera_pages/demo_overlay/overlay_composition_engine.dart)
- [lib/features/camera_pages/demo_overlay/overlay_compositor_service.dart](lib/features/camera_pages/demo_overlay/overlay_compositor_service.dart)
- [lib/features/camera_pages/demo_overlay/overlay_dummy_service.dart](lib/features/camera_pages/demo_overlay/overlay_dummy_service.dart)
- [lib/features/camera_pages/demo_overlay/overlay_edit_cubit.dart](lib/features/camera_pages/demo_overlay/overlay_edit_cubit.dart)
- [lib/features/camera_pages/demo_overlay/overlay_edit_state.dart](lib/features/camera_pages/demo_overlay/overlay_edit_state.dart)
- [lib/features/camera_pages/demo_overlay/overlay_export_service.dart](lib/features/camera_pages/demo_overlay/overlay_export_service.dart)
- [lib/features/camera_pages/demo_overlay/overlay_image_cache_service.dart](lib/features/camera_pages/demo_overlay/overlay_image_cache_service.dart)
- [lib/features/camera_pages/demo_overlay/overlay_layer_model.dart](lib/features/camera_pages/demo_overlay/overlay_layer_model.dart)
- [lib/features/camera_pages/demo_overlay/overlay_renderer_widget.dart](lib/features/camera_pages/demo_overlay/overlay_renderer_widget.dart)
- [lib/features/camera_pages/demo_overlay/overlay_repository.dart](lib/features/camera_pages/demo_overlay/overlay_repository.dart)
- [lib/features/camera_pages/demo_overlay/overlay_session_model.dart](lib/features/camera_pages/demo_overlay/overlay_session_model.dart)
- [lib/features/camera_pages/presentation/widgets/loading_overlay.dart](lib/features/camera_pages/presentation/widgets/loading_overlay.dart)
- [lib/features/camera_pages/presentation/widgets/search_bar.dart](lib/features/camera_pages/presentation/widgets/search_bar.dart)
- [lib/features/camera_pages/presentation/widgets/selection_overlay.dart](lib/features/camera_pages/presentation/widgets/selection_overlay.dart)
- [lib/features/camera_pages/presentation/widgets/zoom_controls.dart](lib/features/camera_pages/presentation/widgets/zoom_controls.dart)
- [lib/features/home/screens/drawer_screens.dart](lib/features/home/screens/drawer_screens.dart)
- [lib/features/home/screens/home.dart](lib/features/home/screens/home.dart)
- [lib/features/home/screens/widgets/before_after_slider.dart](lib/features/home/screens/widgets/before_after_slider.dart)
- [lib/features/home/screens/widgets/home_drawer.dart](lib/features/home/screens/widgets/home_drawer.dart)
- [lib/scratch.dart](lib/scratch.dart)
- [lib/utils/api/gemini_image_service.dart](lib/utils/api/gemini_image_service.dart)
- [lib/utils/constants/_colors.dart](lib/utils/constants/_colors.dart)
- [lib/utils/constants/api_constants.dart](lib/utils/constants/api_constants.dart)
- [lib/utils/constants/colors.dart](lib/utils/constants/colors.dart)
- [lib/utils/constants/enums.dart](lib/utils/constants/enums.dart)
- [lib/utils/constants/image_strings.dart](lib/utils/constants/image_strings.dart)
- [lib/utils/constants/sizes.dart](lib/utils/constants/sizes.dart)
- [lib/utils/constants/text_strings.dart](lib/utils/constants/text_strings.dart)
- [lib/utils/device/device_utility.dart](lib/utils/device/device_utility.dart)
- [lib/utils/device/web_material_scroll.dart](lib/utils/device/web_material_scroll.dart)
- [lib/utils/exceptions/exceptions.dart](lib/utils/exceptions/exceptions.dart)
- [lib/utils/exceptions/firebase_exceptions.dart](lib/utils/exceptions/firebase_exceptions.dart)
- [lib/utils/exceptions/format_exceptions.dart](lib/utils/exceptions/format_exceptions.dart)
- [lib/utils/exceptions/platform_exceptions.dart](lib/utils/exceptions/platform_exceptions.dart)
- [lib/utils/formatters/formatter.dart](lib/utils/formatters/formatter.dart)
- [lib/utils/helpers/pricing_calculator.dart](lib/utils/helpers/pricing_calculator.dart)
- [lib/utils/http/http_client.dart](lib/utils/http/http_client.dart)
- [lib/utils/local_storage/storage_utility.dart](lib/utils/local_storage/storage_utility.dart)
- [lib/utils/logging/logger.dart](lib/utils/logging/logger.dart)
- [lib/utils/methods/image_picker_helper.dart](lib/utils/methods/image_picker_helper.dart)
- [lib/utils/methods/temp_image_store.dart](lib/utils/methods/temp_image_store.dart)
- [lib/utils/methods/temp_img_converter.dart](lib/utils/methods/temp_img_converter.dart)
- [lib/utils/popups/dialogs.dart](lib/utils/popups/dialogs.dart)
- [lib/utils/popups/full_screen_loader.dart](lib/utils/popups/full_screen_loader.dart)
- [lib/utils/theme/theme.dart](lib/utils/theme/theme.dart)
- [lib/utils/theme/widget_themes/appbar_theme.dart](lib/utils/theme/widget_themes/appbar_theme.dart)
- [lib/utils/theme/widget_themes/bottom_sheet_theme.dart](lib/utils/theme/widget_themes/bottom_sheet_theme.dart)
- [lib/utils/theme/widget_themes/checkbox_theme.dart](lib/utils/theme/widget_themes/checkbox_theme.dart)
- [lib/utils/theme/widget_themes/chip_theme.dart](lib/utils/theme/widget_themes/chip_theme.dart)
- [lib/utils/theme/widget_themes/elevated_button_theme.dart](lib/utils/theme/widget_themes/elevated_button_theme.dart)
- [lib/utils/theme/widget_themes/outlined_button_theme.dart](lib/utils/theme/widget_themes/outlined_button_theme.dart)
- [lib/utils/theme/widget_themes/text_field_theme.dart](lib/utils/theme/widget_themes/text_field_theme.dart)
- [lib/utils/theme/widget_themes/text_theme.dart](lib/utils/theme/widget_themes/text_theme.dart)
- [lib/utils/validators/validation.dart](lib/utils/validators/validation.dart)
