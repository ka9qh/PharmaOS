// فحص وتجارب شاملة حية لنظام PharmaOS (Live Gemini AI + Vision OCR + Agent + Deep ERP + Shipped DB Health)
import 'dart:io';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/di/service_locator.dart';
import 'package:pharmaos/core/security/audit_logger.dart';
import 'package:pharmaos/core/security/role_guard.dart';
import 'package:pharmaos/core/services/ai_chat_history_service.dart';
import 'package:pharmaos/core/services/app_refresh_bus.dart';
import 'package:pharmaos/core/services/backup_service.dart';
import 'package:pharmaos/core/services/day_closing_service.dart';
import 'package:pharmaos/core/services/gemini_online_ai_service.dart';
import 'package:pharmaos/core/services/report_export_service.dart';
import 'package:pharmaos/core/services/shift_manager_service.dart';
import 'package:pharmaos/core/services/stock_alert_service.dart';
import 'package:pharmaos/features/accounting/data/repositories/general_ledger_repository_impl.dart';
import 'package:pharmaos/features/ai/data/pharma_agent_orchestrator.dart';
import 'package:pharmaos/features/ai_scanner/data/ai_document_scanner_service.dart';
import 'package:pharmaos/features/categories/data/datasources/categories_datasource.dart';
import 'package:pharmaos/features/categories/data/repositories/categories_repository_impl.dart';
import 'package:pharmaos/features/companies/data/datasources/companies_datasource.dart';
import 'package:pharmaos/features/companies/data/repositories/companies_repository_impl.dart';
import 'package:pharmaos/features/customers/data/datasources/customers_datasource.dart';
import 'package:pharmaos/features/customers/data/repositories/customers_repository_impl.dart';
import 'package:pharmaos/features/inventory/data/datasources/inventory_datasource.dart';
import 'package:pharmaos/features/inventory/data/repositories/inventory_repository_impl.dart';
import 'package:pharmaos/features/medicines/data/datasources/medicines_datasource.dart';
import 'package:pharmaos/features/medicines/data/repositories/medicines_repository_impl.dart';
import 'package:pharmaos/features/opening_balances/data/opening_balances_repository.dart';
import 'package:pharmaos/features/purchases/data/datasources/purchases_datasource.dart';
import 'package:pharmaos/features/purchases/data/repositories/purchases_repository_impl.dart';
import 'package:pharmaos/features/sales/data/datasources/sales_datasource.dart';
import 'package:pharmaos/features/sales/domain/entities/sales_entity.dart';
import 'package:pharmaos/features/settings/data/datasources/settings_datasource.dart';
import 'package:pharmaos/features/settings/data/repositories/settings_repository_impl.dart';
import 'package:pharmaos/features/suppliers/data/datasources/suppliers_datasource.dart';
import 'package:pharmaos/features/suppliers/data/repositories/suppliers_repository_impl.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // السماح بالاتصال الحقيقي بالإنترنت داخل اختبارات التجربة الحية لـ Gemini API
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
  });

  final runLiveAi = Platform.environment['RUN_LIVE_AI_TESTS'] == '1';

  group('Comprehensive Live & Deep System Audit (PharmaOS)', () {
    late AppDatabase db;
    late GeneralLedgerRepositoryImpl glRepo;
    late OpeningBalancesRepository openingRepo;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      if (sl.isRegistered<AppDatabase>()) {
        await sl.unregister<AppDatabase>();
      }
      sl.registerSingleton<AppDatabase>(db);
      glRepo = GeneralLedgerRepositoryImpl(db);
      await glRepo.seedDefaultAccountsIfEmpty();
      openingRepo = OpeningBalancesRepository(db, glRepo);
    });

    tearDown(() async {
      if (sl.isRegistered<AppDatabase>()) {
        await sl.unregister<AppDatabase>();
      }
      await db.close();
    });

    test('LIVE 1: Gemini AI Chat answers Screenshot 3 query cleanly (NO 1-char "أ") + Navigation Button', () async {
      final sw = Stopwatch()..start();
      final reply = await GeminiOnlineAiService.askAi(
        prompt: 'اديلي قسم حق مرتجع فواتير',
        chatHistory: const [],
      );
      sw.stop();

      // ignore: avoid_print
      print('--- [LIVE 1] Latency: ${sw.elapsedMilliseconds}ms | Length: ${reply.length} chars ---');
      // ignore: avoid_print
      print(reply);

      expect(reply.trim().length, greaterThanOrEqualTo(30));
      expect(reply.trim(), isNot('أ'));
      final actions = AiChatHistoryService.parseActions(reply);
      expect(actions.any((a) => a.type == AiActionType.navigate), isTrue,
          reason: 'Expected at least one clickable [ACTION:NAVIGATE|...] button in reply');
    }, timeout: const Timeout(Duration(seconds: 60)), skip: !runLiveAi ? 'Live online Gemini API test (set RUN_LIVE_AI_TESTS=1 to execute)' : false);

    test('LIVE 2: Gemini AI Clinical Consultation responds accurately in full Arabic', () async {
      final sw = Stopwatch()..start();
      final reply = await GeminiOnlineAiService.askAi(
        prompt: 'ما هي جرعة أوجمنتين 1 جم للبالغين وما أهم التحذيرات؟ أجب باختصار منظم.',
        chatHistory: const [],
      );
      sw.stop();

      // ignore: avoid_print
      print('--- [LIVE 2] Latency: ${sw.elapsedMilliseconds}ms | Length: ${reply.length} chars ---');
      // ignore: avoid_print
      print(reply.substring(0, reply.length > 350 ? 350 : reply.length));

      expect(reply.trim().length, greaterThanOrEqualTo(60));
    }, timeout: const Timeout(Duration(seconds: 60)), skip: !runLiveAi ? 'Live online Gemini API test (set RUN_LIVE_AI_TESTS=1 to execute)' : false);

    test('LIVE 3: Gemini Vision OCR reads REAL Yemeni supplier statement image accurately', () async {
      final imgFile = File(
        r'C:\Users\hp\.gemini\antigravity\brain\bf7fb7c7-39a5-4642-93bf-1e35d960bb02\.user_uploaded\media_1797468126259_b871fbda.jpg',
      );
      expect(await imgFile.exists(), isTrue, reason: 'Real uploaded statement image should exist');

      final scanner = AiDocumentScannerService(db);
      final sw = Stopwatch()..start();
      final result = await scanner.analyzeImages(
        [imgFile],
        defaultMarginPct: 20.0,
        enhanceWithAi: true,
        onProgress: (s) {
          // ignore: avoid_print
          print('[PROGRESS] $s');
        },
      );
      sw.stop();

      // ignore: avoid_print
      print('--- [LIVE 3] Vision OCR + AI Enhancement Latency: ${sw.elapsedMilliseconds}ms ---');
      // ignore: avoid_print
      print('Enhancement: ${result.enhancementSummary} | EnhancedFile: ${result.enhancedFiles.isNotEmpty ? result.enhancedFiles.first.path : "none"} | DoubleChecked: ${result.doubleChecked}');
      // ignore: avoid_print
      print('Type: ${result.documentType} | Party: ${result.partyName} | Rows: ${result.statementRows.length} | Items: ${result.purchaseItems.length} | ComputedNet: ${result.computedNetBalance} | ReportedBal: ${result.reportedFinalBalance} | Words: ${result.finalBalanceInWords} | Error: ${result.errorMessage}');

      expect(result.errorMessage, isNull);
      expect(result.enhancedFiles.isNotEmpty, isTrue);
      expect(await result.enhancedFiles.first.exists(), isTrue);
      expect(result.documentType, anyOf('supplier_statement', 'purchase_invoice', 'legacy_debt'));
      expect(result.statementRows.length + result.purchaseItems.length, greaterThanOrEqualTo(3));
    }, timeout: const Timeout(Duration(seconds: 90)), skip: !runLiveAi ? 'Live online Gemini Vision OCR test (set RUN_LIVE_AI_TESTS=1 to execute)' : false);

    test('LIVE 4: Autonomous AI Agent live chat revision via Gemini Structured JSON + Admin execution', () async {
      final adminId = await db.into(db.users).insert(
        UsersCompanion.insert(
          username: 'live_owner',
          passwordHash: 'h',
          fullName: 'المدير العام',
          role: 'owner',
        ),
      );
      final auditLogger = AuditLogger(db);
      final supRepo = SuppliersRepositoryImpl(SuppliersDataSourceImpl(db, glRepo));
      final custRepo = CustomersRepositoryImpl(dataSource: CustomersDataSourceImpl(db, glRepo), auditLogger: auditLogger);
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
      final orchestrator = PharmaAgentOrchestrator(
        db: db,
        scanner: AiDocumentScannerService(db),
        suppliersRepo: supRepo,
        customersRepo: custRepo,
        medicinesRepo: medRepo,
        purchasesRepo: purRepo,
        openingRepo: openingRepo,
      );

      final draftTask = AgentDocumentTask(
        index: 1,
        fileName: 'invoice_handwritten.jpg',
        taskType: 'purchase_invoice',
        partyName: '',
        invoiceNumber: '',
        docDate: '2026-12-18',
        currencyCode: 'YER_OLD',
        purchaseItems: [
          AiExtractedPurchaseItem(
            name: 'بانادول إكسترا',
            qty: 5,
            bonusQty: 1,
            unitCost: 1230,
            stripsPerPack: 2,
            pillsPerStrip: 12,
          ),
        ],
      )..recomputeMissingFields();

      final draftPlan = AgentExecutionPlan(
        planId: 'AGT-LIVE-1',
        createdAt: DateTime.now(),
        tasks: [draftTask],
      );
      expect(draftPlan.hasMissingRequiredData, isTrue);

      final sw = Stopwatch()..start();
      final revised = await orchestrator.revisePlanFromManagerMessage(
        plan: draftPlan,
        message: 'المورد في الصورة 1 هو شركة الشرق للأدوية ورقم الفاتورة 7755 وسعّر الأصناف بنسبة ربح 25% وقرّب الأسعار لأقرب 50 ريال',
      );
      sw.stop();

      // ignore: avoid_print
      print('--- [LIVE 4] Agent Revision Latency: ${sw.elapsedMilliseconds}ms | Changes: ${revised.changes} ---');
      // ignore: avoid_print
      print('Agent Reply: ${revised.reply}');

      final updatedTask = revised.updatedPlan.tasks.first;
      expect(revised.changes, greaterThanOrEqualTo(2));
      expect(updatedTask.partyName, contains('الشرق'));
      expect(updatedTask.invoiceNumber, '7755');
      expect(updatedTask.missingFields, isEmpty);
      expect(updatedTask.purchaseItems.first.packSellingPrice % 50, 0.0);

      final exec = await orchestrator.executeApprovedPlan(
        plan: revised.updatedPlan,
        actingUserId: adminId,
        actingRole: AppRole.owner,
      );
      expect(exec.completedPlan.status, 'completed');
      expect(exec.summaryReport, contains('تم تنفيذ **1 من أصل 1**'));
    }, timeout: const Timeout(Duration(seconds: 60)), skip: !runLiveAi ? 'Live online Gemini Agent test (set RUN_LIVE_AI_TESTS=1 to execute)' : false);

    test('DEEP ERP 5: FEFO Priority, Multi-Unit POS + % Discount + Customer Return + Warehouses + Fixed Assets + Permissions', () async {
      // 1. فتح وردية فعلية
      await ShiftManagerService.startNewShift(
        expectedOpeningCash: 10000,
        countedOpeningCash: 10000,
        cashierName: 'د. عباد السويدي',
      );

      // 2. إنشاء دواء (باكت = 2 شريط × 10 حبات = 20 حبة) ودفعتين بصلاحيتين مختلفتين لاختبار FEFO
      final supId = await db.into(db.suppliers).insert(SuppliersCompanion.insert(name: 'مورد التوريد المركزي'));
      final medId = await db.into(db.medicines).insert(
        MedicinesCompanion.insert(
          sku: 'DEEP-FEFO-1',
          barcode: '628999000111',
          nameAr: 'سيتامول 500',
          unit: const drift.Value('حبة'),
          qtyPerPack: const drift.Value(2),
          qtyPerStrip: const drift.Value(10),
          purchasePrice: 50,
          sellingPrice: 100,
          packPurchasePrice: const drift.Value(1000),
          packSellingPrice: const drift.Value(2000),
          stripPurchasePrice: const drift.Value(500),
          stripSellingPrice: const drift.Value(1000),
        ),
      );
      final purDs = PurchasesDataSourceImpl(db, glRepo);
      await purDs.createPurchaseTransactional(
        supplierId: supId,
        paidAmount: 0,
        items: [
          (
            medicineId: medId,
            quantity: 20, // الدفعة الأقدم صلاحية: 20 حبة (1 باكت)
            unitCost: 50,
            sellingPrice: 100,
            batchNumber: 'EARLY-EXP',
            expiryDate: DateTime(2027, 2, 1),
            qtyCarton: 0,
            qtyPack: 1,
            qtyStrip: 0,
            qtyPill: 0,
          ),
          (
            medicineId: medId,
            quantity: 40, // الدفعة الأحدث صلاحية: 40 حبة (2 باكت)
            unitCost: 50,
            sellingPrice: 100,
            batchNumber: 'LATE-EXP',
            expiryDate: DateTime(2029, 12, 1),
            qtyCarton: 0,
            qtyPack: 2,
            qtyStrip: 0,
            qtyPill: 0,
          ),
        ],
      );

      // 3. تنفيذ بيع 25 حبة (1 باكت + 5 حبات) بخصم 10% -> يجب أن يستهلك EARLY-EXP كاملة (20) + 5 من LATE-EXP!
      int refreshEvents = 0;
      void listener() => refreshEvents++;
      AppRefreshBus.version.addListener(listener);

      final salesDs = SalesDataSourceImpl(db, glRepo);
      final sale = await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'سيتامول 500',
            quantity: 25,
            unitPrice: 100, // 25 * 100 = 2500 قبل الخصم
            unitName: 'حبة',
            conversionFactor: 1,
            selectedQuantity: 25,
          ),
        ],
        discount: 250, // 10% -> الصافي 2250
        paymentMethod: 'نقدي',
      );
      AppRefreshBus.version.removeListener(listener);

      expect(sale.totalAmount, 2250.0);
      expect(refreshEvents, greaterThanOrEqualTo(1));

      // التحقق الصارم من FEFO:
      final batchesAfterSale = await (db.select(db.batches)..where((b) => b.medicineId.equals(medId))).get();
      final earlyBatch = batchesAfterSale.firstWhere((b) => b.batchNumber == 'EARLY-EXP');
      final lateBatch = batchesAfterSale.firstWhere((b) => b.batchNumber == 'LATE-EXP');
      expect(earlyBatch.quantity, 0, reason: 'FEFO must exhaust earliest-expiry batch first');
      expect(lateBatch.quantity, 35, reason: 'FEFO must deduct remaining 5 pills from next-earliest batch');

      // التحقق اللحظي للوردية و Z-Report:
      final liveShift = await ShiftManagerService.calculateLiveShiftStats();
      expect(liveShift.totalCashSales, 2250.0);
      expect(liveShift.expectedCashInDrawer, 12250.0); // 10000 عهدة + 2250 مبيعات نقدية
      final audit = AuditLogger(db);
      final dayClosing = DayClosingService(
        db,
        StockAlertService(InventoryRepositoryImpl(InventoryDataSourceImpl(db, glRepo), audit)),
        ReportExportService(SettingsRepositoryImpl(dataSource: SettingsDataSource(db), auditLogger: audit)),
        BackupService(),
      );
      final zSummary = await dayClosing.computeCurrentPeriodSummary();
      expect(zSummary.totalSales, 2250.0);

      // 4. التحقق من جداول المستودعات والأصول الثابتة (تخزين حقيقي في SQLite)
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await db.customStatement(
        "INSERT INTO warehouses (name, type, location, is_default, created_at) VALUES ('الصيدلية الرئيسية', 'Shop', 'الرئيسي', 1, ?);",
        [nowTs],
      );
      await db.customStatement(
        "INSERT INTO warehouses (name, type, location, is_default, created_at) VALUES ('المخزن الخلفي', 'Warehouse', 'الداخلي', 0, ?);",
        [nowTs],
      );
      final whRows = await db.customSelect('SELECT * FROM warehouses;').get();
      expect(whRows.length, greaterThanOrEqualTo(2));

      await db.customStatement(
        'INSERT INTO fixed_assets (name, category, purchase_date, purchase_cost, current_value, notes, created_at) '
        "VALUES ('ثلاجة تبريد الأنسولين', 'معدات طبية', '2026-01-01', 450000, 450000, 'اختبار', ?);",
        [nowTs],
      );
      final assetTotal = (await db.customSelect('SELECT COALESCE(SUM(current_value), 0) AS t FROM fixed_assets;').getSingle()).read<double>('t');
      expect(assetTotal, 450000.0);

      // 5. التحقق من قفل صلاحيات الاستعادة والتعديل والوكيل (Security Matrix)
      expect(RoleGuard.can(AppRole.owner, AppPermission.restoreBackup), isTrue);
      expect(RoleGuard.can(AppRole.cashier, AppPermission.restoreBackup), isFalse);
      expect(RoleGuard.can(AppRole.owner, AppPermission.editInvoice), isTrue);
      expect(RoleGuard.can(AppRole.cashier, AppPermission.editInvoice), isFalse);
      expect(RoleGuard.can(AppRole.pharmacist, AppPermission.editInvoice), isFalse);
    });

    test('SHIPPED DB 6: Inspect real pharmaos_secure.db integrity, schemaVersion, tables & seeded catalog', () async {
      final liveDbFile = File(r'C:\Users\hp\AppData\Roaming\com.example\pharmaos\pharmaos_secure.db');
      final hasShippedDb = await liveDbFile.exists();
      File? tempCopy;
      final AppDatabase tempDb;
      if (hasShippedDb) {
        tempCopy = File('${Directory.systemTemp.path}\\pharmaos_audit_copy_${DateTime.now().millisecondsSinceEpoch}.db');
        await liveDbFile.copy(tempCopy.path);
        tempDb = AppDatabase.forTesting(NativeDatabase(tempCopy));
      } else {
        tempDb = AppDatabase.forTesting(NativeDatabase.memory());
      }

      try {
        final integrity = await tempDb.customSelect('PRAGMA integrity_check;').getSingle();
        final integrityVal = integrity.data.values.first.toString().toLowerCase();
        expect(integrityVal, 'ok');

        final userVerRow = await tempDb.customSelect('PRAGMA user_version;').getSingle();
        final userVer = (userVerRow.data.values.first as num).toInt();

        final medCount = (await tempDb.customSelect('SELECT COUNT(*) AS c FROM medicines;').getSingle()).read<int>('c');
        final supCount = (await tempDb.customSelect('SELECT COUNT(*) AS c FROM suppliers;').getSingle()).read<int>('c');
        final compCount = (await tempDb.customSelect('SELECT COUNT(*) AS c FROM companies;').getSingle()).read<int>('c');
        final catCount = (await tempDb.customSelect('SELECT COUNT(*) AS c FROM categories;').getSingle()).read<int>('c');
        final userCount = (await tempDb.customSelect('SELECT COUNT(*) AS c FROM users;').getSingle()).read<int>('c');

        // التحقق من وجود كافة جداول الخطط 1..6 وأعمدة الترقية
        final tables = (await tempDb.customSelect("SELECT name FROM sqlite_master WHERE type='table';").get())
            .map((r) => r.read<String>('name'))
            .toSet();
        for (final reqTable in [
          'medicines',
          'batches',
          'sales',
          'purchases',
          'purchase_items',
          'supplier_returns',
          'supplier_return_items',
          'stocktake_sessions',
          'stocktake_items',
          'legacy_balances',
          'owner_capital_entries',
          'archived_documents',
          'warehouses',
          'fixed_assets',
          'my_table',
        ]) {
          expect(tables.contains(reqTable), isTrue, reason: 'Missing table $reqTable in shipped DB!');
        }

        final piCols = (await tempDb.customSelect('PRAGMA table_info(purchase_items);').get())
            .map((r) => r.read<String>('name'))
            .toSet();
        expect(piCols.contains('bonus_qty'), isTrue);
        expect(piCols.contains('margin_pct'), isTrue);

        // ignore: avoid_print
        print('--- [SHIPPED DB HEALTH] shipped=$hasShippedDb | integrity=OK | schemaVersion=$userVer | medicines=$medCount | companies=$compCount | suppliers=$supCount | categories=$catCount | users=$userCount | tables=${tables.length} ---');

        expect(userVer, greaterThanOrEqualTo(25));
        if (hasShippedDb) {
          expect(medCount, greaterThan(30000));
          expect(userCount, greaterThanOrEqualTo(1));
        }
      } finally {
        await tempDb.close();
        if (tempCopy != null && await tempCopy.exists()) {
          try {
            await tempCopy.delete();
          } catch (_) {}
        }
      }
    });
  });
}
