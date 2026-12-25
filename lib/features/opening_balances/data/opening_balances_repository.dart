// مستودع الأرصدة والديون القديمة + أسعار الصرف + مطابقة الجرد وضمار المحل (رأس المال) - PharmaOS
// قواعد محاسبية صارمة:
// 1. الديون القديمة (legacy_balances) لا تؤثر إطلاقاً على المخزون ولا على الصندوق النقدي (Cash 1101).
// 2. فارق المطابقة يرحَّل حصراً إلى حساب ضمار المحل / حقوق الملكية (owner_capital_entries + 3101) ومنفصل كلياً عن الصندوق.

import 'package:drift/drift.dart' as drift;
import '../../../core/database/app_database.dart';
import '../../../core/services/app_refresh_bus.dart';
import '../../../core/services/cloud_sync_service.dart';
import '../../../core/services/onyx_treasury_guard.dart';
import '../../accounting/domain/entities/accounting_entities.dart';
import '../../accounting/domain/repositories/general_ledger_repository.dart';
import '../../fiscal_year/data/fiscal_year_closing_service.dart';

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
  final String currencyCode;
  final double? originalAmount;
  final String? attachmentImagePath;
  final int? legacyId;
  final int? recordId;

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
    this.currencyCode = 'YER_OLD',
    this.originalAmount,
    this.attachmentImagePath,
    this.legacyId,
    this.recordId,
  });
}

/// حساب موحّد لجهة واحدة (مورد أو عميل) يجمع الديون القديمة + الفواتير + المرتجعات + المدفوعات بكل عملة + المعادل الأساسي
class UnifiedPartyAccountEntity {
  final String partyType; // 'supplier' | 'customer'
  final int partyId;
  final String partyName;
  final String? phone;
  final double legacyPrimaryTotal; // للمورد: ديون قديمة دائنة | للعميل: ديون قديمة مدينة
  final double legacyOffsetTotal; // للمورد: ديون قديمة مدينة | للعميل: ديون قديمة دائنة
  final double invoicesTotal; // إجمالي فواتير المشتريات / المبيعات الآجلة
  final double returnsTotal; // إجمالي المرتجعات
  final double paymentsTotal; // إجمالي المدفوعات / سندات القبض (بما فيها السداد الفوري)
  final double netBaseBalance; // صافي الرصيد الموحّد بالعملة الأساسية (موجب = للمورد علينا / لنا عند العميل)
  final Map<String, double> currencyNetBalances; // الرصيد الصافي بكل عملة على حدة
  final List<FullStatementLineEntity> lines;

  const UnifiedPartyAccountEntity({
    required this.partyType,
    required this.partyId,
    required this.partyName,
    this.phone,
    required this.legacyPrimaryTotal,
    required this.legacyOffsetTotal,
    required this.invoicesTotal,
    required this.returnsTotal,
    required this.paymentsTotal,
    required this.netBaseBalance,
    required this.currencyNetBalances,
    required this.lines,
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
    await FiscalYearClosingService.assertIsoDateNotInClosedYear(_db, docDate);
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
    final existing = await _db.customSelect(
      'SELECT doc_date FROM legacy_balances WHERE id = ? LIMIT 1;',
      variables: [drift.Variable.withInt(id)],
    ).getSingleOrNull();
    if (existing != null) {
      await FiscalYearClosingService.assertIsoDateNotInClosedYear(
        _db,
        existing.readNullable<String>('doc_date') ?? '',
      );
    }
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
      String currencyCode,
      double? originalAmount,
      String? img,
      int? legacyId,
      int? recordId,
    })>[];

    // 1. الأرصدة والديون القديمة وكشوفات الحساب المستوردة
    final legRows = await getLegacyBalances(partyType: partyType, partyId: partyId);
    for (final b in legRows) {
      final isCredit = b.direction == 'credit_payable';
      final dt = DateTime.tryParse(b.docDate) ?? b.createdAt;
      final double debitCol = isCredit ? 0.0 : b.baseAmount;
      final double creditCol = isCredit ? b.baseAmount : 0.0;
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
        currencyCode: b.currencyCode,
        originalAmount: b.amount,
        img: b.attachmentImagePath,
        legacyId: b.id,
        recordId: b.id,
      ));
    }

    if (partyType == 'supplier') {
      // 2. فواتير المشتريات (مع قراءة العملة وصورة الفاتورة المرفقة attachment_image_path)
      final purchases = await (_db.select(_db.purchases)..where((p) => p.supplierId.equals(partyId))).get();
      final payments = await (_db.select(_db.vendorPayments)..where((v) => v.supplierId.equals(partyId))).get();

      final Map<int, ({String? img, String currency, double rate})> purchaseMeta = {};
      try {
        final metaRows = await _db.customSelect(
          'SELECT id, COALESCE(attachment_image_path, invoice_image_path) AS img, '
          "COALESCE(currency_code, 'YER_OLD') AS cur, COALESCE(exchange_rate, 1.0) AS rate "
          'FROM purchases WHERE supplier_id = ?;',
          variables: [drift.Variable.withInt(partyId)],
        ).get();
        for (final r in metaRows) {
          purchaseMeta[r.read<int>('id')] = (
            img: r.readNullable<String>('img'),
            currency: r.read<String>('cur'),
            rate: (r.data['rate'] as num?)?.toDouble() ?? 1.0,
          );
        }
      } catch (_) {}

      final Map<int, String> paymentCurrency = {};
      try {
        final pmRows = await _db.customSelect(
          "SELECT id, COALESCE(currency_code, 'YER_OLD') AS cur FROM vendor_payments WHERE supplier_id = ?;",
          variables: [drift.Variable.withInt(partyId)],
        ).get();
        for (final r in pmRows) {
          paymentCurrency[r.read<int>('id')] = r.read<String>('cur');
        }
      } catch (_) {}

      // خريطة دقيقة للدفعات المربوطة بفاتورة شراء محددة (عبر purchaseId) منعاً لضياع السداد الفوري أو ازدواجية الحساب
      final linkedVpByPurchase = <int, double>{};
      for (final v in payments) {
        if (v.purchaseId != null) {
          linkedVpByPurchase[v.purchaseId!] = (linkedVpByPurchase[v.purchaseId!] ?? 0.0) + v.amount;
        }
      }

      final sortedP = List<PurchaseRow>.of(purchases)..sort((a, b) => a.createdAt.compareTo(b.createdAt));

      for (final p in sortedP) {
        final dStr = '${p.createdAt.year}-${p.createdAt.month.toString().padLeft(2, '0')}-${p.createdAt.day.toString().padLeft(2, '0')}';
        final meta = purchaseMeta[p.id];
        final cur = meta?.currency ?? 'YER_OLD';
        final rate = (meta?.rate ?? 1.0) <= 0 ? 1.0 : (meta?.rate ?? 1.0);
        raw.add((
          sortAt: p.createdAt,
          docDate: dStr,
          docType: 'فاتورة مشتريات',
          docNumber: p.purchaseNumber,
          refNo: p.supplierInvoiceRef ?? '',
          desc: 'فاتورة مشتريات #${p.purchaseNumber}${p.supplierInvoiceRef != null && p.supplierInvoiceRef!.isNotEmpty ? ' (مرجع: ${p.supplierInvoiceRef})' : ''}',
          debit: 0.0,
          credit: p.totalAmount,
          source: 'purchase',
          currencyCode: cur,
          originalAmount: cur == 'YER_OLD' ? p.totalAmount : double.parse((p.totalAmount / rate).toStringAsFixed(2)),
          img: meta?.img ?? p.invoiceImagePath,
          legacyId: null,
          recordId: p.id,
        ));
        if (p.paidAmount > 0) {
          final linkedForThisPurchase = linkedVpByPurchase[p.id] ?? 0.0;
          final upfront = (p.paidAmount - linkedForThisPurchase).clamp(0.0, p.totalAmount);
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
              currencyCode: cur,
              originalAmount: cur == 'YER_OLD' ? upfront : double.parse((upfront / rate).toStringAsFixed(2)),
              img: null,
              legacyId: null,
              recordId: p.id,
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
          currencyCode: paymentCurrency[v.id] ?? 'YER_OLD',
          originalAmount: v.amount,
          img: null,
          legacyId: null,
          recordId: v.id,
        ));
      }

      // 4. مرتجعات الموردين من كل الجداول المتاحة (returns المرتبطة بمشتريات + purchase_returns + supplier_returns)
      final vendorReturnsFromReturns = await (_db.select(_db.returns).join([
        drift.innerJoin(_db.purchases, _db.purchases.id.equalsExp(_db.returns.purchaseId)),
      ])..where(_db.purchases.supplierId.equals(partyId))).get();
      for (final row in vendorReturnsFromReturns) {
        final r = row.readTable(_db.returns);
        final p = row.readTable(_db.purchases);
        final dStr = '${r.createdAt.year}-${r.createdAt.month.toString().padLeft(2, '0')}-${r.createdAt.day.toString().padLeft(2, '0')}';
        raw.add((
          sortAt: r.createdAt,
          docDate: dStr,
          docType: 'مردود مشتريات',
          docNumber: 'RET-V-${r.id}',
          refNo: p.purchaseNumber,
          desc: 'مرتجع مشتريات (أصل: ${p.purchaseNumber})${r.reason != null && r.reason!.isNotEmpty ? ' — ${r.reason}' : ''}',
          debit: r.totalAmount,
          credit: 0.0,
          source: 'return',
          currencyCode: 'YER_OLD',
          originalAmount: r.totalAmount,
          img: null,
          legacyId: null,
          recordId: r.id,
        ));
      }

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
          currencyCode: 'YER_OLD',
          originalAmount: pr.totalAmount,
          img: null,
          legacyId: null,
          recordId: pr.id,
        ));
      }

      // دعم استباقي لوحدة مرتجعات الموردين الجديدة (supplier_returns — الخطة 2)
      try {
        final srRows = await _db.customSelect(
          'SELECT * FROM supplier_returns WHERE supplier_id = ? ORDER BY created_at ASC;',
          variables: [drift.Variable.withInt(partyId)],
        ).get();
        for (final r in srRows) {
          final ts = (r.data['created_at'] as num?)?.toInt() ?? 0;
          final dt = ts > 0 ? DateTime.fromMillisecondsSinceEpoch(ts * 1000) : DateTime.now();
          final dStr = '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
          final cur = r.readNullable<String>('currency_code') ?? 'YER_OLD';
          final amt = (r.data['total_amount'] as num?)?.toDouble() ?? 0.0;
          final repAmt = (r.data['replacement_total'] as num?)?.toDouble() ?? 0.0;
          final method = r.readNullable<String>('settlement_method') ?? 'deduct_balance';
          final rate = (r.data['exchange_rate'] as num?)?.toDouble() ?? 1.0;
          final effRate = cur == 'YER_OLD' ? 1.0 : (rate <= 0 ? 1.0 : rate);
          final baseReturn = amt * effRate;
          final baseRep = repAmt * effRate;
          final reason = r.readNullable<String>('reason');

          double lineDebit = baseReturn;
          double lineCredit = 0.0;
          String docTypeLabel = 'مردود مشتريات';
          String descText = 'مرتجع للمورد${reason != null && reason.isNotEmpty ? ' — $reason' : ''}';

          if (method == 'cash_refund') {
            lineDebit = 0.0;
            lineCredit = 0.0;
            docTypeLabel = 'مردود مشتريات (نقدي)';
            descText = 'مرتجع مسترد نقداً للصندوق (${amt.toStringAsFixed(0)})${reason != null && reason.isNotEmpty ? ' — $reason' : ''}';
          } else if (method == 'replace_same_item' || method == 'replace_other_item' || method == 'replacement') {
            final diff = double.parse((baseRep - baseReturn).toStringAsFixed(2));
            lineDebit = diff < 0 ? diff.abs() : 0.0;
            lineCredit = diff > 0 ? diff : 0.0;
            docTypeLabel = method == 'replace_same_item' ? 'استبدال (نفس الصنف)' : 'استبدال (صنف بديل)';
            descText = 'استبدال مرتجع (${amt.toStringAsFixed(0)}) ببديل (${repAmt.toStringAsFixed(0)})${diff == 0 ? ' — متكافئ' : (diff > 0 ? ' — فارق للمورد' : ' — فارق للصيدلية')}';
          }

          raw.add((
            sortAt: dt,
            docDate: dStr,
            docType: docTypeLabel,
            docNumber: r.readNullable<String>('return_number') ?? 'SRET-${r.read<int>('id')}',
            refNo: r.readNullable<String>('purchase_invoice_ref') ?? '',
            desc: descText,
            debit: lineDebit,
            credit: lineCredit,
            source: 'return',
            currencyCode: cur,
            originalAmount: (method == 'replace_same_item' || method == 'replace_other_item') ? (repAmt - amt).abs() : amt,
            img: r.readNullable<String>('attachment_image_path'),
            legacyId: null,
            recordId: r.read<int>('id'),
          ));
        }
      } catch (_) {}
    } else {
      // العميل: مبيعات آجل + مرتجعات مبيعات آجل + سندات قبض
      final Map<int, String?> saleImages = {};
      try {
        final imgRows = await _db.customSelect(
          'SELECT id, attachment_image_path AS img FROM sales WHERE customer_id = ? AND attachment_image_path IS NOT NULL;',
          variables: [drift.Variable.withInt(partyId)],
        ).get();
        for (final r in imgRows) {
          saleImages[r.read<int>('id')] = r.readNullable<String>('img');
        }
      } catch (_) {}

      final sales = await (_db.select(_db.sales)
            ..where((s) => s.customerId.equals(partyId) & s.status.equals('cancelled').not() & s.status.equals('void').not()))
          .get();
      final creditSaleIds = <int>[];
      final saleNoById = <int, String>{};
      for (final s in sales) {
        final m = s.paymentMethod.trim().toLowerCase();
        if (m == 'آجل' || m == 'debt' || m == 'credit') {
          creditSaleIds.add(s.id);
          saleNoById[s.id] = s.invoiceNumber;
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
            currencyCode: 'YER_OLD',
            originalAmount: s.totalAmount,
            img: saleImages[s.id],
            legacyId: null,
            recordId: s.id,
          ));
        }
      }

      // مرتجعات المبيعات الآجلة تخفض مديونية العميل
      if (creditSaleIds.isNotEmpty) {
        final creditReturns = await (_db.select(_db.returns)
              ..where((r) => r.saleId.isIn(creditSaleIds)))
            .get();
        for (final r in creditReturns) {
          final dStr = '${r.createdAt.year}-${r.createdAt.month.toString().padLeft(2, '0')}-${r.createdAt.day.toString().padLeft(2, '0')}';
          final origNo = r.saleId != null ? (saleNoById[r.saleId!] ?? '') : '';
          raw.add((
            sortAt: r.createdAt,
            docDate: dStr,
            docType: 'مرتجع مبيعات آجل',
            docNumber: 'RET-C-${r.id}',
            refNo: origNo,
            desc: 'مرتجع مبيعات${origNo.isNotEmpty ? ' (أصل: $origNo)' : ''}${r.reason != null && r.reason!.isNotEmpty ? ' — ${r.reason}' : ''}',
            debit: 0.0,
            credit: r.totalAmount,
            source: 'return',
            currencyCode: 'YER_OLD',
            originalAmount: r.totalAmount,
            img: null,
            legacyId: null,
            recordId: r.id,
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
          currencyCode: 'YER_OLD',
          originalAmount: cp.amount,
          img: null,
          legacyId: null,
          recordId: cp.id,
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
        // للعميل: مدين (عليه) يزيد الرصيد المستحق لنا، ودائن (دفعاته/مرتجعاته) ينقصه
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
        currencyCode: e.currencyCode,
        originalAmount: e.originalAmount,
        attachmentImagePath: e.img,
        legacyId: e.legacyId,
        recordId: e.recordId,
      );
    }).toList();
  }

  /// الحساب الموحّد الدقيق لمورد أو عميل (بكل عملة + الإجمالي المعادل + تفصيل المكونات + كشف الحساب التراكمي)
  Future<UnifiedPartyAccountEntity> getUnifiedPartyAccount({
    required String partyType, // 'supplier' | 'customer'
    required int partyId,
  }) async {
    String partyName = '#$partyId';
    String? phone;
    if (partyType == 'supplier') {
      final s = await (_db.select(_db.suppliers)..where((t) => t.id.equals(partyId))).getSingleOrNull();
      if (s != null) {
        partyName = s.name;
        phone = s.contactInfo;
      }
    } else {
      final c = await (_db.select(_db.customers)..where((t) => t.id.equals(partyId))).getSingleOrNull();
      if (c != null) {
        partyName = c.name;
        phone = c.phone;
      }
    }

    final lines = await getFullPartyStatement(partyType: partyType, partyId: partyId);
    double legacyPrimary = 0.0;
    double legacyOffset = 0.0;
    double invoicesTotal = 0.0;
    double returnsTotal = 0.0;
    double paymentsTotal = 0.0;
    final Map<String, double> perCurrency = {};

    for (final l in lines) {
      final signedBase = partyType == 'supplier' ? (l.credit - l.debit) : (l.debit - l.credit);
      final origMagnitude = l.originalAmount ?? (l.credit > 0 ? l.credit : l.debit);
      final signedOrig = signedBase >= 0 ? origMagnitude : -origMagnitude;
      perCurrency[l.currencyCode] = double.parse(((perCurrency[l.currencyCode] ?? 0.0) + signedOrig).toStringAsFixed(2));

      if (l.source == 'legacy') {
        if (partyType == 'supplier') {
          legacyPrimary += l.credit;
          legacyOffset += l.debit;
        } else {
          legacyPrimary += l.debit;
          legacyOffset += l.credit;
        }
      } else if (l.source == 'purchase' || l.source == 'sale') {
        invoicesTotal += partyType == 'supplier' ? l.credit : l.debit;
      } else if (l.source == 'return') {
        returnsTotal += partyType == 'supplier' ? l.debit : l.credit;
      } else if (l.source == 'payment') {
        paymentsTotal += partyType == 'supplier' ? l.debit : l.credit;
      }
    }

    final netBase = lines.isNotEmpty ? lines.last.runningBalance : 0.0;
    // إزالة العملات الصفرية إلا إذا كانت العملة الأساسية فقط
    perCurrency.removeWhere((k, v) => v.abs() < 0.01 && perCurrency.length > 1);

    return UnifiedPartyAccountEntity(
      partyType: partyType,
      partyId: partyId,
      partyName: partyName,
      phone: phone,
      legacyPrimaryTotal: double.parse(legacyPrimary.toStringAsFixed(2)),
      legacyOffsetTotal: double.parse(legacyOffset.toStringAsFixed(2)),
      invoicesTotal: double.parse(invoicesTotal.toStringAsFixed(2)),
      returnsTotal: double.parse(returnsTotal.toStringAsFixed(2)),
      paymentsTotal: double.parse(paymentsTotal.toStringAsFixed(2)),
      netBaseBalance: netBase,
      currencyNetBalances: perCurrency,
      lines: lines,
    );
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

  /// تسديد دفعة لمورد أو تحصيل دفعة من عميل (مصدر واحد أو دفع مشترك من الدرج + عدة محافظ + تمويل المدير)
  /// يطبّق قواعد أونكس المحاسبية الصارمة:
  /// 1. منع التسديد إذا كان الدين مسدداً بالكامل (0 ر.ي) أو إذا تجاوز المبلغ صافي الدين المتبقي الفعلي.
  /// 2. منع الصرف النقدي الأعلى من الرصيد الفعلي في درج الصندوق.
  /// 3. التحقق من الرصيد الفعلي لكل محفظة إلكترونية قبل الصرف منها (يدعم التقسيم على عدة محافظ).
  Future<DebtSettlementReceipt> settlePartyDebt({
    required String partyType, // 'supplier' | 'customer'
    required int partyId,
    required String partyName,
    required double amount,
    required String paymentMethod, // 'نقدي' | 'محفظة' | 'تمويل المدير'
    int? walletId,
    String? walletName,
    List<PaymentFundingSlice>? fundingSlices,
    String? referenceInvoiceNo,
    String? notes,
    int userId = 1,
  }) async {
    final slices = (fundingSlices != null && fundingSlices.isNotEmpty)
        ? fundingSlices
        : [
            PaymentFundingSlice(
              paymentMethod: paymentMethod,
              walletId: walletId,
              walletName: walletName,
              amount: amount,
            ),
          ];

    final totalAmount = slices.fold<double>(0.0, (s, e) => s + e.amount);
    if (totalAmount <= 0.001) {
      throw Exception('يجب إدخال مبلغ تسديد أكبر من صفر.');
    }

    // 1) التحقق الصارم من صافي الدين المتبقي الحقيقي (منع التسديد على دين مسدّد أو بمبلغ أكبر من الدين!)
    final beforeLines = await getFullPartyStatement(partyType: partyType, partyId: partyId);
    final previousBalance = beforeLines.isNotEmpty ? beforeLines.last.runningBalance : 0.0;
    if (previousBalance <= 0.01) {
      throw Exception(
        partyType == 'supplier'
            ? 'حساب المورد "$partyName" مسدّد بالكامل حالياً (الرصيد المتبقي = 0 ر.ي) ولا يوجد دين مستحق للتسديد.'
            : 'حساب العميل "$partyName" مسدّد بالكامل حالياً (الرصيد المتبقي = 0 ر.ي) ولا يوجد دين مستحق للتحصيل.',
      );
    }
    if (totalAmount > previousBalance + 0.01) {
      throw Exception(
        'ممنوع التسديد بمبلغ أكبر من الدين الفعلي!\n'
        'المبلغ المطلوب: ${totalAmount.toStringAsFixed(0)} ر.ي • صافي الدين المتبقي الفعلي: ${previousBalance.toStringAsFixed(0)} ر.ي.',
      );
    }

    // 2) حارس خزينة أونكس الصارم عند الصرف للموردين (تحقق من الدرج + كل محفظة إلكترونية + السماح بتمويل المدير)
    if (partyType == 'supplier') {
      await OnyxTreasuryGuard.validateOutflowSlices(slices);
    } else {
      for (final s in slices) {
        if (s.amount <= 0) {
          throw Exception('يجب أن يكون مبلغ كل دفعة أكبر من صفر.');
        }
        if (s.isWallet && s.walletId == null) {
          throw Exception('يرجى اختيار المحفظة الإلكترونية التي استلمت الحوالة.');
        }
      }
    }

    final now = DateTime.now();
    final refLabel = (referenceInvoiceNo != null && referenceInvoiceNo.trim().isNotEmpty)
        ? ' — عن الفاتورة/الكشف #$referenceInvoiceNo'
        : ' — تسديد من كشف الحساب/الدين';
    final extraNote = (notes != null && notes.trim().isNotEmpty) ? ' (${notes.trim()})' : '';
    final isSplit = slices.length > 1;
    final splitTag = isSplit ? ' [دفع مشترك: ${slices.map((s) => '${s.displayLabel} ${s.amount.toStringAsFixed(0)}').join(' + ')}]' : '';

    int firstPayId = 0;
    final createdVoucherNos = <String>[];

    await _db.transaction(() async {
      for (int idx = 0; idx < slices.length; idx++) {
        final slice = slices[idx];
        final sliceTime = now.add(Duration(milliseconds: idx * 10));
        final sliceMethod = slice.isOwnerFunding
            ? 'تمويل المدير'
            : (slice.isCash ? 'نقدي' : 'محفظة');

        final safeUserId = await _db.resolveValidUserId(userId);
        if (partyType == 'supplier') {
          final payId = await _db.into(_db.vendorPayments).insert(
                VendorPaymentsCompanion.insert(
                  supplierId: partyId,
                  amount: slice.amount,
                  paymentMethod: drift.Value(sliceMethod),
                  walletId: drift.Value(slice.isWallet ? slice.walletId : null),
                  notes: drift.Value('سند صرف تسديد دين$refLabel$extraNote'),
                  recordedBy: drift.Value(safeUserId),
                  createdAt: drift.Value(sliceTime),
                ),
              );
          if (firstPayId == 0) firstPayId = payId;
          final vNo = 'PAY-SUP-$payId';
          createdVoucherNos.add(vNo);

          await (_db.update(_db.vendorPayments)..where((v) => v.id.equals(payId))).write(
            VendorPaymentsCompanion(
              notes: drift.Value(
                'سند صرف #$vNo (${slice.displayLabel})$refLabel$splitTag$extraNote',
              ),
            ),
          );

          // قيد الأستاذ العام المتوازن لكل شريحة (مدين 2101 ذمم الموردين / دائن 1101 صندوق أو 1104 محفظة أو 3101 جاري المالك)
          try {
            await _glRepo.seedDefaultAccountsIfEmpty();
            final apAccId = await _glRepo.getAccountIdByCode('2101');
            final creditCode = slice.isOwnerFunding
                ? '3101'
                : (slice.isWallet ? '1104' : '1101');
            var creditAccId = await _glRepo.getAccountIdByCode(creditCode);
            if (creditAccId == null && creditCode == '1104') {
              try {
                creditAccId = await _glRepo.addAccount(
                  code: '1104',
                  name: 'البنك والمحافظ الإلكترونية',
                  type: 'Asset',
                );
              } catch (_) {}
            } else if (creditAccId == null && creditCode == '3101') {
              try {
                creditAccId = await _glRepo.addAccount(
                  code: '3101',
                  name: 'جاري المالك / تمويل المدير',
                  type: 'Equity',
                );
              } catch (_) {}
            }
            creditAccId ??= await _glRepo.getAccountIdByCode('1101');
            if (apAccId != null && creditAccId != null) {
              await _glRepo.postJournalEntry(
                referenceNumber: vNo,
                date: sliceTime,
                description: 'سند صرف #$vNo للمورد $partyName عبر ${slice.displayLabel}$refLabel',
                source: 'VendorPayment',
                sourceId: payId,
                createdBy: userId,
                lines: [
                  JournalEntryLineEntity(
                    id: 0,
                    journalEntryId: 0,
                    accountId: apAccId,
                    accountName: 'ذمم الموردين',
                    debit: slice.amount,
                    credit: 0,
                    description: 'تخفيض دين المورد $partyName',
                  ),
                  JournalEntryLineEntity(
                    id: 0,
                    journalEntryId: 0,
                    accountId: creditAccId,
                    accountName: slice.displayLabel,
                    debit: 0,
                    credit: slice.amount,
                    description: 'صرف عبر ${slice.displayLabel}',
                  ),
                ],
              );
            }
          } catch (_) {}
        } else {
          final payId = await _db.into(_db.customerPayments).insert(
                CustomerPaymentsCompanion.insert(
                  customerId: partyId,
                  amount: slice.amount,
                  paymentMethod: drift.Value(sliceMethod),
                  walletId: drift.Value(slice.isWallet ? slice.walletId : null),
                  notes: drift.Value('سند قبض تسديد دين$refLabel$extraNote'),
                  recordedBy: drift.Value(safeUserId),
                  createdAt: drift.Value(sliceTime),
                ),
              );
          if (firstPayId == 0) firstPayId = payId;
          final vNo = 'REC-CUS-$payId';
          createdVoucherNos.add(vNo);

          await (_db.update(_db.customerPayments)..where((c) => c.id.equals(payId))).write(
            CustomerPaymentsCompanion(
              notes: drift.Value(
                'سند قبض #$vNo (${slice.displayLabel})$refLabel$splitTag$extraNote',
              ),
            ),
          );

          try {
            await _glRepo.seedDefaultAccountsIfEmpty();
            final arAccId = await _glRepo.getAccountIdByCode('1103');
            final debitCode = slice.isWallet ? '1104' : '1101';
            var debitAccId = await _glRepo.getAccountIdByCode(debitCode);
            if (debitAccId == null && debitCode == '1104') {
              try {
                debitAccId = await _glRepo.addAccount(
                  code: '1104',
                  name: 'البنك والمحافظ الإلكترونية',
                  type: 'Asset',
                );
              } catch (_) {}
            }
            debitAccId ??= await _glRepo.getAccountIdByCode('1101');
            if (arAccId != null && debitAccId != null) {
              await _glRepo.postJournalEntry(
                referenceNumber: vNo,
                date: sliceTime,
                description: 'سند قبض #$vNo من العميل $partyName عبر ${slice.displayLabel}$refLabel',
                source: 'CustomerPayment',
                sourceId: payId,
                createdBy: userId,
                lines: [
                  JournalEntryLineEntity(
                    id: 0,
                    journalEntryId: 0,
                    accountId: debitAccId,
                    accountName: slice.displayLabel,
                    debit: slice.amount,
                    credit: 0,
                    description: 'تحصيل عبر ${slice.displayLabel}',
                  ),
                  JournalEntryLineEntity(
                    id: 0,
                    journalEntryId: 0,
                    accountId: arAccId,
                    accountName: 'ذمم العملاء',
                    debit: 0,
                    credit: slice.amount,
                    description: 'تخفيض دين العميل $partyName',
                  ),
                ],
              );
            }
          } catch (_) {}
        }
      }
    });

    final voucherNo = createdVoucherNos.join(' + ');
    final methodSummary = slices.map((s) => s.displayLabel).join(' + ');
    final afterLines = await getFullPartyStatement(partyType: partyType, partyId: partyId);
    final newBalance = afterLines.isNotEmpty
        ? afterLines.last.runningBalance
        : double.parse((previousBalance - totalAmount).toStringAsFixed(2));

    CloudSyncService.scheduleSync(reason: 'debt_settlement_$firstPayId');
    AppRefreshBus.notify('debt_settlement_$firstPayId');

    return DebtSettlementReceipt(
      paymentId: firstPayId,
      voucherNumber: voucherNo,
      partyType: partyType,
      partyId: partyId,
      partyName: partyName,
      paidAmount: totalAmount,
      previousBalance: previousBalance,
      newRemainingBalance: newBalance,
      paymentMethod: methodSummary,
      date: now,
      notes: 'سند ${partyType == 'supplier' ? 'صرف' : 'قبض'} #$voucherNo$refLabel$splitTag$extraNote',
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
