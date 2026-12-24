import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/security/audit_logger.dart';
import 'package:pharmaos/core/services/shift_manager_service.dart';
import 'package:pharmaos/features/accounting/data/datasources/accounting_datasource.dart';
import 'package:pharmaos/features/accounting/data/repositories/accounting_repository_impl.dart';
import 'package:pharmaos/features/accounting/data/repositories/general_ledger_repository_impl.dart';
import 'package:pharmaos/features/cash_register/data/datasources/cash_register_datasource.dart';
import 'package:pharmaos/features/cash_register/data/repositories/cash_register_repository_impl.dart';
import 'package:pharmaos/features/customers/data/datasources/customer_ledger_datasource.dart';
import 'package:pharmaos/features/customers/data/datasources/customers_datasource.dart';
import 'package:pharmaos/features/inventory/data/datasources/inventory_datasource.dart';
import 'package:pharmaos/features/purchases/data/datasources/purchases_datasource.dart';
import 'package:pharmaos/features/returns/data/datasources/returns_datasource.dart';
import 'package:pharmaos/features/sales/data/datasources/sales_datasource.dart';
import 'package:pharmaos/features/sales/domain/entities/sales_entity.dart';
import 'package:pharmaos/features/suppliers/data/datasources/supplier_ledger_datasource.dart';
import 'package:pharmaos/features/suppliers/data/datasources/suppliers_datasource.dart';
import 'package:pharmaos/features/suppliers/data/repositories/suppliers_repository_impl.dart';
import 'package:pharmaos/features/workers/data/repositories/payroll_repository_impl.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late GeneralLedgerRepositoryImpl glRepo;
  late InventoryDataSourceImpl inventoryDs;
  late SalesDataSourceImpl salesDs;
  late ReturnsDataSourceImpl returnsDs;
  late CashRegisterRepositoryImpl cashRepo;
  late PurchasesDataSourceImpl purchasesDs;
  late SuppliersRepositoryImpl suppliersRepo;
  late AccountingRepositoryImpl accountingRepo;
  late CustomersDataSourceImpl customersDs;
  late CustomerLedgerDataSource customerLedgerDs;
  late SupplierLedgerDataSource supplierLedgerDs;
  late PayrollRepositoryImpl payrollRepo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ShiftManagerService.activeShiftNotifier.value = null;
    db = AppDatabase.forTesting(NativeDatabase.memory());

    final sl = GetIt.instance;
    await sl.reset();
    sl.registerSingleton<AppDatabase>(db);

    glRepo = GeneralLedgerRepositoryImpl(db);
    await glRepo.seedDefaultAccountsIfEmpty();

    inventoryDs = InventoryDataSourceImpl(db, glRepo);
    salesDs = SalesDataSourceImpl(db, glRepo);
    returnsDs = ReturnsDataSourceImpl(db, glRepo);
    cashRepo = CashRegisterRepositoryImpl(CashRegisterDataSourceImpl(db));
    purchasesDs = PurchasesDataSourceImpl(db, glRepo);
    final suppDs = SuppliersDataSourceImpl(db, glRepo);
    suppliersRepo = SuppliersRepositoryImpl(suppDs);
    final accDs = AccountingDataSourceImpl(db, glRepo);
    accountingRepo = AccountingRepositoryImpl(
      dataSource: accDs,
      suppliersRepository: suppliersRepo,
    );
    customersDs = CustomersDataSourceImpl(db, glRepo);
    customerLedgerDs = CustomerLedgerDataSource(db);
    supplierLedgerDs = SupplierLedgerDataSource(db);
    payrollRepo = PayrollRepositoryImpl(db, AuditLogger(db), glRepo);
  });

  tearDown(() async {
    ShiftManagerService.activeShiftNotifier.value = null;
    await db.close();
  });

  test('Cash drawer matches active shift float, sales, partial returns, wallet GL & customer debt', () async {
    final supplier = await suppliersRepo.create(name: 'شركة النهدي');
    final medId = await db.into(db.medicines).insert(
          MedicinesCompanion.insert(
            sku: 'TEST-100',
            barcode: '6280000100',
            nameAr: 'دواء فحص محاسبي',
            purchasePrice: 30,
            sellingPrice: 50,
            qtyPerPack: const drift.Value(1),
            qtyPerStrip: const drift.Value(10),
            medicineType: const drift.Value(1),
            supplierId: drift.Value(supplier.id),
          ),
        );

    // توريد مخزون سابق (قبل الوردية بمبلغ كبير) لا يجب أن يصفر عهدة الوردية الجديدة
    await db.into(db.batches).insert(
          BatchesCompanion.insert(
            medicineId: medId,
            quantity: 200,
            purchasePrice: 30,
          ),
        );
    await db.into(db.purchases).insert(
          PurchasesCompanion.insert(
            purchaseNumber: 'PUR-HIST-1',
            supplierInvoiceRef: const drift.Value('توريد مخزون'),
            supplierId: supplier.id,
            totalAmount: 100000,
            paidAmount: const drift.Value(100000),
            paymentMethod: const drift.Value('نقدي'),
            createdAt: drift.Value(DateTime.now().subtract(const Duration(days: 2))),
          ),
        );

    // بدء وردية بعهدة 5093 وعجز افتتاح 907 عن المتوقع 6000
    final shiftStart = DateTime.now().subtract(const Duration(minutes: 5));
    await ShiftManagerService.startNewShift(
      expectedOpeningCash: 6000.0,
      countedOpeningCash: 5093.0,
      cashierName: 'الكاشير المناوب',
      openingVarianceReason: 'نقص افتتاحي مسجل',
      customStartTime: shiftStart,
    );

    final initialStats = await ShiftManagerService.getLiveStats();
    final initialCashRepoBal = await cashRepo.getCashBalance();
    expect(initialStats.expectedCashInDrawer, equals(5093.0));
    expect(initialCashRepoBal, equals(5093.0), reason: 'يجب تطابق شريط الدرج مع العهدة الافتتاحية وعدم تصفيره');

    // بيع نقدي 2 باكت (20 حبة) بسعر 500 للباكت = 1000
    final cashSale = await salesDs.createSaleTransactional(
      items: [
        CartLineInput(
          medicineId: medId,
          medicineName: 'دواء فحص محاسبي',
          quantity: 20,
          unitPrice: 500,
          unitName: 'باكت',
          conversionFactor: 10,
          selectedQuantity: 2,
        ),
      ],
      discount: 0,
      paymentMethod: 'نقدي',
    );
    expect(cashSale.totalAmount, equals(1000.0));

    // مرتجع جزئي لحبتين (2 حبة * 50 = 100) من البيع النقدي
    final cashSaleItem = await (db.select(db.saleItems)..where((si) => si.saleId.equals(cashSale.id))).getSingle();
    await returnsDs.createCustomerReturnTransactional(
      saleItemId: cashSaleItem.id,
      quantity: 2,
      paymentMethod: 'نقدي',
      settlementMethod: 'refund',
      reason: 'مرتجع جزئي حبتين',
    );

    // يجب ألا تسقط بقية فاتورة البيع النقدي عند تغير حالتها إلى partially_returned
    final afterReturnStats = await ShiftManagerService.getLiveStats();
    final afterReturnCashBal = await cashRepo.getCashBalance();
    expect(afterReturnStats.totalCashSales, equals(1000.0));
    expect(afterReturnStats.cashReturnsAmount, equals(100.0));
    expect(afterReturnStats.expectedCashInDrawer, equals(5993.0));
    expect(afterReturnCashBal, equals(5993.0));

    // بيع بالمحفظة بمبلغ 500 -> يدخل حساب 1104 (البنك والمحافظ) وليس 1102 (المخزون)
    await cashRepo.addWallet('كريمي جوال');
    final wallets = await cashRepo.getWallets();
    final walletId = wallets.first.id;
    await salesDs.createSaleTransactional(
      items: [
        CartLineInput(
          medicineId: medId,
          medicineName: 'دواء فحص محاسبي',
          quantity: 10,
          unitPrice: 500,
          unitName: 'باكت',
          conversionFactor: 10,
          selectedQuantity: 1,
        ),
      ],
      discount: 0,
      paymentMethod: 'محفظة',
      walletId: walletId,
      walletName: 'كريمي جوال',
    );

    final bankAccId = await glRepo.getAccountIdByCode('1104');
    expect(bankAccId, isNotNull);
    final bankAccount = await glRepo.getAccount(bankAccId!);
    expect(bankAccount!.balance, equals(500.0));

    // بيع آجل بمبلغ 600 مع خصم 100 (صافي الفاتورة = 500) لعميل ثم مرتجع حبتين
    final customer = await customersDs.create(name: 'عميل آجل');
    final creditSale = await salesDs.createSaleTransactional(
      items: [
        CartLineInput(
          medicineId: medId,
          medicineName: 'دواء فحص محاسبي',
          quantity: 10,
          unitPrice: 600,
          unitName: 'باكت',
          conversionFactor: 10,
          selectedQuantity: 1,
        ),
      ],
      discount: 100,
      paymentMethod: 'آجل',
      customerId: customer.id,
    );
    expect(creditSale.totalAmount, equals(500.0));

    // التحقق من عدم خصم الخصم مرتين في كشف حساب العميل
    final ledgerEntries = await customerLedgerDs.getCustomerLedger(customer.id);
    expect(ledgerEntries.last.balance, equals(500.0));

    // مرتجع حبتين من الفاتورة الآجلة (500 / 10 * 2 = 100)
    final creditSaleItem = await (db.select(db.saleItems)..where((si) => si.saleId.equals(creditSale.id))).getSingle();
    await returnsDs.createCustomerReturnTransactional(
      saleItemId: creditSaleItem.id,
      quantity: 2,
      settlementMethod: 'deduction',
      paymentMethod: 'آجل',
    );

    // يجب ألا ينقص المرتجع الآجل من درج الكاش أبداً!
    expect((await ShiftManagerService.getLiveStats()).expectedCashInDrawer, equals(5993.0));
    expect(await cashRepo.getCashBalance(), equals(5993.0));

    // يجب أن يتطابق رصيد العميل مع كشف حسابه (500 - 100 = 400)
    final creditTotals = await customersDs.getCreditTotalsPerCustomer();
    expect(creditTotals.firstWhere((c) => c.customerId == customer.id).totalCredit, equals(400.0));
    final updatedLedger = await customerLedgerDs.getCustomerLedger(customer.id);
    expect(updatedLedger.last.balance, equals(400.0));

    // إتلاف 5 حبات بسعر شراء 30 = 150 -> يسجل قيد مصروفات التوالف 5102 (150) دون إغلاق الدرج النقدي
    await inventoryDs.writeOffStock(
      medicineId: medId,
      quantity: 5,
      reason: 'تالف',
    );
    final exp5102Id = await glRepo.getAccountIdByCode('5102');
    expect((await glRepo.getAccount(exp5102Id!))!.balance, equals(150.0));
  });

  test('Supplier payment allocation, ledger anti-double-counting & payroll GL 5202', () async {
    // فتح وردية بعهدة نقدية كافية للوفاء بحارس الخزينة (أونكس) عند الدفع النقدي
    await ShiftManagerService.startNewShift(
      expectedOpeningCash: 20000.0,
      countedOpeningCash: 20000.0,
      cashierName: 'المدير المالي',
    );
    final supplier = await suppliersRepo.create(name: 'مورد المشتريات');
    final medId = await db.into(db.medicines).insert(
          MedicinesCompanion.insert(
            sku: 'SUP-TEST',
            barcode: '6280000999',
            nameAr: 'دواء مشتريات',
            purchasePrice: 100,
            sellingPrice: 150,
            supplierId: drift.Value(supplier.id),
          ),
        );

    final purchase = await purchasesDs.createPurchaseTransactional(
      supplierId: supplier.id,
      supplierInvoiceRef: 'INV-SUP-100',
      items: [
        (
          medicineId: medId,
          quantity: 10,
          unitCost: 1000.0,
          sellingPrice: 1500.0,
          batchNumber: 'B1',
          expiryDate: DateTime(2028, 1, 1),
          qtyCarton: 0,
          qtyPack: 10,
          qtyStrip: 0,
          qtyPill: 0,
        ),
      ],
      paidAmount: 4000.0,
    );

    // سداد دفعة عبر فاتورة الشراء (كانت فارغة سابقاً!)
    await purchasesDs.addPaymentToPurchase(
      purchaseId: purchase.id,
      amount: 3000.0,
      paymentMethod: 'نقدي',
    );

    // التحقق من عدم تضاعف السداد في أرصدة المحاسبة وكشف حساب المورد
    final balances = await accountingRepo.getSupplierBalances();
    final b = balances.firstWhere((x) => x.supplierId == supplier.id);
    expect(b.totalPurchased, equals(10000.0));
    expect(b.totalPaid, equals(7000.0));
    expect(b.remainingDebt, equals(3000.0));

    final ledger = await supplierLedgerDs.getSupplierLedger(supplier.id);
    expect(ledger.last.balance, equals(3000.0));

    // دفع راتب يسجل على 5202 (الرواتب والأجور) وليس 5101 (COGS)
    final workerId = await db.into(db.workers).insert(WorkersCompanion.insert(name: 'صيدلي الراتب'));
    final payrollId = await db.into(db.payroll).insert(
          PayrollCompanion.insert(
            workerId: workerId,
            month: 11,
            year: 2026,
            baseSalary: 1500,
            netSalary: 1500,
          ),
        );
    await payrollRepo.payPayroll(payrollId: payrollId, paymentMethod: 'نقدي', paidBy: 1);

    final salaryAccId = await glRepo.getAccountIdByCode('5202');
    final cogsAccId = await glRepo.getAccountIdByCode('5101');
    expect((await glRepo.getAccount(salaryAccId!))!.balance, equals(1500.0));
    expect((await glRepo.getAccount(cogsAccId!))!.balance, equals(0.0));
  });
}
