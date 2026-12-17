import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/cubit/image_edit/image_edit_cubit.dart';
import 'package:century_ai/cubit/tokens/token_cubit.dart';
import 'package:century_ai/data/services/token_service.dart';
import 'package:century_ai/features/camera_pages/data/services/image_edit_service.dart';
import 'package:century_ai/features/camera_pages/presentation/widgets/toolbar/credit_usage_button.dart';
import 'package:century_ai/features/home/presentation/widgets/home_drawer.dart';
import 'package:dio/dio.dart';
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
    return _json(401, {'detail': 'Expired'});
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

class _FakeImageEditService extends Fake implements ImageEditService {
  int tryOnCalls = 0;

  @override
  Future<File> tryOnFurnitureV4({
    required File roomImage,
    required File patternImage,
    required int x1,
    required int y1,
    required int x2,
    required int y2,
    double? objW,
    double? objH,
  }) async {
    tryOnCalls++;
    final dir = await Directory.systemTemp.createTemp('tryon_test_');
    final file = File('${dir.path}/result.png');
    await file.writeAsBytes([1, 2, 3]);
    return file;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TokenBalance & TokenPage models', () {
    test('fromJson parses balance fields and helpers', () {
      final balance = TokenBalance.fromJson({
        'uid': 'uid-1',
        'totalTokens': 15,
        'usedTokens': 12,
        'remainingTokens': 3,
        'periodMonth': '2026-12',
        'resetsOn': '2027-01-01T00:00:00Z',
      });

      expect(balance.uid, 'uid-1');
      expect(balance.totalTokens, 15);
      expect(balance.usedTokens, 12);
      expect(balance.remainingTokens, 3);
      expect(balance.periodMonth, '2026-12');
      expect(balance.resetsOn, DateTime.utc(2027, 1, 1));
      expect(balance.hasAtLeast(3), isTrue);
      expect(balance.hasAtLeast(4), isFalse);
      expect(balance.isExhausted, isFalse);
      expect(balance.copyWith(remainingTokens: 0).isExhausted, isTrue);

      final page = TokenPage.fromJson({
        'items': [
          {
            'uid': 'uid-1',
            'totalTokens': 15,
            'usedTokens': 12,
            'remainingTokens': 3,
            'periodMonth': '2026-12',
            'resetsOn': '2027-01-01T00:00:00Z',
          },
        ],
        'total': 1,
        'limit': 50,
        'offset': 0,
      });
      expect(page.items, hasLength(1));
      expect(page.total, 1);
    });
  });

  group('TokenService & TokenCubit', () {
    late Dio dio;
    late ApiClient client;
    late TokenService service;
    late TokenCubit cubit;

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      dio = Dio(
        BaseOptions(baseUrl: 'https://decor-studio-api.centuryply.com'),
      );
      client = await _createAuthenticatedClient(dio);
      service = TokenService(client.dio);
      cubit = TokenCubit(service);
    });

    tearDown(() async {
      await cubit.close();
      client.dispose();
    });

    test('getMyTokens and useTokens attach Bearer token and update cubit state', () async {
      dio.httpClientAdapter = _Adapter((request) {
        expect(request.headers['Authorization'], 'Bearer access-0');
        if (request.method == 'GET' && request.path == '/tokens/me') {
          return _json(200, {
            'uid': 'uid-1',
            'totalTokens': 15,
            'usedTokens': 3,
            'remainingTokens': 12,
            'periodMonth': '2026-12',
            'resetsOn': '2027-01-01T00:00:00Z',
          });
        }
        if (request.method == 'POST' && request.path == '/tokens/use') {
          expect(request.data, {'amount': 1, 'reason': 'tryon_generate'});
          return _json(200, {
            'uid': 'uid-1',
            'totalTokens': 15,
            'usedTokens': 4,
            'remainingTokens': 11,
            'periodMonth': '2026-12',
            'resetsOn': '2027-01-01T00:00:00Z',
          });
        }
        if (request.method == 'POST' && request.path == '/tokens/data') {
          return _json(200, {
            'items': [
              {
                'uid': 'uid-1',
                'totalTokens': 15,
                'usedTokens': 4,
                'remainingTokens': 11,
                'periodMonth': '2026-12',
                'resetsOn': '2027-01-01T00:00:00Z',
              },
            ],
            'total': 1,
            'limit': 50,
            'offset': 0,
          });
        }
        return _json(404, {});
      });

      final loaded = await cubit.loadBalance();
      expect(loaded?.remainingTokens, 12);
      expect(cubit.state.balance?.usedTokens, 3);

      final used = await cubit.consumeTokens();
      expect(used.remainingTokens, 11);
      expect(cubit.state.balance?.usedTokens, 4);

      final page = await service.queryTokens(periodMonth: '2026-12');
      expect(page.items.single.remainingTokens, 11);
    });

    test('useTokens throws MonthlyTokenLimitException on 403 and refreshes balance', () async {
      dio.httpClientAdapter = _Adapter((request) {
        if (request.path == '/tokens/use') {
          return _json(403, {'detail': 'Monthly token limit reached'});
        }
        if (request.path == '/tokens/me') {
          return _json(200, {
            'uid': 'uid-1',
            'totalTokens': 15,
            'usedTokens': 15,
            'remainingTokens': 0,
            'periodMonth': '2026-12',
            'resetsOn': '2027-01-01T00:00:00Z',
          });
        }
        return _json(404, {});
      });

      await expectLater(
        cubit.consumeTokens(),
        throwsA(isA<MonthlyTokenLimitException>()),
      );
      expect(cubit.state.balance?.isExhausted, isTrue);
      expect(cubit.state.balance?.remainingTokens, 0);
    });
  });

  group('ImageEditCubit token deduction on Apply only', () {
    late Dio dio;
    late ApiClient client;
    late TokenService tokenService;
    late _FakeImageEditService editService;
    late ImageEditCubit cubit;
    late File tempRoom;
    late File tempPattern;

    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      dio = Dio(
        BaseOptions(baseUrl: 'https://decor-studio-api.centuryply.com'),
      );
      client = await _createAuthenticatedClient(dio);
      tokenService = TokenService(client.dio);
      editService = _FakeImageEditService();
      final tempDir = await Directory.systemTemp.createTemp('editor_token_');
      tempRoom = File('${tempDir.path}/room.png')..writeAsBytesSync([1, 2]);
      tempPattern = File('${tempDir.path}/pattern.png')
        ..writeAsBytesSync([3, 4]);
      cubit = ImageEditCubit(
        imageEditService: editService,
        tokenService: tokenService,
        downloadFile: (_) async => tempPattern,
      );
      cubit.initOriginalImage(tempRoom.path);
    });

    tearDown(() async {
      await cubit.close();
      client.dispose();
    });

    test('generateAIImage previews laminate without calling /tokens/use when credits remain', () async {
      var tokenUseCalls = 0;
      var tokenMeCalls = 0;
      dio.httpClientAdapter = _Adapter((request) {
        if (request.path == '/tokens/me') {
          tokenMeCalls++;
          return _json(200, {
            'uid': 'uid-1',
            'totalTokens': 15,
            'usedTokens': 3,
            'remainingTokens': 12,
            'periodMonth': '2026-12',
            'resetsOn': '2027-01-01T00:00:00Z',
          });
        }
        if (request.path == '/tokens/use') tokenUseCalls++;
        return _json(200, {});
      });

      cubit.selectPattern({'coverImage': 'https://example.test/lam.png'});
      cubit.selectArea({'left': 10, 'top': 10, 'right': 50, 'bottom': 50});
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(tokenMeCalls, 1);
      expect(editService.tryOnCalls, 1);
      expect(tokenUseCalls, 0);
      expect(cubit.state.currentGeneratedImage, isNotNull);
    });

    test('generateAIImage blocks laminate preview when monthly limit is exhausted', () async {
      dio.httpClientAdapter = _Adapter((request) {
        expect(request.path, '/tokens/me');
        return _json(200, {
          'uid': 'uid-1',
          'totalTokens': 15,
          'usedTokens': 15,
          'remainingTokens': 0,
          'periodMonth': '2026-12',
          'resetsOn': '2027-01-01T00:00:00Z',
        });
      });

      cubit.selectPattern({'coverImage': 'https://example.test/lam.png'});
      cubit.selectArea({'left': 10, 'top': 10, 'right': 50, 'bottom': 50});
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(editService.tryOnCalls, 0);
      expect(cubit.state.limitReachedResetsOn, DateTime.utc(2027, 1, 1));
      expect(cubit.state.currentGeneratedImage, isNull);
    });

    test('consumeApplyCredit deducts 1 token when Apply is clicked', () async {
      dio.httpClientAdapter = _Adapter((request) {
        expect(request.path, '/tokens/use');
        expect(request.data, {'amount': 1, 'reason': 'apply_save'});
        return _json(200, {
          'uid': 'uid-1',
          'totalTokens': 15,
          'usedTokens': 1,
          'remainingTokens': 14,
          'periodMonth': '2026-12',
          'resetsOn': '2027-01-01T00:00:00Z',
        });
      });

      final updated = await cubit.consumeApplyCredit();

      expect(updated?.remainingTokens, 14);
      expect(cubit.state.tokenBalance?.remainingTokens, 14);
      expect(cubit.state.limitReachedResetsOn, isNull);
    });

    test('consumeApplyCredit returns null and emits limitReachedResetsOn on 403', () async {
      dio.httpClientAdapter = _Adapter((request) {
        if (request.path == '/tokens/use') {
          return _json(403, {'detail': 'Monthly token limit reached'});
        }
        return _json(200, {
          'uid': 'uid-1',
          'totalTokens': 15,
          'usedTokens': 15,
          'remainingTokens': 0,
          'periodMonth': '2026-12',
          'resetsOn': '2027-01-01T00:00:00Z',
        });
      });

      final updated = await cubit.consumeApplyCredit();

      expect(updated, isNull);
      expect(cubit.state.limitReachedResetsOn, DateTime.utc(2027, 1, 1));
      expect(cubit.state.tokenBalance?.remainingTokens, 0);
      expect(cubit.state.errorMessage, isNull);
    });
  });

  group('Token UI widgets', () {
    testWidgets('showCreditUsageDialog shows warning, 100% usage, and reset date when exhausted', (
      tester,
    ) async {
      late BuildContext pageContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              pageContext = context;
              return const Scaffold();
            },
          ),
        ),
      );

      final dialogFuture = showCreditUsageDialog(
        pageContext,
        15,
        total: 15,
        resetsOn: DateTime(2027, 1, 1, 12),
      );
      await tester.pumpAndSettle();

      expect(find.text('Coin Usage'), findsOneWidget);
      expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
      expect(
        find.text('Total: 15 coins | Used: 15 coins | Remaining: 0 coins'),
        findsOneWidget,
      );
      expect(find.text('Resets on Jan 1'), findsOneWidget);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await dialogFuture;
    });

    testWidgets('HomeDrawer shows live remaining / total credits from TokenCubit', (
      tester,
    ) async {
      final tokenCubit = TokenCubit(TokenService(Dio()))
        ..setBalance(
          TokenBalance(
            uid: 'uid-1',
            totalTokens: 15,
            usedTokens: 3,
            remainingTokens: 12,
            periodMonth: '2026-12',
            resetsOn: DateTime.utc(2027, 1, 1),
          ),
        );
      addTearDown(tokenCubit.close);

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(drawer: HomeDrawer()),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        BlocProvider<TokenCubit>.value(
          value: tokenCubit,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold));
      scaffoldState.openDrawer();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Try-On Credits (12 / 15 left)'), findsOneWidget);
    });
  });
}
