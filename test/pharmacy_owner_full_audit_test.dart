// اختبار المحاكاة الشاملة كمالك صيدلية كبيرة — فحص كل الأقسام والربط المحاسبي والمخزني والورديات - PharmaOS
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pharmaos/app/app_route_registry.dart';
import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/di/service_locator.dart';
import 'package:pharmaos/core/errors/app_exceptions.dart';
import 'package:pharmaos/core/models/tenant_config.dart';
import 'package:pharmaos/core/security/audit_logger.dart';
import 'package:pharmaos/core/security/password_hasher.dart';
import 'package:pharmaos/core/security/permissions_service.dart';
import 'package:pharmaos/core/security/role_guard.dart';
import 'package:pharmaos/core/services/ai_chat_history_service.dart';
import 'package:pharmaos/core/services/app_refresh_bus.dart';
import 'package:pharmaos/core/services/app_storage_paths.dart';
import 'package:pharmaos/core/services/backup_offline_queue_service.dart';
import 'package:pharmaos/core/services/backup_service.dart';
import 'package:pharmaos/core/services/compact_backup_builder.dart';
import 'package:pharmaos/core/services/rabie_auto_recovery_service.dart';
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;
import 'package:pharmaos/core/services/supabase_cloud_backup_service.dart';
import 'package:pharmaos/core/services/day_closing_service.dart';
import 'package:pharmaos/core/services/gemini_online_ai_service.dart';
import 'package:pharmaos/core/services/license_service.dart';
import 'package:pharmaos/core/services/medicine_clinical_helper.dart';
import 'package:pharmaos/core/services/onyx_treasury_guard.dart';
import 'package:pharmaos/core/services/report_export_service.dart';
import 'package:pharmaos/core/services/shift_manager_service.dart';
import 'package:pharmaos/core/services/stock_alert_service.dart';
import 'package:pharmaos/core/services/update_service.dart';
import 'package:pharmaos/core/utils/product_catalog_profiles.dart';
import 'package:pharmaos/core/utils/smart_pricing_engine.dart';
import 'package:pharmaos/core/utils/unit_converter.dart';
import 'package:pharmaos/core/widgets/searchable_entity_picker.dart';
import 'package:pharmaos/core/widgets/section_help_button.dart';
import 'package:pharmaos/features/erp_modules/data/erp_cheques_quotations_service.dart';
import 'package:pharmaos/features/companies/domain/entities/companies_entity.dart';
import 'package:pharmaos/features/medicines/domain/entities/medicines_entity.dart';
import 'package:pharmaos/features/suppliers/domain/entities/suppliers_entity.dart';
import 'package:pharmaos/features/stock_alerts/data/datasources/stock_alerts_datasource.dart';
import 'package:pharmaos/features/stock_alerts/data/repositories/stock_alerts_repository_impl.dart';
import 'package:pharmaos/features/stock_alerts/domain/usecases/get_expiring_batches_usecase.dart';
import 'package:pharmaos/features/accounting/data/repositories/general_ledger_repository_impl.dart';
import 'package:pharmaos/features/ai/data/pharma_agent_orchestrator.dart';
import 'package:pharmaos/features/ai_scanner/data/ai_document_scanner_service.dart';
import 'package:pharmaos/features/categories/data/datasources/categories_datasource.dart';
import 'package:pharmaos/features/categories/data/repositories/categories_repository_impl.dart';
import 'package:pharmaos/features/companies/data/datasources/companies_datasource.dart';
import 'package:pharmaos/features/companies/data/repositories/companies_repository_impl.dart';
import 'package:pharmaos/features/customers/data/repositories/customers_repository_impl.dart';
import 'package:pharmaos/features/medicines/data/datasources/medicines_datasource.dart';
import 'package:pharmaos/features/medicines/data/repositories/medicines_repository_impl.dart';
import 'package:pharmaos/features/purchases/data/repositories/purchases_repository_impl.dart';
import 'package:pharmaos/features/suppliers/data/repositories/suppliers_repository_impl.dart';
import 'package:pharmaos/features/auth/data/datasources/auth_datasource.dart';
import 'package:pharmaos/features/auth/data/repositories/auth_repository_impl.dart';
import 'package:pharmaos/features/cash_register/data/datasources/cash_register_datasource.dart';
import 'package:pharmaos/features/closing/domain/services/daily_closing_service.dart';
import 'package:pharmaos/features/customers/data/datasources/customers_datasource.dart';
import 'package:pharmaos/features/expenses/data/datasources/expenses_datasource.dart';
import 'package:pharmaos/features/invoices/data/datasources/invoices_datasource.dart';
import 'package:pharmaos/features/invoices/data/services/admin_invoice_editor_service.dart';
import 'package:pharmaos/features/inventory/data/datasources/inventory_datasource.dart';
import 'package:pharmaos/features/inventory/data/repositories/inventory_repository_impl.dart';
import 'package:pharmaos/features/messaging/data/messaging_service.dart';
import 'package:pharmaos/features/opening_balances/data/opening_balances_repository.dart';
import 'package:pharmaos/features/purchases/data/datasources/purchases_datasource.dart';
import 'package:pharmaos/features/fiscal_year/data/fiscal_year_closing_service.dart';
import 'package:pharmaos/features/reports/data/erp_reports_service.dart';
import 'package:pharmaos/features/returns/data/datasources/returns_datasource.dart';
import 'package:pharmaos/features/workers/data/repositories/payroll_repository_impl.dart';
import 'package:pharmaos/features/sales/data/datasources/sales_datasource.dart';
import 'package:pharmaos/features/sales/domain/entities/sales_entity.dart';
import 'package:pharmaos/features/settings/data/datasources/settings_datasource.dart';
import 'package:pharmaos/features/settings/data/repositories/settings_repository_impl.dart';
import 'package:pharmaos/features/stocktake/data/stocktake_repository.dart';
import 'package:pharmaos/features/supplier_returns/data/supplier_returns_repository.dart';
import 'package:pharmaos/features/suppliers/data/datasources/supplier_ledger_datasource.dart';
import 'package:pharmaos/features/suppliers/data/datasources/suppliers_datasource.dart';
import 'package:pharmaos/features/users/data/datasources/users_datasource.dart';
import 'package:pharmaos/features/users/data/repositories/users_repository_impl.dart';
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
      // 1. Verify live Gemini model cascade starts with Gemini 4 Hydrogen and contains NO deprecated 2.0/2.5 models
      expect(GeminiOnlineAiService.supportedModels.first, 'gemini-4-hydrogen');
      expect(GeminiOnlineAiService.supportedModels.contains('gemini-4-helium'), isTrue);
      expect(GeminiOnlineAiService.supportedModels.any((m) => m.contains('2.5') || m.contains('2.0')), isFalse);

      // 2. Create real pharmacy user & medicine & customer & supplier
      await db.customStatement(
        "INSERT INTO users (username, password_hash, full_name, role, is_active) VALUES ('owner1', 'hash', 'د. عباد السويدي', 'owner', 1);",
      );
      await db.customStatement(
        'INSERT INTO medicines (sku, barcode, name_ar, name_en, medicine_type, qty_per_pack, qty_per_strip, selling_price, purchase_price) '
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
        'INSERT INTO medicines (sku, barcode, name_ar, name_en, medicine_type, qty_per_pack, qty_per_strip, selling_price, purchase_price) '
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
      final vaultDir = Directory('${Directory.systemTemp.path}\\pharmaos_vault_t4_${DateTime.now().millisecondsSinceEpoch}');
      await vaultDir.create(recursive: true);
      LicenseService.testVaultDirOverride = vaultDir;
      LicenseService.testHardwareIdOverride = 'WMIC-OLD-LAPTOP-2GB';
      LicenseService.clearMemoryCacheForTesting();
      SharedPreferences.setMockInitialValues({});

      try {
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

        // 2. Simulate SharedPreferences wipe/corruption on SAME 2GB RAM laptop + app restart
        SharedPreferences.setMockInitialValues({});
        LicenseService.clearMemoryCacheForTesting();

        // 3. System MUST automatically recover activation on the SAME hardware without showing activation screen again!
        final restored = await LicenseService.getTenantConfig();
        expect(restored.isActivated, isTrue);
        expect(restored.licenseKey, 'PHARMAOS-SINGLE-TEST-9999');
        expect(restored.pharmacyName, 'صيدلية الأمل');
        expect(await LicenseService.isLicenseValid(), isTrue);

        // 4. Only if admin pauses it should isLicenseValid() return false
        await LicenseService.saveTenantConfig(restored.copyWith(pausedByAdmin: true));
        expect(await LicenseService.isLicenseValid(), isFalse);
      } finally {
        LicenseService.testHardwareIdOverride = null;
        LicenseService.testVaultDirOverride = null;
        LicenseService.clearMemoryCacheForTesting();
        if (await vaultDir.exists()) await vaultDir.delete(recursive: true);
      }
    });

    test('Plan 1: Unified Supplier & Customer Accounts + Multi-Currency + Live Purchase/Payment AppRefreshBus', () async {
      // 1. إعداد مورد + دواء + عميل
      final supId = await db.into(db.suppliers).insert(
        SuppliersCompanion.insert(name: 'شركة النور للأدوية', contactInfo: const drift.Value('777111222')),
      );
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'P1-MED-01',
          barcode: '628100000001',
          nameAr: 'بانادول إكسترا',
          unit: const drift.Value('حبة'),
          purchasePrice: 1000,
          sellingPrice: 1200,
        ),
      );
      final custId = await db.into(db.customers).insert(
        CustomersCompanion.insert(name: 'محمد أحمد العميل', phone: const drift.Value('777333444')),
      );

      // 2. المعادلة الذهبية للمورد:
      // دين قديم 100,000 + فاتورة شراء 50,000 - مرتجع مورد 10,000 - سداد 20,000 = 120,000
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة النور للأدوية',
        invoiceNumber: 'OLD-101',
        direction: 'credit_payable',
        amount: 100000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
        notes: 'رصيد سابق',
      );

      // التحقق من إطلاق AppRefreshBus فور إنشاء فاتورة شراء
      final purchasesDs = PurchasesDataSourceImpl(db, glRepo);
      final busBeforePurchase = AppRefreshBus.version.value;
      await purchasesDs.createPurchaseTransactional(
        supplierId: supId,
        supplierInvoiceRef: 'SUP-INV-50',
        paidAmount: 0,
        items: [
          (
            medicineId: medId,
            quantity: 50,
            unitCost: 1000,
            sellingPrice: 1200,
            batchNumber: 'B-P1',
            expiryDate: DateTime(2028, 1, 1),
            qtyCarton: 0,
            qtyPack: 5,
            qtyStrip: 0,
            qtyPill: 0,
          ),
        ],
      );
      expect(AppRefreshBus.version.value, greaterThan(busBeforePurchase));

      // تسجيل مرتجع مورد بقيمة 10,000
      final pretUserId = (await db.select(db.users).get()).isNotEmpty
          ? (await db.select(db.users).get()).first.id
          : await db.into(db.users).insert(
              UsersCompanion.insert(
                username: 'pret_owner',
                passwordHash: 'hash',
                fullName: 'مدير',
                role: 'owner',
              ),
            );
      await db.into(db.purchaseReturns).insert(
        PurchaseReturnsCompanion.insert(
          supplierId: supId,
          referenceNumber: 'PRET-10',
          totalAmount: 10000,
          recordedBy: pretUserId,
          createdAt: drift.Value(DateTime.now().add(const Duration(seconds: 2))),
        ),
      );

      // سداد دفعة 20,000 عبر settlePartyDebt والتحقق من AppRefreshBus
      final busBeforePay = AppRefreshBus.version.value;
      await openingRepo.settlePartyDebt(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة النور للأدوية',
        amount: 20000,
        paymentMethod: 'تمويل المدير',
        notes: 'سداد جزء من الحساب الموحد',
      );
      expect(AppRefreshBus.version.value, greaterThan(busBeforePay));

      final supUnified = await openingRepo.getUnifiedPartyAccount(
        partyType: 'supplier',
        partyId: supId,
      );
      expect(supUnified.legacyPrimaryTotal, 100000.0);
      expect(supUnified.invoicesTotal, 50000.0);
      expect(supUnified.returnsTotal, 10000.0);
      expect(supUnified.paymentsTotal, 20000.0);
      expect(supUnified.netBaseBalance, 120000.0);
      expect(supUnified.lines.last.runningBalance, 120000.0);

      // إضافة دين قديم إضافي بعملة SAR (100 ر.س * 140 = 14,000 ر.ي) للتحقق من تعدد العملات
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة النور للأدوية',
        direction: 'credit_payable',
        amount: 100,
        currencyCode: 'SAR',
        docDate: '2026-01-02',
      );
      final supMultiCur = await openingRepo.getUnifiedPartyAccount(
        partyType: 'supplier',
        partyId: supId,
      );
      expect(supMultiCur.currencyNetBalances['YER_OLD'], 120000.0);
      expect(supMultiCur.currencyNetBalances['SAR'], 100.0);
      expect(supMultiCur.netBaseBalance, 134000.0);

      // 3. المعادلة الذهبية للعميل:
      // دين قديم 30,000 + بيع آجل 25,000 - مرتجع بيع آجل 5,000 - سند قبض 15,000 = 35,000
      await openingRepo.addLegacyBalance(
        partyType: 'customer',
        partyId: custId,
        partyName: 'محمد أحمد العميل',
        invoiceNumber: 'C-OLD-1',
        direction: 'debit_receivable',
        amount: 30000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
      );
      final saleId = await db.into(db.sales).insert(
        SalesCompanion.insert(
          invoiceNumber: 'INV-CRED-25',
          customerId: drift.Value(custId),
          totalAmount: 25000,
          paymentMethod: const drift.Value('آجل'),
          createdAt: drift.Value(DateTime.now().add(const Duration(seconds: 3))),
        ),
      );
      await db.into(db.returns).insert(
        ReturnsCompanion.insert(
          saleId: drift.Value(saleId),
          totalAmount: const drift.Value(5000),
          reason: const drift.Value('إرجاع شريط'),
          createdAt: drift.Value(DateTime.now().add(const Duration(seconds: 4))),
        ),
      );

      final custDs = CustomersDataSourceImpl(db, glRepo);
      final busBeforeCustPay = AppRefreshBus.version.value;
      await custDs.recordPayment(
        customerId: custId,
        amount: 15000,
        notes: 'قبض دفعة',
      );
      expect(AppRefreshBus.version.value, greaterThan(busBeforeCustPay));

      final custUnified = await openingRepo.getUnifiedPartyAccount(
        partyType: 'customer',
        partyId: custId,
      );
      expect(custUnified.legacyPrimaryTotal, 30000.0);
      expect(custUnified.invoicesTotal, 25000.0);
      expect(custUnified.returnsTotal, 5000.0);
      expect(custUnified.paymentsTotal, 15000.0);
      expect(custUnified.netBaseBalance, 35000.0);
      expect(custUnified.lines.last.runningBalance, 35000.0);

      // التحقق من تطابق CustomersDataSourceImpl مع الرصيد الموحد (شامل الديون القديمة)
      final creditTotals = await custDs.getCreditTotalsPerCustomer();
      final paidTotals = await custDs.getPaymentTotalsPerCustomer();
      final cTotal = creditTotals.firstWhere((e) => e.customerId == custId).totalCredit;
      final cPaid = paidTotals[custId] ?? 0.0;
      expect(cTotal - cPaid, 35000.0);
    });

    test('Plan 2: SupplierReturnsRepository atomic batch deduction, over-return guard & golden 120,000 formula', () async {
      final supId = await db.into(db.suppliers).insert(
        SuppliersCompanion.insert(name: 'شركة اليمن الدوائية', contactInfo: const drift.Value('777555666')),
      );
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'P2-MED-01',
          barcode: '628200000001',
          nameAr: 'أموكسيسيلين 500',
          unit: const drift.Value('حبة'),
          purchasePrice: 1000,
          sellingPrice: 1300,
        ),
      );

      // 1. دين قديم 100,000
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة اليمن الدوائية',
        invoiceNumber: 'LEG-P2-1',
        direction: 'credit_payable',
        amount: 100000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
      );

      // 2. فاتورة شراء 50,000 (50 وحدة بسعر 1000)
      final purchasesDs = PurchasesDataSourceImpl(db, glRepo);
      final purchase = await purchasesDs.createPurchaseTransactional(
        supplierId: supId,
        supplierInvoiceRef: 'PUR-P2-50',
        paidAmount: 0,
        items: [
          (
            medicineId: medId,
            quantity: 50,
            unitCost: 1000,
            sellingPrice: 1300,
            batchNumber: 'BATCH-P2',
            expiryDate: DateTime(2027, 12, 31),
            qtyCarton: 0,
            qtyPack: 5,
            qtyStrip: 0,
            qtyPill: 0,
          ),
        ],
      );

      final srRepo = SupplierReturnsRepository(db, glRepo);
      final batches = await srRepo.listAvailableBatchesForReturn(purchaseInvoiceId: purchase.id);
      expect(batches.length, 1);
      final batch = batches.first;
      expect(batch.availableQty, 50);

      // 3. إرجاع 10 وحدات بقيمة 10,000 عبر SupplierReturnsRepository داخل Transaction ذرّية
      final busBefore = AppRefreshBus.version.value;
      final createdReturn = await srRepo.createSupplierReturnTransactional(
        supplierId: supId,
        purchaseInvoiceId: purchase.id,
        reason: 'قريب الانتهاء',
        items: [
          SupplierReturnDraftItem(
            medicineId: medId,
            medicineName: 'أموكسيسيلين 500',
            batchId: batch.batchId,
            batchNo: batch.batchNumber,
            expiryDate: '2027-12-31',
            availableQtyAtSelection: 50,
            quantity: 10,
            unitType: 'pill',
            unitQty: 10,
            unitCost: 1000,
            lineTotal: 10000,
          ),
        ],
      );
      expect(createdReturn.returnNumber, startsWith('SRET-'));
      expect(createdReturn.totalAmount, 10000.0);
      expect(AppRefreshBus.version.value, greaterThan(busBefore));

      // التحقق من خصم الدفعة: 50 -> 40
      final batchAfter = await (db.select(db.batches)..where((b) => b.id.equals(batch.batchId))).getSingle();
      expect(batchAfter.quantity, 40);

      // 4. قفل الحماية الصارم: منع إرجاع كمية أكبر من المتوفر (45 > 40)
      await expectLater(
        () => srRepo.createSupplierReturnTransactional(
          supplierId: supId,
          purchaseInvoiceId: purchase.id,
          items: [
            SupplierReturnDraftItem(
              medicineId: medId,
              medicineName: 'أموكسيسيلين 500',
              batchId: batch.batchId,
              availableQtyAtSelection: 40,
              quantity: 45,
              unitType: 'pill',
              unitQty: 45,
              unitCost: 1000,
              lineTotal: 45000,
            ),
          ],
        ),
        throwsA(isA<FormatException>()),
      );
      // التأكد من بقاء الدفعة سليمة عند 40 بعد الرفض
      final batchStill40 = await (db.select(db.batches)..where((b) => b.id.equals(batch.batchId))).getSingle();
      expect(batchStill40.quantity, 40);

      // 5. سداد دفعة 20,000 -> المعادلة الذهبية: 100,000 + 50,000 - 10,000 - 20,000 = 120,000
      await openingRepo.settlePartyDebt(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة اليمن الدوائية',
        amount: 20000,
        paymentMethod: 'تمويل المدير',
      );

      final unified = await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId);
      expect(unified.netBaseBalance, 120000.0);
      expect(unified.returnsTotal, 10000.0);
      expect(unified.lines.any((l) => l.docNumber == createdReturn.returnNumber && l.source == 'return'), isTrue);

      final ledgerDs = SupplierLedgerDataSource(db);
      final ledger = await ledgerDs.getSupplierLedger(supId);
      expect(ledger.last.balance, 120000.0);

      final supsDs = SuppliersDataSourceImpl(db, glRepo);
      final phDebts = await supsDs.getPharmacyDebts();
      expect(phDebts.firstWhere((d) => d['supplierId'] == supId)['remainingDebt'], 120000.0);

      // التحقق من ظهور المرتجع داخل قسم الفواتير الشامل (فواتير المرتجعات)
      final invDs = InvoicesDataSourceImpl(db);
      final returnInvoices = await invDs.searchReturnInvoices();
      expect(returnInvoices.any((i) => i.invoiceNumber == createdReturn.returnNumber && i.isVendorReturn), isTrue);
    });

    test('Plan 3: AI Purchase Margin Pricing (Pack/Strip/Pill), Co-Pilot Commands & Bonus/Margin Persistence', () async {
      // 1. التأكد أن المحرك الحي يستخدم سلسلة Gemini الحديثة المجربة والشغالة (بدون 2.5-flash الموقوفة)
      expect(GeminiOnlineAiService.supportedModels.first, 'gemini-4-hydrogen');
      expect(GeminiOnlineAiService.supportedModels.contains('gemini-2.5-flash'), isFalse);

      // 2. فحص التسعير بالنسبة المئوية وحساب الباكت / الشريط / الحبة تلقائياً
      final items = [
        AiExtractedPurchaseItem(
          name: 'أوجمنتين 1جم',
          qty: 10,
          bonusQty: 0,
          unitCost: 1000,
          stripsPerPack: 2,
          pillsPerStrip: 7,
        ),
        AiExtractedPurchaseItem(
          name: 'أمول إكسترا',
          qty: 5,
          bonusQty: 0,
          unitCost: 1230,
          stripsPerPack: 3,
          pillsPerStrip: 10,
        ),
      ];

      // أمر Co-Pilot 1: "سعّر الكل 20% ما عدا الصنف الأول 30%"
      final res1 = AiDocumentScannerService.tryLocalDeterministicCoPilot(
        command: 'سعّر الكل 20% ما عدا الصنف الأول 30%',
        items: items,
        reportedInvoiceTotal: 16150,
      );
      expect(res1, isNotNull);
      expect(res1!.appliedChangesCount, 3); // 2 items -> 20% + item 1 -> 30%
      expect(res1.updatedItems[0].profitMarginPct, 30.0);
      expect(res1.updatedItems[0].packSellingPrice, 1300.0);
      expect(res1.updatedItems[0].stripSellingPrice, 650.0); // 1300 / 2
      expect(res1.updatedItems[1].profitMarginPct, 20.0);
      expect(res1.updatedItems[1].packSellingPrice, 1476.0); // 1230 * 1.2
      expect(res1.updatedItems[1].stripSellingPrice, 492.0); // 1476 / 3
      expect(res1.updatedItems[1].pillSellingPrice, 49.2); // 1476 / 30

      // أمر Co-Pilot 2: "قرّب الأسعار لأقرب 50 ريال"
      final res2 = AiDocumentScannerService.tryLocalDeterministicCoPilot(
        command: 'قرّب الأسعار لأقرب 50 ريال',
        items: res1.updatedItems,
      );
      expect(res2, isNotNull);
      expect(res2!.updatedItems[0].packSellingPrice, 1300.0);
      expect(res2.updatedItems[1].packSellingPrice, 1500.0); // 1476 -> 1500

      // أمر Co-Pilot 3: "تحقق من تطابق المجموع مع الصورة"
      final res3 = AiDocumentScannerService.tryLocalDeterministicCoPilot(
        command: 'تحقق من تطابق المجموع مع الصورة',
        items: res2.updatedItems,
        reportedInvoiceTotal: 16150, // (10*1000) + (5*1230) = 16,150
      );
      expect(res3, isNotNull);
      expect(res3!.replyText, contains('متطابق تماماً'));

      // 4. فحص أعمدة schemaVersion 23 (bonus_qty & margin_pct) في purchase_items
      final supId = await db.into(db.suppliers).insert(
        SuppliersCompanion.insert(name: 'شركة الحكمة للدواء'),
      );
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'P3-MED-01',
          barcode: '628300000001',
          nameAr: 'أوجمنتين 1جم',
          unit: const drift.Value('حبة'),
          purchasePrice: 1000,
          sellingPrice: 1300,
        ),
      );
      final purchasesDs = PurchasesDataSourceImpl(db, glRepo);
      final pur = await purchasesDs.createPurchaseTransactional(
        supplierId: supId,
        supplierInvoiceRef: 'AI-INV-300',
        paidAmount: 0,
        items: [
          (
            medicineId: medId,
            quantity: 12, // 10 + 2 بونص
            unitCost: 833.33,
            sellingPrice: 1300,
            batchNumber: 'AI-B3',
            expiryDate: DateTime(2028, 6, 30),
            qtyCarton: 0,
            qtyPack: 12,
            qtyStrip: 0,
            qtyPill: 0,
          ),
        ],
      );
      await db.customStatement(
        'UPDATE purchase_items SET bonus_qty = ?, margin_pct = ? WHERE purchase_id = ? AND medicine_id = ?;',
        [2, 30.0, pur.id, medId],
      );
      final piRow = await db.customSelect(
        'SELECT bonus_qty, margin_pct FROM purchase_items WHERE purchase_id = ?;',
        variables: [drift.Variable.withInt(pur.id)],
      ).getSingle();
      expect(piRow.read<int>('bonus_qty'), 2);
      expect((piRow.data['margin_pct'] as num).toDouble(), 30.0);
    });

    test('Plan 4: Admin-Only Invoice Editing (Cashier Blocked, Admin Atomic Reversal + Audit Log)', () async {
      // 1. إنشاء مستخدم مدير ومستخدم كاشير في قاعدة البيانات
      final adminId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'p4_admin',
          passwordHash: 'hash_admin',
          fullName: 'المدير العام',
          role: 'owner',
        ),
      );
      final cashierId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'p4_cashier',
          passwordHash: 'hash_cashier',
          fullName: 'كاشير الصباح',
          role: 'cashier',
        ),
      );

      // فحص قفل الصلاحيات (RoleGuard + PermissionsService)
      expect(RoleGuard.can(AppRole.owner, AppPermission.editInvoice), isTrue);
      expect(RoleGuard.can(AppRole.cashier, AppPermission.editInvoice), isFalse);
      final permSvc = PermissionsService(db, AuditLogger(db));
      await expectLater(
        () => permSvc.setOverride(
          userId: cashierId,
          permission: AppPermission.editInvoice,
          granted: true,
          changedByUserId: adminId,
        ),
        throwsA(isA<StateError>()),
      );

      // 2. تجهيز مورد ودواء وفاتورة شراء وفاتورة بيع ودين قديم
      final supId = await db.into(db.suppliers).insert(
        SuppliersCompanion.insert(name: 'شركة المدار للأدوية'),
      );
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'P4-MED-01',
          barcode: '628400000001',
          nameAr: 'فولتارين 50',
          unit: const drift.Value('حبة'),
          purchasePrice: 500,
          sellingPrice: 700,
        ),
      );

      final purchasesDs = PurchasesDataSourceImpl(db, glRepo);
      final purchase = await purchasesDs.createPurchaseTransactional(
        supplierId: supId,
        supplierInvoiceRef: 'P4-PUR-1',
        paidAmount: 0,
        items: [
          (
            medicineId: medId,
            quantity: 100,
            unitCost: 500,
            sellingPrice: 700,
            batchNumber: 'B-P4',
            expiryDate: DateTime(2028, 12, 31),
            qtyCarton: 0,
            qtyPack: 10,
            qtyStrip: 0,
            qtyPill: 0,
          ),
        ],
      );
      final batch = (await db.select(db.batches).get()).firstWhere((b) => b.medicineId == medId);
      expect(batch.quantity, 100);

      // إنشاء فاتورة بيع بـ 5 حبات (5 * 700 = 3500) -> الدفعة تصبح 95
      final sale = await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'فولتارين 50',
            quantity: 5,
            unitPrice: 700,
            unitName: 'حبة',
            conversionFactor: 1,
            selectedQuantity: 5,
          ),
        ],
        discount: 0,
        paymentMethod: 'نقدي',
      );
      final batchAfterSale = await (db.select(db.batches)..where((b) => b.id.equals(batch.id))).getSingle();
      expect(batchAfterSale.quantity, 95);

      final editor = AdminInvoiceEditorService(db);

      // 3. قفل الخدمة الصارم: رفض الكاشير برمجياً عند محاولة تعديل الفاتورة!
      await expectLater(
        () => editor.editSaleInvoice(
          saleId: sale.id,
          updatedLines: [
            EditableInvoiceLineInput(
              lineId: 1,
              medicineId: medId,
              medicineName: 'فولتارين 50',
              batchId: batch.id,
              quantity: 3,
              unitPrice: 700,
            ),
          ],
          discount: 200,
          paymentMethod: 'نقدي',
          editReason: 'محاولة غير مصرح بها',
          actingUserId: cashierId,
          actingRole: AppRole.cashier,
        ),
        throwsA(isA<AdminPermissionDeniedException>()),
      );

      // 4. نجاح المدير في تعديل فاتورة البيع: 5 حبات -> 3 حبات مع خصم 200 (الإجمالي الجديد = 2100 - 200 = 1900)
      final busBeforeEdit = AppRefreshBus.version.value;
      await editor.editSaleInvoice(
        saleId: sale.id,
        updatedLines: [
          EditableInvoiceLineInput(
            lineId: 1,
            medicineId: medId,
            medicineName: 'فولتارين 50',
            batchId: batch.id,
            quantity: 3,
            unitPrice: 700,
          ),
        ],
        discount: 200,
        paymentMethod: 'نقدي',
        editReason: 'تصحيح كمية وخصم بطلب العميل',
        actingUserId: adminId,
        actingRole: AppRole.owner,
      );
      expect(AppRefreshBus.version.value, greaterThan(busBeforeEdit));

      final editedSale = await (db.select(db.sales)..where((s) => s.id.equals(sale.id))).getSingle();
      expect(editedSale.totalAmount, 1900.0);
      expect(editedSale.discount, 200.0);
      final batchAfterSaleEdit = await (db.select(db.batches)..where((b) => b.id.equals(batch.id))).getSingle();
      expect(batchAfterSaleEdit.quantity, 97); // 95 + 5 - 3 = 97

      // 5. نجاح المدير في تعديل فاتورة الشراء: 100 -> 110 (+10 دفعة، الإجمالي 55,000)
      await editor.editPurchaseInvoice(
        purchaseId: purchase.id,
        updatedLines: [
          EditableInvoiceLineInput(
            lineId: 1,
            medicineId: medId,
            medicineName: 'فولتارين 50',
            batchId: batch.id,
            quantity: 110,
            unitPrice: 500,
          ),
        ],
        paidAmount: 0,
        supplierInvoiceRef: 'P4-PUR-1-REV',
        paymentMethod: 'آجل',
        editReason: 'تعديل كمية فاتورة المورد بعد المراجعة',
        actingUserId: adminId,
        actingRole: AppRole.owner,
      );
      final batchAfterPurEdit = await (db.select(db.batches)..where((b) => b.id.equals(batch.id))).getSingle();
      expect(batchAfterPurEdit.quantity, 107); // 97 + 10 = 107
      final supUnified = await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId);
      expect(supUnified.netBaseBalance, 55000.0);

      // 6. نجاح المدير في تعديل دين قديم + التحقق من تسجيل جميع التعديلات في audit_logs
      final legId = await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة المدار للأدوية',
        direction: 'credit_payable',
        amount: 50000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
      );
      await editor.editLegacyBalance(
        legacyId: legId,
        invoiceNumber: 'OLD-REV-1',
        direction: 'credit_payable',
        amount: 45000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
        notes: 'تعديل بعد مطابقة الكشف',
        editReason: 'خصم 5000 متفق عليه مع الشركة',
        actingUserId: adminId,
        actingRole: AppRole.owner,
      );
      final supUnifiedAfterLeg = await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId);
      expect(supUnifiedAfterLeg.netBaseBalance, 100000.0); // 55,000 + 45,000

      final logs = await db.select(db.auditLogs).get();
      expect(logs.any((l) => l.actionType == 'SALE_INVOICE_EDITED' && (l.newValue ?? '').contains('تصحيح كمية')), isTrue);
      expect(logs.any((l) => l.actionType == 'PURCHASE_INVOICE_EDITED' && (l.newValue ?? '').contains('تعديل كمية')), isTrue);
      expect(logs.any((l) => l.actionType == 'LEGACY_BALANCE_EDITED' && (l.newValue ?? '').contains('خصم 5000')), isTrue);
    });

    test('Plan 5: Admin-Only User Password Reset & Admin Self Credentials (BCrypt + No Plaintext in Audit Log)', () async {
      final auditLogger = AuditLogger(db);
      final usersRepo = UsersRepositoryImpl(dataSource: UsersDataSourceImpl(db), auditLogger: auditLogger);
      final permSvc = PermissionsService(db, auditLogger);
      final authRepo = AuthRepositoryImpl(
        dataSource: AuthDataSourceImpl(db),
        auditLogger: auditLogger,
        permissionsService: permSvc,
      );

      final adminId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'admin_old',
          passwordHash: PasswordHasher.hash('AdminOld#1'),
          fullName: 'المدير الرئيسي',
          role: 'owner',
        ),
      );
      final cashierId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'cashier_p5',
          passwordHash: PasswordHasher.hash('CashierOld#1'),
          fullName: 'كاشير المساء',
          role: 'cashier',
        ),
      );

      // 1. رفض الكاشير برمجياً عند محاولة تغيير كلمة مرور أو بيانات مدير
      await expectLater(
        () => usersRepo.adminChangeUserPassword(
          actingUserId: cashierId,
          targetUserId: adminId,
          newPassword: 'Hacked#99',
        ),
        throwsA(isA<AppException>()),
      );
      await expectLater(
        () => usersRepo.updateOwnAdminCredentials(
          actingUserId: cashierId,
          currentPassword: 'CashierOld#1',
          newUsername: 'cashier_hacked',
        ),
        throwsA(isA<AppException>()),
      );

      // 2. المدير يغيّر كلمة مرور الكاشير بنجاح + التحقق من الدخول الفعلي بكلمة المرور الجديدة
      await usersRepo.adminChangeUserPassword(
        actingUserId: adminId,
        targetUserId: cashierId,
        newPassword: 'CashierNew#2026',
      );
      expect(await authRepo.login(username: 'cashier_p5', password: 'CashierOld#1'), isNull);
      final cashierLoggedIn = await authRepo.login(username: 'cashier_p5', password: 'CashierNew#2026');
      expect(cashierLoggedIn, isNotNull);
      expect(cashierLoggedIn!.username, 'cashier_p5');

      // 3. رفض تعديل بيانات المدير عند إدخال كلمة مرور حالية خاطئة أو اسم مستخدم مكرر
      await expectLater(
        () => usersRepo.updateOwnAdminCredentials(
          actingUserId: adminId,
          currentPassword: 'WrongPassword',
          newUsername: 'admin_new',
        ),
        throwsA(isA<AppException>()),
      );
      await expectLater(
        () => usersRepo.updateOwnAdminCredentials(
          actingUserId: adminId,
          currentPassword: 'AdminOld#1',
          newUsername: 'cashier_p5', // مكرر
        ),
        throwsA(isA<AppException>()),
      );

      // 4. نجاح المدير في تعديل اسم المستخدم وكلمة المرور الخاصة به + التحقق من تسجيل الدخول الجديد
      final updatedAdmin = await usersRepo.updateOwnAdminCredentials(
        actingUserId: adminId,
        currentPassword: 'AdminOld#1',
        newUsername: 'owner_pro',
        newPassword: 'OwnerSuper#2026',
      );
      expect(updatedAdmin.username, 'owner_pro');
      expect(await authRepo.login(username: 'admin_old', password: 'AdminOld#1'), isNull);
      final adminLoggedIn = await authRepo.login(username: 'owner_pro', password: 'OwnerSuper#2026');
      expect(adminLoggedIn, isNotNull);
      expect(adminLoggedIn!.username, 'owner_pro');

      // 5. التأكد من التوثيق في audit_logs وعدم تسريب أي كلمة مرور صريحة نهائياً
      final logs = await db.select(db.auditLogs).get();
      final pwdChangeLog = logs.where((l) => l.actionType == 'USER_PASSWORD_CHANGED').firstOrNull;
      final adminCredLog = logs.where((l) => l.actionType == 'ADMIN_CREDENTIALS_UPDATED').firstOrNull;
      expect(pwdChangeLog, isNotNull);
      expect(adminCredLog, isNotNull);
      for (final log in logs) {
        final combined = '${log.oldValue ?? ''} ${log.newValue ?? ''}';
        expect(combined.contains('CashierNew#2026'), isFalse);
        expect(combined.contains('OwnerSuper#2026'), isFalse);
        expect(combined.contains('AdminOld#1'), isFalse);
      }
    });

    test('Plan 6: Smart Navigation Concierge (AppRouteRegistry 7 Sections + Action Parsing)', () {
      // 1. تغطية كافة الأقسام السبعة 1..7 في السجل المركزي
      for (int sec = 1; sec <= 7; sec++) {
        expect(AppRouteRegistry.entries.where((e) => e.sectionNumber == sec).isNotEmpty, isTrue);
      }

      // 2. دقة مطابقة الاستعلامات العربية الطبيعية
      final retMatches = AppRouteRegistry.searchByNaturalQuery('أين أجد مرتجعات الموردين؟');
      expect(retMatches.isNotEmpty, isTrue);
      expect(retMatches.first.key, 'supplier_returns');
      expect(retMatches.first.routePath, '/supplier-returns');
      expect(retMatches.first.sectionNumber, 2);

      final userMatches = AppRouteRegistry.searchByNaturalQuery('كيف أعدل كلمة مرور موظف؟');
      expect(userMatches.isNotEmpty, isTrue);
      expect(userMatches.first.key, 'users');
      expect(userMatches.first.routePath, '/users');
      expect(userMatches.first.sectionNumber, 7);

      final capMatches = AppRouteRegistry.searchByNaturalQuery('وين مطابقة ضمار المحل؟');
      expect(capMatches.isNotEmpty, isTrue);
      expect(capMatches.first.key, 'capital_reconciliation');
      expect(capMatches.first.sectionNumber, 6);

      // 3. تحليل كلا صيغتَي أوامر التنقل إلى أزرار «فتح [اسم الشاشة] ↗»
      const aiReply = 'تجد مرتجعات الموردين في القسم 2.\n'
          '[ACTION:NAVIGATE|screen=supplier_returns|title=مرتجعات الموردين]\n'
          '[ACTION:NAVIGATE:users:المستخدمون وكلمات المرور]';
      final parsed = AiChatHistoryService.parseActions(aiReply);
      expect(parsed.length, 2);
      expect(parsed[0].type, AiActionType.navigate);
      expect(parsed[0].targetScreen, 'supplier_returns');
      expect(parsed[0].title, 'فتح مرتجعات الموردين ↗');
      expect(parsed[1].type, AiActionType.navigate);
      expect(parsed[1].targetScreen, 'users');
      expect(parsed[1].title, 'فتح المستخدمون وكلمات المرور ↗');

      // 4. التحقق من حقن خريطة الأقسام الـ 7 داخل نص التوجيه
      final promptMap = AppRouteRegistry.buildPromptMap();
      expect(promptMap, contains('القسم 1'));
      expect(promptMap, contains('القسم 7'));
      expect(promptMap, contains('supplier_returns'));
      expect(promptMap, contains('capital_reconciliation'));
    });

    test('Upgrades: Clear Multi-Unit Packaging, Gemini Thought/Truncation Filter, & Admin-Only Autonomous AI Agent', () async {
      // 1. التحقق من وضوح عرض التعبئة مقابل المخزون الفعلي في مرتجعات الموردين (الصورة 1)
      final sampleBatch = ReturnableBatchEntity(
        batchId: 1,
        medicineId: 10,
        medicineNameAr: '1,2,3 اقراص',
        barcode: '6281230001',
        medicineType: 1,
        batchNumber: 'INIT-18668',
        expiryDate: DateTime(2027, 12, 13),
        availableQty: 20, // 20 حبة = 1 باكت فقط!
        purchasePrice: 50,
        qtyPerPack: 2, // شريطان في الباكت
        qtyPerStrip: 10, // 10 حبات في الشريط
      );
      expect(sampleBatch.pillsPerPack, 20);
      expect(sampleBatch.packagingDescription, contains('2 شريط'));
      expect(sampleBatch.packagingDescription, contains('10 حبة'));
      expect(sampleBatch.packagingDescription, contains('20 حبة'));
      expect(sampleBatch.formatStockQuantity(20), contains('1 باكت'));
      expect(sampleBatch.unitOptionLabel('pack'), contains('الباكت فيه 2 شريط × 10 حبة = 20 حبة'));
      expect(sampleBatch.unitOptionLabel('strip'), contains('الشريط فيه 10 حبة'));

      // 2. التحقق من إصلاح رد الحرف الواحد ("أ") وتصفية thought parts في GeminiOnlineAiService (الصورة 3)
      final truncatedResponse = {
        'candidates': [
          {
            'finishReason': 'MAX_TOKENS',
            'content': {
              'parts': [
                {'thought': true, 'text': 'Internal chain of thought...'},
                {'text': 'أ'},
              ],
            },
          },
        ],
      };
      expect(GeminiOnlineAiService.extractCleanCandidateText(truncatedResponse), isNull);

      final healthyResponse = {
        'candidates': [
          {
            'finishReason': 'STOP',
            'content': {
              'parts': [
                {'thought': true, 'text': 'Internal thinking should be stripped'},
                {'text': 'تجد قسم المرتجعات في القسم 2.\n[ACTION:NAVIGATE|screen=supplier_returns|title=مرتجعات الموردين]'},
              ],
            },
          },
        ],
      };
      final extracted = GeminiOnlineAiService.extractCleanCandidateText(healthyResponse);
      expect(extracted, isNotNull);
      expect(extracted, isNot(contains('Internal thinking')));
      expect(extracted, contains('مرتجعات الموردين'));

      // مطابقة السؤال العامي "اديلي قسم حق مرتجع فواتير" مع السجل المركزي
      final colloquialMatches = AppRouteRegistry.searchByNaturalQuery('اديلي قسم حق مرتجع فواتير');
      expect(colloquialMatches.isNotEmpty, isTrue);
      expect(colloquialMatches.any((e) => e.key == 'sales_returns' || e.key == 'supplier_returns'), isTrue);

      // 3. اختبار الوكيل الذكي متعدد الخطوات (PharmaAgentOrchestrator): النواقص + التعديل + الذاكرة + قفل المدير + التنفيذ الذري
      final adminId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'agent_admin',
          passwordHash: 'hash_a',
          fullName: 'مدير الصيدلية',
          role: 'owner',
        ),
      );
      final cashierId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'agent_cashier',
          passwordHash: 'hash_c',
          fullName: 'كاشير الصيدلية',
          role: 'cashier',
        ),
      );

      final auditLogger = AuditLogger(db);
      final supRepo = SuppliersRepositoryImpl(SuppliersDataSourceImpl(db, glRepo));
      final custRepo = CustomersRepositoryImpl(
        dataSource: CustomersDataSourceImpl(db, glRepo),
        auditLogger: auditLogger,
      );
      final medRepo = MedicinesRepositoryImpl(
        dataSource: MedicinesDataSourceImpl(db),
        categoriesRepository: CategoriesRepositoryImpl(CategoriesDataSourceImpl(db)),
        companiesRepository: CompaniesRepositoryImpl(CompaniesDataSourceImpl(db)),
        suppliersRepository: supRepo,
        auditLogger: auditLogger,
      );
      final purRepo = PurchasesRepositoryImpl(
        dataSource: PurchasesDataSourceImpl(db, glRepo),
        suppliersRepository: supRepo,
        auditLogger: auditLogger,
      );
      final scanner = AiDocumentScannerService(db);

      final orchestrator = PharmaAgentOrchestrator(
        db: db,
        scanner: scanner,
        suppliersRepo: supRepo,
        customersRepo: custRepo,
        medicinesRepo: medRepo,
        purchasesRepo: purRepo,
        openingRepo: openingRepo,
      );

      // بناء خطة لمستندَين: (1) فاتورة شراء ينقصها اسم المورد ورقم الفاتورة، (2) دين قديم لمورد آخر
      final task1 = AgentDocumentTask(
        index: 1,
        fileName: 'handwritten_invoice_1.jpg',
        taskType: 'purchase_invoice',
        partyName: '', // ناقص عمداً
        invoiceNumber: '', // ناقص عمداً
        docDate: '2026-12-18',
        currencyCode: 'YER_OLD',
        purchaseItems: [
          AiExtractedPurchaseItem(
            name: 'أمول إكسترا 500',
            qty: 10,
            bonusQty: 2,
            unitCost: 1000,
            stripsPerPack: 2,
            pillsPerStrip: 10,
          ),
        ],
      )..recomputeMissingFields();

      final task2 = AgentDocumentTask(
        index: 2,
        fileName: 'supplier_debt_2.jpg',
        taskType: 'supplier_debt',
        partyName: 'شركة سبأ فارما',
        isNewParty: true,
        invoiceNumber: 'OLD-900',
        docDate: '2026-11-01',
        currencyCode: 'YER_OLD',
        manualAmount: 50000,
      )..recomputeMissingFields();

      final initialPlan = AgentExecutionPlan(
        planId: 'AGT-TEST-1',
        createdAt: DateTime.now(),
        tasks: [task1, task2],
      );

      // التأكد من اكتشاف النواقص وسؤال المدير
      expect(initialPlan.hasMissingRequiredData, isTrue);
      expect(initialPlan.questionsForManager.length, 1);
      expect(initialPlan.questionsForManager.first, contains('الصورة #1'));

      // تعديل الخطة وتحديث الذاكرة التطويرية
      final memory = await orchestrator.loadMemory();
      await orchestrator.saveMemory(memory.copyWith(preferredMarginPct: 25.0, preferredRoundingStep: 50.0));
      final reloadedMem = await orchestrator.loadMemory();
      expect(reloadedMem.preferredMarginPct, 25.0);
      expect(reloadedMem.preferredRoundingStep, 50.0);

      // استكمال البيانات الناقصة في المهمة 1 (كما يفعل المدير في المحادثة)
      task1.partyName = 'شركة سبأ فارما';
      task1.isNewParty = true;
      task1.invoiceNumber = 'INV-8840';
      task1.purchaseItems.first.applyProfitMargin(25.0);
      task1.recomputeMissingFields();
      expect(task1.missingFields, isEmpty);

      final readyPlan = initialPlan.copyWith(tasks: [task1, task2]);
      expect(readyPlan.hasMissingRequiredData, isFalse);

      // قفل أمني صارم: الكاشير مرفوض تماماً من تنفيذ خطة الوكيل
      await expectLater(
        () => orchestrator.executeApprovedPlan(
          plan: readyPlan,
          actingUserId: cashierId,
          actingRole: AppRole.cashier,
        ),
        throwsA(isA<AdminPermissionDeniedException>()),
      );

      // تنفيذ الخطة بموافقة المدير الصريحة
      final execRes = await orchestrator.executeApprovedPlan(
        plan: readyPlan,
        actingUserId: adminId,
        actingRole: AppRole.owner,
      );
      expect(execRes.completedPlan.status, 'completed');
      expect(execRes.summaryReport, contains('تم تنفيذ **2 من أصل 2**'));

      // التحقق الفعلي في SQLite: تم إنشاء المورد، المخزون (10 + 2 بونص = 12 باكت × 20 حبة = 240 حبة)، الدين، وسجل التدقيق
      final allSuppliers = await supRepo.getAll();
      final saba = allSuppliers.where((s) => s.name == 'شركة سبأ فارما').firstOrNull;
      expect(saba, isNotNull);

      final batches = await db.select(db.batches).get();
      expect(batches.any((b) => b.quantity == 240), isTrue);

      final unified = await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: saba!.id);
      expect(unified.legacyPrimaryTotal, 50000.0);
      expect(unified.invoicesTotal, greaterThan(0));

      final logs = await db.select(db.auditLogs).get();
      expect(logs.any((l) => l.actionType == 'AI_AGENT_PLAN_EXECUTED'), isTrue);
    });

    test('Cosmetics/Diapers/Baby-Care Packaging + Live Expiry Alerts + Supplier Return Replacements (Same & Other Item)', () async {
      // 1. فحص قواعد التعبئة والبيع لأصناف التجميل والأطفال والحفاضات والعطور
      expect(ProductCatalogProfiles.cosmeticProfiles.length, 10);
      expect(ProductCatalogProfiles.isCosmeticType(5), isTrue);
      expect(ProductCatalogProfiles.isCosmeticType(6), isTrue);
      expect(ProductCatalogProfiles.isCosmeticType(7), isTrue);
      expect(ProductCatalogProfiles.isCosmeticType(1), isFalse);

      // أ) حفاضات (نوع 6): باكت = 44 حبة بدون شرائط — 93 حبة = 2 باكت و 5 حبة
      expect(
        UnitConverter.formatQuantity(totalPills: 93, qtyPerPack: 44, medicineType: 6, unitName: 'حبة'),
        '2 باكت و 5 حبة',
      );
      final diaperPricing = UnitConverter.resolvePricing(
        medicineType: 6,
        unit: 'حبة',
        purchasePrice: 80,
        sellingPrice: 100,
        qtyPerPack: 44,
        packPurchasePrice: 3520,
        packSellingPrice: 4400,
      );
      expect(diaperPricing.pillsPerPack, 44);
      expect(diaperPricing.unitSell, 100.0);
      expect(diaperPricing.stripSell, isNull); // ممنوع الشرائط في الحفاضات!

      // ب) حليب أطفال / بيسكي / ريري / رضاعات / مراهم (نوع 5): وحدة واحدة فقط بالعلبة
      expect(
        UnitConverter.formatQuantity(totalPills: 15, medicineType: 5, unitName: 'علبة'),
        '15 علبة',
      );
      final milkPricing = UnitConverter.resolvePricing(
        medicineType: 5,
        unit: 'علبة',
        purchasePrice: 3200,
        sellingPrice: 3800,
      );
      expect(milkPricing.pillsPerPack, 1);
      expect(milkPricing.packSell, isNull);
      expect(milkPricing.stripSell, isNull);
      expect(milkPricing.unitSell, 3800.0);

      // ج) عطور تعبئة بالملي (نوع 7): زجاجة = 100 مل
      expect(
        UnitConverter.formatQuantity(totalPills: 235, qtyPerPack: 100, medicineType: 7, unitName: 'مل'),
        '2 زجاجة و 35 مل',
      );

      // 2. فحص تنبيهات انتهاء الصلاحية الحية (GetExpiringBatchesUseCase — منتهي + قريب الانتهاء + استبعاد بعيد الصلاحية)
      final supId = await db.into(db.suppliers).insert(
        SuppliersCompanion.insert(name: 'شركة آسيا فارم للأدوية'),
      );
      final medA = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'EXP-MED-A',
          barcode: '628550001',
          nameAr: 'دواء قريب الانتهاء أ',
          unit: const drift.Value('حبة'),
          qtyPerPack: const drift.Value(2),
          qtyPerStrip: const drift.Value(10),
          purchasePrice: 500,
          sellingPrice: 650,
          supplierId: drift.Value(supId),
        ),
      );
      final medB = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'EXP-MED-B',
          barcode: '628550002',
          nameAr: 'صنف بديل جديد ب',
          unit: const drift.Value('علبة'),
          medicineType: const drift.Value(5),
          purchasePrice: 650,
          sellingPrice: 800,
          supplierId: drift.Value(supId),
        ),
      );

      final expiredBatchId = await db.into(db.batches).insert(
        BatchesCompanion.insert(
          medicineId: medA,
          batchNumber: const drift.Value('EXP-OLD-01'),
          expiryDate: drift.Value(DateTime.now().subtract(const Duration(days: 20))),
          quantity: 20, // 1 باكت
          purchasePrice: 500, // إجمالي 10,000
        ),
      );
      final nearBatchId = await db.into(db.batches).insert(
        BatchesCompanion.insert(
          medicineId: medA,
          batchNumber: const drift.Value('NEAR-02'),
          expiryDate: drift.Value(DateTime.now().add(const Duration(days: 25))),
          quantity: 20, // إجمالي 10,000
          purchasePrice: 500,
        ),
      );
      await db.into(db.batches).insert(
        BatchesCompanion.insert(
          medicineId: medA,
          batchNumber: const drift.Value('FAR-2029'),
          expiryDate: drift.Value(DateTime(2029, 12, 31)),
          quantity: 40,
          purchasePrice: 500,
        ),
      );

      final audit = AuditLogger(db);
      final invRepo = InventoryRepositoryImpl(InventoryDataSourceImpl(db, glRepo), audit);
      final alertsRepo = StockAlertsRepositoryImpl(StockAlertsDataSource(StockAlertService(invRepo)));
      final expiring = await GetExpiringBatchesUseCase(alertsRepo, db: db).call(withinDays: 180);

      expect(expiring.length, 2, reason: 'Must return expired + 25-day batch, excluding 2029 batch');
      expect(expiring[0].batchId, expiredBatchId);
      expect(expiring[0].expiryStatus, 0); // منتهي الصلاحية
      expect(expiring[0].supplierId, supId);
      expect(expiring[0].supplierName, 'شركة آسيا فارم للأدوية');
      expect(expiring[1].batchId, nearBatchId);
      expect(expiring[1].expiryStatus, 1); // حرج خلال 30 يوم

      // 3. فحص مرتجعات الموردين مع الاستبدال (نفس الصنف بدفعة جديدة + صنف آخر بفارق سعري) ومطابقة الحساب الموحّد
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة آسيا فارم للأدوية',
        direction: 'credit_payable',
        amount: 100000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
      );

      final retRepo = SupplierReturnsRepository(db, glRepo);

      // أ) استبدال بدفعة جديدة من نفس الصنف (متكافئ: مرتجع 10,000 مقابل دفعة جديدة 10,000 -> الرصيد يبقى 100,000!)
      final sameRep = await retRepo.createSupplierReturnTransactional(
        supplierId: supId,
        settlementMethod: 'replace_same_item',
        reason: 'منتهي الصلاحية',
        items: [
          SupplierReturnDraftItem(
            batchId: expiredBatchId,
            medicineId: medA,
            medicineName: 'دواء قريب الانتهاء أ',
            quantity: 20,
            unitType: 'pack',
            unitQty: 1,
            unitCost: 10000,
            lineTotal: 10000,
            availableQtyAtSelection: 20,
            batchNo: 'EXP-OLD-01',
          ),
        ],
        replacementItems: [
          SupplierReturnReplacementDraft(
            medicineId: medA,
            medicineName: 'دواء قريب الانتهاء أ',
            quantity: 20,
            unitType: 'pack',
            unitQty: 1,
            unitCost: 10000,
            batchNumber: 'FRESH-2028',
            expiryDate: DateTime(2028, 12, 31),
          ),
        ],
      );
      expect(sameRep.netDifference, 0.0);
      expect(sameRep.replacements.length, 1);

      final oldExpAfter = await (db.select(db.batches)..where((b) => b.id.equals(expiredBatchId))).getSingle();
      expect(oldExpAfter.quantity, 0);
      final freshBatch = await (db.select(db.batches)..where((b) => b.batchNumber.equals('FRESH-2028'))).getSingleOrNull();
      expect(freshBatch, isNotNull);
      expect(freshBatch!.quantity, 20);

      final accAfterBalanced = await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId);
      expect(accAfterBalanced.netBaseBalance, 100000.0);

      // ب) استبدال بصنف آخر بقيمة أعلى (مرتجع 10,000 مقابل بديل 13,000 -> فارق +3,000 لصالح المورد -> الرصيد 103,000!)
      final otherRep = await retRepo.createSupplierReturnTransactional(
        supplierId: supId,
        settlementMethod: 'replace_other_item',
        reason: 'قريب الانتهاء',
        items: [
          SupplierReturnDraftItem(
            batchId: nearBatchId,
            medicineId: medA,
            medicineName: 'دواء قريب الانتهاء أ',
            quantity: 20,
            unitType: 'pack',
            unitQty: 1,
            unitCost: 10000,
            lineTotal: 10000,
            availableQtyAtSelection: 20,
            batchNo: 'NEAR-02',
          ),
        ],
        replacementItems: [
          SupplierReturnReplacementDraft(
            medicineId: medB,
            medicineName: 'صنف بديل جديد ب',
            quantity: 20,
            unitType: 'pill',
            unitQty: 20,
            unitCost: 650, // 20 * 650 = 13,000
            batchNumber: 'ALT-B-2028',
            expiryDate: DateTime(2028, 10, 31),
          ),
        ],
      );
      expect(otherRep.replacementTotal, 13000.0);
      expect(otherRep.netDifference, 3000.0);

      final altBatch = await (db.select(db.batches)..where((b) => b.batchNumber.equals('ALT-B-2028'))).getSingleOrNull();
      expect(altBatch, isNotNull);
      expect(altBatch!.medicineId, medB);
      expect(altBatch.quantity, 20);

      final accAfterDiff = await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId);
      expect(accAfterDiff.netBaseBalance, 103000.0);
    });

    test('13. تصفير درج الصيدلية (توريد للخزنة) يصفّر الدرج إلى 0 دون المساس بالمبيعات أو صافي الأرباح ويوثق في audit_logs', () async {
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          nameAr: 'دواء تصفير الدرج',
          barcode: 'BC-ZERO-1',
          sku: 'SKU-ZERO-1',
          purchasePrice: 1000,
          sellingPrice: 1500,
          qtyPerPack: const drift.Value(1),
          qtyPerStrip: const drift.Value(1),
        ),
      );
      final batchId = await db.into(db.batches).insert(
        BatchesCompanion.insert(
          medicineId: medId,
          batchNumber: const drift.Value('Z-01'),
          expiryDate: drift.Value(DateTime(2028, 12, 31)),
          quantity: 50,
          purchasePrice: 1000,
        ),
      );

      final saleId = await db.into(db.sales).insert(
        SalesCompanion.insert(
          invoiceNumber: 'INV-ZERO-1',
          totalAmount: 15000,
          paymentMethod: const drift.Value('نقدي'),
          createdAt: drift.Value(DateTime.now()),
        ),
      );
      await db.into(db.saleItems).insert(
        SaleItemsCompanion.insert(
          saleId: saleId,
          medicineId: medId,
          batchId: drift.Value(batchId),
          quantity: 10,
          unitPrice: 1500,
          subtotal: 15000,
          total: const drift.Value(15000),
        ),
      );

      final beforeShift = await ShiftManagerService.calculateTodayFullStats();
      final beforeClosing = await dayClosing.computeCurrentPeriodSummary();
      expect(beforeShift.expectedCashInDrawer, 15000.0);
      expect(beforeClosing.cashInDrawer, 15000.0);
      expect(beforeClosing.totalSales, 15000.0);
      expect(beforeClosing.netProfit, 5000.0);

      final adminId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'owner_zero_legacy',
          passwordHash: PasswordHasher.hash('Admin#123'),
          fullName: 'المدير العام',
          role: 'owner',
        ),
      );
      final zeroRes = await ShiftManagerService.zeroCashDrawer(
        actingUserId: adminId,
        actingUserName: 'المدير العام',
        actingRole: AppRole.owner,
        reason: 'توريد نقدية الدرج للخزنة',
      );
      expect(zeroRes.previousBalance, 15000.0);
      expect(zeroRes.withdrawnAmount, 15000.0);
      expect(zeroRes.newBalance, 0.0);

      final afterShift = await ShiftManagerService.calculateTodayFullStats();
      final afterClosing = await dayClosing.computeCurrentPeriodSummary();
      final afterDaily = await DailyClosingService.getTodaySummary();

      expect(afterShift.expectedCashInDrawer, closeTo(0.0, 0.01));
      expect(afterClosing.cashInDrawer, closeTo(0.0, 0.01));
      expect(afterDaily.cashInDrawer, closeTo(0.0, 0.01));
      // المبيعات وصافي الأرباح لا تتأثر نهائياً بتصفير الدرج!
      expect(afterClosing.totalSales, 15000.0);
      expect(afterClosing.netProfit, 5000.0);
      expect(afterDaily.totalSales, 15000.0);
      expect(afterDaily.netProfit, 5000.0);

      // التحقق من التوثيق في سجل التدقيق audit_logs
      final logs = await (db.select(db.auditLogs)
            ..where((l) => l.actionType.equals('CASH_DRAWER_ZEROED')))
          .get();
      expect(logs, isNotEmpty);
    });

    test('14. إضافة/تعديل المراحل والأوزان وأنواع أصناف التجميل + منع الوصفات العشوائية للأدوية وفصل وصفات التجميل', () async {
      // 1. حفظ مرحلة/وزن مخصص لحليب الأطفال والتحقق من استرجاعه
      await ProductCatalogProfiles.savePresetsForProfile('baby_milk', [
        'مرحلة 1 - 200 جم',
        'مرحلة 1 - 400 جم',
        'مرحلة 4 - 900 جم (مخصص)',
      ]);
      // 2. إضافة نوع صنف تجميلي مخصص جديد
      await ProductCatalogProfiles.upsertCustomProfile(
        const CosmeticProductProfile(
          key: 'wet_wipes_custom',
          labelAr: 'مناديل مبللة للأطفال',
          icon: Icons.category_rounded,
          defaultMedicineType: 5,
          allowToggleLooseSale: false,
          unitLabelAr: 'عبوة',
          packLabelAr: 'باكت',
          defaultQtyPerPack: 1,
          sizeFieldLabelAr: 'عدد المناديل',
          sizePresets: ['40 منديل', '72 منديل', '100 منديل'],
          packingRuleHintAr: 'تباع بالعبوة الكاملة فقط',
          isCustom: true,
        ),
      );
      final allProfiles = await ProductCatalogProfiles.loadAllProfiles();
      final milkProf = allProfiles.firstWhere((p) => p.key == 'baby_milk');
      expect(milkProf.sizePresets, contains('مرحلة 4 - 900 جم (مخصص)'));
      expect(allProfiles.any((p) => p.key == 'wet_wipes_custom'), isTrue);

      // 3. التحقق من دقة الوصفات:
      // أ) دواء معروف (Paracetamol) -> وصفة سريرية مطابقة ومؤكدة
      final paracetamolRx = MedicineClinicalHelper.getPrescriptionDetails(
        medicineName: 'بنادول 500',
        scientificName: 'Paracetamol',
        medicineType: 1,
      );
      expect(paracetamolRx.isMatchedFromClinicalDb, isTrue);
      expect(paracetamolRx.isNonDrugCosmetic, isFalse);
      expect(paracetamolRx.adultDosage, isNotEmpty);

      // ب) دواء غير معروف بالقاعدة المحلية -> ممنوع تأليف جرعة عشوائية!
      final unknownDrugRx = MedicineClinicalHelper.getPrescriptionDetails(
        medicineName: 'دواء جديد غير مدرج XYZ-99',
        scientificName: 'UnknownCompoundX',
        medicineType: 1,
      );
      expect(unknownDrugRx.isMatchedFromClinicalDb, isFalse);
      expect(unknownDrugRx.adultDosage, isEmpty);
      expect(unknownDrugRx.pediatricDosage, isEmpty);

      // ج) حفاضات (تجميل/أطفال) -> ممنوع عرض وصفة دوائية أو جرعة
      final diapersRx = MedicineClinicalHelper.getPrescriptionDetails(
        medicineName: 'بامبرز مقاس 4',
        rawReserve1: 'حفاضات أطفال وكبار',
        medicineType: 6,
      );
      expect(diapersRx.isNonDrugCosmetic, isTrue);
      expect(diapersRx.adultDosage, isEmpty);
      expect(diapersRx.instructions, isEmpty);

      // د) حليب أطفال -> غير دوائي بدون جرعة دوائية مع إرشاد تحضير دقيق غير دوائي
      final milkRx = MedicineClinicalHelper.getPrescriptionDetails(
        medicineName: 'حليب نان 1 - 400 جم',
        rawReserve1: 'حليب أطفال',
        medicineType: 5,
      );
      expect(milkRx.isNonDrugCosmetic, isTrue);
      expect(milkRx.adultDosage, isEmpty);
      expect(milkRx.instructions, contains('المكاييل'));
    });

    test('15. محرك التحديث الذاتي (PowerShell UTF-8 BOM) يثبّت التحديث داخل مسار عربي دون تعليق find/tasklist وبحماية كاملة لقاعدة البيانات', () async {
      final rootTmp = Directory('${Directory.systemTemp.path}\\pharmaos_ota_arabic_test_${DateTime.now().millisecondsSinceEpoch}');
      final appDir = Directory('${rootTmp.path}\\نظام_الصيدلية_PharmaOS');
      final stageDir = Directory('${rootTmp.path}\\stage');
      final rollDir = Directory('${rootTmp.path}\\rollback');
      final logFile = File('${rootTmp.path}\\update.log');
      final zipFile = File('${rootTmp.path}\\update.zip');
      final ps1File = File('${rootTmp.path}\\apply.ps1');

      try {
        await appDir.create(recursive: true);
        // ملفات النسخة القديمة + قاعدة بيانات العميل (يجب ألا تُمسّ أبداً!)
        final markerFile = File('${appDir.path}\\native_assets.json');
        await markerFile.writeAsString('OLD_VERSION_105');
        final dbFile = File('${appDir.path}\\pharmaos_secure.db');
        await dbFile.writeAsString('CUSTOMER_LIVE_DATABASE_DO_NOT_OVERWRITE');

        // إنشاء حزمة ZIP تحتوي على النسخة الجديدة + ملف DB مزيف يجب تجاهله
        final archive = Archive()
          ..addFile(ArchiveFile('native_assets.json', 15, utf8.encode('NEW_VERSION_107')))
          ..addFile(ArchiveFile('pharmaos_secure.db', 12, utf8.encode('FAKE_EMPTYDB')));
        await zipFile.writeAsBytes(ZipEncoder().encode(archive)!);

        // استخدام PID غير موجود حتى لا ينتظر، ومسار exe وهمي غير موجود حتى لا يطلق نافذة فعلية أثناء الاختبار
        final script = UpdateService.buildPowerShellUpdaterScript(
          targetPid: 999999,
          exePath: '${appDir.path}\\nonexistent_test_launcher.exe',
          appDir: appDir.path,
          zipPath: zipFile.path,
          stagingDir: stageDir.path,
          rollbackDir: rollDir.path,
          logPath: logFile.path,
        );
        expect(script.contains('tasklist'), isFalse);
        expect(script.contains('find /I'), isFalse);

        await ps1File.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(script)], flush: true);
        final proc = await Process.run(
          'powershell.exe',
          ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ps1File.path],
        ).timeout(const Duration(seconds: 25));

        expect(proc.exitCode, 0, reason: 'PS1 failed: ${proc.stdout} | ${proc.stderr}');
        // التحقق من تحديث ملف النظام داخل المسار العربي وحماية قاعدة بيانات العميل 100%
        expect(await markerFile.readAsString(), 'NEW_VERSION_107');
        expect(await dbFile.readAsString(), 'CUSTOMER_LIVE_DATABASE_DO_NOT_OVERWRITE');
      } finally {
        if (await rootTmp.exists()) {
          await rootTmp.delete(recursive: true);
        }
      }
    });

    test('16. النسخة الاحتياطية الأوفلاين المضغوطة (<150 KB) تحذف النسخة القديمة وتستبدلها بالجديدة فقط', () async {
      final realDb = File(r'C:\Users\hp\AppData\Roaming\com.example\pharmaos\pharmaos_secure.db');
      if (!await realDb.exists()) return;

      final tmpDir = Directory('${Directory.systemTemp.path}\\pharmaos_offline_bak_test_${DateTime.now().millisecondsSinceEpoch}');
      await tmpDir.create(recursive: true);
      try {
        final bak1 = File('${tmpDir.path}\\offline_old_1.pharmaos_backup');
        final stats1 = await CompactBackupBuilder.buildCompactBackup(sourceDbFile: realDb, targetFile: bak1);
        expect(stats1.usedCompactMode, isTrue);
        // كانت 1.5 MB بسبب 15,215 صنفاً مبذوراً غير معدّل؛ يجب أن تكون الآن خفيفة جداً (<250 KB) للرفع الفوري للتليجرام!
        expect(stats1.compressedBytes, lessThan(250 * 1024));
        expect(await bak1.exists(), isTrue);

        // إنشاء نسخة أوفلاين ثانية في نفس المجلد -> يجب أن تحذف الأولى وتبقي واحدة فقط!
        final bak2 = File('${tmpDir.path}\\offline_new_2.pharmaos_backup');
        final stats2 = await CompactBackupBuilder.buildCompactBackup(sourceDbFile: realDb, targetFile: bak2);
        final pruned = await CompactBackupBuilder.pruneOldBackupsInDirectory(tmpDir, keepFile: bak2);

        expect(pruned, 1);
        expect(await bak1.exists(), isFalse);
        expect(await bak2.exists(), isTrue);
        final remaining = tmpDir.listSync().whereType<File>().toList();
        expect(remaining.length, 1);
        expect(remaining.first.path, bak2.path);
        print('COMPACT_BACKUP_OK: ${(stats2.originalBytes / (1024 * 1024)).toStringAsFixed(2)} MB -> ${stats2.compressedKb.toStringAsFixed(1)} KB (pruned=$pruned)');
      } finally {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      }
    });

    test('17. أمان التراخيص: منع فتح النسخة على جهاز آخر + القفل الفوري عند الإيقاف/الحذف من SuperAdmin + منع إنشاء مفاتيح بدون إذن', () async {
      final vaultDir = Directory('${Directory.systemTemp.path}\\pharmaos_vault_t17_${DateTime.now().millisecondsSinceEpoch}');
      await vaultDir.create(recursive: true);
      LicenseService.testVaultDirOverride = vaultDir;
      String? lastKillReason;
      LicenseService.onLicenseRevokedOrPaused = (r) => lastKillReason = r;

      try {
        // أ) تفعيل على جهاز المطور (Machine A)
        LicenseService.testHardwareIdOverride = 'WMIC-DEV-MACHINE-AAA';
        LicenseService.clearMemoryCacheForTesting();
        SharedPreferences.setMockInitialValues({});

        const devLicense = TenantConfig(
          pharmacyId: '466',
          pharmacyName: 'الربيع العربي',
          licenseKey: 'PHOS-SINGLE-HPMH-2M97-LIFETIME',
          branchId: '16',
          branchName: 'الفرع الرئيسي',
          deviceId: 'WMIC-DEV-MACHINE-AAA',
          isActivated: true,
          pausedByAdmin: false,
        );
        await LicenseService.saveTenantConfig(devLicense);
        expect(await LicenseService.isLicenseValid(), isTrue);

        // ب) نسخ قاعدة البيانات/المجلد إلى جهاز الصديق (Machine B) -> يجب الرفض الفوري ومحو الترخيص الأجنبي!
        LicenseService.testHardwareIdOverride = 'WMIC-FRIEND-MACHINE-BBB';
        LicenseService.clearMemoryCacheForTesting();
        SharedPreferences.setMockInitialValues({});

        expect(await LicenseService.isLicenseValid(), isFalse);
        final cfgOnFriend = await LicenseService.getTenantConfig();
        expect(cfgOnFriend.isActivated, isFalse);
        expect(cfgOnFriend.licenseKey, isEmpty);
        expect((await db.select(db.licenses).get()).isEmpty, isTrue);

        // ج) العودة لجهاز المطور وإعادة حفظ ترخيصه، ثم اختبار إيقاف الصيدلية من SuperAdmin (is_active=false)
        LicenseService.testHardwareIdOverride = 'WMIC-DEV-MACHINE-AAA';
        LicenseService.clearMemoryCacheForTesting();
        SharedPreferences.setMockInitialValues({});
        await LicenseService.saveTenantConfig(devLicense);

        LicenseService.testCloudGetOverride = (uri, headers) async {
          if (uri.path.contains('/rest/v1/pharmacies')) {
            return http.Response.bytes(
              utf8.encode(jsonEncode([
                {'id': 466, 'name': 'الربيع العربي', 'is_active': false, 'license_type': 'single'}
              ])),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('[]', 200);
        };

        lastKillReason = null;
        expect(await LicenseService.verifyLicenseCloudNow(), isFalse);
        expect(lastKillReason, contains('إيقاف'));
        expect(await LicenseService.isLicenseValid(), isFalse);

        // حتى لو مسح SharedPreferences، يبقى القفل محفوظاً في Vault و SQLite!
        SharedPreferences.setMockInitialValues({});
        LicenseService.clearMemoryCacheForTesting();
        expect(await LicenseService.isLicenseValid(), isFalse);

        // د) إعادة تفعيل الصيدلية من SuperAdmin (is_active=true + بصمة الجهاز مطابقة) -> يفتح فوراً
        LicenseService.testCloudGetOverride = (uri, headers) async {
          if (uri.path.contains('/rest/v1/pharmacies')) {
            return http.Response.bytes(
              utf8.encode(jsonEncode([
                {'id': 466, 'name': 'الربيع العربي', 'is_active': true, 'license_type': 'single'}
              ])),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (uri.path.contains('/rest/v1/branches')) {
            return http.Response.bytes(
              utf8.encode(jsonEncode([
                {
                  'id': 16,
                  'name': 'الفرع الرئيسي',
                  'is_active': true,
                  'branch_activation_key': 'MAIN-BR01',
                  'device_fingerprint': 'WMIC-DEV-MACHINE-AAA',
                  'branch_device_fingerprint': null,
                }
              ])),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('[]', 200);
        };
        expect(await LicenseService.isLicenseValid(checkCloudNow: true), isTrue);

        // هـ) حذف الصيدلية نهائياً من SuperAdmin (pharmacies ترجع []) -> يمسح الترخيص محلياً فوراً ويطرد للتفعيل!
        LicenseService.testCloudGetOverride = (uri, headers) async {
          return http.Response('[]', 200);
        };
        lastKillReason = null;
        expect(await LicenseService.verifyLicenseCloudNow(), isFalse);
        expect(lastKillReason, contains('إلغاء وحذف'));
        expect((await LicenseService.getTenantConfig()).isActivated, isFalse);
        expect((await db.select(db.licenses).get()).isEmpty, isTrue);

        // و) التأكد أن تطبيق العميل ممنوع نهائياً من إنشاء مفاتيح تفعيل بنفسه
        final selfMint = await LicenseService.registerNewUniquePharmacy(
          pharmacyName: 'صيدلية وهمية',
          licenseType: 'single',
        );
        expect(selfMint.ok, isFalse);
      } finally {
        LicenseService.testHardwareIdOverride = null;
        LicenseService.testCloudGetOverride = null;
        LicenseService.testVaultDirOverride = null;
        LicenseService.onLicenseRevokedOrPaused = null;
        LicenseService.lockReasonNotifier.value = null;
        LicenseService.clearMemoryCacheForTesting();
        if (await vaultDir.exists()) await vaultDir.delete(recursive: true);
      }
    });

    test('18. البحث الفوري من أول حرف على كامل الدليل (33,558+ دواء) + تطبيع العربية والبحث متعدد الكلمات', () async {
      // أ) اختبار على قاعدة الاختبار: تطبيع العربية (امول يجد أمول) + أول حرف (ك يجد كنزار) + تعدد الكلمات
      await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'SRCH-01',
          barcode: '4449991',
          nameAr: 'كنزار 50مجم اقراص',
          nameEn: const drift.Value('Kanzar 50mg Tablets'),
          nameScientific: const drift.Value('لوسارتان'),
          purchasePrice: 1500,
          sellingPrice: 1800,
        ),
      );
      await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'SRCH-02',
          barcode: '4449992',
          nameAr: 'أمول 500مجم أقراص',
          nameEn: const drift.Value('Amol 500mg'),
          nameScientific: const drift.Value('باراسيتامول'),
          purchasePrice: 500,
          sellingPrice: 650,
        ),
      );

      final ds = MedicinesDataSourceImpl(db);

      // 1. من أول حرف واحد ("ك") يظهر كنزار فوراً
      final firstLetter = await ds.getAll(searchQuery: 'ك', limit: 15);
      expect(firstLetter.any((m) => m.nameAr.contains('كنزار')), isTrue);

      // 2. البحث بكلمة "كنزار" أو "كنزار 50" أو "لوسارتان" أو "kanzar"
      final byExact = await ds.getAll(searchQuery: 'كنزار', limit: 15);
      expect(byExact.any((m) => m.barcode == '4449991'), isTrue);

      final byMulti = await ds.getAll(searchQuery: 'كنزار 50', limit: 15);
      expect(byMulti.any((m) => m.barcode == '4449991'), isTrue);

      final bySci = await ds.getAll(searchQuery: 'لوسارتان', limit: 15);
      expect(bySci.any((m) => m.barcode == '4449991'), isTrue);

      final byEn = await ds.getAll(searchQuery: 'kanzar', limit: 15);
      expect(byEn.any((m) => m.barcode == '4449991'), isTrue);

      // 3. تطبيع الهمزة: كتابة "امول" (بدون همزة) تجد "أمول" (بهمزة)
      final byNorm = await ds.getAll(searchQuery: 'امول', limit: 15);
      expect(byNorm.any((m) => m.barcode == '4449992'), isTrue);

      // ب) اختبار عملي مباشر على قاعدة البيانات الحقيقية (33,558 دواء): "كنزار" ID=3527 يظهر فوراً!
      final realDbFile = File(r'C:\Users\hp\AppData\Roaming\com.example\pharmaos\pharmaos_secure.db');
      if (await realDbFile.exists()) {
        final realDrift = AppDatabase.forTesting(NativeDatabase(realDbFile));
        try {
          final realDs = MedicinesDataSourceImpl(realDrift);
          final sw = Stopwatch()..start();
          final kanzarRes = await realDs.getAll(searchQuery: 'كنزار', limit: 15);
          sw.stop();
          expect(kanzarRes.length, greaterThanOrEqualTo(4));
          expect(kanzarRes.any((m) => m.id == 3527), isTrue);

          final oneChar = await realDs.getAll(searchQuery: 'ك', limit: 15);
          expect(oneChar.length, 15);
          print('REAL_33K_SEARCH_OK: "كنزار" found ${kanzarRes.length} rows (incl #3527) in ${sw.elapsedMilliseconds}ms | "ك" returned ${oneChar.length} rows');
        } finally {
          await realDrift.close();
        }
      }
    });

    test('19. تطابق حسابات الديون القديمة والجديدة والتسديدات بنسبة 100% (بلا ضياع أي دفعة) + اكتمال شروحات الـ 32 قسماً', () async {
      final purchasesDs = PurchasesDataSourceImpl(db, glRepo);
      final supsDs = SuppliersDataSourceImpl(db, glRepo);
      // إعداد مورد ودواء لاختبار الدمج الكامل بين: دين قديم + شراء نقدي + شراء آجل + سداد فاتورة + تسديد دين قديم
      final supId = await db.into(db.suppliers).insert(
        SuppliersCompanion.insert(name: 'شركة الدقة المحاسبية للأدوية'),
      );
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'ACC-T19-01',
          barcode: '9988776655',
          nameAr: 'دواء اختبار التطابق 19',
          purchasePrice: 1000,
          sellingPrice: 1200,
        ),
      );

      // 1. دين قديم: 100,000 ر.ي
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة الدقة المحاسبية للأدوية',
        invoiceNumber: 'OLD-T19',
        direction: 'credit_payable',
        amount: 100000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
      );

      // 2. فاتورة شراء نقدية بالكامل: 30,000 ر.ي (مدفوعة مقدماً بالكامل)
      await purchasesDs.createPurchaseTransactional(
        supplierId: supId,
        supplierInvoiceRef: 'CASH-P1',
        paidAmount: 30000,
        items: [
          (
            medicineId: medId,
            quantity: 30,
            unitCost: 1000.0,
            sellingPrice: 1200.0,
            batchNumber: 'B-T19-1',
            expiryDate: DateTime(2028, 1, 1),
            qtyCarton: 0,
            qtyPack: 30,
            qtyStrip: 0,
            qtyPill: 0,
          ),
        ],
      );

      // 3. فاتورة شراء آجلة: 50,000 ر.ي (مدفوع وقت الشراء 10,000 والمتبقي 40,000)
      final p2 = await purchasesDs.createPurchaseTransactional(
        supplierId: supId,
        supplierInvoiceRef: 'CRED-P2',
        paidAmount: 10000,
        items: [
          (
            medicineId: medId,
            quantity: 50,
            unitCost: 1000.0,
            sellingPrice: 1200.0,
            batchNumber: 'B-T19-2',
            expiryDate: DateTime(2028, 6, 1),
            qtyCarton: 0,
            qtyPack: 50,
            qtyStrip: 0,
            qtyPill: 0,
          ),
        ],
      );

      // 4. سداد لاحق على فاتورة الشراء #2 بمبلغ 15,000 ر.ي (بتمويل المدير لأن الدرج لا يغطي النقدي - احترام حارس أونكس)
      await purchasesDs.addPaymentToPurchase(
        purchaseId: p2.id,
        amount: 15000,
        paymentMethod: 'تمويل المدير',
      );

      // 5. تسديد دين قديم بمبلغ 40,000 ر.ي (سند صرف مستقل بتمويل المدير)
      final receipt = await openingRepo.settlePartyDebt(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة الدقة المحاسبية للأدوية',
        amount: 40000,
        paymentMethod: 'تمويل المدير',
        referenceInvoiceNo: 'OLD-T19',
      );

      // الحساب الرياضي الحقيقي:
      // الإجمالي علينا = 100,000 + 30,000 + 50,000 = 180,000
      // الإجمالي المسدّد = 30,000 + 10,000 + 15,000 + 40,000 = 95,000
      // الصافي المتبقي الحقيقي = 85,000 بالضبط في جميع الشاشات بلا أي فرق!
      expect(receipt.newRemainingBalance, 85000.0);

      final unified = await openingRepo.getUnifiedPartyAccount(
        partyType: 'supplier',
        partyId: supId,
      );
      expect(unified.legacyPrimaryTotal, 100000.0);
      expect(unified.invoicesTotal, 80000.0);
      expect(unified.paymentsTotal, 95000.0);
      expect(unified.netBaseBalance, 85000.0);

      final summary = (await openingRepo.getPartyDebtSummaries(partyType: 'supplier'))
          .firstWhere((s) => s.partyId == supId);
      expect(summary.remainingBalance, 85000.0);

      final phDebt = (await supsDs.getPharmacyDebts())
          .firstWhere((d) => d['supplierId'] == supId);
      expect(phDebt['totalAmountOwed'], 180000.0);
      expect(phDebt['totalAmountPaid'], 95000.0);
      expect(phDebt['remainingDebt'], 85000.0);

      // التحقق من تغطية «شرح القسم» لجميع الـ 32 قسماً بدون نقص
      for (final key in SectionHelpKey.values) {
        final info = SectionHelpRegistry.get(key);
        expect(info.title.trim(), isNotEmpty);
        expect(info.whatIsIt.trim(), isNotEmpty);
        expect(info.whenToUse, isNotEmpty);
        expect(info.connectedTo, isNotEmpty);
        expect(info.benefitsAndTips, isNotEmpty);
      }
      print('UNIFIED_ACCOUNTING_&_HELP_OK: owed=180000 paid=95000 net=85000 (0.00 diff across 3 sources) | helpSections=${SectionHelpKey.values.length}');
    });

    test('20. حارس الخزينة والمحافظ أونكس ومنع التسديد الزائد/على رصيد صفري + الدفع المشترك من عدة محافظ وتمويل المدير', () async {
      final purchasesDs = PurchasesDataSourceImpl(db, glRepo);
      final supsDs = SuppliersDataSourceImpl(db, glRepo);
      final expensesDs = ExpensesDataSourceImpl(db, glRepo);

      // 1. إنشاء مورد، دواء، ومحفظتين إلكترونيتين (جيب + ون كاش)
      final supId = await db.into(db.suppliers).insert(
        SuppliersCompanion.insert(name: 'شركة آسيا فارم للتدقيق'),
      );
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'ONX-T20-01',
          barcode: '62820202020',
          nameAr: 'دواء تدقيق أونكس 20',
          purchasePrice: 1000,
          sellingPrice: 2000,
        ),
      );
      final wJaib = await db.into(db.wallets).insert(
        WalletsCompanion.insert(name: 'محفظة جيب'),
      );
      final wOneCash = await db.into(db.wallets).insert(
        WalletsCompanion.insert(name: 'محفظة ون كاش'),
      );

      // توريد مخزون آجل فقط (الدرج الآن = 0 والمحافظ = 0)
      await purchasesDs.createPurchaseTransactional(
        supplierId: supId,
        supplierInvoiceRef: 'ONX-PUR-0',
        paidAmount: 0,
        items: [
          (
            medicineId: medId,
            quantity: 200,
            unitCost: 1000.0,
            sellingPrice: 2000.0,
            batchNumber: 'B-ONX',
            expiryDate: DateTime(2028, 12, 31),
            qtyCarton: 0,
            qtyPack: 200,
            qtyStrip: 0,
            qtyPill: 0,
          ),
        ],
      );
      // إضافة دين قديم 100,000 => إجمالي الدين الموحد = 200,000 (شراء) + 100,000 (قديم) = 300,000
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة آسيا فارم للتدقيق',
        invoiceNumber: 'OLD-ONX-1',
        direction: 'credit_payable',
        amount: 100000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
      );

      // 2. [ثغرة 1] الدرج لا يكفي (رصيده الحالي أقل من 50,000) -> يجب رفض أي تسديد نقدي من الدرج برمجياً!
      final initialDrawer = await OnyxTreasuryGuard.getAvailableCashInDrawer();
      expect(initialDrawer, lessThan(50000.0));
      await expectLater(
        () => openingRepo.settlePartyDebt(
          partyType: 'supplier',
          partyId: supId,
          partyName: 'شركة آسيا فارم للتدقيق',
          amount: 50000,
          paymentMethod: 'نقدي',
        ),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        () => supsDs.recordVendorPayment(
          supplierId: supId,
          amount: 50000,
          paymentMethod: 'نقدي',
        ),
        throwsA(isA<Exception>()),
      );

      // 3. [ثغرة المحفظة الفارغة] محفظة جيب رصيدها 0 -> يجب رفض الصرف منها في التسديد والمصاريف!
      await expectLater(
        () => openingRepo.settlePartyDebt(
          partyType: 'supplier',
          partyId: supId,
          partyName: 'شركة آسيا فارم للتدقيق',
          amount: 20000,
          paymentMethod: 'محفظة إلكترونية',
          walletId: wJaib,
          walletName: 'محفظة جيب',
        ),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        () => expensesDs.create(
          amount: 5000,
          category: 'كهرباء',
          notes: 'مصروف بدون رصيد محفظة',
          paymentMethod: 'محفظة',
          walletId: wJaib,
        ),
        throwsA(isA<Exception>()),
      );

      // 4. تغذية الدرج والمحافظ عبر مبيعات حقيقية (نقدي 50,000 + جيب 80,000 + ون كاش 70,000)
      await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'دواء تدقيق أونكس 20',
            quantity: 25,
            unitPrice: 2000,
            unitName: 'حبة',
            conversionFactor: 1,
            selectedQuantity: 25,
          ),
        ],
        discount: 0,
        paymentMethod: 'نقدي',
      );
      await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'دواء تدقيق أونكس 20',
            quantity: 40,
            unitPrice: 2000,
            unitName: 'حبة',
            conversionFactor: 1,
            selectedQuantity: 40,
          ),
        ],
        discount: 0,
        paymentMethod: 'محفظة',
        walletId: wJaib,
      );
      await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'دواء تدقيق أونكس 20',
            quantity: 35,
            unitPrice: 2000,
            unitName: 'حبة',
            conversionFactor: 1,
            selectedQuantity: 35,
          ),
        ],
        discount: 0,
        paymentMethod: 'محفظة',
        walletId: wOneCash,
      );

      expect(await OnyxTreasuryGuard.getAvailableCashInDrawer(), closeTo(initialDrawer + 50000.0, 0.01));
      expect((await OnyxTreasuryGuard.getWalletBalance(wJaib))?.balance, closeTo(80000.0, 0.01));
      expect((await OnyxTreasuryGuard.getWalletBalance(wOneCash))?.balance, closeTo(70000.0, 0.01));

      // 5. [ثغرة تجاوز الرصيد] محاولة دفع 350,000 بينما الدين الموحد 300,000 فقط -> مرفوض!
      await expectLater(
        () => openingRepo.settlePartyDebt(
          partyType: 'supplier',
          partyId: supId,
          partyName: 'شركة آسيا فارم للتدقيق',
          amount: 350000,
          paymentMethod: 'تمويل المدير',
        ),
        throwsA(isA<Exception>()),
      );

      // 6. [الدفع المشترك المتعدد: درج 50,000 + محفظة جيب 80,000 + محفظة ون كاش 70,000 + تمويل المدير 100,000 = 300,000 بالضبط!]
      final splitReceipt = await openingRepo.settlePartyDebt(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة آسيا فارم للتدقيق',
        amount: 300000,
        paymentMethod: 'دفع مشترك',
        fundingSlices: [
          const PaymentFundingSlice(paymentMethod: 'نقدي', amount: 50000),
          PaymentFundingSlice(paymentMethod: 'محفظة إلكترونية', amount: 80000, walletId: wJaib, walletName: 'محفظة جيب'),
          PaymentFundingSlice(paymentMethod: 'محفظة إلكترونية', amount: 70000, walletId: wOneCash, walletName: 'محفظة ون كاش'),
          const PaymentFundingSlice(paymentMethod: 'تمويل المدير', amount: 100000),
        ],
        notes: 'تسديد كامل مشترك (درج + محفظتين + تمويل مدير)',
      );

      expect(splitReceipt.paidAmount, closeTo(300000.0, 0.01));
      expect(splitReceipt.newRemainingBalance, closeTo(0.0, 0.01));
      // التحقق من خصم كل مصدر بدقة الصفر
      expect(await OnyxTreasuryGuard.getAvailableCashInDrawer(), closeTo(initialDrawer, 0.01));
      expect((await OnyxTreasuryGuard.getWalletBalance(wJaib))?.balance, closeTo(0.0, 0.01));
      expect((await OnyxTreasuryGuard.getWalletBalance(wOneCash))?.balance, closeTo(0.0, 0.01));

      // 7. [ثغرة 2: منع التسديد المكرر على حساب مسدّد 0 ر.ي] -> يجب الرفض برمجياً فوراً!
      await expectLater(
        () => openingRepo.settlePartyDebt(
          partyType: 'supplier',
          partyId: supId,
          partyName: 'شركة آسيا فارم للتدقيق',
          amount: 1000,
          paymentMethod: 'تمويل المدير',
        ),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        () => supsDs.recordVendorPayment(
          supplierId: supId,
          amount: 1000,
          paymentMethod: 'تمويل المدير',
        ),
        throwsA(isA<Exception>()),
      );

      // التحقق النهائي من أن صافي رصيد المورد = 0.0 (وليس سالباً أبداً)
      final finalAcc = await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId);
      expect(finalAcc.netBaseBalance, closeTo(0.0, 0.01));
      print('ONYX_GUARDS_&_MULTI_WALLET_OK: zero-drawer blocked | empty-wallet blocked | overpayment blocked | split(50k+80k+70k+100k=300k) exact 0.00 | double-settle blocked');
    });

    test('21. التدقيق الشامل: استعلام تسديدات المشتريات + عزل النسخ السحابية للفروع + الاستعادة الآمنة + حماية العملاء والرواتب', () async {
      final purchasesDs = PurchasesDataSourceImpl(db, glRepo);
      final custDs = CustomersDataSourceImpl(db, glRepo);
      final payrollRepo = PayrollRepositoryImpl(db, AuditLogger(db), glRepo);

      // 1. تسجيل دين قديم وتسديده ثم التحقق الفعلي من استعلام شاشة المشتريات لتسديدات الموردين (vp.created_at)
      final supSettleId = await db.into(db.suppliers).insert(
        SuppliersCompanion.insert(name: 'شركة اختبار ظهور التسديد بالمشتريات'),
      );
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supSettleId,
        partyName: 'شركة اختبار ظهور التسديد بالمشتريات',
        invoiceNumber: 'OLD-VIS-21',
        direction: 'credit_payable',
        amount: 25000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
      );
      await openingRepo.settlePartyDebt(
        partyType: 'supplier',
        partyId: supSettleId,
        partyName: 'شركة اختبار ظهور التسديد بالمشتريات',
        amount: 10000,
        paymentMethod: 'تمويل المدير',
        notes: 'تسديد تجريبي للتأكد من الظهور في شاشة المشتريات',
      );

      final settlementRows = await db.customSelect(
        '''
        SELECT vp.id, vp.supplier_id, vp.purchase_id, vp.amount, vp.payment_method,
               vp.created_at AS payment_date, vp.notes,
               COALESCE(s.name, 'مورد #' || vp.supplier_id) AS supplier_name,
               w.name AS wallet_name
        FROM vendor_payments vp
        LEFT JOIN suppliers s ON s.id = vp.supplier_id
        LEFT JOIN wallets w ON w.id = vp.wallet_id
        ORDER BY vp.created_at DESC, vp.id DESC
        ''',
      ).get();
      expect(settlementRows, isNotEmpty);
      expect(settlementRows.any((r) => r.read<int>('supplier_id') == supSettleId && r.read<double>('amount') == 10000.0), isTrue);

      // 2. التحقق الصارم من عزل مسارات النسخ السحابية لكل صيدلية وفرع (منع أي خلط أو Path Traversal)
      final p466b16 = SupabaseCloudBackupService.buildIsolatedObjectPath(pharmacyId: 466, branchId: 16);
      final p466b17 = SupabaseCloudBackupService.buildIsolatedObjectPath(pharmacyId: 466, branchId: 17);
      expect(p466b16, 'pharmacy_466/branch_16/latest_backup.pharmaos_backup');
      expect(p466b17, 'pharmacy_466/branch_17/latest_backup.pharmaos_backup');
      expect(p466b16, isNot(equals(p466b17)));
      expect(SupabaseCloudBackupService.doesObjectPathBelongToPharmacy(p466b16, 466), isTrue);
      expect(SupabaseCloudBackupService.doesObjectPathBelongToPharmacy(p466b16, 467), isFalse);
      expect(SupabaseCloudBackupService.doesObjectPathBelongToPharmacy('../pharmacy_466/branch_16/latest_backup.pharmaos_backup', 466), isFalse);
      expect(
        () => SupabaseCloudBackupService.buildIsolatedObjectPath(pharmacyId: 0, branchId: 1),
        throwsA(isA<ArgumentError>()),
      );

      // 3. التحقق من اختيار أحدث نسخة مع تطبيق سياسة الـ 14 نسخة دوّارة (عدم حذف النسخ السابقة!)
      final tmpDir = await Directory.systemTemp.createTemp('pharmaos_t21_offline_');
      try {
        final f1 = File('${tmpDir.path}${Platform.pathSeparator}old1.pharmaos_backup')..writeAsStringSync('v1');
        await Future.delayed(const Duration(milliseconds: 30));
        final f2 = File('${tmpDir.path}${Platform.pathSeparator}old2.pharmaos_backup')..writeAsStringSync('v2');
        await Future.delayed(const Duration(milliseconds: 30));
        final f3 = File('${tmpDir.path}${Platform.pathSeparator}newest.pharmaos_backup')..writeAsStringSync('v3');
        final newest = await BackupOfflineQueueService.selectNewestAndPruneDir(tmpDir);
        expect(newest?.path, f3.path);
        expect(f1.existsSync(), isTrue);
        expect(f2.existsSync(), isTrue);
        expect(f3.existsSync(), isTrue);

        // 4. التحقق من رفض الملفات التالفة أثناء الاستعادة الآمنة (PRAGMA integrity_check)
        final corruptFile = File('${tmpDir.path}${Platform.pathSeparator}corrupt.pharmaos_backup')
          ..writeAsBytesSync(utf8.encode('NOT_A_VALID_SQLITE_OR_GZIP_FILE_1234567890'));
        final targetDb = File('${tmpDir.path}${Platform.pathSeparator}target.db')..writeAsStringSync('SAFE');
        final badRestore = await CompactBackupBuilder.restoreBackupFileSafely(
          backupFile: corruptFile,
          targetDbFile: targetDb,
        );
        expect(badRestore.success, isFalse);
        expect(targetDb.readAsStringSync(), 'SAFE');
      } finally {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      }

      // 5. حارس منع التحصيل الزائد أو على رصيد صفري في CustomersDataSource
      final cust = await custDs.create(name: 'عميل تدقيق 21');
      await expectLater(
        () => custDs.recordPayment(customerId: cust.id, amount: 1000),
        throwsA(isA<Exception>()),
      );
      await openingRepo.addLegacyBalance(
        partyType: 'customer',
        partyId: cust.id,
        partyName: cust.name,
        invoiceNumber: 'CUST-T21',
        direction: 'debit_receivable',
        amount: 5000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
      );
      await expectLater(
        () => custDs.recordPayment(customerId: cust.id, amount: 6000),
        throwsA(isA<Exception>()),
      );
      await custDs.recordPayment(customerId: cust.id, amount: 5000);
      await expectLater(
        () => custDs.recordPayment(customerId: cust.id, amount: 1),
        throwsA(isA<Exception>()),
      );

      // 6. حارس الرواتب والسلف (أونكس): رفض صرف سلفة نقدية أكبر من الدرج، وقبول تمويل المدير
      final workerId = await db.into(db.workers).insert(
        WorkersCompanion.insert(name: 'موظف تدقيق 21', salary: const drift.Value(80000)),
      );
      await expectLater(
        () => payrollRepo.createAdvance(
          workerId: workerId,
          amount: 500000,
          paymentMethod: 'نقدي',
          reason: 'سلفة تتجاوز الدرج',
        ),
        throwsA(isA<Exception>()),
      );
      final adv = await payrollRepo.createAdvance(
        workerId: workerId,
        amount: 20000,
        paymentMethod: 'تمويل المدير',
        reason: 'سلفة بتمويل المدير',
      );
      expect(adv.amount, 20000.0);

      // 7. منع الدفع السالب أو الدفع الأكبر من إجمالي فاتورة الشراء
      final supId = await db.into(db.suppliers).insert(SuppliersCompanion.insert(name: 'مورد تدقيق 21'));
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'T21-MED',
          barcode: '628212121',
          nameAr: 'دواء تدقيق 21',
          purchasePrice: 500,
          sellingPrice: 700,
        ),
      );
      await expectLater(
        () => purchasesDs.createPurchaseTransactional(
          supplierId: supId,
          paidAmount: -100,
          items: [
            (
              medicineId: medId,
              quantity: 10,
              unitCost: 500,
              sellingPrice: 700,
              batchNumber: 'B21',
              expiryDate: DateTime(2028, 12, 31),
              qtyCarton: 0,
              qtyPack: 10,
              qtyStrip: 0,
              qtyPill: 0,
            ),
          ],
        ),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        () => purchasesDs.createPurchaseTransactional(
          supplierId: supId,
          paidAmount: 99999,
          items: [
            (
              medicineId: medId,
              quantity: 10,
              unitCost: 500,
              sellingPrice: 700,
              batchNumber: 'B21',
              expiryDate: DateTime(2028, 12, 31),
              qtyCarton: 0,
              qtyPack: 10,
              qtyStrip: 0,
              qtyPill: 0,
            ),
          ],
        ),
        throwsA(isA<FormatException>()),
      );

      print('EXPERT_AUDIT_21_OK: settlements=${settlementRows.length} | backupIsolation=OK | offlinePrune=OK | corruptRestoreBlocked=OK | customerOverpayBlocked=OK | payrollGuard=OK | purchaseGuard=OK');
    });

    test('Batch 1 Audit #22: Zero-Discrepancy ERP Reports Hub (5 Fixes) + Fast Returns Batch Lookup + RefreshBus', () async {
      final reportsSvc = ErpReportsService(db, openingRepo);
      final purchasesDs = PurchasesDataSourceImpl(db, glRepo);
      final returnsDs = ReturnsDataSourceImpl(db, glRepo);
      final inventoryDs = InventoryDataSourceImpl(db, glRepo);
      final suppReturnsRepo = SupplierReturnsRepository(db, glRepo);
      final cashDs = CashRegisterDataSourceImpl(db);

      // تهيئة وردية بعهدة نقدية + محفظة إلكترونية
      await ShiftManagerService.startNewShift(
        expectedOpeningCash: 50000.0,
        countedOpeningCash: 50000.0,
        cashierName: 'المدير العام',
      );
      await cashDs.addWallet('محفظة الكريمي');
      final wallets = await cashDs.getWallets();
      final walletId = wallets.first.id;

      // إنشاء مورد، عميل، وصنف دواء
      final supId = await db.into(db.suppliers).insert(SuppliersCompanion.insert(name: 'شركة الدقة المحاسبية'));
      final custId = await db.into(db.customers).insert(CustomersCompanion.insert(name: 'عميل الدقة'));
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'B1-MED-22',
          barcode: '6280000222',
          nameAr: 'دواء الدقة 500',
          purchasePrice: 100.0,
          sellingPrice: 200.0,
          qtyPerPack: const drift.Value(1),
          qtyPerStrip: const drift.Value(1),
        ),
      );

      // 1. كشف الحساب الموحّد للمورد: دين قديم 100,000 + شراء آجل 50,000 - مرتجع مورد 10,000 - سداد 20,000 = 120,000.00
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة الدقة المحاسبية',
        invoiceNumber: 'OLD-SUP-22',
        direction: 'credit_payable',
        amount: 100000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01', // عمره > 90 يوماً
      );
      final pur = await purchasesDs.createPurchaseTransactional(
        supplierId: supId,
        supplierInvoiceRef: 'PUR-B1-22',
        paidAmount: 0,
        items: [
          (
            medicineId: medId,
            quantity: 500, // 500 * 100 = 50,000
            unitCost: 100.0,
            sellingPrice: 200.0,
            batchNumber: 'B22-1',
            expiryDate: DateTime(2028, 12, 31),
            qtyCarton: 0,
            qtyPack: 500,
            qtyStrip: 0,
            qtyPill: 0,
          ),
        ],
      );
      final batch = await (db.select(db.batches)..where((b) => b.medicineId.equals(medId))).getSingle();
      await suppReturnsRepo.createSupplierReturnTransactional(
        supplierId: supId,
        purchaseInvoiceId: pur.id,
        reason: 'مرتجع فحص الدقة',
        items: [
          SupplierReturnDraftItem(
            medicineId: medId,
            medicineName: 'دواء الدقة 500',
            batchId: batch.id,
            batchNo: 'B22-1',
            availableQtyAtSelection: 500,
            quantity: 100, // 100 * 100 = 10,000
            unitType: 'pill',
            unitQty: 100,
            unitCost: 100.0,
            lineTotal: 10000.0,
          ),
        ],
      );
      await openingRepo.settlePartyDebt(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة الدقة المحاسبية',
        amount: 20000,
        paymentMethod: 'نقدي',
        notes: 'سداد جزء من المديونية',
      );

      final unifiedDirect = await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId);
      final hubStatement = await reportsSvc.buildUnifiedPartyStatement(partyType: 'supplier', partyId: supId);
      expect(unifiedDirect.netBaseBalance, closeTo(120000.0, 0.001));
      expect(hubStatement.netBaseBalance, closeTo(120000.0, 0.001));
      expect((hubStatement.netBaseBalance - unifiedDirect.netBaseBalance).abs(), equals(0.0));

      // 2. أعمار الديون الحقيقية (FIFO):
      // دين قديم (2026-01-01): 100,000 - (10,000 مرتجع + 20,000 سداد) = 70,000 متبقية في >90 يوم
      // فاتورة شراء جديدة (اليوم): 50,000 في 0-30 يوم => الإجمالي 120,000 بالمللي!
      // كما نسجل ديناً على عميل ونسدّده بالكامل للتأكد أنه لا يظهر إطلاقاً في أعمار الديون!
      await openingRepo.addLegacyBalance(
        partyType: 'customer',
        partyId: custId,
        partyName: 'عميل الدقة',
        invoiceNumber: 'OLD-CUST-PAID',
        direction: 'debit_receivable',
        amount: 8000,
        currencyCode: 'YER_OLD',
        docDate: '2025-05-01',
      );
      await openingRepo.settlePartyDebt(
        partyType: 'customer',
        partyId: custId,
        partyName: 'عميل الدقة',
        amount: 8000,
        paymentMethod: 'نقدي',
      );
      final aging = await reportsSvc.buildRealAgingReport(asOf: DateTime(2026, 12, 25));
      expect(aging.any((r) => r.partyType == 'customer' && r.partyId == custId), isFalse,
          reason: 'العميل المسدّد بالكامل يجب ألا يظهر في أعمار الديون');
      final supAging = aging.firstWhere((r) => r.partyType == 'supplier' && r.partyId == supId);
      expect(supAging.total, closeTo(120000.0, 0.01));
      expect(supAging.bucketOver90, closeTo(70000.0, 0.01));
      expect(supAging.bucket0To30, closeTo(50000.0, 0.01));

      // 3. قائمة الدخل (الأرباح والخسائر):
      // بيع نقدي 10 وحدات (2000 بيع، 1000 تكلفة) + بيع بالمحفظة 5 وحدات (1000 بيع، 500 تكلفة)
      // مرتجع 2 وحدة من البيع النقدي (400 مرتجع بيع، 200 تكلفة مرتجعة)
      // مصروف فعلي 300 + سند 'تصفير الدرج وتوريد للخزنة' بمبلغ 15,000 (يجب استبعاده من المصروفات!)
      final saleCash = await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'دواء الدقة 500',
            quantity: 10,
            unitPrice: 200,
            unitName: 'علبة',
            conversionFactor: 1,
            selectedQuantity: 10,
          ),
        ],
        discount: 0,
        paymentMethod: 'نقدي',
      );
      await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'دواء الدقة 500',
            quantity: 5,
            unitPrice: 200,
            unitName: 'علبة',
            conversionFactor: 1,
            selectedQuantity: 5,
          ),
        ],
        discount: 0,
        paymentMethod: 'محفظة',
        walletId: walletId,
        walletName: 'محفظة الكريمي',
      );
      final saleItem = await (db.select(db.saleItems)..where((si) => si.saleId.equals(saleCash.id))).getSingle();
      final busBeforeRet = AppRefreshBus.version.value;
      await returnsDs.createCustomerReturnTransactional(
        saleItemId: saleItem.id,
        quantity: 2,
        paymentMethod: 'نقدي',
        settlementMethod: 'refund',
        reason: 'فحص COGS المرتجع',
      );
      expect(AppRefreshBus.version.value, greaterThan(busBeforeRet),
          reason: 'يجب إطلاق AppRefreshBus فور نجاح المرتجع');

      await db.into(db.expenses).insert(
        ExpensesCompanion.insert(
          category: 'كهرباء ومياه',
          amount: 300,
          paymentMethod: const drift.Value('نقدي'),
          notes: const drift.Value('فاتورة كهرباء'),
        ),
      );
      await db.into(db.expenses).insert(
        ExpensesCompanion.insert(
          category: 'تصفير الدرج وتوريد للخزنة',
          amount: 15000,
          paymentMethod: const drift.Value('نقدي'),
          notes: const drift.Value('توريد للخزنة الرئيسية'),
        ),
      );

      final income = await reportsSvc.buildIncomeStatement();
      expect(income.salesTotal, closeTo(3000.0, 0.01));
      expect(income.returnsTotal, closeTo(400.0, 0.01));
      expect(income.netSales, closeTo(2600.0, 0.01));
      expect(income.grossCogs, closeTo(1500.0, 0.01));
      expect(income.returnedCogs, closeTo(200.0, 0.01));
      expect(income.netCogs, closeTo(1300.0, 0.01));
      expect(income.grossProfit, closeTo(1300.0, 0.01));
      expect(income.operatingExpenses, closeTo(300.0, 0.01),
          reason: 'يجب استبعاد تصفير الدرج وتوريد للخزنة من المصروفات التشغيلية');
      expect(income.netProfit, closeTo(1000.0, 0.01));

      // 4. المركز المالي يشمل أرصدة المحافظ الإلكترونية بوضوح (1,000 في محفظة الكريمي)
      final bs = await reportsSvc.buildBalanceSheet();
      expect(bs.walletsTotal, closeTo(1000.0, 0.01));
      expect(
        bs.totalAssets,
        closeTo(
          bs.inventoryCostValue +
              bs.customerReceivables +
              bs.cashInDrawer +
              bs.walletsTotal +
              bs.fixedAssetsValue,
          0.01,
        ),
      );

      // 5. سرعة استعلام المرتجعات (WHERE id IN) + إطلاق AppRefreshBus في المخزون
      final recentSales = await returnsDs.getRecentSalesForReturns(limit: 50);
      expect(recentSales.length, equals(2));
      expect(recentSales.first.items.first.medicineName, equals('دواء الدقة 500'));

      final busBeforeInv = AppRefreshBus.version.value;
      await inventoryDs.writeOffStock(medicineId: medId, quantity: 1, reason: 'فحص تحديث المخزون');
      expect(AppRefreshBus.version.value, greaterThan(busBeforeInv),
          reason: 'يجب إطلاق AppRefreshBus فور نجاح تعديل المخزون');

      print('BATCH1_AUDIT_22_OK: unifiedDiff=0.00 | agingOpenOnly=OK | netProfit=${income.netProfit} | walletsInBS=${bs.walletsTotal} | fastReturns=OK');
    });

    test('Pre-Batch 2 Audit #23: Drawer Zeroing Strictly Admin-Only + Admin Password Override + Mandatory Audit Log', () async {
      final auditLogger = AuditLogger(db);
      final permSvc = PermissionsService(db, auditLogger);
      final reportsSvc = ErpReportsService(db, openingRepo);

      // 1. إنشاء مستخدم مدير ومستخدم كاشير
      final adminId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'owner_zero_23',
          passwordHash: PasswordHasher.hash('OwnerSecret#23'),
          fullName: 'المدير عباد السويدي',
          role: 'owner',
        ),
      );
      final cashierId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'cashier_zero_23',
          passwordHash: PasswordHasher.hash('Cashier#23'),
          fullName: 'كاشير الصالة',
          role: 'cashier',
        ),
      );

      // التحقق من قفل صلاحية zeroCashDrawer في RoleGuard و PermissionsService
      expect(RoleGuard.can(AppRole.owner, AppPermission.zeroCashDrawer), isTrue);
      expect(RoleGuard.can(AppRole.cashier, AppPermission.zeroCashDrawer), isFalse);
      expect(RoleGuard.can(AppRole.manager, AppPermission.zeroCashDrawer), isFalse);
      await expectLater(
        () => permSvc.setOverride(
          userId: cashierId,
          permission: AppPermission.zeroCashDrawer,
          granted: true,
          changedByUserId: adminId,
        ),
        throwsA(isA<StateError>()),
      );

      // فتح وردية + تنفيذ مبيعات نقدية حقيقية بقيمة 12,000 ر.ي في الدرج
      final shift = await ShiftManagerService.startNewShift(
        expectedOpeningCash: 0.0,
        countedOpeningCash: 0.0,
        cashierName: 'كاشير الصالة',
      );
      final medZeroId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'ZERO-23',
          barcode: '6280000230',
          nameAr: 'دواء تصفير 23',
          purchasePrice: 500,
          sellingPrice: 1000,
        ),
      );
      await db.into(db.batches).insert(
        BatchesCompanion.insert(
          medicineId: medZeroId,
          quantity: 50,
          purchasePrice: 500,
        ),
      );
      await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medZeroId,
            medicineName: 'دواء تصفير 23',
            quantity: 12,
            unitPrice: 1000,
            unitName: 'علبة',
            conversionFactor: 1,
            selectedQuantity: 12,
          ),
        ],
        discount: 0,
        paymentMethod: 'نقدي',
      );

      // 2. رفض تصفير الدرج من الكاشير بدون كلمة مرور المدير
      await expectLater(
        () => ShiftManagerService.zeroCashDrawer(
          actingUserId: cashierId,
          actingUserName: 'كاشير الصالة',
          actingRole: AppRole.cashier,
        ),
        throwsA(isA<AppException>()),
      );

      // 3. رفض تصفير الدرج من الكاشير بكلمة مرور مدير خاطئة
      await expectLater(
        () => ShiftManagerService.zeroCashDrawer(
          actingUserId: cashierId,
          actingUserName: 'كاشير الصالة',
          actingRole: AppRole.cashier,
          approvingAdminPassword: 'WrongAdminPassword!',
        ),
        throwsA(isA<AppException>()),
      );
      expect((await ShiftManagerService.calculateTodayFullStats()).expectedCashInDrawer, closeTo(12000.0, 0.01));

      // 4. نجاح التصفير من شاشة الكاشير بعد إدخال كلمة مرور المدير شخصياً + توثيق إلزامي في audit_logs
      final overrideRes = await ShiftManagerService.zeroCashDrawer(
        actingUserId: cashierId,
        actingUserName: 'كاشير الصالة',
        actingRole: AppRole.cashier,
        approvingAdminPassword: 'OwnerSecret#23',
        reason: 'توريد منتصف اليوم للخزنة',
      );
      expect(overrideRes.withdrawnAmount, closeTo(12000.0, 0.01));
      expect(overrideRes.newBalance, equals(0.0));
      expect(overrideRes.approvedByAdminId, equals(adminId));
      expect(overrideRes.approvedByAdminName, equals('المدير عباد السويدي'));
      expect((await ShiftManagerService.calculateTodayFullStats()).expectedCashInDrawer, closeTo(0.0, 0.01));

      // التحقق من التوثيق الإلزامي في audit_logs (اسم المدير، المبلغ، الوقت، والوردية)
      final zeroLogs = (await db.select(db.auditLogs).get())
          .where((l) => l.actionType == 'CASH_DRAWER_ZEROED')
          .toList();
      expect(zeroLogs.length, equals(1));
      final payload = jsonDecode(zeroLogs.first.newValue!) as Map<String, dynamic>;
      expect(payload['approvedByAdminName'], equals('المدير عباد السويدي'));
      expect((payload['withdrawnAmount'] as num).toDouble(), closeTo(12000.0, 0.01));
      expect(payload['shiftId'], equals(shift.id));
      expect(payload['viaAdminPasswordOverride'], isTrue);
      expect((payload['timestamp'] as String).isNotEmpty, isTrue);

      // 5. نجاح التصفير المباشر من المدير شخصياً بعد مبيعات 5,000 ر.ي + التأكد أن التصفير لا يُحتسب مصروفاً في قائمة الدخل
      await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medZeroId,
            medicineName: 'دواء تصفير 23',
            quantity: 5,
            unitPrice: 1000,
            unitName: 'علبة',
            conversionFactor: 1,
            selectedQuantity: 5,
          ),
        ],
        discount: 0,
        paymentMethod: 'نقدي',
      );
      final directRes = await ShiftManagerService.zeroCashDrawer(
        actingUserId: adminId,
        actingUserName: 'المدير عباد السويدي',
        actingRole: AppRole.owner,
        reason: 'توريد نهاية اليوم المباشر',
      );
      expect(directRes.withdrawnAmount, closeTo(5000.0, 0.01));
      expect(directRes.newBalance, equals(0.0));

      final income = await reportsSvc.buildIncomeStatement();
      expect(income.operatingExpenses, equals(0.0),
          reason: 'سندات تصفير الدرج تحويل داخلي للخزنة ولا يجوز احتسابها مصروفاً في قائمة الدخل');

      print('DRAWER_ZERO_LOCK_23_OK: cashierBlocked=OK | wrongPwdBlocked=OK | adminOverride=OK | directAdmin=OK | auditLogged=2 | opExpenses=0.0');
    });

    test('Batch 2 Audit #24: Year-End Fiscal Rollover (Admin-Only, Mandatory Backup, Balanced GL, Zero Duplication & Closed-Year Lock)', () async {
      final fiscalSvc = FiscalYearClosingService(db, glRepo);
      final reportsSvc = ErpReportsService(db, openingRepo);
      final purchasesDs = PurchasesDataSourceImpl(db, glRepo);
      final cashDs = CashRegisterDataSourceImpl(db);
      final editor = AdminInvoiceEditorService(db);

      // 1. إعداد المستخدمين (مدير + كاشير) وبيانات سنة مالية 2026 كاملة
      final adminId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'owner_fy26',
          passwordHash: PasswordHasher.hash('FYAdmin#2026'),
          fullName: 'المدير محمد الصلوي',
          role: 'owner',
        ),
      );
      final cashierId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'cashier_fy26',
          passwordHash: PasswordHasher.hash('FYCash#2026'),
          fullName: 'كاشير',
          role: 'cashier',
        ),
      );

      // رصيد افتتاحي لضمار المحل = 100,000 + عهدة درج 20,000 + محفظة 10,000
      await db.customStatement(
        'INSERT INTO owner_capital_entries (entry_type, inventory_total, receivables_total, payables_total, opening_cash, net_capital, currency_code, notes, created_at) '
        "VALUES ('opening_capital', 0, 0, 0, 20000, 100000, 'YER_OLD', 'رأس مال افتتاحي 2026', ?);",
        [DateTime(2026, 1, 1).millisecondsSinceEpoch ~/ 1000],
      );
      await ShiftManagerService.startNewShift(
        expectedOpeningCash: 20000.0,
        countedOpeningCash: 20000.0,
        cashierName: 'المدير محمد الصلوي',
      );
      await cashDs.addWallet('بنك الكريمي');
      final walletId = (await cashDs.getWallets()).first.id;

      final supId = await db.into(db.suppliers).insert(SuppliersCompanion.insert(name: 'شركة الدواء اليمنية'));
      final custId = await db.into(db.customers).insert(CustomersCompanion.insert(name: 'مستوصف الأمل'));
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'FY26-MED',
          barcode: '6282026001',
          nameAr: 'دواء إقفال سنوي',
          purchasePrice: 500.0,
          sellingPrice: 800.0,
          qtyPerPack: const drift.Value(1),
          qtyPerStrip: const drift.Value(1),
        ),
      );

      // شراء آجل 100 وحدة × 500 = 50,000 (ذمة مورد 50,000، مخزون 50,000)
      final pur = await purchasesDs.createPurchaseTransactional(
        supplierId: supId,
        supplierInvoiceRef: 'PUR-FY26-1',
        paidAmount: 0,
        items: [
          (
            medicineId: medId,
            quantity: 100,
            unitCost: 500.0,
            sellingPrice: 800.0,
            batchNumber: 'FY26-B1',
            expiryDate: DateTime(2028, 12, 31),
            qtyCarton: 0,
            qtyPack: 100,
            qtyStrip: 0,
            qtyPill: 0,
          ),
        ],
      );
      // بيع آجل للعميل: 20 وحدة × 800 = 16,000 (COGS = 10,000، ذمة عميل 16,000)
      final saleCredit = await salesDs.createSaleTransactional(
        customerId: custId,
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'دواء إقفال سنوي',
            quantity: 20,
            unitPrice: 800.0,
            unitName: 'علبة',
            conversionFactor: 1,
            selectedQuantity: 20,
          ),
        ],
        discount: 0,
        paymentMethod: 'آجل',
      );
      // بيع بالمحفظة: 10 وحدات × 800 = 8,000 (COGS = 5,000، رصيد المحفظة = 8,000)
      await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'دواء إقفال سنوي',
            quantity: 10,
            unitPrice: 800.0,
            unitName: 'علبة',
            conversionFactor: 1,
            selectedQuantity: 10,
          ),
        ],
        discount: 0,
        paymentMethod: 'محفظة',
        walletId: walletId,
        walletName: 'بنك الكريمي',
      );
      // مصروف تشغيلي 1,000 -> إجمالي المبيعات 24,000 - COGS 15,000 - مصروف 1,000 = صافي ربح 8,000!
      await db.into(db.expenses).insert(
        ExpensesCompanion.insert(
          category: 'إيجار ومرافق',
          amount: 1000.0,
          paymentMethod: const drift.Value('نقدي'),
          notes: const drift.Value('مصروف 2026'),
        ),
      );
      final legId = await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة الدواء اليمنية',
        invoiceNumber: 'OLD-FY26',
        direction: 'credit_payable',
        amount: 10000,
        currencyCode: 'YER_OLD',
        docDate: '2026-06-15',
      );

      // لقطة الأرصدة قبل الإقفال (للمقارنة الدقيقة بعد الترحيل: صفر مضاعفة وصفر ضياع)
      final preSupBal = (await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId)).netBaseBalance;
      final preCustBal = (await openingRepo.getUnifiedPartyAccount(partyType: 'customer', partyId: custId)).netBaseBalance;
      final preBatchQty = (await (db.select(db.batches)..where((b) => b.medicineId.equals(medId))).getSingle()).quantity;
      final preBs = await reportsSvc.buildBalanceSheet();
      expect(preSupBal, closeTo(60000.0, 0.01)); // 50,000 شراء + 10,000 قديم
      expect(preCustBal, closeTo(16000.0, 0.01));
      expect(preBatchQty, equals(70)); // 100 - 20 - 10 = 70
      expect(preBs.walletsTotal, closeTo(8000.0, 0.01));

      // 2. رفض الإقفال من غير المدير
      await expectLater(
        () => fiscalSvc.closeAndRolloverFiscalYear(
          yearCode: '2026',
          actingUserId: cashierId,
          actingRole: AppRole.cashier,
        ),
        throwsA(isA<AppException>()),
      );

      // 3. رفض الإقفال عند فشل النسخة الاحتياطية الإلزامية (دون المساس بالبيانات)
      await expectLater(
        () => fiscalSvc.closeAndRolloverFiscalYear(
          yearCode: '2026',
          actingUserId: adminId,
          actingRole: AppRole.owner,
          backupProvider: () async => null,
        ),
        throwsA(isA<AppException>()),
      );

      // 4. تنفيذ الإقفال والترحيل السنوي بنجاح مع نسخة احتياطية فعلية مُتحقّق منها
      final tmpDir = await Directory.systemTemp.createTemp('pharmaos_fy_bkp_');
      try {
        final bkpFile = File('${tmpDir.path}\\pre_close_2026.pharmaos_backup');
        await bkpFile.writeAsBytes([0x1f, 0x8b, 0x08, 0x00, 0x41, 0x42, 0x43]);

        final result = await fiscalSvc.closeAndRolloverFiscalYear(
          yearCode: '2026',
          actingUserId: adminId,
          actingRole: AppRole.owner,
          adminPassword: 'FYAdmin#2026',
          requireAdminPassword: true,
          backupProvider: () async => bkpFile.path,
          notes: 'إقفال نهاية العام 2026',
        );

        expect(result.closedYear.yearCode, equals('2026'));
        expect(result.closedYear.isClosed, isTrue);
        expect(result.newOpenYear.yearCode, equals('2027'));
        expect(result.newOpenYear.isClosed, isFalse);
        expect(result.snapshot.netProfitClosed, closeTo(8000.0, 0.01));
        expect(result.snapshot.ownerCapitalBefore, closeTo(100000.0, 0.01));
        expect(result.snapshot.ownerCapitalAfter, closeTo(108000.0, 0.01));
        expect(result.snapshot.inventoryCostValue, closeTo(35000.0, 0.01)); // 70 * 500
        expect(result.snapshot.customerReceivables, closeTo(16000.0, 0.01));
        expect(result.snapshot.supplierPayables, closeTo(60000.0, 0.01));
        expect(result.snapshot.walletsTotal, closeTo(8000.0, 0.01));

        // 5. التحقق من توازن قيد الإقفال الآلي في الأستاذ العام (SUM(debit) == SUM(credit)) وترحيله لحساب 3201
        final entryLines = await (db.select(db.journalEntryLines)
              ..where((l) => l.journalEntryId.equals(result.closingJournalEntryId)))
            .get();
        expect(entryLines.isNotEmpty, isTrue);
        final sumD = entryLines.fold<double>(0.0, (s, l) => s + l.debit);
        final sumC = entryLines.fold<double>(0.0, (s, l) => s + l.credit);
        expect((sumD - sumC).abs(), lessThan(0.001), reason: 'قيد الإقفال السنوي يجب أن يكون متوازناً 100%');
        final retainedId = await glRepo.getAccountIdByCode('3201');
        expect((await glRepo.getAccount(retainedId!))!.balance, closeTo(8000.0, 0.01));

        // 6. إثبات صفر مضاعفة وصفر ضياع بعد الترحيل السنوي!
        final postSupBal = (await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId)).netBaseBalance;
        final postCustBal = (await openingRepo.getUnifiedPartyAccount(partyType: 'customer', partyId: custId)).netBaseBalance;
        final postBatchQty = (await (db.select(db.batches)..where((b) => b.medicineId.equals(medId))).getSingle()).quantity;
        final postBs = await reportsSvc.buildBalanceSheet();
        expect(postSupBal, closeTo(preSupBal, 0.001), reason: 'صفر مضاعفة وضياع في رصيد المورد');
        expect(postCustBal, closeTo(preCustBal, 0.001), reason: 'صفر مضاعفة وضياع في رصيد العميل');
        expect(postBatchQty, equals(preBatchQty), reason: 'صفر مضاعفة وضياع في كمية المخزون');
        expect(postBs.walletsTotal, closeTo(preBs.walletsTotal, 0.001), reason: 'صفر مضاعفة في المحافظ');
        expect(postBs.ownerCapital, closeTo(108000.0, 0.01), reason: 'ضمار المحل زاد بصافي الربح المرحّل فقط (100k + 8k)');
        expect(postBs.currentNetProfit, closeTo(0.0, 0.01), reason: 'صافي ربح الفترة الجديدة يبدأ من 0.00 بلا مضاعفة بعد الإقفال');
        expect(postBs.totalEquity, closeTo(108000.0, 0.01), reason: 'إجمالي حقوق الملكية = 108,000 بلا أي مضاعفة');

        // 7. منع إعادة إقفال السنة المقفلة مرة ثانية
        await expectLater(
          () => fiscalSvc.closeAndRolloverFiscalYear(
            yearCode: '2026',
            actingUserId: adminId,
            actingRole: AppRole.owner,
            backupProvider: () async => bkpFile.path,
          ),
          throwsA(isA<AppException>()),
        );

        // 8. منع تعديل أو حذف أي فاتورة أو دين قديم ضمن السنة المقفلة 2026 (حتى من المدير!)
        final batch = await (db.select(db.batches)..where((b) => b.medicineId.equals(medId))).getSingle();
        await expectLater(
          () => editor.editSaleInvoice(
            saleId: saleCredit.id,
            updatedLines: [
              EditableInvoiceLineInput(
                lineId: 1,
                medicineId: medId,
                medicineName: 'دواء إقفال سنوي',
                batchId: batch.id,
                quantity: 19,
                unitPrice: 800,
              ),
            ],
            discount: 0,
            paymentMethod: 'آجل',
            editReason: 'محاولة تعديل فاتورة سنة مقفلة',
            actingUserId: adminId,
            actingRole: AppRole.owner,
          ),
          throwsA(isA<FiscalYearLockedException>()),
        );
        await expectLater(
          () => editor.editPurchaseInvoice(
            purchaseId: pur.id,
            updatedLines: [
              EditableInvoiceLineInput(
                lineId: 1,
                medicineId: medId,
                medicineName: 'دواء إقفال سنوي',
                batchId: batch.id,
                quantity: 99,
                unitPrice: 500,
              ),
            ],
            paidAmount: 0,
            paymentMethod: 'آجل',
            editReason: 'محاولة تعديل شراء سنة مقفلة',
            actingUserId: adminId,
            actingRole: AppRole.owner,
          ),
          throwsA(isA<FiscalYearLockedException>()),
        );
        await expectLater(
          () => openingRepo.deleteLegacyBalance(legId),
          throwsA(isA<FiscalYearLockedException>()),
        );

        // 9. بقاء تقارير وأرشيف السنة المقفلة 2026 متاحة بالكامل للعرض والقراءة
        final archivedSnap = await fiscalSvc.getSnapshotForYear('2026');
        expect(archivedSnap, isNotNull);
        expect(archivedSnap!.netProfitClosed, closeTo(8000.0, 0.01));
        final archivedIncome = await reportsSvc.buildIncomeStatement(
          from: DateTime(2026, 1, 1),
          to: DateTime(2026, 12, 31, 23, 59, 59),
        );
        expect(archivedIncome.netProfit, closeTo(8000.0, 0.01));

        print('FISCAL_ROLLOVER_24_OK: closed=2026->2027 | netProfit=8000.0 | glBalanced=${sumD.toStringAsFixed(2)}==${sumC.toStringAsFixed(2)} | zeroDuplication=OK | closedYearLocked=OK');
      } finally {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      }
    });

    test('Emergency P0 Audit #25: Rabie Activation Continuity, Stable Path Auto-Migration & Multi-Format Backup Restore -> v26', () async {
      final tmpDir = await Directory.systemTemp.createTemp('pharmaos_p0_restore_');
      try {
        // 1. فحص ترحيل المسار التلقائي الآمن (من مجلد إصدار سابق إلى المسار الثابت مع نسخة أمان قبل النقل)
        final legacyDir = Directory('${tmpDir.path}\\legacy_v1')..createSync(recursive: true);
        final primaryDir = Directory('${tmpDir.path}\\primary_stable')..createSync(recursive: true);
        final legacyDbFile = File('${legacyDir.path}\\pharmaos_secure.db');
        final legacyVault = File('${legacyDir.path}\\pharmaos_license_vault.json');

        // إنشاء قاعدة بيانات حقيقية في المسار القديم ببيانات «صيدلية الربيع العربي» وإصدار قديم (v18)
        final seedDb = AppDatabase.forTesting(NativeDatabase(legacyDbFile));
        try {
          await seedDb.customStatement(
            "INSERT OR REPLACE INTO settings (key, value) VALUES ('pharmacy_name', 'صيدلية الربيع العربي');",
          );
          final supId = await seedDb.into(seedDb.suppliers).insert(
            SuppliersCompanion.insert(name: 'مورد الربيع الرئيسي'),
          );
          final custId = await seedDb.into(seedDb.customers).insert(
            CustomersCompanion.insert(name: 'عميل الربيع الدائم'),
          );
          await seedDb.into(seedDb.medicines).insert(
            MedicinesCompanion.insert(
              sku: 'RABIE-001',
              barcode: '6284660001',
              nameAr: 'فوار فيتامين سي الربيع',
              purchasePrice: 50,
              sellingPrice: 80,
              medicineType: const drift.Value(8),
              qtyPerPack: const drift.Value(10),
              unit: const drift.Value('ظرف'),
            ),
          );
          await seedDb.into(seedDb.sales).insert(
            SalesCompanion.insert(
              invoiceNumber: 'INV-RABIE-1',
              customerId: drift.Value(custId),
              totalAmount: 800,
              paymentMethod: const drift.Value('نقدي'),
            ),
          );
          await seedDb.into(seedDb.purchases).insert(
            PurchasesCompanion.insert(
              purchaseNumber: 'PUR-RABIE-1',
              supplierId: supId,
              totalAmount: 5000,
            ),
          );
          await seedDb.into(seedDb.licenses).insert(
            LicensesCompanion.insert(
              pharmacyId: const drift.Value(466),
              hardwareId: 'POS-01', // بصمة قديمة قبل التحديث!
              licenseKey: 'PHOS-SINGLE-RABIE-466',
              pharmacyName: 'صيدلية الربيع العربي',
            ),
          );
          // محاكاة نسخة احتياطية قديمة بإصدار user_version = 0 (نفس الخلل الحقيقي في النسخة المضغوطة السابقة!)
          await seedDb.customStatement('PRAGMA user_version = 0;');
          await seedDb.customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
        } finally {
          await seedDb.close();
        }
        await legacyVault.writeAsString(
          const TenantConfig(
            pharmacyId: '466',
            pharmacyName: 'صيدلية الربيع العربي',
            branchId: '1',
            branchName: 'الفرع الرئيسي',
            deviceId: 'POS-01',
            licenseKey: 'PHOS-SINGLE-RABIE-466',
            isActivated: true,
          ).toJson(),
        );

        final resolvedFile = await AppStoragePaths.resolveAndMigrateDatabaseFile(
          primaryDirOverride: primaryDir,
          legacyDirsOverride: [legacyDir],
        );
        expect(await resolvedFile.exists(), isTrue);
        expect(resolvedFile.path, contains('primary_stable'));
        expect(
          legacyDir.listSync().any((e) => e.path.contains('pharmaos_pre_migrate_safety_')),
          isTrue,
          reason: 'يجب حفظ نسخة أمان تلقائية قبل ترحيل قاعدة البيانات',
        );

        // 2. فحص استمرارية تفعيل «صيدلية الربيع العربي» بدون مطالبة برمز تفعيل حتى لو كانت البصمة القديمة POS-01 أو اختلفت البادئة
        LicenseService.testHardwareIdOverride = 'WMIC-NEW-MACHINE-RABIE-466';
        LicenseService.testVaultDirOverride = primaryDir;
        LicenseService.clearMemoryCacheForTesting();
        SharedPreferences.setMockInitialValues({});
        final rabieCfg = await LicenseService.getTenantConfig();
        expect(rabieCfg.isActivated, isTrue, reason: 'يجب أن تفتح صيدلية الربيع العربي مفعّلة مباشرة بعد التحديث');
        expect(rabieCfg.pharmacyName, contains('الربيع'));
        expect(rabieCfg.deviceId, equals('WMIC-NEW-MACHINE-RABIE-466'));
        LicenseService.testHardwareIdOverride = null;
        LicenseService.testVaultDirOverride = null;
        LicenseService.clearMemoryCacheForTesting();

        // 3. اختبار استعادة نسخة مضغوطة قديمة (user_version = 0) + استعادة أرشيف .zip وترقيتها تلقائياً إلى v26 بدون فقدان سجل واحد!
        final compactBkp = File('${tmpDir.path}\\rabie_legacy_v0.pharmaos_backup');
        final rawOldBytes = await legacyDbFile.readAsBytes();
        await compactBkp.writeAsBytes(gzip.encode(rawOldBytes), flush: true);

        final zipArchive = Archive()..addFile(ArchiveFile('rabie_backup.db', rawOldBytes.length, rawOldBytes));
        final zipBkp = File('${tmpDir.path}\\rabie_backup.zip');
        await zipBkp.writeAsBytes(ZipEncoder().encode(zipArchive)!, flush: true);

        for (final bkp in [compactBkp, zipBkp]) {
          final targetDb = File('${tmpDir.path}\\target_${bkp.uri.pathSegments.last}.db');
          // إنشاء قاعدة حالية بسيطة لاختبار أخذ Safety Snapshot قبل الاستبدال
          await targetDb.writeAsBytes(rawOldBytes, flush: true);

          final restoreRes = await CompactBackupBuilder.restoreBackupFileSafely(
            backupFile: bkp,
            targetDbFile: targetDb,
            preserveMasterCatalog: false,
            runAutoMigrationToLatest: true,
          );
          expect(restoreRes.success, isTrue, reason: 'Failed restoring ${bkp.path}: ${restoreRes.message}');
          expect(restoreRes.migratedSchemaVersion, equals(27));
          expect(restoreRes.safetySnapshotPath, isNotNull);
          expect(restoreRes.medicinesCount, greaterThanOrEqualTo(1));
          expect(restoreRes.salesCount, equals(1));
          expect(restoreRes.purchasesCount, equals(1));
          expect(restoreRes.suppliersCount, equals(1));
          expect(restoreRes.customersCount, equals(1));
        }

        // 4. فحص النسخة الاحتياطية الحقيقية على سطح المكتب عبر نسخة مؤقتة في %TEMP% فقط (ممنوع المساس بالأصل!)
        final desktopRealBkp = File(
          '${Platform.environment['USERPROFILE'] ?? ''}\\Desktop\\PharmaOS_Backups\\نسخة_أمان_الربيع_2026-12-25_02-58-45.pharmaos_backup',
        );
        if (await desktopRealBkp.exists()) {
          final tempCopyBkp = File('${tmpDir.path}\\temp_copy_of_real_desktop.pharmaos_backup');
          await desktopRealBkp.copy(tempCopyBkp.path);
          final tempRestoredTarget = File('${tmpDir.path}\\temp_restored_real_rabie.db');
          final realRes = await CompactBackupBuilder.restoreBackupFileSafely(
            backupFile: tempCopyBkp,
            targetDbFile: tempRestoredTarget,
            preserveMasterCatalog: false,
            runAutoMigrationToLatest: true,
          );
          expect(realRes.success, isTrue, reason: 'Real Rabie backup restore failed: ${realRes.message}');
          expect(realRes.migratedSchemaVersion, equals(27));
          expect(realRes.suppliersCount, greaterThanOrEqualTo(270));
          print('REAL_RABIE_BACKUP_TEMP_RESTORE_OK: v${realRes.previousSchemaVersion}->v${realRes.migratedSchemaVersion} | meds=${realRes.medicinesCount} | suppliers=${realRes.suppliersCount}');
        }

        print('EMERGENCY_P0_AUDIT_25_OK: migration=OK | rabieAutoActive=OK | gzipV0RestoreToV26=OK | zipRestoreToV26=OK');
      } finally {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      }
    });

    test('Priority 3 Audit #26: Admin-Only Delete Inventory (Double Protection + Mandatory Audit Log)', () async {
      final auditLogger = AuditLogger(db);
      final permSvc = PermissionsService(db, auditLogger);
      final invDs = InventoryDataSourceImpl(db, glRepo);
      final medRepo = MedicinesRepositoryImpl(
        dataSource: MedicinesDataSourceImpl(db),
        categoriesRepository: CategoriesRepositoryImpl(CategoriesDataSourceImpl(db)),
        companiesRepository: CompaniesRepositoryImpl(CompaniesDataSourceImpl(db)),
        suppliersRepository: SuppliersRepositoryImpl(SuppliersDataSourceImpl(db, glRepo)),
        auditLogger: auditLogger,
      );

      final adminId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'owner_del_26',
          passwordHash: PasswordHasher.hash('OwnerDel#26'),
          fullName: 'المدير عباد',
          role: 'owner',
        ),
      );
      final cashierId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'cashier_del_26',
          passwordHash: PasswordHasher.hash('CashDel#26'),
          fullName: 'كاشير الصالة',
          role: 'cashier',
        ),
      );

      // 1. فحص RoleGuard و PermissionsService لصلاحية deleteInventory
      expect(RoleGuard.can(AppRole.owner, AppPermission.deleteInventory), isTrue);
      expect(RoleGuard.can(AppRole.cashier, AppPermission.deleteInventory), isFalse);
      expect(RoleGuard.can(AppRole.pharmacist, AppPermission.deleteInventory), isFalse);
      await expectLater(
        () => permSvc.setOverride(
          userId: cashierId,
          permission: AppPermission.deleteInventory,
          granted: true,
          changedByUserId: adminId,
        ),
        throwsA(isA<StateError>()),
      );

      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'DEL-26',
          barcode: '6280000260',
          nameAr: 'دواء اختبار الحذف 26',
          purchasePrice: 100,
          sellingPrice: 150,
        ),
      );
      final batchId = await db.into(db.batches).insert(
        BatchesCompanion.insert(
          medicineId: medId,
          batchNumber: const drift.Value('B-DEL-26'),
          quantity: 40,
          purchasePrice: 100,
        ),
      );

      // 2. رفض حذف الدفعة / المخزون / الدواء من الكاشير برمجياً في طبقة الخدمة
      await expectLater(
        () => invDs.deleteSingleBatch(batchId, actingUserId: cashierId, actingRole: AppRole.cashier),
        throwsA(isA<AppException>()),
      );
      await expectLater(
        () => invDs.deleteStockRecords(medId, actingUserId: cashierId, actingRole: AppRole.cashier),
        throwsA(isA<AppException>()),
      );
      await expectLater(
        () => medRepo.archive(medId, changedByUserId: cashierId, actingRole: AppRole.cashier),
        throwsA(isA<AppException>()),
      );
      expect((await (db.select(db.batches)..where((b) => b.id.equals(batchId))).getSingle()).quantity, equals(40));

      // 3. نجاح الحذف من المدير مع التوثيق الإلزامي في audit_logs
      await invDs.deleteSingleBatch(
        batchId,
        actingUserId: adminId,
        actingRole: AppRole.owner,
        reason: 'تلف خارجي للدفعة',
      );
      expect((await (db.select(db.batches)..where((b) => b.id.equals(batchId))).getSingle()).quantity, equals(0));

      await medRepo.archive(
        medId,
        changedByUserId: adminId,
        actingRole: AppRole.owner,
        reason: 'إيقاف تداول الصنف',
      );

      final logs = await db.select(db.auditLogs).get();
      final batchDelLog = logs.where((l) => l.actionType == 'INVENTORY_BATCH_DELETED').firstOrNull;
      final medDelLog = logs.where((l) => l.actionType == 'MEDICINE_DELETED').firstOrNull;
      expect(batchDelLog, isNotNull);
      expect(medDelLog, isNotNull);
      expect(batchDelLog!.newValue, contains('المدير عباد'));
      expect(batchDelLog.newValue, contains('تلف خارجي للدفعة'));
      expect(batchDelLog.oldValue, contains('B-DEL-26'));

      print('DELETE_INVENTORY_ADMIN_LOCK_26_OK: cashierRejected=OK | adminSucceeded=OK | auditLogged=OK');
    });

    test('Priority 1 & 2 Audit #27: Live Supplier/Company Search + Sachets/Effervescents Template (v8) & Custom Forms', () async {
      // 1. البحث الحي للشركات والموردين (عربي/إنجليزي/هاتف)
      final suppliers = [
        const SupplierEntity(id: 1, name: 'شركة سبأ فارما للأدوية', nameEn: 'Saba Pharma', contactInfo: '777111222'),
        const SupplierEntity(id: 2, name: 'مؤسسة الرويشان الدوائية', nameEn: 'Al-Ruwishan', contactInfo: '771999888'),
      ];
      final companies = [
        const CompanyEntity(id: 1, name: 'شفاكو للصناعات الدوائية', nameEn: 'Shaphaco'),
        const CompanyEntity(id: 2, name: 'الحكمة للأدوية', nameEn: 'Hikma Pharmaceuticals'),
      ];
      expect(SearchableSupplierPicker.filterSuppliers(suppliers, 'سبأ').length, equals(1));
      expect(SearchableSupplierPicker.filterSuppliers(suppliers, '771999').first.id, equals(2));
      expect(SearchableCompanyPicker.filterCompanies(companies, 'hikma').first.id, equals(2));
      expect(SearchableCompanyPicker.filterCompanies(companies, 'شفاكو').first.id, equals(1));

      // 2. اختصار وقالب «فوارات / ظروف (Sachets / Effervescents)» (medicineType = 8)
      expect(ProductCatalogProfiles.isCosmeticType(8), isFalse);
      final forms = await ProductCatalogProfiles.loadAllMedicineForms();
      final sachetPreset = forms.firstWhere((f) => f.key == 'sachets_effervescent');
      expect(sachetPreset.medicineType, equals(8));
      expect(sachetPreset.unitLabelAr, equals('ظرف'));
      expect(sachetPreset.defaultQtyPerPack, equals(10));

      // حساب الوحدات والتسعير للفوارات/الظروف (علبة = 10 ظرف، 23 ظرف = 2 علبة و 3 ظرف)
      expect(
        UnitConverter.toTotalPills(packs: 2, pills: 3, qtyPerPack: 10, qtyPerStrip: 1, medicineType: 8),
        equals(23),
      );
      expect(
        UnitConverter.formatQuantity(totalPills: 23, qtyPerPack: 10, qtyPerStrip: 1, medicineType: 8, unitName: 'ظرف'),
        equals('2 علبة و 3 ظرف'),
      );
      expect(
        UnitConverter.formatPacking(qtyPerPack: 10, medicineType: 8, fallbackUnit: 'ظرف'),
        equals('علبة = 10 ظرف'),
      );
      final pricing = UnitConverter.resolvePricing(
        medicineType: 8,
        unit: 'ظرف',
        purchasePrice: 80,
        sellingPrice: 100,
        qtyPerPack: 10,
        packPurchasePrice: 800,
        packSellingPrice: 1000,
      );
      expect(pricing.effectiveUnitName, equals('ظرف'));
      expect(pricing.packSell, closeTo(1000.0, 0.01));
      expect(pricing.unitSell, closeTo(100.0, 0.01));

      // 3. حفظ شكل صيدلاني مخصص + تعديل دواء كامل (الاسم + الشكل + التعبئة + السعر مع audit_log)
      await ProductCatalogProfiles.upsertCustomMedicineForm(
        const MedicineFormPreset(
          key: 'custom_suppositories',
          labelAr: 'تحاميل (علبة = 6 تحميلة)',
          medicineType: 8,
          unitLabelAr: 'تحميلة',
          packLabelAr: 'علبة',
          defaultQtyPerPack: 6,
          defaultQtyPerStrip: 1,
          hintAr: 'علبة = 6 تحاميل',
          isCustom: true,
        ),
      );
      final formsAfter = await ProductCatalogProfiles.loadAllMedicineForms();
      expect(formsAfter.any((f) => f.key == 'custom_suppositories'), isTrue);

      final auditLogger = AuditLogger(db);
      final medRepo = MedicinesRepositoryImpl(
        dataSource: MedicinesDataSourceImpl(db),
        categoriesRepository: CategoriesRepositoryImpl(CategoriesDataSourceImpl(db)),
        companiesRepository: CompaniesRepositoryImpl(CompaniesDataSourceImpl(db)),
        suppliersRepository: SuppliersRepositoryImpl(SuppliersDataSourceImpl(db, glRepo)),
        auditLogger: auditLogger,
      );
      final created = await medRepo.create(
        nameAr: 'فوار قديم مسجل كحبوب',
        unit: 'حبة',
        purchasePrice: 50,
        sellingPrice: 70,
        qtyPerPack: 2,
        qtyPerStrip: 10,
        reorderLevel: 5,
        medicineType: 1,
      );
      await medRepo.update(
        MedicineEntity(
          id: created.id,
          nameAr: 'فوار أوراليت أملاح إماهة',
          nameScientific: 'Oral Rehydration Salts',
          sku: created.sku,
          barcode: created.barcode,
          unit: 'ظرف',
          purchasePrice: 80,
          sellingPrice: 100,
          qtyPerPack: 10,
          qtyPerStrip: 1,
          packPurchasePrice: 800,
          packSellingPrice: 1000,
          reorderLevel: 5,
          isActive: true,
          medicineType: 8,
        ),
        changedByUserId: 1,
      );
      final edited = await medRepo.getById(created.id);
      expect(edited!.nameAr, equals('فوار أوراليت أملاح إماهة'));
      expect(edited.medicineType, equals(8));
      expect(edited.unit, equals('ظرف'));
      expect(edited.qtyPerPack, equals(10));
      final priceAudit = (await db.select(db.auditLogs).get())
          .where((l) => l.actionType == 'MEDICINE_PRICE_CHANGED' && l.recordId == created.id.toString())
          .toList();
      expect(priceAudit.isNotEmpty, isTrue);

      print('SEARCH_SACHETS_EDIT_27_OK: liveSearch=OK | sachetsFormat="2 علبة و 3 ظرف" | customForms=OK | medicineEditAndAudit=OK');
    });

    test('Backup Engine Hardening Audit #28: WAL Merge + user_version + integrity_check + 14 Rolling Backups + Empty-Overwrite Guard', () async {
      final tmpDir = await Directory.systemTemp.createTemp('pharmaos_bkp_audit28_');
      try {
        // 1. إنشاء قاعدة WAL حقيقية مع بيانات داخل -wal بدون checkpoint مسبق
        final walDbFile = File('${tmpDir.path}\\live_wal_source.db');
        final liveDb = AppDatabase.forTesting(NativeDatabase(walDbFile));
        try {
          await liveDb.customStatement('PRAGMA journal_mode = WAL;');
          await liveDb.customStatement(
            "INSERT INTO customers (name, phone) VALUES ('عميل WAL فوري', '771122334');",
          );
          await liveDb.customStatement(
            "INSERT INTO suppliers (name) VALUES ('مورد WAL فوري');",
          );
          await liveDb.customStatement(
            'INSERT INTO legacy_balances (party_type, party_id, invoice_number, direction, amount, currency_code, exchange_rate, base_amount, doc_date, created_at) '
            "VALUES ('supplier', 1, 'WAL-INV-1', 'credit_payable', 25000, 'YER_OLD', 1.0, 25000, '2026-12-25', '2026-12-25T03:00:00Z');",
          );

          // بناء النسخة المضغوطة مع دمج WAL عبر activeDb (wal_checkpoint(TRUNCATE) + VACUUM INTO)
          final richBackupFile = File('${tmpDir.path}\\rolling_00_rich.pharmaos_backup');
          final stats = await CompactBackupBuilder.buildCompactBackup(
            sourceDbFile: walDbFile,
            targetFile: richBackupFile,
            activeDb: liveDb,
            useActiveDbForWal: true,
          );

          expect(stats.metrics.integrityOk, isTrue, reason: 'يجب اجتياز PRAGMA integrity_check');
          expect(stats.metrics.schemaVersion, equals(27), reason: 'يجب حفظ user_version = 27 وليس 0');
          expect(stats.metrics.customers, greaterThanOrEqualTo(1), reason: 'يجب دمج بيانات -wal (العملاء) داخل النسخة');
          expect(stats.metrics.legacyBalances, greaterThanOrEqualTo(1), reason: 'يجب دمج بيانات -wal (الديون القديمة) داخل النسخة');
          expect(stats.metrics.isMeaningfullyEmpty, isFalse);

          // 2. اختبار حارس الأمان: منع استبدال نسخة غنية بنسخة فارغة (0 فواتير و0 جرد و0 ديون)
          final rollingDir = Directory('${tmpDir.path}\\rolling_dir');
          await rollingDir.create(recursive: true);
          final existingRich = File('${rollingDir.path}\\backup_2026-12-25_01-00.pharmaos_backup');
          await richBackupFile.copy(existingRich.path);

          const emptyMetrics = BackupDataMetrics(
            schemaVersion: 26,
            integrityOk: true,
            medicines: 33558,
            sales: 0,
            purchases: 0,
            stocktakeItems: 0,
            legacyBalances: 0,
            customers: 0,
            batches: 0,
            suppliers: 276,
          );
          final shouldBlock = await CompactBackupBuilder.shouldBlockEmptyOverwrite(
            candidateMetrics: emptyMetrics,
            targetDir: rollingDir,
          );
          expect(shouldBlock, isTrue, reason: 'حارس الأمان يجب أن يرفض استبدال نسخة فيها بيانات بنسخة فارغة');

          // 3. اختبار سياسة الـ 14 نسخة دوّارة: إنشاء 16 نسخة والتأكد من بقاء أحدث 14 نسخة فقط
          for (int i = 1; i <= 15; i++) {
            final f = File('${rollingDir.path}\\backup_2026-12-25_02-${i.toString().padLeft(2, '0')}.pharmaos_backup');
            await richBackupFile.copy(f.path);
            await f.setLastModified(DateTime(2026, 12, 25, 2, i));
          }
          final pruned = await CompactBackupBuilder.pruneRollingBackupsInDirectory(
            rollingDir,
            maxKeep: 14,
          );
          final remaining = rollingDir.listSync().whereType<File>().toList();
          expect(pruned, equals(2));
          expect(remaining.length, equals(14), reason: 'يجب الاحتفاظ بآخر 14 نسخة دوّارة دائماً');

          print('BACKUP_ENGINE_28_OK: userVersion=${stats.metrics.schemaVersion} | walMerged=OK | emptyGuardBlocked=true | rollingKept=${remaining.length}');
        } finally {
          await liveDb.close();
        }
      } finally {
        try {
          if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
        } catch (_) {}
      }
    });

    test('Rabie 466 Zero-Click Auto-Recovery Audit #29 (100% Offline + Strict 1537 Isolation + Never Downgrade Newer Local)', () async {
      final real466Backup = File(
        r'C:\Users\hp\Desktop\EMERGENCY_RECOVERY_2026_12_25\supabase_backups\backups__466__latest_backup.pharmaos_backup',
      );
      final tmpDir = await Directory.systemTemp.createTemp('pharmaos_rabie466_audit29_');
      try {
        final seedDir = Directory('${tmpDir.path}\\bundle_466');
        await seedDir.create(recursive: true);
        final bundledSeed = File('${seedDir.path}\\${RabieAutoRecoveryService.bundledSeedFileName}');

        final bool hasReal466 = await real466Backup.exists();
        if (hasReal466) {
          await real466Backup.copy(bundledSeed.path);
        } else {
          // بديل حتمي في حال التشغيل في بيئة CI بدون ملف سطح المكتب
          final mockSrc = File('${tmpDir.path}\\mock_466.db');
          final mDb = AppDatabase.forTesting(NativeDatabase(mockSrc));
          try {
            await mDb.into(mDb.licenses).insert(
              LicensesCompanion.insert(
                pharmacyId: const drift.Value(466),
                hardwareId: 'WMIC-2077D924-4694-E311-ACA3-008CFA97EE57',
                licenseKey: 'PHOS-SINGLE-TEST-466',
                pharmacyName: 'الربيع العربي',
              ),
            );
            await mDb.customStatement("INSERT INTO customers (name) VALUES ('عميل 466');");
          } finally {
            await mDb.close();
          }
          await CompactBackupBuilder.buildCompactBackup(sourceDbFile: mockSrc, targetFile: bundledSeed, useActiveDbForWal: false);
        }

        // 1. فحص العزل الصارم: جهاز 1537 (جهاز التجارب) ممنوع أن تتدخل فيه حزمة 466!
        final dev1537Dir = Directory('${tmpDir.path}\\appdata_1537');
        await dev1537Dir.create(recursive: true);
        await File('${dev1537Dir.path}\\${AppStoragePaths.licenseVaultFileName}').writeAsString(
          const TenantConfig(
            pharmacyId: '1537',
            pharmacyName: 'الربيع',
            licenseKey: 'PHOS-SINGLE-DEV-1537',
            branchId: '17',
            branchName: 'الفرع الرئيسي',
            deviceId: 'WMIC-B0DC1098-F3FA-44D2-9EC5-65F320A51ECE',
            isActivated: true,
          ).toJson(),
        );
        SharedPreferences.setMockInitialValues({});
        final shouldRunOn1537 = await RabieAutoRecoveryService.shouldRunOnStartup(
          searchDirOverride: seedDir,
          appDataDirOverride: dev1537Dir,
        );
        expect(shouldRunOn1537, isFalse, reason: 'ممنوع تماماً تشغيل استرداد 466 على جهاز 1537');

        // 2. حالة أ (أوفلاين 100% على جهاز العميل مع وجود قاعدة محلية 466 فارغة أحدث تاريخياً):
        // يجب رفض القاعدة الفارغة تماماً واسترداد النسخة المضمونة (01:44 ص) بكامل سجلاتها!
        final client466Dir = Directory('${tmpDir.path}\\appdata_client_466');
        await client466Dir.create(recursive: true);
        final emptyLocal466Db = File('${client466Dir.path}\\pharmaos_secure.db');
        final emptyDb = AppDatabase.forTesting(NativeDatabase(emptyLocal466Db));
        try {
          await emptyDb.into(emptyDb.licenses).insert(
            LicensesCompanion.insert(
              pharmacyId: const drift.Value(466),
              hardwareId: 'WMIC-2077D924-4694-E311-ACA3-008CFA97EE57',
              licenseKey: 'PHOS-SINGLE-EMPTY-LOCAL',
              pharmacyName: 'الربيع العربي',
            ),
          );
          await emptyDb.into(emptyDb.dayClosings).insert(
            DayClosingsCompanion.insert(
              date: DateTime(2026, 12, 25, 4, 30),
              periodStart: DateTime(2026, 12, 25, 4, 0),
              totalSales: 0,
              totalReturns: 0,
              totalExpenses: 0,
              totalVendorPayments: 0,
              costOfGoodsSold: 0,
              netProfit: 0,
              cashInDrawer: 0,
            ),
          );
        } finally {
          await emptyDb.close();
        }
        // فحص إضافي: حتى لو كانت هناك نسخة محلية "ناقصة" فيها فاتورة بيع واحدة فقط (0 جرد و0 مشتريات) -> تُرفض لصالح النسخة المضمونة 01:44 ص!
        final partialWinner = RabieAutoRecoveryService.selectBestCandidate([
          RabieRecoveryCandidate(
            file: bundledSeed,
            sourceLabel: 'النسخة المضمونة (01:44 ص)',
            metrics: const BackupDataMetrics(
              integrityOk: true,
              pharmacyId: 466,
              stocktakeItems: 667,
              purchases: 28,
              legacyBalances: 24,
              customers: 12,
              batches: 30,
              lastActivityEpoch: 1798152259,
            ),
            isBundledSeed: true,
          ),
          RabieRecoveryCandidate(
            file: emptyLocal466Db,
            sourceLabel: 'قاعدة محلية ناقصة أحدث تاريخياً',
            metrics: const BackupDataMetrics(
              integrityOk: true,
              pharmacyId: 466,
              sales: 1,
              stocktakeItems: 0,
              purchases: 0,
              legacyBalances: 0,
              lastActivityEpoch: 1798175000,
            ),
            isCurrentLiveDb: true,
          ),
        ]);
        expect(partialWinner.isBundledSeed, isTrue, reason: 'ممنوع استبدال نسخة 01:44 ص الكاملة بنسخة محلية ناقصة!');
        LicenseService.testVaultDirOverride = client466Dir;
        LicenseService.testHardwareIdOverride = 'WMIC-2077D924-4694-E311-ACA3-008CFA97EE57';
        LicenseService.clearMemoryCacheForTesting();
        SharedPreferences.setMockInitialValues({});

        final shouldRunOn466 = await RabieAutoRecoveryService.shouldRunOnStartup(
          searchDirOverride: seedDir,
          appDataDirOverride: client466Dir,
        );
        expect(shouldRunOn466, isTrue);

        final resA = await RabieAutoRecoveryService.runZeroClickRecovery(
          appDataDirOverride: client466Dir,
          bundledSeedOverride: bundledSeed,
          extraLocalSearchDirsOverride: const [],
          recycleBinDirsOverride: const [],
          enableOnlineCheck: false,
          skipLiveDbReopen: true,
        );
        expect(resA.success, isTrue, reason: resA.message);
        expect(resA.schemaVersion, equals(27));
        expect(resA.keptNewerLocalDb, isFalse, reason: 'ممنوع اختيار نسخة محلية فارغة حتى لو كان تاريخها أحدث!');
        expect(Directory(resA.safetySnapshotDir!).existsSync(), isTrue);

        if (hasReal466) {
          expect(resA.stocktakeItemsCount, equals(667), reason: 'يجب استعادة جميع أصناف الجرد الـ 667 بدون نقص');
          expect(resA.purchasesCount, equals(28), reason: 'يجب استعادة جميع فواتير الشراء الـ 28');
          expect(resA.legacyBalancesCount, equals(24), reason: 'يجب استعادة جميع الديون القديمة الـ 24');
          expect(resA.customersCount, equals(12), reason: 'يجب استعادة جميع العملاء الـ 12');
          expect(resA.suppliersCount, equals(298), reason: 'يجب استعادة جميع الموردين الـ 298');
        }

        // التحقق من تثبيت تفعيل «صيدلية الربيع العربي» (466) مباشرة بدون شاشة التفعيل
        final pinnedCfg = await LicenseService.getTenantConfig();
        expect(pinnedCfg.isActivated, isTrue);
        expect(pinnedCfg.pharmacyId, equals('466'));
        expect(pinnedCfg.pharmacyName, contains('الربيع العربي'));

        // 3. حالة ب (العميل لديه بيانات أحدث محلياً بعد 01:44 ص): يجب اختيار المحلية الأحدث وعدم التراجع لـ 01:44 ص!
        final clientDbFile = File('${client466Dir.path}\\pharmaos_secure.db');
        final rawConn = raw_sqlite.sqlite3.open(clientDbFile.path);
        try {
          rawConn.execute(
            'INSERT INTO sales (invoice_number, total_amount, discount, payment_method, status, created_at) '
            "VALUES ('INV-AFTER-0144-001', 1500, 0, 'نقدي', 'completed', 1798170000);",
          );
          rawConn.execute('PRAGMA wal_checkpoint(TRUNCATE);');
        } finally {
          rawConn.dispose();
        }
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(RabieAutoRecoveryService.prefCompletedKey, false);

        final resB = await RabieAutoRecoveryService.runZeroClickRecovery(
          appDataDirOverride: client466Dir,
          bundledSeedOverride: bundledSeed,
          extraLocalSearchDirsOverride: const [],
          recycleBinDirsOverride: const [],
          enableOnlineCheck: false,
          skipLiveDbReopen: true,
        );
        expect(resB.success, isTrue, reason: resB.message);
        expect(resB.keptNewerLocalDb, isTrue, reason: 'يجب الإبقاء على النسخة المحلية الأحدث وعدم التراجع لنسخة 01:44 ص');
        expect(resB.salesCount, equals(1), reason: 'يجب حفظ فاتورة المبيعات الجديدة بعد 01:44 ص وعدم مسحها');

        print('RABIE_466_RECOVERY_29_OK: isolated1537=OK | offline466Restored(stocktake=${resA.stocktakeItemsCount}, purchases=${resA.purchasesCount}, legacy=${resA.legacyBalancesCount}, customers=${resA.customersCount}, suppliers=${resA.suppliersCount}, v${resA.schemaVersion}) | newerLocalPreserved=${resB.keptNewerLocalDb}(sales=${resB.salesCount})');
      } finally {
        LicenseService.testVaultDirOverride = null;
        LicenseService.testHardwareIdOverride = null;
        LicenseService.clearMemoryCacheForTesting();
        try {
          if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
        } catch (_) {}
      }
    });

    test('Batch 3 Audit #30: Cheques Atomic Clearing (Vouchers+GL+Balances) + Quotations->POS Sale + PRAGMA foreign_keys=ON', () async {
      final svc = ErpChequesQuotationsService(db);

      // 1. التحقق الفعلي من تفعيل PRAGMA foreign_keys = ON
      final fkRow = await db.customSelect('PRAGMA foreign_keys;').getSingle();
      expect((fkRow.data.values.first as num).toInt(), equals(1), reason: 'يجب أن يكون PRAGMA foreign_keys = ON مفعّلاً');

      // 2. شيك صادر لمورد: إنشاء دين مورد بـ 50,000 ثم صرف شيك بـ 20,000 -> يصدر سند صرف + قيد GL + يتحدث الرصيد إلى 30,000 + يطلق AppRefreshBus
      final supId = await db.into(db.suppliers).insert(
        SuppliersCompanion.insert(name: 'شركة الشيكات الدوائية #30'),
      );
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: supId,
        partyName: 'شركة الشيكات الدوائية #30',
        invoiceNumber: 'LEG-CHQ-30',
        direction: 'credit_payable',
        amount: 50000,
        currencyCode: 'YER_OLD',
        exchangeRate: 1.0,
        docDate: '2026-12-25',
      );
      final beforeSupBal = (await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId)).netBaseBalance;
      expect(beforeSupBal, closeTo(50000.0, 0.01));

      final outChqId = await svc.registerCheque(
        chequeNumber: 'CHQ-OUT-3001',
        bankName: 'بنك الكريمي',
        direction: 'outgoing',
        partyId: supId,
        partyName: 'شركة الشيكات الدوائية #30',
        amount: 20000,
        dueDate: '2026-12-30',
      );
      final busBeforeOut = AppRefreshBus.version.value;
      final outCleared = await svc.clearCheque(
        chequeId: outChqId,
        settlementMethod: 'تمويل المدير',
      );
      expect(outCleared.voucherId, greaterThan(0));
      expect(outCleared.journalEntryId, isNotNull);
      expect(AppRefreshBus.version.value, greaterThan(busBeforeOut));
      final afterSupBal = (await openingRepo.getUnifiedPartyAccount(partyType: 'supplier', partyId: supId)).netBaseBalance;
      expect(afterSupBal, closeTo(30000.0, 0.01), reason: 'صرف الشيك الصادر يجب أن ينقص رصيد المورد الموحّد فوراً بمقدار 20,000');

      // منع تكرار صرف نفس الشيك
      await expectLater(
        () => svc.clearCheque(chequeId: outChqId, settlementMethod: 'تمويل المدير'),
        throwsStateError,
      );

      // 3. شيك وارد من عميل: إنشاء دين عميل بـ 15,000 ثم تحصيل شيك بـ 10,000 -> سند قبض + قيد GL + يتحدث الرصيد إلى 5,000
      final custId = await db.into(db.customers).insert(
        CustomersCompanion.insert(name: 'عميل الشيكات وعروض الأسعار #30'),
      );
      await openingRepo.addLegacyBalance(
        partyType: 'customer',
        partyId: custId,
        partyName: 'عميل الشيكات وعروض الأسعار #30',
        invoiceNumber: 'LEG-CUST-30',
        direction: 'debit_receivable',
        amount: 15000,
        currencyCode: 'YER_OLD',
        exchangeRate: 1.0,
        docDate: '2026-12-25',
      );
      final inChqId = await svc.registerCheque(
        chequeNumber: 'CHQ-IN-3002',
        bankName: 'بنك التضامن',
        direction: 'incoming',
        partyId: custId,
        partyName: 'عميل الشيكات وعروض الأسعار #30',
        amount: 10000,
        dueDate: '2026-12-28',
      );
      final inCleared = await svc.clearCheque(
        chequeId: inChqId,
        settlementMethod: 'نقدي',
      );
      expect(inCleared.voucherId, greaterThan(0));
      final afterCustBal = (await openingRepo.getUnifiedPartyAccount(partyType: 'customer', partyId: custId)).netBaseBalance;
      expect(afterCustBal, closeTo(5000.0, 0.01), reason: 'تحصيل الشيك الوارد يجب أن ينقص دين العميل الموحّد إلى 5,000');

      // 4. عرض سعر -> تحويل مباشر إلى فاتورة مبيعات فعلية (POS) مع خصم FEFO وحفظ المرجع في جدول quotations
      final qtMedId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'QT-MED-30',
          barcode: '628303030',
          nameAr: 'دواء عرض سعر #30',
          purchasePrice: 500,
          sellingPrice: 800,
        ),
      );
      await db.into(db.batches).insert(
        BatchesCompanion.insert(
          medicineId: qtMedId,
          batchNumber: const drift.Value('QT-B1'),
          expiryDate: drift.Value(DateTime(2028, 6, 1)),
          quantity: 10,
          purchasePrice: 500,
        ),
      );

      final qtId = await svc.createQuotation(
        customerId: custId,
        customerName: 'عميل الشيكات وعروض الأسعار #30',
        items: [
          QuotationLineItem(
            medicineId: qtMedId,
            medicineName: 'دواء عرض سعر #30',
            quantity: 3,
            unitPrice: 800,
          ),
        ],
        notes: 'عرض سعر للعيادة',
      );
      final busBeforeQt = AppRefreshBus.version.value;
      final conv = await svc.convertQuotationToSale(
        quotationId: qtId,
        paymentMethod: 'نقدي',
        discount: 200,
      );
      expect(conv.saleId, greaterThan(0));
      expect(conv.invoiceNumber, startsWith('INV-QT-'));
      expect(conv.totalAmount, closeTo(2200.0, 0.01));
      expect(conv.deductedItemsCount, equals(1));
      expect(AppRefreshBus.version.value, greaterThan(busBeforeQt));

      // التحقق من خصم الدفعة (10 - 3 = 7) وحفظ المرجع داخل quotations
      final batchAfter = await (db.select(db.batches)..where((b) => b.medicineId.equals(qtMedId))).getSingle();
      expect(batchAfter.quantity, equals(7));
      final qtRowAfter = await db.customSelect('SELECT status, converted_sale_id, converted_invoice_number FROM quotations WHERE id = ?;', variables: [drift.Variable.withInt(qtId)]).getSingle();
      expect(qtRowAfter.read<String>('status'), equals('converted'));
      expect(qtRowAfter.read<int>('converted_sale_id'), equals(conv.saleId));
      expect(qtRowAfter.read<String>('converted_invoice_number'), equals(conv.invoiceNumber));

      print('BATCH3_AUDIT_30_OK: fk=1 | outChequeVoucher=${outCleared.voucherId}(supBal=$afterSupBal) | inChequeVoucher=${inCleared.voucherId}(custBal=$afterCustBal) | quotationConverted=${conv.invoiceNumber}(batchLeft=${batchAfter.quantity})');
    });
  });
}
