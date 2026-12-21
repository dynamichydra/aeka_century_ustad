import 'dart:convert';

import 'package:century_ai/db/models/edit_history_data.dart';

class EditRecord {
  final String id;
  final String originalImageUrl;
  final String editedImageUrl;
  final String ownerId;
  final String furnitureId;
  final DateTime createdAt;
  final String? parentEditId;
  final String? laminateName;
  final String? laminateSku;
  final String? usedLaminatesJson; // JSON string of used laminates
  final double? systemArea;
  final double? userArea;

  EditRecord({
    required this.id,
    required this.originalImageUrl,
    required this.editedImageUrl,
    required this.ownerId,
    required this.furnitureId,
    required this.createdAt,
    this.parentEditId,
    this.laminateName,
    this.laminateSku,
    this.usedLaminatesJson,
    this.systemArea,
    this.userArea,
  });

  List<Map<String, dynamic>> get usedLaminatesList {
    if (usedLaminatesJson == null || usedLaminatesJson!.isEmpty) return [];
    try {
      final decoded = jsonDecode(usedLaminatesJson!);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => normalizeLaminateEntry(Map<String, dynamic>.from(e)))
            .toList();
      } else if (decoded is Map) {
        return [normalizeLaminateEntry(Map<String, dynamic>.from(decoded))];
      }
    } catch (e) {
      // fallback
    }
    return [];
  }

  /// Ensures a single laminate map includes standard fields expected by the backend & finalize UI.
  static Map<String, dynamic> normalizeLaminateEntry(Map<String, dynamic> raw) {
    final normalized = Map<String, dynamic>.from(raw);
    final rawSheets = normalized['estimatedSheets'];
    final int sheets = rawSheets is num
        ? rawSheets.toInt()
        : (int.tryParse(rawSheets?.toString() ?? '') ?? 1);
    normalized['estimatedSheets'] = sheets >= 1 ? sheets : 1;

    final image = normalized['coverImage']?.toString() ??
        normalized['imageUrl']?.toString() ??
        normalized['image']?.toString() ??
        normalized['cover_image']?.toString() ??
        '';
    if (image.isNotEmpty) {
      normalized['coverImage'] ??= image;
      normalized['imageUrl'] ??= image;
      normalized['image'] ??= image;
    }

    final sku = normalized['sku']?.toString() ??
        normalized['code']?.toString() ??
        normalized['id']?.toString() ??
        '';
    if (sku.isNotEmpty) {
      normalized['sku'] ??= sku;
      normalized['code'] ??= sku;
    }
    return normalized;
  }

  /// Converts this server [EditRecord] into a local SQLite [EditHistoryData] row.
  EditHistoryData toEditHistoryData({
    required String ownerId,
    String? localOriginalPath,
    String? localEditedPath,
  }) {
    final encodedLaminates = usedLaminatesList.isNotEmpty
        ? jsonEncode(usedLaminatesList)
        : usedLaminatesJson;
    return EditHistoryData(
      id: id,
      furnitureId: furnitureId,
      sessionId: id,
      serverEditId: id,
      originalImagePath: (localOriginalPath != null && localOriginalPath.isNotEmpty)
          ? localOriginalPath
          : originalImageUrl,
      editedImagePath: (localEditedPath != null && localEditedPath.isNotEmpty)
          ? localEditedPath
          : editedImageUrl,
      editedAt: createdAt,
      ownerId: ownerId,
      usedLaminates: encodedLaminates,
      laminateName: laminateName,
      laminateSku: laminateSku,
      parentEditId: parentEditId,
      systemArea: systemArea,
      userArea: userArea,
    );
  }

  factory EditRecord.fromJson(Map<String, dynamic> json) {
    final rawUsedLaminates = json['usedLaminates'];
    String? encodedLaminates;
    if (rawUsedLaminates is String && rawUsedLaminates.isNotEmpty) {
      encodedLaminates = rawUsedLaminates;
    } else if (rawUsedLaminates != null) {
      encodedLaminates = jsonEncode(rawUsedLaminates);
    }

    return EditRecord(
      id: json['id']?.toString() ?? '',
      originalImageUrl: json['originalImageUrl']?.toString() ?? '',
      editedImageUrl: json['editedImageUrl']?.toString() ?? '',
      ownerId: json['ownerId']?.toString() ?? '',
      furnitureId: json['furnitureId']?.toString() ?? '',
      createdAt: json['createdAt'] != null
          ? DateTime.parse(json['createdAt'].toString())
          : DateTime.now(),
      parentEditId: (json['parentEditId']?.toString().isNotEmpty ?? false)
          ? json['parentEditId'].toString()
          : null,
      laminateName: (json['laminateName']?.toString().isNotEmpty ?? false)
          ? json['laminateName'].toString()
          : null,
      laminateSku: (json['laminateSku']?.toString().isNotEmpty ?? false)
          ? json['laminateSku'].toString()
          : null,
      usedLaminatesJson: encodedLaminates,
      systemArea: (json['systemArea'] as num?)?.toDouble(),
      userArea: (json['userArea'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'originalImageUrl': originalImageUrl,
      'editedImageUrl': editedImageUrl,
      'ownerId': ownerId,
      'furnitureId': furnitureId,
      'createdAt': createdAt.toIso8601String(),
      if (parentEditId != null) 'parentEditId': parentEditId,
      if (laminateName != null) 'laminateName': laminateName,
      if (laminateSku != null) 'laminateSku': laminateSku,
      if (usedLaminatesList.isNotEmpty) 'usedLaminates': usedLaminatesList,
      if (systemArea != null) 'systemArea': systemArea,
      if (userArea != null) 'userArea': userArea,
    };
  }
}
