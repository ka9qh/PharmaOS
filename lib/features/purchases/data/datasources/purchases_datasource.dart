// إنشاء فاتورة شراء بشكل ذرّي: فاتورة + دفعة (Batch) جديدة لكل سطر + بند شراء لكل دفعة.
// عكس البيع تمامًا: هنا "نُضيف" مخزونًا جديدًا، فلا حاجة لمنطق FEFO أو بحث عن دفعات قائمة.

import 'package:drift/drift.dart';
import '../../../../core/database/app_database.dart';
import '../../../accounting/domain/repositories/general_ledger_repository.dart';
import '../../../accounting/domain/entities/accounting_entities.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/onyx_treasury_guard.dart';

abstract class PurchasesDataSource {
  Future<PurchaseRow> createPurchaseTransactional({
    required int supplierId,
    String? supplierInvoiceRef,
    required List<({int medicineId, int quantity, double unitCost, double? sellingPrice, String? batchNumber, DateTime? expiryDate, int qtyCarton, int qtyPack, int qtyStrip, int qtyPill})> items,
    required double paidAmount,
    String? invoiceImagePath,
  });

  Future<List<PurchaseRow>> listRecent({int limit = 50});

  Future<void> addPaymentToPurchase({
    required int purchaseId,
    required double amount,
    required String paymentMethod,
    int? walletId,
    String? notes,
    int? recordedBy,
  });
}

class PurchasesDataSourceImpl implements PurchasesDataSource {
  final AppDatabase _db;
  final GeneralLedgerRepository _glRepo;
  PurchasesDataSourceImpl(this._db, this._glRepo);

  Future<String> _generatePurchaseNumber() async {
    final now = DateTime.now();
    final startOfDay = DateTime(now.year, now.month, now.day);
    final todayCount = await (_db.select(_db.purchases)
          ..where((p) => p.createdAt.isBiggerOrEqualValue(startOfDay)))
        .get()
        .then((rows) => rows.length);
    final datePart =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final seq = (todayCount + 1).toString().padLeft(4, '0');
    return 'PUR-$datePart-$seq';
  }

  @override
  Future<PurchaseRow> createPurchaseTransactional({
    required int supplierId,
    String? supplierInvoiceRef,
    required List<({int medicineId, int quantity, double unitCost, double? sellingPrice, String? batchNumber, DateTime? expiryDate, int qtyCarton, int qtyPack, int qtyStrip, int qtyPill})> items,
    required double paidAmount,
    String? invoiceImagePath,
  }) async {
    if (items.isEmpty) {
      throw const FormatException('لا يمكن إنشاء فاتورة شراء فارغة بدون أصناف.');
    }

    if (paidAmount < 0) {
      throw const FormatException('المبلغ المدفوع لا يمكن أن يكون سالباً.');
    }

    final purchaseResult = await _db.transaction(() async {
      final totalAmount = items.fold<double>(
        0,
        (sum, item) {
          if (item.quantity <= 0) {
            throw const FormatException('الكمية يجب أن تكون أكبر من صفر.');
          }
          if (item.unitCost < 0) {
            throw const FormatException('سعر الشراء لا يمكن أن يكون سالباً.');
          }
          return sum + (item.unitCost * item.quantity);
        },
      );
      
      // جلب إعدادات الضريبة أولاً لتحديد الإجمالي النهائي قبل تقييد المبلغ المدفوع
      final taxEnabledStr = await (_db.select(_db.settings)..where((s) => s.key.equals('tax_enabled'))).getSingleOrNull();
      final taxRateStr = await (_db.select(_db.settings)..where((s) => s.key.equals('tax_rate'))).getSingleOrNull();
      
      final bool isTaxEnabled = taxEnabledStr?.value == 'true';
      final double taxRate = isTaxEnabled ? (double.tryParse(taxRateStr?.value ?? '') ?? 15.0) : 0.0;
      
      final double taxAmount = totalAmount * (taxRate / 100);
      final double finalTotalAmount = totalAmount + taxAmount;

      if (paidAmount < -0.01) {
        throw const FormatException('المبلغ المدفوع لا يمكن أن يكون سالباً.');
      }
      if (paidAmount > finalTotalAmount + 0.01) {
        throw FormatException(
          'مرفوض محاسبياً: المبلغ المدفوع (${paidAmount.toStringAsFixed(0)} ر.ي) أكبر من إجمالي فاتورة الشراء (${finalTotalAmount.toStringAsFixed(0)} ر.ي).',
        );
      }
      final finalPaidAmount = paidAmount > finalTotalAmount ? finalTotalAmount : paidAmount;

      final purchaseNumber = await _generatePurchaseNumber();

      final purchaseId = await _db.into(_db.purchases).insert(
            PurchasesCompanion.insert(
              purchaseNumber: purchaseNumber,
              supplierInvoiceRef: Value(supplierInvoiceRef),
              supplierId: supplierId,
              subTotal: Value(totalAmount),
              taxAmount: Value(taxAmount),
              totalAmount: finalTotalAmount,
              paidAmount: Value(finalPaidAmount),
              invoiceImagePath: Value(invoiceImagePath),
              createdAt: Value(DateTime.now()),
            ),
          );

      for (final item in items) {
        final batchId = await _db.into(_db.batches).insert(
              BatchesCompanion.insert(
                medicineId: item.medicineId,
                batchNumber: Value(item.batchNumber),
                expiryDate: Value(item.expiryDate),
                quantity: item.quantity,
                purchasePrice: item.unitCost,
              ),
            );

        await _db.into(_db.purchaseItems).insert(
              PurchaseItemsCompanion.insert(
                purchaseId: purchaseId,
                medicineId: item.medicineId,
                batchId: batchId,
                quantity: item.quantity,
                qtyCarton: Value(item.qtyCarton),
                qtyPack: Value(item.qtyPack),
                qtyStrip: Value(item.qtyStrip),
                qtyPill: Value(item.qtyPill),
                unitCost: item.unitCost,
                subtotal: item.unitCost * item.quantity,
                taxRate: Value(taxRate),
                taxAmount: Value((item.unitCost * item.quantity) * (taxRate / 100)),
                total: Value((item.unitCost * item.quantity) * (1 + (taxRate / 100))),
              ),
            );
            
        // تحديث سعر الدواء في الكتالوج إذا تم تغييره
        if (item.sellingPrice != null) {
          await (_db.update(_db.medicines)..where((m) => m.id.equals(item.medicineId))).write(
            MedicinesCompanion(
              purchasePrice: Value(item.unitCost),
              sellingPrice: Value(item.sellingPrice!),
            ),
          );
        }
      }

      return (_db.select(_db.purchases)..where((p) => p.id.equals(purchaseId))).getSingle();
    });

    // --- القيود المحاسبية (تُنفذ بعد حفظ الفاتورة بنجاح) ---
    try {
      final inventoryAccId = await _glRepo.getAccountIdByCode('1102');
      final apAccId = await _glRepo.getAccountIdByCode('2101-$supplierId') ?? await _glRepo.getAccountIdByCode('2101');
      final cashAccId = await _glRepo.getAccountIdByCode('1101');
      
      if (inventoryAccId != null && apAccId != null && cashAccId != null) {
        final List<JournalEntryLineEntity> lines = [];
        
        // المخزون مدين بإجمالي الفاتورة
        lines.add(JournalEntryLineEntity(
          id: 0, journalEntryId: 0,
          accountId: inventoryAccId,
          accountName: '',
          debit: purchaseResult.totalAmount,
          credit: 0,
          description: 'مشتريات الفاتورة ${purchaseResult.purchaseNumber}',
        ));
        
        if (purchaseResult.paidAmount > 0) {
          // دفعنا جزء كاش أو كل المبلغ كاش -> الصندوق دائن
          lines.add(JournalEntryLineEntity(
            id: 0, journalEntryId: 0,
            accountId: cashAccId,
            accountName: '',
            debit: 0,
            credit: purchaseResult.paidAmount,
            description: 'دفعة مشتريات ${purchaseResult.purchaseNumber}',
          ));
        }
        
        final remainingDebt = purchaseResult.totalAmount - purchaseResult.paidAmount;
        if (remainingDebt > 0) {
          // المورد دائن بالباقي
          lines.add(JournalEntryLineEntity(
            id: 0, journalEntryId: 0,
            accountId: apAccId,
            accountName: '',
            debit: 0,
            credit: remainingDebt,
            description: 'آجل مشتريات ${purchaseResult.purchaseNumber}',
          ));
        }

        await _glRepo.postJournalEntry(
          referenceNumber: 'JE-${purchaseResult.purchaseNumber}',
          date: DateTime.now(),
          description: 'تسجيل مشتريات ${purchaseResult.purchaseNumber}',
          source: 'Purchases',
          sourceId: purchaseResult.id,
          createdBy: 1,
          lines: lines,
        );
      }
    } catch (e) {
      print('Error posting purchase journal entry: $e');
    }

    CloudSyncService.scheduleSync(reason: 'purchase_${purchaseResult.purchaseNumber}');
    AppRefreshBus.notify('purchase_created_${purchaseResult.id}');
    return purchaseResult;
  }

  @override
  Future<List<PurchaseRow>> listRecent({int limit = 50}) {
    return (_db.select(_db.purchases)
          ..orderBy([(p) => OrderingTerm.desc(p.createdAt)])
          ..limit(limit))
        .get();
  }

  @override
  Future<void> addPaymentToPurchase({
    required int purchaseId,
    required double amount,
    required String paymentMethod,
    int? walletId,
    String? notes,
    int? recordedBy,
  }) async {
    if (amount <= 0) {
      throw const FormatException('المبلغ المسدد يجب أن يكون أكبر من صفر.');
    }

    late final PurchaseRow updatedPurchase;
    late final int paymentId;
    late final double effectiveAmount;

    await _db.transaction(() async {
      final purchase = await (_db.select(_db.purchases)..where((p) => p.id.equals(purchaseId))).getSingle();
      final remaining = (purchase.totalAmount - purchase.paidAmount).clamp(0.0, double.infinity);
      if (remaining <= 0.01) {
        throw Exception('هذه الفاتورة مسددة بالكامل مسبقاً.');
      }
      if (amount > remaining + 0.01) {
        throw Exception(
          'المبلغ المدخل (${amount.toStringAsFixed(0)} ر.ي) أكبر من المتبقي على الفاتورة (${remaining.toStringAsFixed(0)} ر.ي).',
        );
      }
      effectiveAmount = amount > remaining ? remaining : amount;

      // التحقق الصارم من رصيد الدرج أو المحفظة الإلكترونية قبل خصم أي مبلغ
      await OnyxTreasuryGuard.validateOutflowSlices([
        PaymentFundingSlice(
          paymentMethod: paymentMethod,
          walletId: walletId,
          amount: effectiveAmount,
        ),
      ]);

      paymentId = await _db.into(_db.vendorPayments).insert(
            VendorPaymentsCompanion.insert(
              supplierId: purchase.supplierId,
              purchaseId: Value(purchaseId),
              amount: effectiveAmount,
              paymentMethod: Value(paymentMethod),
              walletId: Value(walletId),
              notes: Value(
                (notes != null && notes.trim().isNotEmpty)
                    ? notes.trim()
                    : 'سداد فاتورة مشتريات #${purchase.purchaseNumber}',
              ),
              recordedBy: Value(recordedBy),
            ),
          );

      await (_db.update(_db.purchases)..where((p) => p.id.equals(purchaseId))).write(
        PurchasesCompanion(
          paidAmount: Value(purchase.paidAmount + effectiveAmount),
        ),
      );
      updatedPurchase = purchase;
    });

    try {
      final isElectronic = paymentMethod == 'محفظة إلكترونية' ||
          paymentMethod == 'محفظة' ||
          paymentMethod == 'تحويل بنكي';
      var creditAccId = await _glRepo.getAccountIdByCode(isElectronic ? '1104' : '1101');
      if (creditAccId == null && isElectronic) {
        try {
          creditAccId = await _glRepo.addAccount(
            code: '1104',
            name: 'البنك والمحافظ الإلكترونية',
            type: 'Asset',
          );
        } catch (_) {}
      }
      creditAccId ??= await _glRepo.getAccountIdByCode('1101');
      final apAccId = await _glRepo.getAccountIdByCode('2101-${updatedPurchase.supplierId}') ??
          await _glRepo.getAccountIdByCode('2101');

      if (creditAccId != null && apAccId != null) {
        await _glRepo.postJournalEntry(
          referenceNumber: 'V-PAY-$paymentId',
          date: DateTime.now(),
          description: 'سداد فاتورة مشتريات #${updatedPurchase.purchaseNumber}',
          source: 'VendorPayment',
          sourceId: paymentId,
          createdBy: recordedBy ?? 1,
          lines: [
            JournalEntryLineEntity(
              id: 0,
              journalEntryId: 0,
              accountId: apAccId,
              accountName: '',
              debit: effectiveAmount,
              credit: 0,
              description: 'تخفيض ذمة المورد',
            ),
            JournalEntryLineEntity(
              id: 0,
              journalEntryId: 0,
              accountId: creditAccId,
              accountName: '',
              debit: 0,
              credit: effectiveAmount,
              description: 'صرف سداد ($paymentMethod)',
            ),
          ],
        );
      }
    } catch (_) {}
    CloudSyncService.scheduleSync(reason: 'purchase_payment_$purchaseId');
    AppRefreshBus.notify('purchase_payment_$purchaseId');
  }
}
