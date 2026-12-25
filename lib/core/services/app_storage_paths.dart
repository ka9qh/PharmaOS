// مدير مسارات البيانات والترخيص الثابتة والترحيل الآمن بين الإصدارات - PharmaOS
// يضمن بقاء قاعدة البيانات (pharmaos_secure.db) وخزنة الترخيص (pharmaos_license_vault.json)
// في مسار ثابت لا يتغير أبداً عند تحديث ملف البرنامج أو نقل مجلد التثبيت.

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../constants/db_constants.dart';

class AppStoragePaths {
  AppStoragePaths._();

  static const String licenseVaultFileName = 'pharmaos_license_vault.json';
  static const String deviceIdFileName = 'pharmaos_device_id.txt';
  static const String hiddenBackupsFolderName = 'backups';
  static const String pendingUpdatesFolderName = 'pending_updates';

  /// المجلد الثابت الرسمي لبيانات الصيدلية (AppData\Roaming\com.example\pharmaos على Windows)
  static Future<Directory> getStableDataDir() async {
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// المسار المخفي العميق للنسخ الاحتياطية المضغوطة (14 يوماً دوّاراً):
  /// C:\Users\<user>\AppData\Roaming\com.example\pharmaos\backups (مع تفعيل سمة الإخفاء +h على Windows)
  static Future<Directory> getHiddenBackupsDir({Directory? baseDirOverride}) async {
    final baseDir = baseDirOverride ?? await getStableDataDir();
    final dir = Directory(p.join(baseDir.path, hiddenBackupsFolderName));
    final existed = await dir.exists();
    if (!existed) {
      await dir.create(recursive: true);
    }
    if (Platform.isWindows) {
      try {
        await Process.run('attrib', ['+h', dir.path], runInShell: false);
      } catch (_) {}
    }
    return dir;
  }

  /// مجلد ثابت لحفظ ملفات التنزيل الجزئية للتحديثات (لاستئناف التنزيل من حيث توقف)
  static Future<Directory> getPendingUpdatesDir({Directory? baseDirOverride}) async {
    final baseDir = baseDirOverride ?? await getStableDataDir();
    final dir = Directory(p.join(baseDir.path, pendingUpdatesFolderName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// قائمة المسارات القديمة/المحتملة للإصدارات السابقة للبحث والترحيل التلقائي الآمن عند الحاجة
  static List<Directory> getLegacyCandidateDirs(String primaryPath) {
    final normalizedPrimary = p.normalize(primaryPath).toLowerCase();
    final candidates = <String>[];

    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'] ?? '';
      final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
      final userProfile = Platform.environment['USERPROFILE'] ?? '';
      if (appData.isNotEmpty) {
        candidates.addAll([
          p.join(appData, 'com.example', 'pharmaos'),
          p.join(appData, 'PharmaOS'),
          p.join(appData, 'pharmaos'),
        ]);
      }
      if (localAppData.isNotEmpty) {
        candidates.addAll([
          p.join(localAppData, 'com.example', 'pharmaos'),
          p.join(localAppData, 'PharmaOS'),
          p.join(localAppData, 'pharmaos'),
        ]);
      }
      if (userProfile.isNotEmpty) {
        candidates.addAll([
          p.join(userProfile, 'Documents', 'PharmaOS'),
          p.join(userProfile, 'Documents', 'pharmaos'),
        ]);
      }
    }

    final result = <Directory>[];
    final seen = <String>{normalizedPrimary};
    for (final path in candidates) {
      final norm = p.normalize(path).toLowerCase();
      if (seen.add(norm)) {
        result.add(Directory(path));
      }
    }
    return result;
  }

  /// فحص المسار الثابت لقاعدة البيانات؛ وإذا لم توجد بعد، يبحث تلقائياً في مسارات الإصدارات السابقة
  /// وينقلها بأمان بعد أخذ نسخة احتياطية قبل النقل، ولا يستبدل أبداً قاعدة بيانات عميل قائمة!
  static Future<File> resolveAndMigrateDatabaseFile({
    Directory? primaryDirOverride,
    List<Directory>? legacyDirsOverride,
  }) async {
    final primaryDir = primaryDirOverride ?? await getStableDataDir();
    if (!await primaryDir.exists()) {
      await primaryDir.create(recursive: true);
    }
    final primaryDb = File(p.join(primaryDir.path, DbConstants.databaseFileName));

    // إذا كانت قاعدة البيانات موجودة بالفعل في المسار الثابت -> نستخدمها مباشرة دون أي مساس بها!
    if (await primaryDb.exists() && await primaryDb.length() > 0) {
      return primaryDb;
    }

    // 1. البحث في مسارات الإصدارات السابقة ونقل البيانات + ملفات الترخيص بأمان مع نسخة أمان قبل النقل
    final legacyDirs = legacyDirsOverride ?? getLegacyCandidateDirs(primaryDir.path);
    for (final legacyDir in legacyDirs) {
      if (!await legacyDir.exists()) continue;
      for (final candidateName in [DbConstants.databaseFileName, 'pharma_os.sqlite', 'pharmaos.db']) {
        final legacyDb = File(p.join(legacyDir.path, candidateName));
        if (await legacyDb.exists() && await legacyDb.length() > 0) {
          try {
            // أخذ نسخة أمان قبل النقل داخل نفس مجلد الإصدار القديم
            final stamp = DateTime.now().millisecondsSinceEpoch;
            final safetyCopy = File(p.join(legacyDir.path, 'pharmaos_pre_migrate_safety_$stamp.db'));
            await legacyDb.copy(safetyCopy.path);

            // نسخ القاعدة + ملفات WAL/SHM إن وجدت إلى المسار الثابت
            await legacyDb.copy(primaryDb.path);
            for (final suffix in const ['-wal', '-shm']) {
              final extra = File('${legacyDb.path}$suffix');
              if (await extra.exists()) {
                try {
                  await extra.copy('${primaryDb.path}$suffix');
                } catch (_) {}
              }
            }

            // نقل خزنة الترخيص ومعرف الجهاز المرافقين
            for (final companion in const [licenseVaultFileName, deviceIdFileName]) {
              final oldComp = File(p.join(legacyDir.path, companion));
              final newComp = File(p.join(primaryDir.path, companion));
              if (await oldComp.exists() && !await newComp.exists()) {
                try {
                  await oldComp.copy(newComp.path);
                } catch (_) {}
              }
            }

            debugPrint('[AppStoragePaths] Safely migrated legacy DB from ${legacyDb.path} -> ${primaryDb.path}');
            return primaryDb;
          } catch (e) {
            debugPrint('[AppStoragePaths] Legacy DB migration warning: $e');
          }
        }
      }
    }

    // 2. تثبيت جديد تماماً (لا توجد قاعدة بيانات في المسار الثابت ولا في أي مسار قديم):
    // نسخ قاعدة الدليل العام النظيفة المرفقة بجانب البرنامج إن وُجدت
    try {
      final currentDirDb = File(p.join(Directory.current.path, DbConstants.databaseFileName));
      if (await currentDirDb.exists() && await currentDirDb.length() > 0) {
        await currentDirDb.copy(primaryDb.path);
      } else {
        final exeDir = File(Platform.resolvedExecutable).parent.path;
        final bundledDb = File(p.join(exeDir, DbConstants.databaseFileName));
        if (await bundledDb.exists() && await bundledDb.length() > 0) {
          await bundledDb.copy(primaryDb.path);
        }
      }
    } catch (_) {}

    return primaryDb;
  }
}
