// خدمة الحساب السحابي والنسخ الاحتياطي التلقائي والمصادقة - PharmaOS
// تدعم تسجيل دخول الصيدلية بحساب البريد وكلمة المرور، والربط الدائم،
// ومزامنة جوجل درايف، مع شرط الحماية الصارم (كل 24 ساعة فقط أو عند إغلاق اليومية).

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import '../di/service_locator.dart';
import '../database/app_database.dart';
import '../constants/db_constants.dart';
import '../security/database_encryption.dart';
import '../../features/settings/domain/repositories/settings_repository.dart';
import 'app_refresh_bus.dart';
import 'app_storage_paths.dart';
import 'compact_backup_builder.dart';
import 'license_service.dart';
import 'multi_destination_backup_service.dart';

class CloudBackupResult {
  final bool success;
  final String message;
  final File? backupFile;

  CloudBackupResult({required this.success, required this.message, this.backupFile});
}

class CloudBackupService {
  static const String _prefConnectedEmail = 'cloud_connected_email_v1';
  static const String _prefConnectedPassword = 'cloud_connected_password_v1';
  static const String _prefIsConnected = 'cloud_is_connected_v1';
  static const String _prefAutoSyncEnabled = 'cloud_auto_sync_enabled_v1';
  static const String _prefLastSyncDate = 'cloud_last_sync_date_v1';
  static const String _prefLastSyncTimestamp = 'cloud_last_sync_timestamp_v1';

  // التحقق من حالة ربط الحساب السحابي
  static Future<bool> isAccountConnected() async {
    final prefs = await SharedPreferences.getInstance();
    final isConn = prefs.getBool(_prefIsConnected) ?? false;
    final email = prefs.getString(_prefConnectedEmail) ?? '';
    return isConn && email.isNotEmpty;
  }

  // جلب البريد المسجل به
  static Future<String> getConnectedEmail() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefConnectedEmail) ?? '';
  }

  static Future<Map<String, dynamic>> getSessionInfo() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'isConnected': prefs.getBool(_prefIsConnected) ?? false,
      'email': prefs.getString(_prefConnectedEmail) ?? '',
      'autoSync': prefs.getBool(_prefAutoSyncEnabled) ?? true,
      'lastSync': prefs.getString(_prefLastSyncDate) ?? 'لم يتم بعد',
    };
  }

  static Future<void> setAutoSync(bool autoSync) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefAutoSyncEnabled, autoSync);
  }

  // تسجيل الدخول وربط الصيدلية بالسحابة والبريد
  static Future<CloudBackupResult> loginAndConnectAccount({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim();
    final cleanPass = password.trim();

    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      return CloudBackupResult(
        success: false,
        message: 'يرجى إدخال بريد إلكتروني صحيح لتسجيل الدخول والربط.',
      );
    }
    if (cleanPass.length < 4) {
      return CloudBackupResult(
        success: false,
        message: 'كلمة المرور يجب ألا تقل عن 4 خانات لحماية حساب الصيدلية.',
      );
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefConnectedEmail, cleanEmail);
    await prefs.setString(_prefConnectedPassword, cleanPass);
    await prefs.setBool(_prefIsConnected, true);
    await prefs.setBool(_prefAutoSyncEnabled, true);

    // رفع أول نسخة مزامنة وتوثيق الحساب
    final syncResult = await uploadToCloudVault();

    return CloudBackupResult(
      success: syncResult.success,
      message: syncResult.success
          ? 'تم ربط الخزينة السحابية للصيدلية بنجاح ($cleanEmail) ✓\nتم إيداع النسخة الاحتياطية في الخزينة السحابية والكمبيوتر.'
          : 'تم حفظ بريد الصيدلية محلياً، وتعذر الرفع السحابي حالياً: ${syncResult.message}',
      backupFile: syncResult.backupFile,
    );
  }

  // تسجيل الخروج وإلغاء ربط الحساب
  static Future<void> disconnectAccount() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefIsConnected, false);
    await prefs.setString(_prefConnectedEmail, '');
    await prefs.setString(_prefConnectedPassword, '');
  }

  // إنشاء ملف نسخة احتياطية باسم الصيدلية ومزامنته مع مجلدات Google Drive
  static Future<File> createPharmacyBackupFile({String? targetDirPath}) async {
    String pharmacyName = 'صيدليتي';
    try {
      final settings = await sl<SettingsRepository>().load();
      if (settings.pharmacyName.trim().isNotEmpty) {
        pharmacyName = settings.pharmacyName.trim();
      }
    } catch (_) {}

    final safeName = pharmacyName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final supportDir = await getApplicationSupportDirectory();
    final dbFile = File(p.join(supportDir.path, DbConstants.databaseFileName));

    String outputDir = targetDirPath ?? (Platform.isWindows
        ? p.join(Platform.environment['USERPROFILE'] ?? '', 'Desktop', 'PharmaOS_Backups')
        : supportDir.path);

    final outFolder = Directory(outputDir);
    if (!await outFolder.exists()) {
      await outFolder.create(recursive: true);
    }

    final dateStr = DateTime.now().toIso8601String().split('T').first;
    final timeStr = '${DateTime.now().hour}-${DateTime.now().minute}';
    final fileName = 'نسخة_أمان_${safeName}_${dateStr}_$timeStr.pharmaos_backup';
    final backupFile = File(p.join(outFolder.path, fileName));

    // تفريغ كافة العمليات والفواتير من الذاكرة إلى ملف الداتابيز 100%
    try {
      final db = sl<AppDatabase>();
      await db.customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
    } catch (_) {}

    if (await dbFile.exists()) {
      await CompactBackupBuilder.buildCompactBackup(
        sourceDbFile: dbFile,
        targetFile: backupFile,
      );
      await CompactBackupBuilder.pruneRollingBackupsInDirectory(
        outFolder,
        keepFile: backupFile,
        maxKeep: CompactBackupBuilder.defaultRollingKeepCount,
      );
    } else {
      final currentDb = File(p.join(Directory.current.path, 'pharma_os.sqlite'));
      if (await currentDb.exists()) {
        await CompactBackupBuilder.buildCompactBackup(
          sourceDbFile: currentDb,
          targetFile: backupFile,
        );
        await CompactBackupBuilder.pruneOldBackupsInDirectory(
          outFolder,
          keepFile: backupFile,
        );
      }
    }

    // حفظ نسخة متزامنة تلقائياً في مجلد Google Drive / OneDrive وحذف النسخ القديمة فيها
    try {
      final userProfile = Platform.environment['USERPROFILE'] ?? '';
      final cloudDirs = [
        p.join(userProfile, 'Google Drive', 'PharmaOS_CloudVault'),
        p.join(userProfile, 'GoogleDrive', 'PharmaOS_CloudVault'),
        p.join(userProfile, 'OneDrive', 'PharmaOS_CloudVault'),
        p.join(userProfile, 'Desktop', 'PharmaOS_GoogleDrive_Sync'),
      ];

      for (final dirPath in cloudDirs) {
        final d = Directory(dirPath);
        if (await d.exists()) {
          final mirroredFile = File(p.join(d.path, fileName));
          await backupFile.copy(mirroredFile.path);
          await CompactBackupBuilder.pruneRollingBackupsInDirectory(
            d,
            keepFile: mirroredFile,
            maxKeep: CompactBackupBuilder.defaultRollingKeepCount,
          );
        }
      }
    } catch (_) {}

    return backupFile;
  }

  // رفع النسخة السحابية المربوطة بالحساب
  static Future<CloudBackupResult> uploadToCloudVault({File? file}) async {
    try {
      final backupFile = file ?? await createPharmacyBackupFile();
      if (!await backupFile.exists()) {
        return CloudBackupResult(
          success: false,
          message: 'تعذر العثور على ملف قاعدة البيانات لإنشاء النسخة.',
        );
      }

      String pharmacyName = 'صيدلية غير محددة';
      String phone = 'غير محدد';
      try {
        final pharmacySettings = await sl<SettingsRepository>().load();
        if (pharmacySettings.pharmacyName.isNotEmpty) pharmacyName = pharmacySettings.pharmacyName;
        if (pharmacySettings.pharmacyPhone.isNotEmpty) phone = pharmacySettings.pharmacyPhone;
      } catch (_) {}

      final email = await getConnectedEmail();
      final now = DateTime.now();
      final dateFormatted = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

      String escHtml(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
      final caption = '''
🏥 <b>نسخة احتياطية سحابية جديدة - PharmaOS</b>
━━━━━━━━━━━━━━━━━━━━
🏢 <b>اسم الصيدلية:</b> ${escHtml(pharmacyName)}
📧 <b>الحساب المسجل:</b> ${escHtml(email.isNotEmpty ? email : 'حساب مدمج')}
📞 <b>رقم الهاتف:</b> ${escHtml(phone)}
📅 <b>تاريخ وتوقيت النسخة:</b> $dateFormatted
📦 <b>حجم الملف:</b> ${(await backupFile.length() / 1024).toStringAsFixed(1)} كيلوبايت

✅ <b>هذه النسخة تحتوي على كافة الأدوية، الفواتير، الديون، والصندوق ومحمية 100%.</b>
''';

      final delivered = await MultiDestinationBackupService.uploadDocumentToTelegram(
        file: backupFile,
        caption: caption,
        customFileName: p.basename(backupFile.path),
        timeout: const Duration(seconds: 35),
      );

      if (delivered) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefLastSyncDate, dateFormatted);
        await prefs.setInt(_prefLastSyncTimestamp, DateTime.now().millisecondsSinceEpoch);
        return CloudBackupResult(
          success: true,
          message: 'تمت مزامنة نسخة الصيدلية بسرعة فائقة مع بوت التليجرام والكمبيوتر 🚀',
          backupFile: backupFile,
        );
      } else {
        return CloudBackupResult(
          success: false,
          message: 'تم حفظ النسخة محلياً بنجاح (واستبدال القديمة)، وتعذر إرسالها لبوت التليجرام حالياً.',
          backupFile: backupFile,
        );
      }
    } catch (e) {
      return CloudBackupResult(
        success: false,
        message: 'تعذر الاتصال بالخزينة السحابية: $e',
      );
    }
  }

  // استعادة كاملة وآمنة من أي ملف نسخة احتياطية مع الترقية التلقائية إلى v26 وإرجاع التفاصيل والإحصاءات الحقيقية
  static Future<RestoreBackupResult> restoreDatabaseDetailed(String rawFilePath) async {
    try {
      // تنظيف المسار من علامات التنصيص (عند استخدام Copy as path في Windows)
      final cleanPath = rawFilePath.trim().replaceAll('"', '').replaceAll("'", '').trim();
      if (cleanPath.isEmpty) {
        return const RestoreBackupResult(
          success: false,
          message: 'يرجى تحديد أو اختيار ملف النسخة الاحتياطية أولاً.',
        );
      }

      final srcFile = File(cleanPath);
      if (!await srcFile.exists()) {
        return RestoreBackupResult(
          success: false,
          message: 'الملف غير موجود في المسار المحدد:\n$cleanPath',
        );
      }

      final supportDir = await AppStoragePaths.getStableDataDir();
      final dbFile = File(p.join(supportDir.path, DbConstants.databaseFileName));

      // 1. إغلاق اتصال قاعدة البيانات الحالي بالكامل وتحرير أقفال الملفات على Windows
      if (sl.isRegistered<AppDatabase>()) {
        try {
          await sl<AppDatabase>().customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
        } catch (_) {}
        await sl<AppDatabase>().close();
        await sl.unregister<AppDatabase>();
        // مهلة قصيرة لضمان تحرير مقبض الملف من نظام التشغيل Windows قبل الاستبدال
        await Future.delayed(const Duration(milliseconds: 250));
      }

      // 2. تنفيذ الاستعادة الذرّية + فحص السلامة + حذف WAL/SHM + الترقية التلقائية إلى schemaVersion = 26
      final result = await CompactBackupBuilder.restoreBackupFileSafely(
        backupFile: srcFile,
        targetDbFile: dbFile,
        preserveMasterCatalog: true,
        runAutoMigrationToLatest: true,
      );

      // 3. إعادة فتح قاعدة البيانات وتسجيلها فوراً في GetIt حتى يستمر النظام بالعمل بدون تعطل
      try {
        final key = DatabaseEncryption.getEncryptionKey();
        final freshDb = AppDatabase(key);
        sl.registerSingleton<AppDatabase>(freshDb);
        // تنفيذ قراءة خفيفة لضمان تفعيل الترقية واستعادة الترخيص فوراً
        await freshDb.customSelect('SELECT 1;').get();
      } catch (reopenErr) {
        debugPrint('Database reopen warning after restore: $reopenErr');
      }

      if (result.success) {
        LicenseService.clearMemoryCacheForTesting();
        await LicenseService.getTenantConfig();
        AppRefreshBus.notify('database_restored');
      } else {
        debugPrint('Restore rejected: ${result.message}');
      }
      return result;
    } catch (e) {
      debugPrint('Restore error: $e');
      return RestoreBackupResult(
        success: false,
        message: 'حدث خطأ غير متوقع أثناء استعادة النسخة الاحتياطية: $e',
      );
    }
  }

  static Future<bool> restoreDatabase(String filePath) async {
    final res = await restoreDatabaseDetailed(filePath);
    return res.success;
  }

  // المزامنة التلقائية الصامتة مع تطبيق شرط الحماية الصارم (كل 24 ساعة فقط أو عند إغلاق اليومية)
  static Future<void> triggerBackgroundAutoSync({bool forceClosing = false}) async {
    try {
      final bool isConnected = await isAccountConnected();
      if (!isConnected) return; // لا يرفع إلا إذا كان الحساب مسجلاً ومربوطاً

      final prefs = await SharedPreferences.getInstance();
      final bool autoSync = prefs.getBool(_prefAutoSyncEnabled) ?? true;
      if (!autoSync) return;

      final lastSyncMillis = prefs.getInt(_prefLastSyncTimestamp) ?? 0;
      final nowMillis = DateTime.now().millisecondsSinceEpoch;
      final hoursPassed = (nowMillis - lastSyncMillis) / (1000 * 60 * 60);

      // الشرط الصارم: لا يرفع إلا كل 24 ساعة أو عند إغلاق اليومية حصراً لحماية الباقة وعدم التكرار
      if (!forceClosing && hoursPassed < 24) {
        return; // لم تمض 24 ساعة بعد، تخطي المزامنة لحماية الإنترنت وعدم تكرار الإرسال
      }

      final result = await uploadToCloudVault();
      if (result.success) {
        await prefs.setInt(_prefLastSyncTimestamp, nowMillis);
      }
    } catch (_) {
      // صامت تماماً بدون أي استثناء أو رسالة تظهر للكاشير
    }
  }
}
