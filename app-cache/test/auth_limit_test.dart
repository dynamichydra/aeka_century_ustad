import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/cubit/auth/auth_cubit.dart';
import 'package:century_ai/data/models/auth_session.dart';
import 'package:century_ai/data/repositories/auth_repository.dart';
import 'package:century_ai/features/auth/presentation/pages/login_page.dart';
import 'package:century_ai/features/auth/presentation/pages/login_support_page.dart';
import 'package:century_ai/features/auth/presentation/pages/otp_page.dart';
import 'package:century_ai/router/app_routes.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final FutureOr<ResponseBody> Function(RequestOptions) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    await stream?.drain<void>();
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object? body) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

class _FakeUser extends Fake implements User {
  _FakeUser({required this.idToken});

  final String idToken;
  bool? lastForceRefresh;

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    lastForceRefresh = forceRefresh;
    return idToken;
  }
}

class _FakeUserCredential extends Fake implements UserCredential {
  _FakeUserCredential(this.user);

  @override
  final User? user;
}

class _FakeFirebaseAuth extends Fake implements FirebaseAuth {
  _FakeFirebaseAuth({this.user});

  final _FakeUser? user;
  int verifyCalls = 0;
  String? lastPhoneNumber;
  int signOutCalls = 0;
  String? sentVerificationId = 'ver-123';

  @override
  Future<void> verifyPhoneNumber({
    String? phoneNumber,
    PhoneMultiFactorInfo? multiFactorInfo,
    required PhoneVerificationCompleted verificationCompleted,
    required PhoneVerificationFailed verificationFailed,
    required PhoneCodeSent codeSent,
    required PhoneCodeAutoRetrievalTimeout codeAutoRetrievalTimeout,
    String? autoRetrievedSmsCodeForTesting,
    Duration timeout = const Duration(seconds: 30),
    int? forceResendingToken,
    MultiFactorSession? multiFactorSession,
  }) async {
    verifyCalls++;
    lastPhoneNumber = phoneNumber;
    codeSent(sentVerificationId!, null);
  }

  @override
  Future<UserCredential> signInWithCredential(AuthCredential credential) async {
    return _FakeUserCredential(user);
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
  }
}

class _StubAuthRepository extends Fake implements AuthRepository {
  _StubAuthRepository({this.onRequestOtp, this.onVerifyOtp});

  final Future<void> Function(String phone)? onRequestOtp;
  final Future<AuthSession> Function(String phone, String otp)? onVerifyOtp;

  @override
  Stream<AuthSession> get autoSignIns => const Stream.empty();

  @override
  Stream<String> get autoCodes => const Stream.empty();

  @override
  Future<void> requestOtp(String phone) =>
      onRequestOtp?.call(phone) ?? Future.value();

  @override
  Future<AuthSession> verifyOtp({
    required String phone,
    required String otp,
  }) =>
      onVerifyOtp?.call(phone, otp) ??
      Future.value(const AuthSession(user: {}));

  @override
  void cancelOtp() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AuthRepository pre-OTP eligibility & 100-user cap', () {
    late Dio dio;
    late Dio authDio;
    late ApiClient client;
    late _FakeFirebaseAuth firebaseAuth;
    late AuthRepository repository;
    late _FakeUser fakeUser;

    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      dio = Dio(BaseOptions(baseUrl: 'https://decor-studio-api.centuryply.com'));
      authDio = Dio(
        BaseOptions(baseUrl: 'https://decor-studio-api.centuryply.com'),
      );
      client = ApiClient(
        dio: dio,
        auth: authDio,
        storage: const FlutterSecureStorage(),
        signOut: () async {},
      );
      fakeUser = _FakeUser(idToken: 'firebase-id-token-123');
      firebaseAuth = _FakeFirebaseAuth(user: fakeUser);
      repository = AuthRepository(firebaseAuth: firebaseAuth, client: client);
    });

    tearDown(() => client.dispose());

    test(
      'LOGIN_LIMIT_REACHED on eligibility blocks Firebase OTP with AuthBlockException',
      () async {
        authDio.httpClientAdapter = _Adapter((request) {
          expect(request.method, 'POST');
          expect(request.path, '/auth/login/eligibility');
          expect(request.data, {'phoneNumber': '+919876543210'});
          expect(request.headers['Authorization'], isNull);
          return _json(403, {
            'detail': 'Maximum user login limit reached. Please contact support.',
            'code': 'LOGIN_LIMIT_REACHED',
            'allowed': false,
            'reason': 'LOGIN_LIMIT_REACHED',
          });
        });

        await expectLater(
          repository.requestOtp('9876543210'),
          throwsA(
            isA<AuthBlockException>().having(
              (e) => e.reason,
              'reason',
              AuthBlockReason.loginLimitReached,
            ),
          ),
        );
        expect(firebaseAuth.verifyCalls, 0);
      },
    );

    test(
      'NO_ACCOUNT_FOUND on eligibility blocks Firebase OTP with AuthBlockException',
      () async {
        authDio.httpClientAdapter = _Adapter((_) {
          return _json(403, {
            'detail': 'No account found for this phone number. Please contact support.',
            'code': 'NO_ACCOUNT_FOUND',
            'allowed': false,
            'reason': 'NO_ACCOUNT_FOUND',
          });
        });

        await expectLater(
          repository.requestOtp('9876543210'),
          throwsA(
            isA<AuthBlockException>().having(
              (e) => e.reason,
              'reason',
              AuthBlockReason.noAccountFound,
            ),
          ),
        );
        expect(firebaseAuth.verifyCalls, 0);
      },
    );

    test(
      'ACCOUNT_DEACTIVATED on eligibility blocks Firebase OTP with AuthBlockException',
      () async {
        authDio.httpClientAdapter = _Adapter((_) {
          return _json(403, {
            'detail': 'This account has been deactivated. Please contact support.',
            'code': 'ACCOUNT_DEACTIVATED',
            'allowed': false,
            'reason': 'ACCOUNT_DEACTIVATED',
          });
        });

        await expectLater(
          repository.requestOtp('9876543210'),
          throwsA(
            isA<AuthBlockException>().having(
              (e) => e.reason,
              'reason',
              AuthBlockReason.accountDeactivated,
            ),
          ),
        );
        expect(firebaseAuth.verifyCalls, 0);
      },
    );

    test('429 on eligibility stops before Firebase OTP', () async {
      authDio.httpClientAdapter = _Adapter((_) {
        return _json(429, {
          'detail': 'Too many attempts for this phone number. Please try again shortly.',
        });
      });

      await expectLater(
        repository.requestOtp('9876543210'),
        throwsA(
          isA<AuthFailure>().having(
            (e) => e.message,
            'message',
            contains('Too many attempts'),
          ),
        ),
      );
      expect(firebaseAuth.verifyCalls, 0);
    });

    test(
      'allowed eligibility proceeds to Firebase OTP and exchanges forced-refresh token via /auth/login',
      () async {
        final calls = <String>[];
        authDio.httpClientAdapter = _Adapter((request) {
          calls.add(request.path);
          if (request.path == '/auth/login/eligibility') {
            return _json(200, {
              'allowed': true,
              'isExistingUser': false,
              'reason': 'NEW_USER',
            });
          }
          expect(request.path, '/auth/login');
          expect(request.data['firebaseIdToken'], 'firebase-id-token-123');
          return _json(200, {
            'accessToken': 'jwt-access-1',
            'refreshToken': 'refresh-secret-1',
            'expiresIn': 3600,
            'isNewUser': true,
            'user': {
              'id': 'user-100',
              'firebaseUid': 'uid-100',
              'phoneNumber': '+919876543210',
              'isProfileComplete': false,
              'isActive': true,
            },
          });
        });

        await repository.requestOtp('9876543210');
        expect(firebaseAuth.verifyCalls, 1);
        expect(firebaseAuth.lastPhoneNumber, '+919876543210');

        final session = await repository.verifyOtp(
          phone: '9876543210',
          otp: '123456',
        );
        expect(fakeUser.lastForceRefresh, isTrue);
        expect(calls, ['/auth/login/eligibility', '/auth/login']);
        expect(session.user['id'], 'user-100');
        expect(client.user?['isProfileComplete'], isFalse);

        dio.httpClientAdapter = _Adapter((request) {
          expect(request.method, 'DELETE');
          expect(request.path, '/users/me');
          expect(request.headers['Authorization'], 'Bearer jwt-access-1');
          return _json(200, {'message': 'Account deactivated successfully'});
        });
        await client.deactivateCurrentUser();
      },
    );

    test(
      '403 NO_ACCOUNT_FOUND on /auth/login signs out of Firebase and throws AuthBlockException',
      () async {
        authDio.httpClientAdapter = _Adapter((request) {
          if (request.path == '/auth/login/eligibility') {
            return _json(200, {
              'allowed': true,
              'isExistingUser': false,
              'existsInFirebase': true,
              'reason': 'NEW_USER',
            });
          }
          return _json(403, {
            'detail': 'No account found for this phone number. Please contact support.',
            'code': 'NO_ACCOUNT_FOUND',
            'allowed': false,
            'reason': 'NO_ACCOUNT_FOUND',
          });
        });

        await repository.requestOtp('9876543210');
        await expectLater(
          repository.verifyOtp(phone: '9876543210', otp: '123456'),
          throwsA(
            isA<AuthBlockException>().having(
              (e) => e.reason,
              'reason',
              AuthBlockReason.noAccountFound,
            ),
          ),
        );
        expect(firebaseAuth.signOutCalls, 1);
      },
    );

    test(
      '403 LOGIN_LIMIT_REACHED on /auth/login signs out of Firebase and throws AuthBlockException',
      () async {
        authDio.httpClientAdapter = _Adapter((request) {
          if (request.path == '/auth/login/eligibility') {
            return _json(200, {
              'allowed': true,
              'isExistingUser': false,
              'reason': 'NEW_USER',
            });
          }
          return _json(403, {
            'detail': 'Maximum user login limit reached. Please contact support.',
            'code': 'LOGIN_LIMIT_REACHED',
            'allowed': false,
            'reason': 'LOGIN_LIMIT_REACHED',
          });
        });

        await repository.requestOtp('9876543210');
        await expectLater(
          repository.verifyOtp(phone: '9876543210', otp: '123456'),
          throwsA(
            isA<AuthBlockException>().having(
              (e) => e.reason,
              'reason',
              AuthBlockReason.loginLimitReached,
            ),
          ),
        );
        expect(firebaseAuth.signOutCalls, 1);
      },
    );
  });

  group('Auth UI routing for blocked login', () {
    GoRouter buildRouter({required bool otpInitial}) => GoRouter(
      initialLocation: otpInitial ? AppRoutes.otp : AppRoutes.login,
      routes: [
        GoRoute(
          path: AppRoutes.login,
          builder: (_, _) => const LoginPage(),
        ),
        GoRoute(
          path: AppRoutes.otp,
          builder: (_, _) => const OtpPage(phone: '9876543210'),
        ),
        GoRoute(
          path: AppRoutes.loginLimitPreview,
          builder: (_, _) => const LoginSupportPage.loginLimit(),
        ),
        GoRoute(
          path: AppRoutes.noAccountPreview,
          builder: (_, _) => const LoginSupportPage.noAccount(),
        ),
        GoRoute(
          path: AppRoutes.accountDeactivated,
          builder: (_, _) => const LoginSupportPage.accountDeactivated(),
        ),
      ],
    );

    testWidgets(
      'LoginPage routes to LoginSupportPage.loginLimit when pre-OTP cap is reached',
      (tester) async {
        final repo = _StubAuthRepository(
          onRequestOtp: (_) async {
            throw const AuthBlockException(
              AuthBlockReason.loginLimitReached,
              'Maximum user login limit reached.',
            );
          },
        );
        final router = buildRouter(otpInitial: false);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          RepositoryProvider<AuthRepository>.value(
            value: repo,
            child: BlocProvider(
              create: (_) => AuthCubit(repo),
              child: MaterialApp.router(routerConfig: router),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '9876543210');
        await tester.tap(find.byType(Checkbox));
        await tester.pump();
        await tester.tap(find.text('Get OTP'));
        await tester.pumpAndSettle();

        expect(find.text('Contact BSM to login'), findsOneWidget);
      },
    );

    testWidgets(
      'LoginPage routes to LoginSupportPage.noAccount when NO_ACCOUNT_FOUND is returned',
      (tester) async {
        final repo = _StubAuthRepository(
          onRequestOtp: (_) async {
            throw const AuthBlockException(
              AuthBlockReason.noAccountFound,
              'No account found for this phone number.',
            );
          },
        );
        final router = buildRouter(otpInitial: false);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          RepositoryProvider<AuthRepository>.value(
            value: repo,
            child: BlocProvider(
              create: (_) => AuthCubit(repo),
              child: MaterialApp.router(routerConfig: router),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '9876543210');
        await tester.tap(find.byType(Checkbox));
        await tester.pump();
        await tester.tap(find.text('Get OTP'));
        await tester.pumpAndSettle();

        expect(find.text('Contact admin to login'), findsOneWidget);
      },
    );

    testWidgets(
      'LoginPage routes to Account deactivated screen when ACCOUNT_DEACTIVATED is returned',
      (tester) async {
        final repo = _StubAuthRepository(
          onRequestOtp: (_) async {
            throw const AuthBlockException(
              AuthBlockReason.accountDeactivated,
              'This account has been deactivated.',
            );
          },
        );
        final router = buildRouter(otpInitial: false);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          RepositoryProvider<AuthRepository>.value(
            value: repo,
            child: BlocProvider(
              create: (_) => AuthCubit(repo),
              child: MaterialApp.router(routerConfig: router),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '9876543210');
        await tester.tap(find.byType(Checkbox));
        await tester.pump();
        await tester.tap(find.text('Get OTP'));
        await tester.pumpAndSettle();

        expect(
          find.text('This account has been deactivated. Contact BSM for help.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'OtpPage routes to LoginSupportPage.loginLimit if cap is hit during /auth/login',
      (tester) async {
        final repo = _StubAuthRepository(
          onVerifyOtp: (_, _) async {
            throw const AuthBlockException(
              AuthBlockReason.loginLimitReached,
              'Maximum user login limit reached.',
            );
          },
        );
        final router = buildRouter(otpInitial: true);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          RepositoryProvider<AuthRepository>.value(
            value: repo,
            child: BlocProvider(
              create: (_) => AuthCubit(repo),
              child: MaterialApp.router(routerConfig: router),
            ),
          ),
        );
        await tester.pump();

        await tester.enterText(find.byType(TextField), '123456');
        await tester.pump();
        await tester.tap(find.text('Verify'));
        await tester.pumpAndSettle();

        expect(find.text('Contact BSM to login'), findsOneWidget);
      },
    );

    testWidgets(
      'LoginPage routes to LoginSupportPage.noAccount when NO_ACCOUNT_FOUND is returned',
      (tester) async {
        final repo = _StubAuthRepository(
          onRequestOtp: (_) async {
            throw const AuthBlockException(
              AuthBlockReason.noAccountFound,
              'No account found for this phone number.',
            );
          },
        );
        final router = buildRouter(otpInitial: false);
        addTearDown(router.dispose);

        await tester.pumpWidget(
          RepositoryProvider<AuthRepository>.value(
            value: repo,
            child: BlocProvider(
              create: (_) => AuthCubit(repo),
              child: MaterialApp.router(routerConfig: router),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '9876543210');
        await tester.tap(find.byType(Checkbox));
        await tester.pump();
        await tester.tap(find.text('Get OTP'));
        await tester.pumpAndSettle();

        expect(find.text('Contact admin to login'), findsOneWidget);
      },
    );
  });
}
