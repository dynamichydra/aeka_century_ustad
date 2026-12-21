import 'dart:convert';
import 'dart:io';

import 'package:century_ai/core/network/api_client.dart';
import 'package:dio/dio.dart';

import '../../../../core/services/image_preprocessor.dart';
import '../models/edit_record.dart';

class UserEditsException implements Exception {
  final int? statusCode;
  final String? code;
  final String message;

  const UserEditsException({
    this.statusCode,
    this.code,
    required this.message,
  });

  @override
  String toString() => message;
}

class UserEditsService {
  UserEditsService({
    Dio? dio,
    Future<File> Function(File file)? preprocessImage,
  })  : _dio = dio ?? ApiClient.shared.dio,
        _preprocessImage =
            preprocessImage ?? ImagePreprocessor.preprocessImage;

  final Dio _dio;
  final Future<File> Function(File file) _preprocessImage;

  static const int maxUsedLaminatesCount = 100;
  static const int maxUsedLaminatesBytes = 64 * 1024;

  /// Fetch the signed-in user's edits (newest-first), optionally filtered by [furnitureId].
  Future<List<EditRecord>> getEdits({
    String? furnitureId,
    int limit = 20,
    int offset = 0,
  }) async {
    try {
      final queryParams = <String, dynamic>{
        'limit': limit,
        'offset': offset,
      };
      final trimmedFurnitureId = furnitureId?.trim();
      if (trimmedFurnitureId != null && trimmedFurnitureId.isNotEmpty) {
        queryParams['furnitureId'] = trimmedFurnitureId;
      }
      final response = await _dio.get(
        '/me/edits',
        queryParameters: queryParams,
      );
      if (response.statusCode == 200 && response.data is List) {
        final List<dynamic> data = response.data as List<dynamic>;
        return data
            .whereType<Map>()
            .map((e) => EditRecord.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      return [];
    } on DioException catch (e) {
      throw _mapDioException(e, fallback: 'Failed to load edit history.');
    }
  }

  /// Build normalized multipart fields (omitting null or empty optional values).
  static Map<String, dynamic> buildEditMetadataFields({
    required String furnitureId,
    List<Map<String, dynamic>>? usedLaminates,
    String? parentEditId,
    String? laminateName,
    String? laminateSku,
    double? systemArea,
    double? userArea,
  }) {
    final fields = <String, dynamic>{
      'id': furnitureId.trim(),
    };

    final trimmedParent = parentEditId?.trim();
    if (trimmedParent != null && trimmedParent.isNotEmpty) {
      fields['parentEditId'] = trimmedParent;
    }

    final trimmedName = laminateName?.trim();
    if (trimmedName != null && trimmedName.isNotEmpty) {
      fields['laminateName'] = trimmedName;
    }

    final trimmedSku = laminateSku?.trim();
    if (trimmedSku != null && trimmedSku.isNotEmpty) {
      fields['laminateSku'] = trimmedSku;
    }

    if (systemArea != null && !systemArea.isNaN && systemArea >= 0) {
      fields['systemArea'] = systemArea.toString();
    }

    if (userArea != null && !userArea.isNaN && userArea >= 0) {
      fields['userArea'] = userArea.toString();
    }

    final encodedLaminates = encodeUsedLaminates(usedLaminates);
    if (encodedLaminates != null) {
      fields['usedLaminates'] = encodedLaminates;
    }

    return fields;
  }

  /// Normalizes and encodes [usedLaminates] into JSON within backend limits (100 objects / 64 KB).
  static String? encodeUsedLaminates(List<Map<String, dynamic>>? usedLaminates) {
    if (usedLaminates == null || usedLaminates.isEmpty) return null;
    final normalized = usedLaminates
        .take(maxUsedLaminatesCount)
        .map(EditRecord.normalizeLaminateEntry)
        .toList();

    while (normalized.isNotEmpty) {
      final encoded = jsonEncode(normalized);
      if (utf8.encode(encoded).length <= maxUsedLaminatesBytes) {
        return encoded;
      }
      normalized.removeLast();
    }
    return null;
  }

  /// Upload a new edited image and cumulative laminate/area metadata.
  Future<EditRecord?> postEdit({
    required File editedFile,
    required String furnitureId,
    List<Map<String, dynamic>>? usedLaminates,
    String? parentEditId,
    String? laminateName,
    String? laminateSku,
    double? systemArea,
    double? userArea,
  }) async {
    final processedFile = await _preprocessImage(editedFile);

    Future<Response<dynamic>> send({String? overrideParentId}) async {
      final fields = buildEditMetadataFields(
        furnitureId: furnitureId,
        usedLaminates: usedLaminates,
        parentEditId: overrideParentId,
        laminateName: laminateName,
        laminateSku: laminateSku,
        systemArea: systemArea,
        userArea: userArea,
      );
      fields['edited_file'] = await MultipartFile.fromFile(
        processedFile.path,
        filename: processedFile.path.split('/').last,
      );
      return _dio.post('/me/edits', data: FormData.fromMap(fields));
    }

    try {
      final response = await send(overrideParentId: parentEditId);
      if ((response.statusCode == 201 || response.statusCode == 200) &&
          response.data is Map) {
        return EditRecord.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
      }
      return null;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final hasParent = parentEditId != null && parentEditId.trim().isNotEmpty;
      // If parentEditId does not exist on server or belongs to another furniture item,
      // retry once without parentEditId so the user's edit still persists cleanly.
      if (hasParent && (status == 404 || status == 422)) {
        try {
          final retryRes = await send(overrideParentId: null);
          if ((retryRes.statusCode == 201 || retryRes.statusCode == 200) &&
              retryRes.data is Map) {
            return EditRecord.fromJson(
              Map<String, dynamic>.from(retryRes.data as Map),
            );
          }
          return null;
        } on DioException catch (retryErr) {
          throw _mapDioException(
            retryErr,
            fallback: 'Failed to save edit to server.',
          );
        }
      }
      throw _mapDioException(e, fallback: 'Failed to save edit to server.');
    }
  }

  /// Delete a single server edit record by its [editId].
  Future<bool> deleteEdit(String editId) async {
    final trimmedId = editId.trim();
    if (trimmedId.isEmpty) return false;
    try {
      final response = await _dio.delete('/me/edits/$trimmedId');
      return response.statusCode == 200 || response.statusCode == 204;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        return false;
      }
      throw _mapDioException(e, fallback: 'Failed to delete edit from server.');
    }
  }

  UserEditsException _mapDioException(
    DioException e, {
    required String fallback,
  }) {
    final status = e.response?.statusCode;
    final data = e.response?.data;
    String? code;
    String message = fallback;

    if (data is Map) {
      code = data['code']?.toString();
      final detail = data['detail'];
      if (detail is String && detail.isNotEmpty) {
        message = detail;
      } else if (detail is List && detail.isNotEmpty) {
        final first = detail.first;
        if (first is Map && first['msg'] != null) {
          message = first['msg'].toString();
        }
      } else if (data['message'] != null) {
        message = data['message'].toString();
      }
    } else if (e.message != null && e.message!.isNotEmpty) {
      message = e.message!;
    }

    if (status == 401 && message == fallback) {
      message = 'Session expired. Please log in again.';
    }

    return UserEditsException(
      statusCode: status,
      code: code,
      message: message,
    );
  }
}
