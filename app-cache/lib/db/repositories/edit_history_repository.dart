import 'package:century_ai/core/auth/current_user.dart';
import 'package:century_ai/features/camera_pages/data/models/edit_record.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:century_ai/db/db_core.dart';
import 'package:century_ai/db/models/edit_history_data.dart';

/// Repository for managing image edit history in SQLite
class EditHistoryRepository {
  static const String tableName = 'edit_history';

  static const String _createTableScript =
      '''
    CREATE TABLE IF NOT EXISTS $tableName (
      id TEXT PRIMARY KEY,
      furniture_id TEXT NOT NULL,
      session_id TEXT NOT NULL,
      server_edit_id TEXT,
      original_image_path TEXT NOT NULL,
      edited_image_path TEXT NOT NULL,
      edited_at TEXT NOT NULL,
      owner_id TEXT NOT NULL,
      used_laminates TEXT,
      laminate_name TEXT,
      laminate_sku TEXT,
      parent_edit_id TEXT,
      system_area REAL,
      user_area REAL
    )
  ''';

  /// App documents folder, cached at startup for [_resolvePath].
  static String? _docsPath;

  /// Initialize the edit_history table
  static Future<void> initializeTable() async {
    _docsPath = (await getApplicationDocumentsDirectory()).path;
    await DbCore.ensureTable(tableName, _createTableScript, const {
      'server_edit_id': 'TEXT',
      'parent_edit_id': 'TEXT',
      'system_area': 'REAL',
      'user_area': 'REAL',
    });
    final db = await DbCore.database;
    await db.execute(
      'CREATE TABLE IF NOT EXISTS final_save_usage ('
      'owner_id TEXT PRIMARY KEY NOT NULL, used INTEGER NOT NULL)',
    );
  }

  /// Rows store absolute paths, but the iOS app folder (`…/Application/<id>/`)
  /// changes on reinstall and on every `flutter run`, which broke older
  /// edits' images. Re-point anything under Documents/ to the current folder.
  static String _resolvePath(String path) {
    if (path.isEmpty || path.startsWith('http') || _docsPath == null) {
      return path;
    }
    if (File(path).existsSync()) return path;
    const marker = '/Documents/';
    final i = path.indexOf(marker);
    if (i < 0) return path;
    final moved = p.join(_docsPath!, path.substring(i + marker.length));
    return File(moved).existsSync() ? moved : path;
  }

  static EditHistoryData _fromRow(Map<String, Object?> row) {
    final map = Map<String, dynamic>.from(row);
    for (final key in const ['edited_image_path', 'original_image_path']) {
      final value = map[key];
      if (value is String) map[key] = _resolvePath(value);
    }
    return EditHistoryData.fromMap(map);
  }

  static Future<int> _usedCredits(DatabaseExecutor db, String ownerId) async {
    final rows = await db.query(
      'final_save_usage',
      columns: ['used'],
      where: 'owner_id = ?',
      whereArgs: [ownerId],
    );
    return rows.isEmpty ? 0 : rows.single['used'] as int;
  }

  static Future<int> usedCredits(String ownerId) async =>
      _usedCredits(await DbCore.database, ownerId);

  /// A final edit and its local usage counter commit together. Monthly token
  /// limits are enforced by the backend `/tokens/use` API before generation.
  static Future<int> saveEdit(EditHistoryData editData) async {
    final db = await DbCore.database;
    return db.transaction((txn) async {
      final used = await _usedCredits(txn, editData.ownerId);
      await txn.insert(tableName, editData.toMap());
      await txn.insert('final_save_usage', {
        'owner_id': editData.ownerId,
        'used': used + 1,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return used + 1;
    });
  }

  /// Adopt a new server ID and sync server-returned metadata (including cumulative laminates).
  static Future<String> linkServerEdit(
    String localId,
    String serverId, {
    EditRecord? serverRecord,
  }) async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;
    final values = <String, dynamic>{
      'id': serverId,
      'session_id': serverId,
      'server_edit_id': serverId,
    };
    if (serverRecord != null) {
      if (serverRecord.usedLaminatesJson != null &&
          serverRecord.usedLaminatesJson!.isNotEmpty) {
        values['used_laminates'] = serverRecord.usedLaminatesJson;
      }
      if (serverRecord.parentEditId != null &&
          serverRecord.parentEditId!.isNotEmpty) {
        values['parent_edit_id'] = serverRecord.parentEditId;
      }
      if (serverRecord.laminateName != null &&
          serverRecord.laminateName!.isNotEmpty) {
        values['laminate_name'] = serverRecord.laminateName;
      }
      if (serverRecord.laminateSku != null &&
          serverRecord.laminateSku!.isNotEmpty) {
        values['laminate_sku'] = serverRecord.laminateSku;
      }
      if (serverRecord.systemArea != null) {
        values['system_area'] = serverRecord.systemArea;
      }
      if (serverRecord.userArea != null) {
        values['user_area'] = serverRecord.userArea;
      }
    }

    final changed = await db.update(
      tableName,
      values,
      where: 'owner_id = ? AND id = ?',
      whereArgs: [owner, localId],
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    if (changed == 1) {
      await db.update(
        tableName,
        {'parent_edit_id': serverId},
        where: 'owner_id = ? AND parent_edit_id = ?',
        whereArgs: [owner, localId],
      );
      return serverId;
    }
    return localId;
  }

  /// Hydrate/upsert server [EditRecord] rows into local SQLite without incrementing apply credits.
  /// Preserves existing local file paths when they still exist on disk.
  static Future<void> upsertServerEdits(
    List<EditRecord> records, {
    String? ownerId,
  }) async {
    if (records.isEmpty) return;
    final owner = ownerId ?? CurrentUser.ownerId;
    final db = await DbCore.database;

    await db.transaction((txn) async {
      for (final record in records) {
        if (record.id.isEmpty) continue;
        final existingRows = await txn.query(
          tableName,
          where: 'owner_id = ? AND (id = ? OR server_edit_id = ?)',
          whereArgs: [owner, record.id, record.id],
          limit: 1,
        );

        if (existingRows.isEmpty) {
          final data = record.toEditHistoryData(ownerId: owner);
          await txn.insert(
            tableName,
            data.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else {
          final existing = _fromRow(existingRows.first);
          final localOriginalExists =
              !existing.originalImagePath.startsWith('http') &&
              existing.originalImagePath.isNotEmpty &&
              File(existing.originalImagePath).existsSync();
          final localEditedExists =
              !existing.editedImagePath.startsWith('http') &&
              existing.editedImagePath.isNotEmpty &&
              File(existing.editedImagePath).existsSync();

          final data = record.toEditHistoryData(
            ownerId: owner,
            localOriginalPath: localOriginalExists
                ? existing.originalImagePath
                : null,
            localEditedPath: localEditedExists
                ? existing.editedImagePath
                : null,
          );

          final updates = <String, dynamic>{
            'server_edit_id': record.id,
            'session_id': record.id,
            'original_image_path': data.originalImagePath,
            'edited_image_path': data.editedImagePath,
            if (data.parentEditId != null) 'parent_edit_id': data.parentEditId,
            if (data.laminateName != null) 'laminate_name': data.laminateName,
            if (data.laminateSku != null) 'laminate_sku': data.laminateSku,
            if (data.systemArea != null) 'system_area': data.systemArea,
            if (data.userArea != null) 'user_area': data.userArea,
            if (data.usedLaminates != null && data.usedLaminates!.isNotEmpty)
              'used_laminates': data.usedLaminates,
          };

          await txn.update(
            tableName,
            updates,
            where: 'owner_id = ? AND id = ?',
            whereArgs: [owner, existing.id],
          );
        }
      }
    });
  }

  /// Retrieve all edits for a specific furniture ID
  static Future<List<EditHistoryData>> getEditsByFurnitureId(
    String furnitureId,
  ) async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;

    final result = await db.query(
      tableName,
      where: 'owner_id = ? AND furniture_id = ?',
      whereArgs: [owner, furnitureId],
      orderBy: 'edited_at DESC',
    );

    return result.map(_fromRow).toList();
  }

  /// Retrieve a specific edit record by its primary ID
  static Future<EditHistoryData?> getEditById(String id) =>
      _getEditById(id, CurrentUser.ownerId);

  static Future<EditHistoryData?> _getEditById(String id, String owner) async {
    final db = await DbCore.database;

    final result = await db.query(
      tableName,
      where: 'owner_id = ? AND id = ?',
      whereArgs: [owner, id],
    );

    if (result.isEmpty) return null;
    return _fromRow(result.first);
  }

  /// Walk the parent chain starting from [editId] and return ALL laminates
  /// from this edit and every ancestor, deduplicated by laminate 'id'.
  ///
  /// Example chain:  C (parent=B) → B (parent=A) → A (parent=null)
  /// Returns: C's laminates + B's laminates + A's laminates  (deduped)
  static Future<List<Map<String, dynamic>>> getCumulativeLaminates(
    String editId,
  ) async {
    final List<Map<String, dynamic>> allLaminates = [];
    final Set<dynamic> seenIds = {};
    String? currentId = editId;

    final owner = CurrentUser.ownerId;
    final visitedEdits = <String>{};
    while (currentId != null && visitedEdits.add(currentId)) {
      final record = await _getEditById(currentId, owner);
      if (record == null) break;

      // Parse and merge this record's laminates
      if (record.usedLaminates != null && record.usedLaminates!.isNotEmpty) {
        try {
          final decoded = jsonDecode(record.usedLaminates!);
          if (decoded is List) {
            for (final lam in decoded) {
              if (lam is Map) {
                final normalized = EditRecord.normalizeLaminateEntry(
                  Map<String, dynamic>.from(lam),
                );
                final lamKey = normalized['id']?.toString().isNotEmpty == true
                    ? normalized['id'].toString()
                    : (normalized['sku']?.toString().isNotEmpty == true
                          ? normalized['sku'].toString()
                          : normalized['name']?.toString() ??
                              normalized.toString());
                if (seenIds.add(lamKey)) {
                  allLaminates.add(normalized);
                }
              }
            }
          }
        } catch (e) {
          debugPrint('Could not read saved laminate metadata');
        }
      }

      // Walk up to parent
      currentId = record.parentEditId;
    }

    return allLaminates;
  }

  /// Retrieve all edits for a specific session ID
  static Future<List<EditHistoryData>> getEditsBySessionId(
    String sessionId,
  ) async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;

    final result = await db.query(
      tableName,
      where: 'owner_id = ? AND session_id = ?',
      whereArgs: [owner, sessionId],
      orderBy: 'edited_at DESC',
    );

    return result.map(_fromRow).toList();
  }

  /// Delete an edit record by ID
  static Future<void> deleteEdit(String id) async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;

    await db.delete(
      tableName,
      where: 'owner_id = ? AND id = ?',
      whereArgs: [owner, id],
    );
  }

  /// Update the session ID for a specific edited image path
  static Future<void> updateSessionIdByImagePath(
    String imagePath,
    String responseId,
  ) async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;
    await db.update(
      tableName,
      {'session_id': responseId},
      where: 'owner_id = ? AND edited_image_path = ?',
      whereArgs: [owner, imagePath],
    );
  }

  /// Clear all edit history
  static Future<void> clearAllHistory() async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;

    await db.delete(tableName, where: 'owner_id = ?', whereArgs: [owner]);
  }
}
