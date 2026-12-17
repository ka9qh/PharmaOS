// اختبار المحاكاة الشاملة كمالك صيدلية كبيرة — فحص كل الأقسام والربط المحاسبي والمخزني والورديات - PharmaOS
import 'dart:io';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/di/service_locator.dart';
import 'package:pharmaos/core/models/tenant_config.dart';
import 'package:pharmaos/core/security/audit_logger.dart';
import 'package:pharmaos/core/services/app_refresh_bus.dart';
import 'package:pharmaos/core/services/backup_service.dart';
import 'package:pharmaos/core/services/day_closing_service.dart';
import 'package:pharmaos/core/services/gemini_online_ai_service.dart';
import 'package:pharmaos/core/services/license_service.dart';
import 'package:pharmaos/core/services/report_export_service.dart';
import 'package:pharmaos/core/services/shift_manager_service.dart';
import 'package:pharmaos/core/services/stock_alert_service.dart';
import 'package:pharmaos/core/utils/smart_pricing_engine.dart';
import 'package:pharmaos/features/accounting/data/repositories/general_ledger_repository_impl.dart';
import 'package:pharmaos/features/cash_register/data/datasources/cash_register_datasource.dart';
import 'package:pharmaos/features/expenses/data/datasources/expenses_datasource.dart';
import 'package:pharmaos/features/inventory/data/datasources/inventory_datasource.dart';
import 'package:pharmaos/features/inventory/data/repositories/inventory_repository_impl.dart';
import 'package:pharmaos/features/messaging/data/messaging_service.dart';
import 'package:pharmaos/features/opening_balances/data/opening_balances_repository.dart';
import 'package:pharmaos/features/sales/data/datasources/sales_datasource.dart';
import 'package:pharmaos/features/sales/domain/entities/sales_entity.dart';
import 'package:pharmaos/features/settings/data/datasources/settings_datasource.dart';
import 'package:pharmaos/features/settings/data/repositories/settings_repository_impl.dart';
import 'package:pharmaos/features/stocktake/data/stocktake_repository.dart';
import 'package:pharmaos/features/suppliers/data/datasources/supplier_ledger_datasource.dart';
import 'package:pharmaos/features/suppliers/data/datasources/suppliers_datasource.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Full Large-Pharmacy Owner End-to-End Audit', () {
    late AppDatabase db;
    late GeneralLedgerRepositoryImpl glRepo;
    late StocktakeRepository stocktakeRepo;
    late OpeningBalancesRepository openingRepo;
    late SalesDataSourceImpl salesDs;
    late ExpensesDataSourceImpl expensesDs;
    late DayClosingService dayClosing;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      if (sl.isRegistered<AppDatabase>()) {
        await sl.unregister<AppDatabase>();
      }
      sl.registerSingleton<AppDatabase>(db);

      glRepo = GeneralLedgerRepositoryImpl(db);
      await glRepo.seedDefaultAccountsIfEmpty();
      stocktakeRepo = StocktakeRepository(db);
      openingRepo = OpeningBalancesRepository(db, glRepo);
      salesDs = SalesDataSourceImpl(db, glRepo);
      expensesDs = ExpensesDataSourceImpl(db, glRepo);

      final audit = AuditLogger(db);
      final invRepo = InventoryRepositoryImpl(InventoryDataSourceImpl(db, glRepo), audit);
      final settingsRepo = SettingsRepositoryImpl(dataSource: SettingsDataSource(db), auditLogger: audit);
      dayClosing = DayClosingService(db, StockAlertService(invRepo), ReportExportService(settingsRepo), BackupService());
    });

    tearDown(() async {
      if (sl.isRegistered<AppDatabase>()) {
        await sl.unregister<AppDatabase>();
      }
      await db.close();
    });

    test('Full lifecycle: Stocktake Edit + Multi-Expiry + Legacy Debts + Owner Capital + POS Sale & Expense + Live Drawer & Shift Preview', () async {
      // 1. Verify live Gemini model cascade contains NO deprecated 2.0/2.5 models
      expect(GeminiOnlineAiService.supportedModels.contains('gemini-3.8-flash'), isTrue);
      expect(GeminiOnlineAiService.supportedModels.contains('gemini-3.5-flash-lite'), isTrue);
      expect(GeminiOnlineAiService.supportedModels.any((m) => m.contains('2.5') || m.contains('2.0')), isFalse);

      // 2. Create real pharmacy user & medicine & customer & supplier
      await db.customStatement(
        "INSERT INTO users (username, password_hash, full_name, role, is_active) VALUES ('owner1', 'hash', 'د. عباد السويدي', 'owner', 1);",
      );
      await db.customStatement(
        "INSERT INTO medicines (sku, barcode, name_ar, name_en, medicine_type, qty_per_pack, qty_per_strip, selling_price, purchase_price) "
        "VALUES ('SKU-AUDIT-1', '629990001', 'أمول إكسترا', 'Amol Extra', 1, 2, 10, 100, 70);",
      );
      final medId = (await db.customSelect("SELECT id FROM medicines WHERE sku = 'SKU-AUDIT-1';").getSingle()).read<int>('id');

      // 3. Stocktake: add 2 batches (different expiry), EDIT row #1, update packaging, approve
      await stocktakeRepo.updateMedicinePackaging(medicineId: medId, qtyPerPack: 3, qtyPerStrip: 10);
      final sessionId = await stocktakeRepo.createDraftSession(type: 'opening', notes: 'جرد شامل لصيدلية كبيرة');
      await stocktakeRepo.upsertStocktakeItem(
        sessionId: sessionId,
        medicineId: medId,
        actualQtyPills: 30,
        unitCostPerPill: 70,
        sellingPricePerPill: 100,
        expiryDate: '2027-06-30',
      );
      await stocktakeRepo.upsertStocktakeItem(
        sessionId: sessionId,
        medicineId: medId,
        actualQtyPills: 60,
        unitCostPerPill: 75,
        sellingPricePerPill: 105,
        expiryDate: '2028-12-31',
      );
      var stkItems = await stocktakeRepo.getSessionItems(sessionId);
      expect(stkItems.length, 2);

      // Edit first stocktaked item (30 pills -> 60 pills @ 70 = 4,200)
      final firstItem = stkItems.firstWhere((e) => e.expiryDate == '2027-06-30');
      await stocktakeRepo.updateStocktakeItemById(
        itemId: firstItem.id,
        sessionId: sessionId,
        medicineId: medId,
        actualQtyPills: 60,
        unitCostPerPill: 70,
        sellingPricePerPill: 100,
        expiryDate: '2027-06-30',
      );
      final approvedInvCost = await stocktakeRepo.approveSession(sessionId);
      expect(approvedInvCost, (60 * 70) + (60 * 75)); // 4200 + 4500 = 8700

      // 4. Legacy balances + original invoice image attached + Owner Capital reconciliation
      await db.customStatement("INSERT INTO customers (name, phone) VALUES ('العميل خالد', '777123456');");
      await db.customStatement("INSERT INTO suppliers (name, contact_info) VALUES ('شركة الدواء اليمني', '777654321');");
      final custId = (await db.customSelect("SELECT id FROM customers WHERE name = 'العميل خالد';").getSingle()).read<int>('id');
      final suppId = (await db.customSelect("SELECT id FROM suppliers WHERE name = 'شركة الدواء اليمني';").getSingle()).read<int>('id');

      final fakeImg = '${Directory.systemTemp.path}${Platform.pathSeparator}audit_inv.jpg';
      await openingRepo.addLegacyBalance(
        partyType: 'customer',
        partyId: custId,
        partyName: 'العميل خالد',
        invoiceNumber: 'OLD-C-1',
        direction: 'debit_receivable',
        amount: 5000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-10',
        attachmentImagePath: fakeImg,
      );
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: suppId,
        partyName: 'شركة الدواء اليمني',
        invoiceNumber: null,
        direction: 'credit_payable',
        amount: 3000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-10',
      );

      final snap = await openingRepo.computeCapitalReconciliation(openingCash: 0);
      expect(snap.netCapital, 8700 + 5000 - 3000); // 10,700
      await openingRepo.postOpeningCapitalReconciliation(
        inventoryTotal: snap.inventoryTotal,
        customerReceivablesTotal: snap.customerReceivablesTotal,
        customerCreditsTotal: snap.customerCreditsTotal,
        supplierPayablesTotal: snap.supplierPayablesTotal,
        openingCash: 0,
      );
      expect(await openingRepo.getCurrentNetOwnerCapital(), 10700.0);

      // 5. POS Cash Sale (20 pills @ 100 = 2000, 10% discount = 200 => 1800 net cash, FEFO cost 20*70=1400) + Expense (300 cash)
      final busBefore = AppRefreshBus.version.value;
      await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'أمول إكسترا',
            quantity: 20,
            unitPrice: 100,
            unitName: 'حبة',
            conversionFactor: 1,
            selectedQuantity: 20,
          ),
        ],
        discount: 200,
        paymentMethod: 'نقدي',
      );
      await expensesDs.create(category: 'كهرباء ومياه', amount: 300, paymentMethod: 'نقدي');
      expect(AppRefreshBus.version.value, greaterThan(busBefore));

      final period = await dayClosing.computeCurrentPeriodSummary();
      expect(period.totalSales, 1800.0);
      expect(period.costOfGoodsSold, 1400.0);
      expect(period.totalExpenses, 300.0);
      expect(period.netProfit, 100.0); // 1800 - 1400 - 300
      expect(period.cashInDrawer, 1500.0); // 1800 - 300

      // 6. Future-clock immunity test on ShiftStartDialog / ShiftManagerService.getOpeningPreview
      // Poisoned old row #1 with TOMORROW timestamp and 0 cash, followed by real latest row #2 with 1500 cash
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      await db.into(db.dayClosings).insert(DayClosingsCompanion.insert(
        date: tomorrow,
        periodStart: DateTime.now(),
        totalSales: 0,
        totalReturns: 0,
        totalExpenses: 0,
        totalVendorPayments: 0,
        costOfGoodsSold: 0,
        netProfit: 0,
        cashInDrawer: 0,
        createdAt: drift.Value(tomorrow),
      ));
      await db.into(db.dayClosings).insert(DayClosingsCompanion.insert(
        date: DateTime.now(),
        periodStart: DateTime.now().subtract(const Duration(hours: 2)),
        totalSales: 1800,
        totalReturns: 0,
        totalExpenses: 300,
        totalVendorPayments: 0,
        costOfGoodsSold: 1400,
        netProfit: 100,
        cashInDrawer: 1500,
        createdAt: drift.Value(DateTime.now()),
      ));

      final openingPreview = await ShiftManagerService.getOpeningPreview();
      expect(openingPreview.previousClosingCash, 1500.0); // MUST pick row #2 (id DESC), NOT poisoned future row #1!
      expect(openingPreview.previousClosingSales, 1800.0);
      expect(openingPreview.previousClosingProfit, 100.0);
      expect(openingPreview.expectedCashInDrawer, 1500.0);
      expect(openingPreview.defaultCashierName, 'د. عباد السويدي'); // Real user, NOT placeholder!

      final workers = await ShiftManagerService.getAvailableWorkers();
      expect(workers.first.workerName, 'د. عباد السويدي'); // Real user fallback!

      // 7. SmartPricingEngine & Messaging check
      expect(SmartPricingEngine.calculateSellingPrice(cost: 500, marginPct: 20), 600.0);
      expect(WhatsAppUrlMessagingProvider.normalizeYemeniPhone('777123456'), '967777123456');
    });

    test('Same-day shift persistence, empty-closing immunity & real cash drawer consistency (399.36 YER regression)', () async {
      // Clear any active shift state
      ShiftManagerService.activeShiftNotifier.value = null;
      SharedPreferences.setMockInitialValues({});

      // 1. Seed medicine + batch + cash sale of 399.36 earlier today
      await db.customStatement(
        "INSERT INTO medicines (sku, barcode, name_ar, name_en, medicine_type, qty_per_pack, qty_per_strip, selling_price, purchase_price) "
        "VALUES ('SKU-CASH-1', '629990002', 'أمول إكسترا', 'Amol Extra', 1, 1, 10, 39.936, 33.28);",
      );
      final medId = (await db.customSelect("SELECT id FROM medicines WHERE sku = 'SKU-CASH-1';").getSingle()).read<int>('id');
      final saleTime = DateTime.now().subtract(const Duration(minutes: 20));
      await db.into(db.sales).insert(SalesCompanion.insert(
        invoiceNumber: 'INV-20261217-0001',
        totalAmount: 399.36,
        paymentMethod: const drift.Value('نقدي'),
        status: const drift.Value('completed'),
        createdAt: drift.Value(saleTime),
      ));

      // 2. Real closing (#1) with 399.36 in drawer, followed by an accidental empty zero-cash closing (#2)
      await db.into(db.dayClosings).insert(DayClosingsCompanion.insert(
        date: saleTime.add(const Duration(minutes: 2)),
        periodStart: saleTime.subtract(const Duration(minutes: 10)),
        totalSales: 399.36,
        totalReturns: 0,
        totalExpenses: 0,
        totalVendorPayments: 0,
        costOfGoodsSold: 332.8,
        netProfit: 66.56,
        cashInDrawer: 399.36,
        createdAt: drift.Value(saleTime.add(const Duration(minutes: 2))),
      ));
      await db.into(db.dayClosings).insert(DayClosingsCompanion.insert(
        date: saleTime.add(const Duration(minutes: 10)),
        periodStart: saleTime.add(const Duration(minutes: 5)),
        totalSales: 0,
        totalReturns: 0,
        totalExpenses: 0,
        totalVendorPayments: 0,
        costOfGoodsSold: 0,
        netProfit: 0,
        cashInDrawer: 0,
        createdAt: drift.Value(saleTime.add(const Duration(minutes: 10))),
      ));

      // Opening preview & drawer balance MUST skip the empty zero closing and show 399.36!
      final preview = await ShiftManagerService.getOpeningPreview();
      expect(preview.previousClosingCash, 399.36);
      expect(preview.previousClosingSales, 399.36);
      expect(preview.expectedCashInDrawer, 399.36);
      expect(await ShiftManagerService.calculateSystemDrawerBalance(), 399.36);

      // 3. Simulate an active shift started today with stale 0 opening cash (before fix)
      final staleShift = await ShiftManagerService.startNewShift(
        expectedOpeningCash: 0.0,
        countedOpeningCash: 0.0,
        cashierName: 'مدير النظام',
        customStartTime: saleTime.add(const Duration(minutes: 12)),
      );
      expect(staleShift.countedOpeningCash, 0.0);

      // Same-day auto-resume MUST detect same day AND auto-heal opening cash to 399.36!
      final resumed = await ShiftManagerService.getOrAutoResumeTodayShift();
      expect(resumed, isNotNull);
      expect(resumed!.countedOpeningCash, 399.36);

      final liveStats = await ShiftManagerService.calculateLiveShiftStats();
      expect(liveStats.expectedCashInDrawer, 399.36);

      final todayStats = await ShiftManagerService.calculateTodayFullStats();
      expect(todayStats.totalCashSales, 399.36);
      expect(todayStats.expectedCashInDrawer, 399.36);

      // Cash drawer full-day movements list MUST include INV-20261217-0001 (+399.36)
      final cashDs = CashRegisterDataSourceImpl(db);
      final fullDayTxs = await cashDs.getTransactions(walletId: null, fullDay: true);
      expect(fullDayTxs.any((t) => t.description.contains('INV-20261217-0001') && t.amount == 399.36), isTrue);

      // 4. Simulate an active shift from YESTERDAY -> MUST NOT silently resume as today
      final yesterdayShift = await ShiftManagerService.startNewShift(
        expectedOpeningCash: 399.36,
        countedOpeningCash: 399.36,
        cashierName: 'مدير النظام',
        customStartTime: DateTime.now().subtract(const Duration(days: 1)),
      );
      expect(ShiftManagerService.isSameCalendarDay(yesterdayShift.startTime, DateTime.now()), isFalse);
      final shouldBeNull = await ShiftManagerService.getOrAutoResumeTodayShift();
      expect(shouldBeNull, isNull);
      expect(medId, greaterThan(0));
    });

    test('Grouped supplier statement summary, net balance accuracy & synchronized payment settlement receipt', () async {
      await db.customStatement("INSERT INTO suppliers (name, contact_info) VALUES ('مؤسسة أبو أمين للأدوية', '777111222');");
      final supId = (await db.customSelect("SELECT id FROM suppliers WHERE name = 'مؤسسة أبو أمين للأدوية';").getSingle()).read<int>('id');

      // Import multi-line statement (charges 756,463 - prior credits 270,000 = 486,463 net!)
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'مؤسسة أبو أمين للأدوية',
        invoiceNumber: '3100',
        direction: 'credit_payable',
        amount: 506463,
        currencyCode: 'YER_OLD',
        docDate: '2026-09-01',
        docType: 'فاتورة مبيعات آجل',
        notes: 'فاتورة 3100',
      );
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'مؤسسة أبو أمين للأدوية',
        invoiceNumber: '3469',
        direction: 'credit_payable',
        amount: 250000,
        currencyCode: 'YER_OLD',
        docDate: '2026-10-01',
        docType: 'فاتورة مبيعات آجل',
        notes: 'فاتورة 3469',
      );
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'مؤسسة أبو أمين للأدوية',
        invoiceNumber: '8479',
        direction: 'debit_receivable',
        amount: 270000,
        currencyCode: 'YER_OLD',
        docDate: '2026-11-01',
        docType: 'سند قبض نقدي',
        notes: 'دفعة من الحساب',
      );

      // 1. Grouped summary MUST show ONE supplier card with NET 486,463 (NOT 756,463!)
      final summariesBefore = await openingRepo.getPartyDebtSummaries(partyType: 'supplier');
      expect(summariesBefore.length, 1);
      expect(summariesBefore.first.legacyLinesCount, 3);
      expect(summariesBefore.first.remainingBalance, 486463.0);

      // 2. Supplier Ledger & Pharmacy Debts MUST be 100% synced BEFORE settlement
      final ledgerDs = SupplierLedgerDataSource(db);
      final supsDs = SuppliersDataSourceImpl(db, glRepo);
      final ledgerBefore = await ledgerDs.getSupplierLedger(supId);
      expect(ledgerBefore.length, 3);
      expect(ledgerBefore.last.balance, 486463.0);
      final phDebtsBefore = await supsDs.getPharmacyDebts();
      expect(phDebtsBefore.first['remainingDebt'], 486463.0);

      // 3. Pay 86,463 via settlePartyDebt -> creates official voucher PAY-SUP-1 & reduces remaining to 400,000 everywhere!
      final receipt = await openingRepo.settlePartyDebt(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'مؤسسة أبو أمين للأدوية',
        amount: 86463,
        paymentMethod: 'تمويل المدير',
        referenceInvoiceNo: '3100',
        notes: 'دفعة أولى من كشف الحساب',
      );
      expect(receipt.voucherNumber, startsWith('PAY-SUP-'));
      expect(receipt.previousBalance, 486463.0);
      expect(receipt.paidAmount, 86463.0);
      expect(receipt.newRemainingBalance, 400000.0);

      final summariesAfter = await openingRepo.getPartyDebtSummaries(partyType: 'supplier');
      expect(summariesAfter.first.remainingBalance, 400000.0);
      expect(summariesAfter.first.vouchersPaidTotal, 86463.0);

      final fullStmt = await openingRepo.getFullPartyStatement(partyType: 'supplier', partyId: supId);
      expect(fullStmt.any((l) => l.docNumber == receipt.voucherNumber && l.source == 'payment'), isTrue);
      expect(fullStmt.last.runningBalance, 400000.0);

      final ledgerAfter = await ledgerDs.getSupplierLedger(supId);
      expect(ledgerAfter.last.balance, 400000.0);

      final phDebtsAfter = await supsDs.getPharmacyDebts();
      expect(phDebtsAfter.first['remainingDebt'], 400000.0);
    });

    test('Triple-redundant license persistence survives SharedPreferences wipe on old laptops', () async {
      LicenseService.clearMemoryCacheForTesting();
      SharedPreferences.setMockInitialValues({});

      // 1. Activate once & save across SharedPreferences + Vault + SQLite licenses table
      const activated = TenantConfig(
        pharmacyId: '7',
        pharmacyName: 'صيدلية الأمل',
        licenseKey: 'PHARMAOS-SINGLE-TEST-9999',
        branchId: '7',
        branchName: 'الفرع الرئيسي',
        deviceId: 'WMIC-OLD-LAPTOP-2GB',
        isActivated: true,
        pausedByAdmin: false,
      );
      await LicenseService.saveTenantConfig(activated);

      // Verify stored in SQLite licenses table
      final dbLic = await db.select(db.licenses).get();
      expect(dbLic.length, 1);
      expect(dbLic.first.licenseKey, 'PHARMAOS-SINGLE-TEST-9999');

      // 2. Simulate SharedPreferences wipe/corruption on old 2GB RAM laptop + app restart
      SharedPreferences.setMockInitialValues({});
      LicenseService.clearMemoryCacheForTesting();

      // 3. System MUST automatically recover activation without showing activation screen again!
      final restored = await LicenseService.getTenantConfig();
      expect(restored.isActivated, isTrue);
      expect(restored.licenseKey, 'PHARMAOS-SINGLE-TEST-9999');
      expect(restored.pharmacyName, 'صيدلية الأمل');
      expect(await LicenseService.isLicenseValid(), isTrue);

      // 4. Only if admin pauses it should isLicenseValid() return false
      await LicenseService.saveTenantConfig(restored.copyWith(pausedByAdmin: true));
      expect(await LicenseService.isLicenseValid(), isFalse);
    });
  });
}
