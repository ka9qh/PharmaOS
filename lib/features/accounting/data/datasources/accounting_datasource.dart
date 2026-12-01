import 'package:drift/drift.dart';
import '../../../../core/database/app_database.dart';
import '../../domain/entities/accounting_entities.dart';
import '../../domain/repositories/general_ledger_repository.dart';
import '../../../../core/services/cloud_sync_service.dart';

class SupplierPurchaseTotals {
  final int supplierId;
  final double totalPurchased;
  final double totalPaidAtPurchase;
  const SupplierPurchaseTotals({
    required this.supplierId,
    required this.totalPurchased,
    required this.totalPaidAtPurchase,
  });
}

abstract class AccountingDataSource {
  Future<List<SupplierPurchaseTotals>> getPurchaseTotalsPerSupplier();
  Future<Map<int, double>> getVendorPaymentTotalsPerSupplier();
  Future<VendorPaymentRow> recordVendorPayment({
    required int supplierId,
    required double amount,
    String paymentMethod = 'نقدي',
    int? walletId,
    String? notes,
    int? recordedBy,
  });
}

class AccountingDataSourceImpl implements AccountingDataSource {
  final AppDatabase _db;
  final GeneralLedgerRepository? _glRepo;
  AccountingDataSourceImpl(this._db, [this._glRepo]);

  @override
  Future<List<SupplierPurchaseTotals>> getPurchaseTotalsPerSupplier() async {
    final rows = await _db.customSelect(
      'SELECT supplier_id, SUM(total_amount) AS total_purchased, '
      'SUM(paid_amount) AS total_paid_at_purchase '
      'FROM purchases GROUP BY supplier_id',
      readsFrom: {_db.purchases},
    ).get();

    return rows
        .map((row) => SupplierPurchaseTotals(
              supplierId: row.read<int>('supplier_id'),
              totalPurchased: row.read<double>('total_purchased'),
              totalPaidAtPurchase: row.read<double>('total_paid_at_purchase'),
            ))
        .toList();
  }

  @override
  Future<Map<int, double>> getVendorPaymentTotalsPerSupplier() async {
    final rows = await _db.customSelect(
      'SELECT supplier_id, SUM(amount) AS total_paid '
      'FROM vendor_payments GROUP BY supplier_id',
      readsFrom: {_db.vendorPayments},
    ).get();

    return {
      for (final row in rows) row.read<int>('supplier_id'): row.read<double>('total_paid'),
    };
  }

  @override
  Future<VendorPaymentRow> recordVendorPayment({
    required int supplierId,
    required double amount,
    String paymentMethod = 'نقدي',
    int? walletId,
    String? notes,
    int? recordedBy,
  }) async {
    if (amount <= 0) {
      throw Exception('المبلغ يجب أن يكون أكبر من صفر');
    }

    final paymentId = await _db.transaction(() async {
      final pid = await _db.into(_db.vendorPayments).insert(
            VendorPaymentsCompanion.insert(
              supplierId: supplierId,
              amount: amount,
              paymentMethod: Value(paymentMethod),
              walletId: Value(walletId),
              notes: Value(notes),
              recordedBy: Value(recordedBy),
            ),
          );

      var remainingToAllocate = amount;
      final unpaidPurchases = await (_db.select(_db.purchases)
            ..where((p) => p.supplierId.equals(supplierId) & p.paidAmount.isSmallerThan(p.totalAmount))
            ..orderBy([(p) => OrderingTerm.asc(p.createdAt)]))
          .get();

      for (final purchase in unpaidPurchases) {
        if (remainingToAllocate <= 0) break;
        final unpaidBalance = purchase.totalAmount - purchase.paidAmount;
        final payForThisInvoice = remainingToAllocate < unpaidBalance ? remainingToAllocate : unpaidBalance;
        await (_db.update(_db.purchases)..where((p) => p.id.equals(purchase.id))).write(
          PurchasesCompanion(
            paidAmount: Value(purchase.paidAmount + payForThisInvoice),
          ),
        );
        remainingToAllocate -= payForThisInvoice;
      }

      return pid;
    });

    if (_glRepo != null) {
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
        final apAccId = await _glRepo.getAccountIdByCode('2101-$supplierId') ??
            await _glRepo.getAccountIdByCode('2101');

        if (creditAccId != null && apAccId != null) {
          await _glRepo.postJournalEntry(
            referenceNumber: 'V-PAY-$paymentId',
            date: DateTime.now(),
            description: 'سداد دفعة للمورد $supplierId',
            source: 'VendorPayment',
            sourceId: paymentId,
            createdBy: recordedBy ?? 1,
            lines: [
              JournalEntryLineEntity(
                id: 0,
                journalEntryId: 0,
                accountId: apAccId,
                accountName: '',
                debit: amount,
                credit: 0,
                description: 'تخفيض مديونية المورد',
              ),
              JournalEntryLineEntity(
                id: 0,
                journalEntryId: 0,
                accountId: creditAccId,
                accountName: '',
                debit: 0,
                credit: amount,
                description: 'صرف سداد ($paymentMethod)',
              ),
            ],
          );
        }
      } catch (_) {}
    }

    CloudSyncService.scheduleSync(reason: 'vendor_payment_$supplierId');
    return (_db.select(_db.vendorPayments)..where((v) => v.id.equals(paymentId))).getSingle();
  }
}
