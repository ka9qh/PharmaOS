import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:pharmaos/core/models/live_remote_models.dart';
import 'package:pharmaos/core/services/cloud_sync_service.dart';
import 'package:pharmaos/core/services/compact_backup_builder.dart';

void main() {
  test('CloudSyncService.scheduleSync safely exits when AppDatabase is not registered', () {
    expect(() => CloudSyncService.scheduleSync(reason: 'unit_test'), returnsNormally);
  });

  test('RemoteCommand.fromJson parses both type/payload and command_type/command_payload', () {
    final cmdA = RemoteCommand.fromJson({
      'id': '1',
      'pharmacy_id': 2,
      'branch_id': 2,
      'type': 'price_update',
      'payload': {'local_medicine_id': 123, 'new_price': 55.0},
    });
    expect(cmdA.type, 'price_update');
    expect(cmdA.payload['local_medicine_id'], 123);

    final cmdB = RemoteCommand.fromJson({
      'id': '2',
      'pharmacy_id': '2',
      'branch_id': 2,
      'command_type': 'start_camera_stream',
      'command_payload': {'quality': 'low'},
    });
    expect(cmdB.type, 'start_camera_stream');
    expect(cmdB.payload['quality'], 'low');
  });

  test('Bundled mobile SQLite catalog archive unpacks with 33558 medicines, 856 companies, 275 suppliers, 58 categories', () {
    final gzFile = File('mobile/pharmaos_owner_app/assets/data/pharmaos_catalog.db.gz');
    expect(gzFile.existsSync(), isTrue);

    final unpacked = gzip.decode(gzFile.readAsBytesSync());
    final tmpPath = '${Directory.systemTemp.path}/verify_catalog_${DateTime.now().microsecondsSinceEpoch}.db';
    File(tmpPath).writeAsBytesSync(unpacked);

    final db = sqlite3.open(tmpPath, mode: OpenMode.readOnly);
    try {
      final medsCount = db.select('SELECT COUNT(*) AS c FROM catalog_medicines').first['c'];
      final compCount = db.select('SELECT COUNT(*) AS c FROM catalog_companies').first['c'];
      final supCount = db.select('SELECT COUNT(*) AS c FROM catalog_suppliers').first['c'];
      final catCount = db.select('SELECT COUNT(*) AS c FROM catalog_categories').first['c'];

      expect(medsCount, 33558);
      expect(compCount, 856);
      expect(supCount, 275);
      expect(catCount, 58);
    } finally {
      db.dispose();
      File(tmpPath).deleteSync();
    }
  });

  test('CompactBackupBuilder builds ultra-light gzip backup and prunes older backups', () async {
    final tmpDir = Directory.systemTemp.createTempSync('pharmaos_backup_test_');
    try {
      final srcFile = File('${tmpDir.path}/src.db');
      final db = sqlite3.open(srcFile.path);
      db.execute('CREATE TABLE sales (id INTEGER PRIMARY KEY, total REAL);');
      db.execute('INSERT INTO sales VALUES (1, 1500.0);');
      db.execute('CREATE TABLE medicines (id INTEGER PRIMARY KEY, name_ar TEXT, created_at INTEGER, updated_at INTEGER);');
      db.execute('CREATE TABLE batches (id INTEGER PRIMARY KEY, medicine_id INTEGER, quantity INTEGER);');
      db.execute("INSERT INTO medicines VALUES (1, 'بنادول', 100, 100);");
      db.execute("INSERT INTO medicines VALUES (2, 'دواء ثابت غير مستخدم', 100, 100);");
      db.execute('INSERT INTO batches VALUES (1, 1, 50);');
      db.dispose();

      final oldFile = File('${tmpDir.path}/old_backup.pharmaos_backup')..writeAsStringSync('old');
      final newFile = File('${tmpDir.path}/new_backup.pharmaos_backup');

      final stats = await CompactBackupBuilder.buildCompactBackup(
        sourceDbFile: srcFile,
        targetFile: newFile,
      );
      expect(stats.usedCompactMode, isTrue);
      expect(stats.compressedBytes, greaterThan(0));
      expect(newFile.existsSync(), isTrue);

      final pruned = await CompactBackupBuilder.pruneOldBackupsInDirectory(
        tmpDir,
        keepFile: newFile,
      );
      expect(pruned, greaterThanOrEqualTo(1));
      expect(oldFile.existsSync(), isFalse);
      expect(newFile.existsSync(), isTrue);
    } finally {
      tmpDir.deleteSync(recursive: true);
    }
  });
}

