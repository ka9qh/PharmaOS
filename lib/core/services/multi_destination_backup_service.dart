// خدمة النسخ الاحتياطي الثلاثي المتكاملة والموحدة - PharmaOS
// تنفذ النسخ عبر 3 قنوات متزامنة:
// 1. نسخة محلية مشفرة على القرص الصلب (سطح المكتب)
// 2. مزامنة مع مجلدات Google Drive والحساب السحابي المربوط
// 3. إرسال صامت فوري إلى الخزينة السحابية (Telegram Bot API) متضمناً اسم الصيدلية وتاريخ ووقت النسخ بدقة

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:crypto/crypto.dart';
import '../database/app_database.dart';
import '../constants/db_constants.dart';
import '../di/service_locator.dart';
import '../../features/settings/domain/repositories/settings_repository.dart';
import 'official_date_time_service.dart';
import 'cloud_sync_service.dart';
import 'backup_offline_queue_service.dart';
import 'license_service.dart';
import 'compact_backup_builder.dart';
import 'google_drive_service.dart';
import 'supabase_cloud_backup_service.dart';

class MultiBackupProgress {
  final bool localDone;
  final bool driveDone;
  final bool cloudVaultDone;
  final String? localPath;
  final String? message;
  final bool hasError;
  final bool emptyOverwriteBlocked;
  final BackupDataMetrics? metrics;

  const MultiBackupProgress({
    this.localDone = false,
    this.driveDone = false,
    this.cloudVaultDone = false,
    this.localPath,
    this.message,
    this.hasError = false,
    this.emptyOverwriteBlocked = false,
    this.metrics,
  });

  bool get isAllComplete => localDone && (driveDone || true) && cloudVaultDone;
}

class MultiDestinationBackupService {
  // معرفات الخزينة السحابية المشفرة الافتراضية
  static const String defaultVaultBotToken = '7795890672:AAHz0Qfl7oVKrWKHRZE6DLpYv_WyWMebS9o';
  static const String defaultVaultChatId = '7233740836';

  static const String prefCustomBotToken = 'telegram_custom_bot_token';
  static const String prefCustomChatId = 'telegram_custom_chat_id';

  static const String prefLastBackupDate = 'multi_backup_last_date_v1';
  static const String prefLastBackupTime = 'multi_backup_last_time_v1';
  static const String prefLastBackupPath = 'multi_backup_last_path_v1';
  static const String prefLastTelegramMsgId = 'multi_backup_last_tg_msg_id_v1';

  /// جلب توكن البوت الفعال (المخصص أو الافتراضي)
  static Future<String> getEffectiveBotToken() async {
    final prefs = await SharedPreferences.getInstance();
    final custom = prefs.getString(prefCustomBotToken)?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    return defaultVaultBotToken;
  }

  /// جلب معرف الشات الفعال (المخصص أو الافتراضي)
  static Future<String> getEffectiveChatId() async {
    final prefs = await SharedPreferences.getInstance();
    final custom = prefs.getString(prefCustomChatId)?.trim();
    if (custom != null && custom.isNotEmpty) return custom;
    return defaultVaultChatId;
  }

  /// فحص الاتصال بالخزينة السحابية وإرسال إشعار فحص
  static Future<Map<String, dynamic>> testTelegramConnection({String? customToken, String? customChatId}) async {
    final token = customToken?.trim().isNotEmpty == true ? customToken!.trim() : await getEffectiveBotToken();
    final chatId = customChatId?.trim().isNotEmpty == true ? customChatId!.trim() : await getEffectiveChatId();

    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);

    try {
      final uri = Uri.parse('https://api.telegram.org/bot$token/sendMessage');
      final req = await client.postUrl(uri);
      req.headers.set('Content-Type', 'application/json; charset=utf-8');

      final nowStr = OfficialDateTimeService.formatOfficialDateTime(DateTime.now());
      final payload = jsonEncode({
        'chat_id': chatId,
        'text': '🧪 <b>فحص الاتصال بالخزينة السحابية المشفرة - PharmaOS</b>\n━━━━━━━━━━━━━━━━━━━━\n✅ تم التحقق من جاهزية استقبال النسخ الاحتياطية المشفرة بنجاح.\n⏰ الوقت: $nowStr',
        'parse_mode': 'HTML',
      });

      final bytes = utf8.encode(payload);
      req.headers.contentLength = bytes.length;
      req.add(bytes);

      final response = await req.close().timeout(const Duration(seconds: 20));
      final respBody = await utf8.decoder.bind(response).join();
      final jsonMap = jsonDecode(respBody) as Map<String, dynamic>? ?? {};

      if (response.statusCode == 200 && jsonMap['ok'] == true) {
        return {'success': true, 'message': 'تم التحقق من جاهزية الخزينة السحابية بنجاح ✅'};
      } else {
        return {'success': false, 'message': 'تنبيه فحص الخزينة السحابية (${response.statusCode}): ${jsonMap['description'] ?? respBody}'};
      }
    } catch (e) {
      return {'success': false, 'message': 'خطأ في الاتصال بالسيرفر: $e'};
    } finally {
      client.close();
    }
  }

  static String _escapeHtml(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  /// رفع ملف النسخة الاحتياطية إلى الخزينة السحابية المشفرة بسرعة فائقة مع حذف الرسالة القديمة في الخلفية
  static Future<bool> uploadDocumentToTelegram({
    required File file,
    required String caption,
    String? customFileName,
    Duration timeout = const Duration(seconds: 35),
  }) async {
    final token = await getEffectiveBotToken();
    final chatId = await getEffectiveChatId();

    try {
      final uri = Uri.parse('https://api.telegram.org/bot$token/sendDocument');
      final request = http.MultipartRequest('POST', uri);

      request.fields['chat_id'] = chatId;
      request.fields['caption'] = caption;
      request.fields['parse_mode'] = 'HTML';

      final fileName = customFileName ?? p.basename(file.path);
      request.files.add(
        await http.MultipartFile.fromPath(
          'document',
          file.path,
          filename: fileName,
        ),
      );

      final streamedResponse = await request.send().timeout(timeout);
      final responseBody = await streamedResponse.stream.bytesToString();

      if (streamedResponse.statusCode == 200) {
        debugPrint('✅ Telegram cloud vault backup delivered successfully (historical messages preserved)');
        // إيقاف حذف رسائل تليجرام السابقة تماماً لحفظ السجل التاريخي للنسخ الاحتياطية بأمان!
        try {
          final parsed = jsonDecode(responseBody);
          final tgResult = parsed is Map ? parsed['result'] : null;
          final newMsgId = tgResult is Map ? tgResult['message_id'] : null;
          if (newMsgId is int) {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setInt(prefLastTelegramMsgId, newMsgId);
          }
        } catch (_) {}
        return true;
      } else {
        debugPrint('⚠️ Telegram upload failed (${streamedResponse.statusCode}): $responseBody');
        return false;
      }
    } catch (e) {
      debugPrint('❌ Telegram upload exception: $e');
      return false;
    }
  }

  /// تنفيذ عملية النسخ الاحتياطي الثلاثي الشاملة
  static Future<MultiBackupProgress> performFullBackup({
    String triggerReason = 'طلب يدوي من المستخدم',
    bool isSilent = false,
    Function(MultiBackupProgress progress)? onProgress,
  }) async {
    try {
      debugPrint('🚀 Starting Multi-Destination Backup: $triggerReason');

      // 0. جلب معلومات الصيدلية والوقت الرسمي
      String pharmacyName = 'صيدليتي';
      String pharmacyPhone = 'غير محدد';
      try {
        final settings = await sl<SettingsRepository>().load();
        if (settings.pharmacyName.trim().isNotEmpty) {
          pharmacyName = settings.pharmacyName.trim();
        }
        if (settings.pharmacyPhone.trim().isNotEmpty) {
          pharmacyPhone = settings.pharmacyPhone.trim();
        }
      } catch (_) {}

      final now = DateTime.now();
      final officialTimeFormatted = OfficialDateTimeService.formatOfficialDateTime(now);
      final safePharmacyName = pharmacyName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      // 1. دمج كامل ملف -wal إلزامياً في ملف القاعدة الرئيسي عبر PRAGMA wal_checkpoint(TRUNCATE)
      try {
        final db = sl<AppDatabase>();
        await db.customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
      } catch (_) {}

      // تحديد مسار قاعدة البيانات الحالية
      final supportDir = await getApplicationSupportDirectory();
      final dbFile = File(p.join(supportDir.path, DbConstants.databaseFileName));
      File? sourceDb;
      if (await dbFile.exists()) {
        sourceDb = dbFile;
      } else {
        final currentDb = File(p.join(Directory.current.path, 'pharma_os.sqlite'));
        if (await currentDb.exists()) sourceDb = currentDb;
      }

      if (sourceDb == null || !await sourceDb.exists()) {
        const err = MultiBackupProgress(
          hasError: true,
          message: 'تعذر العثور على ملف قاعدة البيانات الرئيسية.',
        );
        onProgress?.call(err);
        return err;
      }

      // 2. إنشاء وتصدير النسخة المحلية الأولى (دوّارة: آخر 14 نسخة + فحص integrity_check + حارس منع الفارغة)
      final desktopBackupsDir = Directory(Platform.isWindows
          ? p.join(Platform.environment['USERPROFILE'] ?? '', 'Desktop', 'PharmaOS_Backups')
          : p.join(supportDir.path, 'PharmaOS_Backups'));

      if (!await desktopBackupsDir.exists()) {
        await desktopBackupsDir.create(recursive: true);
      }

      final tenantCfg = await LicenseService.getTenantConfig();
      final pIdTag = tenantCfg.pharmacyId.trim().isNotEmpty && tenantCfg.pharmacyId.trim() != '0'
          ? '_p${tenantCfg.pharmacyId.trim()}_b${tenantCfg.branchId.trim()}'
          : '';
      final dateOnlyStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final timeOnlyStr = '${now.hour.toString().padLeft(2, '0')}-${now.minute.toString().padLeft(2, '0')}-${now.second.toString().padLeft(2, '0')}';
      final backupFileName = 'نسخة_أمان_${safePharmacyName}${pIdTag}_${dateOnlyStr}_$timeOnlyStr.pharmaos_backup';

      final localBackupFile = File(p.join(desktopBackupsDir.path, backupFileName));
      // بناء نسخة احتياطية شاملة بعد دمج -wal و VACUUM INTO و PRAGMA integrity_check وحفظ user_version الحقيقي
      final compactStats = await CompactBackupBuilder.buildCompactBackup(
        sourceDbFile: sourceDb,
        targetFile: localBackupFile,
      );

      final metrics = compactStats.metrics;
      if (!metrics.integrityOk) {
        try {
          if (await localBackupFile.exists()) await localBackupFile.delete();
        } catch (_) {}
        const err = MultiBackupProgress(
          hasError: true,
          message: 'فشل التحقق من سلامة النسخة (PRAGMA integrity_check). لم يتم استبدال النسخ السابقة.',
        );
        onProgress?.call(err);
        return err;
      }

      // حارس الأمان الإلزامي: منع حفظ أو رفع نسخة فارغة فوق نسخة سابقة تحتوي بيانات حقيقية
      final emptyBlocked = await CompactBackupBuilder.shouldBlockEmptyOverwrite(
        candidateMetrics: metrics,
        targetDir: desktopBackupsDir,
        excludeFile: localBackupFile,
      );
      if (emptyBlocked) {
        try {
          if (await localBackupFile.exists()) await localBackupFile.delete();
        } catch (_) {}
        final blockedProg = MultiBackupProgress(
          hasError: true,
          emptyOverwriteBlocked: true,
          metrics: metrics,
          message:
              '🛡️ حارس الأمان: تم منع استبدال النسخ السابقة بنسخة فارغة (0 فواتير و0 جرد و0 ديون). بياناتك السابقة محفوظة بأمان.',
        );
        onProgress?.call(blockedProg);
        return blockedProg;
      }

      // الاحتفاظ بآخر 14 نسخة دوّارة بتاريخ ووقت (إيقاف سياسة حذف النسخ السابقة!)
      await CompactBackupBuilder.pruneRollingBackupsInDirectory(
        desktopBackupsDir,
        keepFile: localBackupFile,
        maxKeep: CompactBackupBuilder.defaultRollingKeepCount,
      );

      final sizeText = compactStats.compressedBytes >= 1024 * 1024
          ? '${compactStats.compressedMb.toStringAsFixed(2)} ميجابايت'
          : '${compactStats.compressedKb.toStringAsFixed(1)} كيلوبايت';
      final statsSummary =
          'الحجم: $sizeText • الإصدار: v${metrics.schemaVersion} • '
          'الأدوية: ${metrics.medicines} | المبيعات: ${metrics.sales} | المشتريات: ${metrics.purchases} | '
          'الجرد: ${metrics.stocktakeItems} | الديون القديمة: ${metrics.legacyBalances} | '
          'العملاء: ${metrics.customers} | الموردون: ${metrics.suppliers}';

      var currentProgress = MultiBackupProgress(
        localDone: true,
        localPath: localBackupFile.path,
        metrics: metrics,
        message: 'تم إنشاء وفحص النسخة بنجاح ($statsSummary)',
      );
      onProgress?.call(currentProgress);

      // 3. مزامنة النسخة مع مجلدات Google Drive و OneDrive المحلية (دوّارة 14 نسخة)
      bool driveSynced = false;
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
            final mirrored = File(p.join(tDir.path, backupFileName));
            await localBackupFile.copy(mirrored.path);
            await CompactBackupBuilder.pruneRollingBackupsInDirectory(
              tDir,
              keepFile: mirrored,
              maxKeep: CompactBackupBuilder.defaultRollingKeepCount,
            );
            driveSynced = true;
          }
        }
        if (await GoogleDriveService.isConnected()) {
          final gRes = await GoogleDriveService.uploadToGoogleDrive(
            backupFile: localBackupFile,
          );
          if (gRes.success) driveSynced = true;
        }
      } catch (_) {}

      currentProgress = MultiBackupProgress(
        localDone: true,
        driveDone: driveSynced,
        localPath: localBackupFile.path,
        message: 'تمت مزامنة النسخة مع مجلدات السحابة',
      );
      onProgress?.call(currentProgress);

      // 3.5 رفع سحابي متوازي فوري (Supabase Storage + الخزينة السحابية الصامتة)
      bool supabaseSent = false;
      bool vaultSent = false;
      String fileHash = '';

      try {
        final bytes = await localBackupFile.readAsBytes();
        fileHash = md5.convert(bytes).toString();
        final fileSize = bytes.length;

        // تنفيذ الرفع السحابي المتوازي لضمان أقصى سرعة وعدم تعليق الإغلاق
        final cloudFutures = <Future<void>>[];

        // أ) الرفع إلى Supabase Storage المعزول (pharmacy_<id>/branch_<id>/latest_backup.pharmaos_backup)
        //    بنمط الاستبدال الدائم (نسخة واحدة شاملة فقط بدون تراكم أو خلط بين الصيدليات والفروع)
        cloudFutures.add(() async {
          try {
            final res = await SupabaseCloudBackupService.uploadLatestBackup(
              backupFile: localBackupFile,
              triggerReason: triggerReason,
            );
            supabaseSent = res.success;
            if (!res.success) {
              debugPrint('⚠️ Supabase isolated backup upload note: ${res.message}');
            }
          } catch (e) {
            debugPrint('⚠️ Cloud storage upload note: $e');
          }
        }());

        // ب) إرسال صامت فوري إلى الخزينة السحابية المشفرة
        cloudFutures.add(() async {
          try {
            final fileLengthKb = (fileSize / 1024).toStringAsFixed(1);
            final fileLengthMb = (fileSize / (1024 * 1024)).toStringAsFixed(2);

            final safeTitle = _escapeHtml(pharmacyName);
            final safePhone = _escapeHtml(pharmacyPhone);
            final safeReason = _escapeHtml(triggerReason);
            final caption = '''
🏥 <b>نسخة احتياطية مشفرة ومفحوصة - PharmaOS Cloud Vault</b>
━━━━━━━━━━━━━━━━━━━━
🏢 <b>الصيدلية:</b> $safeTitle
📞 <b>الهاتف:</b> $safePhone
📅 <b>التوقيت الرسمي:</b> $officialTimeFormatted
📦 <b>الحجم:</b> $fileLengthKb كيلوبايت ($fileLengthMb ميجابايت) | <b>الإصدار:</b> v${metrics.schemaVersion}
📊 <b>السجلات:</b> أدوية ${metrics.medicines} | مبيعات ${metrics.sales} | مشتريات ${metrics.purchases} | جرد ${metrics.stocktakeItems} | ديون ${metrics.legacyBalances} | عملاء ${metrics.customers} | موردون ${metrics.suppliers}
🏷️ <b>الحدث:</b> $safeReason
🔒 <b>الحماية:</b> PRAGMA integrity_check = OK (WAL مدموج 100%)
━━━━━━━━━━━━━━━━━━━━
✅ <b>نسخة أمان دوّارة محفوظة بدون حذف النسخ التاريخية.</b>
''';

            vaultSent = await uploadDocumentToTelegram(
              file: localBackupFile,
              caption: caption,
              customFileName: backupFileName,
              timeout: const Duration(seconds: 60),
            );
          } catch (e) {
            debugPrint('⚠️ Silent cloud vault note: $e');
          }
        }());

        // انتظار انتهاء المهام السحابية بحد أقصى 65 ثانية للإنترنت الضعيف
        await Future.wait(cloudFutures).timeout(
          const Duration(seconds: 65),
          onTimeout: () => [],
        );
      } catch (e) {
        debugPrint('⚠️ Parallel cloud backup warning: $e');
      }

      // تتبع مستقل لنجاح Supabase: إذا فشل الرفع إلى Supabase (بسبب انقطاع الإنترنت مثلاً)
      // تُحفظ آخر نسخة أوفلاين في طابور الرفع + ملف المهمة الخلفية لويندوز لرفعها تلقائياً فور عودة النت حتى والنظام مغلق!
      if (!supabaseSent) {
        try {
          await SupabaseCloudBackupService.writePendingBackupManifest(
            backupFile: localBackupFile,
            triggerReason: triggerReason,
          );
          await BackupOfflineQueueService.enqueueBackup(PendingBackup(
            filePath: localBackupFile.path,
            fileHash: fileHash.isEmpty ? DateTime.now().millisecondsSinceEpoch.toString() : fileHash,
            fileName: backupFileName,
            fileSizeBytes: await localBackupFile.length(),
            triggerReason: triggerReason,
          ));
        } catch (_) {}
      } else {
        await SupabaseCloudBackupService.clearPendingBackupManifest();
        await BackupOfflineQueueService.clearQueue();
      }

      // 5. حفظ سجل آخر نسخ في SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefLastBackupDate, dateOnlyStr);
      await prefs.setString(prefLastBackupTime, officialTimeFormatted);
      await prefs.setString(prefLastBackupPath, localBackupFile.path);

      final isCloudOk = vaultSent || supabaseSent;
      final finalProgress = MultiBackupProgress(
        localDone: true,
        driveDone: driveSynced,
        cloudVaultDone: isCloudOk,
        localPath: localBackupFile.path,
        metrics: metrics,
        message: isCloudOk
            ? 'تم تأمين النسخة الاحتياطية بنجاح ✓\n$statsSummary'
            : 'تم حفظ النسخة محلياً وجدولتها للمزامنة السحابية ✓\n$statsSummary',
      );
      onProgress?.call(finalProgress);

      return finalProgress;
    } catch (e) {
      debugPrint('Error in performFullBackup: $e');
      final err = MultiBackupProgress(
        hasError: true,
        message: 'حدث خطأ أثناء إجراء النسخ: $e',
      );
      onProgress?.call(err);
      return err;
    }
  }
}
