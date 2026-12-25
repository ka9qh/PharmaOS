import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../constants/db_constants.dart';
import 'compact_backup_builder.dart';

class AutomatedBackupService {
  static final AutomatedBackupService _instance = AutomatedBackupService._internal();
  factory AutomatedBackupService() => _instance;
  AutomatedBackupService._internal();

  Timer? _backupTimer;
  String? _syncDirectory;
  bool _isAutoSyncEnabled = false;

  void configure({required bool enableAutoSync, String? syncDirectory}) {
    _isAutoSyncEnabled = enableAutoSync;
    _syncDirectory = syncDirectory;
    
    if (_isAutoSyncEnabled && _syncDirectory != null) {
      _startTimer();
    } else {
      _stopTimer();
    }
  }

  void _startTimer() {
    _stopTimer();
    // تنفيذ النسخ التلقائي كل 12 ساعة كمثال (يمكن ربطه بوقت محدد لاحقاً)
    _backupTimer = Timer.periodic(const Duration(hours: 12), (timer) {
      performSync();
    });
  }

  void _stopTimer() {
    _backupTimer?.cancel();
    _backupTimer = null;
  }

  Future<bool> performSync() async {
    if (_syncDirectory == null || _syncDirectory!.isEmpty) return false;

    try {
      final supportDir = await getApplicationSupportDirectory();
      final dbFile = File(p.join(supportDir.path, DbConstants.databaseFileName));
      if (!await dbFile.exists()) return false;

      final syncDir = Directory(_syncDirectory!);
      if (!await syncDir.exists()) await syncDir.create(recursive: true);

      final now = DateTime.now();
      final timestamp =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}-${now.minute.toString().padLeft(2, '0')}-${now.second.toString().padLeft(2, '0')}';

      final backupFileName = 'pharmaos_backup_$timestamp.pharmaos_backup';
      final backupFile = File(p.join(syncDir.path, backupFileName));

      await CompactBackupBuilder.buildCompactBackup(
        sourceDbFile: dbFile,
        targetFile: backupFile,
      );
      await CompactBackupBuilder.pruneRollingBackupsInDirectory(
        syncDir,
        keepFile: backupFile,
        maxKeep: CompactBackupBuilder.defaultRollingKeepCount,
      );
      debugPrint('تمت المزامنة الأوفلاين واستبدال النسخة القديمة بنجاح: ${backupFile.path}');
      return true;
    } catch (e) {
      debugPrint('خطأ في المزامنة السحابية: $e');
      return false;
    }
  }
}
