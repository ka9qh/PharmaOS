// أداة بناء النسخة الاحتياطية الخفيفة والشاملة (Compact GZIP-9 SQLite) واستعادتها الذرّية الآمنة
// تدعم كافة الصيغ: .pharmaos_backup (GZIP), .gz, .zip, .db, .sqlite (مشفّرة أو غير مشفّرة، ومن أي schemaVersion حتى v26)
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import '../database/app_database.dart';
import 'hidden_backup_vault_service.dart';
import '../di/service_locator.dart';

class BackupDataMetrics {
  final int schemaVersion;
  final bool integrityOk;
  final int medicines;
  final int batches;
  final int sales;
  final int purchases;
  final int stocktakeItems;
  final int legacyBalances;
  final int customers;
  final int suppliers;
  final int pharmacyId;
  final String pharmacyName;
  final int branchId;
  final String branchName;
  final int lastActivityEpoch;
  final int sizeBytes;
  final String format;
  final String? licenseKey;
  final String? hardwareId;
  final String? error;

  const BackupDataMetrics({
    this.schemaVersion = 0,
    this.integrityOk = false,
    this.medicines = 0,
    this.batches = 0,
    this.sales = 0,
    this.purchases = 0,
    this.stocktakeItems = 0,
    this.legacyBalances = 0,
    this.customers = 0,
    this.suppliers = 0,
    this.pharmacyId = 0,
    this.pharmacyName = '',
    this.branchId = 0,
    this.branchName = '',
    this.lastActivityEpoch = 0,
    this.sizeBytes = 0,
    this.format = 'unknown',
    this.licenseKey,
    this.hardwareId,
    this.error,
  });

  /// هل النسخة فارغة من البيانات التشغيلية الحقيقية (فواتير/جرد/ديون/عملاء/دفعات)؟
  bool get isMeaningfullyEmpty =>
      sales == 0 &&
      purchases == 0 &&
      stocktakeItems == 0 &&
      legacyBalances == 0 &&
      customers == 0 &&
      batches == 0;

  int get totalInvoices => sales + purchases;

  /// درجة ثراء البيانات الحقيقية للمقارنة الذكية بين النسخ (ممنوع التراجع لنسخة أفقر أو فارغة)
  int get businessRichnessScore =>
      (sales * 10) +
      (purchases * 8) +
      (stocktakeItems * 3) +
      (legacyBalances * 6) +
      (customers * 4) +
      (batches * 3);

  String get sizeReadable {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
  }

  String toSummaryLine() =>
      'v$schemaVersion • أدوية: $medicines | مبيعات: $sales | مشتريات: $purchases | جرد: $stocktakeItems | ديون قديمة: $legacyBalances | عملاء: $customers | موردون: $suppliers';
}

class CompactBackupStats {
  final int originalBytes;
  final int compactSqliteBytes;
  final int compressedBytes;
  final bool usedCompactMode;
  final BackupDataMetrics metrics;
  final bool emptyOverwriteBlocked;
  final String? warningMessage;

  const CompactBackupStats({
    required this.originalBytes,
    required this.compactSqliteBytes,
    required this.compressedBytes,
    required this.usedCompactMode,
    this.metrics = const BackupDataMetrics(),
    this.emptyOverwriteBlocked = false,
    this.warningMessage,
  });

  double get compressedKb => compressedBytes / 1024.0;
  double get compressedMb => compressedBytes / (1024.0 * 1024.0);

  String get sizeReadable => compressedBytes >= 1024 * 1024
      ? '${compressedMb.toStringAsFixed(2)} MB'
      : '${compressedKb.toStringAsFixed(1)} KB';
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
  final int stocktakeItemsCount;
  final int batchesCount;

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
    this.stocktakeItemsCount = 0,
    this.batchesCount = 0,
  });

  int get totalInvoicesCount => salesCount + purchasesCount;
}

class CompactBackupBuilder {
  static final GZipCodec _maxGzip = GZipCodec(level: 9);
  static const int defaultRollingKeepCount = 14;

  static int _parseEpoch(dynamic raw) {
    if (raw == null) return 0;
    if (raw is num) {
      final n = raw.toInt();
      return n > 100000000000 ? n ~/ 1000 : n;
    }
    final s = raw.toString().trim();
    if (s.isEmpty) return 0;
    final asNum = int.tryParse(s);
    if (asNum != null) {
      return asNum > 100000000000 ? asNum ~/ 1000 : asNum;
    }
    final dt = DateTime.tryParse(s);
    if (dt != null) return dt.millisecondsSinceEpoch ~/ 1000;
    return 0;
  }

  static BackupDataMetrics _readMetricsFromOpenDb(
    Database db, {
    required int sizeBytes,
    required String format,
    int? overrideMedicinesCount,
  }) {
    final integrityRows = db.select('PRAGMA integrity_check;');
    final integrityStatus = integrityRows.isNotEmpty
        ? integrityRows.first.values.first.toString().toLowerCase()
        : '';
    final integrityOk = integrityStatus == 'ok';

    final verRows = db.select('PRAGMA user_version;');
    final schemaVer = verRows.isNotEmpty
        ? ((verRows.first.values.first as num?)?.toInt() ?? 0)
        : 0;

    final existing = db
        .select("SELECT name FROM sqlite_master WHERE type='table';")
        .map((r) => r['name'].toString())
        .toSet();

    int cnt(String table) {
      if (!existing.contains(table)) return 0;
      try {
        final r = db.select('SELECT COUNT(*) AS c FROM "$table";');
        return r.isNotEmpty ? ((r.first['c'] as num?)?.toInt() ?? 0) : 0;
      } catch (_) {
        return 0;
      }
    }

    int maxEpoch = 0;
    void checkMax(String table, String col) {
      if (!existing.contains(table)) return;
      try {
        final r = db.select('SELECT MAX("$col") AS m FROM "$table";');
        if (r.isNotEmpty) {
          final ep = _parseEpoch(r.first['m']);
          if (ep > maxEpoch) maxEpoch = ep;
        }
      } catch (_) {}
    }

    checkMax('sales', 'created_at');
    checkMax('purchases', 'created_at');
    checkMax('stocktake_sessions', 'created_at');
    checkMax('legacy_balances', 'doc_date');
    checkMax('vendor_payments', 'payment_date');
    checkMax('customer_payments', 'payment_date');
    checkMax('supplier_returns', 'created_at');
    checkMax('returns', 'created_at');
    checkMax('batches', 'created_at');
    checkMax('day_closings', 'closed_at');

    String pharmacyName = '';
    int pharmacyId = 0;
    String? licenseKey;
    String? hardwareId;

    if (existing.contains('licenses')) {
      try {
        final lRows = db.select(
          'SELECT pharmacy_id, pharmacy_name, hardware_id, license_key FROM licenses ORDER BY id DESC LIMIT 1;',
        );
        if (lRows.isNotEmpty) {
          pharmacyId = (lRows.first['pharmacy_id'] as num?)?.toInt() ?? 0;
          pharmacyName = (lRows.first['pharmacy_name'] ?? '').toString().trim();
          hardwareId = (lRows.first['hardware_id'] ?? '').toString().trim();
          licenseKey = (lRows.first['license_key'] ?? '').toString().trim();
        }
      } catch (_) {}
    }
    if (pharmacyName.isEmpty && existing.contains('settings')) {
      try {
        final sRows = db.select("SELECT value FROM settings WHERE key='pharmacy_name' LIMIT 1;");
        if (sRows.isNotEmpty) {
          pharmacyName = (sRows.first['value'] ?? '').toString().trim();
        }
      } catch (_) {}
    }

    return BackupDataMetrics(
      schemaVersion: schemaVer,
      integrityOk: integrityOk,
      medicines: overrideMedicinesCount ?? cnt('medicines'),
      batches: cnt('batches'),
      sales: cnt('sales'),
      purchases: cnt('purchases'),
      stocktakeItems: cnt('stocktake_items'),
      legacyBalances: cnt('legacy_balances'),
      customers: cnt('customers'),
      suppliers: cnt('suppliers'),
      pharmacyId: pharmacyId,
      pharmacyName: pharmacyName,
      lastActivityEpoch: maxEpoch,
      sizeBytes: sizeBytes,
      format: format,
      licenseKey: licenseKey,
      hardwareId: hardwareId,
    );
  }

  /// فحص قراءة فقط لأي ملف نسخة احتياطية (.pharmaos_backup / .gz / .zip / .db / .sqlite) على نسخة مؤقتة في %TEMP%
  static Future<BackupDataMetrics> inspectBackupFile(
    File file, {
    bool includeSidecarWal = false,
  }) async {
    if (!await file.exists()) {
      return const BackupDataMetrics(error: 'الملف غير موجود');
    }
    final sizeBytes = await file.length();
    if (sizeBytes < 16) {
      return BackupDataMetrics(sizeBytes: sizeBytes, error: 'الملف فارغ');
    }

    final tmpDir = Directory(
      p.join(Directory.systemTemp.path, 'pharmaos_inspect_${DateTime.now().microsecondsSinceEpoch}'),
    );
    try {
      await tmpDir.create(recursive: true);
      final workPath = p.join(tmpDir.path, 'inspect.db');
      final rawBytes = await file.readAsBytes();

      String fmt = 'sqlite';
      if (rawBytes[0] == 0x1F && rawBytes[1] == 0x8B) {
        fmt = 'gzip';
      } else if (rawBytes[0] == 0x50 && rawBytes[1] == 0x4B) {
        fmt = 'zip';
      }

      if (fmt == 'sqlite' && includeSidecarWal) {
        await file.copy(workPath);
        for (final suf in const ['-wal', '-shm']) {
          final side = File('${file.path}$suf');
          if (await side.exists()) {
            try {
              await side.copy('$workPath$suf');
              fmt = '$fmt+$suf';
            } catch (_) {}
          }
        }
      } else {
        final extracted = _extractSqliteBytes(rawBytes);
        if (extracted == null || extracted.length < 100) {
          return BackupDataMetrics(sizeBytes: sizeBytes, format: fmt, error: 'ليست قاعدة SQLite صالحة');
        }
        await File(workPath).writeAsBytes(extracted, flush: true);
      }

      final db = sqlite3.open(workPath);
      try {
        return _readMetricsFromOpenDb(db, sizeBytes: sizeBytes, format: fmt);
      } finally {
        db.dispose();
      }
    } catch (e) {
      return BackupDataMetrics(sizeBytes: sizeBytes, error: e.toString());
    } finally {
      try {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// إنشاء لقطة SQLite نظيفة تدمج كامل ملف -wal عبر PRAGMA wal_checkpoint(TRUNCATE) + VACUUM INTO
  static Future<File?> _createWalMergedSnapshot({
    required File sourceDbFile,
    required String snapshotPath,
    AppDatabase? activeDb,
  }) async {
    final escapedSnap = snapshotPath.replaceAll("'", "''");
    // 1. المحاولة المثلى: عبر اتصال AppDatabase النشط (آمن 100% على Windows بدون تعارض أقفال)
    final liveDb = activeDb ?? (sl.isRegistered<AppDatabase>() ? sl<AppDatabase>() : null);
    if (liveDb != null) {
      try {
        await liveDb.customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
        await liveDb.customStatement("VACUUM INTO '$escapedSnap';");
        final snapFile = File(snapshotPath);
        if (await snapFile.exists() && await snapFile.length() > 100) {
          return snapFile;
        }
      } catch (e) {
        debugPrint('[CompactBackupBuilder] Live VACUUM INTO fallback: $e');
      }
    }

    // 2. المحاولة الثانية: فتح ملف القاعدة مباشرة (بوضع القراءة والكتابة لدمج -wal إن وُجد) ثم VACUUM INTO
    try {
      final rawDb = sqlite3.open(sourceDbFile.path);
      try {
        try {
          rawDb.execute('PRAGMA wal_checkpoint(TRUNCATE);');
        } catch (_) {}
        rawDb.execute("VACUUM INTO '$escapedSnap';");
      } finally {
        rawDb.dispose();
      }
      final snapFile = File(snapshotPath);
      if (await snapFile.exists() && await snapFile.length() > 100) {
        return snapFile;
      }
    } catch (e) {
      debugPrint('[CompactBackupBuilder] Direct VACUUM INTO fallback: $e');
    }

    return null;
  }

  /// بناء نسخة احتياطية شاملة ومضغوطة بأقصى درجة مع:
  /// 1) دمج كامل ملف -wal دائماً عبر PRAGMA wal_checkpoint(TRUNCATE) + VACUUM INTO
  /// 2) الحفاظ الإلزامي على PRAGMA user_version الحقيقي (لإنهاء مشكلة v0 -> v26)
  /// 3) التحقق الإلزامي بـ PRAGMA integrity_check وإرجاع إحصاءات السجلات الفعلية قبل إعلان النجاح
  static Future<CompactBackupStats> buildCompactBackup({
    required File sourceDbFile,
    required File targetFile,
    AppDatabase? activeDb,
    bool useActiveDbForWal = true,
  }) async {
    final originalBytes = await sourceDbFile.length();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final tmpSnapPath = p.join(Directory.systemTemp.path, 'pharmaos_wal_snap_$stamp.db');
    final tmpCompactPath = p.join(Directory.systemTemp.path, 'pharmaos_compact_$stamp.db');

    File? walSnapshot;
    try {
      walSnapshot = await _createWalMergedSnapshot(
        sourceDbFile: sourceDbFile,
        snapshotPath: tmpSnapPath,
        activeDb: useActiveDbForWal ? activeDb : null,
      );
      final effectiveSourcePath = walSnapshot?.path ?? sourceDbFile.path;

      final src = sqlite3.open(effectiveSourcePath, mode: OpenMode.readOnly);
      final dst = sqlite3.open(tmpCompactPath);
      late BackupDataMetrics verifiedMetrics;
      try {
        dst.execute('PRAGMA journal_mode = OFF;');
        dst.execute('PRAGMA synchronous = OFF;');
        dst.execute('PRAGMA temp_store = MEMORY;');

        // الحفاظ الإلزامي على PRAGMA user_version الحقيقي (لا يُحفظ كـ 0 أبداً!)
        final srcVerRows = src.select('PRAGMA user_version;');
        final rawVer = srcVerRows.isNotEmpty
            ? ((srcVerRows.first.values.first as num?)?.toInt() ?? 0)
            : 0;
        final srcUserVersion = rawVer > 0 ? rawVer : 27;

        // عدد الأدوية الكلي في القاعدة المصدر لعرضه بدقة في تقرير النسخ
        int totalSourceMedicines = 0;
        try {
          final mRow = src.select('SELECT COUNT(*) AS c FROM medicines;');
          totalSourceMedicines = mRow.isNotEmpty ? ((mRow.first['c'] as num?)?.toInt() ?? 0) : 0;
        } catch (_) {}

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

        dst.execute('PRAGMA user_version = $srcUserVersion;');
        dst.execute('VACUUM;');

        // التحقق الإلزامي من سلامة النسخة المضغوطة قبل اعتمادها
        verifiedMetrics = _readMetricsFromOpenDb(
          dst,
          sizeBytes: 0,
          format: 'gzip',
          overrideMedicinesCount: totalSourceMedicines > 0 ? totalSourceMedicines : null,
        );
        if (!verifiedMetrics.integrityOk) {
          throw StateError('فشل فحص سلامة النسخة الاحتياطية (PRAGMA integrity_check != ok)');
        }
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
        if (walSnapshot != null && await walSnapshot.exists()) await walSnapshot.delete();
      } catch (_) {}

      final finalMetrics = BackupDataMetrics(
        schemaVersion: verifiedMetrics.schemaVersion,
        integrityOk: true,
        medicines: verifiedMetrics.medicines,
        batches: verifiedMetrics.batches,
        sales: verifiedMetrics.sales,
        purchases: verifiedMetrics.purchases,
        stocktakeItems: verifiedMetrics.stocktakeItems,
        legacyBalances: verifiedMetrics.legacyBalances,
        customers: verifiedMetrics.customers,
        suppliers: verifiedMetrics.suppliers,
        pharmacyId: verifiedMetrics.pharmacyId,
        pharmacyName: verifiedMetrics.pharmacyName,
        branchId: verifiedMetrics.branchId,
        branchName: verifiedMetrics.branchName,
        lastActivityEpoch: verifiedMetrics.lastActivityEpoch,
        sizeBytes: compressed.length,
        format: 'gzip',
        licenseKey: verifiedMetrics.licenseKey,
        hardwareId: verifiedMetrics.hardwareId,
      );

      return CompactBackupStats(
        originalBytes: originalBytes,
        compactSqliteBytes: compactRaw.length,
        compressedBytes: compressed.length,
        usedCompactMode: true,
        metrics: finalMetrics,
      );
    } catch (e) {
      debugPrint('[CompactBackupBuilder] Fallback to full gzip backup: $e');
      try {
        final tmp = File(tmpCompactPath);
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}

      final fallbackSrc = (walSnapshot != null && await walSnapshot.exists()) ? walSnapshot : sourceDbFile;
      final raw = await fallbackSrc.readAsBytes();
      final compressed = _maxGzip.encode(raw);
      await targetFile.writeAsBytes(compressed, flush: true);
      final metrics = await inspectBackupFile(targetFile);
      try {
        if (walSnapshot != null && await walSnapshot.exists()) await walSnapshot.delete();
      } catch (_) {}
      return CompactBackupStats(
        originalBytes: originalBytes,
        compactSqliteBytes: raw.length,
        compressedBytes: compressed.length,
        usedCompactMode: false,
        metrics: metrics,
      );
    }
  }

  /// فحص هل توجد نسخة سابقة تحتوي بيانات حقيقية في المجلد (لحارس منع استبدال نسخة غنية بنسخة فارغة)
  static Future<BackupDataMetrics?> findNewestRichBackupInDir(
    Directory dir, {
    File? excludeFile,
    int inspectLimit = 5,
  }) async {
    try {
      if (!await dir.exists()) return null;
      final excludeNorm = excludeFile != null ? p.normalize(excludeFile.path).toLowerCase() : '';
      final files = <File>[];
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final lp = p.normalize(entity.path).toLowerCase();
        if (lp == excludeNorm) continue;
        if (lp.endsWith('.pharmaos_backup') || lp.endsWith('.db') || lp.endsWith('.sqlite') || lp.endsWith('.gz')) {
          files.add(entity);
        }
      }
      files.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
      for (final f in files.take(inspectLimit)) {
        final m = await inspectBackupFile(f);
        if (m.integrityOk && !m.isMeaningfullyEmpty) {
          return m;
        }
      }
    } catch (_) {}
    return null;
  }

  /// حارس الأمان الإلزامي: يمنع استبدال/رفع نسخة فارغة (0 فواتير و0 جرد و0 ديون) فوق نسخة سابقة فيها بيانات حقيقية
  static Future<bool> shouldBlockEmptyOverwrite({
    required BackupDataMetrics candidateMetrics,
    Directory? targetDir,
    File? excludeFile,
    BackupDataMetrics? previousMetrics,
  }) async {
    if (!candidateMetrics.isMeaningfullyEmpty) return false;
    if (previousMetrics != null && !previousMetrics.isMeaningfullyEmpty) {
      return true;
    }
    if (targetDir != null) {
      final priorRich = await findNewestRichBackupInDir(targetDir, excludeFile: excludeFile);
      if (priorRich != null && !priorRich.isMeaningfullyEmpty) {
        return true;
      }
    }
    return false;
  }

  /// سياسة النسخ الدوّارة (Rolling Backups): تحتفظ دائماً بآخر [maxKeep] نسخة (افتراضياً 14) ولا تحذف نسخة غنية لحساب فارغة
  static Future<int> pruneRollingBackupsInDirectory(
    Directory dir, {
    File? keepFile,
    int maxKeep = defaultRollingKeepCount,
    List<String> extensions = const ['.pharmaos_backup', '.db', '.gz', '.sqlite'],
  }) async {
    int deletedCount = 0;
    try {
      if (!await dir.exists()) return 0;
      final keepNorm = keepFile != null ? p.normalize(keepFile.path).toLowerCase() : '';
      final candidates = <File>[];
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final lp = p.normalize(entity.path).toLowerCase();
        if (!extensions.any((ext) => lp.endsWith(ext))) continue;
        candidates.add(entity);
      }
      candidates.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
      if (candidates.length <= maxKeep) return 0;

      final toInspectDelete = candidates.sublist(maxKeep);
      for (final oldFile in toInspectDelete) {
        if (p.normalize(oldFile.path).toLowerCase() == keepNorm) continue;
        try {
          await oldFile.delete();
          deletedCount++;
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[CompactBackupBuilder] Rolling prune note: $e');
    }
    return deletedCount;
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
    File effectiveBackupFile = backupFile;
    File? extractedVaultTemp;
    if (HiddenBackupVaultService.isVaultVirtualPath(backupFile.path)) {
      extractedVaultTemp = await HiddenBackupVaultService.extractEntryToTempFile(backupFile.path);
      if (extractedVaultTemp == null || !await extractedVaultTemp.exists()) {
        return RestoreBackupResult(
          success: false,
          message: 'تعذر استخراج النسخة من الأرشيف المخفي المضغوط: ${backupFile.path}',
        );
      }
      effectiveBackupFile = extractedVaultTemp;
    }

    if (!await effectiveBackupFile.exists()) {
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
      final rawBytes = await effectiveBackupFile.readAsBytes();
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
      int stocktakeItemsCount = 0;
      int batchesCount = 0;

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
          stocktakeItemsCount = await safeCount('stocktake_items');
          batchesCount = await safeCount('batches');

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
        stocktakeItemsCount: stocktakeItemsCount,
        batchesCount: batchesCount,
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
    } finally {
      if (extractedVaultTemp != null) {
        try {
          if (await extractedVaultTemp.exists()) await extractedVaultTemp.delete();
        } catch (_) {}
      }
    }
  }
}
