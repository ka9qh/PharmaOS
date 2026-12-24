import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/di/service_locator.dart';
import 'package:pharmaos/features/accounting/data/repositories/general_ledger_repository_impl.dart';

void main() {
  test('Reset and seed default accounts on in-memory database', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await sl.reset();
    sl.registerSingleton<AppDatabase>(db);

    await db.delete(db.medicines).go();
    await db.delete(db.journalEntryLines).go();
    await db.delete(db.journalEntries).go();
    await db.delete(db.accounts).go();

    final glRepo = GeneralLedgerRepositoryImpl(db);
    await glRepo.seedDefaultAccountsIfEmpty();

    await db.into(db.medicines).insert(
          MedicinesCompanion.insert(
            sku: 'SEED-001',
            barcode: '6280000001',
            nameAr: 'بنادول إكسترا',
            purchasePrice: 400,
            sellingPrice: 600,
          ),
        );

    final medsCount = await db.select(db.medicines).get();
    final accountsCount = await db.select(db.accounts).get();
    expect(medsCount.length, 1);
    expect(accountsCount.length, greaterThanOrEqualTo(5));

    await db.close();
  });
}
