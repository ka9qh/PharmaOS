// منطق المرتجعات - كل عملية إرجاع تتحقق أولًا من عدم تجاوز الكمية المسموحة
// (originalQuantity - alreadyReturned)، ثم تُنفَّذ ذرّيًا (transaction).
//
// مرتجع عميل: يعيد الكمية لنفس الدفعة (Batch) التي بيعت منها بالضبط،
// ويحدّث حالة الفاتورة (completed/partially_returned/returned).
// مرتجع مورد: يخصم الكمية من نفس الدفعة التي استُلمت فيها (لا يمكن إرجاع
// أكثر مما هو موجود فعليًا في تلك الدفعة حاليًا، لأن جزءًا منها قد يكون بيع بالفعل).

import 'package:drift/drift.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/errors/app_exceptions.dart';
import '../../domain/entities/returns_entity.dart';
import '../../../accounting/domain/repositories/general_ledger_repository.dart';
import '../../../accounting/domain/entities/accounting_entities.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../../core/services/onyx_treasury_guard.dart';

abstract class ReturnsDataSource {
  Future<SaleLookupResult?> findSaleByInvoiceNumber(String invoiceNumber);
  Future<List<SaleLookupResult>> findSalesByMedicineName(String medicineName);
  Future<List<SaleLookupResult>> getRecentSalesForReturns({int limit = 50});
  Future<PurchaseLookupResult?> findPurchaseByNumber(String purchaseNumber);

  Future<void> createCustomerReturnTransactional({
    required int saleItemId,
    required int quantity,
    int qtyCarton = 0,
    int qtyPack = 0,
    int qtyStrip = 0,
    int qtyPill = 0,
    String settlementMethod = 'refund',
    String paymentMethod = 'نقدي',
    int? walletId,
    String? reason,
    int? processedBy,
  });
  
  Future<void> processBulkCustomerReturn({
    required int saleId,
    required Map<int, int> returnQuantities, // saleItemId -> quantity
    String settlementMethod = 'refund',
    String paymentMethod = 'نقدي',
    int? walletId,
    String? reason,
    int? processedBy,
  });

  Future<void> createVendorReturnTransactional({
    required int purchaseItemId,
    required int quantity,
    int qtyCarton = 0,
    int qtyPack = 0,
    int qtyStrip = 0,
    int qtyPill = 0,
    String settlementMethod = 'refund',
    String paymentMethod = 'نقدي',
    int? walletId,
    String? reason,
    int? processedBy,
  });

  Future<double> getTodayReturnsTotal();
}

class ReturnsDataSourceImpl implements ReturnsDataSource {
  final AppDatabase _db;
  final GeneralLedgerRepository _glRepo;
  ReturnsDataSourceImpl(this._db, this._glRepo);

  /// جلب أسماء الأصناف المطلوبة فقط عبر WHERE id IN (...) بدلاً من تحميل كامل جدول medicines (33,558+ صنف)
  Future<Map<int, String>> _medicineNameMapForIds(Iterable<int> ids) async {
    final uniqueIds = ids.toSet().toList();
    if (uniqueIds.isEmpty) return const {};
    final rows = await (_db.select(_db.medicines)
          ..where((m) => m.id.isIn(uniqueIds)))
        .get();
    return {for (final m in rows) m.id: m.nameAr};
  }

  Future<Map<int, int>> _returnedQuantitiesForSaleItems(Iterable<int> saleItemIds) async {
    final uniqueIds = saleItemIds.toSet().toList();
    if (uniqueIds.isEmpty) return const {};
    final rows = await (_db.select(_db.returnItems)
          ..where((r) => r.originalSaleItemId.isIn(uniqueIds)))
        .get();
    final map = <int, int>{};
    for (final r in rows) {
      final sid = r.originalSaleItemId;
      if (sid != null) map[sid] = (map[sid] ?? 0) + r.quantity;
    }
    return map;
  }

  Future<List<SaleLookupResult>> _buildSaleLookupsBatch(List<SaleRow> sales) async {
    if (sales.isEmpty) return const [];
    final saleIds = sales.map((s) => s.id).toList();
    final allItems = await (_db.select(_db.saleItems)
          ..where((si) => si.saleId.isIn(saleIds)))
        .get();
    final medicineNames = await _medicineNameMapForIds(allItems.map((e) => e.medicineId));
    final returnedByItem = await _returnedQuantitiesForSaleItems(allItems.map((e) => e.id));

    final itemsBySale = <int, List<SaleItemRow>>{};
    for (final item in allItems) {
      itemsBySale.putIfAbsent(item.saleId, () => []).add(item);
    }

    final results = <SaleLookupResult>[];
    for (final sale in sales) {
      final items = itemsBySale[sale.id] ?? const [];
      final netSaleFactor = (sale.subTotal > 0 && sale.discount > 0)
          ? ((sale.subTotal - sale.discount) / sale.subTotal).clamp(0.0, 1.0)
          : 1.0;
      final lookups = items
          .map(
            (item) => SaleItemLookup(
              saleItemId: item.id,
              medicineId: item.medicineId,
              medicineName: medicineNames[item.medicineId] ?? 'غير معروف',
              originalQuantity: item.quantity,
              alreadyReturned: returnedByItem[item.id] ?? 0,
              unitPrice: item.unitPrice,
              conversionFactor: item.conversionFactor > 0 ? item.conversionFactor : 1,
              taxRate: item.taxRate,
              netSaleFactor: netSaleFactor,
              salePaymentMethod: sale.paymentMethod,
              saleWalletId: sale.walletId,
            ),
          )
          .toList();
      results.add(SaleLookupResult(saleId: sale.id, invoiceNumber: sale.invoiceNumber, items: lookups));
    }
    return results;
  }

  Future<int> _returnedQuantityForSaleItem(int saleItemId) async {
    final rows = await (_db.select(_db.returnItems)
          ..where((r) => r.originalSaleItemId.equals(saleItemId)))
        .get();
    return rows.fold<int>(0, (sum, r) => sum + r.quantity);
  }

  Future<int> _returnedQuantityForPurchaseItem(int purchaseItemId) async {
    final rows = await (_db.select(_db.returnItems)
          ..where((r) => r.originalPurchaseItemId.equals(purchaseItemId)))
        .get();
    return rows.fold<int>(0, (sum, r) => sum + r.quantity);
  }

  @override
  Future<SaleLookupResult?> findSaleByInvoiceNumber(String invoiceNumber) async {
    final sale = await (_db.select(_db.sales)
          ..where((s) => s.invoiceNumber.equals(invoiceNumber.trim())))
        .getSingleOrNull();
    if (sale == null) return null;
    final list = await _buildSaleLookupsBatch([sale]);
    return list.isEmpty ? null : list.first;
  }

  @override
  Future<List<SaleLookupResult>> findSalesByMedicineName(String medicineName) async {
    final meds = await (_db.select(_db.medicines)
          ..where((m) => m.nameAr.contains(medicineName) | m.nameEn.contains(medicineName))
          ..limit(80))
        .get();
    if (meds.isEmpty) return [];
    final medIds = meds.map((m) => m.id).toList();

    final saleItems = await (_db.select(_db.saleItems)..where((si) => si.medicineId.isIn(medIds))).get();
    if (saleItems.isEmpty) return [];

    final saleIds = saleItems.map((si) => si.saleId).toSet().toList();
    final sales = await (_db.select(_db.sales)
          ..where((s) => s.id.isIn(saleIds))
          ..orderBy([(s) => OrderingTerm.desc(s.createdAt)])
          ..limit(50))
        .get();

    return _buildSaleLookupsBatch(sales);
  }

  @override
  Future<List<SaleLookupResult>> getRecentSalesForReturns({int limit = 50}) async {
    final sales = await (_db.select(_db.sales)
          ..orderBy([(s) => OrderingTerm.desc(s.createdAt)])
          ..limit(limit))
        .get();
    return _buildSaleLookupsBatch(sales);
  }

  @override
  Future<PurchaseLookupResult?> findPurchaseByNumber(String purchaseNumber) async {
    final purchase = await (_db.select(_db.purchases)
          ..where((p) => p.purchaseNumber.equals(purchaseNumber.trim())))
        .getSingleOrNull();
    if (purchase == null) return null;

    final items =
        await (_db.select(_db.purchaseItems)..where((pi) => pi.purchaseId.equals(purchase.id))).get();
    final medicineNames = await _medicineNameMapForIds(items.map((e) => e.medicineId));

    final lookups = <PurchaseItemLookup>[];
    for (final item in items) {
      final returned = await _returnedQuantityForPurchaseItem(item.id);
      final batch =
          await (_db.select(_db.batches)..where((b) => b.id.equals(item.batchId))).getSingle();
      lookups.add(PurchaseItemLookup(
        purchaseItemId: item.id,
        batchId: item.batchId,
        medicineId: item.medicineId,
        medicineName: medicineNames[item.medicineId] ?? 'غير معروف',
        originalQuantity: item.quantity,
        alreadyReturned: returned,
        currentBatchQuantity: batch.quantity,
        unitCost: item.unitCost,
      ));
    }

    return PurchaseLookupResult(
        purchaseId: purchase.id, purchaseNumber: purchase.purchaseNumber, items: lookups);
  }

  Future<void> _recomputeSaleStatus(int saleId) async {
    final items = await (_db.select(_db.saleItems)..where((si) => si.saleId.equals(saleId))).get();
    var totalOriginal = 0;
    var totalReturned = 0;
    for (final item in items) {
      totalOriginal += item.quantity;
      totalReturned += await _returnedQuantityForSaleItem(item.id);
    }
    final newStatus = totalReturned == 0
        ? 'completed'
        : (totalReturned >= totalOriginal ? 'returned' : 'partially_returned');

    await (_db.update(_db.sales)..where((s) => s.id.equals(saleId)))
        .write(SalesCompanion(status: Value(newStatus)));
  }

  String _normalizeSettlement(String raw, String originalPaymentMethod) {
    if (originalPaymentMethod == 'آجل') {
      return raw == 'replacement' ? 'replacement' : 'deduction';
    }
    if (raw == 'deduction' || raw == 'replacement' || raw == 'refund') return raw;
    return 'refund';
  }

  String _normalizePaymentMethod(String raw, String originalPaymentMethod) {
    if (originalPaymentMethod == 'آجل') return 'آجل';
    if (raw == 'محفظة' || raw == 'محفظة إلكترونية') return 'محفظة';
    if (raw == 'آجل') return 'آجل';
    return 'نقدي';
  }

  @override
  Future<void> createCustomerReturnTransactional({
    required int saleItemId,
    required int quantity,
    int qtyCarton = 0,
    int qtyPack = 0,
    int qtyStrip = 0,
    int qtyPill = 0,
    String settlementMethod = 'refund',
    String paymentMethod = 'نقدي',
    int? walletId,
    String? reason,
    int? processedBy,
  }) async {
    await _db.transaction(() async {
      final saleItem =
          await (_db.select(_db.saleItems)..where((si) => si.id.equals(saleItemId))).getSingle();
      final sale =
          await (_db.select(_db.sales)..where((s) => s.id.equals(saleItem.saleId))).getSingle();
      final alreadyReturned = await _returnedQuantityForSaleItem(saleItemId);
      final maxReturnable = saleItem.quantity - alreadyReturned;

      if (quantity <= 0 || quantity > maxReturnable) {
        final medicine = await (_db.select(_db.medicines)
              ..where((m) => m.id.equals(saleItem.medicineId)))
            .getSingle();
        throw ReturnQuantityExceededException(medicine.nameAr);
      }

      final netFactor = (sale.subTotal > 0 && sale.discount > 0)
          ? ((sale.subTotal - sale.discount) / sale.subTotal).clamp(0.0, 1.0)
          : 1.0;
      final baseUnitPrice = (saleItem.unitPrice / (saleItem.conversionFactor > 0 ? saleItem.conversionFactor : 1)) *
          (1 + (saleItem.taxRate / 100)) *
          netFactor;
      final amountRefunded = baseUnitPrice * quantity;

      final effSettlement = _normalizeSettlement(settlementMethod, sale.paymentMethod);
      final effPayment = _normalizePaymentMethod(paymentMethod, sale.paymentMethod);
      final effWalletId = effPayment == 'محفظة' ? (walletId ?? sale.walletId) : null;

      // حارس أونكس على مستوى قاعدة البيانات: منع استرجاع نقدي أو من محفظة برصيد غير كافٍ
      if (effSettlement == 'refund' && amountRefunded > 0.01 && (effPayment == 'نقدي' || effPayment == 'محفظة')) {
        await OnyxTreasuryGuard.validateOutflowSlices([
          PaymentFundingSlice(
            paymentMethod: effPayment == 'محفظة' ? 'محفظة إلكترونية' : 'نقدي',
            amount: amountRefunded,
            walletId: effWalletId,
          ),
        ]);
      }

      final returnId = await _db.into(_db.returns).insert(
            ReturnsCompanion.insert(
              saleId: Value(saleItem.saleId),
              totalAmount: Value(amountRefunded),
              settlementMethod: Value(effSettlement),
              paymentMethod: Value(effPayment),
              walletId: Value(effWalletId),
              reason: Value(reason),
              processedBy: Value(processedBy),
            ),
          );

      await _db.into(_db.returnItems).insert(
            ReturnItemsCompanion.insert(
              returnId: returnId,
              medicineId: saleItem.medicineId,
              quantity: quantity,
              qtyCarton: Value(qtyCarton),
              qtyPack: Value(qtyPack),
              qtyStrip: Value(qtyStrip),
              qtyPill: Value(qtyPill),
              unitPrice: saleItem.unitPrice,
              subtotal: amountRefunded,
              originalSaleItemId: Value(saleItemId),
            ),
          );

      double batchCost = 0;
      if (saleItem.batchId != null) {
        final batch =
            await (_db.select(_db.batches)..where((b) => b.id.equals(saleItem.batchId!))).getSingle();
        await (_db.update(_db.batches)..where((b) => b.id.equals(batch.id)))
            .write(BatchesCompanion(quantity: Value(batch.quantity + quantity)));
        batchCost = batch.purchasePrice * quantity;
      }

      await _recomputeSaleStatus(saleItem.saleId);
      
      // المحاسبة: مرتجع مبيعات
      try {
        final sale = await (_db.select(_db.sales)..where((s) => s.id.equals(saleItem.saleId))).getSingle();
        
        final cashAccId = await _glRepo.getAccountIdByCode('1101');
        final arAccId = await _glRepo.getAccountIdByCode('1103');
        final invAccId = await _glRepo.getAccountIdByCode('1102');
        final revAccId = await _glRepo.getAccountIdByCode('4101'); // Revenue (contra)
        final cogsAccId = await _glRepo.getAccountIdByCode('5101');
        
        var bankAccId = await _glRepo.getAccountIdByCode('1104');
        if (bankAccId == null && effPayment == 'محفظة') {
          try {
            bankAccId = await _glRepo.addAccount(
              code: '1104',
              name: 'البنك والمحافظ الإلكترونية',
              type: 'Asset',
            );
          } catch (_) {}
        }

        if (cashAccId != null && revAccId != null && invAccId != null && cogsAccId != null && arAccId != null) {
          final isCredit = effPayment == 'آجل';
          final receivableAccId = isCredit
              ? arAccId
              : (effPayment == 'محفظة' ? (bankAccId ?? cashAccId) : cashAccId);
          
          await _glRepo.postJournalEntry(
            referenceNumber: 'SR-$returnId',
            date: DateTime.now(),
            description: 'مرتجع مبيعات للفاتورة ${sale.invoiceNumber}',
            source: 'SalesReturn',
            sourceId: returnId,
            createdBy: processedBy ?? 1,
            lines: [
              JournalEntryLineEntity(
                id: 0, journalEntryId: 0, accountId: revAccId, accountName: '',
                debit: amountRefunded, credit: 0, description: 'تخفيض إيرادات',
              ),
              JournalEntryLineEntity(
                id: 0, journalEntryId: 0, accountId: receivableAccId, accountName: '',
                debit: 0, credit: amountRefunded, description: 'استرداد قيمة للعميل',
              ),
              if (batchCost > 0) ...[
                JournalEntryLineEntity(
                  id: 0, journalEntryId: 0, accountId: invAccId, accountName: '',
                  debit: batchCost, credit: 0, description: 'استرجاع مخزون',
                ),
                JournalEntryLineEntity(
                  id: 0, journalEntryId: 0, accountId: cogsAccId, accountName: '',
                  debit: 0, credit: batchCost, description: 'عكس تكلفة البضاعة المباعة',
                ),
              ],
            ],
          );
        }
      } catch(e) {
        // ignore
      }
    });
    CloudSyncService.scheduleSync(reason: 'customer_return_$saleItemId');
    AppRefreshBus.notify('customer_return_$saleItemId');
  }

  @override
  Future<void> processBulkCustomerReturn({
    required int saleId,
    required Map<int, int> returnQuantities,
    String settlementMethod = 'refund',
    String paymentMethod = 'نقدي',
    int? walletId,
    String? reason,
    int? processedBy,
  }) async {
    await _db.transaction(() async {
      final sale = await (_db.select(_db.sales)..where((s) => s.id.equals(saleId))).getSingle();
      final effSettlement = _normalizeSettlement(settlementMethod, sale.paymentMethod);
      final effPayment = _normalizePaymentMethod(paymentMethod, sale.paymentMethod);
      final effWalletId = effPayment == 'محفظة' ? (walletId ?? sale.walletId) : null;

      final netFactor = (sale.subTotal > 0 && sale.discount > 0)
          ? ((sale.subTotal - sale.discount) / sale.subTotal).clamp(0.0, 1.0)
          : 1.0;

      final returnId = await _db.into(_db.returns).insert(
        ReturnsCompanion.insert(
          saleId: Value(saleId),
          settlementMethod: Value(effSettlement),
          paymentMethod: Value(effPayment),
          walletId: Value(effWalletId),
          reason: Value(reason),
          processedBy: Value(processedBy),
        ),
      );

      double totalAmountRefunded = 0;
      double totalBatchCost = 0;

      for (final entry in returnQuantities.entries) {
        final saleItemId = entry.key;
        final quantity = entry.value;
        if (quantity <= 0) continue;

        final saleItem = await (_db.select(_db.saleItems)..where((si) => si.id.equals(saleItemId))).getSingle();
        final alreadyReturned = await _returnedQuantityForSaleItem(saleItemId);
        final maxReturnable = saleItem.quantity - alreadyReturned;

        if (quantity > maxReturnable) {
          final medicine = await (_db.select(_db.medicines)..where((m) => m.id.equals(saleItem.medicineId))).getSingle();
          throw ReturnQuantityExceededException(medicine.nameAr);
        }

        final baseUnitPrice = (saleItem.unitPrice / (saleItem.conversionFactor > 0 ? saleItem.conversionFactor : 1)) *
            (1 + (saleItem.taxRate / 100)) *
            netFactor;
        final amountRefunded = baseUnitPrice * quantity;
        totalAmountRefunded += amountRefunded;

        await _db.into(_db.returnItems).insert(
          ReturnItemsCompanion.insert(
            returnId: returnId,
            medicineId: saleItem.medicineId,
            quantity: quantity,
            unitPrice: saleItem.unitPrice,
            subtotal: amountRefunded,
            originalSaleItemId: Value(saleItemId),
          ),
        );

        if (saleItem.batchId != null) {
          final batch = await (_db.select(_db.batches)..where((b) => b.id.equals(saleItem.batchId!))).getSingle();
          await (_db.update(_db.batches)..where((b) => b.id.equals(batch.id)))
              .write(BatchesCompanion(quantity: Value(batch.quantity + quantity)));
          totalBatchCost += batch.purchasePrice * quantity;
        }
      }

      // حارس أونكس على مستوى قاعدة البيانات: منع استرجاع نقدي أو من محفظة برصيد غير كافٍ (يُرجِع المعاملة ذرّياً عند الرفض)
      if (effSettlement == 'refund' && totalAmountRefunded > 0.01 && (effPayment == 'نقدي' || effPayment == 'محفظة')) {
        await OnyxTreasuryGuard.validateOutflowSlices([
          PaymentFundingSlice(
            paymentMethod: effPayment == 'محفظة' ? 'محفظة إلكترونية' : 'نقدي',
            amount: totalAmountRefunded,
            walletId: effWalletId,
          ),
        ]);
      }

      // Update totalAmount in returns table
      await (_db.update(_db.returns)..where((r) => r.id.equals(returnId)))
          .write(ReturnsCompanion(totalAmount: Value(totalAmountRefunded)));

      await _recomputeSaleStatus(saleId);

      // المحاسبة: مرتجع مبيعات مجمع
      try {
        final cashAccId = await _glRepo.getAccountIdByCode('1101');
        final arAccId = await _glRepo.getAccountIdByCode('1103');
        final invAccId = await _glRepo.getAccountIdByCode('1102');
        final revAccId = await _glRepo.getAccountIdByCode('4101');
        final cogsAccId = await _glRepo.getAccountIdByCode('5101');
        
        var bankAccId = await _glRepo.getAccountIdByCode('1104');
        if (bankAccId == null && effPayment == 'محفظة') {
          try {
            bankAccId = await _glRepo.addAccount(
              code: '1104',
              name: 'البنك والمحافظ الإلكترونية',
              type: 'Asset',
            );
          } catch (_) {}
        }

        if (cashAccId != null && revAccId != null && invAccId != null && cogsAccId != null && arAccId != null && totalAmountRefunded > 0) {
          final isCredit = effPayment == 'آجل';
          final receivableAccId = isCredit
              ? arAccId
              : (effPayment == 'محفظة' ? (bankAccId ?? cashAccId) : cashAccId);
          
          await _glRepo.postJournalEntry(
            referenceNumber: 'SR-$returnId',
            date: DateTime.now(),
            description: 'مرتجع مبيعات شامل للفاتورة ${sale.invoiceNumber}',
            source: 'SalesReturn',
            sourceId: returnId,
            createdBy: processedBy ?? 1,
            lines: [
              JournalEntryLineEntity(
                id: 0, journalEntryId: 0, accountId: revAccId, accountName: '',
                debit: totalAmountRefunded, credit: 0, description: 'تخفيض إيرادات',
              ),
              JournalEntryLineEntity(
                id: 0, journalEntryId: 0, accountId: receivableAccId, accountName: '',
                debit: 0, credit: totalAmountRefunded, description: 'استرداد قيمة للعميل',
              ),
              if (totalBatchCost > 0) ...[
                JournalEntryLineEntity(
                  id: 0, journalEntryId: 0, accountId: invAccId, accountName: '',
                  debit: totalBatchCost, credit: 0, description: 'استرجاع مخزون',
                ),
                JournalEntryLineEntity(
                  id: 0, journalEntryId: 0, accountId: cogsAccId, accountName: '',
                  debit: 0, credit: totalBatchCost, description: 'عكس تكلفة البضاعة المباعة',
                ),
              ],
            ],
          );
        }
      } catch(e) {
        // ignore
      }
    });
    CloudSyncService.scheduleSync(reason: 'bulk_return_$saleId');
    AppRefreshBus.notify('bulk_return_$saleId');
  }

  @override
  Future<void> createVendorReturnTransactional({
    required int purchaseItemId,
    required int quantity,
    int qtyCarton = 0,
    int qtyPack = 0,
    int qtyStrip = 0,
    int qtyPill = 0,
    String settlementMethod = 'refund',
    String paymentMethod = 'نقدي',
    int? walletId,
    String? reason,
    int? processedBy,
  }) async {
    await _db.transaction(() async {
      final purchaseItem = await (_db.select(_db.purchaseItems)
            ..where((pi) => pi.id.equals(purchaseItemId)))
          .getSingle();
      final alreadyReturned = await _returnedQuantityForPurchaseItem(purchaseItemId);
      final batch = await (_db.select(_db.batches)..where((b) => b.id.equals(purchaseItem.batchId)))
          .getSingle();

      final maxByOriginal = purchaseItem.quantity - alreadyReturned;
      final maxReturnable = maxByOriginal < batch.quantity ? maxByOriginal : batch.quantity;

      if (quantity <= 0 || quantity > maxReturnable) {
        final medicine = await (_db.select(_db.medicines)
              ..where((m) => m.id.equals(purchaseItem.medicineId)))
            .getSingle();
        throw ReturnQuantityExceededException(medicine.nameAr);
      }

      final returnedCost = purchaseItem.unitCost * quantity;

      final effSettlement = settlementMethod == 'deduction' || settlementMethod == 'replacement'
          ? settlementMethod
          : 'refund';
      final effPayment = (paymentMethod == 'محفظة' || paymentMethod == 'محفظة إلكترونية')
          ? 'محفظة'
          : 'نقدي';
      final returnId = await _db.into(_db.returns).insert(
            ReturnsCompanion.insert(
              purchaseId: Value(purchaseItem.purchaseId),
              totalAmount: Value(returnedCost),
              settlementMethod: Value(effSettlement),
              paymentMethod: Value(effPayment),
              walletId: Value(effPayment == 'محفظة' ? walletId : null),
              reason: Value(reason),
              processedBy: Value(processedBy),
            ),
          );

      await _db.into(_db.returnItems).insert(
            ReturnItemsCompanion.insert(
              returnId: returnId,
              medicineId: purchaseItem.medicineId,
              quantity: quantity,
              qtyCarton: Value(qtyCarton),
              qtyPack: Value(qtyPack),
              qtyStrip: Value(qtyStrip),
              qtyPill: Value(qtyPill),
              unitPrice: purchaseItem.unitCost,
              subtotal: returnedCost,
              originalPurchaseItemId: Value(purchaseItemId),
            ),
          );

      await (_db.update(_db.batches)..where((b) => b.id.equals(batch.id)))
          .write(BatchesCompanion(quantity: Value(batch.quantity - quantity)));
          
      // المحاسبة: مرتجع مشتريات
      try {
        final purchase = await (_db.select(_db.purchases)..where((p) => p.id.equals(purchaseItem.purchaseId))).getSingle();
        
        final cashAccId = await _glRepo.getAccountIdByCode('1101');
        final apAccId = await _glRepo.getAccountIdByCode('2101');
        final invAccId = await _glRepo.getAccountIdByCode('1102');
        
        if (cashAccId != null && apAccId != null && invAccId != null) {
          final isCredit = purchase.paymentMethod == 'آجل';
          final payableAccId = isCredit ? apAccId : cashAccId;
          
          await _glRepo.postJournalEntry(
            referenceNumber: 'PR-$returnId',
            date: DateTime.now(),
            description: 'مرتجع مشتريات للمورد',
            source: 'PurchaseReturn',
            sourceId: returnId,
            createdBy: processedBy ?? 1,
            lines: [
              JournalEntryLineEntity(
                id: 0, journalEntryId: 0, accountId: payableAccId, accountName: '',
                debit: returnedCost, credit: 0, description: 'استرداد قيمة من المورد',
              ),
              JournalEntryLineEntity(
                id: 0, journalEntryId: 0, accountId: invAccId, accountName: '',
                debit: 0, credit: returnedCost, description: 'تخفيض مخزون',
              ),
            ],
          );
        }
      } catch (e) {
        // ignore
      }
    });
    CloudSyncService.scheduleSync(reason: 'vendor_return_$purchaseItemId');
    AppRefreshBus.notify('vendor_return_$purchaseItemId');
  }

  @override
  Future<double> getTodayReturnsTotal() async {
    final now = DateTime.now();
    final startOfToday = DateTime(now.year, now.month, now.day);
    final rows = await (_db.select(_db.returns)
          ..where((r) => r.createdAt.isBiggerOrEqualValue(startOfToday) & r.saleId.isNotNull()))
        .get();
    return rows.fold<double>(0, (sum, r) => sum + r.totalAmount);
  }
}
