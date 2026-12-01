import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:pharmaos/core/models/live_remote_models.dart';
import 'package:pharmaos/core/services/cloud_sync_service.dart';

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
}

