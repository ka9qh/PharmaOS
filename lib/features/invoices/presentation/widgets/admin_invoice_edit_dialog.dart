// نافذة تعديل جميع الفواتير — للمدير فقط (Admin-Only Invoice Edit Dialog) - PharmaOS
// تدعم تعديل: المبيعات | المشتريات | مرتجعات المبيعات | مرتجعات الموردين | الديون/الفواتير السابقة
// مع إلزامية ذكر سبب التعديل وتنفيذ التعديل داخل Transaction ذرّية موثقة في audit_logs.

import 'package:drift/drift.dart' as drift;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/security/role_guard.dart';
import '../../../auth/domain/entities/auth_entity.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../data/services/admin_invoice_editor_service.dart';

class _EditableLineRow {
  final int lineId;
  final int medicineId;
  final String medicineName;
  final int batchId;
  final TextEditingController qtyCtrl;
  final TextEditingController priceCtrl;

  _EditableLineRow({
    required this.lineId,
    required this.medicineId,
    required this.medicineName,
    required this.batchId,
    required int qty,
    required double unitPrice,
  })  : qtyCtrl = TextEditingController(text: '$qty'),
        priceCtrl = TextEditingController(text: unitPrice.toStringAsFixed(2));

  void dispose() {
    qtyCtrl.dispose();
    priceCtrl.dispose();
  }
}

class AdminInvoiceEditDialog {
  /// فتح نافذة تعديل فاتورة (SALE | PURCHASE | CUSTOMER_RETURN | SUPPLIER_RETURN) للمدير فقط
  static Future<bool> showForInvoice(
    BuildContext context, {
    required AuthUser? currentUser,
    required String invoiceKind, // 'SALE' | 'PURCHASE' | 'CUSTOMER_RETURN' | 'SUPPLIER_RETURN'
    required int recordId,
    required String invoiceNumber,
  }) async {
    if (currentUser == null || !RoleGuard.isAdminRole(currentUser.role) || !currentUser.can(AppPermission.editInvoice)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('مرفوض أمنياً: تعديل الفواتير متاح للمدير فقط (Admin/Owner Only).'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return false;
    }

    final db = sl<AppDatabase>();
    final editor = sl<AdminInvoiceEditorService>();
    final lines = <_EditableLineRow>[];
    String paymentMethod = 'نقدي';
    String settlementMethod = 'deduct_balance';
    final extraCtrl = TextEditingController(text: '0'); // discount للمبيعات | paidAmount للمشتريات
    final refOrReasonCtrl = TextEditingController();
    final editReasonCtrl = TextEditingController();

    try {
      if (invoiceKind == 'SALE') {
        final s = await (db.select(db.sales)..where((t) => t.id.equals(recordId))).getSingle();
        paymentMethod = s.paymentMethod;
        extraCtrl.text = s.discount.toStringAsFixed(2);
        final rows = await (db.select(db.saleItems).join([
          drift.innerJoin(db.medicines, db.medicines.id.equalsExp(db.saleItems.medicineId)),
        ])..where(db.saleItems.saleId.equals(recordId))).get();
        for (final r in rows) {
          final it = r.readTable(db.saleItems);
          final med = r.readTable(db.medicines);
          lines.add(_EditableLineRow(
            lineId: it.id,
            medicineId: it.medicineId,
            medicineName: med.nameAr,
            batchId: it.batchId ?? 0,
            qty: it.quantity,
            unitPrice: it.unitPrice,
          ));
        }
      } else if (invoiceKind == 'PURCHASE') {
        final p = await (db.select(db.purchases)..where((t) => t.id.equals(recordId))).getSingle();
        paymentMethod = p.paymentMethod;
        extraCtrl.text = p.paidAmount.toStringAsFixed(2);
        refOrReasonCtrl.text = p.supplierInvoiceRef ?? '';
        final rows = await (db.select(db.purchaseItems).join([
          drift.innerJoin(db.medicines, db.medicines.id.equalsExp(db.purchaseItems.medicineId)),
        ])..where(db.purchaseItems.purchaseId.equals(recordId))).get();
        for (final r in rows) {
          final it = r.readTable(db.purchaseItems);
          final med = r.readTable(db.medicines);
          lines.add(_EditableLineRow(
            lineId: it.id,
            medicineId: it.medicineId,
            medicineName: med.nameAr,
            batchId: it.batchId,
            qty: it.quantity,
            unitPrice: it.unitCost,
          ));
        }
      } else if (invoiceKind == 'CUSTOMER_RETURN') {
        final ret = await (db.select(db.returns)..where((t) => t.id.equals(recordId))).getSingle();
        paymentMethod = ret.paymentMethod;
        refOrReasonCtrl.text = ret.reason ?? '';
        final rows = await (db.select(db.returnItems).join([
          drift.innerJoin(db.medicines, db.medicines.id.equalsExp(db.returnItems.medicineId)),
        ])..where(db.returnItems.returnId.equals(recordId))).get();
        for (final r in rows) {
          final it = r.readTable(db.returnItems);
          final med = r.readTable(db.medicines);
          int resolvedBatchId = 0;
          if (it.originalSaleItemId != null) {
            final si = await (db.select(db.saleItems)..where((s) => s.id.equals(it.originalSaleItemId!))).getSingleOrNull();
            resolvedBatchId = si?.batchId ?? 0;
          }
          lines.add(_EditableLineRow(
            lineId: it.id,
            medicineId: it.medicineId,
            medicineName: med.nameAr,
            batchId: resolvedBatchId,
            qty: it.quantity,
            unitPrice: it.unitPrice,
          ));
        }
      } else if (invoiceKind == 'SUPPLIER_RETURN') {
        final header = await db.customSelect(
          'SELECT * FROM supplier_returns WHERE id = ? LIMIT 1;',
          variables: [drift.Variable.withInt(recordId)],
        ).getSingle();
        settlementMethod = header.readNullable<String>('settlement_method') ?? 'deduct_balance';
        refOrReasonCtrl.text = header.readNullable<String>('reason') ?? '';
        final rows = await db.customSelect(
          '''
          SELECT sri.*, COALESCE(m.name_ar, 'صنف #' || sri.medicine_id) AS med_name
          FROM supplier_return_items sri
          LEFT JOIN medicines m ON m.id = sri.medicine_id
          WHERE sri.supplier_return_id = ?;
          ''',
          variables: [drift.Variable.withInt(recordId)],
        ).get();
        for (final r in rows) {
          lines.add(_EditableLineRow(
            lineId: r.read<int>('id'),
            medicineId: r.read<int>('medicine_id'),
            medicineName: r.read<String>('med_name'),
            batchId: r.read<int>('batch_id'),
            qty: r.read<int>('quantity'),
            unitPrice: (r.data['unit_cost'] as num?)?.toDouble() ?? 0.0,
          ));
        }
      }
    } catch (e) {
      extraCtrl.dispose();
      refOrReasonCtrl.dispose();
      editReasonCtrl.dispose();
      for (final l in lines) {
        l.dispose();
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر تحميل بيانات الفاتورة للتعديل: $e'), backgroundColor: Colors.red),
        );
      }
      return false;
    }

    if (!context.mounted) return false;

    bool saving = false;
    bool saved = false;
    final fmt = NumberFormat('#,##0.##', 'en');

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          double liveSub = 0.0;
          for (final l in lines) {
            final q = int.tryParse(l.qtyCtrl.text.trim()) ?? 0;
            final p = double.tryParse(l.priceCtrl.text.trim()) ?? 0.0;
            liveSub += q * p;
          }
          final extraVal = double.tryParse(extraCtrl.text.trim()) ?? 0.0;
          final liveNet = invoiceKind == 'SALE' ? (liveSub - extraVal).clamp(0.0, double.infinity) : liveSub;

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              title: Row(
                children: [
                  const Icon(Icons.admin_panel_settings_rounded, color: Color(0xFF7C3AED), size: 26),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('تعديل الفاتورة (للمدير فقط): $invoiceNumber', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        const Text(
                          'يُعكس الأثر المخزني والمالي القديم ويُطبق الجديد داخل معاملة ذرّية مع توثيق كامل في audit_log',
                          style: TextStyle(fontSize: 11, color: Colors.blueGrey),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 680,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // حقول الرأس حسب النوع
                      Row(
                        children: [
                          if (invoiceKind == 'SALE' || invoiceKind == 'PURCHASE' || invoiceKind == 'CUSTOMER_RETURN')
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                value: const ['نقدي', 'آجل', 'محفظة'].contains(paymentMethod) ? paymentMethod : 'نقدي',
                                decoration: const InputDecoration(labelText: 'طريقة الدفع', border: OutlineInputBorder(), isDense: true),
                                items: const [
                                  DropdownMenuItem(value: 'نقدي', child: Text('نقدي')),
                                  DropdownMenuItem(value: 'آجل', child: Text('آجل')),
                                  DropdownMenuItem(value: 'محفظة', child: Text('محفظة')),
                                ],
                                onChanged: (v) {
                                  if (v != null) setDlg(() => paymentMethod = v);
                                },
                              ),
                            ),
                          if (invoiceKind == 'SUPPLIER_RETURN')
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                value: settlementMethod,
                                decoration: const InputDecoration(labelText: 'طريقة التسوية', border: OutlineInputBorder(), isDense: true),
                                items: const [
                                  DropdownMenuItem(value: 'deduct_balance', child: Text('خصم من حساب المورد')),
                                  DropdownMenuItem(value: 'cash_refund', child: Text('استرداد نقدي')),
                                  DropdownMenuItem(value: 'replacement', child: Text('تعويض ببضاعة')),
                                ],
                                onChanged: (v) {
                                  if (v != null) setDlg(() => settlementMethod = v);
                                },
                              ),
                            ),
                          if (invoiceKind == 'SALE' || invoiceKind == 'PURCHASE') ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: extraCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                onChanged: (_) => setDlg(() {}),
                                decoration: InputDecoration(
                                  labelText: invoiceKind == 'SALE' ? 'الخصم (ر.ي)' : 'المبلغ المدفوع (ر.ي)',
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                          if (invoiceKind != 'SALE') ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: refOrReasonCtrl,
                                decoration: InputDecoration(
                                  labelText: invoiceKind == 'PURCHASE' ? 'مرجع فاتورة المورد' : 'سبب المرتجع',
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),

                      const Text('الأصناف والكميات (بالوحدة الأساسية للدفعة):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 6),
                      ...List.generate(lines.length, (i) {
                        final row = lines[i];
                        return Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: Text(
                                  '${row.medicineName} (دفعة #${row.batchId})',
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 85,
                                child: TextField(
                                  controller: row.qtyCtrl,
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) => setDlg(() {}),
                                  decoration: const InputDecoration(labelText: 'الكمية', border: OutlineInputBorder(), isDense: true),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 110,
                                child: TextField(
                                  controller: row.priceCtrl,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  onChanged: (_) => setDlg(() {}),
                                  decoration: const InputDecoration(labelText: 'السعر/التكلفة', border: OutlineInputBorder(), isDense: true),
                                ),
                              ),
                              if (lines.length > 1)
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, color: Colors.red, size: 19),
                                  onPressed: () => setDlg(() => lines.removeAt(i).dispose()),
                                ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 10),

                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('الإجمالي الصافي الجديد بعد التعديل:', style: TextStyle(fontWeight: FontWeight.bold)),
                            Text('${fmt.format(liveNet)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF1D4ED8))),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      TextField(
                        controller: editReasonCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'سبب التعديل (إلزامي للتوثيق في سجل الرقابة audit_log) *',
                          hintText: 'مثال: تصحيح خطأ إدخال كمية أو سعر أو خصم...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(ctx),
                  child: const Text('إلغاء'),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF7C3AED)),
                  icon: saving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.verified_user_outlined),
                  label: const Text('اعتماد التعديل وتحديث النظام'),
                  onPressed: saving
                      ? null
                      : () async {
                          if (editReasonCtrl.text.trim().isEmpty) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(content: Text('يرجى كتابة سبب التعديل أولاً (إلزامي لسجل الرقابة)'), backgroundColor: Colors.red),
                            );
                            return;
                          }
                          final parsedLines = lines
                              .map((r) => EditableInvoiceLineInput(
                                    lineId: r.lineId,
                                    medicineId: r.medicineId,
                                    medicineName: r.medicineName,
                                    batchId: r.batchId,
                                    quantity: int.tryParse(r.qtyCtrl.text.trim()) ?? 0,
                                    unitPrice: double.tryParse(r.priceCtrl.text.trim()) ?? 0.0,
                                  ))
                              .toList();

                          setDlg(() => saving = true);
                          try {
                            if (invoiceKind == 'SALE') {
                              await editor.editSaleInvoice(
                                saleId: recordId,
                                updatedLines: parsedLines,
                                discount: double.tryParse(extraCtrl.text.trim()) ?? 0.0,
                                paymentMethod: paymentMethod,
                                editReason: editReasonCtrl.text.trim(),
                                actingUserId: currentUser.id,
                                actingRole: currentUser.role,
                              );
                            } else if (invoiceKind == 'PURCHASE') {
                              await editor.editPurchaseInvoice(
                                purchaseId: recordId,
                                updatedLines: parsedLines,
                                paidAmount: double.tryParse(extraCtrl.text.trim()) ?? 0.0,
                                supplierInvoiceRef: refOrReasonCtrl.text.trim(),
                                paymentMethod: paymentMethod,
                                editReason: editReasonCtrl.text.trim(),
                                actingUserId: currentUser.id,
                                actingRole: currentUser.role,
                              );
                            } else if (invoiceKind == 'CUSTOMER_RETURN') {
                              await editor.editCustomerReturn(
                                returnId: recordId,
                                updatedLines: parsedLines,
                                returnReason: refOrReasonCtrl.text.trim(),
                                paymentMethod: paymentMethod,
                                editReason: editReasonCtrl.text.trim(),
                                actingUserId: currentUser.id,
                                actingRole: currentUser.role,
                              );
                            } else if (invoiceKind == 'SUPPLIER_RETURN') {
                              await editor.editSupplierReturn(
                                supplierReturnId: recordId,
                                updatedLines: parsedLines,
                                returnReason: refOrReasonCtrl.text.trim(),
                                settlementMethod: settlementMethod,
                                editReason: editReasonCtrl.text.trim(),
                                actingUserId: currentUser.id,
                                actingRole: currentUser.role,
                              );
                            }
                            saved = true;
                            if (ctx.mounted) Navigator.pop(ctx);
                          } catch (e) {
                            setDlg(() => saving = false);
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(content: Text('تعذر التعديل: $e'), backgroundColor: Colors.red),
                              );
                            }
                          }
                        },
                ),
              ],
            ),
          );
        },
      ),
    );

    extraCtrl.dispose();
    refOrReasonCtrl.dispose();
    editReasonCtrl.dispose();
    for (final l in lines) {
      l.dispose();
    }
    return saved;
  }

  /// فتح نافذة تعديل دين قديم / فاتورة سابقة للمدير فقط
  static Future<bool> showForLegacyBalance(
    BuildContext context, {
    required AuthUser? currentUser,
    required LegacyBalanceEntity balance,
    required List<ExchangeRateEntity> currencies,
  }) async {
    if (currentUser == null || !RoleGuard.isAdminRole(currentUser.role) || !currentUser.can(AppPermission.editInvoice)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('مرفوض أمنياً: تعديل الديون والفواتير السابقة متاح للمدير فقط.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return false;
    }

    final invCtrl = TextEditingController(text: balance.invoiceNumber ?? '');
    final amountCtrl = TextEditingController(text: balance.amount.toStringAsFixed(2));
    final notesCtrl = TextEditingController(text: balance.notes ?? '');
    final editReasonCtrl = TextEditingController();
    String direction = balance.direction;
    String currency = currencies.any((c) => c.code == balance.currencyCode) ? balance.currencyCode : 'YER_OLD';
    DateTime docDate = DateTime.tryParse(balance.docDate) ?? DateTime.now();
    bool saving = false;
    bool saved = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                const Icon(Icons.admin_panel_settings_rounded, color: Color(0xFF7C3AED)),
                const SizedBox(width: 8),
                Expanded(child: Text('تعديل دين/فاتورة سابقة (للمدير فقط) — ${balance.partyName}', style: const TextStyle(fontSize: 15))),
              ],
            ),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      value: direction,
                      decoration: const InputDecoration(labelText: 'الاتجاه المحاسبي', border: OutlineInputBorder(), isDense: true),
                      items: const [
                        DropdownMenuItem(value: 'credit_payable', child: Text('دائن (علينا للمورد / له عندنا)')),
                        DropdownMenuItem(value: 'debit_receivable', child: Text('مدين (لنا عند المورد / عليه لنا)')),
                      ],
                      onChanged: (v) {
                        if (v != null) setDlg(() => direction = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: amountCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'المبلغ *', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: currency,
                            decoration: const InputDecoration(labelText: 'العملة', border: OutlineInputBorder(), isDense: true),
                            items: (currencies.isNotEmpty
                                    ? currencies.map((c) => DropdownMenuItem(value: c.code, child: Text(c.code)))
                                    : const [DropdownMenuItem(value: 'YER_OLD', child: Text('YER_OLD'))])
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setDlg(() => currency = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: invCtrl,
                            decoration: const InputDecoration(labelText: 'رقم الفاتورة (اختياري)', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: ctx,
                                initialDate: docDate,
                                firstDate: DateTime(2015),
                                lastDate: DateTime(2035),
                              );
                              if (picked != null) setDlg(() => docDate = picked);
                            },
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'التاريخ',
                                border: OutlineInputBorder(),
                                isDense: true,
                                suffixIcon: Icon(Icons.calendar_today, size: 16),
                              ),
                              child: Text(DateFormat('yyyy-MM-dd').format(docDate)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(labelText: 'البيان / الملاحظات', border: OutlineInputBorder(), isDense: true),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: editReasonCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'سبب التعديل (إلزامي للتوثيق في audit_log) *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF7C3AED)),
                icon: saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check),
                label: const Text('حفظ التعديل وتوثيقه'),
                onPressed: saving
                    ? null
                    : () async {
                        if (editReasonCtrl.text.trim().isEmpty) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('يرجى إدخال سبب التعديل'), backgroundColor: Colors.red),
                          );
                          return;
                        }
                        final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                        if (amt <= 0) return;
                        setDlg(() => saving = true);
                        try {
                          await sl<AdminInvoiceEditorService>().editLegacyBalance(
                            legacyId: balance.id,
                            invoiceNumber: invCtrl.text.trim(),
                            direction: direction,
                            amount: amt,
                            currencyCode: currency,
                            docDate: DateFormat('yyyy-MM-dd').format(docDate),
                            notes: notesCtrl.text.trim(),
                            editReason: editReasonCtrl.text.trim(),
                            actingUserId: currentUser.id,
                            actingRole: currentUser.role,
                          );
                          saved = true;
                          if (ctx.mounted) Navigator.pop(ctx);
                        } catch (e) {
                          setDlg(() => saving = false);
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text('فشل التعديل: $e'), backgroundColor: Colors.red),
                            );
                          }
                        }
                      },
              ),
            ],
          ),
        ),
      ),
    );

    invCtrl.dispose();
    amountCtrl.dispose();
    notesCtrl.dispose();
    editReasonCtrl.dispose();
    return saved;
  }
}
