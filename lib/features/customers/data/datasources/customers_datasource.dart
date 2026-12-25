import 'package:drift/drift.dart';
import '../../../../core/database/app_database.dart';
import '../../../accounting/domain/repositories/general_ledger_repository.dart';
import '../../../accounting/domain/entities/accounting_entities.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../../core/services/app_refresh_bus.dart';

class CustomerCreditTotals {
  final int customerId;
  final double totalCredit;
  const CustomerCreditTotals({required this.customerId, required this.totalCredit});
}

abstract class CustomersDataSource {
  Future<List<CustomerRow>> getAll();
  Future<CustomerRow> create({required String name, String? phone, String? notes});
  Future<List<CustomerCreditTotals>> getCreditTotalsPerCustomer();
  Future<Map<int, double>> getPaymentTotalsPerCustomer();
  Future<void> recordPayment({
    required int customerId,
    required double amount,
    String? notes,
    int? recordedBy,
  });
  Future<List<TransactionRawData>> getCustomerTransactions(int customerId);
  Future<CustomerRow?> getCustomer(int id);
}

class TransactionRawData {
  final DateTime date;
  final String description;
  final double amount;
  final String type;
  final String details;
  const TransactionRawData({
    required this.date,
    required this.description,
    required this.amount,
    required this.type,
    required this.details,
  });
}

class CustomersDataSourceImpl implements CustomersDataSource {
  final AppDatabase _db;
  final GeneralLedgerRepository _glRepo;
  CustomersDataSourceImpl(this._db, this._glRepo);

  @override
  Future<List<CustomerRow>> getAll() {
    return (_db.select(_db.customers)..orderBy([(c) => OrderingTerm.asc(c.name)])).get();
  }

  @override
  Future<CustomerRow> create({required String name, String? phone, String? notes}) async {
    final id = await _db.into(_db.customers).insert(
          CustomersCompanion.insert(name: name.trim(), phone: Value(phone), notes: Value(notes)),
        );
    CloudSyncService.scheduleSync(reason: 'customer_create_$id');
    return (_db.select(_db.customers)..where((c) => c.id.equals(id))).getSingle();
  }

  @override
  Future<List<CustomerCreditTotals>> getCreditTotalsPerCustomer() async {
    // المبيعات الآجلة مطروحاً منها مرتجعات تلك المبيعات الآجلة + الديون والأرصدة القديمة الموحّدة (legacy_balances)
    final Map<int, double> totalsByCustomer = {};

    final rows = await _db.customSelect(
      'SELECT s.customer_id AS customer_id, '
      'SUM(s.total_amount) - IFNULL(('
      '  SELECT SUM(r.total_amount) FROM returns r '
      '  JOIN sales rs ON rs.id = r.sale_id '
      "  WHERE rs.customer_id = s.customer_id AND rs.payment_method = 'آجل'"
      '), 0) AS total_credit '
      'FROM sales s '
      "WHERE s.payment_method = 'آجل' AND s.customer_id IS NOT NULL "
      "  AND s.status NOT IN ('cancelled', 'void') "
      'GROUP BY s.customer_id',
      readsFrom: {_db.sales, _db.returns},
    ).get();

    for (final row in rows) {
      final cid = row.read<int>('customer_id');
      final val = row.read<double>('total_credit');
      totalsByCustomer[cid] = (totalsByCustomer[cid] ?? 0.0) + val;
    }

    // دمج الديون والأرصدة الافتتاحية القديمة للعملاء ضمن مصدر الحقيقة الواحد
    try {
      final legacyRows = await _db.customSelect(
        'SELECT party_id AS customer_id, '
        "COALESCE(SUM(CASE WHEN direction = 'debit_receivable' THEN base_amount ELSE -base_amount END), 0.0) AS legacy_net "
        "FROM legacy_balances WHERE party_type = 'customer' GROUP BY party_id;",
      ).get();
      for (final r in legacyRows) {
        final cid = r.read<int>('customer_id');
        final net = (r.data['legacy_net'] as num?)?.toDouble() ?? 0.0;
        totalsByCustomer[cid] = (totalsByCustomer[cid] ?? 0.0) + net;
      }
    } catch (_) {}

    return totalsByCustomer.entries
        .map((e) => CustomerCreditTotals(
              customerId: e.key,
              totalCredit: e.value,
            ))
        .toList();
  }

  @override
  Future<Map<int, double>> getPaymentTotalsPerCustomer() async {
    final rows = await _db.customSelect(
      'SELECT customer_id, SUM(amount) AS total_paid FROM customer_payments GROUP BY customer_id',
      readsFrom: {_db.customerPayments},
    ).get();

    return {for (final row in rows) row.read<int>('customer_id'): row.read<double>('total_paid')};
  }

  @override
  Future<void> recordPayment({
    required int customerId,
    required double amount,
    String? notes,
    int? recordedBy,
  }) async {
    if (amount <= 0) {
      throw Exception('لا يمكن تسديد مبلغ سالب أو صفر');
    }

    // التحقق المحاسبي الصارم (أونكس): منع التحصيل على حساب مسدّد بالكامل أو تجاوز صافي الدين المتبقي
    final credits = await getCreditTotalsPerCustomer();
    final payments = await getPaymentTotalsPerCustomer();
    final totalOwed = credits
        .where((c) => c.customerId == customerId)
        .fold<double>(0.0, (s, c) => s + c.totalCredit);
    final totalPaid = payments[customerId] ?? 0.0;
    final remaining = double.parse((totalOwed - totalPaid).toStringAsFixed(2));
    if (remaining <= 0.01) {
      throw Exception('حساب العميل مسدّد بالكامل بالفعل (الرصيد المتبقي 0 ر.ي) — لا يمكن تسجيل تحصيل إضافي.');
    }
    if (amount > remaining + 0.01) {
      throw Exception(
        'مرفوض محاسبياً: مبلغ التحصيل (${amount.toStringAsFixed(0)} ر.ي) أكبر من صافي الدين المتبقي على العميل (${remaining.toStringAsFixed(0)} ر.ي).',
      );
    }

    await _db.transaction(() async {
      final paymentId = await _db.into(_db.customerPayments).insert(
            CustomerPaymentsCompanion.insert(
              customerId: customerId,
              amount: amount,
              notes: Value(notes),
              recordedBy: Value(recordedBy),
            ),
          );

      final cashAccId = await _glRepo.getAccountIdByCode('1101');
      final arAccId = await _glRepo.getAccountIdByCode('1103');
      
      if (cashAccId != null && arAccId != null) {
        await _glRepo.postJournalEntry(
          referenceNumber: 'C-PAY-$paymentId',
          date: DateTime.now(),
          description: 'تسديد دفعة من العميل $customerId',
          source: 'CustomerPayment',
          sourceId: paymentId,
          createdBy: recordedBy ?? 1,
          lines: [
            JournalEntryLineEntity(
              id: 0, journalEntryId: 0, accountId: cashAccId, accountName: '',
              debit: amount, credit: 0, description: 'قبض نقدية للصندوق',
            ),
            JournalEntryLineEntity(
              id: 0, journalEntryId: 0, accountId: arAccId, accountName: '',
              debit: 0, credit: amount, description: 'تخفيض مديونية العميل',
            ),
          ],
        );
      }
    });
    CloudSyncService.scheduleSync(reason: 'customer_payment_$customerId');
    AppRefreshBus.notify('customer_payment_$customerId');
  }

  @override
  Future<CustomerRow?> getCustomer(int id) async {
    return (_db.select(_db.customers)..where((c) => c.id.equals(id))).getSingleOrNull();
  }

  @override
  Future<List<TransactionRawData>> getCustomerTransactions(int customerId) async {
    final transactions = <TransactionRawData>[];

    // 1. مبيعات آجلة (Sales)
    final salesQuery = _db.select(_db.sales).join([
      leftOuterJoin(_db.saleItems, _db.saleItems.saleId.equalsExp(_db.sales.id)),
      leftOuterJoin(_db.medicines, _db.medicines.id.equalsExp(_db.saleItems.medicineId)),
    ])..where(_db.sales.customerId.equals(customerId));

    final salesRows = await salesQuery.get();
    
    // Group items by sale
    final Map<int, List<String>> saleItemsMap = {};
    final Map<int, SaleRow> saleInfoMap = {};
    
    for (var row in salesRows) {
      final sale = row.readTable(_db.sales);
      saleInfoMap[sale.id] = sale;
      
      final medicine = row.readTableOrNull(_db.medicines);
      final item = row.readTableOrNull(_db.saleItems);
      if (medicine != null && item != null) {
        saleItemsMap.putIfAbsent(sale.id, () => []).add('${medicine.nameAr} (${item.quantity})');
      }
    }

    final creditSaleIds = <int>[];
    for (var sale in saleInfoMap.values) {
      // فقط المبيعات الآجلة تُعتبر دين على العميل
      if (sale.paymentMethod == 'آجل') {
        creditSaleIds.add(sale.id);
        transactions.add(TransactionRawData(
          date: sale.createdAt,
          description: 'فاتورة مبيعات #${sale.invoiceNumber}',
          amount: sale.totalAmount,
          type: 'SALE',
          details: saleItemsMap[sale.id]?.join('، ') ?? 'بدون تفاصيل',
        ));
      }
    }

    // مرتجعات المبيعات الآجلة تخفض مديونية العميل
    if (creditSaleIds.isNotEmpty) {
      final creditReturns = await (_db.select(_db.returns)
            ..where((r) => r.saleId.isIn(creditSaleIds)))
          .get();
      for (final r in creditReturns) {
        transactions.add(TransactionRawData(
          date: r.createdAt,
          description: 'مرتجع مبيعات آجل (سند #${r.id})',
          amount: r.totalAmount,
          type: 'PAYMENT',
          details: r.reason ?? 'تخفيض مديونية لمرتجع عميل',
        ));
      }
    }

    // 2. دفعات العميل (Payments)
    final payments = await (_db.select(_db.customerPayments)..where((p) => p.customerId.equals(customerId))).get();
    for (var p in payments) {
      transactions.add(TransactionRawData(
        date: p.createdAt,
        description: 'دفعة تسديد',
        amount: p.amount,
        type: 'PAYMENT',
        details: p.notes ?? 'لا يوجد ملاحظات',
      ));
    }

    // Sort by date (oldest to newest for statement)
    transactions.sort((a, b) => a.date.compareTo(b.date));
    return transactions;
  }
}
