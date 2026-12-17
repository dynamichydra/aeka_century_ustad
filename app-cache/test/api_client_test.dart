import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:century_ai/core/constants/api_constants.dart';
import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/core/network/firebase_auth_interceptor.dart';
import 'package:century_ai/router/app_routes.dart';
import 'package:century_ai/router/router.dart';
import 'package:dio/dio.dart';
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

ResponseBody _json(int status, [Object? body]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

Map<String, dynamic> _tokens(int rotation) => {
  'accessToken': 'access-$rotation',
  'refreshToken': 'refresh-$rotation',
  'expiresIn': 3600,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  const account = {'firebaseUid': 'test-uid', 'isProfileComplete': true};
  late Dio dio;
  late Dio auth;
  late ApiClient client;
  late int signOuts;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    dio = Dio(BaseOptions(baseUrl: 'https://backend.test'));
    auth = Dio(BaseOptions(baseUrl: 'https://backend.test'));
    signOuts = 0;
    client = ApiClient(
      dio: dio,
      auth: auth,
      storage: storage,
      signOut: () async {
        signOuts++;
      },
    );
    addTearDown(client.dispose);
  });

  test('the deployed production API uses backend JWT authentication', () {
    if (TApiConstants.baseUrl != TApiConstants.productionUrl) return;
    final productionClient = ApiClient.shared;
    expect(productionClient.useFirebaseSession, isFalse);
    expect(
      productionClient.dio.interceptors.whereType<FirebaseAuthInterceptor>(),
      isEmpty,
    );
  });

  Future<void> login() => client.login('firebase-id-token', 'test');

  test(
    'parallel and late 401s share one rotation, then retry with stored tokens',
    () async {
      int rotations = 0;
      final refreshing = Completer<void>();
      final rotate = Completer<void>();
      final lateError = Completer<void>();
      auth.httpClientAdapter = _Adapter((request) async {
        expect(request.headers['Authorization'], isNull);
        if (request.path == '/auth/login') {
          expect(request.data, {
            'firebaseIdToken': 'firebase-id-token',
            'deviceInfo': 'test',
          });
          return _json(200, {..._tokens(0), 'user': account});
        }
        expect(request.path, '/auth/refresh');
        expect(request.data, {'refreshToken': 'refresh-0'});
        rotations++;
        if (!refreshing.isCompleted) refreshing.complete();
        await rotate.future;
        return _json(200, _tokens(1));
      });
      dio.httpClientAdapter = _Adapter((request) async {
        if (request.headers['Authorization'] == 'Bearer access-0') {
          if (request.path == '/late') await lateError.future;
          return _json(401);
        }
        expect(request.headers['Authorization'], 'Bearer access-1');
        expect(request.extra['retried'], isTrue);
        expect(jsonDecode((await storage.readAll()).values.single), {
          'accessToken': 'access-1',
          'refreshToken': 'refresh-1',
        });
        if (request.path == '/upload') {
          expect(request.data, isA<FormData>());
          expect((request.data as FormData).fields.single.value, 'sample');
        }
        return _json(200, {});
      });
      await login();
      final first = dio.get('/browse/featured');
      final second = dio.post(
        '/upload',
        data: FormData.fromMap({'name': 'sample'}),
      );
      final late = dio.get('/late');
      await refreshing.future;
      rotate.complete();
      await Future.wait([first, second]);
      lateError.complete();
      await late;
      expect(rotations, 1);
    },
  );

  test('a retry that still receives 401 does not refresh again', () async {
    int rotations = 0;
    int requests = 0;
    auth.httpClientAdapter = _Adapter((request) {
      if (request.path == '/auth/login') {
        return _json(200, {..._tokens(0), 'user': account});
      }
      rotations++;
      return _json(200, _tokens(1));
    });
    dio.httpClientAdapter = _Adapter((_) {
      requests++;
      return _json(401);
    });
    await login();
    await expectLater(
      dio.put('/users/me', data: {}),
      throwsA(isA<DioException>()),
    );
    expect(rotations, 1);
    expect(requests, 2);
  });

  for (final failureStatus in [401, 404]) {
    test(
      'refresh $failureStatus clears the session and redirects to login',
      () async {
        await client.restore();
        final before = signOuts;
        auth.httpClientAdapter = _Adapter(
          (request) => request.path == '/auth/login'
              ? _json(200, {..._tokens(0), 'user': account})
              : _json(failureStatus),
        );
        dio.httpClientAdapter = _Adapter((_) => _json(401));
        await login();
        await expectLater(
          dio.get('/me/favourites'),
          throwsA(isA<DioException>()),
        );
        expect(await storage.readAll(), isEmpty);
        expect(signOuts, before + 1);
        expect(client.user, isNull);
        expect(sessionRedirect(client, AppRoutes.heart), AppRoutes.login);
      },
    );
  }

  for (final complete in [false, true]) {
    test(
      'startup restores and routes with isProfileComplete=$complete',
      () async {
        expect(sessionRedirect(client, AppRoutes.home), AppRoutes.startup);
        final user = {...account, 'isProfileComplete': complete};
        auth.httpClientAdapter = _Adapter((request) {
          if (request.path == '/auth/login') {
            return _json(200, {..._tokens(0), 'user': user});
          }
          expect(request.path, '/auth/refresh');
          expect(request.data, {'refreshToken': 'refresh-0'});
          return _json(200, _tokens(1));
        });
        await login();
        client = ApiClient(
          dio: dio = Dio(BaseOptions(baseUrl: 'https://backend.test')),
          auth: auth,
          storage: storage,
          signOut: () async {},
        );
        addTearDown(client.dispose);
        dio.httpClientAdapter = _Adapter((request) {
          expect(request.path, '/users/me');
          expect(request.headers['Authorization'], 'Bearer access-1');
          if (request.method == 'PUT') return _json(200, account);
          return _json(200, user);
        });
        await client.restore();
        expect(
          sessionRedirect(client, AppRoutes.startup),
          complete ? AppRoutes.home : AppRoutes.profileSetup,
        );
        expect(client.user, user);
        if (!complete) {
          expect(
            sessionRedirect(client, AppRoutes.camera),
            AppRoutes.profileSetup,
          );
          await client.updateProfile({'firstName': 'Example'});
          expect(
            sessionRedirect(client, AppRoutes.profileSetup),
            AppRoutes.home,
          );
        }
      },
    );
  }

  test(
    'logout revokes the stored token and clears locally even offline',
    () async {
      await client.restore();
      auth.httpClientAdapter = _Adapter((request) {
        if (request.path == '/auth/login') {
          return _json(200, {..._tokens(0), 'user': account});
        }
        expect(request.path, '/auth/logout');
        expect(request.data, {'refreshToken': 'refresh-0'});
        return _json(503);
      });
      await login();
      await client.logout();
      expect(await storage.readAll(), isEmpty);
      expect(client.user, isNull);
      expect(signOuts, 2);
    },
  );

  test(
    'an external upload gets no backend Authorization header or refresh',
    () async {
      auth.httpClientAdapter = _Adapter((request) {
        expect(request.path, '/auth/login');
        return _json(200, {..._tokens(0), 'user': account});
      });
      dio.httpClientAdapter = _Adapter((request) {
        expect(request.headers['Authorization'], isNull);
        return _json(401);
      });
      await login();
      await expectLater(
        dio.put('https://storage.test/upload'),
        throwsA(isA<DioException>()),
      );
      expect(client.user, account);
    },
  );
}
