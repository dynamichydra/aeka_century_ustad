class EditHistoryData {
  final String id;
  final String furnitureId;
  final String sessionId;
  final String? serverEditId;
  final String originalImagePath;
  final String editedImagePath;
  final DateTime editedAt;
  final String ownerId;
  final String? usedLaminates; // JSON string of used laminates
  final String? laminateName;
  final String? laminateSku;
  /// ID of the edit_history row this edit was built on top of.
  /// Null for first-generation edits (directly from the original image).
  final String? parentEditId;
  final double? systemArea;
  final double? userArea;

  EditHistoryData({
    required this.id,
    required this.furnitureId,
    required this.sessionId,
    this.serverEditId,
    required this.originalImagePath,
    required this.editedImagePath,
    required this.editedAt,
    required this.ownerId,
    this.usedLaminates,
    this.laminateName,
    this.laminateSku,
    this.parentEditId,
    this.systemArea,
    this.userArea,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'furniture_id': furnitureId,
      'session_id': sessionId,
      'server_edit_id': serverEditId,
      'original_image_path': originalImagePath,
      'edited_image_path': editedImagePath,
      'edited_at': editedAt.toIso8601String(),
      'owner_id': ownerId,
      'used_laminates': usedLaminates,
      'laminate_name': laminateName,
      'laminate_sku': laminateSku,
      'parent_edit_id': parentEditId,
      'system_area': systemArea,
      'user_area': userArea,
    };
  }

  factory EditHistoryData.fromMap(Map<String, dynamic> map) {
    return EditHistoryData(
      id: map['id'],
      furnitureId: map['furniture_id'],
      sessionId: map['session_id'] ?? '',
      serverEditId: map['server_edit_id'],
      originalImagePath: map['original_image_path'],
      editedImagePath: map['edited_image_path'],
      editedAt: DateTime.parse(map['edited_at']),
      ownerId: map['owner_id'],
      usedLaminates: map['used_laminates'],
      laminateName: map['laminate_name'],
      laminateSku: map['laminate_sku'],
      parentEditId: map['parent_edit_id'],
      systemArea: map['system_area'] != null ? (map['system_area'] as num).toDouble() : null,
      userArea: map['user_area'] != null ? (map['user_area'] as num).toDouble() : null,
    );
  }
}
