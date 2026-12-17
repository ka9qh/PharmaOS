import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/utils/smart_pricing_engine.dart';
import 'package:pharmaos/features/accounting/data/repositories/general_ledger_repository_impl.dart';
import 'package:pharmaos/features/messaging/data/messaging_service.dart';
import 'package:pharmaos/features/opening_balances/data/opening_balances_repository.dart';
import 'package:pharmaos/features/stocktake/data/stocktake_repository.dart';

void main() {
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
      // 10 paid @ 1200 + 2 bonus => 12,000 / 12 = 1,000 per unit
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

  group('Accounting Isolation & ERP v19 Migration (In-Memory SQLite)', () {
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

    test('v19 migration seeds 4 Yemeni currencies and enforces legacy balance isolation', () async {
      final rates = await openingRepo.getExchangeRates();
      expect(rates.map((r) => r.code).toSet(), containsAll(['YER_OLD', 'YER_NEW', 'SAR', 'USD']));

      // Insert a customer & supplier
      await db.customStatement("INSERT INTO customers (name, phone) VALUES ('عميل قديم', '777111222');");
      await db.customStatement("INSERT INTO suppliers (name, contact_info) VALUES ('شركة الشرق', '777333444');");
      final custId = (await db.customSelect("SELECT id FROM customers WHERE name = 'عميل قديم';").getSingle()).read<int>('id');
      final suppId = (await db.customSelect("SELECT id FROM suppliers WHERE name = 'شركة الشرق';").getSingle()).read<int>('id');

      // Add legacy balances (supplier invoice_number is nullable!)
      await openingRepo.addLegacyBalance(
        partyType: 'customer',
        partyId: custId,
        partyName: 'عميل قديم',
        invoiceNumber: 'INV-OLD-10',
        direction: 'debit_receivable',
        amount: 100000,
        currencyCode: 'YER_OLD',
        docDate: '2025-11-01',
        notes: 'فاتورة سابقة بدون أصناف',
      );
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: suppId,
        partyName: 'شركة الشرق',
        invoiceNumber: null, // Nullable for suppliers!
        direction: 'credit_payable',
        amount: 200000,
        currencyCode: 'YER_OLD',
        docDate: '2025-10-15',
        notes: 'دين قديم بدون رقم فاتورة',
      );

      // Verify: ZERO inventory batches touched, ZERO Cash (1101) journal lines created
      final batchCount = (await db.customSelect('SELECT COUNT(*) AS c FROM batches;').getSingle()).read<int>('c');
      expect(batchCount, 0);

      final cashLines = await db.customSelect(
        "SELECT COUNT(*) AS c FROM journal_entry_lines l JOIN accounts a ON a.id = l.account_id WHERE a.code = '1101';",
      ).getSingle();
      expect(cashLines.read<int>('c'), 0);
    });

    test('stocktake + owner capital reconciliation posts strictly to Owner Capital (NOT Cash)', () async {
      // Seed medicine + customer + supplier
      await db.customStatement(
        "INSERT INTO medicines (sku, barcode, name_ar, name_en, medicine_type, qty_per_pack, qty_per_strip, selling_price, purchase_price) "
        "VALUES ('SKU-AMOL-1', '629110001', 'أمول حبوب', 'Amol Tabs', 1, 20, 10, 1200, 1000);",
      );
      final medId = (await db.customSelect("SELECT id FROM medicines WHERE name_ar = 'أمول حبوب';").getSingle()).read<int>('id');

      // 1. Run independent stocktake session & approve it (500 units * 1000 = 500,000 cost)
      final sessionId = await stocktakeRepo.createDraftSession(type: 'opening', notes: 'جرد افتتاحي');
      await stocktakeRepo.upsertStocktakeItem(
        sessionId: sessionId,
        medicineId: medId,
        actualQtyPills: 500,
        unitCostPerPill: 1000,
        categorySection: 'أدوية',
      );
      final approvedVal = await stocktakeRepo.approveSession(sessionId);
      expect(approvedVal, 500000.0);

      // 2. Add customer debt (+100,000) and supplier debt (-200,000)
      await db.customStatement("INSERT INTO customers (name) VALUES ('عميل أ');");
      await db.customStatement("INSERT INTO suppliers (name) VALUES ('مورد أ');");
      final custId = (await db.customSelect("SELECT id FROM customers WHERE name = 'عميل أ';").getSingle()).read<int>('id');
      final suppId = (await db.customSelect("SELECT id FROM suppliers WHERE name = 'مورد أ';").getSingle()).read<int>('id');

      await openingRepo.addLegacyBalance(
        partyType: 'customer',
        partyId: custId,
        partyName: 'عميل أ',
        invoiceNumber: 'OLD-1',
        direction: 'debit_receivable',
        amount: 100000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
      );
      await openingRepo.addLegacyBalance(
        partyType: 'supplier',
        partyId: suppId,
        partyName: 'مورد أ',
        invoiceNumber: null,
        direction: 'credit_payable',
        amount: 200000,
        currencyCode: 'YER_OLD',
        docDate: '2026-01-01',
      );

      // 3. Compute Capital Reconciliation with openingCash = 0:
      // (500,000 + 100,000 + 0) - (200,000 + 0) = +400,000
      final snap = await openingRepo.computeCapitalReconciliation(openingCash: 0);
      expect(snap.inventoryTotal, 500000.0);
      expect(snap.customerReceivablesTotal, 100000.0);
      expect(snap.supplierPayablesTotal, 200000.0);
      expect(snap.netCapital, 400000.0);

      // 4. Post to Owner Capital (ضمار المحل)
      final entry = await openingRepo.postOpeningCapitalReconciliation(
        inventoryTotal: snap.inventoryTotal,
        customerReceivablesTotal: snap.customerReceivablesTotal,
        customerCreditsTotal: snap.customerCreditsTotal,
        supplierPayablesTotal: snap.supplierPayablesTotal,
        openingCash: 0,
        notes: 'ترحيل ضمار المحل للاختبار',
      );
      expect(entry.entryType, 'opening_capital');
      expect(entry.netCapital, 400000.0);

      final netOwnerCap = await openingRepo.getCurrentNetOwnerCapital();
      expect(netOwnerCap, 400000.0);

      // 5. CRITICAL INVARIANT: ZERO entries touched Cash account (1101), and GL entry is balanced!
      final cashLines = await db.customSelect(
        "SELECT COUNT(*) AS c FROM journal_entry_lines l JOIN accounts a ON a.id = l.account_id WHERE a.code = '1101';",
      ).getSingle();
      expect(cashLines.read<int>('c'), 0);

      final glTotals = await db.customSelect(
        'SELECT COALESCE(SUM(debit), 0) AS d, COALESCE(SUM(credit), 0) AS c FROM journal_entry_lines;',
      ).getSingle();
      expect((glTotals.data['d'] as num).toDouble(), (glTotals.data['c'] as num).toDouble());
      expect((glTotals.data['d'] as num).toDouble(), 600000.0);

      // 6. Verify deficit scenario math as well
      const deficitSnap = CapitalReconciliationSnapshot(
        inventoryTotal: 100000,
        inventorySourceLabel: 'جرد اختباري',
        customerReceivablesTotal: 0,
        supplierPayablesTotal: 350000,
        customerCreditsTotal: 0,
        openingCash: 0,
      );
      expect(deficitSnap.netCapital, -250000.0);
    });
  });
}
