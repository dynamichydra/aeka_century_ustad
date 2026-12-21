import 'dart:async';
import 'dart:io';

import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/data/models/auth_session.dart';
import 'package:century_ai/data/services/sms_autofill_service.dart';
import 'package:century_ai/utils/exceptions/firebase_auth_exceptions.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

enum AuthBlockReason { noAccountFound, loginLimitReached, accountDeactivated }

class AuthFailure implements Exception {
  final String message;

  const AuthFailure(this.message);

  @override
  String toString() => message;
}

class AuthBlockException extends AuthFailure {
  final AuthBlockReason reason;

  const AuthBlockException(this.reason, super.message);
}

class AuthRepository {
  AuthRepository({
    FirebaseAuth? firebaseAuth,
    ApiClient? client,
    SmsAutofillService? smsAutofill,
  }) : _firebaseAuth = firebaseAuth ?? FirebaseAuth.instance,
       _client = client ?? ApiClient.shared,
       _smsAutofill = smsAutofill ?? SmsAutofillService.shared;

  final FirebaseAuth _firebaseAuth;
  final ApiClient _client;
  final SmsAutofillService _smsAutofill;
  final _autoSignIns = StreamController<AuthSession>.broadcast();
  final _autoCodes = StreamController<String>.broadcast();

  String? _verificationId;
  int? _resendToken;
  String? _requestedPhone;
  int _challenge = 0;
  Future<AuthSession>? _signingIn;

  Stream<AuthSession> get autoSignIns => _autoSignIns.stream;
  Stream<String> get autoCodes => _autoCodes.stream;

  static String _toE164(String phone) =>
      phone.startsWith('+') ? phone : '+91$phone';

  static AuthBlockException? _parseBlockBody(dynamic body) {
    if (body is! Map) return null;
    final code = body['code']?.toString() ?? body['reason']?.toString();
    final detail = body['detail']?.toString().trim();
    return switch (code) {
      'NO_ACCOUNT_FOUND' => AuthBlockException(
        AuthBlockReason.noAccountFound,
        (detail != null && detail.isNotEmpty)
            ? detail
            : 'No account found for this phone number. Please contact support.',
      ),
      'LOGIN_LIMIT_REACHED' => AuthBlockException(
        AuthBlockReason.loginLimitReached,
        (detail != null && detail.isNotEmpty)
            ? detail
            : 'Maximum user login limit reached. Please contact support.',
      ),
      'ACCOUNT_DEACTIVATED' => AuthBlockException(
        AuthBlockReason.accountDeactivated,
        (detail != null && detail.isNotEmpty)
            ? detail
            : 'This account has been deactivated. Please contact support.',
      ),
      _ => null,
    };
  }

  static String? _readDetail(DioException error) {
    final body = error.response?.data;
    if (body is Map && body['detail'] is String) {
      final detail = (body['detail'] as String).trim();
      if (detail.isNotEmpty) return detail;
    }
    return null;
  }

  Future<void> _ensureEligible(String e164Phone) async {
    try {
      final result = await _client.checkLoginEligibility(e164Phone);
      if (result['allowed'] == true) return;
      final blocked = _parseBlockBody(result);
      if (blocked != null) throw blocked;
      throw const AuthFailure(
        'Could not check login availability. Please try again.',
      );
    } on AuthFailure {
      rethrow;
    } on DioException catch (error) {
      if (error.response?.statusCode == 403) {
        final blocked = _parseBlockBody(error.response?.data);
        if (blocked != null) throw blocked;
      }
      throw AuthFailure(switch (error.response?.statusCode) {
        422 => 'Enter a valid phone number with a country code.',
        429 =>
          _readDetail(error) ??
              'Too many authentication attempts. Please try again shortly.',
        _ => 'Could not verify login eligibility. Please try again.',
      });
    }
  }

  Future<void> requestOtp(String phone) async {
    final number = _toE164(phone.trim());
    if (!RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(number)) {
      throw const AuthFailure(
        'Enter a valid phone number with a country code.',
      );
    }
    if (_signingIn != null) return;

    await _ensureEligible(number);

    // Arm Google SMS User Consent before Firebase sends the OTP so fast-arriving
    // SMS messages are never missed between codeSent and OtpPage mounting.
    _smsAutofill.clearPendingOtp();
    await _smsAutofill.startListening();

    final challenge = ++_challenge;
    final sent = Completer<void>();
    if (_requestedPhone != number) _resendToken = null;
    _requestedPhone = number;
    _verificationId = null;

    unawaited(
      _firebaseAuth
          .verifyPhoneNumber(
            phoneNumber: number,
            // Disables Firebase Auth's internal SmsRetriever receiver on Android so Google
            // SMS User Consent can read any OTP SMS without triggering Firebase's zzagp NPE.
            timeout: defaultTargetPlatform == TargetPlatform.android
                ? Duration.zero
                : const Duration(seconds: 60),
            forceResendingToken: _resendToken,
            verificationCompleted: (credential) async {
              if (challenge != _challenge || _client.user != null) return;
              if (credential.smsCode case final code?) _autoCodes.add(code);
              try {
                _autoSignIns.add(await _signIn(credential));
                if (!sent.isCompleted) sent.complete();
              } catch (error) {
                if (sent.isCompleted) {
                  _autoSignIns.addError(error);
                } else {
                  sent.completeError(error);
                }
              }
            },
            verificationFailed: (error) {
              unawaited(_smsAutofill.stopListening());
              if (!sent.isCompleted) {
                sent.completeError(
                  AuthFailure(TFirebaseAuthException(error.code).message),
                );
              }
            },
            codeSent: (id, resendToken) {
              if (challenge == _challenge) {
                _verificationId = id;
                _resendToken = resendToken;
              }
              if (!sent.isCompleted) sent.complete();
            },
            codeAutoRetrievalTimeout: (id) {
              if (challenge == _challenge) _verificationId = id;
            },
          )
          .catchError((Object error) {
            unawaited(_smsAutofill.stopListening());
            if (sent.isCompleted) return;
            sent.completeError(
              AuthFailure(
                error is FirebaseAuthException
                    ? TFirebaseAuthException(error.code).message
                    : 'Could not send OTP. Please try again.',
              ),
            );
          }),
    );
    await sent.future;
  }

  Future<AuthSession> verifyOtp({required String phone, required String otp}) {
    final id = _verificationId;
    if (_signingIn case final inFlight?) return inFlight;
    if (id == null || _requestedPhone != _toE164(phone.trim())) {
      throw const AuthFailure('Please request a new OTP.');
    }
    return _signIn(
      PhoneAuthProvider.credential(verificationId: id, smsCode: otp.trim()),
    );
  }

  void cancelOtp() {
    _challenge++;
    _verificationId = null;
    _resendToken = null;
    _requestedPhone = null;
    _smsAutofill.clearPendingOtp();
    unawaited(_smsAutofill.stopListening());
  }

  Future<void> logout() {
    cancelOtp();
    return _client.logout();
  }

  Future<AuthSession> _signIn(PhoneAuthCredential credential) => _signingIn ??=
      _exchange(credential).whenComplete(() => _signingIn = null);

  Future<AuthSession> _exchange(PhoneAuthCredential credential) async {
    try {
      final result = await _firebaseAuth.signInWithCredential(credential);
      final account = result.user;
      if (account != null && _client.useFirebaseSession) {
        final user = await _client.startFirebaseSession(account);
        cancelOtp();
        return AuthSession(user: user);
      }
      final token = await account?.getIdToken(true);
      if (token == null || token.isEmpty) {
        throw const AuthFailure(
          'Could not verify your phone. Please request a new OTP.',
        );
      }
      final user = await _client.login(token, Platform.operatingSystem);
      cancelOtp();
      return AuthSession(user: user);
    } on FirebaseAuthException catch (error) {
      throw AuthFailure(TFirebaseAuthException(error.code).message);
    } on DioException catch (error) {
      try {
        await _firebaseAuth.signOut();
      } catch (_) {
        // Ignore cleanup failures so the backend error is preserved.
      }
      if (error.response?.statusCode == 403) {
        final blocked = _parseBlockBody(error.response?.data);
        if (blocked != null) throw blocked;
      }
      throw AuthFailure(switch (error.response?.statusCode) {
        401 => 'Phone verification expired. Please request a new OTP.',
        422 =>
          _readDetail(error) ??
              'The verified phone number is invalid. Check the number and try again.',
        429 =>
          _readDetail(error) ??
              'Too many sign-in attempts. Wait a minute and try again.',
        _ => 'Could not sign in to Century Decor Studio. Please try again.',
      });
    }
  }
}
