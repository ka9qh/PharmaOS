import '../../../../core/database/app_database.dart';
import '../../../../core/services/shift_manager_service.dart';

abstract class CashRegisterDataSource {
  Future<List<WalletRow>> getWallets();
  Future<int> addWallet(String name);
  Future<void> deleteWallet(int id);
  
  // Fetch transactions for cash (walletId = null) or a specific wallet
  Future<List<TransactionData>> getTransactions({int? walletId, bool fullDay = false});
}

class TransactionData {
  final int id;
  final String description;
  final double amount;
  final DateTime date;
  final String type; // 'IN' or 'OUT'
  final String source;

  TransactionData({
    required this.id,
    required this.description,
    required this.amount,
    required this.date,
    required this.type,
    required this.source,
  });
}

class CashRegisterDataSourceImpl implements CashRegisterDataSource {
  final AppDatabase db;

  CashRegisterDataSourceImpl(this.db);

  @override
  Future<List<WalletRow>> getWallets() async {
    return await db.select(db.wallets).get();
  }

  @override
  Future<int> addWallet(String name) async {
    return await db.into(db.wallets).insert(
          WalletsCompanion.insert(name: name),
        );
  }

  @override
  Future<void> deleteWallet(int id) async {
    await (db.delete(db.wallets)..where((t) => t.id.equals(id))).go();
  }

  static bool _isCashMethod(String? method) {
    if (method == null) return true;
    final m = method.trim().toLowerCase();
    return m.isEmpty || m == 'نقدي' || m == 'نقد' || m == 'cash';
  }

  @override
  Future<List<TransactionData>> getTransactions({int? walletId, bool fullDay = false}) async {
    final transactions = <TransactionData>[];

    bool matchesWallet(int? wId, String? method) {
      if (walletId == null) {
        return _isCashMethod(method);
      }
      return wId == walletId;
    }

    // للصندوق النقدي:
    // - إذا كان fullDay = true: نعرض كافة حركات اليوم منذ 00:00 + الرصيد المرحّل من قبل اليوم (مطابق تماماً لمبيعات اليوم والدرج)
    // - وإلا: نبدأ من عهدة الوردية النشطة (بعد التحقق/الإصلاح التلقائي) أو آخر إغلاق فعلي ذي معنى
    DateTime? cashWindowStart;
    if (walletId == null) {
      if (fullDay) {
        final now = DateTime.now();
        final startOfToday = DateTime(now.year, now.month, now.day);
        cashWindowStart = startOfToday;
        final carriedBeforeToday = await ShiftManagerService.computeNetLedgerCash(
          db,
          until: startOfToday,
          exclusiveUntil: true,
        );
        if (carriedBeforeToday > 0.01) {
          transactions.add(TransactionData(
            id: -3,
            description: 'الرصيد النقدي المرحّل من الأيام السابقة',
            amount: carriedBeforeToday,
            date: startOfToday,
            type: 'IN',
            source: 'opening_float',
          ));
        }
      } else {
        final activeShift = await ShiftManagerService.getOrAutoResumeTodayShift() ??
            await ShiftManagerService.getActiveShift();
        if (activeShift != null) {
          cashWindowStart = activeShift.startTime;
          if (activeShift.countedOpeningCash > 0) {
            transactions.add(TransactionData(
              id: -1,
              description: 'العهدة النقدية المرحّلة/الافتتاحية للوردية #${activeShift.shiftNumber}',
              amount: activeShift.countedOpeningCash,
              date: activeShift.startTime,
              type: 'IN',
              source: 'opening_float',
            ));
          }
        } else {
          final lastClosing = await ShiftManagerService.getLastMeaningfulClosing(db);
          if (lastClosing != null) {
            cashWindowStart = lastClosing.createdAt;
            if (lastClosing.cashInDrawer > 0) {
              transactions.add(TransactionData(
                id: -2,
                description: 'رصيد إغلاق آخر وردية مسجلة (#${lastClosing.id})',
                amount: lastClosing.cashInDrawer,
                date: lastClosing.createdAt,
                type: 'IN',
                source: 'opening_float',
              ));
            }
          }
        }
      }
    }

    bool inCashWindow(DateTime dt) {
      if (cashWindowStart == null) return true;
      return !dt.isBefore(cashWindowStart);
    }

    // 1. المبيعات (IN) — تشمل completed / partially_returned / returned وتستثني الآجل والملغاة
    final sales = await db.select(db.sales).get();
    for (var s in sales) {
      if (s.status == 'cancelled' || s.status == 'void') continue;
      if (!inCashWindow(s.createdAt)) continue;
      if (matchesWallet(s.walletId, s.paymentMethod) && s.paymentMethod != 'آجل') {
        transactions.add(TransactionData(
          id: s.id,
          description: 'مبيعات فاتورة #${s.invoiceNumber}',
          amount: s.totalAmount,
          date: s.createdAt,
          type: 'IN',
          source: 'sale',
        ));
      }
    }

    // 2. تحصيلات العملاء (IN)
    final custPayments = await db.select(db.customerPayments).get();
    for (var c in custPayments) {
      if (!inCashWindow(c.createdAt)) continue;
      if (matchesWallet(c.walletId, c.paymentMethod)) {
        transactions.add(TransactionData(
          id: c.id,
          description: 'تسديد من عميل${(c.notes != null && c.notes!.isNotEmpty) ? " (${c.notes})" : ""}',
          amount: c.amount,
          date: c.createdAt,
          type: 'IN',
          source: 'customer_payment',
        ));
      }
    }

    // 3. المشتريات المباشرة ومدفوعات الموردين بدون تكرار خصم الدفعات المخصصة
    final purchases = await db.select(db.purchases).get();
    final vendorPayments = await db.select(db.vendorPayments).get();

    final inWindowVendorPayments = <VendorPaymentRow>[];
    for (var v in vendorPayments) {
      if (!inCashWindow(v.createdAt)) continue;
      if (v.paymentMethod == 'مرتجع أدوية') continue;
      if (matchesWallet(v.walletId, v.paymentMethod)) {
        inWindowVendorPayments.add(v);
        transactions.add(TransactionData(
          id: v.id,
          description: 'تسديد لمورد${(v.notes != null && v.notes!.isNotEmpty) ? " (${v.notes})" : ""}',
          amount: v.amount,
          date: v.createdAt,
          type: 'OUT',
          source: 'vendor_payment',
        ));
      }
    }

    // المشتريات المباشرة (باستثناء توريدات المخزون التلقائية وبدون تكرار احتساب الدفعات المسجلة أعلاه في vendorPayments)
    final inWindowPurchases = purchases.where((p) {
      if (!inCashWindow(p.createdAt)) return false;
      final ref = (p.supplierInvoiceRef ?? '').trim();
      if (ref.startsWith('توريد ')) return false;
      return p.paidAmount > 0 && matchesWallet(p.walletId, p.paymentMethod);
    }).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    final remainingVpBySupplier = <int, double>{};
    for (final p in inWindowPurchases) {
      remainingVpBySupplier.putIfAbsent(p.supplierId, () {
        return inWindowVendorPayments
            .where((v) => v.supplierId == p.supplierId && !v.createdAt.isBefore(p.createdAt))
            .fold<double>(0.0, (s, v) => s + v.amount);
      });
    }

    for (final p in inWindowPurchases) {
      final allocatedLater = remainingVpBySupplier[p.supplierId] ?? 0.0;
      double upfrontPaid = p.paidAmount;
      if (allocatedLater > 0) {
        final absorbed = allocatedLater < upfrontPaid ? allocatedLater : upfrontPaid;
        upfrontPaid -= absorbed;
        remainingVpBySupplier[p.supplierId] = allocatedLater - absorbed;
      }
      if (upfrontPaid > 0.01) {
        transactions.add(TransactionData(
          id: p.id,
          description: 'مشتريات مباشرة #${p.purchaseNumber}',
          amount: upfrontPaid,
          date: p.createdAt,
          type: 'OUT',
          source: 'purchase',
        ));
      }
    }

    // 5. المصروفات (OUT) — استثناء قيد تسوية عجز الافتتاح حتى لا يُخصم من العهدة المعدودة مرتين
    final expenses = await db.select(db.expenses).get();
    for (var e in expenses) {
      if (!inCashWindow(e.createdAt)) continue;
      if (walletId == null && e.category == 'فوارق وتسويات افتتاحية') continue;
      if (matchesWallet(e.walletId, e.paymentMethod)) {
        transactions.add(TransactionData(
          id: e.id,
          description: 'مصروف: ${e.category}${(e.notes != null && e.notes!.isNotEmpty) ? " (${e.notes})" : ""}',
          amount: e.amount,
          date: e.createdAt,
          type: 'OUT',
          source: 'expense',
        ));
      }
    }

    // 6. المرتجعات (الاسترداد الفعلي فقط)
    final returnsList = await db.select(db.returns).get();
    for (var r in returnsList) {
      if (!inCashWindow(r.createdAt)) continue;
      if (r.settlementMethod != 'refund' && r.settlementMethod != 'نقدي') continue;
      if (matchesWallet(r.walletId, r.paymentMethod)) {
        if (r.saleId != null) {
          transactions.add(TransactionData(
            id: r.id,
            description: 'استرداد لمرتجع مبيعات (سند #${r.id})',
            amount: r.totalAmount,
            date: r.createdAt,
            type: 'OUT',
            source: 'return',
          ));
        } else if (r.purchaseId != null) {
          transactions.add(TransactionData(
            id: r.id,
            description: 'استرداد لمرتجع مشتريات (سند #${r.id})',
            amount: r.totalAmount,
            date: r.createdAt,
            type: 'IN',
            source: 'return',
          ));
        }
      }
    }

    // 7. مرتجعات الموردين المستردة نقداً من جدول purchaseReturns
    if (walletId == null) {
      final prRows = await db.select(db.purchaseReturns).get();
      for (var pr in prRows) {
        if (!inCashWindow(pr.createdAt)) continue;
        if (_isCashMethod(pr.paymentMethod)) {
          transactions.add(TransactionData(
            id: pr.id,
            description: 'مرتجع مورد نقدي #${pr.referenceNumber}',
            amount: pr.totalAmount,
            date: pr.createdAt,
            type: 'IN',
            source: 'return',
          ));
        }
      }
    }

    transactions.sort((a, b) => b.date.compareTo(a.date));
    return transactions;
  }
}
