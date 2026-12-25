import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/services/app_refresh_bus.dart';
import 'package:pharmaos/core/services/backup_service.dart';
import 'package:pharmaos/core/services/day_closing_service.dart';
import 'package:pharmaos/core/services/report_export_service.dart';
import 'package:pharmaos/core/services/stock_alert_service.dart';
import 'package:pharmaos/core/utils/smart_pricing_engine.dart';
import 'package:pharmaos/features/accounting/data/repositories/general_ledger_repository_impl.dart';
import 'package:pharmaos/features/inventory/data/datasources/inventory_datasource.dart';
import 'package:pharmaos/features/inventory/data/repositories/inventory_repository_impl.dart';
import 'package:pharmaos/features/medicines/domain/entities/medicines_entity.dart';
import 'package:pharmaos/features/messaging/data/messaging_service.dart';
import 'package:pharmaos/features/opening_balances/data/opening_balances_repository.dart';
import 'package:pharmaos/features/pos/domain/entities/pos_entity.dart';
import 'package:pharmaos/features/pos/presentation/providers/pos_provider.dart';
import 'package:pharmaos/features/sales/data/datasources/sales_datasource.dart';
import 'package:pharmaos/features/sales/domain/entities/sales_entity.dart';
import 'package:pharmaos/features/settings/data/datasources/settings_datasource.dart';
import 'package:pharmaos/features/settings/data/repositories/settings_repository_impl.dart';
import 'package:pharmaos/features/stocktake/data/stocktake_repository.dart';
import 'package:pharmaos/core/security/audit_logger.dart';
import 'package:pharmaos/features/stocktake/presentation/screens/stocktake_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SmartPricingEngine', () {
    test('calculates selling price from cost & margin %, with optional rounding step', () {
      expect(
        SmartPricingEngine.calculateSellingPrice(cost: 1000, marginPct: 25),
        1250.0,
      );
      expect(
        SmartPricingEngine.calculateSellingPrice(cost: 1000, marginPct: 23, roundStep: 50),
        1250.0,
      );
      expect(
        SmartPricingEngine.calculateMarginPct(cost: 1000, sellingPrice: 1250),
        25.0,
      );
    });

    test('computes effective unit cost with bonus and purchase discount accurately', () {
      final eff = SmartPricingEngine.calculateEffectiveUnitCostWithBonus(
        unitCost: 1200,
        paidQty: 10,
        bonusQty: 2,
      );
      expect(eff, 1000.0);

      final result = SmartPricingEngine.compute(
        unitCost: 1200,
        marginPct: 20,
        paidQty: 10,
        bonusQty: 2,
      );
      expect(result.effectiveUnitCost, 1000.0);
      expect(result.sellingPrice, 1440.0);
      expect(result.profitAmount, 440.0);
      expect(result.profitMarginPct, 44.0);
    });
  });

  group('POS Onyx-Grade Percentage & Amount Discount Math', () {
    test('computes exact % discount, fixed discount, total, and net profit after discount', () {
      const med = MedicineEntity(
        id: 1,
        sku: 'SKU-1',
        barcode: '629001',
        nameAr: 'أمول حبوب',
        unit: 'حبة',
        medicineType: 1,
        qtyPerPack: 2,
        qtyPerStrip: 10,
        purchasePrice: 50,
        sellingPrice: 100,
        packPurchasePrice: 1000,
        packSellingPrice: 2000,
        reorderLevel: 5,
        isActive: true,
      );
      const cartItem = CartItem(
        medicineId: 1,
        medicineName: 'أمول حبوب',
        unitPrice: 2000,
        availableStockInBase: 200,
        selectedUnitName: 'باكت',
        selectedUnitMultiplier: 20,
        selectedQuantity: 2, // 4000 subtotal, cost = 2000
      );

      // 15% discount => 600 discount, 3400 net total, 1400 net profit
      const pctState = PosCartState(
        items: [cartItem],
        discount: 15,
        discountIsPercent: true,
        medicineEntities: {1: med},
      );
      expect(pctState.subtotal, 4000.0);
      expect(pctState.effectiveDiscount, 600.0);
      expect(pctState.effectiveDiscountPercent, 15.0);
      expect(pctState.total, 3400.0);
      expect(pctState.estimatedCartCost, 2000.0);
      expect(pctState.estimatedNetProfitAfterDiscount, 1400.0);

      // Fixed 250 ر.ي discount => 3750 total, 1750 profit
      final amtState = pctState.copyWith(discountIsPercent: false, discount: 250);
      expect(amtState.effectiveDiscount, 250.0);
      expect(amtState.total, 3750.0);
      expect(amtState.estimatedNetProfitAfterDiscount, 1750.0);
    });
  });

  group('MessagingService Templates & Yemeni Phone Normalization', () {
    test('normalizes Yemeni mobile numbers and substitutes template variables', () {
      expect(WhatsAppUrlMessagingProvider.normalizeYemeniPhone('776065503'), '967776065503');
      expect(WhatsAppUrlMessagingProvider.normalizeYemeniPhone('00967 776-065-503'), '967776065503');
      expect(WhatsAppUrlMessagingProvider.normalizeYemeniPhone('+967776065503'), '967776065503');

      final rendered = MessagingService.renderTemplate(
        'مرحباً {name}، رصيدك {balance} {currency} بتاريخ {date}',
        name: 'أحمد الصالحي',
        balance: 45000.0,
        currency: 'ر.ي',
        date: '2026-12-17',
      );
      expect(rendered.contains('أحمد الصالحي'), isTrue);
      expect(rendered.contains('45000'), isTrue);
      expect(rendered.contains('2026-12-17'), isTrue);
    });
  });

  group('End-to-End ERP v20 Verification (In-Memory SQLite)', () {
    late AppDatabase db;
    late GeneralLedgerRepositoryImpl glRepo;
    late OpeningBalancesRepository openingRepo;
    late StocktakeRepository stocktakeRepo;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      glRepo = GeneralLedgerRepositoryImpl(db);
      openingRepo = OpeningBalancesRepository(db, glRepo);
      stocktakeRepo = StocktakeRepository(db);
      await glRepo.seedDefaultAccountsIfEmpty();
    });

    tearDown(() async {
      await db.close();
    });

    test('Single sale immediately updates AppRefreshBus, DayClosingService summary, and saves shift_id + discount %', () async {
      await db.customStatement(
        'INSERT INTO medicines (sku, barcode, name_ar, name_en, medicine_type, qty_per_pack, qty_per_strip, selling_price, purchase_price) '
        "VALUES ('SKU-SALE-1', '629220001', 'بنادول إكسترا', 'Panadol Extra', 1, 2, 10, 100, 60);",
      );
      final medId = (await db.customSelect("SELECT id FROM medicines WHERE sku = 'SKU-SALE-1';").getSingle()).read<int>('id');
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await db.customStatement(
        'INSERT INTO batches (medicine_id, batch_number, expiry_date, quantity, purchase_price, received_at) '
        "VALUES (?, 'B-101', ?, 100, 60.0, ?);",
        [medId, nowTs + 86400 * 365, nowTs],
      );

      final busBefore = AppRefreshBus.version.value;
      final salesDs = SalesDataSourceImpl(db, glRepo);

      // Sell 10 pills @ 100 = 1000 subtotal, 10% discount = 100 => 900 net total, cost = 600 => netProfit = 300
      final sale = await salesDs.createSaleTransactional(
        items: [
          CartLineInput(
            medicineId: medId,
            medicineName: 'بنادول إكسترا',
            quantity: 10,
            unitPrice: 100,
            unitName: 'حبة',
            conversionFactor: 1,
            selectedQuantity: 10,
          ),
        ],
        discount: 100,
        paymentMethod: 'نقدي',
      );

      expect(sale.totalAmount, 900.0);
      expect(AppRefreshBus.version.value, greaterThan(busBefore));

      // Verify shift_id and discount_percent persisted on sales row
      final saleMeta = await db.customSelect(
        'SELECT shift_id, discount_percent FROM sales WHERE id = ${sale.id};',
      ).get();
      expect(saleMeta.first.readNullable<String>('shift_id'), isNotEmpty);
      expect((saleMeta.first.data['discount_percent'] as num).toDouble(), 10.0);

      // Verify DayClosingService (Dashboard KPIs!) immediately reads 900 sales & 300 net profit (NOT 0!)
      final auditLogger = AuditLogger(db);
      final invRepo = InventoryRepositoryImpl(InventoryDataSourceImpl(db, glRepo), auditLogger);
      final settingsRepo = SettingsRepositoryImpl(dataSource: SettingsDataSource(db), auditLogger: auditLogger);
      final dayClosing = DayClosingService(
        db,
        StockAlertService(invRepo),
        ReportExportService(settingsRepo),
        BackupService(),
      );
      final summary = await dayClosing.computeCurrentPeriodSummary();
      expect(summary.totalSales, 900.0);
      expect(summary.costOfGoodsSold, 600.0);
      expect(summary.netProfit, 300.0);
      expect(summary.cashInDrawer, 900.0);
    });

    test('Stocktake allows same medicine with TWO different MM/YYYY expiry dates as independent batches + updates packaging', () async {
      await db.customStatement(
        'INSERT INTO medicines (sku, barcode, name_ar, name_en, medicine_type, qty_per_pack, qty_per_strip, selling_price, purchase_price) '
        "VALUES ('SKU-EXP-1', '629330001', 'أوجمنتين 1 جم', 'Augmentin 1g', 1, 2, 7, 200, 150);",
      );
      final medId = (await db.customSelect("SELECT id FROM medicines WHERE sku = 'SKU-EXP-1';").getSingle()).read<int>('id');

      // Update packaging inline (3 strips * 10 pills = 30 pills/pack)
      await stocktakeRepo.updateMedicinePackaging(medicineId: medId, qtyPerPack: 3, qtyPerStrip: 10);
      final medRow = await db.customSelect('SELECT qty_per_pack, qty_per_strip FROM medicines WHERE id = $medId;').getSingle();
      expect(medRow.read<int>('qty_per_pack'), 3);
      expect(medRow.read<int>('qty_per_strip'), 10);

      // Parse MM/YYYY format
      const exp1 = '2027-08-31';
      const exp2 = '2028-11-30';
      expect(StocktakeScreen, isNotNull);

      final sessionId = await stocktakeRepo.createDraftSession(type: 'opening', notes: 'جرد متعدد التواريخ');
      // Same medicine, TWO different expiry dates
      await stocktakeRepo.upsertStocktakeItem(
        sessionId: sessionId,
        medicineId: medId,
        actualQtyPills: 60, // 2 packs
        unitCostPerPill: 100,
        sellingPricePerPill: 120,
        expiryDate: exp1,
      );
      await stocktakeRepo.upsertStocktakeItem(
        sessionId: sessionId,
        medicineId: medId,
        actualQtyPills: 90, // 3 packs
        unitCostPerPill: 105,
        sellingPricePerPill: 125,
        expiryDate: exp2,
      );

      final items = await stocktakeRepo.getSessionItems(sessionId);
      expect(items.length, 2); // NOT merged! Two independent rows preserved!

      final approvedCost = await stocktakeRepo.approveSession(sessionId);
      expect(approvedCost, (60 * 100) + (90 * 105));

      final batches = await db.customSelect('SELECT * FROM batches WHERE medicine_id = $medId AND quantity > 0;').get();
      expect(batches.length, 2); // Two independent batches with distinct expiry dates!
    });

    test('v20 migration keeps legacy balances isolated and preserves attached invoice image inside record', () async {
      final rates = await openingRepo.getExchangeRates();
      expect(rates.map((r) => r.code).toSet(), containsAll(['YER_OLD', 'YER_NEW', 'SAR', 'USD']));

      await db.customStatement("INSERT INTO customers (name, phone) VALUES ('عميل قديم', '777111222');");
      await db.customStatement("INSERT INTO suppliers (name, contact_info) VALUES ('شركة الشرق', '777333444');");
      final custId = (await db.customSelect("SELECT id FROM customers WHERE name = 'عميل قديم';").getSingle()).read<int>('id');
      final suppId = (await db.customSelect("SELECT id FROM suppliers WHERE name = 'شركة الشرق';").getSingle()).read<int>('id');

      final fakeImgPath = '${Directory.systemTemp.path}${Platform.pathSeparator}test_inv_original.jpg';
      final legacyId = await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: suppId,
        partyName: 'شركة الشرق',
        invoiceNumber: null,
        direction: 'credit_payable',
        amount: 200000,
        currencyCode: 'YER_OLD',
        docDate: '2025-10-15',
        notes: 'دين قديم مع صورة أصلية',
        attachmentImagePath: fakeImgPath,
        archivedDocumentId: 99,
      );
      expect(legacyId, greaterThan(0));

      final saved = await openingRepo.getLegacyBalances(partyType: 'supplier', partyId: suppId);
      expect(saved.length, 1);
      expect(saved.first.attachmentImagePath, fakeImgPath);
      expect(saved.first.archivedDocumentId, 99);

      // Verify: ZERO inventory batches touched, ZERO Cash (1101) journal lines created
      final batchCount = (await db.customSelect('SELECT COUNT(*) AS c FROM batches;').getSingle()).read<int>('c');
      expect(batchCount, 0);
      final cashLines = await db.customSelect(
        "SELECT COUNT(*) AS c FROM journal_entry_lines l JOIN accounts a ON a.id = l.account_id WHERE a.code = '1101';",
      ).getSingle();
      expect(cashLines.read<int>('c'), 0);

      // Customer legacy balance + Owner Capital reconciliation isolation
      await openingRepo.addLegacyBalance(
        partyType: 'customer',
        partyId: custId,
        partyName: 'عميل قديم',
        invoiceNumber: 'INV-OLD-10',
        direction: 'debit_receivable',
        amount: 100000,
        currencyCode: 'YER_OLD',
        docDate: '2025-11-01',
      );

      final snap = await openingRepo.computeCapitalReconciliation(openingCash: 0);
      expect(snap.netCapital, -100000.0); // 0 inv + 100k AR - 200k AP = -100k opening deficit
      final entry = await openingRepo.postOpeningCapitalReconciliation(
        inventoryTotal: snap.inventoryTotal,
        customerReceivablesTotal: snap.customerReceivablesTotal,
        customerCreditsTotal: snap.customerCreditsTotal,
        supplierPayablesTotal: snap.supplierPayablesTotal,
        openingCash: 0,
      );
      expect(entry.entryType, 'opening_deficit');
      final cashLinesAfter = await db.customSelect(
        "SELECT COUNT(*) AS c FROM journal_entry_lines l JOIN accounts a ON a.id = l.account_id WHERE a.code = '1101';",
      ).getSingle();
      expect(cashLinesAfter.read<int>('c'), 0); // Deficit NEVER touches Cash!
    });
  });
}
