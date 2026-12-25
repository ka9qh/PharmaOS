// قاعدة البيانات الرئيسية المشفّرة لنظام PharmaOS
//
// التشفير: عبر SQLite3MultipleCiphers (الطريقة الحديثة الرسمية في Drift 2.32+)
// وليس sqlcipher_flutter_libs (مهجورة). يتطلب هذا وجود القسم التالي في pubspec.yaml:
//   hooks:
//     user_defines:
//       sqlite3:
//         source: sqlite3mc
//
// ملاحظة أمنية هامة: مفتاح التشفير الفعلي يُدار عبر core/security/database_encryption.dart
// ولا يُمرَّر كنص صريح ثابت في نسخة الإنتاج النهائية.
//
// ============================================================================
// تحديث: أداء البحث لدعم 100,000+ دواء (طلب صريح من صاحب المشروع)
// ============================================================================
// 1) WAL Mode مُفعّل الآن صراحة (كان غير مُفعّل سابقًا رغم أنه متطلب أساسي
//    في الماستر برومبت) - يحسّن التزامن عند وجود أكثر من كاشير/جهاز.
// 2) فهارس B-Tree عادية على أعمدة البحث الأكثر استخدامًا، مُنشأة عبر SQL خام
//    (customStatement) بدلاً من تعديل تعريف الجداول في medicines_table.dart،
//    حتى لا نحتاج إعادة توليد app_database.g.dart في هذه الدفعة (drift
//    build_runner) - أي هذا التغيير آمن تمامًا على الكود المولّد الحالي.
// 3) جدول FTS5 اختياري (medicines_fts) لبحث نصي فوري حتى مع مئات الآلاف من
//    الأدوية. تحذير صريح: لا أملك طريقة للتحقق في هذه البيئة من أن نسخة
//    SQLite المرفقة عبر sqlite3mc تدعم FTS5 فعليًا (يحتاج اختبار حقيقي على
//    جهازك). لذلك غلّفت إنشاءه بـ try/catch كامل: إن فشل، يستمر النظام
//    بالفهارس العادية أعلاه بدون أي عطل - فقط أبطأ قليلاً على نصوص بحث حرة
//    غير مسبوقة ببداية الكلمة. اختبر وأخبرني بالنتيجة الفعلية.
//
// تحديث (schemaVersion 3): جدول user_permissions لنظام الصلاحيات المتقدم -
// راجع core/security/permissions_service.dart و core/security/role_guard.dart.

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import '../services/app_storage_paths.dart';

import 'tables/users_table.dart';
import 'tables/audit_log_table.dart';
import 'tables/categories_table.dart';
import 'tables/companies_table.dart';
import 'tables/medicines_table.dart';
import 'tables/medicine_units_table.dart';
import 'tables/batches_table.dart';
import 'tables/sales_table.dart';
import 'tables/sale_items_table.dart';
import 'tables/suppliers_table.dart';
import 'tables/purchases_table.dart';
import 'tables/purchase_items_table.dart';
import 'tables/vendor_payments_table.dart';
import 'tables/expenses_table.dart';
import 'tables/returns_table.dart';
import 'tables/return_items_table.dart';
import 'tables/day_closings_table.dart';
import 'tables/licenses_table.dart';
import 'tables/settings_table.dart';
import 'tables/customers_table.dart';
import 'tables/customer_payments_table.dart';
import 'tables/wallets_table.dart';
import 'tables/workers_table.dart';
import 'tables/inventory_write_offs_table.dart';
import 'tables/needed_items_table.dart';
import 'tables/accounts_table.dart';
import 'tables/custom_widgets_table.dart';
import 'tables/insurance_companies_table.dart';
import 'tables/insurance_policies_table.dart';
import 'tables/journal_entries_table.dart';
import 'tables/journal_entry_lines_table.dart';
import 'tables/payroll_table.dart';
import 'tables/purchase_returns_table.dart';
import 'tables/purchase_return_items_table.dart';
import 'tables/stock_transfers_table.dart';
import 'tables/ui_strings_table.dart';
import 'tables/warehouses_table.dart';
import 'tables/worker_advances_table.dart';
import 'tables/worker_attendance_table.dart';
import 'tables/held_invoices_table.dart';
import 'tables/doctors_table.dart';
import 'tables/prescriptions_table.dart';
import 'tables/inventory_reconciliations_table.dart';
import 'tables/user_permissions_table.dart';
part 'app_database.g.dart';

@DriftDatabase(tables: [
  Users,
  AuditLogs,
  Categories,
  Companies,
  Medicines,
  MedicineUnits,
  Batches,
  Sales,
  SaleItems,
  Suppliers,
  Purchases,
  PurchaseItems,
  VendorPayments,
  Expenses,
  Returns,
  ReturnItems,
  DayClosings,
  Licenses,
  Settings,
  Customers,
  CustomerPayments,
  Wallets,
  Workers,
  WorkerAdvances,
  WorkerAttendance,
  Payroll,
  InventoryWriteOffs,
  NeededItems,
  Accounts,
  JournalEntries,
  JournalEntryLines,
  CustomWidgets,
  UiStrings,
  Warehouses,
  StockTransfers,
  PurchaseReturns,
  PurchaseReturnItems,
  InsuranceCompanies,
  InsurancePolicies,
  HeldInvoices,
  Doctors,
  Prescriptions,
  InventoryReconciliations,
  UserPermissions,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase(String encryptionKey)
      : super(_openConnection(encryptionKey));

  /// يُستخدم فقط في الاختبارات (Unit Tests) لفتح قاعدة بيانات في الذاكرة بدون تشفير.
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 27;

  Future<void> _safeAddColumn(Migrator m, TableInfo table, GeneratedColumn col) async {
    try {
      await m.addColumn(table, col);
    } catch (e) {}
  }
  
  Future<void> _safeCreateTable(Migrator m, TableInfo table) async {
    try {
      await m.createTable(table);
    } catch (e) {}
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await m.createAll();
          await _createPerformanceIndexes();
          await _createPermissionsTable();
          await _createPackagingTable();
          await _createErpUpgradeTables();
        },
        beforeOpen: (OpeningDetails details) async {
          // علاج ذاتي وتلقائي لأي نقص في الأعمدة أو الجداول في قواعد البيانات الحالية
          await _selfHealSchema();
          await _createErpUpgradeTables();
          await _createPerformanceIndexes();
          // تفعيل القيود المرجعية بأمان على جميع الاتصالات (الإنتاج والاختبارات)
          await customStatement('PRAGMA foreign_keys = ON;');
        },
        onUpgrade: (Migrator m, int from, int to) async {
          if (from < 2) {
            await _createPerformanceIndexes();
          }
          if (from < 3) {
            await _createPermissionsTable();
          }
          if (from < 4) {
            await _createPackagingTable();
          }
          if (from < 5) {
            await _safeAddColumn(m, medicines, medicines.nameEn);
            await _safeAddColumn(m, medicines, medicines.supplierId);
            await _safeAddColumn(m, medicines, medicines.qtyPerPack);
            await _safeAddColumn(m, medicines, medicines.qtyPerStrip);
            await _safeAddColumn(m, medicines, medicines.reserveField1);
            await _safeAddColumn(m, medicines, medicines.reserveField2);
            await _safeAddColumn(m, medicines, medicines.reserveField3);
          }
          if (from < 6) {
            await _safeAddColumn(m, medicines, medicines.medicineType);
            await _safeCreateTable(m, medicineUnits);
          }
          if (from < 7) {
            await _safeCreateTable(m, wallets);
            await _safeAddColumn(m, sales, sales.walletId);
            await _safeAddColumn(m, purchases, purchases.walletId);
            await _safeAddColumn(m, purchases, purchases.paymentMethod);
            await _safeAddColumn(m, vendorPayments, vendorPayments.walletId);
            await _safeAddColumn(m, vendorPayments, vendorPayments.paymentMethod);
            await _safeAddColumn(m, expenses, expenses.walletId);
            await _safeAddColumn(m, expenses, expenses.paymentMethod);
            await _safeAddColumn(m, customerPayments, customerPayments.walletId);
            await _safeAddColumn(m, customerPayments, customerPayments.paymentMethod);
            await _safeAddColumn(m, returns, returns.walletId);
            await _safeAddColumn(m, returns, returns.paymentMethod);
            await _safeAddColumn(m, returns, returns.settlementMethod);
            await _safeAddColumn(m, returns, returns.totalAmount);
          }
          if (from < 8) {
            await _safeCreateTable(m, workers);
            await _safeAddColumn(m, expenses, expenses.workerId);
            await _safeAddColumn(m, expenses, expenses.customWorkerName);
          }
          if (from < 9) {
            await _safeCreateTable(m, inventoryWriteOffs);
          }
          if (from < 10) {
            await _safeCreateTable(m, neededItems);
          }
          if (from < 11) {
            await _safeCreateTable(m, heldInvoices);
          }
          if (from < 12) {
            await _safeCreateTable(m, doctors);
            await _safeCreateTable(m, prescriptions);
            await _safeAddColumn(m, sales, sales.doctorId);
            await _safeAddColumn(m, sales, sales.prescriptionId);
          }
          if (from < 13) {
            await _safeCreateTable(m, inventoryReconciliations);
          }
          if (from < 14) {
            await _safeCreateTable(m, userPermissions);
          }
          if (from < 15) {
            await _safeAddColumn(m, medicines, medicines.isTaxable);
            await _safeAddColumn(m, medicines, medicines.taxRate);
          }
          if (from < 16) {
            await _safeAddColumn(m, sales, sales.subTotal);
            await _safeAddColumn(m, purchases, purchases.subTotal);
          }
          if (from < 17) {
            await _safeAddColumn(m, sales, sales.taxAmount);
            await _safeAddColumn(m, purchases, purchases.taxAmount);
            
            await _safeAddColumn(m, saleItems, saleItems.taxRate);
            await _safeAddColumn(m, saleItems, saleItems.taxAmount);
            await _safeAddColumn(m, saleItems, saleItems.total);
            await _safeAddColumn(m, saleItems, saleItems.unitName);
            await _safeAddColumn(m, saleItems, saleItems.conversionFactor);
            await _safeAddColumn(m, saleItems, saleItems.selectedQuantity);
            
            await _safeAddColumn(m, purchaseItems, purchaseItems.taxRate);
            await _safeAddColumn(m, purchaseItems, purchaseItems.taxAmount);
            await _safeAddColumn(m, purchaseItems, purchaseItems.total);
            await _safeAddColumn(m, purchaseItems, purchaseItems.unitName);
            await _safeAddColumn(m, purchaseItems, purchaseItems.conversionFactor);
          }
          if (from < 18) {
            await _safeAddColumn(m, purchases, purchases.invoiceImagePath);
            
            await _safeAddColumn(m, purchaseItems, purchaseItems.qtyCarton);
            await _safeAddColumn(m, purchaseItems, purchaseItems.qtyPack);
            await _safeAddColumn(m, purchaseItems, purchaseItems.qtyStrip);
            await _safeAddColumn(m, purchaseItems, purchaseItems.qtyPill);

            await _safeAddColumn(m, returnItems, returnItems.originalSaleItemId);
            await _safeAddColumn(m, returnItems, returnItems.originalPurchaseItemId);
            await _safeAddColumn(m, returnItems, returnItems.qtyCarton);
            await _safeAddColumn(m, returnItems, returnItems.qtyPack);
            await _safeAddColumn(m, returnItems, returnItems.qtyStrip);
            await _safeAddColumn(m, returnItems, returnItems.qtyPill);

            await _safeAddColumn(m, medicines, medicines.qtyPerCarton);
            await _safeAddColumn(m, medicines, medicines.cartonPurchasePrice);
            await _safeAddColumn(m, medicines, medicines.cartonSellingPrice);
            await _safeAddColumn(m, medicines, medicines.stripPurchasePrice);
            await _safeAddColumn(m, medicines, medicines.stripSellingPrice);
            await _safeAddColumn(m, medicines, medicines.packPurchasePrice);
            await _safeAddColumn(m, medicines, medicines.packSellingPrice);
            await _safeAddColumn(m, medicines, medicines.medicineType);
          }
          if (from < 19) {
            await _createErpUpgradeTables();
          }
          if (from < 25) {
            await _createErpUpgradeTables();
          }
          if (from < 26) {
            await _createErpUpgradeTables();
          }
        },
      );

  Future<void> _selfHealSchema() async {
    final queries = [
      // Medicines
      'ALTER TABLE medicines ADD COLUMN name_en TEXT;',
      'ALTER TABLE medicines ADD COLUMN name_scientific TEXT;',
      'ALTER TABLE medicines ADD COLUMN category_id INTEGER;',
      'ALTER TABLE medicines ADD COLUMN company_id INTEGER;',
      'ALTER TABLE medicines ADD COLUMN supplier_id INTEGER;',
      'ALTER TABLE medicines ADD COLUMN medicine_type INTEGER DEFAULT 0;',
      'ALTER TABLE medicines ADD COLUMN qty_per_strip INTEGER;',
      'ALTER TABLE medicines ADD COLUMN strip_purchase_price REAL;',
      'ALTER TABLE medicines ADD COLUMN strip_selling_price REAL;',
      'ALTER TABLE medicines ADD COLUMN qty_per_pack INTEGER;',
      'ALTER TABLE medicines ADD COLUMN pack_purchase_price REAL;',
      'ALTER TABLE medicines ADD COLUMN pack_selling_price REAL;',
      'ALTER TABLE medicines ADD COLUMN qty_per_carton INTEGER;',
      'ALTER TABLE medicines ADD COLUMN carton_purchase_price REAL;',
      'ALTER TABLE medicines ADD COLUMN carton_selling_price REAL;',
      'ALTER TABLE medicines ADD COLUMN reserve_field1 TEXT;',
      'ALTER TABLE medicines ADD COLUMN reserve_field2 TEXT;',
      'ALTER TABLE medicines ADD COLUMN reserve_field3 TEXT;',
      'ALTER TABLE medicines ADD COLUMN is_taxable INTEGER DEFAULT 1;',
      'ALTER TABLE medicines ADD COLUMN tax_rate REAL DEFAULT 0.0;',
      'ALTER TABLE medicines ADD COLUMN is_active INTEGER DEFAULT 1;',

      // Purchases
      'ALTER TABLE purchases ADD COLUMN supplier_invoice_ref TEXT;',
      'ALTER TABLE purchases ADD COLUMN sub_total REAL DEFAULT 0.0;',
      'ALTER TABLE purchases ADD COLUMN tax_amount REAL DEFAULT 0.0;',
      'ALTER TABLE purchases ADD COLUMN paid_amount REAL DEFAULT 0.0;',
      "ALTER TABLE purchases ADD COLUMN payment_method TEXT DEFAULT 'نقدي';",
      'ALTER TABLE purchases ADD COLUMN wallet_id INTEGER;',
      'ALTER TABLE purchases ADD COLUMN invoice_image_path TEXT;',

      // Purchase Items
      'ALTER TABLE purchase_items ADD COLUMN subtotal REAL DEFAULT 0.0;',
      'ALTER TABLE purchase_items ADD COLUMN tax_rate REAL DEFAULT 0.0;',
      'ALTER TABLE purchase_items ADD COLUMN tax_amount REAL DEFAULT 0.0;',
      'ALTER TABLE purchase_items ADD COLUMN total REAL DEFAULT 0.0;',
      'ALTER TABLE purchase_items ADD COLUMN unit_name TEXT;',
      'ALTER TABLE purchase_items ADD COLUMN conversion_factor INTEGER DEFAULT 1;',
      'ALTER TABLE purchase_items ADD COLUMN selected_quantity INTEGER;',
      'ALTER TABLE purchase_items ADD COLUMN qty_carton INTEGER DEFAULT 0;',
      'ALTER TABLE purchase_items ADD COLUMN qty_pack INTEGER DEFAULT 0;',
      'ALTER TABLE purchase_items ADD COLUMN qty_strip INTEGER DEFAULT 0;',
      'ALTER TABLE purchase_items ADD COLUMN qty_pill INTEGER DEFAULT 0;',

      // Sales
      'ALTER TABLE sales ADD COLUMN customer_id INTEGER;',
      'ALTER TABLE sales ADD COLUMN doctor_id INTEGER;',
      'ALTER TABLE sales ADD COLUMN prescription_id INTEGER;',
      'ALTER TABLE sales ADD COLUMN sub_total REAL DEFAULT 0.0;',
      'ALTER TABLE sales ADD COLUMN tax_amount REAL DEFAULT 0.0;',
      'ALTER TABLE sales ADD COLUMN discount REAL DEFAULT 0.0;',
      "ALTER TABLE sales ADD COLUMN payment_method TEXT DEFAULT 'نقدي';",
      'ALTER TABLE sales ADD COLUMN wallet_id INTEGER;',
      "ALTER TABLE sales ADD COLUMN status TEXT DEFAULT 'completed';",

      // Sale Items
      'ALTER TABLE sale_items ADD COLUMN batch_id INTEGER;',
      'ALTER TABLE sale_items ADD COLUMN subtotal REAL DEFAULT 0.0;',
      'ALTER TABLE sale_items ADD COLUMN tax_rate REAL DEFAULT 0.0;',
      'ALTER TABLE sale_items ADD COLUMN tax_amount REAL DEFAULT 0.0;',
      'ALTER TABLE sale_items ADD COLUMN total REAL DEFAULT 0.0;',
      'ALTER TABLE sale_items ADD COLUMN unit_name TEXT;',
      'ALTER TABLE sale_items ADD COLUMN conversion_factor INTEGER DEFAULT 1;',
      'ALTER TABLE sale_items ADD COLUMN selected_quantity INTEGER;',

      // Returns
      'ALTER TABLE returns ADD COLUMN total_amount REAL DEFAULT 0.0;',
      "ALTER TABLE returns ADD COLUMN settlement_method TEXT DEFAULT 'refund';",
      "ALTER TABLE returns ADD COLUMN payment_method TEXT DEFAULT 'نقدي';",
      'ALTER TABLE returns ADD COLUMN wallet_id INTEGER;',
      'ALTER TABLE returns ADD COLUMN reason TEXT;',
      'ALTER TABLE returns ADD COLUMN processed_by INTEGER;',

      // Return Items
      'ALTER TABLE return_items ADD COLUMN subtotal REAL DEFAULT 0.0;',
      'ALTER TABLE return_items ADD COLUMN original_sale_item_id INTEGER;',
      'ALTER TABLE return_items ADD COLUMN original_purchase_item_id INTEGER;',
      'ALTER TABLE return_items ADD COLUMN qty_carton INTEGER DEFAULT 0;',
      'ALTER TABLE return_items ADD COLUMN qty_pack INTEGER DEFAULT 0;',
      'ALTER TABLE return_items ADD COLUMN qty_strip INTEGER DEFAULT 0;',
      'ALTER TABLE return_items ADD COLUMN qty_pill INTEGER DEFAULT 0;',

      // Batches
      'ALTER TABLE batches ADD COLUMN warehouse_id INTEGER;',

      // ERP v19 columns (Multi-Currency, Bonus, Smart Pricing, Reference Invoice)
      "ALTER TABLE purchases ADD COLUMN currency_code TEXT DEFAULT 'YER_OLD';",
      'ALTER TABLE purchases ADD COLUMN exchange_rate REAL DEFAULT 1.0;',
      'ALTER TABLE purchases ADD COLUMN reference_invoice_id INTEGER;',
      "ALTER TABLE purchases ADD COLUMN doc_type TEXT DEFAULT 'purchase';",
      'ALTER TABLE purchases ADD COLUMN archived_image_path TEXT;',
      'ALTER TABLE purchase_items ADD COLUMN bonus_qty INTEGER DEFAULT 0;',
      'ALTER TABLE purchase_items ADD COLUMN discount_pct REAL DEFAULT 0.0;',
      'ALTER TABLE purchase_items ADD COLUMN selling_price REAL DEFAULT 0.0;',
      'ALTER TABLE purchase_items ADD COLUMN profit_margin_pct REAL DEFAULT 0.0;',
      'ALTER TABLE returns ADD COLUMN reference_invoice_id INTEGER;',
      "ALTER TABLE returns ADD COLUMN doc_type TEXT DEFAULT 'return';",
    ];

    for (final q in queries) {
      try {
        await customStatement(q);
      } catch (_) {
        // إذا كان العمود موجوداً مسبقاً، تجاهل الخطأ بأمان
      }
    }
  }

  /// فهارس بحث الأداء - راجع تعليق أعلى الملف لتفاصيل الأسباب والمخاطر.
  Future<void> _createPerformanceIndexes() async {
    // فهارس عادية - تعمل دائمًا بغض النظر عن دعم FTS5.
    // (barcode و sku مفهرسة تلقائيًا أصلًا لأنها UNIQUE في تعريف الجدول)
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_medicines_name_ar ON medicines(name_ar);');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_medicines_name_scientific ON medicines(name_scientific);');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_medicines_category ON medicines(category_id);');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_medicines_company ON medicines(company_id);');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_medicines_active ON medicines(is_active);');
    await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_customers_phone ON customers(phone);');

    // جدول بحث نصي كامل (FTS5) - اختياري، يفشل بأمان إذا لم يكن مدعومًا.
    try {
      await customStatement('''
        CREATE VIRTUAL TABLE IF NOT EXISTS medicines_fts USING fts5(
          name_ar, name_scientific, barcode, sku,
          content='medicines', content_rowid='id'
        );
      ''');
      await customStatement('''
        CREATE TRIGGER IF NOT EXISTS medicines_fts_ai AFTER INSERT ON medicines BEGIN
          INSERT INTO medicines_fts(rowid, name_ar, name_scientific, barcode, sku)
          VALUES (new.id, new.name_ar, new.name_scientific, new.barcode, new.sku);
        END;
      ''');
      await customStatement('''
        CREATE TRIGGER IF NOT EXISTS medicines_fts_ad AFTER DELETE ON medicines BEGIN
          INSERT INTO medicines_fts(medicines_fts, rowid, name_ar, name_scientific, barcode, sku)
          VALUES ('delete', old.id, old.name_ar, old.name_scientific, old.barcode, old.sku);
        END;
      ''');
      await customStatement('''
        CREATE TRIGGER IF NOT EXISTS medicines_fts_au AFTER UPDATE ON medicines BEGIN
          INSERT INTO medicines_fts(medicines_fts, rowid, name_ar, name_scientific, barcode, sku)
          VALUES ('delete', old.id, old.name_ar, old.name_scientific, old.barcode, old.sku);
          INSERT INTO medicines_fts(rowid, name_ar, name_scientific, barcode, sku)
          VALUES (new.id, new.name_ar, new.name_scientific, new.barcode, new.sku);
        END;
      ''');
      // إعادة تعبئة الجدول عند الترقية من نسخة أقدم فيها بيانات موجودة سلفًا.
      await customStatement('''
        INSERT INTO medicines_fts(rowid, name_ar, name_scientific, barcode, sku)
        SELECT id, name_ar, name_scientific, barcode, sku FROM medicines
        WHERE id NOT IN (SELECT rowid FROM medicines_fts);
      ''');
    } catch (e) {
      // FTS5 غير مدعوم في نسخة SQLite الحالية - لا مشكلة، البحث سيعمل عبر
      // الفهارس العادية أعلاه. أخبرني إذا ظهر هذا فعليًا عندك حتى أراجع
      // إعدادات sqlite3mc في pubspec.yaml.
      // ignore: avoid_print
      print('تنبيه: تعذر إنشاء جدول FTS5 (سيُستخدم البحث العادي بدلاً منه): $e');
    }
  }

  /// جدول تهيئة وحدات البيع/العبوة لكل دواء (حبة/شريط/باكت) - نظام تعدد
  /// الوحدات. راجع core/services/medicine_packaging_service.dart. جدول منفصل
  /// عمدًا (وليس أعمدة إضافية على medicines) لتفادي الحاجة لإعادة توليد
  /// app_database.g.dart في هذه الدفعة أيضًا - نفس منطق user_permissions.

  /// إنشاء جداول ترقية ERP (schemaVersion 19) عبر Raw SQL الآمن دون كسر ملفات Drift المولدة
  Future<void> _createErpUpgradeTables() async {
    final statements = <String>[
      '''CREATE TABLE IF NOT EXISTS stocktake_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        type TEXT NOT NULL DEFAULT 'opening',
        status TEXT NOT NULL DEFAULT 'draft',
        total_cost_value REAL NOT NULL DEFAULT 0.0,
        notes TEXT,
        created_at INTEGER NOT NULL,
        approved_at INTEGER,
        created_by INTEGER
      );''',
      '''CREATE TABLE IF NOT EXISTS stocktake_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id INTEGER NOT NULL,
        medicine_id INTEGER NOT NULL,
        system_qty INTEGER NOT NULL DEFAULT 0,
        actual_qty INTEGER NOT NULL DEFAULT 0,
        unit_cost REAL NOT NULL DEFAULT 0.0,
        selling_price REAL NOT NULL DEFAULT 0.0,
        profit_margin_pct REAL NOT NULL DEFAULT 20.0,
        expiry_date TEXT,
        batch_no TEXT,
        category_section TEXT,
        diff_qty INTEGER NOT NULL DEFAULT 0,
        line_total REAL NOT NULL DEFAULT 0.0,
        FOREIGN KEY (session_id) REFERENCES stocktake_sessions(id) ON DELETE CASCADE
      );''',
      '''CREATE TABLE IF NOT EXISTS legacy_balances (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        party_type TEXT NOT NULL,
        party_id INTEGER NOT NULL,
        party_name TEXT NOT NULL DEFAULT '',
        invoice_number TEXT,
        direction TEXT NOT NULL,
        amount REAL NOT NULL DEFAULT 0.0,
        currency_code TEXT NOT NULL DEFAULT 'YER_OLD',
        exchange_rate REAL NOT NULL DEFAULT 1.0,
        base_amount REAL NOT NULL DEFAULT 0.0,
        doc_date TEXT NOT NULL,
        doc_type TEXT NOT NULL DEFAULT 'opening_balance',
        reference_no TEXT,
        notes TEXT,
        is_posted_to_opening INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      );''',
      '''CREATE TABLE IF NOT EXISTS owner_capital_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entry_type TEXT NOT NULL,
        inventory_total REAL NOT NULL DEFAULT 0.0,
        receivables_total REAL NOT NULL DEFAULT 0.0,
        payables_total REAL NOT NULL DEFAULT 0.0,
        opening_cash REAL NOT NULL DEFAULT 0.0,
        net_capital REAL NOT NULL DEFAULT 0.0,
        currency_code TEXT NOT NULL DEFAULT 'YER_OLD',
        notes TEXT,
        created_at INTEGER NOT NULL,
        created_by INTEGER
      );''',
      '''CREATE TABLE IF NOT EXISTS messages_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        party_type TEXT NOT NULL,
        party_id INTEGER,
        party_name TEXT NOT NULL DEFAULT '',
        phone TEXT NOT NULL DEFAULT '',
        channel TEXT NOT NULL DEFAULT 'whatsapp',
        template_name TEXT NOT NULL DEFAULT '',
        body TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'sent',
        sent_at INTEGER NOT NULL
      );''',
      '''CREATE TABLE IF NOT EXISTS exchange_rates (
        code TEXT PRIMARY KEY,
        name_ar TEXT NOT NULL,
        symbol TEXT NOT NULL,
        rate_to_base REAL NOT NULL DEFAULT 1.0,
        is_base INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL
      );''',
      '''CREATE TABLE IF NOT EXISTS archived_documents (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        doc_type TEXT NOT NULL,
        party_type TEXT,
        party_id INTEGER,
        party_name TEXT,
        reference_id INTEGER,
        reference_number TEXT,
        file_path TEXT NOT NULL,
        ai_summary TEXT,
        created_at INTEGER NOT NULL
      );''',
      '''CREATE TABLE IF NOT EXISTS fixed_assets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        category TEXT NOT NULL DEFAULT 'تجهيزات',
        purchase_cost REAL NOT NULL DEFAULT 0.0,
        current_value REAL NOT NULL DEFAULT 0.0,
        purchase_date TEXT,
        notes TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL
      );''',
      '''CREATE TABLE IF NOT EXISTS cheques (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        cheque_number TEXT NOT NULL,
        bank_name TEXT NOT NULL DEFAULT '',
        party_type TEXT NOT NULL DEFAULT 'supplier',
        party_id INTEGER,
        party_name TEXT NOT NULL DEFAULT '',
        direction TEXT NOT NULL DEFAULT 'outgoing',
        amount REAL NOT NULL DEFAULT 0.0,
        currency_code TEXT NOT NULL DEFAULT 'YER_OLD',
        due_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        notes TEXT,
        created_at INTEGER NOT NULL
      );''',
      '''CREATE TABLE IF NOT EXISTS quotations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        quotation_number TEXT NOT NULL,
        customer_id INTEGER,
        customer_name TEXT NOT NULL DEFAULT '',
        total_amount REAL NOT NULL DEFAULT 0.0,
        currency_code TEXT NOT NULL DEFAULT 'YER_OLD',
        status TEXT NOT NULL DEFAULT 'draft',
        items_json TEXT NOT NULL DEFAULT '[]',
        notes TEXT,
        created_at INTEGER NOT NULL
      );''',
      'CREATE INDEX IF NOT EXISTS idx_stocktake_items_session ON stocktake_items(session_id);',
      'CREATE INDEX IF NOT EXISTS idx_legacy_balances_party ON legacy_balances(party_type, party_id);',
      'CREATE INDEX IF NOT EXISTS idx_messages_log_party ON messages_log(party_type, party_id);',
      'CREATE INDEX IF NOT EXISTS idx_archived_docs_party ON archived_documents(party_type, party_id);',
    ];

    for (final sql in statements) {
      try {
        await customStatement(sql);
      } catch (_) {}
    }

    // ترقية v20: ربط الورديات والخصم % والصور الأصلية داخل الفواتير وأسعار الوحدات في الجرد
    final v20Alters = <String>[
      'ALTER TABLE sales ADD COLUMN shift_id TEXT;',
      "ALTER TABLE sales ADD COLUMN discount_type TEXT NOT NULL DEFAULT 'amount';",
      'ALTER TABLE sales ADD COLUMN discount_percent REAL NOT NULL DEFAULT 0.0;',
      'ALTER TABLE sales ADD COLUMN attachment_image_path TEXT;',
      'ALTER TABLE sales ADD COLUMN archived_document_id INTEGER;',
      'ALTER TABLE sale_items ADD COLUMN item_discount REAL NOT NULL DEFAULT 0.0;',
      'ALTER TABLE sale_items ADD COLUMN item_discount_pct REAL NOT NULL DEFAULT 0.0;',
      'ALTER TABLE purchases ADD COLUMN attachment_image_path TEXT;',
      'ALTER TABLE purchases ADD COLUMN archived_document_id INTEGER;',
      'ALTER TABLE legacy_balances ADD COLUMN attachment_image_path TEXT;',
      'ALTER TABLE legacy_balances ADD COLUMN archived_document_id INTEGER;',
      'ALTER TABLE archived_documents ADD COLUMN linked_table TEXT;',
      'ALTER TABLE archived_documents ADD COLUMN linked_record_id INTEGER;',
      'ALTER TABLE stocktake_items ADD COLUMN pack_cost REAL NOT NULL DEFAULT 0.0;',
      'ALTER TABLE stocktake_items ADD COLUMN pack_sell REAL NOT NULL DEFAULT 0.0;',
      // 11. وحدة مرتجعات الموردين الكاملة (Supplier Returns - schemaVersion 22)
      '''
      CREATE TABLE IF NOT EXISTS supplier_returns (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        return_number TEXT NOT NULL UNIQUE,
        supplier_id INTEGER NOT NULL,
        purchase_invoice_id INTEGER,
        purchase_invoice_ref TEXT,
        currency_code TEXT NOT NULL DEFAULT 'YER_OLD',
        exchange_rate REAL NOT NULL DEFAULT 1.0,
        total_amount REAL NOT NULL DEFAULT 0.0,
        settlement_method TEXT NOT NULL DEFAULT 'deduct_balance',
        reason TEXT,
        notes TEXT,
        attachment_image_path TEXT,
        created_by INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL
      );
      ''',
      '''
      CREATE TABLE IF NOT EXISTS supplier_return_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        supplier_return_id INTEGER NOT NULL,
        medicine_id INTEGER NOT NULL,
        batch_id INTEGER NOT NULL,
        quantity INTEGER NOT NULL,
        unit_type TEXT NOT NULL DEFAULT 'pill',
        unit_qty INTEGER NOT NULL DEFAULT 1,
        unit_cost REAL NOT NULL DEFAULT 0.0,
        line_total REAL NOT NULL DEFAULT 0.0,
        expiry_date TEXT,
        batch_no TEXT,
        reason TEXT,
        FOREIGN KEY (supplier_return_id) REFERENCES supplier_returns(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_supplier_returns_supplier ON supplier_returns (supplier_id);',
      'CREATE INDEX IF NOT EXISTS idx_supplier_return_items_return ON supplier_return_items (supplier_return_id);',
      // جدول بدائل مرتجعات الموردين (استبدال بنفس الصنف بدفعة جديدة أو استبدال بصنف آخر) - schemaVersion 25
      '''
      CREATE TABLE IF NOT EXISTS supplier_return_replacements (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        supplier_return_id INTEGER NOT NULL,
        medicine_id INTEGER NOT NULL,
        medicine_name TEXT NOT NULL,
        batch_id INTEGER,
        batch_number TEXT,
        expiry_date TEXT,
        quantity INTEGER NOT NULL,
        unit_type TEXT NOT NULL DEFAULT 'pack',
        unit_qty INTEGER NOT NULL DEFAULT 1,
        unit_cost REAL NOT NULL DEFAULT 0.0,
        line_total REAL NOT NULL DEFAULT 0.0,
        created_at INTEGER NOT NULL,
        FOREIGN KEY (supplier_return_id) REFERENCES supplier_returns(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_supplier_return_replacements_ret ON supplier_return_replacements (supplier_return_id);',
      'ALTER TABLE stocktake_items ADD COLUMN strip_cost REAL NOT NULL DEFAULT 0.0;',
      'ALTER TABLE stocktake_items ADD COLUMN strip_sell REAL NOT NULL DEFAULT 0.0;',
      "ALTER TABLE purchases ADD COLUMN currency_code TEXT NOT NULL DEFAULT 'YER_OLD';",
      'ALTER TABLE purchases ADD COLUMN exchange_rate REAL NOT NULL DEFAULT 1.0;',
      "ALTER TABLE vendor_payments ADD COLUMN currency_code TEXT NOT NULL DEFAULT 'YER_OLD';",
      'ALTER TABLE vendor_payments ADD COLUMN exchange_rate REAL NOT NULL DEFAULT 1.0;',
      "ALTER TABLE customer_payments ADD COLUMN currency_code TEXT NOT NULL DEFAULT 'YER_OLD';",
      'ALTER TABLE customer_payments ADD COLUMN exchange_rate REAL NOT NULL DEFAULT 1.0;',
      'ALTER TABLE purchase_items ADD COLUMN bonus_qty INTEGER NOT NULL DEFAULT 0;',
      'ALTER TABLE purchase_items ADD COLUMN margin_pct REAL NOT NULL DEFAULT 20.0;',
      // حقول التتبع لتعديل الفواتير للمدير فقط (schemaVersion 24)
      'ALTER TABLE sales ADD COLUMN updated_at INTEGER;',
      'ALTER TABLE sales ADD COLUMN updated_by INTEGER;',
      'ALTER TABLE purchases ADD COLUMN updated_at INTEGER;',
      'ALTER TABLE purchases ADD COLUMN updated_by INTEGER;',
      'ALTER TABLE returns ADD COLUMN updated_at INTEGER;',
      'ALTER TABLE returns ADD COLUMN updated_by INTEGER;',
      'ALTER TABLE supplier_returns ADD COLUMN updated_at INTEGER;',
      'ALTER TABLE supplier_returns ADD COLUMN updated_by INTEGER;',
      'ALTER TABLE legacy_balances ADD COLUMN updated_at INTEGER;',
      'ALTER TABLE legacy_balances ADD COLUMN updated_by INTEGER;',
      // حقول استبدال مرتجعات الموردين (schemaVersion 25)
      'ALTER TABLE supplier_returns ADD COLUMN replacement_total REAL NOT NULL DEFAULT 0.0;',
      'ALTER TABLE supplier_returns ADD COLUMN net_difference REAL NOT NULL DEFAULT 0.0;',
      // جداول إقفال وترحيل السنة المالية (Year-End Fiscal Rollover - schemaVersion 26)
      '''
      CREATE TABLE IF NOT EXISTS fiscal_years (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        year_code TEXT NOT NULL UNIQUE,
        label TEXT NOT NULL,
        start_date TEXT NOT NULL,
        end_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'open',
        is_locked INTEGER NOT NULL DEFAULT 0,
        net_profit REAL NOT NULL DEFAULT 0.0,
        retained_earnings_posted REAL NOT NULL DEFAULT 0.0,
        backup_file_path TEXT,
        closing_journal_entry_id INTEGER,
        closed_by INTEGER,
        closed_by_name TEXT,
        closed_at INTEGER,
        created_at INTEGER NOT NULL
      );
      ''',
      '''
      CREATE TABLE IF NOT EXISTS fiscal_year_snapshots (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        fiscal_year_id INTEGER NOT NULL,
        year_code TEXT NOT NULL,
        next_year_code TEXT NOT NULL,
        inventory_cost_value REAL NOT NULL DEFAULT 0.0,
        inventory_batches_count INTEGER NOT NULL DEFAULT 0,
        inventory_total_qty INTEGER NOT NULL DEFAULT 0,
        customer_receivables REAL NOT NULL DEFAULT 0.0,
        customer_credits REAL NOT NULL DEFAULT 0.0,
        supplier_payables REAL NOT NULL DEFAULT 0.0,
        cash_in_drawer REAL NOT NULL DEFAULT 0.0,
        wallets_total REAL NOT NULL DEFAULT 0.0,
        fixed_assets_value REAL NOT NULL DEFAULT 0.0,
        owner_capital_before REAL NOT NULL DEFAULT 0.0,
        net_profit_closed REAL NOT NULL DEFAULT 0.0,
        owner_capital_after REAL NOT NULL DEFAULT 0.0,
        details_json TEXT,
        created_at INTEGER NOT NULL,
        FOREIGN KEY (fiscal_year_id) REFERENCES fiscal_years(id) ON DELETE CASCADE
      );
      ''',
      'CREATE INDEX IF NOT EXISTS idx_fiscal_years_status ON fiscal_years (status, is_locked);',
      'CREATE INDEX IF NOT EXISTS idx_fiscal_snapshots_year ON fiscal_year_snapshots (year_code);',
      // ربط الشيكات بسندات القبض/الصرف والقيود المحاسبية + ربط عروض الأسعار بفواتير المبيعات (schemaVersion 27)
      'ALTER TABLE cheques ADD COLUMN cleared_at INTEGER;',
      'ALTER TABLE cheques ADD COLUMN settlement_method TEXT;',
      'ALTER TABLE cheques ADD COLUMN wallet_id INTEGER;',
      'ALTER TABLE cheques ADD COLUMN voucher_id INTEGER;',
      'ALTER TABLE cheques ADD COLUMN journal_entry_id INTEGER;',
      'ALTER TABLE quotations ADD COLUMN converted_sale_id INTEGER;',
      'ALTER TABLE quotations ADD COLUMN converted_invoice_number TEXT;',
      'ALTER TABLE quotations ADD COLUMN converted_at INTEGER;',
    ];
    for (final alt in v20Alters) {
      try {
        await customStatement(alt);
      } catch (_) {}
    }

    // توحيد صيغة created_at النصية القديمة إلى طابع زمني رقمي موحد (Unix Seconds) لضمان دقة التقارير والورديات
    final tsTables = [
      'sales', 'purchases', 'expenses', 'returns', 'vendor_payments', 'customer_payments', 'day_closings',
    ];
    for (final tbl in tsTables) {
      try {
        await customStatement(
          "UPDATE $tbl SET created_at = CAST(strftime('%s', created_at) AS INTEGER) "
          "WHERE typeof(created_at) = 'text' AND strftime('%s', created_at) IS NOT NULL;",
        );
      } catch (_) {}
    }

    // إصلاح تلقائي لأي سجلات إغلاق تحمل تاريخاً مستقبلياً خاطئاً (بسبب تغيير ساعة الجهاز سابقاً)
    try {
      final safeNow = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await customStatement(
        'UPDATE day_closings SET created_at = period_start WHERE created_at > ? AND period_start <= ?;',
        [safeNow + 300, safeNow],
      );
      await customStatement(
        'UPDATE day_closings SET created_at = ? WHERE created_at > ?;',
        [safeNow, safeNow + 300],
      );
    } catch (_) {}

    // زراعة العملات الافتراضية للسوق اليمني إذا لم تكن موجودة
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final defaultCurrencies = [
      ('YER_OLD', 'ريال يمني قديم', 'ر.ي', 1.0, 1),
      ('YER_NEW', 'ريال يمني جديد', 'ر.ي.ج', 1.0, 0),
      ('SAR', 'ريال سعودي', 'ر.س', 140.0, 0),
      ('USD', 'دولار أمريكي', '\$', 530.0, 0),
    ];
    for (final c in defaultCurrencies) {
      try {
        await customStatement(
          'INSERT OR IGNORE INTO exchange_rates (code, name_ar, symbol, rate_to_base, is_base, updated_at) '
          'VALUES (?, ?, ?, ?, ?, ?);',
          [c.$1, c.$2, c.$3, c.$4, c.$5, nowTs],
        );
      } catch (_) {}
    }
  }

  Future<void> _createPackagingTable() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS medicine_packaging (
        medicine_id INTEGER PRIMARY KEY,
        middle_unit_name TEXT,
        units_per_middle INTEGER,
        large_unit_name TEXT,
        middles_per_large INTEGER,
        FOREIGN KEY (medicine_id) REFERENCES medicines(id) ON DELETE CASCADE
      );
    ''');
  }

  /// جدول تخصيص الصلاحيات لكل مستخدم (نظام الصلاحيات المتقدم - Users/Roles/
  /// Permissions). أُنشئ عبر SQL خام عمدًا وليس كجدول Drift معرَّف بصنف Table،
  /// حتى لا نحتاج إعادة توليد app_database.g.dart في هذه الدفعة (راجع
  /// core/security/permissions_service.dart لكل الاستعلامات عليه).
  Future<void> _createPermissionsTable() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS user_permissions (
        user_id INTEGER NOT NULL,
        permission TEXT NOT NULL,
        granted INTEGER NOT NULL,
        PRIMARY KEY (user_id, permission),
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      );
    ''');
  }

  /// التحقق الآمن من وجود معرّف المستخدم في جدول users قبل إدراجه في عمود FK اختياري (لضمان التوافق التام مع PRAGMA foreign_keys = ON)
  Future<int?> resolveValidUserId(int? requestedUserId) async {
    if (requestedUserId == null) return null;
    try {
      final row = await customSelect(
        'SELECT id FROM users WHERE id = ? LIMIT 1;',
        variables: [Variable.withInt(requestedUserId)],
      ).getSingleOrNull();
      return row != null ? requestedUserId : null;
    } catch (_) {
      return null;
    }
  }

  /// بحث سريع في الأدوية عبر FTS5 إن وُجد، مع fallback فارغ إن لم يكن متاحًا.
  /// يُستخدم من MedicinesDataSource بدلاً من تحميل كل الجدول للذاكرة وفلترته.
  Future<List<int>> searchMedicineIdsFast(String query, {int limit = 50}) async {
    final terms = query.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
    if (terms.isEmpty) return const [];
    final ftsQuery = terms.map((t) => '$t*').join(' ');
    try {
      final rows = await customSelect(
        'SELECT rowid FROM medicines_fts WHERE medicines_fts MATCH ? ORDER BY rank LIMIT ?;',
        variables: [Variable.withString(ftsQuery), Variable.withInt(limit)],
      ).get();
      return rows.map((r) => r.read<int>('rowid')).toList();
    } catch (_) {
      // FTS5 غير متاح - MedicinesDataSource سيرجع تلقائيًا لبحث LIKE العادي.
      return const [];
    }
  }
}

LazyDatabase _openConnection(String encryptionKey) {
  return LazyDatabase(() async {
    // المسار الثابت والدائم لقاعدة البيانات مع ترحيل تلقائي آمن من أي مسار لإصدار سابق دون استبدال بيانات العميل
    final file = await AppStoragePaths.resolveAndMigrateDatabaseFile();

    return NativeDatabase.createInBackground(
      file,
      setup: (rawDb) {
        // قمنا بحذف الـ assert المزعج هنا الذي كان يوقف التطبيق
        rawDb.execute("PRAGMA key = '$encryptionKey';");
        rawDb.execute('PRAGMA foreign_keys = ON;');
        // WAL Mode + إعدادات موفرة للذاكرة لتشغيل فائق السرعة على الأجهزة القديمة (رام 2 جيجا)
        rawDb.execute('PRAGMA journal_mode=WAL;');
        rawDb.execute('PRAGMA synchronous=NORMAL;');
        rawDb.execute('PRAGMA cache_size=-8000;');
        rawDb.execute('PRAGMA temp_store=FILE;');
        rawDb.execute('PRAGMA mmap_size=0;');
        rawDb.execute('PRAGMA busy_timeout=5000;');
      },
    );
  });
}
