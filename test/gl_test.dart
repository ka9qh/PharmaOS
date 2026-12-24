import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/di/service_locator.dart';
import 'package:pharmaos/features/accounting/data/repositories/general_ledger_repository_impl.dart';
import 'package:pharmaos/features/accounting/domain/repositories/general_ledger_repository.dart';

void main() {
  test('Test GL entries on in-memory database', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await sl.reset();
    sl.registerSingleton<AppDatabase>(db);
    final glRepo = GeneralLedgerRepositoryImpl(db);
    sl.registerSingleton<GeneralLedgerRepository>(glRepo);

    await glRepo.seedDefaultAccountsIfEmpty();
    final entries = await sl<GeneralLedgerRepository>().getJournalEntries();
    final accounts = await glRepo.getAllAccounts();
    expect(accounts.isNotEmpty, isTrue);
    expect(entries, isA<List>());

    await db.close();
  });
}
