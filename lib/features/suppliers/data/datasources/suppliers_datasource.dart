import 'package:drift/drift.dart';
import '../../../../core/database/app_database.dart';
import '../../../accounting/domain/repositories/general_ledger_repository.dart';
import '../../../accounting/domain/entities/accounting_entities.dart';

abstract class SuppliersDataSource {
  Future<List<SupplierRow>> getAll();
  Future<SupplierRow> create({
    required String name,
    String? contactInfo,
    String? notes,
  });
  Future<void> update(int id, String newName);
  Future<void> archive(int id);
  Future<List<Map<String, dynamic>>> getPharmacyDebts();
  Future<void> recordVendorPayment({
    required int supplierId,
    required double amount,
    required String paymentMethod,
    String? notes,
  });
  
  Future<List<PurchaseRow>> getSupplierPurchases(int supplierId);
  Future<List<MedicineRow>> getSupplierMedicines(int supplierId);
}

class SuppliersDataSourceImpl implements SuppliersDataSource {
  final AppDatabase _db;
  final GeneralLedgerRepository _glRepo;
  SuppliersDataSourceImpl(this._db, this._glRepo);

  @override
  Future<List<SupplierRow>> getAll() {
    return (_db.select(_db.suppliers)
          ..where((s) => s.isActive.equals(true))
          ..orderBy([(s) => OrderingTerm.asc(s.name)]))
        .get();
  }

  @override
  Future<SupplierRow> create({
    required String name,
    String? contactInfo,
    String? notes,
  }) async {
    final id = await _db.into(_db.suppliers).insert(
          SuppliersCompanion.insert(
            name: name.trim(),
            contactInfo: Value(contactInfo),
            notes: Value(notes),
          ),
        );
        
    // Sync with General Ledger: Create a specific sub-account for this supplier under '2101'
    try {
      final parentApId = await _glRepo.getAccountIdByCode('2101');
      if (parentApId != null) {
        await _glRepo.addAccount(
          code: '2101-$id',
          name: 'مورد: ${name.trim()}',
          type: 'Liability',
          parentId: parentApId,
        );
      }
    } catch (e) {
      print('Error creating GL account for supplier $id: $e');
    }

    return (_db.select(_db.suppliers)..where((s) => s.id.equals(id))).getSingle();
  }

  @override
  Future<void> update(int id, String newName) async {
    await (_db.update(_db.suppliers)..where((s) => s.id.equals(id))).write(
      SuppliersCompanion(name: Value(newName.trim())),
    );
  }

  @override
  Future<void> archive(int id) async {
    await (_db.update(_db.suppliers)..where((s) => s.id.equals(id))).write(
      const SuppliersCompanion(isActive: Value(false)),
    );
  }

  @override
  Future<List<Map<String, dynamic>>> getPharmacyDebts() async {
    final debts = <int, Map<String, dynamic>>{};

    final allSuppliers = await _db.select(_db.suppliers).get();
    final supNames = {for (final s in allSuppliers) s.id: s.name};

    Map<String, dynamic> ensureEntry(int sid, String name) {
      return debts.putIfAbsent(
        sid,
        () => {
          'supplierId': sid,
          'supplierName': name,
          'totalAmountOwed': 0.0,
          'totalAmountPaid': 0.0,
          'remainingDebt': 0.0,
        },
      );
    }

    // 1. فواتير المشتريات
    final purchases = await _db.select(_db.purchases).get();
    final payments = await _db.select(_db.vendorPayments).get();

    for (final p in purchases) {
      final entry = ensureEntry(p.supplierId, supNames[p.supplierId] ?? 'مورد #${p.supplierId}');
      entry['totalAmountOwed'] = (entry['totalAmountOwed'] as double) + p.totalAmount;
      entry['totalAmountPaid'] = (entry['totalAmountPaid'] as double) + p.paidAmount;
    }

    // 2. الديون القديمة وكشوفات الحساب المستوردة (legacy_balances)
    try {
      final legRows = await _db.customSelect(
        'SELECT party_id, party_name, direction, base_amount FROM legacy_balances WHERE party_type = \'supplier\';',
      ).get();
      for (final r in legRows) {
        final sid = r.read<int>('party_id');
        final name = supNames[sid] ?? r.readNullable<String>('party_name') ?? 'مورد #$sid';
        final entry = ensureEntry(sid, name);
        final amt = (r.data['base_amount'] as num?)?.toDouble() ?? 0.0;
        if (r.read<String>('direction') == 'credit_payable') {
          entry['totalAmountOwed'] = (entry['totalAmountOwed'] as double) + amt;
        } else {
          entry['totalAmountPaid'] = (entry['totalAmountPaid'] as double) + amt;
        }
      }
    } catch (_) {}

    // 3. خصم مرتجعات الموردين (supplier_returns + purchase_returns) ليتطابق مع الحساب الموحّد
    try {
      final srRows = await _db.customSelect(
        "SELECT supplier_id, settlement_method, "
        "CASE WHEN currency_code = 'YER_OLD' THEN total_amount ELSE total_amount * exchange_rate END AS base_amt, "
        "CASE WHEN currency_code = 'YER_OLD' THEN COALESCE(replacement_total, 0) ELSE COALESCE(replacement_total, 0) * exchange_rate END AS base_rep "
        "FROM supplier_returns;",
      ).get();
      for (final r in srRows) {
        final sid = r.read<int>('supplier_id');
        final method = r.readNullable<String>('settlement_method') ?? 'deduct_balance';
        final amt = (r.data['base_amt'] as num?)?.toDouble() ?? 0.0;
        final rep = (r.data['base_rep'] as num?)?.toDouble() ?? 0.0;
        if (debts.containsKey(sid)) {
          if (method == 'deduct_balance') {
            debts[sid]!['totalAmountPaid'] = (debts[sid]!['totalAmountPaid'] as double) + amt;
          } else if (method == 'replace_same_item' || method == 'replace_other_item' || method == 'replacement') {
            final diff = rep - amt;
            if (diff < 0) {
              debts[sid]!['totalAmountPaid'] = (debts[sid]!['totalAmountPaid'] as double) + diff.abs();
            } else if (diff > 0) {
              debts[sid]!['totalPurchases'] = (debts[sid]!['totalPurchases'] as double) + diff;
            }
          }
        }
      }
    } catch (_) {}

    try {
      final prRows = await _db.select(_db.purchaseReturns).get();
      for (final pr in prRows) {
        if (debts.containsKey(pr.supplierId)) {
          debts[pr.supplierId]!['totalAmountPaid'] = (debts[pr.supplierId]!['totalAmountPaid'] as double) + pr.totalAmount;
        }
      }
    } catch (_) {}

    // 4. سندات التسديد المستقلة غير الموزعة على فواتير مشتريات
    for (final sid in debts.keys.toList()) {
      final supPurchases = purchases.where((p) => p.supplierId == sid).toList();
      final supPayments = payments.where((v) => v.supplierId == sid).toList();
      final paidOnPurchases = supPurchases.fold<double>(0.0, (s, p) => s + p.paidAmount);
      final vpTotal = supPayments.fold<double>(0.0, (s, v) => s + v.amount);
      final extraVp = (vpTotal - paidOnPurchases).clamp(0.0, double.infinity);
      if (extraVp > 0) {
        debts[sid]!['totalAmountPaid'] = (debts[sid]!['totalAmountPaid'] as double) + extraVp;
      }
      debts[sid]!['remainingDebt'] =
          (debts[sid]!['totalAmountOwed'] as double) - (debts[sid]!['totalAmountPaid'] as double);
    }

    // إرجاع الموردين الذين عليهم رصيد مستحق فعلي فقط
    return debts.values.where((d) => (d['remainingDebt'] as double) > 0.01).toList();
  }

  @override
  Future<void> recordVendorPayment({
    required int supplierId,
    required double amount,
    required String paymentMethod,
    String? notes,
  }) async {
    if (amount <= 0) {
      throw Exception('لا يمكن تسديد مبلغ سالب أو صفر');
    }

    final paymentId = await _db.transaction(() async {
      final pid = await _db.into(_db.vendorPayments).insert(
        VendorPaymentsCompanion.insert(
          supplierId: supplierId,
          amount: amount,
          paymentMethod: Value(paymentMethod),
          notes: Value(notes),
          createdAt: Value(DateTime.now()),
        ),
      );

      // توزيع المبلغ المسدد على فواتير الشراء غير المسددة بالكامل لهذا المورد (FIFO)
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

    // القيود المحاسبية
    try {
      final isGoodsReturn = paymentMethod == 'مرتجع أدوية';
      final isElectronic = paymentMethod == 'محفظة إلكترونية' ||
          paymentMethod == 'محفظة' ||
          paymentMethod == 'تحويل بنكي';
      final creditAccCode = isGoodsReturn ? '1102' : (isElectronic ? '1104' : '1101');
      var creditAccId = await _glRepo.getAccountIdByCode(creditAccCode);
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
      final apAccId = await _glRepo.getAccountIdByCode('2101-$supplierId') ?? await _glRepo.getAccountIdByCode('2101');
      
      if (creditAccId != null && apAccId != null) {
        await _glRepo.postJournalEntry(
          referenceNumber: 'V-PAY-$paymentId',
          date: DateTime.now(),
          description: isGoodsReturn ? 'خصم مديونية المورد مقابل مرتجع بضاعة وأدوية' : 'سداد دفعة للمورد $supplierId',
          source: 'VendorPayment',
          sourceId: paymentId,
          createdBy: 1,
          lines: [
            JournalEntryLineEntity(
              id: 0, journalEntryId: 0, accountId: apAccId, accountName: '',
              debit: amount, credit: 0, description: 'تخفيض مديونية المورد',
            ),
            JournalEntryLineEntity(
              id: 0, journalEntryId: 0, accountId: creditAccId, accountName: '',
              debit: 0, credit: amount, description: isGoodsReturn ? 'إخراج بضاعة وأدوية مرتجعة للمورد' : 'صرف لسداد المورد',
            ),
          ],
        );
      }
    } catch (e) {
      print('Error posting vendor payment journal entry: $e');
    }
  }

  @override
  Future<List<PurchaseRow>> getSupplierPurchases(int supplierId) {
    return (_db.select(_db.purchases)
          ..where((p) => p.supplierId.equals(supplierId))
          ..orderBy([(p) => OrderingTerm.desc(p.createdAt)]))
        .get();
  }

  @override
  Future<List<MedicineRow>> getSupplierMedicines(int supplierId) async {
    final query = _db.select(_db.medicines).join([
      innerJoin(
        _db.purchaseItems,
        _db.purchaseItems.medicineId.equalsExp(_db.medicines.id),
      ),
      innerJoin(
        _db.purchases,
        _db.purchases.id.equalsExp(_db.purchaseItems.purchaseId),
      ),
    ])
      ..where(_db.purchases.supplierId.equals(supplierId));

    final rows = await query.get();
    
    // Use a Set or Map to keep only unique medicines
    final uniqueMedicines = <int, MedicineRow>{};
    for (final row in rows) {
      final med = row.readTable(_db.medicines);
      uniqueMedicines[med.id] = med;
    }
    
    return uniqueMedicines.values.toList();
  }
}
