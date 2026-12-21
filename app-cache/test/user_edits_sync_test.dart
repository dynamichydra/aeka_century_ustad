import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/db/models/edit_history_data.dart';
import 'package:century_ai/features/camera_pages/controllers/history_controller.dart';
import 'package:century_ai/features/camera_pages/data/models/edit_record.dart';
import 'package:century_ai/features/camera_pages/data/services/user_edits_service.dart';
import 'package:century_ai/features/auth/presentation/widgets/user_avatar.dart';
import 'package:century_ai/features/camera_pages/presentation/pages/image_color_picker.dart';
import 'package:century_ai/features/camera_pages/presentation/pages/image_finalize_page.dart';
import 'package:century_ai/features/camera_pages/presentation/widgets/persisted_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _CapturedRequest {
  _CapturedRequest(this.options, this.bodyText);

  final RequestOptions options;
  final String bodyText;
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final FutureOr<ResponseBody> Function(RequestOptions, String bodyText) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (stream != null) {
      await for (final chunk in stream) {
        chunks.addAll(chunk);
      }
    }
    final bodyText = chunks.isEmpty
        ? ''
        : utf8.decode(chunks, allowMalformed: true);
    return respond(options, bodyText);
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

Future<File> _createTempImageFile() async {
  final dir = await Directory.systemTemp.createTemp('user_edits_test_');
  final file = File('${dir.path}/edited.png');
  await file.writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10]);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EditRecord & EditHistoryData serialization', () {
    test('fromJson parses all backend fields and normalizes laminates', () {
      final record = EditRecord.fromJson({
        'id': '11111111-1111-1111-1111-111111111111',
        'originalImageUrl': 'https://cdn.example.com/orig.png',
        'editedImageUrl': 'https://cdn.example.com/edit1.png',
        'ownerId': 'uid-1',
        'furnitureId': '22222222-2222-2222-2222-222222222222',
        'parentEditId': '00000000-0000-0000-0000-000000000001',
        'laminateName': 'Teak Wood',
        'laminateSku': 'TW-101',
        'systemArea': 18,
        'userArea': 20.5,
        'usedLaminates': [
          {
            'id': 'lam-1',
            'name': 'Teak Wood',
            'code': 'TW-101',
            'coverImage': 'https://cdn.example.com/lam1.png',
            'estimatedSheets': 0,
          },
          {
            'id': 'lam-2',
            'name': 'Walnut Matte',
            'sku': 'WM-202',
            'imageUrl': 'https://cdn.example.com/lam2.png',
            'estimatedSheets': 2.0,
          },
        ],
        'createdAt': '2026-12-20T10:15:30Z',
      });

      expect(record.id, '11111111-1111-1111-1111-111111111111');
      expect(record.parentEditId, '00000000-0000-0000-0000-000000000001');
      expect(record.laminateName, 'Teak Wood');
      expect(record.laminateSku, 'TW-101');
      expect(record.systemArea, 18.0);
      expect(record.userArea, 20.5);
      expect(record.createdAt.toUtc(), DateTime.utc(2026, 12, 20, 10, 15, 30));

      final lams = record.usedLaminatesList;
      expect(lams, hasLength(2));
      expect(lams[0]['sku'], 'TW-101');
      expect(lams[0]['estimatedSheets'], 1); // clamped >= 1
      expect(lams[0]['imageUrl'], 'https://cdn.example.com/lam1.png');
      expect(lams[1]['code'], 'WM-202');
      expect(lams[1]['coverImage'], 'https://cdn.example.com/lam2.png');
      expect(lams[1]['estimatedSheets'], 2);

      // Round-trip through SQLite EditHistoryData map preserves serverEditId & metadata
      final dbRow = record.toEditHistoryData(ownerId: 'uid-1');
      expect(dbRow.serverEditId, '11111111-1111-1111-1111-111111111111');
      final restored = EditHistoryData.fromMap(dbRow.toMap());
      expect(restored.serverEditId, record.id);
      expect(restored.parentEditId, record.parentEditId);
      expect(restored.laminateName, 'Teak Wood');
      expect(restored.laminateSku, 'TW-101');
      expect(restored.systemArea, 18.0);
      expect(restored.userArea, 20.5);
      expect(restored.usedLaminates, isNotNull);
    });

    test('fromJson handles missing optional fields cleanly', () {
      final record = EditRecord.fromJson({
        'id': 'edit-1',
        'originalImageUrl': '',
        'editedImageUrl': '',
        'ownerId': 'uid-1',
        'furnitureId': 'furn-1',
        'parentEditId': '',
        'laminateName': '',
        'laminateSku': null,
        'usedLaminates': null,
        'systemArea': null,
        'userArea': null,
      });

      expect(record.parentEditId, isNull);
      expect(record.laminateName, isNull);
      expect(record.laminateSku, isNull);
      expect(record.usedLaminatesList, isEmpty);
      expect(record.systemArea, isNull);
      expect(record.userArea, isNull);
    });
  });

  group('UserEditsService payload & endpoints', () {
    test('buildEditMetadataFields omits null/empty optional values', () {
      final fields = UserEditsService.buildEditMetadataFields(
        furnitureId: 'furn-123',
        parentEditId: '   ',
        laminateName: '',
        laminateSku: null,
        systemArea: -1,
        userArea: null,
        usedLaminates: const [],
      );

      expect(fields, {'id': 'furn-123'});
      expect(fields.containsKey('parentEditId'), isFalse);
      expect(fields.containsKey('laminateName'), isFalse);
      expect(fields.containsKey('laminateSku'), isFalse);
      expect(fields.containsKey('systemArea'), isFalse);
      expect(fields.containsKey('userArea'), isFalse);
      expect(fields.containsKey('usedLaminates'), isFalse);
    });

    test(
      'postEdit sends multipart metadata and supports sequential parentEditId chaining',
      () async {
        final imageFile = await _createTempImageFile();
        final captured = <_CapturedRequest>[];
        var callCount = 0;

        final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
        dio.httpClientAdapter = _Adapter((options, bodyText) {
          captured.add(_CapturedRequest(options, bodyText));
          callCount++;
          if (callCount == 1) {
            return _json(201, {
              'id': 'server-edit-1',
              'originalImageUrl': 'https://cdn.example.com/orig.png',
              'editedImageUrl': 'https://cdn.example.com/edit1.png',
              'ownerId': 'uid-1',
              'furnitureId': 'furn-1',
              'parentEditId': null,
              'laminateName': 'Teak',
              'laminateSku': 'TK-01',
              'systemArea': 12.5,
              'userArea': 15.0,
              'usedLaminates': [
                {
                  'id': 'lam-1',
                  'name': 'Teak',
                  'sku': 'TK-01',
                  'coverImage': 'https://cdn.example.com/lam1.png',
                  'estimatedSheets': 2,
                },
              ],
              'createdAt': '2026-12-20T10:00:00Z',
            });
          }
          return _json(201, {
            'id': 'server-edit-2',
            'originalImageUrl': 'https://cdn.example.com/edit1.png',
            'editedImageUrl': 'https://cdn.example.com/edit2.png',
            'ownerId': 'uid-1',
            'furnitureId': 'furn-1',
            'parentEditId': 'server-edit-1',
            'laminateName': 'Walnut',
            'laminateSku': 'WN-02',
            'systemArea': 8.0,
            'userArea': 8.0,
            'usedLaminates': [
              {
                'id': 'lam-2',
                'name': 'Walnut',
                'sku': 'WN-02',
                'coverImage': 'https://cdn.example.com/lam2.png',
                'estimatedSheets': 1,
              },
              {
                'id': 'lam-1',
                'name': 'Teak',
                'sku': 'TK-01',
                'coverImage': 'https://cdn.example.com/lam1.png',
                'estimatedSheets': 2,
              },
            ],
            'createdAt': '2026-12-20T10:05:00Z',
          });
        });

        final service = UserEditsService(
          dio: dio,
          preprocessImage: (file) async => file,
        );

        // Apply 1 (root edit -> no parentEditId)
        final first = await service.postEdit(
          editedFile: imageFile,
          furnitureId: 'furn-1',
          usedLaminates: const [
            {
              'id': 'lam-1',
              'name': 'Teak',
              'sku': 'TK-01',
              'coverImage': 'https://cdn.example.com/lam1.png',
              'estimatedSheets': 2,
            },
          ],
          laminateName: 'Teak',
          laminateSku: 'TK-01',
          systemArea: 12.5,
          userArea: 15.0,
        );

        expect(first, isNotNull);
        expect(first!.id, 'server-edit-1');
        expect(captured[0].bodyText, contains('name="id"'));
        expect(captured[0].bodyText, contains('furn-1'));
        expect(captured[0].bodyText, contains('name="usedLaminates"'));
        expect(captured[0].bodyText, contains('name="laminateName"'));
        expect(captured[0].bodyText, contains('name="laminateSku"'));
        expect(captured[0].bodyText, contains('name="systemArea"'));
        expect(captured[0].bodyText, contains('12.5'));
        expect(captured[0].bodyText, contains('name="userArea"'));
        expect(captured[0].bodyText, contains('15.0'));
        expect(captured[0].bodyText.contains('name="parentEditId"'), isFalse);

        // Apply 2 (chained using server ID from first response)
        final second = await service.postEdit(
          editedFile: imageFile,
          furnitureId: 'furn-1',
          parentEditId: first.id,
          usedLaminates: const [
            {
              'id': 'lam-2',
              'name': 'Walnut',
              'sku': 'WN-02',
              'coverImage': 'https://cdn.example.com/lam2.png',
              'estimatedSheets': 1,
            },
          ],
          laminateName: 'Walnut',
          laminateSku: 'WN-02',
          systemArea: 8.0,
          userArea: 8.0,
        );

        expect(second, isNotNull);
        expect(second!.id, 'server-edit-2');
        expect(second.parentEditId, 'server-edit-1');
        expect(second.usedLaminatesList, hasLength(2));
        expect(captured[1].bodyText, contains('name="parentEditId"'));
        expect(captured[1].bodyText, contains('server-edit-1'));
      },
    );

    test(
      'postEdit retries once without parentEditId when backend returns 404/422 for parent',
      () async {
        final imageFile = await _createTempImageFile();
        final captured = <_CapturedRequest>[];
        var attempt = 0;

        final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
        dio.httpClientAdapter = _Adapter((options, bodyText) {
          captured.add(_CapturedRequest(options, bodyText));
          attempt++;
          if (attempt == 1) {
            return _json(404, {'detail': 'parentEditId not found'});
          }
          return _json(201, {
            'id': 'server-edit-recovered',
            'originalImageUrl': 'https://cdn.example.com/orig.png',
            'editedImageUrl': 'https://cdn.example.com/edit.png',
            'ownerId': 'uid-1',
            'furnitureId': 'furn-1',
            'createdAt': '2026-12-20T10:10:00Z',
          });
        });

        final service = UserEditsService(
          dio: dio,
          preprocessImage: (file) async => file,
        );

        final result = await service.postEdit(
          editedFile: imageFile,
          furnitureId: 'furn-1',
          parentEditId: 'stale-parent-id',
        );

        expect(result?.id, 'server-edit-recovered');
        expect(captured, hasLength(2));
        expect(captured[0].bodyText, contains('stale-parent-id'));
        expect(captured[1].bodyText.contains('name="parentEditId"'), isFalse);
      },
    );

    test('getEdits preserves newest-first ordering and query params', () async {
      RequestOptions? capturedOptions;
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
      dio.httpClientAdapter = _Adapter((options, _) {
        capturedOptions = options;
        return _json(200, [
          {
            'id': 'edit-new',
            'originalImageUrl': 'https://cdn.example.com/orig.png',
            'editedImageUrl': 'https://cdn.example.com/new.png',
            'ownerId': 'uid-1',
            'furnitureId': 'furn-1',
            'createdAt': '2026-12-20T12:00:00Z',
            'usedLaminates': [
              {'id': 'lam-2', 'name': 'B', 'sku': 'B-2', 'estimatedSheets': 2},
            ],
          },
          {
            'id': 'edit-old',
            'originalImageUrl': 'https://cdn.example.com/orig.png',
            'editedImageUrl': 'https://cdn.example.com/old.png',
            'ownerId': 'uid-1',
            'furnitureId': 'furn-1',
            'createdAt': '2026-12-20T11:00:00Z',
            'usedLaminates': [
              {'id': 'lam-1', 'name': 'A', 'sku': 'A-1', 'estimatedSheets': 1},
            ],
          },
        ]);
      });

      final service = UserEditsService(dio: dio);
      final edits = await service.getEdits(furnitureId: 'furn-1');

      expect(capturedOptions?.path, '/me/edits');
      expect(capturedOptions?.queryParameters['furnitureId'], 'furn-1');
      expect(capturedOptions?.queryParameters['limit'], 20);
      expect(capturedOptions?.queryParameters['offset'], 0);
      expect(edits.map((e) => e.id).toList(), ['edit-new', 'edit-old']);
    });

    test('deleteEdit calls DELETE /me/edits/{editId}', () async {
      RequestOptions? capturedOptions;
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
      dio.httpClientAdapter = _Adapter((options, _) {
        capturedOptions = options;
        return _json(200, {'deleted': 'server-edit-9'});
      });

      final service = UserEditsService(dio: dio);
      final ok = await service.deleteEdit('server-edit-9');

      expect(ok, isTrue);
      expect(capturedOptions?.method, 'DELETE');
      expect(capturedOptions?.path, '/me/edits/server-edit-9');
    });

    test(
      '401 on POST /me/edits refreshes accessToken and retries multipart upload',
      () async {
        final imageFile = await _createTempImageFile();
        final authHeaders = <String?>[];
        var postCalls = 0;

        final dio = Dio(BaseOptions(baseUrl: 'https://example.test'));
        dio.httpClientAdapter = _Adapter((options, _) {
          authHeaders.add(options.headers['Authorization']?.toString());
          postCalls++;
          if (postCalls == 1) {
            return _json(401, {'detail': 'Access token has expired'});
          }
          return _json(201, {
            'id': 'server-edit-after-refresh',
            'originalImageUrl': 'https://cdn.example.com/orig.png',
            'editedImageUrl': 'https://cdn.example.com/edit.png',
            'ownerId': 'uid-1',
            'furnitureId': 'furn-1',
            'createdAt': '2026-12-20T12:00:00Z',
          });
        });

        final authDio = Dio(BaseOptions(baseUrl: 'https://example.test'));
        authDio.httpClientAdapter = _Adapter((options, _) {
          if (options.path == '/auth/login') {
            return _json(200, {
              'accessToken': 'access-old',
              'refreshToken': 'refresh-1',
              'expiresIn': 3600,
              'user': {'id': 'uid-1', 'isProfileComplete': true},
            });
          }
          if (options.path == '/auth/refresh') {
            return _json(200, {
              'accessToken': 'access-new',
              'refreshToken': 'refresh-2',
              'expiresIn': 3600,
            });
          }
          return _json(401, {'detail': 'Invalid'});
        });

        FlutterSecureStorage.setMockInitialValues({});
        final client = ApiClient(
          dio: dio,
          auth: authDio,
          storage: const FlutterSecureStorage(),
          signOut: () async {},
        );
        await client.login('firebase-id-token', 'test');

        final service = UserEditsService(
          dio: client.dio,
          preprocessImage: (file) async => file,
        );
        final record = await service.postEdit(
          editedFile: imageFile,
          furnitureId: 'furn-1',
        );

        expect(record?.id, 'server-edit-after-refresh');
        expect(authHeaders, ['Bearer access-old', 'Bearer access-new']);
      },
    );
  });

  group('Post-reinstall hydration & ImageFinalizePage', () {
    test(
      'empty local DB hydrates cumulative server edits and preserves newest-first order',
      () {
        final serverRecords = [
          EditRecord.fromJson({
            'id': 'srv-2',
            'originalImageUrl': 'https://cdn.example.com/srv1.png',
            'editedImageUrl': 'https://cdn.example.com/srv2.png',
            'ownerId': 'uid-1',
            'furnitureId': 'furn-1',
            'parentEditId': 'srv-1',
            'laminateName': 'Walnut Matte',
            'laminateSku': 'WM-202',
            'systemArea': 10.0,
            'userArea': 12.0,
            'usedLaminates': [
              {
                'id': 'lam-2',
                'name': 'Walnut Matte',
                'sku': 'WM-202',
                'coverImage': 'https://cdn.example.com/lam2.png',
                'estimatedSheets': 2,
              },
              {
                'id': 'lam-1',
                'name': 'Teak Wood',
                'sku': 'TW-101',
                'coverImage': 'https://cdn.example.com/lam1.png',
                'estimatedSheets': 3,
              },
            ],
            'createdAt': '2026-12-20T12:00:00Z',
          }),
          EditRecord.fromJson({
            'id': 'srv-1',
            'originalImageUrl': 'https://cdn.example.com/orig.png',
            'editedImageUrl': 'https://cdn.example.com/srv1.png',
            'ownerId': 'uid-1',
            'furnitureId': 'furn-1',
            'laminateName': 'Teak Wood',
            'laminateSku': 'TW-101',
            'usedLaminates': [
              {
                'id': 'lam-1',
                'name': 'Teak Wood',
                'sku': 'TW-101',
                'coverImage': 'https://cdn.example.com/lam1.png',
                'estimatedSheets': 3,
              },
            ],
            'createdAt': '2026-12-20T11:00:00Z',
          }),
        ];

        // Simulating hydrated SQLite rows converted back after reinstall
        final hydratedRows = serverRecords
            .map((r) => r.toEditHistoryData(ownerId: 'uid-1'))
            .toList();
        final hydratedLocal = hydratedRows
            .map(
              (e) => EditRecord(
                id: e.serverEditId ?? e.id,
                originalImageUrl: e.originalImagePath,
                editedImageUrl: e.editedImagePath,
                ownerId: e.ownerId,
                furnitureId: e.furnitureId,
                createdAt: e.editedAt,
                parentEditId: e.parentEditId,
                laminateName: e.laminateName,
                laminateSku: e.laminateSku,
                usedLaminatesJson: e.usedLaminates,
                systemArea: e.systemArea,
                userArea: e.userArea,
              ),
            )
            .toList();

        final merged = HistoryController.mergeAndDeduplicate(
          networkEdits: serverRecords,
          localEdits: hydratedLocal,
        );

        expect(merged.map((e) => e.id).toList(), ['srv-2', 'srv-1']);
        expect(merged.first.usedLaminatesList, hasLength(2));
        expect(merged.first.laminateSku, 'WM-202');
      },
    );

    testWidgets(
      'ImageFinalizePage renders cumulative server-hydrated laminates',
      (tester) async {
        final serverRecord = EditRecord.fromJson({
          'id': 'srv-2',
          'originalImageUrl': 'https://cdn.example.com/orig.png',
          'editedImageUrl': 'assets/logos/small_logo.png',
          'ownerId': 'uid-1',
          'furnitureId': 'furn-1',
          'usedLaminates': [
            {
              'id': 'lam-1',
              'name': 'Royal Teak',
              'sku': 'RT-101',
              'estimatedSheets': 3,
            },
            {
              'id': 'lam-2',
              'name': 'Nordic Oak',
              'code': 'NO-202',
              'estimatedSheets': 2,
            },
          ],
          'createdAt': '2026-12-20T12:00:00Z',
        });

        await tester.pumpWidget(
          MaterialApp(
            home: ImageFinalizePage(
              editedImage: 'assets/logos/small_logo.png',
              usedLaminates: serverRecord.usedLaminatesList,
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Royal Teak'), findsOneWidget);
        expect(find.text('RT-101'), findsOneWidget);
        expect(find.text('Est. sheets: 3'), findsOneWidget);
        expect(find.text('Nordic Oak'), findsOneWidget);
        expect(find.text('NO-202'), findsOneWidget);
        expect(find.text('Est. sheets: 2'), findsOneWidget);
      },
    );

    testWidgets(
      'ImageFinalizePage reserves image height with loader for remote persisted edits',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: ImageFinalizePage(
              editedImage: 'https://cdn.example.com/persisted-edit.png',
              usedLaminates: [
                {
                  'id': 'lam-1',
                  'name': 'Royal Teak',
                  'sku': 'RT-101',
                  'estimatedSheets': 2,
                },
              ],
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(PersistedNetworkImage), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        final imageRect = tester.getRect(find.byType(PersistedNetworkImage));
        final labelsTop = tester.getTopLeft(find.text('Laminates used')).dy;
        expect(imageRect.height, greaterThanOrEqualTo(240.0));
        expect(labelsTop, greaterThan(imageRect.bottom - 1));
      },
    );

    testWidgets(
      'UserAvatar degrades cleanly to EmptyUserAvatar when no local or Firebase photo exists',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: UserAvatar(size: 40))),
        );
        await tester.pump();

        expect(find.byType(EmptyUserAvatar), findsOneWidget);
      },
    );

    testWidgets(
      'ImageColorPickerPage loads image cleanly even when FileImage is already cached',
      (tester) async {
        final realImg = File('assets/DECO/SENZURA/Living room.jpg');
        await tester.runAsync(() async {
          final bytes = await realImg.readAsBytes();
          final tmp = await Directory.systemTemp.createTemp('color_pick_test_');
          final cachedFile = File('${tmp.path}/room.jpg');
          await cachedFile.writeAsBytes(bytes, flush: true);

          await tester.pumpWidget(
            MaterialApp(home: ImageColorPickerPage(imageFile: cachedFile)),
          );
          await tester.pump();
          await Future.delayed(const Duration(milliseconds: 200));
          await tester.pump();

          expect(find.byType(Image), findsAtLeastNWidgets(1));
          expect(find.byIcon(Icons.gps_fixed), findsAtLeastNWidgets(1));
          expect(find.text('Could not load image'), findsNothing);
        });
      },
    );

    testWidgets(
      'ImageColorPickerPage shows error UI instead of infinite spinner when local file is missing',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: ImageColorPickerPage(
              imageFile: File('/nonexistent/path/missing_room.jpg'),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('Could not load image'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
      },
    );
  });
}
