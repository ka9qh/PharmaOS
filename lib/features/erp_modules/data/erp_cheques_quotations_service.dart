// خدمة الربط المحاسبي الذرّي للشيكات (صرف/تحصيل ← سند قبض/صرف + قيود + تحديث الأرصدة)
// وتحويل عروض الأسعار مباشرة إلى فواتير مبيعات (POS) مع حفظ المرجع في قاعدة البيانات - PharmaOS
import 'dart:convert';
import 'package:drift/drift.dart' as drift;
import '../../../core/database/app_database.dart';
import '../../../core/di/service_locator.dart';
import '../../../core/security/audit_logger.dart';
import '../../../core/services/app_refresh_bus.dart';
import '../../../core/services/cloud_sync_service.dart';
import '../../../core/services/onyx_treasury_guard.dart';
import '../../accounting/data/repositories/general_ledger_repository_impl.dart';
import '../../accounting/domain/entities/accounting_entities.dart';

class QuotationLineItem {
  final int medicineId;
  final String medicineName;
  final int quantity;
  final double unitPrice;
  final String unitName;

  const QuotationLineItem({
    required this.medicineId,
    required this.medicineName,
    required this.quantity,
    required this.unitPrice,
    this.unitName = 'حبة',
  });

  double get lineTotal => double.parse((quantity * unitPrice).toStringAsFixed(2));

  Map<String, dynamic> toJson() => {
        'medicine_id': medicineId,
        'medicine_name': medicineName,
        'quantity': quantity,
        'unit_price': unitPrice,
        'unit_name': unitName,
      };

  factory QuotationLineItem.fromJson(Map<String, dynamic> j) => QuotationLineItem(
        medicineId: (j['medicine_id'] as num?)?.toInt() ?? 0,
        medicineName: (j['medicine_name'] ?? '').toString(),
        quantity: (j['quantity'] as num?)?.toInt() ?? 1,
        unitPrice: (j['unit_price'] as num?)?.toDouble() ?? 0.0,
        unitName: (j['unit_name'] ?? 'حبة').toString(),
      );
}

class ChequeClearResult {
  final int chequeId;
  final String chequeNumber;
  final String direction; // 'outgoing' | 'incoming'
  final int partyId;
  final String partyName;
  final int voucherId;
  final int? journalEntryId;
  final double amount;
  final String settlementMethod;

  const ChequeClearResult({
    required this.chequeId,
    required this.chequeNumber,
    required this.direction,
    required this.partyId,
    required this.partyName,
    required this.voucherId,
    this.journalEntryId,
    required this.amount,
    required this.settlementMethod,
  });
}

class QuotationConversionResult {
  final int quotationId;
  final String quotationNumber;
  final int saleId;
  final String invoiceNumber;
  final double totalAmount;
  final double discount;
  final int deductedItemsCount;

  const QuotationConversionResult({
    required this.quotationId,
    required this.quotationNumber,
    required this.saleId,
    required this.invoiceNumber,
    required this.totalAmount,
    required this.discount,
    required this.deductedItemsCount,
  });
}

class ErpChequesQuotationsService {
  final AppDatabase _db;

  ErpChequesQuotationsService([AppDatabase? db]) : _db = db ?? sl<AppDatabase>();

  Future<int?> _resolveExistingUserId(int? requested) async {
    if (requested != null) {
      final r = await _db.customSelect(
        'SELECT id FROM users WHERE id = ? LIMIT 1;',
        variables: [drift.Variable.withInt(requested)],
      ).getSingleOrNull();
      if (r != null) return requested;
    }
    final first = await _db.customSelect('SELECT id FROM users ORDER BY id ASC LIMIT 1;').getSingleOrNull();
    return first?.read<int>('id');
  }

  /// تسجيل شيك جديد (صادر لمورد أو وارد من عميل) مع ربطه بمعرّف الطرف الحقيقي
  Future<int> registerCheque({
    required String chequeNumber,
    required String bankName,
    required String direction, // 'outgoing' | 'incoming'
    int? partyId,
    required String partyName,
    required double amount,
    required String dueDate,
    String currencyCode = 'YER_OLD',
    String? notes,
  }) async {
    if (chequeNumber.trim().isEmpty) {
      throw ArgumentError('رقم الشيك مطلوب');
    }
    if (amount <= 0) {
      throw ArgumentError('مبلغ الشيك يجب أن يكون أكبر من صفر');
    }
    final isOutgoing = direction == 'outgoing';
    final partyType = isOutgoing ? 'supplier' : 'customer';
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    final id = await _db.customInsert(
      'INSERT INTO cheques (cheque_number, bank_name, party_type, party_id, party_name, direction, amount, currency_code, due_date, status, notes, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, \'pending\', ?, ?);',
      variables: [
        drift.Variable.withString(chequeNumber.trim()),
        drift.Variable.withString(bankName.trim()),
        drift.Variable.withString(partyType),
        partyId != null ? drift.Variable.withInt(partyId) : const drift.Variable(null),
        drift.Variable.withString(partyName.trim()),
        drift.Variable.withString(direction),
        drift.Variable.withReal(double.parse(amount.toStringAsFixed(2))),
        drift.Variable.withString(currencyCode),
        drift.Variable.withString(dueDate.trim()),
        notes != null ? drift.Variable.withString(notes.trim()) : const drift.Variable(null),
        drift.Variable.withInt(nowTs),
      ],
    );
    AppRefreshBus.notify('cheque_registered_$id');
    return id;
  }

  /// صرف شيك صادر (لمورد) أو تحصيل شيك وارد (من عميل) داخل معاملة ذرّية واحدة:
  /// - يُنشئ سند صرف حقيقي (`vendor_payments`) أو سند قبض حقيقي (`customer_payments`)
  /// - يُحدّث رصيد المورد/العميل ورصيد الصندوق أو المحفظة تلقائياً (مصدر الحقيقة الواحد)
  /// - يرحّل قيد يومية متوازن في دفتر الأستاذ العام (`journal_entries`)
  /// - يوثّق في `audit_logs` ويطلق `AppRefreshBus`
  Future<ChequeClearResult> clearCheque({
    required int chequeId,
    String settlementMethod = 'نقدي', // 'نقدي' | 'محفظة' | 'تمويل المدير'
    int? walletId,
    int? actingUserId,
    String? notes,
    bool skipTreasuryCheck = false,
  }) async {
    final res = await _db.transaction(() async {
      final row = await _db.customSelect(
        'SELECT * FROM cheques WHERE id = ? LIMIT 1;',
        variables: [drift.Variable.withInt(chequeId)],
      ).getSingleOrNull();
      if (row == null) {
        throw StateError('الشيك غير موجود (#$chequeId).');
      }
      final status = (row.data['status'] ?? 'pending').toString();
      if (status == 'cleared') {
        throw StateError('تم صرف/تحصيل هذا الشيك مسبقاً ولا يمكن تكرار صرفه.');
      }
      if (status == 'bounced') {
        throw StateError('لا يمكن صرف شيك مرفوض/مرتجع.');
      }

      final chequeNo = (row.data['cheque_number'] ?? '').toString();
      final bankName = (row.data['bank_name'] ?? '').toString();
      final direction = (row.data['direction'] ?? 'outgoing').toString();
      final isOutgoing = direction == 'outgoing';
      final partyName = (row.data['party_name'] ?? '').toString().trim();
      int? partyId = (row.data['party_id'] as num?)?.toInt();
      final amount = double.parse((((row.data['amount'] as num?)?.toDouble() ?? 0.0)).toStringAsFixed(2));
      final currencyCode = (row.data['currency_code'] ?? 'YER_OLD').toString();
      if (amount <= 0) {
        throw StateError('مبلغ الشيك غير صالح.');
      }

      // فحص حارس أونكس للصرف النقدي/المحفظة في الشيكات الصادرة للموردين
      if (isOutgoing && !skipTreasuryCheck && settlementMethod != 'تمويل المدير') {
        if (walletId != null) {
          final wInfo = await OnyxTreasuryGuard.getWalletBalance(walletId);
          final wBal = wInfo?.balance ?? 0.0;
          if (amount > wBal + 0.01) {
            throw StateError(
              'رصيد المحفظة المختارة (${wBal.toStringAsFixed(2)} ر.ي) لا يكفي لصرف الشيك (${amount.toStringAsFixed(2)} ر.ي). '
              'اختر محفظة أخرى أو اختر «تمويل المدير».',
            );
          }
        } else {
          final cashBal = await OnyxTreasuryGuard.getAvailableCashInDrawer();
          if (amount > cashBal + 0.01) {
            throw StateError(
              'رصيد الصندوق الحالي (${cashBal.toStringAsFixed(2)} ر.ي) لا يكفي لصرف الشيك (${amount.toStringAsFixed(2)} ر.ي). '
              'اختر «محفظة» بها رصيد أو «تمويل المدير».',
            );
          }
        }
      }

      // ضمان وجود معرّف طرف حقيقي (مورد أو عميل)
      if (partyId == null) {
        if (isOutgoing) {
          final existing = await _db.customSelect(
            'SELECT id FROM suppliers WHERE LOWER(TRIM(name)) = LOWER(TRIM(?)) LIMIT 1;',
            variables: [drift.Variable.withString(partyName)],
          ).getSingleOrNull();
          if (existing != null) {
            partyId = existing.read<int>('id');
          } else {
            partyId = await _db.customInsert(
              'INSERT INTO suppliers (name) VALUES (?);',
              variables: [drift.Variable.withString(partyName.isNotEmpty ? partyName : 'مورد شيك #$chequeNo')],
            );
          }
        } else {
          final existing = await _db.customSelect(
            'SELECT id FROM customers WHERE LOWER(TRIM(name)) = LOWER(TRIM(?)) LIMIT 1;',
            variables: [drift.Variable.withString(partyName)],
          ).getSingleOrNull();
          if (existing != null) {
            partyId = existing.read<int>('id');
          } else {
            partyId = await _db.customInsert(
              'INSERT INTO customers (name) VALUES (?);',
              variables: [drift.Variable.withString(partyName.isNotEmpty ? partyName : 'عميل شيك #$chequeNo')],
            );
          }
        }
      }

      final safeUserId = await _resolveExistingUserId(actingUserId);
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final voucherNote =
          '${isOutgoing ? 'صرف شيك صادر' : 'تحصيل شيك وارد'} #$chequeNo'
          '${bankName.isNotEmpty ? ' ($bankName)' : ''}'
          '${(notes != null && notes.trim().isNotEmpty) ? ' — ${notes.trim()}' : ''}';

      final effectiveMethod = walletId != null ? 'محفظة' : settlementMethod;
      int voucherId;

      if (isOutgoing) {
        // سند صرف حقيقي للمورد (ينقص رصيده الموحد تلقائياً ويظهر في كشف حسابه وفي الفواتير الشاملة)
        voucherId = await _db.customInsert(
          'INSERT INTO vendor_payments (supplier_id, amount, notes, payment_method, wallet_id, recorded_by, currency_code, exchange_rate, created_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, 1.0, ?);',
          variables: [
            drift.Variable.withInt(partyId),
            drift.Variable.withReal(amount),
            drift.Variable.withString(voucherNote),
            drift.Variable.withString(effectiveMethod),
            walletId != null ? drift.Variable.withInt(walletId) : const drift.Variable(null),
            safeUserId != null ? drift.Variable.withInt(safeUserId) : const drift.Variable(null),
            drift.Variable.withString(currencyCode),
            drift.Variable.withInt(nowTs),
          ],
        );
      } else {
        // سند قبض حقيقي من العميل (ينقص دينه الموحد تلقائياً ويُضاف للصندوق أو المحفظة)
        voucherId = await _db.customInsert(
          'INSERT INTO customer_payments (customer_id, amount, wallet_id, payment_method, notes, recorded_by, currency_code, exchange_rate, created_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, 1.0, ?);',
          variables: [
            drift.Variable.withInt(partyId),
            drift.Variable.withReal(amount),
            walletId != null ? drift.Variable.withInt(walletId) : const drift.Variable(null),
            drift.Variable.withString(effectiveMethod),
            drift.Variable.withString(voucherNote),
            safeUserId != null ? drift.Variable.withInt(safeUserId) : const drift.Variable(null),
            drift.Variable.withString(currencyCode),
            drift.Variable.withInt(nowTs),
          ],
        );
      }

      // ترحيل قيد يومية متوازن في دفتر الأستاذ العام
      int? journalId;
      try {
        final gl = GeneralLedgerRepositoryImpl(_db);
        await gl.seedDefaultAccountsIfEmpty();
        final cashOrWalletCode = effectiveMethod == 'تمويل المدير'
            ? '3101'
            : (walletId != null ? '1102' : '1101');
        final cashOrWalletId = await gl.getAccountIdByCode(cashOrWalletCode);
        final partyAccCode = isOutgoing ? '2101' : '1103';
        final partyAccId = await gl.getAccountIdByCode(partyAccCode);
        if (cashOrWalletId != null && partyAccId != null) {
          journalId = await gl.postJournalEntry(
            referenceNumber: 'CHQ-$chequeId-$nowTs',
            date: DateTime.now(),
            description: voucherNote,
            source: isOutgoing ? 'CHEQUE_OUTGOING_CLEAR' : 'CHEQUE_INCOMING_CLEAR',
            sourceId: chequeId,
            createdBy: safeUserId,
            lines: isOutgoing
                ? [
                    JournalEntryLineEntity(
                      id: 0,
                      journalEntryId: 0,
                      accountId: partyAccId,
                      accountName: 'ذمم الموردين',
                      debit: amount,
                      credit: 0,
                    ),
                    JournalEntryLineEntity(
                      id: 0,
                      journalEntryId: 0,
                      accountId: cashOrWalletId,
                      accountName: effectiveMethod,
                      debit: 0,
                      credit: amount,
                    ),
                  ]
                : [
                    JournalEntryLineEntity(
                      id: 0,
                      journalEntryId: 0,
                      accountId: cashOrWalletId,
                      accountName: effectiveMethod,
                      debit: amount,
                      credit: 0,
                    ),
                    JournalEntryLineEntity(
                      id: 0,
                      journalEntryId: 0,
                      accountId: partyAccId,
                      accountName: 'ذمم العملاء',
                      debit: 0,
                      credit: amount,
                    ),
                  ],
          );
        }
      } catch (_) {}

      await _db.customStatement(
        'UPDATE cheques SET status = \'cleared\', party_id = ?, cleared_at = ?, settlement_method = ?, wallet_id = ?, voucher_id = ?, journal_entry_id = ? WHERE id = ?;',
        [partyId, nowTs, effectiveMethod, walletId, voucherId, journalId, chequeId],
      );

      await AuditLogger(_db).log(
        userId: safeUserId,
        actionType: 'CHEQUE_CLEARED',
        tableName: 'cheques',
        recordId: chequeId.toString(),
        newValue: jsonEncode({
          'cheque_number': chequeNo,
          'direction': direction,
          'party_id': partyId,
          'party_name': partyName,
          'amount': amount,
          'settlement_method': effectiveMethod,
          'wallet_id': walletId,
          'voucher_id': voucherId,
          'journal_entry_id': journalId,
        }),
      );

      return ChequeClearResult(
        chequeId: chequeId,
        chequeNumber: chequeNo,
        direction: direction,
        partyId: partyId,
        partyName: partyName,
        voucherId: voucherId,
        journalEntryId: journalId,
        amount: amount,
        settlementMethod: effectiveMethod,
      );
    });

    AppRefreshBus.notify('cheque_cleared_$chequeId');
    CloudSyncService.scheduleSync(reason: 'cheque_cleared_$chequeId');
    return res;
  }

  Future<void> markChequeBounced({
    required int chequeId,
    String? reason,
    int? actingUserId,
  }) async {
    final safeUserId = await _resolveExistingUserId(actingUserId);
    await _db.customStatement(
      'UPDATE cheques SET status = \'bounced\', notes = COALESCE(notes, \'\') || ? WHERE id = ? AND status = \'pending\';',
      [reason != null && reason.trim().isNotEmpty ? ' | مرفوض: ${reason.trim()}' : ' | مرفوض', chequeId],
    );
    await AuditLogger(_db).log(
      userId: safeUserId,
      actionType: 'CHEQUE_BOUNCED',
      tableName: 'cheques',
      recordId: chequeId.toString(),
      newValue: jsonEncode({'reason': reason ?? 'مرفوض'}),
    );
    AppRefreshBus.notify('cheque_bounced_$chequeId');
  }

  /// إنشاء عرض سعر جديد (يدعم ربط عميل وإضافة أصناف دوائية فعلية أو مبلغ إجمالي)
  Future<int> createQuotation({
    int? customerId,
    required String customerName,
    List<QuotationLineItem> items = const [],
    double? manualTotal,
    String currencyCode = 'YER_OLD',
    String notes = '',
  }) async {
    final itemsSum = items.fold<double>(0.0, (s, it) => s + it.lineTotal);
    final total = double.parse((items.isNotEmpty ? itemsSum : (manualTotal ?? 0.0)).toStringAsFixed(2));
    if (customerName.trim().isEmpty || total <= 0) {
      throw ArgumentError('اسم العميل وإجمالي عرض السعر مطلوبان');
    }
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final qNum = 'QT-${DateTime.now().millisecondsSinceEpoch.toString().substring(6)}';

    final id = await _db.customInsert(
      'INSERT INTO quotations (quotation_number, customer_id, customer_name, total_amount, currency_code, status, items_json, notes, created_at) '
      'VALUES (?, ?, ?, ?, ?, \'draft\', ?, ?, ?);',
      variables: [
        drift.Variable.withString(qNum),
        customerId != null ? drift.Variable.withInt(customerId) : const drift.Variable(null),
        drift.Variable.withString(customerName.trim()),
        drift.Variable.withReal(total),
        drift.Variable.withString(currencyCode),
        drift.Variable.withString(jsonEncode(items.map((e) => e.toJson()).toList())),
        drift.Variable.withString(notes.trim()),
        drift.Variable.withInt(nowTs),
      ],
    );
    AppRefreshBus.notify('quotation_created_$id');
    return id;
  }

  /// تحويل عرض سعر مباشرة إلى فاتورة مبيعات فعلية (`sales` + `sale_items` + خصم FEFO إن وُجدت أصناف + GL + حفظ المرجع)
  Future<QuotationConversionResult> convertQuotationToSale({
    required int quotationId,
    String paymentMethod = 'نقدي', // 'نقدي' | 'آجل' | 'محفظة'
    int? walletId,
    int? cashierId,
    double discount = 0.0,
  }) async {
    final result = await _db.transaction(() async {
      final row = await _db.customSelect(
        'SELECT * FROM quotations WHERE id = ? LIMIT 1;',
        variables: [drift.Variable.withInt(quotationId)],
      ).getSingleOrNull();
      if (row == null) {
        throw StateError('عرض السعر غير موجود (#$quotationId).');
      }
      if ((row.data['status'] ?? '').toString() == 'converted') {
        throw StateError('تم تحويل عرض السعر هذا إلى فاتورة مسبقاً (${row.data['converted_invoice_number'] ?? ''}).');
      }

      final qNum = (row.data['quotation_number'] ?? 'QT-$quotationId').toString();
      final customerName = (row.data['customer_name'] ?? '').toString().trim();
      int? customerId = (row.data['customer_id'] as num?)?.toInt();
      final grossTotal = double.parse((((row.data['total_amount'] as num?)?.toDouble() ?? 0.0)).toStringAsFixed(2));
      final safeDiscount = double.parse(discount.clamp(0.0, grossTotal).toStringAsFixed(2));
      final netTotal = double.parse((grossTotal - safeDiscount).toStringAsFixed(2));
      if (netTotal <= 0) {
        throw StateError('صافي فاتورة عرض السعر يجب أن يكون أكبر من صفر.');
      }

      // في حال البيع الآجل نضمن وجود سجل عميل حقيقي مربوط بالفاتورة
      if (customerId == null && (paymentMethod == 'آجل' || customerName.isNotEmpty)) {
        final existingCust = await _db.customSelect(
          'SELECT id FROM customers WHERE LOWER(TRIM(name)) = LOWER(TRIM(?)) LIMIT 1;',
          variables: [drift.Variable.withString(customerName)],
        ).getSingleOrNull();
        if (existingCust != null) {
          customerId = existingCust.read<int>('id');
        } else if (paymentMethod == 'آجل') {
          customerId = await _db.customInsert(
            'INSERT INTO customers (name) VALUES (?);',
            variables: [drift.Variable.withString(customerName.isNotEmpty ? customerName : 'عميل عرض $qNum')],
          );
        }
      }

      final safeCashierId = await _resolveExistingUserId(cashierId);
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final invoiceNo = 'INV-QT-${DateTime.now().millisecondsSinceEpoch.toString().substring(6)}-$quotationId';

      final saleId = await _db.customInsert(
        'INSERT INTO sales (invoice_number, cashier_id, customer_id, total_amount, sub_total, tax_amount, discount, payment_method, wallet_id, status, created_at) '
        'VALUES (?, ?, ?, ?, ?, 0.0, ?, ?, ?, \'completed\', ?);',
        variables: [
          drift.Variable.withString(invoiceNo),
          safeCashierId != null ? drift.Variable.withInt(safeCashierId) : const drift.Variable(null),
          customerId != null ? drift.Variable.withInt(customerId) : const drift.Variable(null),
          drift.Variable.withReal(netTotal),
          drift.Variable.withReal(grossTotal),
          drift.Variable.withReal(safeDiscount),
          drift.Variable.withString(walletId != null ? 'محفظة' : paymentMethod),
          walletId != null ? drift.Variable.withInt(walletId) : const drift.Variable(null),
          drift.Variable.withInt(nowTs),
        ],
      );

      // خصم FEFO وبنود الفاتورة إذا كان عرض السعر يحتوي أصنافاً تفصيلية
      int deductedItems = 0;
      final rawItems = (row.data['items_json'] ?? '[]').toString();
      try {
        final decoded = jsonDecode(rawItems);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is! Map<String, dynamic>) continue;
            final item = QuotationLineItem.fromJson(entry);
            if (item.medicineId <= 0 || item.quantity <= 0) continue;

            // التحقق من توفر الكمية والخصم بمنطق FEFO بدون كميات سالبة
            final batches = await _db.customSelect(
              'SELECT id, quantity FROM batches WHERE medicine_id = ? AND quantity > 0 ORDER BY expiry_date ASC, id ASC;',
              variables: [drift.Variable.withInt(item.medicineId)],
            ).get();
            final avail = batches.fold<int>(0, (s, b) => s + b.read<int>('quantity'));
            if (avail < item.quantity) {
              throw StateError(
                'الكمية المتوفرة للصنف (${item.medicineName}) هي $avail فقط، والمطلوب في عرض السعر ${item.quantity}.',
              );
            }

            int remaining = item.quantity;
            for (final b in batches) {
              if (remaining <= 0) break;
              final bid = b.read<int>('id');
              final bQty = b.read<int>('quantity');
              final take = remaining <= bQty ? remaining : bQty;
              await _db.customStatement(
                'UPDATE batches SET quantity = quantity - ? WHERE id = ? AND quantity >= ?;',
                [take, bid, take],
              );
              final lineSub = double.parse((take * item.unitPrice).toStringAsFixed(2));
              await _db.customInsert(
                'INSERT INTO sale_items (sale_id, medicine_id, batch_id, quantity, unit_price, subtotal, tax_rate, tax_amount, total, unit_name, conversion_factor, selected_quantity) '
                'VALUES (?, ?, ?, ?, ?, ?, 0.0, 0.0, ?, ?, 1, ?);',
                variables: [
                  drift.Variable.withInt(saleId),
                  drift.Variable.withInt(item.medicineId),
                  drift.Variable.withInt(bid),
                  drift.Variable.withInt(take),
                  drift.Variable.withReal(item.unitPrice),
                  drift.Variable.withReal(lineSub),
                  drift.Variable.withReal(lineSub),
                  drift.Variable.withString(item.unitName),
                  drift.Variable.withInt(take),
                ],
              );
              remaining -= take;
              deductedItems++;
            }
          }
        }
      } catch (e) {
        if (e is StateError) rethrow;
      }

      // ترحيل قيد يومية الإيرادات في دفتر الأستاذ العام
      try {
        final gl = GeneralLedgerRepositoryImpl(_db);
        await gl.seedDefaultAccountsIfEmpty();
        final debitCode = paymentMethod == 'آجل'
            ? '1103'
            : (walletId != null ? '1102' : '1101');
        final debitAccId = await gl.getAccountIdByCode(debitCode);
        final revAccId = await gl.getAccountIdByCode('4101');
        if (debitAccId != null && revAccId != null) {
          await gl.postJournalEntry(
            referenceNumber: invoiceNo,
            date: DateTime.now(),
            description: 'فاتورة مبيعات محوّلة من عرض سعر $qNum — $customerName',
            source: 'QUOTATION_SALE',
            sourceId: saleId,
            createdBy: safeCashierId,
            lines: [
              JournalEntryLineEntity(
                id: 0,
                journalEntryId: 0,
                accountId: debitAccId,
                accountName: paymentMethod,
                debit: netTotal,
                credit: 0,
              ),
              JournalEntryLineEntity(
                id: 0,
                journalEntryId: 0,
                accountId: revAccId,
                accountName: 'إيرادات المبيعات',
                debit: 0,
                credit: netTotal,
              ),
            ],
          );
        }
      } catch (_) {}

      await _db.customStatement(
        'UPDATE quotations SET status = \'converted\', customer_id = COALESCE(customer_id, ?), converted_sale_id = ?, converted_invoice_number = ?, converted_at = ? WHERE id = ?;',
        [customerId, saleId, invoiceNo, nowTs, quotationId],
      );

      await AuditLogger(_db).log(
        userId: safeCashierId,
        actionType: 'QUOTATION_CONVERTED_TO_SALE',
        tableName: 'quotations',
        recordId: quotationId.toString(),
        newValue: jsonEncode({
          'quotation_number': qNum,
          'sale_id': saleId,
          'invoice_number': invoiceNo,
          'total_amount': netTotal,
          'payment_method': walletId != null ? 'محفظة' : paymentMethod,
          'deducted_items': deductedItems,
        }),
      );

      return QuotationConversionResult(
        quotationId: quotationId,
        quotationNumber: qNum,
        saleId: saleId,
        invoiceNumber: invoiceNo,
        totalAmount: netTotal,
        discount: safeDiscount,
        deductedItemsCount: deductedItems,
      );
    });

    AppRefreshBus.notify('quotation_converted_$quotationId');
    CloudSyncService.scheduleSync(reason: 'quotation_converted_$quotationId');
    return result;
  }
}
