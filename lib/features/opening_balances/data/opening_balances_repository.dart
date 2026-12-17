// مستودع الأرصدة والديون القديمة + أسعار الصرف + مطابقة الجرد وضمار المحل (رأس المال) - PharmaOS
// قواعد محاسبية صارمة:
// 1. الديون القديمة (legacy_balances) لا تؤثر إطلاقاً على المخزون ولا على الصندوق النقدي (Cash 1101).
// 2. فارق المطابقة يرحَّل حصراً إلى حساب ضمار المحل / حقوق الملكية (owner_capital_entries + 3101) ومنفصل كلياً عن الصندوق.

import 'package:drift/drift.dart' as drift;
import '../../../core/database/app_database.dart';
import '../../../core/services/app_refresh_bus.dart';
import '../../../core/services/cloud_sync_service.dart';
import '../../accounting/domain/entities/accounting_entities.dart';
import '../../accounting/domain/repositories/general_ledger_repository.dart';

class ExchangeRateEntity {
  final String code; // YER_OLD | YER_NEW | SAR | USD
  final String nameAr;
  final String symbol;
  final double rateToBase;
  final bool isBase;
  final DateTime updatedAt;

  const ExchangeRateEntity({
    required this.code,
    required this.nameAr,
    required this.symbol,
    required this.rateToBase,
    required this.isBase,
    required this.updatedAt,
  });
}

class LegacyBalanceEntity {
  final int id;
  final String partyType; // 'customer' | 'supplier'
  final int partyId;
  final String partyName;
  final String? invoiceNumber; // NULLABLE للموردين
  final String direction; // 'debit_receivable' | 'credit_payable'
  final double amount;
  final String currencyCode;
  final double exchangeRate;
  final double baseAmount;
  final String docDate;
  final String docType;
  final String? referenceNo;
  final String? notes;
  final bool isPostedToOpening;
  final String? attachmentImagePath;
  final int? archivedDocumentId;
  final DateTime createdAt;

  const LegacyBalanceEntity({
    required this.id,
    required this.partyType,
    required this.partyId,
    required this.partyName,
    this.invoiceNumber,
    required this.direction,
    required this.amount,
    required this.currencyCode,
    required this.exchangeRate,
    required this.baseAmount,
    required this.docDate,
    this.docType = 'opening_balance',
    this.referenceNo,
    this.notes,
    this.isPostedToOpening = false,
    this.attachmentImagePath,
    this.archivedDocumentId,
    required this.createdAt,
  });
}

class OwnerCapitalEntryEntity {
  final int id;
  final String entryType; // 'opening_capital' | 'capital_addition' | 'capital_withdrawal' | 'opening_deficit'
  final double inventoryTotal;
  final double receivablesTotal;
  final double payablesTotal;
  final double openingCash;
  final double netCapital;
  final String currencyCode;
  final String? notes;
  final DateTime createdAt;

  const OwnerCapitalEntryEntity({
    required this.id,
    required this.entryType,
    required this.inventoryTotal,
    required this.receivablesTotal,
    required this.payablesTotal,
    required this.openingCash,
    required this.netCapital,
    required this.currencyCode,
    this.notes,
    required this.createdAt,
  });
}

class CapitalReconciliationSnapshot {
  final double inventoryTotal;
  final String inventorySourceLabel;
  final double customerReceivablesTotal; // ديون العملاء لنا (مدين)
  final double customerCreditsTotal; // أرصدة العملاء الدائنة (له عندنا)
  final double supplierPayablesTotal; // ديون الموردين علينا (دائن)
  final double openingCash;

  const CapitalReconciliationSnapshot({
    required this.inventoryTotal,
    required this.inventorySourceLabel,
    required this.customerReceivablesTotal,
    required this.customerCreditsTotal,
    required this.supplierPayablesTotal,
    required this.openingCash,
  });

  /// المعادلة المحاسبية الدقيقة لضمار المحل (رأس المال):
  /// صافي ضمار المحل = (إجمالي الجرد المعتمد + ديون العملاء لنا + النقدية الافتتاحية) - (ديون الموردين علينا + أرصدة العملاء الدائنة)
  double get netCapital =>
      (inventoryTotal + customerReceivablesTotal + openingCash) -
      (supplierPayablesTotal + customerCreditsTotal);
}

class PartyDebtSummaryEntity {
  final String partyType; // 'supplier' | 'customer'
  final int partyId;
  final String partyName;
  final String? phone;
  final int legacyLinesCount;
  final double legacyDebits; // مدين من كشف/أرصدة سابقة
  final double legacyCredits; // دائن من كشف/أرصدة سابقة
  final double invoicesTotal; // فواتير مشتريات (مورد) أو مبيعات آجل (عميل)
  final double returnsTotal; // مرتجعات
  final double vouchersPaidTotal; // سندات صرف للمورد أو سندات قبض من العميل
  final double remainingBalance; // صافي الدين المتبقي الفعلي الآن (موجب = علينا للمورد أو لنا عند العميل)
  final String? latestAttachmentPath;
  final String lastDocDate;

  const PartyDebtSummaryEntity({
    required this.partyType,
    required this.partyId,
    required this.partyName,
    this.phone,
    required this.legacyLinesCount,
    required this.legacyDebits,
    required this.legacyCredits,
    required this.invoicesTotal,
    required this.returnsTotal,
    required this.vouchersPaidTotal,
    required this.remainingBalance,
    this.latestAttachmentPath,
    required this.lastDocDate,
  });

  double get totalCharges => partyType == 'supplier' ? (legacyCredits + invoicesTotal) : (legacyDebits + invoicesTotal);
  double get totalCreditsAndPayments => partyType == 'supplier'
      ? (legacyDebits + returnsTotal + vouchersPaidTotal)
      : (legacyCredits + returnsTotal + vouchersPaidTotal);
}

class FullStatementLineEntity {
  final String docDate;
  final String docType;
  final String docNumber;
  final String referenceNo;
  final String description;
  final double debit;
  final double credit;
  final double runningBalance;
  final String source; // 'legacy' | 'purchase' | 'sale' | 'payment' | 'return'
  final String? attachmentImagePath;
  final int? legacyId;

  const FullStatementLineEntity({
    required this.docDate,
    required this.docType,
    required this.docNumber,
    required this.referenceNo,
    required this.description,
    required this.debit,
    required this.credit,
    required this.runningBalance,
    required this.source,
    this.attachmentImagePath,
    this.legacyId,
  });
}

class DebtSettlementReceipt {
  final int paymentId;
  final String voucherNumber;
  final String partyType;
  final int partyId;
  final String partyName;
  final double paidAmount;
  final double previousBalance;
  final double newRemainingBalance;
  final String paymentMethod;
  final DateTime date;
  final String notes;

  const DebtSettlementReceipt({
    required this.paymentId,
    required this.voucherNumber,
    required this.partyType,
    required this.partyId,
    required this.partyName,
    required this.paidAmount,
    required this.previousBalance,
    required this.newRemainingBalance,
    required this.paymentMethod,
    required this.date,
    required this.notes,
  });
}

class OpeningBalancesRepository {
  final AppDatabase _db;
  final GeneralLedgerRepository _glRepo;

  OpeningBalancesRepository(this._db, this._glRepo);

  // ==================== أسعار الصرف وتعدد العملات ====================

  Future<List<ExchangeRateEntity>> getExchangeRates() async {
    final rows = await _db.customSelect(
      'SELECT * FROM exchange_rates ORDER BY is_base DESC, code ASC;',
    ).get();
    return rows.map((r) {
      final ts = r.read<int>('updated_at');
      return ExchangeRateEntity(
        code: r.read<String>('code'),
        nameAr: r.read<String>('name_ar'),
        symbol: r.read<String>('symbol'),
        rateToBase: (r.data['rate_to_base'] as num?)?.toDouble() ?? 1.0,
        isBase: r.read<int>('is_base') == 1,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(ts * 1000),
      );
    }).toList();
  }

  Future<void> updateExchangeRate(String code, double newRate) async {
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _db.customStatement(
      'UPDATE exchange_rates SET rate_to_base = ?, updated_at = ? WHERE code = ?;',
      [newRate, nowTs, code],
    );
  }

  Future<double> getRateForCurrency(String code) async {
    final row = await _db.customSelect(
      'SELECT rate_to_base FROM exchange_rates WHERE code = ? LIMIT 1;',
      variables: [drift.Variable.withString(code)],
    ).getSingleOrNull();
    return (row?.data['rate_to_base'] as num?)?.toDouble() ?? 1.0;
  }

  // ==================== الديون القديمة والفواتير السابقة بدون أصناف ====================

  /// إدراج رصيد/فاتورة سابقة بدون أصناف — معزولة 100% عن المخزون والصندوق النقدي
  Future<int> addLegacyBalance({
    required String partyType, // 'customer' | 'supplier'
    required int partyId,
    required String partyName,
    String? invoiceNumber,
    required String direction, // 'debit_receivable' | 'credit_payable'
    required double amount,
    required String currencyCode,
    double? exchangeRate,
    required String docDate,
    String docType = 'opening_balance',
    String? referenceNo,
    String? notes,
    String? attachmentImagePath,
    int? archivedDocumentId,
  }) async {
    final rate = exchangeRate ?? await getRateForCurrency(currencyCode);
    final baseAmount = double.parse((amount * rate).toStringAsFixed(2));
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final cleanInv = (invoiceNumber != null && invoiceNumber.trim().isNotEmpty)
        ? invoiceNumber.trim()
        : null;

    await _db.customStatement(
      'INSERT INTO legacy_balances '
      '(party_type, party_id, party_name, invoice_number, direction, amount, currency_code, '
      'exchange_rate, base_amount, doc_date, doc_type, reference_no, notes, is_posted_to_opening, '
      'attachment_image_path, archived_document_id, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?);',
      [
        partyType,
        partyId,
        partyName,
        cleanInv,
        direction,
        amount,
        currencyCode,
        rate,
        baseAmount,
        docDate,
        docType,
        referenceNo,
        notes,
        attachmentImagePath,
        archivedDocumentId,
        nowTs,
      ],
    );
    final row = await _db.customSelect('SELECT last_insert_rowid() AS id;').getSingle();
    final insertedId = row.read<int>('id');
    CloudSyncService.scheduleSync(reason: 'legacy_balance_added_$insertedId');
    AppRefreshBus.notify('legacy_balance_added_$insertedId');
    return insertedId;
  }

  Future<List<LegacyBalanceEntity>> getLegacyBalances({
    String? partyType,
    int? partyId,
  }) async {
    final whereParts = <String>[];
    final vars = <drift.Variable>[];
    if (partyType != null) {
      whereParts.add('party_type = ?');
      vars.add(drift.Variable.withString(partyType));
    }
    if (partyId != null) {
      whereParts.add('party_id = ?');
      vars.add(drift.Variable.withInt(partyId));
    }
    final whereSql = whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';
    final rows = await _db.customSelect(
      'SELECT * FROM legacy_balances $whereSql ORDER BY doc_date DESC, id DESC;',
      variables: vars,
    ).get();

    return rows.map((r) {
      return LegacyBalanceEntity(
        id: r.read<int>('id'),
        partyType: r.read<String>('party_type'),
        partyId: r.read<int>('party_id'),
        partyName: r.readNullable<String>('party_name') ?? '',
        invoiceNumber: r.readNullable<String>('invoice_number'),
        direction: r.read<String>('direction'),
        amount: (r.data['amount'] as num?)?.toDouble() ?? 0.0,
        currencyCode: r.read<String>('currency_code'),
        exchangeRate: (r.data['exchange_rate'] as num?)?.toDouble() ?? 1.0,
        baseAmount: (r.data['base_amount'] as num?)?.toDouble() ?? 0.0,
        docDate: r.read<String>('doc_date'),
        docType: r.readNullable<String>('doc_type') ?? 'opening_balance',
        referenceNo: r.readNullable<String>('reference_no'),
        notes: r.readNullable<String>('notes'),
        isPostedToOpening: r.read<int>('is_posted_to_opening') == 1,
        attachmentImagePath: r.readNullable<String>('attachment_image_path'),
        archivedDocumentId: r.readNullable<int>('archived_document_id'),
        createdAt: DateTime.fromMillisecondsSinceEpoch(r.read<int>('created_at') * 1000),
      );
    }).toList();
  }

  Future<void> linkArchiveToLegacyBalance({
    required int archiveId,
    required int legacyBalanceId,
  }) async {
    await _db.customStatement(
      'UPDATE archived_documents SET reference_id = ?, linked_table = \'legacy_balances\', linked_record_id = ? WHERE id = ?;',
      [legacyBalanceId, legacyBalanceId, archiveId],
    );
  }

  Future<void> updateLegacyBalance({
    required int id,
    String? invoiceNumber,
    required String direction,
    required double amount,
    required String currencyCode,
    required String docDate,
    String? docType,
    String? referenceNo,
    String? notes,
  }) async {
    final rate = await getRateForCurrency(currencyCode);
    final baseAmount = double.parse((amount * rate).toStringAsFixed(2));
    final cleanInv = (invoiceNumber != null && invoiceNumber.trim().isNotEmpty)
        ? invoiceNumber.trim()
        : null;
    await _db.customStatement(
      'UPDATE legacy_balances SET invoice_number = ?, direction = ?, amount = ?, currency_code = ?, '
      'exchange_rate = ?, base_amount = ?, doc_date = ?, doc_type = COALESCE(?, doc_type), '
      'reference_no = ?, notes = ? WHERE id = ?;',
      [
        cleanInv,
        direction,
        amount,
        currencyCode,
        rate,
        baseAmount,
        docDate,
        docType,
        referenceNo,
        notes,
        id,
      ],
    );
    CloudSyncService.scheduleSync(reason: 'legacy_balance_updated_$id');
    AppRefreshBus.notify('legacy_balance_updated_$id');
  }

  Future<void> deleteLegacyBalance(int id) async {
    await _db.customStatement('DELETE FROM legacy_balances WHERE id = ?;', [id]);
    CloudSyncService.scheduleSync(reason: 'legacy_balance_deleted');
    AppRefreshBus.notify('legacy_balance_deleted_$id');
  }

  /// كشف الحساب الشامل المتزامن لمورد أو عميل (يدمج الديون القديمة + الفواتير + المرتجعات + سندات التسديد)
  Future<List<FullStatementLineEntity>> getFullPartyStatement({
    required String partyType,
    required int partyId,
  }) async {
    final raw = <({
      DateTime sortAt,
      String docDate,
      String docType,
      String docNumber,
      String refNo,
      String desc,
      double debit,
      double credit,
      String source,
      String? img,
      int? legacyId,
    })>[];

    // 1. الأرصدة والديون القديمة وكشوفات الحساب المستوردة
    final legRows = await getLegacyBalances(partyType: partyType, partyId: partyId);
    for (final b in legRows) {
      final isCredit = b.direction == 'credit_payable';
      final dt = DateTime.tryParse(b.docDate) ?? b.createdAt;
      // في كشف المورد: ما علينا للمورد = عمود الديون (credit للمورد)، وما لنا/دفعناه = تخفيض (debit للمورد)
      // في كشف العميل: ما على العميل = مدين (debit)، وما دفعه = دائن (credit)
      final double debitCol = partyType == 'supplier'
          ? (isCredit ? 0.0 : b.baseAmount)
          : (isCredit ? 0.0 : b.baseAmount);
      final double creditCol = partyType == 'supplier'
          ? (isCredit ? b.baseAmount : 0.0)
          : (isCredit ? b.baseAmount : 0.0);
      raw.add((
        sortAt: dt,
        docDate: b.docDate,
        docType: b.docType == 'opening_balance' ? 'رصيد / فاتورة سابقة' : b.docType,
        docNumber: b.invoiceNumber ?? '-',
        refNo: b.referenceNo ?? '',
        desc: (b.notes != null && b.notes!.trim().isNotEmpty) ? b.notes!.trim() : 'رصيد افتتاحي / كشف حساب سابق',
        debit: debitCol,
        credit: creditCol,
        source: 'legacy',
        img: b.attachmentImagePath,
        legacyId: b.id,
      ));
    }

    if (partyType == 'supplier') {
      // 2. فواتير المشتريات
      final purchases = await (_db.select(_db.purchases)..where((p) => p.supplierId.equals(partyId))).get();
      final payments = await (_db.select(_db.vendorPayments)..where((v) => v.supplierId.equals(partyId))).get();

      var remainingVp = payments.fold<double>(0.0, (s, v) => s + v.amount);
      final sortedP = List<PurchaseRow>.of(purchases)..sort((a, b) => a.createdAt.compareTo(b.createdAt));

      for (final p in sortedP) {
        final dStr = '${p.createdAt.year}-${p.createdAt.month.toString().padLeft(2, '0')}-${p.createdAt.day.toString().padLeft(2, '0')}';
        raw.add((
          sortAt: p.createdAt,
          docDate: dStr,
          docType: 'فاتورة مشتريات',
          docNumber: p.purchaseNumber,
          refNo: p.supplierInvoiceRef ?? '',
          desc: 'فاتورة مشتريات #${p.purchaseNumber}',
          debit: 0.0,
          credit: p.totalAmount,
          source: 'purchase',
          img: p.invoiceImagePath,
          legacyId: null,
        ));
        if (p.paidAmount > 0) {
          final vpAfter = payments
              .where((v) => !v.createdAt.isBefore(p.createdAt))
              .fold<double>(0.0, (s, v) => s + v.amount);
          final absorbed = (remainingVp < vpAfter ? remainingVp : vpAfter).clamp(0.0, p.paidAmount);
          final upfront = p.paidAmount - absorbed;
          remainingVp -= absorbed;
          if (upfront > 0.01) {
            raw.add((
              sortAt: p.createdAt.add(const Duration(seconds: 1)),
              docDate: dStr,
              docType: 'سداد فوري مع الفاتورة',
              docNumber: 'PAY-${p.purchaseNumber}',
              refNo: p.purchaseNumber,
              desc: 'دفعة فورية وقت الشراء (${p.paymentMethod})',
              debit: upfront,
              credit: 0.0,
              source: 'payment',
              img: null,
              legacyId: null,
            ));
          }
        }
      }

      // 3. سندات صرف/تسديد الموردين
      for (final v in payments) {
        final dStr = '${v.createdAt.year}-${v.createdAt.month.toString().padLeft(2, '0')}-${v.createdAt.day.toString().padLeft(2, '0')}';
        raw.add((
          sortAt: v.createdAt,
          docDate: dStr,
          docType: 'سند صرف / تسديد',
          docNumber: 'PAY-SUP-${v.id}',
          refNo: v.paymentMethod,
          desc: (v.notes != null && v.notes!.trim().isNotEmpty) ? v.notes!.trim() : 'تسديد دفعة للمورد (${v.paymentMethod})',
          debit: v.amount,
          credit: 0.0,
          source: 'payment',
          img: null,
          legacyId: null,
        ));
      }

      // 4. مرتجعات المشتريات
      final prRows = await (_db.select(_db.purchaseReturns)..where((r) => r.supplierId.equals(partyId))).get();
      for (final pr in prRows) {
        final dStr = '${pr.createdAt.year}-${pr.createdAt.month.toString().padLeft(2, '0')}-${pr.createdAt.day.toString().padLeft(2, '0')}';
        raw.add((
          sortAt: pr.createdAt,
          docDate: dStr,
          docType: 'مرتجع مورد',
          docNumber: pr.referenceNumber,
          refNo: '',
          desc: 'مرتجع مشتريات #${pr.referenceNumber}',
          debit: pr.totalAmount,
          credit: 0.0,
          source: 'return',
          img: null,
          legacyId: null,
        ));
      }
    } else {
      // العميل: مبيعات آجل + سندات قبض
      final sales = await (_db.select(_db.sales)
            ..where((s) => s.customerId.equals(partyId) & s.status.equals('cancelled').not() & s.status.equals('void').not()))
          .get();
      for (final s in sales) {
        final m = s.paymentMethod.trim().toLowerCase();
        if (m == 'آجل' || m == 'debt' || m == 'credit') {
          final dStr = '${s.createdAt.year}-${s.createdAt.month.toString().padLeft(2, '0')}-${s.createdAt.day.toString().padLeft(2, '0')}';
          raw.add((
            sortAt: s.createdAt,
            docDate: dStr,
            docType: 'فاتورة مبيعات آجل',
            docNumber: s.invoiceNumber,
            refNo: '',
            desc: 'فاتورة مبيعات آجل #${s.invoiceNumber}',
            debit: s.totalAmount,
            credit: 0.0,
            source: 'sale',
            img: null,
            legacyId: null,
          ));
        }
      }

      final custPays = await (_db.select(_db.customerPayments)..where((c) => c.customerId.equals(partyId))).get();
      for (final cp in custPays) {
        final dStr = '${cp.createdAt.year}-${cp.createdAt.month.toString().padLeft(2, '0')}-${cp.createdAt.day.toString().padLeft(2, '0')}';
        raw.add((
          sortAt: cp.createdAt,
          docDate: dStr,
          docType: 'سند قبض / تسديد',
          docNumber: 'REC-CUS-${cp.id}',
          refNo: cp.paymentMethod,
          desc: (cp.notes != null && cp.notes!.trim().isNotEmpty) ? cp.notes!.trim() : 'تحصيل دفعة من العميل (${cp.paymentMethod})',
          debit: 0.0,
          credit: cp.amount,
          source: 'payment',
          img: null,
          legacyId: null,
        ));
      }
    }

    raw.sort((a, b) => a.sortAt.compareTo(b.sortAt));

    double running = 0.0;
    return raw.map((e) {
      if (partyType == 'supplier') {
        // للمورد: دائن (علينا) يزيد الرصيد المستحق للمورد، ومدين (دفعاتنا/مرتجعاتنا) ينقصه
        running += (e.credit - e.debit);
      } else {
        // للعميل: مدين (عليه) يزيد الرصيد المستحق لنا، ودائن (دفعاته) ينقصه
        running += (e.debit - e.credit);
      }
      return FullStatementLineEntity(
        docDate: e.docDate,
        docType: e.docType,
        docNumber: e.docNumber,
        referenceNo: e.refNo,
        description: e.desc,
        debit: e.debit,
        credit: e.credit,
        runningBalance: double.parse(running.toStringAsFixed(2)),
        source: e.source,
        attachmentImagePath: e.img,
        legacyId: e.legacyId,
      );
    }).toList();
  }

  /// جلب ملخصات مجمّعة لكشوفات الحساب حسب كل مورد أو عميل (بطاقة واحدة شاملة لكل جهة بدلاً من تشتت الأسطر)
  Future<List<PartyDebtSummaryEntity>> getPartyDebtSummaries({
    required String partyType,
  }) async {
    final allLegacy = await getLegacyBalances(partyType: partyType);
    final partyIds = <int>{...allLegacy.map((e) => e.partyId)};

    final Map<int, String> namesMap = {};
    final Map<int, String?> phonesMap = {};

    if (partyType == 'supplier') {
      final sups = await _db.select(_db.suppliers).get();
      for (final s in sups) {
        namesMap[s.id] = s.name;
        phonesMap[s.id] = s.contactInfo;
      }
      final purchases = await _db.select(_db.purchases).get();
      for (final p in purchases) {
        if (p.totalAmount - p.paidAmount > 0.01) partyIds.add(p.supplierId);
      }
    } else {
      final custs = await _db.select(_db.customers).get();
      for (final c in custs) {
        namesMap[c.id] = c.name;
        phonesMap[c.id] = c.phone;
      }
      final sales = await (_db.select(_db.sales)
            ..where((s) => s.customerId.isNotNull() & s.status.equals('cancelled').not() & s.status.equals('void').not()))
          .get();
      for (final s in sales) {
        final m = s.paymentMethod.trim().toLowerCase();
        if (s.customerId != null && (m == 'آجل' || m == 'debt' || m == 'credit')) {
          partyIds.add(s.customerId!);
        }
      }
    }

    final summaries = <PartyDebtSummaryEntity>[];
    for (final pid in partyIds) {
      final legForParty = allLegacy.where((e) => e.partyId == pid).toList();
      final lines = await getFullPartyStatement(partyType: partyType, partyId: pid);
      if (lines.isEmpty) continue;

      final legDebits = legForParty.where((e) => e.direction == 'debit_receivable').fold<double>(0.0, (s, e) => s + e.baseAmount);
      final legCredits = legForParty.where((e) => e.direction == 'credit_payable').fold<double>(0.0, (s, e) => s + e.baseAmount);
      final invTotal = lines
          .where((l) => l.source == 'purchase' || l.source == 'sale')
          .fold<double>(0.0, (s, l) => s + (partyType == 'supplier' ? l.credit : l.debit));
      final retTotal = lines
          .where((l) => l.source == 'return')
          .fold<double>(0.0, (s, l) => s + (partyType == 'supplier' ? l.debit : l.credit));
      final payTotal = lines
          .where((l) => l.source == 'payment')
          .fold<double>(0.0, (s, l) => s + (partyType == 'supplier' ? l.debit : l.credit));

      final remaining = lines.last.runningBalance;
      final latestImg = legForParty
          .where((e) => e.attachmentImagePath != null && e.attachmentImagePath!.isNotEmpty)
          .firstOrNull
          ?.attachmentImagePath;
      final partyName = namesMap[pid] ?? (legForParty.isNotEmpty ? legForParty.first.partyName : '#$pid');

      summaries.add(PartyDebtSummaryEntity(
        partyType: partyType,
        partyId: pid,
        partyName: partyName,
        phone: phonesMap[pid],
        legacyLinesCount: legForParty.length,
        legacyDebits: legDebits,
        legacyCredits: legCredits,
        invoicesTotal: invTotal,
        returnsTotal: retTotal,
        vouchersPaidTotal: payTotal,
        remainingBalance: remaining,
        latestAttachmentPath: latestImg,
        lastDocDate: lines.last.docDate,
      ));
    }

    summaries.sort((a, b) => b.remainingBalance.compareTo(a.remainingBalance));
    return summaries;
  }

  /// تسديد دفعة لمورد أو تحصيل دفعة من عميل مع خصمها فوراً وإصدار سند/فاتورة تسديد متزامنة في كل الأقسام
  Future<DebtSettlementReceipt> settlePartyDebt({
    required String partyType, // 'supplier' | 'customer'
    required int partyId,
    required String partyName,
    required double amount,
    required String paymentMethod, // 'نقدي' | 'محفظة' | 'تمويل المدير'
    String? referenceInvoiceNo,
    String? notes,
    int userId = 1,
  }) async {
    if (amount <= 0) {
      throw Exception('يجب إدخال مبلغ تسديد أكبر من صفر');
    }

    final beforeLines = await getFullPartyStatement(partyType: partyType, partyId: partyId);
    final previousBalance = beforeLines.isNotEmpty ? beforeLines.last.runningBalance : 0.0;
    final now = DateTime.now();

    final refLabel = (referenceInvoiceNo != null && referenceInvoiceNo.trim().isNotEmpty)
        ? ' — عن الفاتورة/الكشف #$referenceInvoiceNo'
        : ' — تسديد من كشف الحساب/الدين';
    final extraNote = (notes != null && notes.trim().isNotEmpty) ? ' (${notes.trim()})' : '';

    late final int payId;
    late final String voucherNo;

    if (partyType == 'supplier') {
      payId = await _db.into(_db.vendorPayments).insert(
            VendorPaymentsCompanion.insert(
              supplierId: partyId,
              amount: amount,
              paymentMethod: drift.Value(paymentMethod),
              notes: drift.Value('سند صرف تسديد دين$refLabel$extraNote'),
              createdAt: drift.Value(now),
            ),
          );
      voucherNo = 'PAY-SUP-$payId';

      // تحديث وصف السند ليتضمن رقم السند الرسمي
      await (_db.update(_db.vendorPayments)..where((v) => v.id.equals(payId))).write(
        VendorPaymentsCompanion(
          notes: drift.Value('سند صرف #$voucherNo$refLabel$extraNote'),
        ),
      );

      // قيد الأستاذ العام المتوازن (مدين ذمم الموردين 2101 / دائن الصندوق 1101 أو المحفظة 1104 أو جاري المالك 3101)
      try {
        await _glRepo.seedDefaultAccountsIfEmpty();
        final apAccId = await _glRepo.getAccountIdByCode('2101');
        final creditCode = paymentMethod == 'تمويل المدير'
            ? '3101'
            : (paymentMethod == 'محفظة' ? '1104' : '1101');
        final creditAccId = await _glRepo.getAccountIdByCode(creditCode) ??
            await _glRepo.getAccountIdByCode('1101');
        if (apAccId != null && creditAccId != null) {
          await _glRepo.postJournalEntry(
            referenceNumber: voucherNo,
            date: now,
            description: 'سند صرف #$voucherNo للمورد $partyName$refLabel',
            source: 'VendorPayment',
            sourceId: payId,
            createdBy: userId,
            lines: [
              JournalEntryLineEntity(
                id: 0, journalEntryId: 0, accountId: apAccId, accountName: 'ذمم الموردين',
                debit: amount, credit: 0, description: 'تخفيض دين المورد $partyName',
              ),
              JournalEntryLineEntity(
                id: 0, journalEntryId: 0, accountId: creditAccId, accountName: paymentMethod,
                debit: 0, credit: amount, description: 'صرف عبر $paymentMethod',
              ),
            ],
          );
        }
      } catch (_) {}
    } else {
      payId = await _db.into(_db.customerPayments).insert(
            CustomerPaymentsCompanion.insert(
              customerId: partyId,
              amount: amount,
              paymentMethod: drift.Value(paymentMethod),
              notes: drift.Value('سند قبض تسديد دين$refLabel$extraNote'),
              createdAt: drift.Value(now),
            ),
          );
      voucherNo = 'REC-CUS-$payId';

      await (_db.update(_db.customerPayments)..where((c) => c.id.equals(payId))).write(
        CustomerPaymentsCompanion(
          notes: drift.Value('سند قبض #$voucherNo$refLabel$extraNote'),
        ),
      );

      try {
        await _glRepo.seedDefaultAccountsIfEmpty();
        final arAccId = await _glRepo.getAccountIdByCode('1103');
        final debitCode = paymentMethod == 'محفظة' ? '1104' : '1101';
        final debitAccId = await _glRepo.getAccountIdByCode(debitCode) ??
            await _glRepo.getAccountIdByCode('1101');
        if (arAccId != null && debitAccId != null) {
          await _glRepo.postJournalEntry(
            referenceNumber: voucherNo,
            date: now,
            description: 'سند قبض #$voucherNo من العميل $partyName$refLabel',
            source: 'CustomerPayment',
            sourceId: payId,
            createdBy: userId,
            lines: [
              JournalEntryLineEntity(
                id: 0, journalEntryId: 0, accountId: debitAccId, accountName: paymentMethod,
                debit: amount, credit: 0, description: 'تحصيل $paymentMethod',
              ),
              JournalEntryLineEntity(
                id: 0, journalEntryId: 0, accountId: arAccId, accountName: 'ذمم العملاء',
                debit: 0, credit: amount, description: 'تخفيض دين العميل $partyName',
              ),
            ],
          );
        }
      } catch (_) {}
    }

    final afterLines = await getFullPartyStatement(partyType: partyType, partyId: partyId);
    final newBalance = afterLines.isNotEmpty ? afterLines.last.runningBalance : (previousBalance - amount);

    CloudSyncService.scheduleSync(reason: 'debt_settlement_$voucherNo');
    AppRefreshBus.notify('debt_settlement_$voucherNo');

    return DebtSettlementReceipt(
      paymentId: payId,
      voucherNumber: voucherNo,
      partyType: partyType,
      partyId: partyId,
      partyName: partyName,
      paidAmount: amount,
      previousBalance: previousBalance,
      newRemainingBalance: newBalance,
      paymentMethod: paymentMethod,
      date: now,
      notes: 'سند ${partyType == 'supplier' ? 'صرف' : 'قبض'} #$voucherNo$refLabel$extraNote',
    );
  }

  // ==================== مطابقة الجرد والمديونية (ضمار المحل / رأس المال) ====================

  Future<CapitalReconciliationSnapshot> computeCapitalReconciliation({
    double openingCash = 0.0,
  }) async {
    // 1. إجمالي الجرد المعتمد (أو تقييم المخزون الحالي بالتكلفة إذا لم تُعتمد جلسة جرد بعد)
    final approvedStk = await _db.customSelect(
      'SELECT id, type, total_cost_value FROM stocktake_sessions WHERE status = \'approved\' ORDER BY approved_at DESC, id DESC LIMIT 1;',
    ).getSingleOrNull();

    double inventoryTotal = 0.0;
    String inventorySourceLabel = 'المخزون الحالي بالتكلفة';
    if (approvedStk != null) {
      inventoryTotal = (approvedStk.data['total_cost_value'] as num?)?.toDouble() ?? 0.0;
      final t = approvedStk.read<String>('type') == 'opening' ? 'جرد افتتاحي' : 'جرد سنوي';
      inventorySourceLabel = '$t معتمد #${approvedStk.read<int>('id')}';
    } else {
      final invRow = await _db.customSelect(
        'SELECT COALESCE(SUM(quantity * purchase_price), 0.0) AS val FROM batches WHERE quantity > 0;',
      ).getSingle();
      inventoryTotal = (invRow.data['val'] as num?)?.toDouble() ?? 0.0;
    }

    // 2. ديون العملاء (لنا = مدين، له عندنا = دائن) من الأرصدة القديمة
    final custDebitRow = await _db.customSelect(
      'SELECT COALESCE(SUM(base_amount), 0.0) AS val FROM legacy_balances '
      'WHERE party_type = \'customer\' AND direction = \'debit_receivable\';',
    ).getSingle();
    final custCreditRow = await _db.customSelect(
      'SELECT COALESCE(SUM(base_amount), 0.0) AS val FROM legacy_balances '
      'WHERE party_type = \'customer\' AND direction = \'credit_payable\';',
    ).getSingle();

    // 3. ديون الموردين (علينا = دائن، لنا عندهم = مدين يخصم من صافي المديونية)
    final supCreditRow = await _db.customSelect(
      'SELECT COALESCE(SUM(base_amount), 0.0) AS val FROM legacy_balances '
      'WHERE party_type = \'supplier\' AND direction = \'credit_payable\';',
    ).getSingle();
    final supDebitRow = await _db.customSelect(
      'SELECT COALESCE(SUM(base_amount), 0.0) AS val FROM legacy_balances '
      'WHERE party_type = \'supplier\' AND direction = \'debit_receivable\';',
    ).getSingle();

    final legacyCustReceivables = (custDebitRow.data['val'] as num?)?.toDouble() ?? 0.0;
    final legacyCustCredits = (custCreditRow.data['val'] as num?)?.toDouble() ?? 0.0;
    final legacySupPayables = ((supCreditRow.data['val'] as num?)?.toDouble() ?? 0.0) -
        ((supDebitRow.data['val'] as num?)?.toDouble() ?? 0.0);

    return CapitalReconciliationSnapshot(
      inventoryTotal: inventoryTotal,
      inventorySourceLabel: inventorySourceLabel,
      customerReceivablesTotal: legacyCustReceivables,
      customerCreditsTotal: legacyCustCredits,
      supplierPayablesTotal: legacySupPayables < 0 ? 0.0 : legacySupPayables,
      openingCash: openingCash,
    );
  }

  /// اعتماد وترحيل المطابقة إلى حساب «ضمار المحل / رأس المال» (منفصل تماماً عن الصندوق Cash 1101)
  Future<OwnerCapitalEntryEntity> postOpeningCapitalReconciliation({
    required double inventoryTotal,
    required double customerReceivablesTotal,
    required double customerCreditsTotal,
    required double supplierPayablesTotal,
    double openingCash = 0.0,
    String currencyCode = 'YER_OLD',
    String? notes,
    int? userId,
  }) async {
    final totalPayables = supplierPayablesTotal + customerCreditsTotal;
    final netCapital = double.parse(
      ((inventoryTotal + customerReceivablesTotal + openingCash) - totalPayables).toStringAsFixed(2),
    );
    final entryType = netCapital < 0 ? 'opening_deficit' : 'opening_capital';
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    await _db.customStatement(
      'INSERT INTO owner_capital_entries '
      '(entry_type, inventory_total, receivables_total, payables_total, opening_cash, net_capital, currency_code, notes, created_at, created_by) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        entryType,
        inventoryTotal,
        customerReceivablesTotal,
        totalPayables,
        openingCash,
        netCapital,
        currencyCode,
        notes ?? (netCapital < 0 ? 'عجز افتتاحي في حقوق الملكية' : 'ترحيل مطابقة الجرد والمديونية إلى ضمار المحل'),
        nowTs,
        userId ?? 1,
      ],
    );
    final idRow = await _db.customSelect('SELECT last_insert_rowid() AS id;').getSingle();
    final entryId = idRow.read<int>('id');

    // وسم الأرصدة القديمة بأنها رُحِّلت للمطابقة الافتتاحية
    await _db.customStatement('UPDATE legacy_balances SET is_posted_to_opening = 1 WHERE is_posted_to_opening = 0;');

    // تسجيل القيد الافتتاحي المتوازن في الأستاذ العام (ممنوع المساس بالصندوق 1101 بالفارق!)
    try {
      await _glRepo.seedDefaultAccountsIfEmpty();
      final invAccId = await _glRepo.getAccountIdByCode('1102');
      final arAccId = await _glRepo.getAccountIdByCode('1103');
      final apAccId = await _glRepo.getAccountIdByCode('2101');
      final cashAccId = await _glRepo.getAccountIdByCode('1101');
      int? capAccId = await _glRepo.getAccountIdByCode('3101');
      if (capAccId == null) {
        int? eqHeader = await _glRepo.getAccountIdByCode('3');
        eqHeader ??= await _glRepo.addAccount(code: '3', name: 'حقوق الملكية', type: 'Equity', isHeader: true);
        capAccId = await _glRepo.addAccount(
          code: '3101',
          name: 'ضمار المحل / رأس المال (جاري المالك)',
          type: 'Equity',
          parentId: eqHeader,
        );
      }

      final lines = <JournalEntryLineEntity>[];
      if (inventoryTotal > 0 && invAccId != null) {
        lines.add(JournalEntryLineEntity(
          id: 0, journalEntryId: 0, accountId: invAccId, accountName: 'المخزون',
          debit: inventoryTotal, credit: 0, description: 'إثبات قيمة الجرد الافتتاحي',
        ));
      }
      if (customerReceivablesTotal > 0 && arAccId != null) {
        lines.add(JournalEntryLineEntity(
          id: 0, journalEntryId: 0, accountId: arAccId, accountName: 'ذمم العملاء',
          debit: customerReceivablesTotal, credit: 0, description: 'إثبات ديون العملاء الافتتاحية',
        ));
      }
      // النقدية الافتتاحية فقط إذا أدخلها المستخدم صراحةً (أما فارق الجرد فممنوع دخوله للصندوق!)
      if (openingCash > 0 && cashAccId != null) {
        lines.add(JournalEntryLineEntity(
          id: 0, journalEntryId: 0, accountId: cashAccId, accountName: 'صندوق المعرض',
          debit: openingCash, credit: 0, description: 'النقدية الافتتاحية المصرّح بها',
        ));
      }
      if (totalPayables > 0 && apAccId != null) {
        lines.add(JournalEntryLineEntity(
          id: 0, journalEntryId: 0, accountId: apAccId, accountName: 'ذمم الموردين والالتزامات',
          debit: 0, credit: totalPayables, description: 'إثبات ديون الموردين وأرصدة الدائنين السابقة',
        ));
      }
      if (netCapital > 0) {
        lines.add(JournalEntryLineEntity(
          id: 0, journalEntryId: 0, accountId: capAccId, accountName: 'ضمار المحل (رأس المال)',
          debit: 0, credit: netCapital, description: 'ترحيل صافي الزيادة إلى ضمار المحل (رأس المال)',
        ));
      } else if (netCapital < 0) {
        lines.add(JournalEntryLineEntity(
          id: 0, journalEntryId: 0, accountId: capAccId, accountName: 'عجز افتتاحي (حقوق الملكية)',
          debit: netCapital.abs(), credit: 0, description: 'تسجيل العجز الافتتاحي في حقوق الملكية',
        ));
      }

      if (lines.length >= 2) {
        await _glRepo.postJournalEntry(
          referenceNumber: 'CAP-OPEN-$entryId',
          date: DateTime.now(),
          description: 'قيد مطابقة الجرد والمديونية — ضمار المحل #$entryId',
          source: 'OwnerCapitalReconciliation',
          sourceId: entryId,
          createdBy: userId ?? 1,
          lines: lines,
        );
      }
    } catch (_) {}

    CloudSyncService.scheduleSync(reason: 'owner_capital_posted_$entryId');
    return OwnerCapitalEntryEntity(
      id: entryId,
      entryType: entryType,
      inventoryTotal: inventoryTotal,
      receivablesTotal: customerReceivablesTotal,
      payablesTotal: totalPayables,
      openingCash: openingCash,
      netCapital: netCapital,
      currencyCode: currencyCode,
      notes: notes,
      createdAt: DateTime.fromMillisecondsSinceEpoch(nowTs * 1000),
    );
  }

  /// إضافة حركة زيادة أو سحب على ضمار المحل (رأس المال)
  Future<void> recordCapitalMovement({
    required String entryType, // 'capital_addition' | 'capital_withdrawal'
    required double amount,
    String currencyCode = 'YER_OLD',
    String? notes,
    int? userId,
  }) async {
    final signed = entryType == 'capital_withdrawal' ? -amount.abs() : amount.abs();
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _db.customStatement(
      'INSERT INTO owner_capital_entries '
      '(entry_type, inventory_total, receivables_total, payables_total, opening_cash, net_capital, currency_code, notes, created_at, created_by) '
      'VALUES (?, 0, 0, 0, 0, ?, ?, ?, ?, ?);',
      [entryType, signed, currencyCode, notes ?? '', nowTs, userId ?? 1],
    );
    CloudSyncService.scheduleSync(reason: 'owner_capital_movement');
  }

  Future<List<OwnerCapitalEntryEntity>> getCapitalEntries() async {
    final rows = await _db.customSelect(
      'SELECT * FROM owner_capital_entries ORDER BY created_at DESC, id DESC;',
    ).get();
    return rows.map((r) {
      return OwnerCapitalEntryEntity(
        id: r.read<int>('id'),
        entryType: r.read<String>('entry_type'),
        inventoryTotal: (r.data['inventory_total'] as num?)?.toDouble() ?? 0.0,
        receivablesTotal: (r.data['receivables_total'] as num?)?.toDouble() ?? 0.0,
        payablesTotal: (r.data['payables_total'] as num?)?.toDouble() ?? 0.0,
        openingCash: (r.data['opening_cash'] as num?)?.toDouble() ?? 0.0,
        netCapital: (r.data['net_capital'] as num?)?.toDouble() ?? 0.0,
        currencyCode: r.read<String>('currency_code'),
        notes: r.readNullable<String>('notes'),
        createdAt: DateTime.fromMillisecondsSinceEpoch(r.read<int>('created_at') * 1000),
      );
    }).toList();
  }

  /// إجمالي صافي ضمار المحل (رأس المال) المعروض في لوحة التحكم والمركز المالي (منفصل كلياً عن الصندوق!)
  Future<double> getCurrentNetOwnerCapital() async {
    final row = await _db.customSelect(
      'SELECT COALESCE(SUM(net_capital), 0.0) AS total FROM owner_capital_entries;',
    ).getSingle();
    return (row.data['total'] as num?)?.toDouble() ?? 0.0;
  }
}
