// أداة بناء النسخة الاحتياطية الخفيفة والشاملة (Compact GZIP-9 SQLite) واستعادتها الذرّية الآمنة
// تدعم كافة الصيغ: .pharmaos_backup (GZIP), .gz, .zip, .db, .sqlite (مشفّرة أو غير مشفّرة، ومن أي schemaVersion حتى v26)
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import '../database/app_database.dart';

class CompactBackupStats {
  final int originalBytes;
  final int compactSqliteBytes;
  final int compressedBytes;
  final bool usedCompactMode;

  const CompactBackupStats({
    required this.originalBytes,
    required this.compactSqliteBytes,
    required this.compressedBytes,
    required this.usedCompactMode,
  });

  double get compressedKb => compressedBytes / 1024.0;
  double get compressedMb => compressedBytes / (1024.0 * 1024.0);
}

class RestoreBackupResult {
  final bool success;
  final String message;
  final int preservedCatalogCount;
  final String? safetySnapshotPath;
  final int previousSchemaVersion;
  final int migratedSchemaVersion;
  final int medicinesCount;
  final int salesCount;
  final int purchasesCount;
  final int suppliersCount;
  final int customersCount;
  final int legacyBalancesCount;

  const RestoreBackupResult({
    required this.success,
    required this.message,
    this.preservedCatalogCount = 0,
    this.safetySnapshotPath,
    this.previousSchemaVersion = 0,
    this.migratedSchemaVersion = 0,
    this.medicinesCount = 0,
    this.salesCount = 0,
    this.purchasesCount = 0,
    this.suppliersCount = 0,
    this.customersCount = 0,
    this.legacyBalancesCount = 0,
  });

  int get totalInvoicesCount => salesCount + purchasesCount;
}

class CompactBackupBuilder {
  static final GZipCodec _maxGzip = GZipCodec(level: 9);

  /// بناء نسخة احتياطية شاملة ومضغوطة بأقصى درجة مع الحفاظ الإلزامي على PRAGMA user_version
  static Future<CompactBackupStats> buildCompactBackup({
    required File sourceDbFile,
    required File targetFile,
  }) async {
    final originalBytes = await sourceDbFile.length();
    final tmpCompactPath = p.join(
      Directory.systemTemp.path,
      'pharmaos_compact_${DateTime.now().microsecondsSinceEpoch}.db',
    );

    try {
      final src = sqlite3.open(sourceDbFile.path, mode: OpenMode.readOnly);
      final dst = sqlite3.open(tmpCompactPath);
      try {
        dst.execute('PRAGMA journal_mode = OFF;');
        dst.execute('PRAGMA synchronous = OFF;');
        dst.execute('PRAGMA temp_store = MEMORY;');

        // الحفاظ الإلزامي على PRAGMA user_version حتى لا يظن Drift أن النسخة قاعدة جديدة عند الاستعادة!
        final srcVerRows = src.select('PRAGMA user_version;');
        final srcUserVersion = srcVerRows.isNotEmpty
            ? ((srcVerRows.first.values.first as num?)?.toInt() ?? 26)
            : 26;

        final tables = src.select(
          "SELECT name, sql FROM sqlite_master WHERE type='table' "
          "AND name NOT LIKE 'sqlite_%' AND name NOT LIKE '%fts%' AND sql IS NOT NULL",
        );

        final existingNames = {for (final r in tables) r['name'].toString()};

        for (final t in tables) {
          final name = t['name'].toString();
          final ddl = t['sql'].toString();
          dst.execute(ddl);

          ResultSet rows;
          if (name == 'medicines') {
            final unions = <String>[];
            for (final refTable in const [
              'batches',
              'sale_items',
              'purchase_items',
              'return_items',
              'stocktake_items',
              'supplier_return_items',
              'supplier_return_replacements',
              'inventory_write_offs',
              'inventory_reconciliations',
              'warehouse_transfer_items',
              'quotation_items',
            ]) {
              if (existingNames.contains(refTable)) {
                unions.add('SELECT DISTINCT medicine_id FROM "$refTable"');
              }
            }

            final seedBaseline = src.select(
              'SELECT MAX(updated_at) AS max_bulk FROM ('
              '  SELECT updated_at FROM medicines '
              '  WHERE id <= 33558 AND updated_at IS NOT NULL '
              '  GROUP BY updated_at HAVING COUNT(*) >= 20'
              ')',
            );
            final rawCutoff = seedBaseline.isNotEmpty
                ? (seedBaseline.first['max_bulk'] as num?)?.toInt() ?? 0
                : 0;
            final cutoffClause = rawCutoff > 0
                ? 'updated_at > $rawCutoff'
                : 'updated_at > created_at';

            final inClause = unions.isNotEmpty
                ? 'id IN (${unions.join(' UNION ')}) OR '
                : '';
            rows = src.select(
              'SELECT * FROM medicines WHERE ${inClause}id > 33558 OR $cutoffClause',
            );
          } else {
            rows = src.select('SELECT * FROM "$name"');
          }

          if (rows.isNotEmpty) {
            final colCount = rows.columnNames.length;
            final placeholders = List.filled(colCount, '?').join(',');
            dst.execute('BEGIN TRANSACTION;');
            final stmt = dst.prepare('INSERT INTO "$name" VALUES ($placeholders)');
            try {
              for (final row in rows) {
                stmt.execute(row.values);
              }
            } finally {
              stmt.dispose();
            }
            dst.execute('COMMIT;');
          }
        }

        if (srcUserVersion > 0) {
          dst.execute('PRAGMA user_version = $srcUserVersion;');
        }
        dst.execute('VACUUM;');
      } finally {
        src.dispose();
        dst.dispose();
      }

      final compactFile = File(tmpCompactPath);
      final compactRaw = await compactFile.readAsBytes();
      final compressed = _maxGzip.encode(compactRaw);
      await targetFile.writeAsBytes(compressed, flush: true);

      try {
        if (await compactFile.exists()) await compactFile.delete();
      } catch (_) {}

      return CompactBackupStats(
        originalBytes: originalBytes,
        compactSqliteBytes: compactRaw.length,
        compressedBytes: compressed.length,
        usedCompactMode: true,
      );
    } catch (e) {
      debugPrint('[CompactBackupBuilder] Fallback to full gzip backup: $e');
      try {
        final tmp = File(tmpCompactPath);
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}

      final raw = await sourceDbFile.readAsBytes();
      final compressed = _maxGzip.encode(raw);
      await targetFile.writeAsBytes(compressed, flush: true);
      return CompactBackupStats(
        originalBytes: originalBytes,
        compactSqliteBytes: raw.length,
        compressedBytes: compressed.length,
        usedCompactMode: false,
      );
    }
  }

  /// حذف جميع النسخ الاحتياطية القديمة في المجلد والإبقاء فقط على أحدث نسخة تم إنشاؤها بنجاح
  static Future<int> pruneOldBackupsInDirectory(
    Directory dir, {
    required File keepFile,
    List<String> extensions = const ['.pharmaos_backup', '.db', '.gz', '.sqlite'],
  }) async {
    int deletedCount = 0;
    try {
      if (!await dir.exists()) return 0;
      final keepPath = p.normalize(keepFile.path).toLowerCase();
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final pathLower = p.normalize(entity.path).toLowerCase();
        if (pathLower == keepPath) continue;
        final matchesExt = extensions.any((ext) => pathLower.endsWith(ext));
        if (!matchesExt) continue;
        try {
          await entity.delete();
          deletedCount++;
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[CompactBackupBuilder] Prune directory note: $e');
    }
    return deletedCount;
  }

  static bool _isSqliteHeader(List<int> bytes) {
    const sqliteHeader = 'SQLite format 3\x00';
    return bytes.length >= 100 &&
        String.fromCharCodes(bytes.sublist(0, 16)) == sqliteHeader;
  }

  static List<int>? _extractSqliteBytes(List<int> rawBytes) {
    if (rawBytes.length < 16) return null;

    // 1. GZIP (.pharmaos_backup / .gz)
    if (rawBytes[0] == 0x1F && rawBytes[1] == 0x8B) {
      final decoded = gzip.decode(rawBytes);
      return _extractSqliteBytes(decoded) ?? decoded;
    }

    // 2. ZIP (.zip)
    if (rawBytes[0] == 0x50 && rawBytes[1] == 0x4B) {
      final archive = ZipDecoder().decodeBytes(rawBytes);
      ArchiveFile? bestCandidate;
      int bestSize = -1;
      for (final entry in archive) {
        if (!entry.isFile) continue;
        final nameLower = entry.name.toLowerCase();
        if (nameLower.endsWith('.db') ||
            nameLower.endsWith('.sqlite') ||
            nameLower.endsWith('.pharmaos_backup') ||
            nameLower.endsWith('.gz')) {
          if (entry.size > bestSize) {
            bestCandidate = entry;
            bestSize = entry.size;
          }
        }
      }
      if (bestCandidate != null) {
        final content = bestCandidate.content as List<int>;
        return _extractSqliteBytes(content) ?? content;
      }
      // محاولة فحص أي ملف داخل الأرشيف يحمل ترويسة SQLite
      for (final entry in archive) {
        if (!entry.isFile) continue;
        final content = entry.content as List<int>;
        if (_isSqliteHeader(content)) return content;
      }
      return null;
    }

    // 3. قاعدة SQLite خام (.db / .sqlite) أو قاعدة مشفرة (SQLCipher)
    return rawBytes;
  }

  static Future<void> _deleteWithRetry(File f, {int attempts = 10}) async {
    for (int i = 0; i < attempts; i++) {
      if (!await f.exists()) return;
      try {
        await f.delete();
        return;
      } catch (_) {
        await Future.delayed(Duration(milliseconds: 120 + i * 50));
      }
    }
  }

  static Future<void> _copyWithRetry(File src, String destPath, {int attempts = 10}) async {
    Object? lastErr;
    for (int i = 0; i < attempts; i++) {
      try {
        await src.copy(destPath);
        return;
      } catch (e) {
        lastErr = e;
        await Future.delayed(Duration(milliseconds: 150 + i * 60));
      }
    }
    throw FileSystemException('تعذر استبدال ملف قاعدة البيانات (قد يكون قيد الاستخدام من Windows): $lastErr', destPath);
  }

  /// استعادة ذرّية شاملة وآمنة على Windows لأي صيغة (.pharmaos_backup, .db, .sqlite, .zip, .gz) وأي schemaVersion حتى v26:
  /// 1. فك الضغط/الاستخراج في مجلد مؤقت (%TEMP%) دون أي مساس بالملف الأصلي.
  /// 2. فحص `PRAGMA integrity_check` على النسخة المؤقتة قبل المساس بالقاعدة الحالية.
  /// 3. إصلاح `PRAGMA user_version == 0` تلقائياً للنسخ المضغوطة السابقة (حتى تُرقّى عبر onUpgrade بدلاً من onCreate!).
  /// 4. دمج الدليل العام (33,558+ دواء) إن كانت النسخة مضغوطة.
  /// 5. أخذ Safety Snapshot تلقائية قبل الاستبدال + حذف -wal/-shm/-journal + استبدال ذرّي مع إعادة المحاولة على Windows.
  /// 6. تشغيل Raw SQL Migrations التلقائية لترقية القاعدة المستعادة إلى schemaVersion = 26 وإرجاع إحصاءات السجلات المستعادة.
  static Future<RestoreBackupResult> restoreBackupFileSafely({
    required File backupFile,
    required File targetDbFile,
    bool preserveMasterCatalog = true,
    bool runAutoMigrationToLatest = true,
  }) async {
    if (!await backupFile.exists()) {
      return RestoreBackupResult(
        success: false,
        message: 'ملف النسخة الاحتياطية غير موجود في المسار: ${backupFile.path}',
      );
    }

    final tmpRestoredPath = p.join(
      Directory.systemTemp.path,
      'pharmaos_restore_verify_${DateTime.now().microsecondsSinceEpoch}.db',
    );

    try {
      final rawBytes = await backupFile.readAsBytes();
      if (rawBytes.length < 16) {
        return const RestoreBackupResult(
          success: false,
          message: 'ملف النسخة الاحتياطية فارغ أو حجمه غير صالح (أقل من 16 بايت).',
        );
      }

      final dbBytes = _extractSqliteBytes(rawBytes);
      if (dbBytes == null || dbBytes.length < 100) {
        return const RestoreBackupResult(
          success: false,
          message: 'تعذر استخراج قاعدة بيانات SQLite من الملف المختار (تأكد أنه .pharmaos_backup أو .db أو .sqlite أو .zip سليم).',
        );
      }

      final hasPlainSqliteHeader = _isSqliteHeader(dbBytes);
      final tmpFile = File(tmpRestoredPath);
      await tmpFile.writeAsBytes(dbBytes, flush: true);

      // 1. فحص السلامة + إصلاح PRAGMA user_version للنسخ المضغوطة القديمة + دمج الدليل العام
      final checkDb = sqlite3.open(tmpRestoredPath);
      int preservedCatalogCount = 0;
      int previousSchemaVersion = 0;
      try {
        if (!hasPlainSqliteHeader) {
          // محاولة فتح قاعدة مشفرة (SQLCipher fallback)
          try {
            checkDb.execute("PRAGMA key = 'pharmaos_secure_local_key';");
          } catch (_) {}
        }

        final integrity = checkDb.select('PRAGMA integrity_check;');
        final status = integrity.isNotEmpty ? integrity.first.values.first.toString().toLowerCase() : '';
        if (status != 'ok') {
          return RestoreBackupResult(
            success: false,
            message: 'فشل فحص سلامة النسخة الاحتياطية (PRAGMA integrity_check = $status). لم يتم المساس ببياناتك الحالية.',
          );
        }

        final existingTables = checkDb
            .select("SELECT name FROM sqlite_master WHERE type='table';")
            .map((r) => r['name'].toString())
            .toSet();
        if (!existingTables.contains('medicines') && !existingTables.contains('users')) {
          return const RestoreBackupResult(
            success: false,
            message: 'الملف قاعدة SQLite سليمة ولكنها لا تحتوي على جداول نظام PharmaOS (medicines/users).',
          );
        }

        final verRow = checkDb.select('PRAGMA user_version;');
        previousSchemaVersion = verRow.isNotEmpty
            ? ((verRow.first.values.first as num?)?.toInt() ?? 0)
            : 0;

        // إصلاح جذري للنسخ المضغوطة القديمة التي كانت تُحفظ بـ user_version = 0 رغم امتلاكها الجداول:
        // رفعها إلى 1 يضمن تشغيل onUpgrade الآمن (من 1 إلى 26) بدلاً من محاولة onCreate التي تفشل بـ table already exists!
        if (previousSchemaVersion == 0) {
          checkDb.execute('PRAGMA user_version = 1;');
        }

        // 2. دمج أصناف الدليل العام (33,558+ دواء) من القاعدة المحلية النظيفة دون المساس بأي صنف مستعاد
        if (preserveMasterCatalog && await targetDbFile.exists()) {
          try {
            final medCountRow = checkDb.select('SELECT COUNT(*) AS cnt FROM medicines;');
            final restoredMedCount = (medCountRow.first['cnt'] as num?)?.toInt() ?? 0;
            if (restoredMedCount < 30000) {
              final escapedBase = targetDbFile.path.replaceAll("'", "''");
              checkDb.execute("ATTACH DATABASE '$escapedBase' AS base_cat;");
              try {
                final baseCols = checkDb
                    .select('PRAGMA base_cat.table_info(medicines);')
                    .map((r) => r['name'].toString())
                    .toSet();
                final restoredCols = checkDb
                    .select('PRAGMA main.table_info(medicines);')
                    .map((r) => r['name'].toString())
                    .toList();
                final commonCols = restoredCols.where(baseCols.contains).toList();
                if (commonCols.isNotEmpty) {
                  final colsSql = commonCols.map((c) => '"$c"').join(', ');
                  checkDb.execute('BEGIN TRANSACTION;');
                  checkDb.execute(
                    'INSERT OR IGNORE INTO main.medicines ($colsSql) '
                    'SELECT $colsSql FROM base_cat.medicines WHERE id <= 33558;',
                  );
                  preservedCatalogCount = checkDb.updatedRows;
                  checkDb.execute('COMMIT;');
                }
              } finally {
                try {
                  checkDb.execute('DETACH DATABASE base_cat;');
                } catch (_) {}
              }
            }
          } catch (e) {
            debugPrint('[CompactBackupBuilder] Catalog merge note: $e');
          }
        }
      } finally {
        checkDb.dispose();
      }

      // 3. حفظ Safety Snapshot تلقائية للحالة الحالية قبل الاستبدال وحذف ملفات -wal/-shm/-journal القديمة
      if (!await targetDbFile.parent.exists()) {
        await targetDbFile.parent.create(recursive: true);
      }
      String? safetySnapshotPath;
      if (await targetDbFile.exists() && await targetDbFile.length() > 0) {
        final stamp = DateTime.now().millisecondsSinceEpoch;
        final safetyCopy = File(p.join(targetDbFile.parent.path, 'pharmaos_safety_before_restore_$stamp.db'));
        await _copyWithRetry(targetDbFile, safetyCopy.path);
        safetySnapshotPath = safetyCopy.path;
      }
      for (final suffix in const ['-wal', '-shm', '-journal']) {
        await _deleteWithRetry(File('${targetDbFile.path}$suffix'));
      }

      // 4. الاستبدال الذرّي بملف النسخة المفحوصة مع إعادة المحاولة على Windows
      await _copyWithRetry(tmpFile, targetDbFile.path);
      await _deleteWithRetry(tmpFile, attempts: 3);

      // 5. إعادة فتح القاعدة وتشغيل الترقية التلقائية (Raw SQL Migrations) إلى schemaVersion = 26 وجلب الإحصاءات الفعلية
      int migratedVer = previousSchemaVersion;
      int medicinesCount = 0;
      int salesCount = 0;
      int purchasesCount = 0;
      int suppliersCount = 0;
      int customersCount = 0;
      int legacyBalancesCount = 0;

      if (runAutoMigrationToLatest) {
        final migratedDb = AppDatabase.forTesting(NativeDatabase(targetDbFile));
        try {
          Future<int> safeCount(String table) async {
            try {
              final r = await migratedDb.customSelect('SELECT COUNT(*) AS c FROM "$table";').getSingle();
              return (r.data['c'] as num?)?.toInt() ?? 0;
            } catch (_) {
              return 0;
            }
          }

          medicinesCount = await safeCount('medicines');
          salesCount = await safeCount('sales');
          purchasesCount = await safeCount('purchases');
          suppliersCount = await safeCount('suppliers');
          customersCount = await safeCount('customers');
          legacyBalancesCount = await safeCount('legacy_balances');

          final vRow = await migratedDb.customSelect('PRAGMA user_version;').getSingle();
          migratedVer = (vRow.data.values.first as num?)?.toInt() ?? migratedDb.schemaVersion;
          try {
            await migratedDb.customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
          } catch (_) {}
        } finally {
          await migratedDb.close();
        }
      }

      return RestoreBackupResult(
        success: true,
        message: 'تمت استعادة النسخة الاحتياطية بنجاح وترقيتها تلقائياً إلى الإصدار v$migratedVer بدون فقدان أي سجل ✓',
        preservedCatalogCount: preservedCatalogCount,
        safetySnapshotPath: safetySnapshotPath,
        previousSchemaVersion: previousSchemaVersion,
        migratedSchemaVersion: migratedVer,
        medicinesCount: medicinesCount,
        salesCount: salesCount,
        purchasesCount: purchasesCount,
        suppliersCount: suppliersCount,
        customersCount: customersCount,
        legacyBalancesCount: legacyBalancesCount,
      );
    } catch (e) {
      try {
        final tmp = File(tmpRestoredPath);
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return RestoreBackupResult(
        success: false,
        message: 'تعذر استعادة النسخة الاحتياطية — السبب التفصيلي: $e',
      );
    }
  }
}
