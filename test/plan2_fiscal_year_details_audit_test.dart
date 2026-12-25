import 'dart:io';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/di/service_locator.dart';
import 'package:pharmaos/core/security/password_hasher.dart';
import 'package:pharmaos/core/security/role_guard.dart';
import 'package:pharmaos/features/accounting/data/repositories/general_ledger_repository_impl.dart';
import 'package:pharmaos/features/fiscal_year/data/fiscal_year_closing_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Plan 2 — Enhanced Fiscal Year Review, Deficits, Expiry & Custom Rollover Options', () {
    late AppDatabase db;
    late FiscalYearClosingService service;
    late Directory tempRoot;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await sl.reset();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      sl.registerSingleton<AppDatabase>(db);
      final gl = GeneralLedgerRepositoryImpl(db);
      await gl.seedDefaultAccountsIfEmpty();
      service = FiscalYearClosingService(db, gl);
      tempRoot = await Directory.systemTemp.createTemp('pharmaos_plan2_test_');
    });

    tearDown(() async {
      await db.close();
      await sl.reset();
      try {
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      } catch (_) {}
    });

    test('Preview computes deficits, expired vs healthy stock, wallets, parties & rollover applies custom options to 3101', () async {
      final adminId = await db.into(db.users).insert(
        UsersCompanion.insert(
          fullName: 'المدير العام',
          username: 'fy_admin',
          passwordHash: PasswordHasher.hash('admin999'),
          role: 'owner',
        ),
      );

      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'SKU-FY-001',
          barcode: 'BC-FY-001',
          nameAr: 'دواء مراجعة سنوية',
          nameEn: const drift.Value('Annual Review Drug'),
          purchasePrice: 200.0,
          sellingPrice: 500.0,
        ),
      );

      // دفعة صالحة (تنتهي 2028) = 10 × 200 = 2,000 + دفعة منتهية (2026-06) = 5 × 100 = 500
      await db.into(db.batches).insert(
        BatchesCompanion.insert(
          medicineId: medId,
          batchNumber: const drift.Value('GOOD-2028'),
          expiryDate: drift.Value(DateTime(2028, 6, 1)),
          quantity: 10,
          purchasePrice: 200.0,
        ),
      );
      await db.into(db.batches).insert(
        BatchesCompanion.insert(
          medicineId: medId,
          batchNumber: const drift.Value('EXP-2026'),
          expiryDate: drift.Value(DateTime(2026, 6, 1)),
          quantity: 5,
          purchasePrice: 100.0,
        ),
      );

      // فاتورة بيع في 2026 بقيمة 20,000 وخصم 1,000
      await db.into(db.sales).insert(
        SalesCompanion.insert(
          invoiceNumber: 'INV-FY-2026-1',
          totalAmount: 20000.0,
          discount: const drift.Value(1000.0),
          paymentMethod: const drift.Value('نقدي'),
          status: const drift.Value('completed'),
          cashierId: drift.Value(adminId),
          createdAt: drift.Value(DateTime(2026, 7, 15)),
        ),
      );

      // مصروف إيجار 3,000 + تسوية عجز وردية 750 + تصفير درج 5,000 (يجب استثناء تصفير الدرج من المصروفات!)
      await db.into(db.expenses).insert(
        ExpensesCompanion.insert(
          category: 'إيجار المحل',
          amount: 3000.0,
          createdAt: drift.Value(DateTime(2026, 8, 1)),
        ),
      );
      await db.into(db.expenses).insert(
        ExpensesCompanion.insert(
          category: 'تسوية عجز وردية',
          amount: 750.0,
          createdAt: drift.Value(DateTime(2026, 8, 10)),
        ),
      );
      await db.into(db.expenses).insert(
        ExpensesCompanion.insert(
          category: 'تصفير الدرج وتوريد للخزنة',
          amount: 5000.0,
          createdAt: drift.Value(DateTime(2026, 8, 11)),
        ),
      );

      // فحص المعاينة الشاملة
      final preview = await service.previewClosing(yearCode: '2026');
      expect(preview.salesInvoicesCount, 1);
      expect(preview.totalDiscountsGiven, 1000.0);
      expect(preview.shiftShortagesCount, 1);
      expect(preview.shiftShortagesTotal, 750.0);
      expect(preview.expiredBatchesCount, 1);
      expect(preview.expiredInventoryValue, 500.0);
      expect(preview.balanceSheet.inventoryCostValue, 2500.0);
      expect(preview.healthyInventoryCostValue, 2000.0);
      expect(preview.expensesByCategory.length, 2); // إيجار + عجز (بدون تصفير الدرج!)

      // تنفيذ الإقفال والترحيل بخيارات مخصصة (ترحيل لـ 3101 + تسمية مخصصة + ملاحظة مدقق)
      final fakeBackup = File(p.join(tempRoot.path, 'fy_2026_backup.pharmaos_backup'));
      await fakeBackup.writeAsString('VALID_BACKUP_DATA');

      final res = await service.closeAndRolloverFiscalYear(
        yearCode: '2026',
        actingUserId: adminId,
        actingRole: AppRole.owner,
        adminPassword: 'admin999',
        requireAdminPassword: true,
        backupProvider: () async => fakeBackup.path,
        options: const FiscalYearRolloverOptions(
          nextYearLabel: 'العام التجاري 2027',
          profitTarget: FiscalYearProfitTarget.ownerCapital3101,
          notes: 'مراجعة نهائية معتمدة بدون فروقات',
        ),
      );

      expect(res.closedYear.isClosed, isTrue);
      expect(res.newOpenYear.yearCode, '2027');
      expect(res.newOpenYear.label, 'العام التجاري 2027');

      final deficitsJson = res.snapshot.details['deficits_and_expiry'] as Map<String, dynamic>;
      expect((deficitsJson['shift_shortages_total'] as num).toDouble(), 750.0);
      expect((deficitsJson['expired_inventory_value'] as num).toDouble(), 500.0);

      final optsJson = res.snapshot.details['rollover_options'] as Map<String, dynamic>;
      expect(optsJson['profit_target_code'], '3101');
      expect(optsJson['next_year_label'], 'العام التجاري 2027');
      expect(optsJson['notes'], 'مراجعة نهائية معتمدة بدون فروقات');
    });
  });
}
