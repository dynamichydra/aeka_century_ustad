import 'dart:async';
import 'dart:convert';

import 'package:century_ai/core/constants/api_constants.dart';
import 'package:century_ai/core/network/firebase_auth_interceptor.dart';
import 'package:century_ai/data/models/user_profile.dart';
import 'package:century_ai/db/models/user_profile_data.dart';
import 'package:century_ai/db/repositories/local_user_profile_repository.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class ApiClient extends ChangeNotifier {
  ApiClient({
    this.useFirebaseSession = false,
    Dio? dio,
    Dio? auth,
    FlutterSecureStorage? storage,
    Future<void> Function()? signOut,
  }) : dio = dio ?? Dio(_options()),
       _auth = auth ?? Dio(_options()),
       _storage = storage ?? const FlutterSecureStorage(),
       _signOut = signOut ?? (() => FirebaseAuth.instance.signOut()) {
    this.dio.interceptors.add(
      useFirebaseSession
          ? FirebaseAuthInterceptor(this.dio)
          : InterceptorsWrapper(
              onRequest: _authorize,
              onError: _retryUnauthorized,
            ),
    );
  }

  static final shared = ApiClient();
  final bool useFirebaseSession;
  static const _key = 'century_backend_session';
  final Dio dio;
  final Dio _auth;
  final FlutterSecureStorage _storage;
  final Future<void> Function() _signOut;
  String? _accessToken;
  String? _refreshToken;
  Completer<bool>? _refreshing;
  Future<void>? _logout;
  int _generation = 0;
  int _rotation = 0;
  bool _restoring = true;
  Map<String, dynamic>? _user;

  bool get restoring => _restoring;
  Map<String, dynamic>? get user => _user;

  static BaseOptions _options() => BaseOptions(
    baseUrl: TApiConstants.baseUrl,
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(seconds: 45),
    sendTimeout: const Duration(seconds: 45),
    followRedirects: false,
  );

  Future<void> _saveTokens(Map<String, dynamic> json) async {
    final access = json['accessToken'] as String;
    final refresh = json['refreshToken'] as String;
    if (access.isEmpty || refresh.isEmpty) {
      throw const FormatException('Empty session token');
    }
    // Store the pair together so an interrupted write cannot mix rotations.
    await _storage.write(
      key: _key,
      value: jsonEncode({'accessToken': access, 'refreshToken': refresh}),
    );
    _accessToken = access;
    _refreshToken = refresh;
    _rotation++;
  }

  /// Checks pre-OTP login eligibility (`POST /auth/login/eligibility`).
  Future<Map<String, dynamic>> checkLoginEligibility(String phoneNumber) async {
    final response = await _auth.post<Map<String, dynamic>>(
      '/auth/login/eligibility',
      data: {'phoneNumber': phoneNumber},
    );
    return Map<String, dynamic>.from(response.data ?? const {});
  }

  Future<Map<String, dynamic>> login(
    String firebaseIdToken,
    String deviceInfo,
  ) async {
    final response = await _auth.post<Map<String, dynamic>>(
      '/auth/login',
      data: {'firebaseIdToken': firebaseIdToken, 'deviceInfo': deviceInfo},
    );
    final data = response.data!;
    final user = Map<String, dynamic>.unmodifiable(
      data['user'] as Map<String, dynamic>,
    );
    await _saveTokens(data);
    _generation++;
    _user = user;
    notifyListeners();
    return user;
  }

  /// Soft-deactivates the authenticated user (`DELETE /users/me`), freeing
  /// their slot in the backend user cap.
  Future<void> deactivateCurrentUser() async {
    await dio.delete<void>('/users/me');
  }

  /// Permanently deletes the authenticated user's backend profile/account
  /// (`DELETE /profile`), freeing their slot in the 100-user cap.
  Future<void> deleteProfile() async {
    final response = await dio.delete<dynamic>('/profile');
    final raw = response.data;
    if (raw is Map && raw.containsKey('SUCCESS') && raw['SUCCESS'] != true) {
      throw const FormatException('Could not delete profile.');
    }
  }

  Future<Map<String, dynamic>> startFirebaseSession(User account) async {
    final generation = _generation;
    var profile = await LocalUserProfileRepository.loadFirebaseProfile(
      account,
    );
    if (!profile.isComplete) {
      try {
        final response = await dio.get<dynamic>('/profile');
        final data = response.data;
        if (data is Map) {
          final remote = UserProfile.fromJson(Map<String, dynamic>.from(data));
          if (remote.isComplete) {
            profile = remote.toUserProfileData(
              uid: account.uid,
              photoFileName: profile.photoFileName,
            );
            await LocalUserProfileRepository.saveProfile(profile);
          }
        }
      } catch (_) {
        // Keep the local/Firebase Storage profile when offline or unavailable.
      }
    }
    if (generation != _generation ||
        FirebaseAuth.instance.currentUser?.uid != account.uid) {
      throw StateError('The session ended.');
    }
    return _publishUser(LocalUserProfileRepository.toSessionUser(profile));
  }

  /// Syncs a parsed [UserProfile] into the active session and local SQLite cache.
  Future<UserProfileData?> syncProfileFromServer(
    UserProfile remote, {
    String? photoFileName,
    bool preserveExistingPhoto = true,
  }) async {
    final firebaseUser = Firebase.apps.isNotEmpty
        ? FirebaseAuth.instance.currentUser
        : null;
    final uid = _user?['firebaseUid'] as String? ?? firebaseUser?.uid;
    if (uid == null || uid.isEmpty) return null;

    var resolvedPhoto = photoFileName;
    if (resolvedPhoto == null && preserveExistingPhoto) {
      try {
        resolvedPhoto = (await LocalUserProfileRepository.getProfile(
          uid,
        ))?.photoFileName;
      } catch (_) {
        // Local photo lookup is best effort.
      }
    }

    final existingPhone =
        _user?['phoneNumber'] as String? ?? firebaseUser?.phoneNumber ?? '';
    final normalized = remote.phoneNumber.isEmpty && existingPhone.isNotEmpty
        ? remote.copyWith(phoneNumber: existingPhone)
        : remote;

    final profile = normalized.toUserProfileData(
      uid: uid,
      photoFileName: resolvedPhoto,
    );
    await LocalUserProfileRepository.saveProfile(profile);
    if (_user != null || firebaseUser?.uid == uid) {
      _publishUser({
        ...?_user,
        ...LocalUserProfileRepository.toSessionUser(profile),
        'isProfileComplete': remote.isComplete,
      });
    }
    return profile;
  }

  Map<String, dynamic> _publishUser(Map<String, dynamic> user) {
    final sessionUser = _user = Map.unmodifiable(user);
    notifyListeners();
    return sessionUser;
  }

  Future<void> restore() async {
    try {
      if (useFirebaseSession) {
        final account = await FirebaseAuth.instance.authStateChanges().first;
        if (account != null) await startFirebaseSession(account);
        return;
      }
      final stored = await _storage.read(key: _key);
      if (stored != null) {
        _refreshToken = (jsonDecode(stored) as Map)['refreshToken'] as String;
        if (await refresh()) await getProfile();
      } else {
        await _signOut();
      }
    } catch (_) {
      await _clear();
    } finally {
      _restoring = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> getProfile() async {
    if (useFirebaseSession) {
      if (_user == null && FirebaseAuth.instance.currentUser == null) {
        throw StateError('Sign in to continue.');
      }
      final response = await dio.get<dynamic>('/profile');
      final raw = response.data;
      if (raw is! Map) {
        throw StateError('Could not load the signed-in profile.');
      }
      final remote = UserProfile.fromJson(Map<String, dynamic>.from(raw));
      final synced = await syncProfileFromServer(remote);
      if (synced == null) {
        throw StateError('Could not load the signed-in profile.');
      }
      return _user!;
    }
    return _loadProfile(dio.get('/users/me'));
  }

  Future<Map<String, dynamic>> updateProfile(
    Map<String, String> fields, {
    String? photoFileName,
  }) async {
    if (!useFirebaseSession) {
      return _loadProfile(dio.put('/users/me', data: fields));
    }
    final generation = _generation;
    final payload = UserProfile(
      firstName: fields['firstName'] ?? '',
      lastName: fields['lastName'] ?? '',
      email: fields['email'] ?? '',
      address: fields['address'] ?? '',
      motherTongue: fields['motherTongue'] ?? '',
      occupation: fields['occupation'] ?? '',
    ).toUpdateJson();
    final response = await dio.put<dynamic>('/profile', data: payload);
    final raw = response.data;
    if (raw is! Map) {
      throw StateError('Could not update the signed-in profile.');
    }
    final remote = UserProfile.fromJson(Map<String, dynamic>.from(raw));
    final synced = await syncProfileFromServer(
      remote,
      photoFileName: photoFileName,
      preserveExistingPhoto: photoFileName == null,
    );
    if (generation != _generation || synced == null) {
      throw StateError('The session ended.');
    }
    return _user!;
  }

  Future<Map<String, dynamic>> _loadProfile(
    Future<Response<dynamic>> request,
  ) async {
    final generation = _generation;
    final response = await request;
    if (generation != _generation || _accessToken == null || _logout != null) {
      throw StateError('The session ended.');
    }
    final user = Map<String, dynamic>.unmodifiable(
      response.data as Map<String, dynamic>,
    );
    _user = user;
    notifyListeners();
    return user;
  }

  Future<bool> refresh() {
    if (_logout != null || _refreshToken == null) return Future.value(false);
    if (_refreshing case final pending?) return pending.future;
    final lock = _refreshing = Completer<bool>();
    unawaited(_rotate(lock, _refreshToken!));
    return lock.future;
  }

  Future<void> _rotate(Completer<bool> lock, String refreshToken) async {
    var success = false;
    try {
      final response = await _auth.post<Map<String, dynamic>>(
        '/auth/refresh',
        data: {'refreshToken': refreshToken},
      );
      await _saveTokens(response.data!);
      success = true;
    } catch (_) {
      await _clear();
    } finally {
      _refreshing = null;
      lock.complete(success);
    }
  }

  Future<void> logout() =>
      _logout ??= _revoke().whenComplete(() => _logout = null);

  Future<void> _revoke() async {
    // Revoke the newest rotation if an in-flight request already used the old one.
    await _refreshing?.future;
    final token = _refreshToken;
    await _clear();
    if (token != null) unawaited(_revokeToken(token));
  }

  Future<void> _revokeToken(String token) async {
    try {
      await _auth.post<void>('/auth/logout', data: {'refreshToken': token});
    } catch (_) {
      // Local sign-out is already complete.
    }
  }

  Future<void> _clear() async {
    _generation++;
    _accessToken = null;
    _refreshToken = null;
    _user = null;
    try {
      await _storage.delete(key: _key);
    } catch (_) {
      // Continue signing out even if the platform store is unavailable.
    }
    try {
      await _signOut();
    } catch (_) {
      // The backend session is already cleared in memory.
    }
    notifyListeners();
  }

  bool _isBackend(RequestOptions request) =>
      request.uri.origin == Uri.parse(dio.options.baseUrl).origin &&
      !request.uri.path.startsWith('/auth/');

  void _authorize(RequestOptions request, RequestInterceptorHandler handler) {
    if (!_isBackend(request)) return handler.next(request);
    final token = _accessToken;
    if (token == null ||
        _logout != null ||
        (request.extra['retried'] == true &&
            request.extra['session'] != _generation)) {
      return handler.reject(
        DioException(requestOptions: request, message: 'Sign in to continue.'),
      );
    }
    request.extra['session'] = _generation;
    request.extra['rotation'] = _rotation;
    request.headers['Authorization'] = 'Bearer $token';
    // Dio consumes multipart streams. Clone before the first send so the
    // retry has its own stream and the original multipart boundary.
    if (request.extra['retried'] != true && request.data is FormData) {
      request.extra['retryBody'] = (request.data as FormData).clone();
    }
    handler.next(request);
  }

  Future<void> _retryUnauthorized(
    DioException error,
    ErrorInterceptorHandler handler,
  ) async {
    final request = error.requestOptions;
    if (error.response?.statusCode != 401 ||
        !_isBackend(request) ||
        request.extra['retried'] == true ||
        request.extra['session'] != _generation ||
        _logout != null ||
        _accessToken == null) {
      return handler.next(error);
    }
    final generation = _generation;
    // A late 401 may have been sent before another request rotated the pair.
    final refreshed = request.extra['rotation'] != _rotation || await refresh();
    if (!refreshed || generation != _generation || _logout != null) {
      return handler.next(error);
    }
    try {
      request.extra['retried'] = true;
      if (request.data is FormData) {
        request.data = request.extra.remove('retryBody');
      }
      handler.resolve(await dio.fetch<dynamic>(request));
    } on DioException catch (retryError) {
      handler.next(retryError);
    } catch (_) {
      handler.next(error);
    }
  }
}
