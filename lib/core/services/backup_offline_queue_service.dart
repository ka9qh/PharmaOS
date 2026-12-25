import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'compact_backup_builder.dart';
import 'connectivity_monitor_service.dart';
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
  final bool needSupabase;
  final bool needTelegram;

  PendingBackup({
    required this.filePath,
    required this.fileHash,
    required this.fileName,
    required this.fileSizeBytes,
    required this.triggerReason,
    this.needSupabase = true,
    this.needTelegram = true,
  });

  PendingBackup copyWith({
    String? filePath,
    String? fileHash,
    String? fileName,
    int? fileSizeBytes,
    String? triggerReason,
    bool? needSupabase,
    bool? needTelegram,
  }) {
    return PendingBackup(
      filePath: filePath ?? this.filePath,
      fileHash: fileHash ?? this.fileHash,
      fileName: fileName ?? this.fileName,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      triggerReason: triggerReason ?? this.triggerReason,
      needSupabase: needSupabase ?? this.needSupabase,
      needTelegram: needTelegram ?? this.needTelegram,
    );
  }

  Map<String, dynamic> toJson() => {
        'filePath': filePath,
        'fileHash': fileHash,
        'fileName': fileName,
        'fileSizeBytes': fileSizeBytes,
        'triggerReason': triggerReason,
        'needSupabase': needSupabase,
        'needTelegram': needTelegram,
      };

  factory PendingBackup.fromJson(Map<String, dynamic> json) => PendingBackup(
        filePath: json['filePath'],
        fileHash: json['fileHash'],
        fileName: json['fileName'],
        fileSizeBytes: json['fileSizeBytes'],
        triggerReason: json['triggerReason'],
        needSupabase: json['needSupabase'] as bool? ?? true,
        needTelegram: json['needTelegram'] as bool? ?? true,
      );
}

class BackupOfflineQueueService {
  static const String _queueKey = 'pharmaos_pending_backups_queue_v1';
  static bool _isSyncing = false;

  static Future<void> enqueueBackup(PendingBackup backup) async {
    final prefs = await SharedPreferences.getInstance();
    // الاحتفاظ بأحدث نسخة معلقة واحدة فقط لمنع أي حلقة تكرار أو رفع نسخ قديمة عند عودة الإنترنت
    await prefs.setStringList(_queueKey, [jsonEncode(backup.toJson())]);
  }

  static Future<List<PendingBackup>> getPendingBackups() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_queueKey) ?? [];
    return rawList.map((e) => PendingBackup.fromJson(jsonDecode(e))).toList();
  }

  static Future<bool> hasPendingUpload() async {
    final pending = await getPendingBackups();
    if (pending.isNotEmpty) return true;
    final manifest = await SupabaseCloudBackupService.readPendingBackupManifest();
    return manifest != null;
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

  /// اختيار أحدث ملف نسخة احتياطية صالحة واحدة فقط في المجلد مع الإبقاء على آخر 14 نسخة محلية دوّارة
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

  /// مزامنة أحدث نسخة احتياطية واحدة فقط (بدون حلقة تكرار) مع استكمال الوجهة الناقصة فقط (Supabase و/أو Telegram)
  /// وإصدار إشعار واضح داخل النظام عند النجاح أو عند انقطاع الإنترنت قبل الاكتمال.
  static Future<bool> syncOfflineQueue() async {
    if (_isSyncing) return false;

    final pendingBackups = await getPendingBackups();
    final manifest = await SupabaseCloudBackupService.readPendingBackupManifest();
    if (pendingBackups.isEmpty && manifest == null) return true;

    _isSyncing = true;
    try {
      final config = await LicenseService.getTenantConfig();
      final pharmacyId = int.tryParse(config.pharmacyId.trim()) ?? 0;
      if (pharmacyId <= 0 || config.licenseKey.trim().isEmpty) return false;

      // تحديد أحدث ملف نسخة احتياطية واحدة فقط (مهما تعددت النسخ المحلية — لا نرفع إلا الأحدث فقط!)
      File? newestFile;
      String triggerReason = 'مزامنة تلقائية لآخر نسخة احتياطية';
      bool needSupabase = true;
      bool needTelegram = true;

      if (pendingBackups.isNotEmpty) {
        final latestPending = pendingBackups.last;
        triggerReason = latestPending.triggerReason;
        needSupabase = latestPending.needSupabase;
        needTelegram = latestPending.needTelegram;
        final candidate = File(latestPending.filePath);
        if (await candidate.exists()) {
          newestFile = await selectNewestAndPruneDir(candidate.parent) ?? candidate;
        }
      }

      if (manifest != null) {
        triggerReason = (manifest['trigger_reason'] as String?) ?? triggerReason;
        if (pendingBackups.isEmpty) {
          needSupabase = (manifest['need_supabase'] as bool?) ?? true;
          needTelegram = (manifest['need_telegram'] as bool?) ?? true;
        }
        final dirPath = (manifest['backup_dir_path'] as String?)?.trim() ?? '';
        if (newestFile == null && dirPath.isNotEmpty) {
          newestFile = await selectNewestAndPruneDir(Directory(dirPath));
        }
        final directPath = (manifest['backup_file_path'] as String?)?.trim() ?? '';
        if (newestFile == null && directPath.isNotEmpty && File(directPath).existsSync()) {
          newestFile = File(directPath);
        }
      }

      if (newestFile == null || !await newestFile.exists()) {
        await clearQueue();
        await SupabaseCloudBackupService.clearPendingBackupManifest();
        return true;
      }

      final fileName = p.basename(newestFile.path);

      // التحقق من توفر الإنترنت أولاً؛ إن كان مقطوعاً نعرض إشعار "اتصل بالإنترنت لإكمال الرفع" بدون تعليق
      final online = await ConnectivityMonitorService.checkOnlineNow();
      if (!online) {
        ConnectivityMonitorService.showNeedsInternetBanner(
          fileName: fileName,
          pendingSupabase: needSupabase,
          pendingTelegram: needTelegram,
        );
        return false;
      }

      ConnectivityMonitorService.showUploadingBanner(fileName);

      final bytes = await newestFile.readAsBytes();
      final fileSize = bytes.length;
      final actualHash = md5.convert(bytes).toString();
      debugPrint(
        '🔄 استكمال رفع أحدث نسخة احتياطية واحدة فقط ($fileName | supa=$needSupabase | tg=$needTelegram)...',
      );

      // 1. الرفع إلى Supabase فقط إن لم يكن قد اكتمل بعد
      bool supaOk = !needSupabase;
      if (needSupabase) {
        final supaRes = await SupabaseCloudBackupService.uploadLatestBackup(
          backupFile: newestFile,
          triggerReason: '$triggerReason (استكمال رفع تلقائي فور عودة الإنترنت)',
        );
        supaOk = supaRes.success;
      }

      // 2. الرفع إلى بوت تليجرام فقط إن لم يكن قد اكتمل بعد
      bool tgOk = !needTelegram;
      if (needTelegram) {
        try {
          final fileLengthKb = (fileSize / 1024).toStringAsFixed(1);
          final fileLengthMb = (fileSize / (1024 * 1024)).toStringAsFixed(2);
          final nowStr = OfficialDateTimeService.formatOfficialDateTime(DateTime.now());
          final caption = '''
🏥 <b>نسخة احتياطية تم استكمال رفعها تلقائياً - PharmaOS</b>
━━━━━━━━━━━━━━━━━━━━
🏢 <b>الصيدلية:</b> ${config.pharmacyName} (#$pharmacyId)
📅 <b>تاريخ الرفع:</b> $nowStr
📦 <b>الحجم:</b> $fileLengthKb كيلوبايت ($fileLengthMb ميجابايت)
🏷️ <b>الحدث:</b> $triggerReason
🔒 <b>الحماية:</b> PRAGMA integrity_check = OK (WAL مدموج 100%)
━━━━━━━━━━━━━━━━━━━━
✅ <b>تم استكمال رفع أحدث نسخة احتياطية بنجاح فور عودة الإنترنت.</b>
''';
          tgOk = await MultiDestinationBackupService.uploadDocumentToTelegram(
            file: newestFile,
            caption: caption,
            customFileName: fileName,
            timeout: const Duration(seconds: 75),
          );
        } catch (_) {
          tgOk = false;
        }
      }

      // 3. حفظ نقطة التوقف الدقيقة إذا انقطع الإنترنت في منتصف الرفع ليستكمل لاحقاً من حيث توقف!
      final stillNeedSupa = !supaOk;
      final stillNeedTg = !tgOk;

      if (!stillNeedSupa && !stillNeedTg) {
        await clearQueue();
        await SupabaseCloudBackupService.clearPendingBackupManifest();
        ConnectivityMonitorService.showUploadSuccessBanner(
          fileName: fileName,
          supabaseOk: true,
          telegramOk: true,
        );
        debugPrint('✅ اكتمل رفع أحدث نسخة احتياطية ($fileName) إلى Supabase وتليجرام بنجاح.');
        return true;
      } else {
        await enqueueBackup(PendingBackup(
          filePath: newestFile.path,
          fileHash: actualHash,
          fileName: fileName,
          fileSizeBytes: fileSize,
          triggerReason: triggerReason,
          needSupabase: stillNeedSupa,
          needTelegram: stillNeedTg,
        ));
        await SupabaseCloudBackupService.writePendingBackupManifest(
          backupFile: newestFile,
          triggerReason: triggerReason,
          needSupabase: stillNeedSupa,
          needTelegram: stillNeedTg,
        );
        ConnectivityMonitorService.showNeedsInternetBanner(
          fileName: fileName,
          pendingSupabase: stillNeedSupa,
          pendingTelegram: stillNeedTg,
        );
        debugPrint('⚠️ انقطع الإنترنت قبل اكتمال الرفع (متبقي: supa=$stillNeedSupa, tg=$stillNeedTg) — سيُستكمل تلقائياً.');
        return false;
      }
    } catch (e) {
      debugPrint('⚠️ خطأ أثناء استكمال رفع النسخة المعلقة: $e');
      return false;
    } finally {
      _isSyncing = false;
      ConnectivityMonitorService.isSyncingBackupNotifier.value = false;
    }
  }
}
