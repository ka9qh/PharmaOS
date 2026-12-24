import 'dart:io';
import 'package:drift/native.dart';
import 'package:pharmaos/core/database/app_database.dart';

void main() async {
  final file = File('data/pharmaos_dev.db');
  if (!file.existsSync()) {
    print('DB not found at ${file.path}');
    return;
  }
  final db = AppDatabase.forTesting(NativeDatabase(file));
  try {
    final count = await db.select(db.medicines).get();
    print('Total medicines: ${count.length}');
  } finally {
    await db.close();
  }
}
