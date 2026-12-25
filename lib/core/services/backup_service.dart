// نسخ احتياطي تلقائي دوّار (14 نسخة لكل فرع) مع دمج كامل لـ WAL وفحص سلامة وحارس منع استبدال البيانات
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../constants/db_constants.dart';
import '../database/app_database.dart';
import '../di/service_locator.dart';
import 'app_storage_paths.dart';
import 'compact_backup_builder.dart';
import 'hidden_backup_vault_service.dart';
import 'license_service.dart';

class BackupFileInfo {
  final String fileName;
  final String filePath;
  final int sizeBytes;
  final DateTime createdAt;
  final String sourceLabel;
  final String branchLabel;
  final BackupDataMetrics? metrics;

  const BackupFileInfo({
    required this.fileName,
    required this.filePath,
    required this.sizeBytes,
    required this.createdAt,
    this.sourceLabel = 'محلي (الجهاز)',
    this.branchLabel = '',
    this.metrics,
  });

  String get sizeReadable {
    final mb = sizeBytes / (1024 * 1024);
    if (mb >= 1) return '${mb.toStringAsFixed(2)} MB';
    final kb = sizeBytes / 1024;
    return '${kb.toStringAsFixed(1)} KB';
  }
}

class BackupService {
  /// المجلد الظاهر للعميل (Desktop\PharmaOS_Backups — يحفظ آخر 14 نسخة دوّارة ويحذف الأقدم)
  Future<Directory> _backupsDir() async {
    if (Platform.isWindows) {
      final profile = Platform.environment['USERPROFILE'] ?? '';
      if (profile.isNotEmpty) {
        final desktopDir = Directory(p.join(profile, 'Desktop', 'PharmaOS_Backups'));
        if (!await desktopDir.exists()) {
          await desktopDir.create(recursive: true);
        }
        return desktopDir;
      }
    }
    return AppStoragePaths.getHiddenBackupsDir();
  }

  Future<String?> createBackup() async {
    final supportDir = await AppStoragePaths.getStableDataDir();
    final dbFile = File(p.join(supportDir.path, DbConstants.databaseFileName));

    if (!await dbFile.exists()) {
      return null;
    }

    // 1. دمج كامل ملف -wal إلزامياً قبل أخذ النسخة الاحتياطية
    if (sl.isRegistered<AppDatabase>()) {
      try {
        await sl<AppDatabase>().customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
      } catch (_) {}
    }

    final backupsDir = await _backupsDir();
    final cfg = await LicenseService.getTenantConfig();
    final pId = int.tryParse(cfg.pharmacyId.trim()) ?? 0;
    final bId = int.tryParse(cfg.branchId.trim()) ?? 0;
    final branchTag = pId > 0 ? 'p${pId}_b$bId' : 'local';

    final now = DateTime.now();
    final stamp =
        '${now.year}-${_two(now.month)}-${_two(now.day)}_${_two(now.hour)}-${_two(now.minute)}-${_two(now.second)}';
    final backupFile = File(
      p.join(backupsDir.path, 'pharmaos_${branchTag}_$stamp.pharmaos_backup'),
    );

    final stats = await CompactBackupBuilder.buildCompactBackup(
      sourceDbFile: dbFile,
      targetFile: backupFile,
    );

    // 2. حارس الأمان: منع حفظ نسخة فارغة فوق نسخ سابقة تحتوي بيانات حقيقية
    final blocked = await CompactBackupBuilder.shouldBlockEmptyOverwrite(
      candidateMetrics: stats.metrics,
      targetDir: backupsDir,
      excludeFile: backupFile,
    );
    if (blocked) {
      try {
        if (await backupFile.exists()) await backupFile.delete();
      } catch (_) {}
      throw StateError(
        'حارس الأمان منع حفظ نسخة فارغة (0 فواتير و0 جرد و0 ديون) لحماية النسخ السابقة التي تحتوي بيانات حقيقية.',
      );
    }

    // 3. سياسة النسخ الظاهرة للعميل: الاحتفاظ بآخر 14 نسخة دوّارة في Desktop\PharmaOS_Backups وحذف الأقدم
    await CompactBackupBuilder.pruneRollingBackupsInDirectory(
      backupsDir,
      keepFile: backupFile,
      maxKeep: CompactBackupBuilder.defaultRollingKeepCount,
    );

    // 4. الأرشفة الدائمة داخل الخزينة المخفية المضغوطة (AppData\...\backups\vault_YYYY_MM.zip — لا تُحذف أبداً!)
    await HiddenBackupVaultService.archiveBackupToHiddenVault(backupFile);

    return backupFile.path;
  }

  /// يسرد كل النسخ الاحتياطية المحلية (الـ 14 الظاهرة على سطح المكتب + جميع النسخ التاريخية في الأرشيف المخفي المضغوط).
  Future<List<BackupFileInfo>> listBackups({bool includeMetrics = true}) async {
    final dirsToScan = <({Directory dir, String source})>[];
    final primaryDir = await _backupsDir();
    dirsToScan.add((dir: primaryDir, source: 'محلي ظاهر (PharmaOS_Backups)'));

    try {
      final hiddenDir = await AppStoragePaths.getHiddenBackupsDir();
      if (p.normalize(hiddenDir.path).toLowerCase() != p.normalize(primaryDir.path).toLowerCase() &&
          await hiddenDir.exists()) {
        dirsToScan.add((dir: hiddenDir, source: 'أرشيف مخفي (AppData)'));
      }
      final supportDir = await getApplicationSupportDirectory();
      dirsToScan.add((dir: supportDir, source: 'نسخة أمان تلقائية'));
    } catch (_) {}

    final infos = <BackupFileInfo>[];
    final seenPaths = <String>{};
    final seenNames = <String>{};

    for (final entry in dirsToScan) {
      if (!await entry.dir.exists()) continue;
      final isAppDataRoot = entry.source == 'نسخة أمان تلقائية';
      await for (final entity in entry.dir.list()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        final lower = name.toLowerCase();
        if (lower.startsWith('vault_') && lower.endsWith('.zip')) continue;
        if (isAppDataRoot && !lower.startsWith('pharmaos_safety_before_restore')) {
          continue;
        }
        if (!(lower.endsWith('.pharmaos_backup') ||
            lower.endsWith('.db') ||
            lower.endsWith('.sqlite') ||
            lower.endsWith('.zip') ||
            lower.endsWith('.gz'))) {
          continue;
        }
        final norm = p.normalize(entity.path).toLowerCase();
        if (!seenPaths.add(norm)) continue;
        seenNames.add(lower);

        final stat = await entity.stat();
        BackupDataMetrics? metrics;
        if (includeMetrics && infos.length < 20) {
          metrics = await CompactBackupBuilder.inspectBackupFile(entity);
        }
        final branchLabel = metrics != null && metrics.pharmacyName.isNotEmpty
            ? '${metrics.pharmacyName}${metrics.pharmacyId > 0 ? ' (#${metrics.pharmacyId})' : ''}'
            : 'الفرع الحالي';

        infos.add(BackupFileInfo(
          fileName: name,
          filePath: entity.path,
          sizeBytes: stat.size,
          createdAt: stat.modified,
          sourceLabel: entry.source,
          branchLabel: branchLabel,
          metrics: metrics,
        ));
      }
    }

    // إضافة جميع النسخ التاريخية المحفوظة داخل الأرشيفات المخفية المضغوطة (حتى المحذوفة من سطح المكتب!)
    try {
      final vaultEntries = await HiddenBackupVaultService.listVaultEntries();
      for (final ve in vaultEntries) {
        if (seenNames.contains(ve.entryName.toLowerCase())) continue;
        seenNames.add(ve.entryName.toLowerCase());
        infos.add(BackupFileInfo(
          fileName: ve.entryName,
          filePath: ve.virtualPath,
          sizeBytes: ve.uncompressedBytes,
          createdAt: ve.modifiedAt,
          sourceLabel: 'أرشيف مخفي مضغوط (دائم 🔒)',
          branchLabel: 'محفوظ بالأرشيف المخفي',
        ));
      }
    } catch (_) {}

    infos.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return infos;
  }

  String _two(int value) => value.toString().padLeft(2, '0');
}
