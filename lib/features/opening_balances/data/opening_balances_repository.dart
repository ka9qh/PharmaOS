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

  Future<void> deleteLegacyBalance(int id) async {
    await _db.customStatement('DELETE FROM legacy_balances WHERE id = ?;', [id]);
    CloudSyncService.scheduleSync(reason: 'legacy_balance_deleted');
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
