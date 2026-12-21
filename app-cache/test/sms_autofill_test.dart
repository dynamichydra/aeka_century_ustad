import 'dart:async';

import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/cubit/auth/auth_cubit.dart';
import 'package:century_ai/data/models/auth_session.dart';
import 'package:century_ai/data/repositories/auth_repository.dart';
import 'package:century_ai/data/services/sms_autofill_service.dart';
import 'package:century_ai/features/auth/presentation/pages/otp_page.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _StubAuthRepo extends Fake implements AuthRepository {
  _StubAuthRepo({this.onVerify});

  final Future<AuthSession> Function(String phone, String otp)? onVerify;

  @override
  Stream<AuthSession> get autoSignIns => const Stream.empty();

  @override
  Stream<String> get autoCodes => const Stream.empty();

  @override
  Future<AuthSession> verifyOtp({required String phone, required String otp}) =>
      onVerify?.call(phone, otp) ??
      Future.value(const AuthSession(user: {'isProfileComplete': true}));

  @override
  Future<void> requestOtp(String phone) => Future.value();
}

class _FakeApiClientForOtp extends Fake implements ApiClient {
  @override
  Map<String, dynamic>? get user => null;

  @override
  Future<Map<String, dynamic>> checkLoginEligibility(String phoneNumber) async =>
      const {'allowed': true, 'isExistingUser': true, 'reason': 'EXISTING_USER'};
}

class _TimeoutCapturingFirebaseAuth extends Fake implements FirebaseAuth {
  _TimeoutCapturingFirebaseAuth({this.onVerify});

  final VoidCallback? onVerify;
  Duration? capturedTimeout;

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
    onVerify?.call();
    capturedTimeout = timeout;
    codeSent('ver-test', null);
    if (timeout == Duration.zero) {
      codeAutoRetrievalTimeout('ver-test');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SmsAutofillService', () {
    test('extractOtp extracts 6-digit OTP from Firebase and custom SMS', () {
      expect(
        SmsAutofillService.extractOtp(
          '482910 is your verification code for Century Decor Studio.',
        ),
        '482910',
      );
      expect(
        SmsAutofillService.extractOtp(
          '<#> Your Century OTP is 915204\nFA+9qCX9VSu',
        ),
        '915204',
      );
      expect(SmsAutofillService.extractOtp('No code here 1234'), isNull);
      expect(SmsAutofillService.extractOtp(null), isNull);
    });

    test('startListening and stopListening invoke platform channel on Android', () async {
      const channel = MethodChannel('century_ai/sms_consent_test');
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            return true;
          });

      final service = SmsAutofillService(
        channel: channel,
        isAndroidOverride: true,
      );
      final started = await service.startListening();
      await service.dispose();

      expect(started, isTrue);
      expect(calls, ['startListening', 'stopListening']);
    });

    testWidgets(
      'OtpPage populates and auto-verifies OTP received via Google SMS consent',
      (tester) async {
        const channel = MethodChannel('century_ai/sms_consent_otp_widget_test');
        final calls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call.method);
              return true;
            });

        String? verifiedOtp;
        final repo = _StubAuthRepo(
          onVerify: (_, otp) async {
            verifiedOtp = otp;
            return const AuthSession(user: {'isProfileComplete': true});
          },
        );
        final smsService = SmsAutofillService(
          channel: channel,
          isAndroidOverride: true,
        );
        addTearDown(smsService.dispose);

        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) =>
                  OtpPage(phone: '9876543210', smsAutofill: smsService),
            ),
          ],
        );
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
        expect(calls, ['startListening']);

        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              channel.codec.encodeMethodCall(
                const MethodCall(
                  'onOtpReceived',
                  '639481 is your verification code.',
                ),
              ),
              (_) {},
            );
        await tester.pump();

        expect(verifiedOtp, '639481');
      },
    );

    test('requestOtp arms SMS User Consent before verifyPhoneNumber and uses Duration.zero on Android', () async {
      const channel = MethodChannel('century_ai/sms_consent_order_test');
      final events = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            events.add(call.method);
            return true;
          });
      final smsService = SmsAutofillService(
        channel: channel,
        isAndroidOverride: true,
      );
      addTearDown(smsService.dispose);

      final firebaseAuth = _TimeoutCapturingFirebaseAuth(
        onVerify: () => events.add('verifyPhoneNumber'),
      );
      final repo = AuthRepository(
        firebaseAuth: firebaseAuth,
        client: _FakeApiClientForOtp(),
        smsAutofill: smsService,
      );

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await repo.requestOtp('9876543210');
      expect(firebaseAuth.capturedTimeout, Duration.zero);
      expect(events, ['startListening', 'verifyPhoneNumber']);

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await repo.requestOtp('9876543210');
      expect(firebaseAuth.capturedTimeout, const Duration(seconds: 60));
    });

    test('SmsAutofillService buffers pending OTP until consumed', () async {
      const channel = MethodChannel('century_ai/sms_consent_buffer_test');
      final service = SmsAutofillService(
        channel: channel,
        isAndroidOverride: true,
      );
      addTearDown(service.dispose);

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              const MethodCall('onOtpReceived', '712904'),
            ),
            (_) {},
          );

      expect(service.consumePendingOtp(), '712904');
      expect(service.consumePendingOtp(), isNull);
    });
  });
}
