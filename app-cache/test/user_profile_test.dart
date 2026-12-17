import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:century_ai/core/constants/api_constants.dart';
import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/data/models/user_profile.dart';
import 'package:century_ai/data/repositories/user_profile_repository.dart';
import 'package:century_ai/features/auth/presentation/pages/profile_setup_page.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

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

Future<ApiClient> _createAuthenticatedClient(Dio dio) async {
  final auth = Dio(BaseOptions(baseUrl: dio.options.baseUrl));
  auth.httpClientAdapter = _Adapter((request) {
    if (request.path == '/auth/login') {
      return _json(200, {
        'accessToken': 'access-0',
        'refreshToken': 'refresh-0',
        'expiresIn': 3600,
        'user': {'id': 'user-1', 'isProfileComplete': true},
      });
    }
    return _json(401, {'detail': 'Refresh expired'});
  });
  final client = ApiClient(
    dio: dio,
    auth: auth,
    storage: const FlutterSecureStorage(),
    signOut: () async {},
  );
  await client.login('firebase-id-token', 'test');
  return client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('production API URL points to live Century Ustad backend', () {
    expect(
      TApiConstants.productionUrl,
      'https://decor-studio-api.centuryply.com',
    );
  });

  group('UserProfile model', () {
    test('fromJson parses MESSAGE envelope and empty strings', () {
      final profile = UserProfile.fromJson({
        'SUCCESS': true,
        'MESSAGE': {
          'firstName': '',
          'lastName': '',
          'email': '',
          'address': '',
          'motherTongue': '',
          'occupation': '',
          'phoneNumber': '+919876543210',
        },
      });

      expect(profile.firstName, '');
      expect(profile.lastName, '');
      expect(profile.email, '');
      expect(profile.address, '');
      expect(profile.motherTongue, '');
      expect(profile.occupation, '');
      expect(profile.phoneNumber, '+919876543210');
      expect(profile.isComplete, isFalse);
    });

    test('isComplete is true only when all 6 editable fields are non-empty', () {
      const complete = UserProfile(
        firstName: 'Anis',
        lastName: 'Khan',
        email: 'anis@example.com',
        address: 'Mumbai',
        motherTongue: 'Hindi',
        occupation: 'Contractor',
      );
      expect(complete.isComplete, isTrue);
      expect(complete.copyWith(address: '   ').isComplete, isFalse);
    });

    test('fromJson throws FormatException on invalid envelope', () {
      expect(
        () => UserProfile.fromJson({'SUCCESS': false, 'MESSAGE': {}}),
        throwsFormatException,
      );
    });

    test(
      'toUpdateJson excludes phoneNumber, empty strings, and unchanged fields',
      () {
        const previous = UserProfile(
          firstName: 'Anis',
          lastName: 'Khan',
          email: 'anis@example.com',
          address: 'Kolkata',
          motherTongue: 'Bangla',
          occupation: 'Contractor',
          phoneNumber: '+919876543210',
        );

        final full = previous.toUpdateJson();
        expect(full.containsKey('phoneNumber'), isFalse);
        expect(full, {
          'firstName': 'Anis',
          'lastName': 'Khan',
          'email': 'anis@example.com',
          'address': 'Kolkata',
          'motherTongue': 'Bangla',
          'occupation': 'Contractor',
        });

        final partial = previous
            .copyWith(address: '  Mumbai  ', phoneNumber: '+911111111111')
            .toUpdateJson(previous: previous);
        expect(partial, {'address': 'Mumbai'});

        const withEmpty = UserProfile(
          firstName: '  Anis ',
          lastName: '   ',
          email: '',
          address: 'Mumbai',
          phoneNumber: '+919876543210',
        );
        expect(withEmpty.toUpdateJson(), {
          'firstName': 'Anis',
          'address': 'Mumbai',
        });
      },
    );
  });

  group('ProfileValidator', () {
    test('enforces backend lengths and email format', () {
      expect(ProfileValidator.validateFirstName('   '), isNotNull);
      expect(ProfileValidator.validateFirstName('a' * 101), isNotNull);
      expect(ProfileValidator.validateFirstName('Anis'), isNull);

      expect(ProfileValidator.validateEmail(''), isNotNull);
      expect(ProfileValidator.validateEmail('ab'), isNotNull);
      expect(ProfileValidator.validateEmail('not-an-email'), isNotNull);
      expect(ProfileValidator.validateEmail('${'a' * 250}@b.com'), isNotNull);
      expect(ProfileValidator.validateEmail('user@example.com'), isNull);

      expect(ProfileValidator.validateAddress('a' * 501), isNotNull);
      expect(ProfileValidator.validateMotherTongue('a' * 101), isNotNull);
      expect(ProfileValidator.validateOccupation('a' * 121), isNotNull);
    });
  });

  group('UserProfileRepository', () {
    late Dio dio;
    late ApiClient client;
    late UserProfileRepository repository;

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      dio = Dio(
        BaseOptions(baseUrl: 'https://decor-studio-api.centuryply.com'),
      );
      client = await _createAuthenticatedClient(dio);
      repository = UserProfileRepository(client);
    });

    tearDown(() => client.dispose());

    test('fetchProfile parses GET /profile MESSAGE envelope', () async {
      dio.httpClientAdapter = _Adapter((request) {
        expect(request.method, 'GET');
        expect(request.path, '/profile');
        expect(request.headers['Authorization'], 'Bearer access-0');
        return _json(200, {
          'SUCCESS': true,
          'MESSAGE': {
            'firstName': 'Ravi',
            'lastName': 'Sharma',
            'email': 'ravi@example.com',
            'address': 'Delhi',
            'motherTongue': 'Hindi',
            'occupation': 'Contractor',
            'phoneNumber': '+919876543210',
          },
        });
      });

      final profile = await repository.fetchProfile();
      expect(profile.firstName, 'Ravi');
      expect(profile.phoneNumber, '+919876543210');
      expect(profile.isComplete, isTrue);
    });

    test('fetchProfile throws typed unauthorized error on 401', () async {
      dio.httpClientAdapter = _Adapter(
        (_) => _json(401, {'detail': 'Unauthorized'}),
      );

      await expectLater(
        repository.fetchProfile(),
        throwsA(
          isA<ProfileApiException>()
              .having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)
              .having((e) => e.statusCode, 'statusCode', 401),
        ),
      );
    });

    test('fetchProfile throws typed network error on timeout', () async {
      dio.httpClientAdapter = _Adapter((request) {
        throw DioException(
          requestOptions: request,
          type: DioExceptionType.connectionTimeout,
        );
      });

      await expectLater(
        repository.fetchProfile(),
        throwsA(
          isA<ProfileApiException>().having(
            (e) => e.isNetworkError,
            'isNetworkError',
            isTrue,
          ),
        ),
      );
    });

    test(
      'saveProfile sends PUT /profile without phoneNumber and parses 422 details',
      () async {
        final sentPayloads = <Object?>[];
        dio.httpClientAdapter = _Adapter((request) {
          expect(request.method, 'PUT');
          expect(request.path, '/profile');
          expect(request.headers['Authorization'], 'Bearer access-0');
          sentPayloads.add(request.data);
          if (sentPayloads.length == 1) {
            return _json(200, {
              'SUCCESS': true,
              'MESSAGE': {
                'firstName': 'Ravi',
                'lastName': 'Sharma',
                'email': 'ravi@example.com',
                'address': 'Mumbai',
                'motherTongue': 'Hindi',
                'occupation': 'Contractor',
                'phoneNumber': '+919876543210',
              },
            });
          }
          return _json(422, {
            'detail': [
              {
                'loc': ['body', 'email'],
                'msg': 'Value error, Please provide a valid email address',
                'type': 'value_error',
              },
            ],
          });
        });

        const draft = UserProfile(
          firstName: '  Ravi ',
          lastName: 'Sharma',
          email: 'ravi@example.com',
          address: 'Mumbai',
          motherTongue: 'Hindi',
          occupation: 'Contractor',
          phoneNumber: '+919876543210',
        );
        final saved = await repository.saveProfile(draft);
        expect(saved.address, 'Mumbai');
        expect(sentPayloads.first, {
          'firstName': 'Ravi',
          'lastName': 'Sharma',
          'email': 'ravi@example.com',
          'address': 'Mumbai',
          'motherTongue': 'Hindi',
          'occupation': 'Contractor',
        });

        await expectLater(
          repository.saveProfile(draft),
          throwsA(
            isA<ProfileApiException>()
                .having((e) => e.statusCode, 'statusCode', 422)
                .having(
                  (e) => e.fieldErrors['email'],
                  'email field error',
                  'Please enter a valid email',
                ),
          ),
        );
      },
    );

    test('saveProfile surfaces 403 error code on NO_ACCOUNT_FOUND', () async {
      dio.httpClientAdapter = _Adapter((_) {
        return _json(403, {
          'detail': 'No account found for this phone number. Please contact support.',
          'code': 'NO_ACCOUNT_FOUND',
        });
      });

      const draft = UserProfile(
        firstName: 'Ravi',
        lastName: 'Sharma',
        email: 'ravi@example.com',
        address: 'Mumbai',
        motherTongue: 'Hindi',
        occupation: 'Contractor',
      );
      await expectLater(
        repository.saveProfile(draft),
        throwsA(
          isA<ProfileApiException>()
              .having((e) => e.statusCode, 'statusCode', 403)
              .having((e) => e.code, 'code', 'NO_ACCOUNT_FOUND'),
        ),
      );
    });

    test(
      'deleteAccountSequence calls DELETE /profile before Firebase delete and signOut, ignoring user-not-found',
      () async {
        final events = <String>[];
        dio.httpClientAdapter = _Adapter((request) {
          expect(request.method, 'DELETE');
          expect(request.path, '/profile');
          expect(request.headers['Authorization'], 'Bearer access-0');
          events.add('backend_delete_profile');
          return _json(200, {
            'SUCCESS': true,
            'MESSAGE': 'Profile deleted successfully',
          });
        });

        await repository.deleteAccountSequence(
          cleanupBeforeBackendDelete: () async => events.add('storage_cleanup'),
          deleteFirebaseUser: () async {
            events.add('firebase_user_delete');
            throw FirebaseAuthException(code: 'user-not-found');
          },
          clearSessionAndSignOut: () async => events.add('logout_and_clear'),
          cleanupLocalAfterDelete: () async => events.add('local_db_cleanup'),
        );

        expect(events, [
          'storage_cleanup',
          'backend_delete_profile',
          'firebase_user_delete',
          'logout_and_clear',
          'local_db_cleanup',
        ]);
      },
    );

    test(
      'deleteAccountSequence aborts before Firebase delete and signOut if DELETE /profile fails',
      () async {
        final events = <String>[];
        dio.httpClientAdapter = _Adapter((request) {
          events.add('backend_delete_profile');
          return _json(500, {'detail': 'Server error'});
        });

        await expectLater(
          repository.deleteAccountSequence(
            deleteFirebaseUser: () async => events.add('firebase_user_delete'),
            clearSessionAndSignOut: () async => events.add('logout_and_clear'),
          ),
          throwsA(
            isA<ProfileApiException>().having(
              (e) => e.statusCode,
              'statusCode',
              500,
            ),
          ),
        );

        expect(events, ['backend_delete_profile']);
      },
    );
  });

  group('ProfileSetupPage integration', () {
    late Dio dio;
    late ApiClient client;
    late UserProfileRepository repository;

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      dio = Dio(
        BaseOptions(baseUrl: 'https://decor-studio-api.centuryply.com'),
      );
      client = await _createAuthenticatedClient(dio);
      repository = UserProfileRepository(client);
    });

    tearDown(() => client.dispose());

    Widget buildScreen({required bool viewMode}) => MaterialApp(
      home: RepositoryProvider<UserProfileRepository>.value(
        value: repository,
        child: ProfileSetupPage(viewMode: viewMode),
      ),
    );

    testWidgets(
      'loads GET /profile, shows read-only phoneNumber, validates before PUT',
      (tester) async {
        var putCalled = false;
        dio.httpClientAdapter = _Adapter((request) {
          if (request.method == 'GET') {
            return _json(200, {
              'SUCCESS': true,
              'MESSAGE': {
                'firstName': '',
                'lastName': '',
                'email': '',
                'address': '',
                'motherTongue': '',
                'occupation': '',
                'phoneNumber': '+919876543210',
              },
            });
          }
          putCalled = true;
          return _json(200, {'SUCCESS': true, 'MESSAGE': {}});
        });

        await tester.pumpWidget(buildScreen(viewMode: false));
        await tester.pumpAndSettle();

        expect(find.text('+919876543210'), findsOneWidget);
        expect(find.text('Select Your Mother Tongue'), findsOneWidget);
        expect(find.text('Select Your Occupation'), findsOneWidget);

        await tester.ensureVisible(find.text('Submit'));
        await tester.tap(find.text('Submit'));
        await tester.pumpAndSettle();

        expect(putCalled, isFalse);
        expect(find.text('This field is required'), findsWidgets);
      },
    );

    testWidgets(
      'viewMode edits send partial PUT /profile without phoneNumber and show inline 422 errors',
      (tester) async {
        final putBodies = <Map<String, dynamic>>[];
        var return422 = true;

        dio.httpClientAdapter = _Adapter((request) {
          if (request.method == 'GET') {
            return _json(200, {
              'SUCCESS': true,
              'MESSAGE': {
                'firstName': 'Asha',
                'lastName': 'Verma',
                'email': 'asha@example.com',
                'address': 'Pune',
                'motherTongue': 'Hindi',
                'occupation': 'Contractor',
                'phoneNumber': '+919876543210',
              },
            });
          }
          putBodies.add(Map<String, dynamic>.from(request.data as Map));
          if (return422) {
            return422 = false;
            return _json(422, {
              'detail': [
                {
                  'loc': ['body', 'address'],
                  'msg': 'Address cannot be serviced',
                  'type': 'value_error',
                },
              ],
            });
          }
          return _json(200, {
            'SUCCESS': true,
            'MESSAGE': {
              'firstName': 'Asha',
              'lastName': 'Verma',
              'email': 'asha@example.com',
              'address': 'Mumbai',
              'motherTongue': 'Hindi',
              'occupation': 'Contractor',
              'phoneNumber': '+919876543210',
            },
          });
        });

        await tester.pumpWidget(buildScreen(viewMode: true));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Edit'));
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();

        final addressField = find.widgetWithText(TextFormField, 'Pune');
        await tester.enterText(addressField, 'Mumbai');

        await tester.ensureVisible(find.text('Update'));
        await tester.tap(find.text('Update'));
        await tester.pumpAndSettle();

        expect(putBodies.last, {'address': 'Mumbai'});
        expect(find.text('Address cannot be serviced'), findsWidgets);

        await tester.ensureVisible(find.text('Update'));
        await tester.tap(find.text('Update'));
        await tester.pumpAndSettle();

        expect(putBodies, hasLength(2));
        expect(putBodies.last, {'address': 'Mumbai'});
        expect(find.text('Profile updated'), findsOneWidget);
        expect(find.text('Edit'), findsOneWidget);
      },
    );
  });
}
