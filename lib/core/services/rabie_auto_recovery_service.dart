// خدمة الاسترداد والمزامنة التلقائية الذكية (Zero-Click Auto-Recovery) لـ «صيدلية الربيع العربي» (466)
// تعمل أونلاين أو أوفلاين 100% بدون أي إنترنت، وبعزل صارم لـ pharmacy_id = 466 فقط (ممنوع خلط 1537 أبداً).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import '../constants/db_constants.dart';
import '../database/app_database.dart';
import '../di/service_locator.dart';
import '../models/tenant_config.dart';
import '../security/database_encryption.dart';
import 'app_refresh_bus.dart';
import 'app_storage_paths.dart';
import 'cloud_sync_service.dart';
import 'compact_backup_builder.dart';
import 'device_branch_manager_service.dart';
import 'license_service.dart';

class RabieRecoveryCandidate {
  final File file;
  final String sourceLabel;
  final BackupDataMetrics metrics;
  final bool isCurrentLiveDb;
  final bool isBundledSeed;

  const RabieRecoveryCandidate({
    required this.file,
    required this.sourceLabel,
    required this.metrics,
    this.isCurrentLiveDb = false,
    this.isBundledSeed = false,
  });
}

class RabieRecoveryResult {
  final bool success;
  final String message;
  final String winningSource;
  final bool keptNewerLocalDb;
  final String? safetySnapshotDir;
  final int scannedCandidatesCount;
  final int schemaVersion;
  final int medicinesCount;
  final int salesCount;
  final int purchasesCount;
  final int stocktakeItemsCount;
  final int legacyBalancesCount;
  final int customersCount;
  final int suppliersCount;
  final int batchesCount;
  final bool remoteReportSent;

  const RabieRecoveryResult({
    required this.success,
    required this.message,
    this.winningSource = '',
    this.keptNewerLocalDb = false,
    this.safetySnapshotDir,
    this.scannedCandidatesCount = 0,
    this.schemaVersion = 26,
    this.medicinesCount = 0,
    this.salesCount = 0,
    this.purchasesCount = 0,
    this.stocktakeItemsCount = 0,
    this.legacyBalancesCount = 0,
    this.customersCount = 0,
    this.suppliersCount = 0,
    this.batchesCount = 0,
    this.remoteReportSent = false,
  });

  String get arabicSummaryNumbers =>
      'تمت استعادة بيانات صيدلية الربيع العربي بنجاح: '
      '$purchasesCount شراء | $stocktakeItemsCount صنف جرد | $legacyBalancesCount دين قديم | '
      '$customersCount عميل | $suppliersCount مورد | $medicinesCount دواء';
}

class RabieAutoRecoveryService {
  RabieAutoRecoveryService._();

  static const int targetPharmacyId = 466;
  static const int targetBranchId = 16;
  static const String targetPharmacyName = 'الربيع العربي';
  static const String targetBranchName = 'الفرع الرئيسي';
  static const String bundledSeedFileName = 'rabie_466_recovery_seed.pharmaos_backup';
  static const String prefCompletedKey = 'rabie_466_auto_recovery_done_v1';

  /// البحث عن ملف النسخة المضمونة المرفقة داخل حزمة التسليم الخاصة بـ 466
  static Future<File?> locateBundledSeedFile({Directory? searchDirOverride}) async {
    final dirs = <String>[];
    if (searchDirOverride != null) {
      dirs.add(searchDirOverride.path);
    } else {
      try {
        dirs.add(File(Platform.resolvedExecutable).parent.path);
      } catch (_) {}
      dirs.add(Directory.current.path);
    }

    for (final d in dirs) {
      final f = File(p.join(d, bundledSeedFileName));
      if (await f.exists() && await f.length() > 100) {
        return f;
      }
    }
    return null;
  }

  /// هل يجب تشغيل شاشة الاسترداد التلقائي عند الإقلاع؟
  /// لا تعمل إطلاقاً إلا إذا كانت حزمة 466 المخصصة مرفقة (rabie_466_recovery_seed.pharmaos_backup)
  /// ولم تُستكمل الاستعادة بعد، ولم يكن الجهاز مفعّلاً على صيدلية أخرى غير 466 (عزل تام عن 1537!).
  static Future<bool> shouldRunOnStartup({
    Directory? searchDirOverride,
    Directory? appDataDirOverride,
  }) async {
    final seed = await locateBundledSeedFile(searchDirOverride: searchDirOverride);
    if (seed == null) return false;

    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(prefCompletedKey) == true) return false;
    } catch (_) {}

    // حارس العزل الصارم: إذا كان هذا الجهاز مفعّلاً على صيدلية أخرى (مثل 1537 جهاز التجارب) يُمنع الخلط تماماً!
    try {
      final dir = appDataDirOverride ?? await AppStoragePaths.getStableDataDir();
      final vaultFile = File(p.join(dir.path, AppStoragePaths.licenseVaultFileName));
      if (await vaultFile.exists()) {
        final cfg = TenantConfig.fromJson(await vaultFile.readAsString());
        final existingPid = int.tryParse(cfg.pharmacyId.trim()) ?? 0;
        if (existingPid > 0 && existingPid != targetPharmacyId) {
          debugPrint('[RabieAutoRecovery] Skipping: device belongs to pharmacy #$existingPid (isolated from #466).');
          return false;
        }
      }
    } catch (_) {}

    return true;
  }

  /// التحقق الصارم أن النسخة تخص «صيدلية الربيع العربي» (466) فقط — ممنوع قبول 1537 أو أي صيدلية أخرى!
  static bool isCandidateForRabie466(BackupDataMetrics m) {
    if (!m.integrityOk) return false;
    if (m.pharmacyId > 0) {
      return m.pharmacyId == targetPharmacyId;
    }
    final name = m.pharmacyName.trim();
    return name.contains('الربيع العربي');
  }

  /// تقييم ومقارنة مرشحين لاختيار الأكمل والأحدث:
  /// 1) يُستبعد تماماً أي مرشح فارغ (0 مبيعات، 0 مشتريات، 0 جرد، 0 ديون، 0 عملاء، 0 دفعات).
  /// 2) إن وُجدت النسخة المضمونة المرفقة (01:44 ص) ببيانات حقيقية، لا تتغلب عليها أي نسخة محلية إلا إذا كانت:
  ///    - غير فارغة إطلاقاً، و
  ///    - تحتوي نفس أو أكثر من بيانات النسخة المضمونة (لا تُفقد الجرد ولا المشتريات ولا الديون القديمة!).
  static RabieRecoveryCandidate selectBestCandidate(List<RabieRecoveryCandidate> candidates) {
    final nonEmpty = candidates.where((c) => !c.metrics.isMeaningfullyEmpty).toList();
    if (nonEmpty.isEmpty) {
      throw StateError('جميع النسخ المرشحة فارغة تماماً — تم رفض استعادة أي نسخة فارغة.');
    }

    RabieRecoveryCandidate? seed;
    for (final c in nonEmpty) {
      if (c.isBundledSeed) {
        seed = c;
        break;
      }
    }

    final eligible = seed == null
        ? nonEmpty
        : nonEmpty.where((c) {
            if (c.isBundledSeed) return true;
            // ممنوع قبول أي نسخة محلية/سحابية ناقصة الجرد أو المشتريات أو الديون مقارنة بنسخة 01:44 ص المضمونة!
            final preservesCoreData =
                c.metrics.stocktakeItems >= seed!.metrics.stocktakeItems &&
                c.metrics.purchases >= seed.metrics.purchases &&
                c.metrics.legacyBalances >= seed.metrics.legacyBalances &&
                c.metrics.businessRichnessScore >= seed.metrics.businessRichnessScore;
            return preservesCoreData;
          }).toList();

    final sorted = List<RabieRecoveryCandidate>.from(eligible.isNotEmpty ? eligible : nonEmpty);
    sorted.sort((a, b) {
      final scoreCmp = b.metrics.businessRichnessScore.compareTo(a.metrics.businessRichnessScore);
      if (scoreCmp != 0) return scoreCmp;

      final timeCmp = b.metrics.lastActivityEpoch.compareTo(a.metrics.lastActivityEpoch);
      if (timeCmp != 0) return timeCmp;

      // عند التساوي التام: نفضّل القاعدة الحالية إن كانت موجودة أو الأكبر حجماً
      if (a.isCurrentLiveDb != b.isCurrentLiveDb) return a.isCurrentLiveDb ? -1 : 1;
      return b.metrics.sizeBytes.compareTo(a.metrics.sizeBytes);
    });
    return sorted.first;
  }

  /// حفظ نسخة أمان كاملة لمحتويات AppData الحالية قبل أي استبدال
  static Future<Directory> _freezeCurrentAppData(Directory appDataDir) async {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final safetyDir = Directory(p.join(appDataDir.path, 'safety_auto_recovery_$stamp'));
    await safetyDir.create(recursive: true);

    if (await appDataDir.exists()) {
      await for (final entity in appDataDir.list(recursive: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path).toLowerCase();
        if (name.endsWith('.db') ||
            name.endsWith('.db-wal') ||
            name.endsWith('.db-shm') ||
            name == 'pharmaos_license_vault.json' ||
            name == 'pharmaos_device_id.txt' ||
            name == 'shared_preferences.json') {
          try {
            await entity.copy(p.join(safetyDir.path, p.basename(entity.path)));
          } catch (_) {}
        }
      }
    }
    return safetyDir;
  }

  static bool _looksLikeBackupOrDbFile(File f, {bool isRecycleBin = false}) {
    try {
      final len = f.lengthSync();
      if (len < 1024 || len > 65 * 1024 * 1024) return false;
      final name = p.basename(f.path).toLowerCase();
      if (!isRecycleBin) {
        if (name.endsWith('.pharmaos_backup') ||
            name.endsWith('.db') ||
            name.endsWith('.sqlite') ||
            name.endsWith('.sqlite3') ||
            name.endsWith('.zip') ||
            name.endsWith('.gz')) {
          return true;
        }
        return false;
      } else {
        // في سلة المحذوفات Windows ($Recycle.Bin): نفحص فقط ملفات $R* ذات ترويسة SQLite أو GZIP أو ZIP
        if (!name.startsWith(r'$r')) return false;
        final raf = f.openSync(mode: FileMode.read);
        try {
          final hdr = raf.readSync(16);
          if (hdr.length < 4) return false;
          final isGzip = hdr[0] == 0x1F && hdr[1] == 0x8B;
          final isZip = hdr[0] == 0x50 && hdr[1] == 0x4B;
          final isSqlite = hdr.length >= 16 && String.fromCharCodes(hdr) == 'SQLite format 3\x00';
          return isGzip || isZip || isSqlite;
        } finally {
          raf.closeSync();
        }
      }
    } catch (_) {
      return false;
    }
  }

  static Future<void> _collectFilesShallow(
    Directory dir,
    List<({File file, String source, bool isRecycleBin})> out, {
    required String sourceLabel,
    int maxDepth = 2,
    bool isRecycleBin = false,
    int maxFiles = 60,
  }) async {
    if (!await dir.exists() || out.length >= maxFiles) return;
    Future<void> walk(Directory current, int depth) async {
      if (depth > maxDepth || out.length >= maxFiles) return;
      try {
        await for (final entity in current.list(followLinks: false)) {
          if (out.length >= maxFiles) break;
          if (entity is Directory) {
            final base = p.basename(entity.path).toLowerCase();
            if (base.contains('playnite') ||
                base.contains('node_modules') ||
                base.startsWith('safety_auto_recovery_') ||
                base == '.git') {
              continue;
            }
            await walk(entity, depth + 1);
          } else if (entity is File) {
            if (_looksLikeBackupOrDbFile(entity, isRecycleBin: isRecycleBin)) {
              out.add((file: entity, source: sourceLabel, isRecycleBin: isRecycleBin));
            }
          }
        }
      } catch (_) {}
    }

    await walk(dir, 0);
  }

  /// تنفيذ الاسترداد التلقائي الشامل (أونلاين أو أوفلاين 100%)
  static Future<RabieRecoveryResult> runZeroClickRecovery({
    Directory? appDataDirOverride,
    File? bundledSeedOverride,
    List<Directory>? extraLocalSearchDirsOverride,
    List<Directory>? recycleBinDirsOverride,
    bool enableOnlineCheck = true,
    bool skipLiveDbReopen = false,
    void Function(String status, double progress)? onProgress,
  }) async {
    Directory? tmpCloudDir;
    try {
      final appDataDir = appDataDirOverride ?? await AppStoragePaths.getStableDataDir();
      if (!await appDataDir.exists()) {
        await appDataDir.create(recursive: true);
      }
      final targetDbFile = File(p.join(appDataDir.path, DbConstants.databaseFileName));

      // 1. تجميد وأخذ نسخة أمان لبيانات الجهاز الحالية قبل أي تعديل
      onProgress?.call('جاري حفظ نسخة أمان تلقائية لبيانات الجهاز الحالية...', 0.12);
      final safetyDir = await _freezeCurrentAppData(appDataDir);

      // 2. فحص جميع المصادر الممكنة لـ pharmacy_id = 466 فقط
      final validCandidates = <RabieRecoveryCandidate>[];
      final seenPaths = <String>{};
      String? discoveredLicenseKey;

      Future<void> evaluateCandidate(
        File file,
        String sourceLabel, {
        bool isCurrentLiveDb = false,
        bool isBundledSeed = false,
      }) async {
        final norm = p.normalize(file.path).toLowerCase();
        if (!seenPaths.add(norm)) return;
        if (!await file.exists()) return;
        final m = await CompactBackupBuilder.inspectBackupFile(
          file,
          includeSidecarWal: isCurrentLiveDb,
        );
        if (isCandidateForRabie466(m)) {
          // رفض قاطع لأي نسخة محلية/سحابية فارغة (0 مبيعات، 0 مشتريات، 0 جرد، 0 ديون، 0 عملاء، 0 دفعات)
          if (m.isMeaningfullyEmpty) {
            debugPrint('[RabieAutoRecovery] Rejected empty candidate: ${file.path}');
            return;
          }
          if ((discoveredLicenseKey == null || discoveredLicenseKey!.isEmpty) &&
              (m.licenseKey != null && m.licenseKey!.trim().isNotEmpty)) {
            discoveredLicenseKey = m.licenseKey!.trim();
          }
          validCandidates.add(
            RabieRecoveryCandidate(
              file: file,
              sourceLabel: sourceLabel,
              metrics: m,
              isCurrentLiveDb: isCurrentLiveDb,
              isBundledSeed: isBundledSeed,
            ),
          );
        }
      }

      // المصدر 1 (أوفلاين مضمون): النسخة المرفقة داخل حزمة التسليم (01:44:30 ص)
      onProgress?.call('جاري فحص النسخة الاحتياطية المضمونة المرفقة (أوفلاين)...', 0.25);
      final seedFile = bundledSeedOverride ?? await locateBundledSeedFile();
      if (seedFile != null) {
        await evaluateCandidate(
          seedFile,
          'النسخة المضمونة المرفقة بالحزمة (01:44 ص)',
          isBundledSeed: true,
        );
      }

      // المصدر 2 (أوفلاين شامل): فحص قاعدة الجهاز الحالية + AppData + Desktop + Downloads + Documents + سلة المحذوفات
      onProgress?.call('جاري البحث الشامل في الجهاز وسلة المحذوفات عن أي نسخة أحدث...', 0.45);
      if (await targetDbFile.exists() && await targetDbFile.length() > 0) {
        await evaluateCandidate(
          targetDbFile,
          'قاعدة البيانات الحالية على الجهاز',
          isCurrentLiveDb: true,
        );
      }

      final discoveredFiles = <({File file, String source, bool isRecycleBin})>[];
      await _collectFilesShallow(
        appDataDir,
        discoveredFiles,
        sourceLabel: 'مجلد بيانات النظام (AppData / backups)',
        maxDepth: 2,
      );

      if (extraLocalSearchDirsOverride != null) {
        for (final d in extraLocalSearchDirsOverride) {
          await _collectFilesShallow(d, discoveredFiles, sourceLabel: 'مجلد محلي على الجهاز', maxDepth: 2);
        }
      } else if (Platform.isWindows) {
        final profile = Platform.environment['USERPROFILE'] ?? '';
        if (profile.isNotEmpty) {
          await _collectFilesShallow(
            Directory(p.join(profile, 'Desktop', 'PharmaOS_Backups')),
            discoveredFiles,
            sourceLabel: 'نسخ سطح المكتب (PharmaOS_Backups)',
            maxDepth: 1,
          );
          await _collectFilesShallow(
            Directory(p.join(profile, 'Desktop')),
            discoveredFiles,
            sourceLabel: 'سطح المكتب (Desktop)',
            maxDepth: 1,
          );
          await _collectFilesShallow(
            Directory(p.join(profile, 'Downloads')),
            discoveredFiles,
            sourceLabel: 'التنزيلات (Downloads)',
            maxDepth: 1,
          );
          await _collectFilesShallow(
            Directory(p.join(profile, 'Documents')),
            discoveredFiles,
            sourceLabel: 'المستندات (Documents)',
            maxDepth: 1,
          );
        }
      }

      // فحص سلة المحذوفات Windows Recycle Bin (قراءة فقط لملفات $R*)
      final recycleDirs = recycleBinDirsOverride ??
          (Platform.isWindows ? [Directory(r'C:\$Recycle.Bin')] : const <Directory>[]);
      for (final rDir in recycleDirs) {
        await _collectFilesShallow(
          rDir,
          discoveredFiles,
          sourceLabel: 'سلة المحذوفات (Recycle Bin)',
          maxDepth: 2,
          isRecycleBin: true,
          maxFiles: 30,
        );
      }

      for (final item in discoveredFiles) {
        await evaluateCandidate(item.file, item.source);
      }

      // المصدر 3 (أونلاين اختياري بمهلة 5 ثوانٍ فقط — لا يعيق العمل أوفلاين أبداً)
      if (enableOnlineCheck && discoveredLicenseKey != null && discoveredLicenseKey!.isNotEmpty) {
        onProgress?.call('جاري فحص النسخ السحابية في Supabase (إن توفر الإنترنت)...', 0.62);
        try {
          final url = (await CloudSyncService.getSupabaseUrl()).trim();
          final key = (await CloudSyncService.getSupabaseAnonKey()).trim();
          if (url.isNotEmpty && key.isNotEmpty) {
            final headers = {
              'apikey': key,
              'Authorization': 'Bearer $key',
              'x-license-key': discoveredLicenseKey!,
            };
            tmpCloudDir = Directory(
              p.join(Directory.systemTemp.path, 'pharmaos_466_cloud_${DateTime.now().microsecondsSinceEpoch}'),
            );
            await tmpCloudDir.create(recursive: true);

            for (final objPath in [
              'pharmacy_$targetPharmacyId/branch_$targetBranchId/latest_backup.pharmaos_backup',
              '$targetPharmacyId/latest_backup.pharmaos_backup',
            ]) {
              try {
                final res = await http
                    .get(Uri.parse('$url/storage/v1/object/backups/$objPath'), headers: headers)
                    .timeout(const Duration(seconds: 5));
                if (res.statusCode == 200 && res.bodyBytes.length > 100) {
                  final cloudFile = File(p.join(tmpCloudDir.path, objPath.replaceAll('/', '_')));
                  await cloudFile.writeAsBytes(res.bodyBytes, flush: true);
                  await evaluateCandidate(cloudFile, 'النسخة السحابية (Supabase Storage)');
                }
              } catch (_) {}
            }
          }
        } catch (_) {}
      }

      if (validCandidates.isEmpty) {
        return RabieRecoveryResult(
          success: false,
          safetySnapshotDir: safetyDir.path,
          message: 'لم يتم العثور على أي نسخة صالحة لصيدلية الربيع العربي (#466) في المصادر المتاحة.',
        );
      }

      // 3. اختيار النسخة الأكمل والأحدث تلقائياً (مع منع التراجع عن أي نسخة محلية أحدث!)
      onProgress?.call('جاري اختيار النسخة الأكمل والأحدث وترقيتها بأمان إلى v26...', 0.78);
      final winner = selectBestCandidate(validCandidates);

      // إغلاق اتصال AppDatabase الحالي بالكامل قبل الاستبدال/الترقية
      if (!skipLiveDbReopen && sl.isRegistered<AppDatabase>()) {
        try {
          await sl<AppDatabase>().customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
        } catch (_) {}
        await sl<AppDatabase>().close();
        await sl.unregister<AppDatabase>();
        await Future.delayed(const Duration(milliseconds: 250));
      }

      int finalVer = 26;
      int meds = winner.metrics.medicines;
      int sales = winner.metrics.sales;
      int purchases = winner.metrics.purchases;
      int stocktakeItems = winner.metrics.stocktakeItems;
      int legacyBalances = winner.metrics.legacyBalances;
      int customers = winner.metrics.customers;
      int suppliers = winner.metrics.suppliers;
      int batches = winner.metrics.batches;
      bool keptNewerLocal = false;

      if (winner.isCurrentLiveDb) {
        // النسخة الحالية على جهاز العميل هي بالفعل الأحدث والأكمل -> نحافظ عليها ونرقّيها بأمان إلى v26 بدون تراجع!
        keptNewerLocal = true;
        final migratedDb = AppDatabase.forTesting(NativeDatabase(targetDbFile));
        try {
          Future<int> sc(String tbl) async {
            try {
              final r = await migratedDb.customSelect('SELECT COUNT(*) AS c FROM "$tbl";').getSingle();
              return (r.data['c'] as num?)?.toInt() ?? 0;
            } catch (_) {
              return 0;
            }
          }

          meds = await sc('medicines');
          sales = await sc('sales');
          purchases = await sc('purchases');
          stocktakeItems = await sc('stocktake_items');
          legacyBalances = await sc('legacy_balances');
          customers = await sc('customers');
          suppliers = await sc('suppliers');
          batches = await sc('batches');
          final vRow = await migratedDb.customSelect('PRAGMA user_version;').getSingle();
          finalVer = (vRow.data.values.first as num?)?.toInt() ?? 26;
          try {
            await migratedDb.customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
          } catch (_) {}
        } finally {
          await migratedDb.close();
        }
      } else {
        // استعادة النسخة الفائزة ودمجها فوق دليل الـ 33,558 دواء وترقيتها تلقائياً إلى v26
        // إن لم توجد قاعدة محلية بعد، ننسخ قاعدة الدليل النظيفة المرفقة بجانب البرنامج أولاً حتى يكتمل دمج 33,558 دواء!
        if (!await targetDbFile.exists() || await targetDbFile.length() < 1000000) {
          try {
            final exeDir = File(Platform.resolvedExecutable).parent.path;
            final bundledCatalog = File(p.join(exeDir, DbConstants.databaseFileName));
            if (await bundledCatalog.exists() && await bundledCatalog.length() > 1000000) {
              await bundledCatalog.copy(targetDbFile.path);
            }
          } catch (_) {}
        }

        final restoreRes = await CompactBackupBuilder.restoreBackupFileSafely(
          backupFile: winner.file,
          targetDbFile: targetDbFile,
          preserveMasterCatalog: true,
          runAutoMigrationToLatest: true,
        );
        if (!restoreRes.success) {
          return RabieRecoveryResult(
            success: false,
            safetySnapshotDir: safetyDir.path,
            scannedCandidatesCount: validCandidates.length,
            message: restoreRes.message,
          );
        }
        finalVer = restoreRes.migratedSchemaVersion;
        meds = restoreRes.medicinesCount;
        sales = restoreRes.salesCount;
        purchases = restoreRes.purchasesCount;
        stocktakeItems = restoreRes.stocktakeItemsCount;
        legacyBalances = restoreRes.legacyBalancesCount;
        customers = restoreRes.customersCount;
        suppliers = restoreRes.suppliersCount;
        batches = restoreRes.batchesCount;
      }

      // 4. إعادة فتح AppDatabase وتسجيله + تثبيت تفعيل «صيدلية الربيع العربي» (466) تلقائياً بدون شاشة تفعيل!
      onProgress?.call('جاري تثبيت تفعيل صيدلية الربيع العربي وتجهيز الدخول المباشر...', 0.90);
      if (!skipLiveDbReopen) {
        final key = DatabaseEncryption.getEncryptionKey();
        final freshDb = AppDatabase(key);
        sl.registerSingleton<AppDatabase>(freshDb);
        await freshDb.customSelect('SELECT 1;').get();
      }

      // قراءة مفتاح الترخيص الحقيقي من النسخة المستعادة
      String effectiveLicenseKey = discoveredLicenseKey ?? 'PHOS-RABIE-AL-ARABI-ACTIVE';
      try {
        final checkRaw = sqlite3.open(targetDbFile.path, mode: OpenMode.readOnly);
        try {
          final lRows = checkRaw.select('SELECT license_key FROM licenses ORDER BY id DESC LIMIT 1;');
          if (lRows.isNotEmpty) {
            final lk = (lRows.first['license_key'] ?? '').toString().trim();
            if (lk.isNotEmpty) effectiveLicenseKey = lk;
          }
        } finally {
          checkRaw.dispose();
        }
      } catch (_) {}

      final currentHwId = await LicenseService.getDeviceCode();
      final pinnedConfig = TenantConfig(
        pharmacyId: '$targetPharmacyId',
        pharmacyName: targetPharmacyName,
        licenseKey: effectiveLicenseKey,
        branchId: '$targetBranchId',
        branchName: targetBranchName,
        deviceId: currentHwId,
        isActivated: true,
        isCloudSyncEnabled: true,
        subscriptionType: 'lifetime',
        pausedByAdmin: false,
      );
      await LicenseService.saveTenantConfig(pinnedConfig);
      await DeviceBranchManagerService.markFirstRunCompleted();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefCompletedKey, true);
      AppRefreshBus.notify('rabie_auto_recovery_completed');

      // 5. إرسال تقرير تقني صامت (بدون أسرار) إلى Supabase إن توفر الإنترنت لتأكيد الاستعادة عن بُعد
      bool remoteSent = false;
      if (enableOnlineCheck) {
        remoteSent = await _sendSilentRemoteConfirmation(
          licenseKey: effectiveLicenseKey,
          winningSource: winner.sourceLabel,
          schemaVersion: finalVer,
          medicines: meds,
          purchases: purchases,
          stocktakeItems: stocktakeItems,
          legacyBalances: legacyBalances,
          customers: customers,
          suppliers: suppliers,
        );
      }

      onProgress?.call('اكتملت استعادة بيانات صيدلية الربيع العربي بنجاح ✓', 1.0);
      final result = RabieRecoveryResult(
        success: true,
        winningSource: winner.sourceLabel,
        keptNewerLocalDb: keptNewerLocal,
        safetySnapshotDir: safetyDir.path,
        scannedCandidatesCount: validCandidates.length,
        schemaVersion: finalVer,
        medicinesCount: meds,
        salesCount: sales,
        purchasesCount: purchases,
        stocktakeItemsCount: stocktakeItems,
        legacyBalancesCount: legacyBalances,
        customersCount: customers,
        suppliersCount: suppliers,
        batchesCount: batches,
        remoteReportSent: remoteSent,
        message: keptNewerLocal
            ? 'تم الحفاظ على بيانات جهازك الأحدث وترقيتها بأمان إلى الإصدار v$finalVer ✓'
            : 'تمت استعادة النسخة الأكمل من (${winner.sourceLabel}) وترقيتها تلقائياً إلى v$finalVer ✓',
      );
      return result;
    } catch (e) {
      return RabieRecoveryResult(
        success: false,
        message: 'حدث خطأ أثناء الاسترداد التلقائي: $e',
      );
    } finally {
      try {
        if (tmpCloudDir != null && await tmpCloudDir.exists()) {
          await tmpCloudDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  /// إرسال تقرير تقني صامت (بدون أي أسرار) لتأكيد الاستعادة في Supabase عند توفر الإنترنت
  static Future<bool> _sendSilentRemoteConfirmation({
    required String licenseKey,
    required String winningSource,
    required int schemaVersion,
    required int medicines,
    required int purchases,
    required int stocktakeItems,
    required int legacyBalances,
    required int customers,
    required int suppliers,
  }) async {
    try {
      final url = (await CloudSyncService.getSupabaseUrl()).trim();
      final key = (await CloudSyncService.getSupabaseAnonKey()).trim();
      if (url.isEmpty || key.isEmpty) return false;

      final summary =
          'AutoRecovery OK (v$schemaVersion) | source=$winningSource | '
          'purchases=$purchases | stocktake=$stocktakeItems | legacy=$legacyBalances | '
          'customers=$customers | suppliers=$suppliers | meds=$medicines';

      final res = await http
          .patch(
            Uri.parse('$url/rest/v1/cloud_backups_history?pharmacy_id=eq.$targetPharmacyId'),
            headers: {
              'apikey': key,
              'Authorization': 'Bearer $key',
              'x-license-key': licenseKey,
              'Content-Type': 'application/json',
              'Prefer': 'return=minimal',
            },
            body: jsonEncode({
              'notes': summary,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            }),
          )
          .timeout(const Duration(seconds: 5));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}
