import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/di/service_locator.dart';

void main() {
  test('Check DB schema and active medicines query (in-memory)', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await sl.reset();
    sl.registerSingleton<AppDatabase>(db);

    await db.into(db.medicines).insert(
          MedicinesCompanion.insert(
            sku: 'CHK-001',
            barcode: '6289999001',
            nameAr: 'أموكسيسيلين 500',
            purchasePrice: 500,
            sellingPrice: 750,
          ),
        );

    final allMedicines = await db.select(db.medicines).get();
    expect(allMedicines.length, 1);
    expect(allMedicines.first.isActive, isTrue);

    await db.close();
  });
}
