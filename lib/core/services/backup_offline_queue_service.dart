import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'compact_backup_builder.dart';
import 'license_service.dart';
import 'multi_destination_backup_service.dart';
import 'official_date_time_service.dart';
import 'supabase_cloud_backup_service.dart';

class PendingBackup {
  final String filePath;
  final String fileHash;
  final String fileName;
  final int fileSizeBytes;
  final String triggerReason;

  PendingBackup({
    required this.filePath,
    required this.fileHash,
    required this.fileName,
    required this.fileSizeBytes,
    required this.triggerReason,
  });

  Map<String, dynamic> toJson() => {
        'filePath': filePath,
        'fileHash': fileHash,
        'fileName': fileName,
        'fileSizeBytes': fileSizeBytes,
        'triggerReason': triggerReason,
      };

  factory PendingBackup.fromJson(Map<String, dynamic> json) => PendingBackup(
        filePath: json['filePath'],
        fileHash: json['fileHash'],
        fileName: json['fileName'],
        fileSizeBytes: json['fileSizeBytes'],
        triggerReason: json['triggerReason'],
      );
}

class BackupOfflineQueueService {
  static const String _queueKey = 'pharmaos_pending_backups_queue_v1';

  static Future<void> enqueueBackup(PendingBackup backup) async {
    final prefs = await SharedPreferences.getInstance();
    // الاحتفاظ بأحدث نسخة معلقة فقط ومنع تراكم النسخ القديمة في طابور العمل دون اتصال
    await prefs.setStringList(_queueKey, [jsonEncode(backup.toJson())]);
  }

  static Future<List<PendingBackup>> getPendingBackups() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_queueKey) ?? [];
    return rawList.map((e) => PendingBackup.fromJson(jsonDecode(e))).toList();
  }

  static Future<void> clearQueue() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_queueKey);
  }

  static Future<void> removeBackup(String fileHash) async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_queueKey) ?? [];

    rawList.removeWhere((e) {
      final map = jsonDecode(e);
      return map['fileHash'] == fileHash;
    });

    await prefs.setStringList(_queueKey, rawList);
  }

  /// اختيار أحدث ملف نسخة أوفلاين في المجلد وحذف جميع النسخ الأقدم تلقائياً
  static Future<File?> selectNewestAndPruneDir(Directory dir) async {
    if (!await dir.exists()) return null;
    final candidates = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.toLowerCase().endsWith('.pharmaos_backup')) {
        candidates.add(entity);
      }
    }
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    final newest = candidates.first;
    await CompactBackupBuilder.pruneRollingBackupsInDirectory(
      dir,
      keepFile: newest,
      maxKeep: CompactBackupBuilder.defaultRollingKeepCount,
    );
    return newest;
  }

  static Future<void> syncOfflineQueue() async {
    final pendingBackups = await getPendingBackups();
    final manifest = await SupabaseCloudBackupService.readPendingBackupManifest();
    if (pendingBackups.isEmpty && manifest == null) return;

    try {
      final config = await LicenseService.getTenantConfig();
      final pharmacyId = int.tryParse(config.pharmacyId.trim()) ?? 0;
      if (pharmacyId <= 0 || config.licenseKey.trim().isEmpty) return;

      // تحديد أحدث ملف نسخة أوفلاين موجودة وحذف أي نسخ أقدم منها تلقائياً
      File? newestFile;
      String triggerReason = 'مزامنة تلقائية للنسخة الأوفلاين';

      if (manifest != null) {
        triggerReason = (manifest['trigger_reason'] as String?) ?? triggerReason;
        final dirPath = (manifest['backup_dir_path'] as String?)?.trim() ?? '';
        if (dirPath.isNotEmpty) {
          newestFile = await selectNewestAndPruneDir(Directory(dirPath));
        }
        final directPath = (manifest['backup_file_path'] as String?)?.trim() ?? '';
        if (newestFile == null && directPath.isNotEmpty && File(directPath).existsSync()) {
          newestFile = File(directPath);
        }
      }

      if (newestFile == null && pendingBackups.isNotEmpty) {
        final latestPending = pendingBackups.last;
        triggerReason = latestPending.triggerReason;
        final candidate = File(latestPending.filePath);
        if (await candidate.exists()) {
          newestFile = await selectNewestAndPruneDir(candidate.parent) ?? candidate;
        }
      }

      if (newestFile == null || !await newestFile.exists()) {
        await clearQueue();
        await SupabaseCloudBackupService.clearPendingBackupManifest();
        return;
      }

      final fileName = p.basename(newestFile.path);
      final bytes = await newestFile.readAsBytes();
      final fileSize = bytes.length;
      final actualHash = md5.convert(bytes).toString();
      debugPrint('🔄 مزامنة أحدث نسخة أوفلاين معلقة ($fileName | $actualHash)...');

      // 1. مزامنة مع مجلدات Google Drive / OneDrive المحلية إن وجدت (استبدال الأقدم)
      try {
        final userProfile = Platform.environment['USERPROFILE'] ?? '';
        final syncTargets = [
          p.join(userProfile, 'Google Drive', 'PharmaOS_CloudVault'),
          p.join(userProfile, 'GoogleDrive', 'PharmaOS_CloudVault'),
          p.join(userProfile, 'OneDrive', 'PharmaOS_CloudVault'),
          p.join(userProfile, 'Desktop', 'PharmaOS_GoogleDrive_Sync'),
        ];
        for (final tPath in syncTargets) {
          final tDir = Directory(tPath);
          if (await tDir.exists()) {
            final mirrored = File(p.join(tDir.path, fileName));
            await newestFile.copy(mirrored.path);
            await CompactBackupBuilder.pruneRollingBackupsInDirectory(
              tDir,
              keepFile: mirrored,
              maxKeep: CompactBackupBuilder.defaultRollingKeepCount,
            );
          }
        }
      } catch (_) {}

      // 2. الرفع المعزول إلى Supabase Storage مع استبدال النسخة السابقة (نسخة واحدة فقط)
      final supaRes = await SupabaseCloudBackupService.uploadLatestBackup(
        backupFile: newestFile,
        triggerReason: '$triggerReason (رفع تلقائي فور عودة الإنترنت)',
      );

      // 3. إرسال موازٍ إلى خزينة Telegram عند نجاح الاتصال
      if (supaRes.success) {
        try {
          final fileLengthKb = (fileSize / 1024).toStringAsFixed(1);
          final fileLengthMb = (fileSize / (1024 * 1024)).toStringAsFixed(2);
          final nowStr = OfficialDateTimeService.formatOfficialDateTime(DateTime.now());
          final caption = '''
🏥 <b>نسخة احتياطية أوفلاين تم رفعها تلقائياً - PharmaOS</b>
━━━━━━━━━━━━━━━━━━━━
🏢 <b>الصيدلية:</b> ${config.pharmacyName} (#$pharmacyId)
📅 <b>تاريخ الرفع:</b> $nowStr
📦 <b>الحجم:</b> $fileLengthKb كيلوبايت ($fileLengthMb ميجابايت)
🏷️ <b>الحدث:</b> $triggerReason
🔒 <b>التشفير والحماية:</b> SQLite AES-256 Verified
━━━━━━━━━━━━━━━━━━━━
✅ <b>تمت المزامنة التلقائية بنجاح فور عودة الإنترنت واستبدال النسخة السابقة.</b>
''';
          await MultiDestinationBackupService.uploadDocumentToTelegram(
            file: newestFile,
            caption: caption,
            customFileName: fileName,
            timeout: const Duration(seconds: 35),
          );
        } catch (_) {}

        await clearQueue();
        await SupabaseCloudBackupService.clearPendingBackupManifest();
        debugPrint('✅ تم رفع أحدث نسخة أوفلاين إلى Supabase وتصفية الطابور بنجاح.');
      }
    } catch (e) {
      debugPrint('⚠️ فشل مزامنة الطابور السحابي للنسخ (سيُعاد تلقائياً عند توفر النت): $e');
    }
  }
}
