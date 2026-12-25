import 'dart:convert';
import 'package:drift/drift.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/security/role_guard.dart';
import '../../../accounting/domain/repositories/general_ledger_repository.dart';
import '../../../accounting/domain/entities/accounting_entities.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/cloud_sync_service.dart';

class StockRowData {
  final int medicineId;
  final String medicineName;
  final String? nameEn;
  final String? nameScientific;
  final int? categoryId;
  final String? categoryName;
  final int? companyId;
  final String? companyName;
  final int? supplierId;
  final String? supplierName;
  final String unit;
  final int reorderLevel;
  final int totalQuantity;
  final String barcode;
  final double sellingPrice;
  final double purchasePrice;
  final int? batchId;
  final String? batchNumber;
  final DateTime? expiryDate;
  final double? batchPurchasePrice;
  final int? qtyPerPack;
  final int? qtyPerStrip;
  final int? qtyPerCarton;
  final double? packSellingPrice;
  final double? packPurchasePrice;
  final double? stripSellingPrice;
  final double? stripPurchasePrice;
  final double? cartonSellingPrice;
  final double? cartonPurchasePrice;
  final int medicineType;

  const StockRowData({
    required this.medicineId,
    required this.medicineName,
    this.nameEn,
    this.nameScientific,
    this.categoryId,
    this.categoryName,
    this.companyId,
    this.companyName,
    this.supplierId,
    this.supplierName,
    this.unit = 'باكت',
    required this.reorderLevel,
    required this.totalQuantity,
    this.barcode = '',
    this.sellingPrice = 0.0,
    this.purchasePrice = 0.0,
    this.batchId,
    this.batchNumber,
    this.expiryDate,
    this.batchPurchasePrice,
    this.qtyPerPack,
    this.qtyPerStrip,
    this.qtyPerCarton,
    this.packSellingPrice,
    this.packPurchasePrice,
    this.stripSellingPrice,
    this.stripPurchasePrice,
    this.cartonSellingPrice,
    this.cartonPurchasePrice,
    this.medicineType = 1,
  });
}

abstract class InventoryDataSource {
  Future<List<StockRowData>> getStockOverview();
  Future<int> getAvailableQuantity(int medicineId);
  Future<List<BatchRow>> getBatchesForMedicine(int medicineId);

  Future<void> receiveStock({
    required int medicineId,
    String? batchNumber,
    DateTime? expiryDate,
    required int quantity,
    required double purchasePrice,
    String fundingSource = 'owner_capital',
    double? paidAmount,
  });

  Future<void> writeOffStock({
    required int medicineId,
    int? batchId,
    required int quantity,
    required String reason,
    String? notes,
    int? recordedBy,
  });

  Future<void> reconcileStock({
    required int medicineId,
    required double actualQuantity,
    required double systemQuantity,
    String? note,
    int? userId,
  });

  Future<void> updateBatchDetails({
    required int batchId,
    required int medicineId,
    int? newQuantity,
    DateTime? expiryDate,
    String? batchNumber,
    double? purchasePrice,
    int? userId,
  });

  Future<void> deleteStockRecords(
    int medicineId, {
    int? actingUserId,
    AppRole? actingRole,
    String? reason,
  });
  Future<void> deleteSingleBatch(
    int batchId, {
    int? actingUserId,
    AppRole? actingRole,
    String? reason,
  });
}

class InventoryDataSourceImpl implements InventoryDataSource {
  final AppDatabase _db;
  final GeneralLedgerRepository _glRepo;
  InventoryDataSourceImpl(this._db, this._glRepo);

  @override
  Future<List<StockRowData>> getStockOverview() async {
    // استعلام SQL مباشر شامل لبيانات الأدوية والمخزون والشركات والموردين
    final rows = await _db.customSelect(
      'SELECT '
      'm.id AS medicine_id, '
      'm.name_ar AS name_ar, '
      'm.name_en AS name_en, '
      'm.name_scientific AS name_scientific, '
      'm.category_id AS category_id, '
      'cat.name AS category_name, '
      'm.company_id AS company_id, '
      'c.name AS company_name, '
      'm.supplier_id AS supplier_id, '
      's.name AS supplier_name, '
      'm.unit AS unit, '
      'm.reorder_level AS reorder_level, '
      'm.barcode AS barcode, '
      'm.selling_price AS selling_price, '
      'm.purchase_price AS purchase_price, '
      'm.qty_per_pack AS qty_per_pack, '
      'm.pack_selling_price AS pack_selling_price, '
      'm.pack_purchase_price AS pack_purchase_price, '
      'm.qty_per_strip AS qty_per_strip, '
      'm.strip_selling_price AS strip_selling_price, '
      'm.strip_purchase_price AS strip_purchase_price, '
      'm.qty_per_carton AS qty_per_carton, '
      'm.carton_selling_price AS carton_selling_price, '
      'm.carton_purchase_price AS carton_purchase_price, '
      'm.medicine_type AS medicine_type, '
      'b.id AS batch_id, '
      'b.batch_number AS batch_number, '
      'b.expiry_date AS expiry_date, '
      'b.purchase_price AS batch_purchase_price, '
      'b.quantity AS total_quantity '
      'FROM medicines m '
      'INNER JOIN batches b ON b.medicine_id = m.id '
      'LEFT JOIN companies c ON m.company_id = c.id '
      'LEFT JOIN suppliers s ON m.supplier_id = s.id '
      'LEFT JOIN categories cat ON m.category_id = cat.id '
      'WHERE m.is_active = 1 AND b.quantity > 0 '
      'ORDER BY m.name_ar ASC, b.expiry_date ASC',
      readsFrom: {_db.medicines, _db.batches, _db.companies, _db.suppliers, _db.categories},
    ).get();

    return rows
        .map((row) => StockRowData(
              medicineId: row.read<int>('medicine_id'),
              medicineName: row.read<String>('name_ar'),
              nameEn: row.read<String?>('name_en'),
              nameScientific: row.read<String?>('name_scientific'),
              categoryId: row.read<int?>('category_id'),
              categoryName: row.read<String?>('category_name'),
              companyId: row.read<int?>('company_id'),
              companyName: row.read<String?>('company_name'),
              supplierId: row.read<int?>('supplier_id'),
              supplierName: row.read<String?>('supplier_name'),
              unit: row.read<String?>('unit') ?? 'باكت',
              reorderLevel: row.read<int>('reorder_level'),
              totalQuantity: row.read<int>('total_quantity'),
              barcode: row.read<String?>('barcode') ?? '',
              sellingPrice: row.read<double>('selling_price'),
              purchasePrice: row.read<double>('purchase_price'),
              batchId: row.read<int?>('batch_id'),
              batchNumber: row.read<String?>('batch_number'),
              expiryDate: row.read<DateTime?>('expiry_date'),
              batchPurchasePrice: row.read<double?>('batch_purchase_price'),
              qtyPerPack: row.read<int?>('qty_per_pack'),
              packSellingPrice: row.read<double?>('pack_selling_price'),
              packPurchasePrice: row.read<double?>('pack_purchase_price'),
              qtyPerStrip: row.read<int?>('qty_per_strip'),
              stripSellingPrice: row.read<double?>('strip_selling_price'),
              stripPurchasePrice: row.read<double?>('strip_purchase_price'),
              qtyPerCarton: row.read<int?>('qty_per_carton'),
              cartonSellingPrice: row.read<double?>('carton_selling_price'),
              cartonPurchasePrice: row.read<double?>('carton_purchase_price'),
              medicineType: row.read<int?>('medicine_type') ?? 1,
            ))
        .toList();
  }

  @override
  Future<int> getAvailableQuantity(int medicineId) async {
    final query = _db.select(_db.batches)
      ..where((t) => t.medicineId.equals(medicineId));
    final batches = await query.get();
    return batches.fold<int>(0, (sum, batch) => sum + batch.quantity);
  }

  @override
  Future<List<BatchRow>> getBatchesForMedicine(int medicineId) async {
    final query = _db.select(_db.batches)
      ..where((t) => t.medicineId.equals(medicineId) & t.quantity.isBiggerThanValue(0))
      ..orderBy([(t) => OrderingTerm(expression: t.expiryDate, mode: OrderingMode.asc)]);
    return query.get();
  }

  @override
  Future<void> receiveStock({
    required int medicineId,
    String? batchNumber,
    DateTime? expiryDate,
    required int quantity,
    required double purchasePrice,
    String fundingSource = 'owner_capital',
    double? paidAmount,
  }) async {
    final totalAmount = purchasePrice * quantity;
    final bool isCashDrawer = fundingSource == 'cash_drawer';
    final bool isSupplierCredit = fundingSource == 'supplier_credit';
    final double effectivePaid = isSupplierCredit
        ? 0.0
        : (isCashDrawer
            ? (paidAmount ?? totalAmount).clamp(0.0, totalAmount)
            : totalAmount);
    final String effectiveMethod = isSupplierCredit
        ? 'آجل'
        : (isCashDrawer
            ? (effectivePaid > 0 ? 'نقدي' : 'آجل')
            : 'رصيد مخزني (تمويل المالك)');
    final String invoiceRef = isCashDrawer
        ? (batchNumber != null && batchNumber.isNotEmpty
            ? 'شراء مباشر دفعة $batchNumber'
            : 'شراء مباشر للمخزون')
        : (isSupplierCredit
            ? (batchNumber != null && batchNumber.isNotEmpty
                ? 'شراء آجل دفعة $batchNumber'
                : 'شراء آجل للمخزون')
            : (batchNumber != null && batchNumber.isNotEmpty
                ? 'توريد دفعة $batchNumber'
                : 'توريد مخزون'));

    int createdPurchaseId = medicineId;

    await _db.transaction(() async {
      // 1. إضافة الدفعة في المخزون
      final batchId = await _db.into(_db.batches).insert(
            BatchesCompanion.insert(
              medicineId: medicineId,
              batchNumber: Value(batchNumber),
              expiryDate: Value(expiryDate),
              quantity: quantity,
              purchasePrice: purchasePrice,
            ),
          );

      // 2. جلب بيانات الدواء والمورد لربط الفاتورة
      final med = await (_db.select(_db.medicines)..where((m) => m.id.equals(medicineId))).getSingleOrNull();
      int effectiveSupplierId = med?.supplierId ?? 1;

      final supplierExists = await (_db.select(_db.suppliers)..where((s) => s.id.equals(effectiveSupplierId))).getSingleOrNull();
      if (supplierExists == null) {
        final anySupplier = await (_db.select(_db.suppliers)..limit(1)).getSingleOrNull();
        if (anySupplier != null) {
          effectiveSupplierId = anySupplier.id;
        } else {
          effectiveSupplierId = await _db.into(_db.suppliers).insert(
            SuppliersCompanion.insert(name: 'مورد عام', contactInfo: const Value('')),
          );
        }
      }

      // 3. توليد رقم فاتورة الشراء
      final now = DateTime.now();
      final startOfDay = DateTime(now.year, now.month, now.day);
      final todayCount = await (_db.select(_db.purchases)
            ..where((p) => p.createdAt.isBiggerOrEqualValue(startOfDay)))
          .get()
          .then((rows) => rows.length);
      final datePart = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final seq = (todayCount + 1).toString().padLeft(4, '0');
      final purchaseNumber = 'PUR-$datePart-$seq';

      // 4. إنشاء فاتورة المشتريات
      final purchaseId = await _db.into(_db.purchases).insert(
        PurchasesCompanion.insert(
          purchaseNumber: purchaseNumber,
          supplierInvoiceRef: Value(invoiceRef),
          supplierId: effectiveSupplierId,
          subTotal: Value(totalAmount),
          taxAmount: const Value(0.0),
          totalAmount: totalAmount,
          paidAmount: Value(effectivePaid),
          paymentMethod: Value(effectiveMethod),
        ),
      );
      createdPurchaseId = purchaseId;

      // 5. إنشاء عناصر فاتورة المشتريات
      await _db.into(_db.purchaseItems).insert(
        PurchaseItemsCompanion.insert(
          purchaseId: purchaseId,
          medicineId: medicineId,
          batchId: batchId,
          quantity: quantity,
          unitCost: purchasePrice,
          subtotal: totalAmount,
          taxRate: const Value(0.0),
          taxAmount: const Value(0.0),
          total: Value(totalAmount),
        ),
      );
    });

    // 6. تسجيل القيد المحاسبي المزدوج وفق نظام أونكس (1102 المخزون مقابل 3101 رأس المال أو 1101 الصندوق / 2101 الموردين)
    if (totalAmount > 0) {
      try {
        await _glRepo.seedDefaultAccountsIfEmpty();
        final inventoryAccId = await _glRepo.getAccountIdByCode('1102');
        final cashAccId = await _glRepo.getAccountIdByCode('1101');
        final payableAccId = await _glRepo.getAccountIdByCode('2101');
        int? ownerEquityAccId = await _glRepo.getAccountIdByCode('3101');
        if (ownerEquityAccId == null && !isCashDrawer && !isSupplierCredit) {
          int? eqHeader = await _glRepo.getAccountIdByCode('3');
          eqHeader ??= await _glRepo.addAccount(
            code: '3',
            name: 'حقوق الملكية',
            type: 'Equity',
            isHeader: true,
          );
          ownerEquityAccId = await _glRepo.addAccount(
            code: '3101',
            name: 'جاري المالك / تمويل المدير',
            type: 'Equity',
            parentId: eqHeader,
          );
        }

        if (inventoryAccId != null) {
          final lines = <JournalEntryLineEntity>[
            JournalEntryLineEntity(
              id: 0,
              journalEntryId: 0,
              accountId: inventoryAccId,
              accountName: '',
              debit: totalAmount,
              credit: 0,
              description: 'إثبات مخزون وارد للصنف #$medicineId',
            ),
          ];

          if (isSupplierCredit && payableAccId != null) {
            lines.add(JournalEntryLineEntity(
              id: 0,
              journalEntryId: 0,
              accountId: payableAccId,
              accountName: '',
              debit: 0,
              credit: totalAmount,
              description: 'استحقاق مورد آجل لتوريد صنف #$medicineId',
            ));
          } else if (isCashDrawer) {
            final debtPart = (totalAmount - effectivePaid).clamp(0.0, totalAmount);
            if (effectivePaid > 0 && cashAccId != null) {
              lines.add(JournalEntryLineEntity(
                id: 0,
                journalEntryId: 0,
                accountId: cashAccId,
                accountName: '',
                debit: 0,
                credit: effectivePaid,
                description: 'مسدد نقداً من الدرج لتوريد صنف #$medicineId',
              ));
            }
            if (debtPart > 0.001 && payableAccId != null) {
              lines.add(JournalEntryLineEntity(
                id: 0,
                journalEntryId: 0,
                accountId: payableAccId,
                accountName: '',
                debit: 0,
                credit: debtPart,
                description: 'متبقي آجل للمورد لتوريد صنف #$medicineId',
              ));
            }
          } else if (ownerEquityAccId != null) {
            lines.add(JournalEntryLineEntity(
              id: 0,
              journalEntryId: 0,
              accountId: ownerEquityAccId,
              accountName: '',
              debit: 0,
              credit: totalAmount,
              description: 'تمويل المالك / رصيد مخزني لصنف #$medicineId',
            ));
          }

          if (lines.length >= 2) {
            await _glRepo.postJournalEntry(
              referenceNumber: 'JE-REC-$medicineId-${DateTime.now().millisecondsSinceEpoch}',
              date: DateTime.now(),
              description: 'توريد مخزون صنف #$medicineId ($effectiveMethod)',
              source: 'Purchases',
              sourceId: createdPurchaseId,
              createdBy: 1,
              lines: lines,
            );
          }
        }
      } catch (_) {}
    }
    CloudSyncService.scheduleSync(reason: 'inventory_receive_$medicineId');
    AppRefreshBus.notify('inventory_receive_$medicineId');
  }

  @override
  Future<void> writeOffStock({
    required int medicineId,
    int? batchId,
    required int quantity,
    required String reason,
    String? notes,
    int? recordedBy,
  }) async {
    if (quantity <= 0) {
      throw Exception('الكمية يجب أن تكون أكبر من صفر');
    }

    await _db.transaction(() async {
      var remainingToDeduct = quantity;
      double totalLostCost = 0;

      if (batchId != null) {
        final targetBatch = await (_db.select(_db.batches)
              ..where((b) => b.id.equals(batchId) & b.medicineId.equals(medicineId)))
            .getSingleOrNull();
        if (targetBatch == null || targetBatch.quantity < quantity) {
          throw Exception(
              'الكمية المتوفرة في هذه الدفعة (${targetBatch?.quantity ?? 0}) أقل من المطلوب إتلافه ($quantity).');
        }
        await (_db.update(_db.batches)..where((b) => b.id.equals(targetBatch.id)))
            .write(BatchesCompanion(
          quantity: Value(targetBatch.quantity - quantity),
        ));
        totalLostCost = quantity * targetBatch.purchasePrice;
        remainingToDeduct = 0;
      } else {
        final availableBatches = await (_db.select(_db.batches)
              ..where((b) => b.medicineId.equals(medicineId) & b.quantity.isBiggerThanValue(0)))
            .get();

        // FEFO: الأقرب انتهاءً أولًا
        availableBatches.sort((a, b) {
          if (a.expiryDate == null && b.expiryDate == null) return 0;
          if (a.expiryDate == null) return 1;
          if (b.expiryDate == null) return -1;
          return a.expiryDate!.compareTo(b.expiryDate!);
        });

        for (final batch in availableBatches) {
          if (remainingToDeduct <= 0) break;
          final takeFromBatch = remainingToDeduct < batch.quantity ? remainingToDeduct : batch.quantity;

          await (_db.update(_db.batches)..where((b) => b.id.equals(batch.id)))
              .write(BatchesCompanion(
            quantity: Value(batch.quantity - takeFromBatch),
          ));

          totalLostCost += (takeFromBatch * batch.purchasePrice);
          remainingToDeduct -= takeFromBatch;
        }
      }

      if (remainingToDeduct > 0) {
        throw Exception('الكمية المتوفرة لا تكفي للإتلاف.');
      }

      final safeRecordedBy = await _db.resolveValidUserId(recordedBy);
      // تسجيل حركة الإتلاف
      final writeOffId = await _db.into(_db.inventoryWriteOffs).insert(
            InventoryWriteOffsCompanion.insert(
              medicineId: medicineId,
              quantity: quantity.toDouble(), // Assuming schema expects RealColumn
              reason: reason,
              notes: Value(notes),
              recordedBy: Value(safeRecordedBy),
            ),
          );

      // تسجيل القيد المحاسبي للإتلاف (تخفيض المخزون وإثبات الخسارة)
      if (totalLostCost > 0) {
        try {
          var expAccId = await _glRepo.getAccountIdByCode('5102'); // General Expense (or specific write-off)
          if (expAccId == null) {
            try {
              expAccId = await _glRepo.addAccount(
                code: '5102',
                name: 'مصروفات عامة وتوالف',
                type: 'Expense',
                isHeader: false,
              );
            } catch (_) {}
          }
          final invAccId = await _glRepo.getAccountIdByCode('1102'); // Inventory
          final noteSuffix = (notes != null && notes.trim().isNotEmpty) ? ' - ${notes.trim()}' : '';
          
          if (expAccId != null && invAccId != null) {
             await _glRepo.postJournalEntry(
                referenceNumber: 'WO-$writeOffId',
                date: DateTime.now(),
                description: 'إتلاف مخزون (السبب: $reason)$noteSuffix',
                source: 'InventoryWriteOff',
                sourceId: writeOffId,
                createdBy: recordedBy ?? 1,
                lines: [
                  JournalEntryLineEntity(
                    id: 0, journalEntryId: 0, accountId: expAccId, accountName: '',
                    debit: totalLostCost, credit: 0, description: 'مصروف إتلاف/خسارة بضاعة',
                  ),
                  JournalEntryLineEntity(
                    id: 0, journalEntryId: 0, accountId: invAccId, accountName: '',
                    debit: 0, credit: totalLostCost, description: 'تخفيض المخزون',
                  ),
                ],
             );
          }
        } catch(e) {
          // ignore
        }
      }
    });
    CloudSyncService.scheduleSync(reason: 'inventory_writeoff_$medicineId');
    AppRefreshBus.notify('inventory_writeoff_$medicineId');
  }

  @override
  Future<void> reconcileStock({
    required int medicineId,
    required double actualQuantity,
    required double systemQuantity,
    String? note,
    int? userId,
  }) async {
    final difference = actualQuantity - systemQuantity;
    if (difference == 0) return;

    int? recId;
    double surplusTotalCost = 0.0;

    await _db.transaction(() async {
      final safeUserId = await _db.resolveValidUserId(userId);
      // 1. تسجيل عملية الجرد الفعلي
      recId = await _db.into(_db.inventoryReconciliations).insert(
            InventoryReconciliationsCompanion.insert(
              medicineId: medicineId,
              actualQuantity: actualQuantity,
              systemQuantity: systemQuantity,
              difference: difference,
              note: Value(note),
              userId: Value(safeUserId),
            ),
          );

      // 2. تسوية الدفعات بدقة محاسبية
      if (difference > 0) {
        final med = await (_db.select(_db.medicines)
              ..where((m) => m.id.equals(medicineId)))
            .getSingleOrNull();
        final unitCost = med?.purchasePrice ?? 0.0;
        final surplusQty = difference.round();
        surplusTotalCost = surplusQty * unitCost;

        await receiveStock(
          medicineId: medicineId,
          batchNumber: 'REC-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}',
          quantity: surplusQty,
          purchasePrice: unitCost,
        );
      } else {
        await writeOffStock(
          medicineId: medicineId,
          quantity: difference.abs().round(),
          reason: 'عجز تسوية جردية',
          notes: note,
          recordedBy: userId,
        );
      }
    });

    // 3. ترحيل قيد أونكس المحاسبي للفائض الجردي (العجز يرحّل تلقائياً داخل writeOffStock)
    if (difference > 0 && surplusTotalCost > 0) {
      try {
        await _glRepo.seedDefaultAccountsIfEmpty();
        final invAccId = await _glRepo.getAccountIdByCode('1102');
        var revAccId = await _glRepo.getAccountIdByCode('4103');
        if (revAccId == null) {
          final revHeader = await _glRepo.getAccountIdByCode('4');
          revAccId = await _glRepo.addAccount(
            code: '4103',
            name: 'إيرادات فائض التسويات الجردية',
            type: 'Revenue',
            parentId: revHeader,
          );
        }
        if (invAccId != null) {
          await _glRepo.postJournalEntry(
            referenceNumber: 'REC-${recId ?? DateTime.now().millisecondsSinceEpoch}',
            date: DateTime.now(),
            description: 'فائض تسوية جردية للصنف #$medicineId${note != null && note.isNotEmpty ? " ($note)" : ""}',
            source: 'InventoryReconciliation',
            sourceId: recId,
            createdBy: userId ?? 1,
            lines: [
              JournalEntryLineEntity(
                id: 0,
                journalEntryId: 0,
                accountId: invAccId,
                accountName: 'المخزون',
                debit: surplusTotalCost,
                credit: 0,
                description: 'زيادة مخزون بفائض جردي',
              ),
              JournalEntryLineEntity(
                id: 0,
                journalEntryId: 0,
                accountId: revAccId,
                accountName: 'إيرادات فائض التسويات الجردية',
                debit: 0,
                credit: surplusTotalCost,
                description: 'إثبات فائض تسوية جردية',
              ),
            ],
          );
        }
      } catch (_) {}
    }

    CloudSyncService.scheduleSync(reason: 'inventory_reconcile_$medicineId');
    AppRefreshBus.notify('inventory_reconcile_$medicineId');
  }

  @override
  Future<void> updateBatchDetails({
    required int batchId,
    required int medicineId,
    int? newQuantity,
    DateTime? expiryDate,
    String? batchNumber,
    double? purchasePrice,
    int? userId,
  }) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.batches)
            ..where((b) => b.id.equals(batchId)))
          .getSingleOrNull();
      if (existing == null) return;

      final effectiveQty = newQuantity ?? existing.quantity;
      final effectivePrice = purchasePrice ?? existing.purchasePrice;

      await (_db.update(_db.batches)..where((b) => b.id.equals(batchId))).write(
        BatchesCompanion(
          quantity: Value(effectiveQty),
          expiryDate: Value(expiryDate),
          batchNumber: Value(batchNumber),
          purchasePrice: Value(effectivePrice),
        ),
      );

      if (newQuantity != null && newQuantity != existing.quantity) {
        final safeEditUserId = await _db.resolveValidUserId(userId);
        await _db.into(_db.inventoryReconciliations).insert(
              InventoryReconciliationsCompanion.insert(
                medicineId: medicineId,
                actualQuantity: newQuantity.toDouble(),
                systemQuantity: existing.quantity.toDouble(),
                difference: (newQuantity - existing.quantity).toDouble(),
                note: const Value('تعديل يدوي من شاشة تعديل الدواء في المخزون'),
                userId: Value(safeEditUserId),
              ),
            );
      }
    });
    CloudSyncService.scheduleSync(reason: 'inventory_batch_$batchId');
    AppRefreshBus.notify('inventory_batch_$batchId');
  }

  Future<UserRow> _assertAdminDelete({
    int? actingUserId,
    AppRole? actingRole,
  }) async {
    if (actingRole != null && !RoleGuard.isAdminRole(actingRole)) {
      throw const AppException(
        'مرفوض أمنياً: حذف المخزون أو الدفعات محصور بالمدير العام فقط (Owner/Admin Only).',
      );
    }
    if (actingUserId == null || actingUserId <= 0) {
      throw const AppException(
        'مرفوض أمنياً: يجب تمرير هوية المدير المصادَق عليه لحذف أي سجل مخزون.',
      );
    }
    final user = await (_db.select(_db.users)..where((u) => u.id.equals(actingUserId))).getSingleOrNull();
    if (user == null || !user.isActive || !RoleGuard.isAdminRoleName(user.role)) {
      throw const AppException(
        'مرفوض أمنياً: الحساب الحالي لا يملك صلاحية المدير العام لحذف المخزون أو الدفعات.',
      );
    }
    return user;
  }

  @override
  Future<void> deleteStockRecords(
    int medicineId, {
    int? actingUserId,
    AppRole? actingRole,
    String? reason,
  }) async {
    final admin = await _assertAdminDelete(actingUserId: actingUserId, actingRole: actingRole);
    await _db.transaction(() async {
      final med = await (_db.select(_db.medicines)..where((m) => m.id.equals(medicineId))).getSingleOrNull();
      final batches = await (_db.select(_db.batches)..where((b) => b.medicineId.equals(medicineId))).get();
      final totalQty = batches.fold<int>(0, (s, b) => s + b.quantity);

      await (_db.update(_db.batches)..where((b) => b.medicineId.equals(medicineId)))
          .write(const BatchesCompanion(quantity: Value(0)));

      await _db.into(_db.auditLogs).insert(
        AuditLogsCompanion.insert(
          userId: Value(admin.id),
          actionType: 'INVENTORY_STOCK_DELETED',
          targetTable: 'batches',
          recordId: Value('medicine_$medicineId'),
          oldValue: Value(jsonEncode({
            'medicineId': medicineId,
            'medicineName': med?.nameAr ?? '',
            'batchesCount': batches.length,
            'previousQuantity': totalQty,
          })),
          newValue: Value(jsonEncode({
            'newQuantity': 0,
            'reason': (reason ?? '').trim().isEmpty ? 'حذف مخزون الصنف بواسطة المدير' : reason!.trim(),
            'deletedByAdminId': admin.id,
            'deletedByAdminName': admin.fullName,
            'timestamp': DateTime.now().toIso8601String(),
          })),
        ),
      );
    });
    CloudSyncService.scheduleSync(reason: 'inventory_clear_$medicineId');
    AppRefreshBus.notify('inventory_clear_$medicineId');
  }

  @override
  Future<void> deleteSingleBatch(
    int batchId, {
    int? actingUserId,
    AppRole? actingRole,
    String? reason,
  }) async {
    final admin = await _assertAdminDelete(actingUserId: actingUserId, actingRole: actingRole);
    await _db.transaction(() async {
      final batch = await (_db.select(_db.batches)..where((b) => b.id.equals(batchId))).getSingleOrNull();
      final med = batch != null
          ? await (_db.select(_db.medicines)..where((m) => m.id.equals(batch.medicineId))).getSingleOrNull()
          : null;

      await (_db.update(_db.batches)..where((b) => b.id.equals(batchId)))
          .write(const BatchesCompanion(quantity: Value(0)));

      await _db.into(_db.auditLogs).insert(
        AuditLogsCompanion.insert(
          userId: Value(admin.id),
          actionType: 'INVENTORY_BATCH_DELETED',
          targetTable: 'batches',
          recordId: Value('batch_$batchId'),
          oldValue: Value(jsonEncode({
            'batchId': batchId,
            'medicineId': batch?.medicineId,
            'medicineName': med?.nameAr ?? '',
            'batchNumber': batch?.batchNumber ?? '',
            'previousQuantity': batch?.quantity ?? 0,
          })),
          newValue: Value(jsonEncode({
            'newQuantity': 0,
            'reason': (reason ?? '').trim().isEmpty ? 'حذف الدفعة بواسطة المدير' : reason!.trim(),
            'deletedByAdminId': admin.id,
            'deletedByAdminName': admin.fullName,
            'timestamp': DateTime.now().toIso8601String(),
          })),
        ),
      );
    });
    CloudSyncService.scheduleSync(reason: 'inventory_del_batch_$batchId');
    AppRefreshBus.notify('inventory_del_batch_$batchId');
  }
}
