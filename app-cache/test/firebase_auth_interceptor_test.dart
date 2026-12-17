import 'dart:async';

import 'package:century_ai/core/constants/api_constants.dart';
import 'package:century_ai/core/network/firebase_auth_interceptor.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

class _Auth extends Fake implements FirebaseAuth {
  @override
  User? currentUser;
}

class _User extends Fake implements User {
  _User(this.uid, this.token, {this.onTokenRequest});

  @override
  final String uid;
  final Future<String?> token;
  final void Function()? onTokenRequest;

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) {
    onTokenRequest?.call();
    return token;
  }
}

void main() {
  late _Auth auth;
  late Dio dio;
  late List<RequestOptions> dispatched;

  setUp(() {
    auth = _Auth();
    dio = Dio(BaseOptions(baseUrl: TApiConstants.baseUrl));
    dispatched = [];
    dio.interceptors.add(FirebaseAuthInterceptor(dio, auth: auth));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          dispatched.add(request);
          handler.resolve(Response(requestOptions: request, statusCode: 200));
        },
      ),
    );
  });

  tearDown(() => dio.close());

  test('signed-out browsing works and private calls are blocked', () async {
    await dio.get<void>('/browse/featured');
    await expectLater(dio.get<void>('/profile'), throwsA(isA<DioException>()));
    await expectLater(dio.get<void>('/me/edits'), throwsA(isA<DioException>()));
    await expectLater(
      dio.post<void>('/upload/init'),
      throwsA(isA<DioException>()),
    );
    expect(dispatched.single.path, '/browse/featured');
    expect(dispatched.single.headers['Authorization'], isNull);
  });

  test(
    'account changes while fetching a token block the pending call',
    () async {
      final token = Completer<String?>();
      final tokenRequested = Completer<void>();
      auth.currentUser = _User(
        'first',
        token.future,
        onTokenRequest: tokenRequested.complete,
      );
      final pending = expectLater(
        dio.get<void>('/me/edits'),
        throwsA(isA<DioException>()),
      );
      await tokenRequested.future;
      auth.currentUser = _User('second', Future.value('second-test-token'));
      token.complete('first-test-token');

      await pending;
      expect(dispatched, isEmpty);
    },
  );

  test('the API receives a token and a signed storage URL does not', () async {
    auth.currentUser = _User('first', Future.value('test-token'));

    await dio.get<void>('/me/edits');
    await dio.put<void>('https://storage.example.test/object?signature=test');

    expect(dispatched.first.headers['Authorization'], 'Bearer test-token');
    expect(dispatched.last.headers['Authorization'], isNull);
  });
}
