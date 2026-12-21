import 'dart:async';
import 'dart:io';

import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/data/services/profile_cloud_sync.dart';
import 'package:century_ai/db/db_core.dart';
import 'package:century_ai/db/models/user_profile_data.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// Stores the signed-in user's profile (name, email, language, occupation,
/// photo) in the local SQLite database, one row per Firebase UID.
class LocalUserProfileRepository {
  static const String tableName = 'user_profile';

  static const String _createTableScript =
      '''
    CREATE TABLE IF NOT EXISTS $tableName (
      uid TEXT PRIMARY KEY,
      phone_number TEXT,
      first_name TEXT,
      last_name TEXT,
      email TEXT,
      address TEXT,
      mother_tongue TEXT,
      occupation TEXT,
      photo_file_name TEXT,
      updated_at TEXT NOT NULL
    )
  ''';

  /// The signed-in user's profile; widgets listen to this to show the latest
  /// name and photo (drawer, app bar, profile page).
  static final ValueNotifier<UserProfileData?> current = ValueNotifier(null);

  /// App documents folder, cached so photos can be resolved synchronously.
  static String? _docsPath;
  static final Map<String, Future<File?>> _photoRestores = {};

  static Future<void> initializeTable() async {
    _docsPath ??= (await getApplicationDocumentsDirectory()).path;
    await DbCore.ensureTable(tableName, _createTableScript, const {
      'address': 'TEXT',
    });
  }

  static Future<UserProfileData?> getProfile(String uid) async {
    final db = await DbCore.database;
    final rows = await db.query(
      tableName,
      where: 'uid = ?',
      whereArgs: [uid],
      limit: 1,
    );
    return rows.isEmpty ? null : UserProfileData.fromMap(rows.first);
  }

  static Future<void> saveProfile(UserProfileData profile) async {
    final db = await DbCore.database;
    await db.insert(
      tableName,
      profile.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    if (profile.uid == ApiClient.shared.user?['firebaseUid']) {
      current.value = profile;
    }
  }

  static Future<UserProfileData> loadFirebaseProfile(User account) async {
    final uid = account.uid;
    var profile = await getProfile(uid);
    final phone = account.phoneNumber;
    if (profile == null || (phone != null && profile.phoneNumber != phone)) {
      profile = await _saveFirebaseIdentity(uid, phone);
    }
    if (!profile.isComplete) {
      return await _restoreFromCloud(uid, profile) ?? profile;
    }

    unawaited(
      ProfileCloudSync.backfillIfMissing(
        profile,
        photo: photoFileSync(profile.photoFileName),
      ),
    );
    return profile;
  }

  static Future<UserProfileData> _saveFirebaseIdentity(
    String uid,
    String? phone,
  ) async {
    final db = await DbCore.database;
    final updatedAt = DateTime.now().toIso8601String();
    return db.transaction((txn) async {
      await txn.insert(tableName, {
        'uid': uid,
        'phone_number': phone,
        'updated_at': updatedAt,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      if (phone != null) {
        await txn.update(
          tableName,
          {'phone_number': phone, 'updated_at': updatedAt},
          where: 'uid = ? AND phone_number IS NOT ?',
          whereArgs: [uid, phone],
        );
      }
      final rows = await txn.query(
        tableName,
        where: 'uid = ?',
        whereArgs: [uid],
      );
      return UserProfileData.fromMap(rows.single);
    });
  }

  static Map<String, dynamic> toSessionUser(UserProfileData profile) => {
    'firebaseUid': profile.uid,
    'phoneNumber': profile.phoneNumber,
    'firstName': profile.firstName,
    'lastName': profile.lastName,
    'email': profile.email,
    'address': profile.address,
    'motherTongue': profile.motherTongue,
    'occupation': profile.occupation,
    'updatedAt': profile.updatedAt.toIso8601String(),
    'isProfileComplete': profile.isComplete,
  };

  /// Fills this phone's profile from the Firebase account (name, email,
  /// phone, photo) and saves it to SQLite. Mother tongue and occupation are
  /// phone-only, so any already saved here are kept. Returns the merged
  /// profile, or null if the account has nothing to add.
  static Future<UserProfileData?> _restoreFromCloud(
    String uid,
    UserProfileData? local,
  ) async {
    final remote = await ProfileCloudSync.fetch();
    if (remote == null || remote.profile.uid != uid) return null;
    final r = remote.profile;

    var photoFileName = local?.photoFileName;
    final bytes = remote.photoBytes;
    if (photoFileSync(photoFileName) == null && bytes != null) {
      photoFileName =
          'profile_${uid}_${DateTime.now().millisecondsSinceEpoch}.jpg';
      await File(p.join(_docsPath!, photoFileName)).writeAsBytes(bytes);
    }

    String pick(String? phone, String cloud) =>
        (phone ?? '').trim().isNotEmpty ? phone!.trim() : cloud;

    final merged = UserProfileData(
      uid: uid,
      phoneNumber: local?.phoneNumber ?? r.phoneNumber,
      firstName: pick(local?.firstName, r.firstName),
      lastName: pick(local?.lastName, r.lastName),
      email: pick(local?.email, r.email),
      address: local?.address ?? r.address,
      motherTongue: local?.motherTongue,
      occupation: local?.occupation,
      photoFileName: photoFileName,
      updatedAt: DateTime.now(),
    );
    final db = await DbCore.database;
    await db.insert(
      tableName,
      merged.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    debugPrint(
      '👤 [Profile] Restored profile for $uid from the Firebase account '
      '(complete: ${merged.isComplete})',
    );
    return merged;
  }

  static UserProfileData fromServer(
    Map<String, dynamic> user, {
    String? photoFileName,
  }) => UserProfileData(
    uid: user['firebaseUid'] as String,
    phoneNumber: user['phoneNumber'] as String?,
    firstName: user['firstName'] as String? ?? '',
    lastName: user['lastName'] as String? ?? '',
    email: user['email'] as String? ?? '',
    address: user['address'] as String?,
    occupation: user['occupation'] as String?,
    motherTongue: user['motherTongue'] as String?,
    photoFileName: photoFileName,
    updatedAt:
        DateTime.tryParse(user['updatedAt'] as String? ?? '') ?? DateTime.now(),
  );

  static Future<void> syncCurrent() async {
    final user = ApiClient.shared.user;
    if (user == null) {
      clearCurrent();
      return;
    }
    final uid = user['firebaseUid'] as String?;
    String? photo;
    if (uid != null && uid.isNotEmpty) {
      try {
        photo = (await getProfile(uid))?.photoFileName;
      } catch (_) {
        // The backend profile can still be displayed without its local photo.
      }
    }
    if (identical(user, ApiClient.shared.user)) {
      current.value = fromServer(user, photoFileName: photo);
    }
    if (uid != null && uid.isNotEmpty && photoFileSync(photo) == null) {
      unawaited(restorePhotoFromFirebase(uid));
    }
  }

  /// Restores the user's profile photo from Firebase Storage / Auth `photoURL`
  /// into local storage and updates [current] if missing on disk.
  static Future<File?> restorePhotoFromFirebase(String uid) {
    if (uid.isEmpty) return Future.value(null);
    final pending = _photoRestores[uid];
    if (pending != null) return pending;
    final future = _doRestorePhotoFromFirebase(uid).whenComplete(() {
      _photoRestores.remove(uid);
    });
    _photoRestores[uid] = future;
    return future;
  }

  static Future<File?> _doRestorePhotoFromFirebase(String uid) async {
    try {
      _docsPath ??= (await getApplicationDocumentsDirectory()).path;
      final existing = await getProfile(uid);
      final existingFile = photoFileSync(existing?.photoFileName);
      if (existingFile != null) return existingFile;

      final bytes = await ProfileCloudSync.fetchPhotoBytes(uid);
      if (bytes == null || bytes.isEmpty) return null;

      final fileName =
          'profile_${uid}_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final savedFile = File(p.join(_docsPath!, fileName));
      await savedFile.writeAsBytes(bytes, flush: true);

      final sessionUser = ApiClient.shared.user;
      final updatedProfile = existing != null
          ? UserProfileData(
              uid: existing.uid,
              phoneNumber: existing.phoneNumber,
              firstName: existing.firstName,
              lastName: existing.lastName,
              email: existing.email,
              address: existing.address,
              motherTongue: existing.motherTongue,
              occupation: existing.occupation,
              photoFileName: fileName,
              updatedAt: DateTime.now(),
            )
          : (sessionUser != null && sessionUser['firebaseUid'] == uid
                ? fromServer(sessionUser, photoFileName: fileName)
                : UserProfileData(
                    uid: uid,
                    firstName: '',
                    lastName: '',
                    email: '',
                    photoFileName: fileName,
                    updatedAt: DateTime.now(),
                  ));

      await saveProfile(updatedProfile);
      return savedFile;
    } catch (e) {
      debugPrint('👤 [Profile] Could not restore photo from Firebase: $e');
      return null;
    }
  }

  static void clearCurrent() => current.value = null;

  /// The stored photo for [fileName], if it exists.
  static File? photoFileSync(String? fileName) {
    if (fileName == null || fileName.isEmpty || _docsPath == null) return null;
    final file = File(p.join(_docsPath!, fileName));
    return file.existsSync() ? file : null;
  }

  /// Copies a picked photo into the app documents folder and returns its
  /// file name, to be saved in [UserProfileData.photoFileName].
  static Future<String> storePhoto(String uid, File picked) async {
    final docs = await getApplicationDocumentsDirectory();
    final ext = p.extension(picked.path).isEmpty
        ? '.jpg'
        : p.extension(picked.path);
    // New name each time so Image.file does not show a cached old photo.
    final fileName =
        'profile_${uid}_${DateTime.now().millisecondsSinceEpoch}$ext';
    await picked.copy(p.join(docs.path, fileName));
    return fileName;
  }

  /// Full path of a stored photo, or null if it no longer exists.
  static Future<File?> photoFile(String? fileName) async {
    if (fileName == null || fileName.isEmpty) return null;
    final docs = await getApplicationDocumentsDirectory();
    final file = File(p.join(docs.path, fileName));
    return await file.exists() ? file : null;
  }

  /// Deletes an old photo file after it was replaced.
  static Future<void> deletePhoto(String? fileName) async {
    final file = await photoFile(fileName);
    if (file != null) await file.delete();
  }

  /// Removes profile data stored on this device after account deletion.
  static Future<void> deleteProfile(String uid, {String? photoFileName}) async {
    final db = await DbCore.database;
    await db.delete(tableName, where: 'uid = ?', whereArgs: [uid]);
    await deletePhoto(photoFileName);
    if (ApiClient.shared.user?['firebaseUid'] == uid) clearCurrent();
  }
}
