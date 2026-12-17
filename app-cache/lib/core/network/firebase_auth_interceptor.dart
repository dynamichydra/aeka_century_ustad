import 'package:century_ai/core/constants/api_constants.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Adds Firebase credentials only to the Century API. Account-scoped requests
/// must never fall back to the API's shared signed-out owner.
class FirebaseAuthInterceptor extends Interceptor {
  FirebaseAuthInterceptor(this._dio, {FirebaseAuth? auth})
    : _firebaseAuth = auth;

  final Dio _dio;
  final FirebaseAuth? _firebaseAuth;
  FirebaseAuth get _auth => _firebaseAuth ?? FirebaseAuth.instance;

  static const _ownerKey = 'firebase_auth_owner';
  static const _retriedKey = 'firebase_auth_retried';
  static final _apiHost = Uri.parse(TApiConstants.baseUrl).host;

  static bool _isApiRequest(RequestOptions options) =>
      options.uri.scheme.startsWith('http') && options.uri.host == _apiHost;

  static bool _requiresAccount(RequestOptions options) {
    final path = options.uri.path;
    return path == '/profile' ||
        path.startsWith('/me/') ||
        path.startsWith('/upload/') ||
        path == '/tryon/feedback';
  }

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (!_isApiRequest(options)) return handler.next(options);

    final user = _auth.currentUser;
    if (user == null &&
        !_requiresAccount(options) &&
        options.extra[_retriedKey] != true) {
      return handler.next(options);
    }

    try {
      if (user != null && options.extra[_retriedKey] == true) {
        if (user.uid == options.extra[_ownerKey]) return handler.next(options);
      } else if (user != null) {
        final token = await user.getIdToken();
        if (token != null &&
            token.isNotEmpty &&
            _auth.currentUser?.uid == user.uid) {
          options.extra[_ownerKey] = user.uid;
          options.headers['Authorization'] = 'Bearer $token';
          return handler.next(options);
        }
      }
    } catch (_) {
      // A token failure can be retried by the caller after auth recovers.
    }

    handler.reject(
      DioException(
        requestOptions: options,
        message: 'Could not verify the signed-in account.',
      ),
    );
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final options = err.requestOptions;
    final user = _auth.currentUser;
    // Try only reads. A write may already have committed, and multipart streams
    // can only be consumed once.
    if (err.response?.statusCode != 401 ||
        !_isApiRequest(options) ||
        options.method != 'GET' ||
        user == null ||
        options.extra[_ownerKey] != user.uid ||
        options.extra[_retriedKey] == true) {
      return handler.next(err);
    }

    try {
      final token = await user.getIdToken(true);
      if (token != null &&
          token.isNotEmpty &&
          _auth.currentUser?.uid == user.uid) {
        options.headers['Authorization'] = 'Bearer $token';
        options.extra[_retriedKey] = true;
        return handler.resolve(await _dio.fetch(options));
      }
    } catch (_) {
      // Expose the original authorization error.
    }
    handler.next(err);
  }
}
