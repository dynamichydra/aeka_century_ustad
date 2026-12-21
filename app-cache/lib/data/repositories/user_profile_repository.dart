import 'dart:async';

import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/data/models/user_profile.dart';
import 'package:century_ai/data/services/profile_cloud_sync.dart';
import 'package:century_ai/db/models/user_profile_data.dart';
import 'package:century_ai/db/repositories/local_user_profile_repository.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

class UserProfileRepository {
  UserProfileRepository(this._client);

  final ApiClient _client;

  Map<String, dynamic>? get current => _client.user;

  /// Fetches the signed-in user's profile from `GET /profile`.
  ///
  /// Throws [ProfileApiException] on `401`, network errors, or invalid
  /// response payloads.
  Future<UserProfile> fetchProfile() async {
    try {
      final response = await _client.dio.get<dynamic>('/profile');
      final raw = response.data;
      if (raw is! Map) {
        throw const ProfileApiException(
          message: 'Could not load your profile. Please try again.',
        );
      }
      final profile = UserProfile.fromJson(Map<String, dynamic>.from(raw));
      final hasAnyProfileData =
          profile.firstName.isNotEmpty ||
          profile.lastName.isNotEmpty ||
          profile.email.isNotEmpty ||
          profile.address.isNotEmpty ||
          profile.motherTongue.isNotEmpty ||
          profile.occupation.isNotEmpty;
      if (hasAnyProfileData) {
        await _syncIfSignedIn(profile);
      }
      return profile;
    } on ProfileApiException {
      rethrow;
    } on DioException catch (error) {
      throw ProfileApiException.fromDioException(
        error,
        fallbackMessage: 'Could not load your profile. Please try again.',
      );
    } on FormatException {
      throw const ProfileApiException(
        message: 'Could not load your profile. Please try again.',
      );
    }
  }

  /// Creates or updates the signed-in user's profile via `PUT /profile`.
  ///
  /// Never sends `phoneNumber` or empty strings. When [previous] is provided,
  /// only changed fields are transmitted; if no text fields changed, no network
  /// write is sent unless [photoChanged] needs local/Firebase photo syncing.
  Future<UserProfile> saveProfile(
    UserProfile profile, {
    UserProfile? previous,
    String? photoFileName,
    bool photoChanged = false,
  }) async {
    final payload = profile.toUpdateJson(previous: previous);
    if (payload.isEmpty) {
      if (previous == null) {
        throw const ProfileApiException(
          message: 'Please fill in all required profile fields.',
          statusCode: 422,
        );
      }
      final syncedProfile = previous.copyWith(
        phoneNumber: profile.phoneNumber.isNotEmpty
            ? profile.phoneNumber
            : previous.phoneNumber,
      );
      await _syncIfSignedIn(
        syncedProfile,
        photoFileName: photoFileName,
        photoChanged: photoChanged,
      );
      return syncedProfile;
    }

    final validationErrors = ProfileValidator.validatePayload(payload);
    if (validationErrors.isNotEmpty) {
      throw ProfileApiException(
        message: validationErrors.values.first,
        statusCode: 422,
        fieldErrors: Map.unmodifiable(validationErrors),
      );
    }

    try {
      final response = await _client.dio.put<dynamic>(
        '/profile',
        data: payload,
      );
      final raw = response.data;
      if (raw is! Map) {
        throw const ProfileApiException(
          message: 'Could not save your profile. Please try again.',
        );
      }
      final saved = UserProfile.fromJson(Map<String, dynamic>.from(raw));
      await _syncIfSignedIn(
        saved,
        photoFileName: photoFileName,
        photoChanged: photoChanged,
      );
      return saved;
    } on ProfileApiException {
      rethrow;
    } on DioException catch (error) {
      throw ProfileApiException.fromDioException(
        error,
        fallbackMessage: 'Could not save your profile. Please try again.',
      );
    } on FormatException {
      throw const ProfileApiException(
        message: 'Could not save your profile. Please try again.',
      );
    }
  }

  /// Deletes the authenticated user's backend profile (`DELETE /profile`).
  ///
  /// Must be called before deleting or signing out of Firebase Auth so the
  /// backend token remains valid while removing the user row, refresh tokens,
  /// and quota slot.
  Future<void> deleteProfile() async {
    try {
      await _client.deleteProfile();
    } on DioException catch (error) {
      throw ProfileApiException.fromDioException(
        error,
        fallbackMessage: 'Could not delete your profile. Please try again.',
      );
    } on FormatException {
      throw const ProfileApiException(
        message: 'Could not delete your profile. Please try again.',
      );
    }
  }

  /// Runs account deletion in strict order:
  /// 1. Optional pre-delete cleanup (e.g. Firebase Storage objects)
  /// 2. Backend `DELETE /profile` (removes DB row, refresh tokens, quota slot)
  /// 3. Firebase `user.delete()` (ignoring `user-not-found` if already removed)
  /// 4. Session/token clear + Firebase `signOut()`
  /// 5. Local SQLite/cache cleanup
  Future<void> deleteAccountSequence({
    required Future<void> Function() deleteFirebaseUser,
    required Future<void> Function() clearSessionAndSignOut,
    Future<void> Function()? cleanupBeforeBackendDelete,
    Future<void> Function()? cleanupLocalAfterDelete,
  }) async {
    await cleanupBeforeBackendDelete?.call();
    await deleteProfile();
    try {
      await deleteFirebaseUser();
    } on FirebaseAuthException catch (error) {
      if (error.code != 'user-not-found') rethrow;
    }
    await clearSessionAndSignOut();
    try {
      await cleanupLocalAfterDelete?.call();
    } catch (_) {
      // Backend and Auth are already deleted; local cleanup must not block sign-out.
    }
  }

  /// Soft-deactivates the authenticated user via `DELETE /users/me`.
  Future<void> deactivateAccount() async {
    try {
      await _client.deactivateCurrentUser();
    } on DioException catch (error) {
      throw ProfileApiException.fromDioException(
        error,
        fallbackMessage: 'Could not deactivate your account. Please try again.',
      );
    }
  }

  Future<void> _syncIfSignedIn(
    UserProfile profile, {
    String? photoFileName,
    bool photoChanged = false,
  }) async {
    final uid = _client.user?['firebaseUid'] as String?;
    if (uid == null || uid.isEmpty) return;

    final synced = await _client.syncProfileFromServer(
      profile,
      photoFileName: photoFileName,
      preserveExistingPhoto: photoFileName == null,
    );
    final hasFirebaseUser =
        Firebase.apps.isNotEmpty &&
        FirebaseAuth.instance.currentUser?.uid == uid;
    if (synced != null && (_client.useFirebaseSession || hasFirebaseUser)) {
      if (photoChanged) {
        final photoFile = await LocalUserProfileRepository.photoFile(
          photoFileName,
        );
        await ProfileCloudSync.push(synced, newPhoto: photoFile);
      } else {
        unawaited(ProfileCloudSync.push(synced));
        if (LocalUserProfileRepository.photoFileSync(synced.photoFileName) ==
            null) {
          unawaited(LocalUserProfileRepository.restorePhotoFromFirebase(uid));
        }
      }
    }
  }

  Future<Map<String, dynamic>> getProfile() => _client.getProfile();

  Future<UserProfileData> updateProfile(
    Map<String, String> fields, {
    String? photoFileName,
    bool photoChanged = false,
  }) async {
    final user = await _client.updateProfile(
      fields,
      photoFileName: photoFileName,
    );
    final profile = LocalUserProfileRepository.fromServer(
      user,
      photoFileName: photoFileName,
    );
    if (_client.useFirebaseSession) {
      unawaited(
        ProfileCloudSync.push(
          profile,
          newPhoto: photoChanged
              ? LocalUserProfileRepository.photoFileSync(photoFileName)
              : null,
        ),
      );
    } else {
      await LocalUserProfileRepository.saveProfile(profile);
    }
    return profile;
  }
}
