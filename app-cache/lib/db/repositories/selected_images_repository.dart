import 'package:century_ai/core/auth/current_user.dart';
import 'package:century_ai/db/db_core.dart';
import 'package:century_ai/db/models/selected_image_data.dart';
import 'package:sqflite/sqflite.dart';

class SelectedImagesRepository {
  // The previous selected_images table has no trustworthy owner metadata.
  // Leave its rows intact and keep them outside the account-scoped cache.
  static const _table = 'account_selected_images';
  static const _byProduct = 'owner_id = ? AND product_id = ?';

  static Future<void> initializeTable() async {
    await DbCore.ensureTable(_table, '''
      CREATE TABLE IF NOT EXISTS $_table (
        owner_id TEXT NOT NULL,
        product_id TEXT NOT NULL,
        image_data BLOB NOT NULL,
        image_path TEXT NOT NULL,
        category TEXT,
        subcategory TEXT,
        selected_at TEXT NOT NULL,
        application_type TEXT,
        original_image_url TEXT,
        PRIMARY KEY (owner_id, product_id)
      )
      ''', const {});
  }

  static Future<void> saveImage(
    SelectedImageData imageData, {
    String? ownerId,
  }) async {
    final owner = ownerId ?? CurrentUser.ownerId;
    final db = await DbCore.database;
    await db.insert(_table, {
      ...imageData.toMap(),
      'owner_id': owner,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  static Future<SelectedImageData?> getImage(
    String productId, {
    String? ownerId,
  }) async {
    final owner = ownerId ?? CurrentUser.ownerId;
    final db = await DbCore.database;
    final rows = await db.query(
      _table,
      where: _byProduct,
      whereArgs: [owner, productId],
      limit: 1,
    );
    return rows.isEmpty ? null : SelectedImageData.fromMap(rows.single);
  }

  static Future<void> updateImageUrls(
    String productId, {
    required String ownerId,
    required String imagePath,
    required String? originalImageUrl,
  }) async {
    final db = await DbCore.database;
    await db.update(
      _table,
      {'image_path': imagePath, 'original_image_url': originalImageUrl},
      where: _byProduct,
      whereArgs: [ownerId, productId],
    );
  }

  static Future<void> deleteImage(String productId) async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;
    await db.delete(_table, where: _byProduct, whereArgs: [owner, productId]);
  }

  static Future<List<SelectedImageData>> getAllImages() async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;
    final rows = await db.query(
      _table,
      where: 'owner_id = ?',
      whereArgs: [owner],
      orderBy: 'selected_at DESC',
    );
    return rows.map(SelectedImageData.fromMap).toList();
  }

  static Future<void> clearAllImages() async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;
    await db.delete(_table, where: 'owner_id = ?', whereArgs: [owner]);
  }

  static Future<int> getImageCount() async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) FROM $_table WHERE owner_id = ?',
      [owner],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  static Future<bool> imageExists(String productId) async {
    final owner = CurrentUser.ownerId;
    final db = await DbCore.database;
    final rows = await db.query(
      _table,
      columns: ['product_id'],
      where: _byProduct,
      whereArgs: [owner, productId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }
}
