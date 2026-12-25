// نسخ احتياطي تلقائي مرقّم (Versioned) لملف قاعدة البيانات المشفرة بالكامل
// (الملف يبقى مشفّرًا في النسخة الاحتياطية أيضًا - لا حاجة لإعادة تشفيره).
// راجع docs/BACKUP_STRATEGY.md - لا تُستبدل آخر نسخة أبدًا.

import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../constants/db_constants.dart';
import 'compact_backup_builder.dart';

class BackupFileInfo {
  final String fileName;
  final String filePath;
  final int sizeBytes;
  final DateTime createdAt;

  const BackupFileInfo({
    required this.fileName,
    required this.filePath,
    required this.sizeBytes,
    required this.createdAt,
  });

  String get sizeReadable {
    final mb = sizeBytes / (1024 * 1024);
    if (mb >= 1) return '${mb.toStringAsFixed(1)} MB';
    final kb = sizeBytes / 1024;
    return '${kb.toStringAsFixed(0)} KB';
  }
}

class BackupService {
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
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, 'backups'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<String?> createBackup() async {
    final supportDir = await getApplicationSupportDirectory();
    final dbFile = File(p.join(supportDir.path, DbConstants.databaseFileName));

    if (!await dbFile.exists()) {
      // لا توجد قاعدة بيانات بعد (أول تشغيل قبل أي عملية) - لا شيء لنسخه احتياطيًا
      return null;
    }

    final backupsDir = await _backupsDir();
    final now = DateTime.now();
    final stamp = '${now.year}-${_two(now.month)}-${_two(now.day)}_${_two(now.hour)}-${_two(now.minute)}-${_two(now.second)}';
    final backupFile = File(p.join(backupsDir.path, 'pharmaos_offline_backup_$stamp.pharmaos_backup'));

    await CompactBackupBuilder.buildCompactBackup(
      sourceDbFile: dbFile,
      targetFile: backupFile,
    );
    // حذف أي نسخة أوفلاين قديمة في نفس المجلد واستبدالها بأحدث نسخة فقط
    await CompactBackupBuilder.pruneOldBackupsInDirectory(
      backupsDir,
      keepFile: backupFile,
    );
    // تنظيف أي نسخ قديمة متراكمة في مجلد AppData/backups أيضاً
    final legacyDir = Directory(p.join(supportDir.path, 'backups'));
    if (p.normalize(legacyDir.path).toLowerCase() != p.normalize(backupsDir.path).toLowerCase() &&
        await legacyDir.exists()) {
      await CompactBackupBuilder.pruneOldBackupsInDirectory(
        legacyDir,
        keepFile: backupFile,
      );
    }
    return backupFile.path;
  }

  /// يسرد كل النسخ الاحتياطية الموجودة فعليًا على القرص، الأحدث أولًا.
  Future<List<BackupFileInfo>> listBackups() async {
    final dir = await _backupsDir();
    final files = await dir
        .list()
        .where((entity) =>
            entity is File &&
            (entity.path.endsWith('.pharmaos_backup') ||
                entity.path.endsWith('.db') ||
                entity.path.endsWith('.sqlite') ||
                entity.path.endsWith('.zip') ||
                entity.path.endsWith('.gz')))
        .cast<File>()
        .toList();

    final infos = <BackupFileInfo>[];
    for (final file in files) {
      final stat = await file.stat();
      infos.add(BackupFileInfo(
        fileName: p.basename(file.path),
        filePath: file.path,
        sizeBytes: stat.size,
        createdAt: stat.modified,
      ));
    }

    infos.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return infos;
  }

  String _two(int value) => value.toString().padLeft(2, '0');
}
