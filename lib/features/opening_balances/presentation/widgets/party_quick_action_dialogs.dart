// نوافذ الإجراءات السريعة الموحّدة داخل صفحة المورد والعميل (إضافة دين قديم بالصورة + AI | تسديد/قبض دفعة) - PharmaOS
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/widgets/original_document_viewer_dialog.dart';
import '../../../ai_scanner/data/ai_document_scanner_service.dart';
import '../../../ai_scanner/presentation/screens/ai_document_review_screen.dart';
import '../../data/opening_balances_repository.dart';

/// نافذة إضافة دين/فاتورة قديمة لجهة محددة مسبقاً (مورد أو عميل) مع خيار إرفاق صورة + تحليل Gemini AI
Future<bool> showAddPartyLegacyBalanceDialog(
  BuildContext context, {
  required String partyType, // 'supplier' | 'customer'
  required int partyId,
  required String partyName,
}) async {
  final repo = sl<OpeningBalancesRepository>();
  final scanner = sl<AiDocumentScannerService>();
  final currencies = await repo.getExchangeRates();
  if (!context.mounted) return false;

  final isSupplier = partyType == 'supplier';
  String direction = isSupplier ? 'credit_payable' : 'debit_receivable';
  String currencyCode = currencies.isNotEmpty ? currencies.first.code : 'YER_OLD';
  DateTime selectedDate = DateTime.now();

  final invCtrl = TextEditingController();
  final amountCtrl = TextEditingController();
  final notesCtrl = TextEditingController();

  File? attachedFile;
  bool analyzing = false;
  bool saving = false;
  String? aiStatus;
  bool savedOk = false;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) {
        final dateStr = DateFormat('yyyy-MM-dd').format(selectedDate);
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Icon(Icons.history_rounded, color: isSupplier ? const Color(0xFF7C3AED) : const Color(0xFF059669)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isSupplier ? 'إضافة دين / فاتورة قديمة للمورد' : 'إضافة دين / فاتورة قديمة للعميل',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        partyName,
                        style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFBBF7D0)),
                      ),
                      child: const Text(
                        'قاعدة محاسبية: تُسجَّل كـ «رصيد افتتاحي / فاتورة سابقة» في كشف الحساب الموحّد دون التأثير على المخزون أو الصندوق النقدي.',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF166534)),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // إرفاق صورة + تحليل بالذكاء الاصطناعي
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                icon: const Icon(Icons.attach_file_rounded, size: 17),
                                label: Text(attachedFile == null ? 'إرفاق صورة الفاتورة (اختياري)' : 'تغيير الصورة المرفقة'),
                                onPressed: analyzing
                                    ? null
                                    : () async {
                                        final picked = await FilePicker.platform.pickFiles(
                                          type: FileType.custom,
                                          allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
                                        );
                                        if (picked != null && picked.files.single.path != null) {
                                          setDlg(() {
                                            attachedFile = File(picked.files.single.path!);
                                            aiStatus = 'تم إرفاق الصورة — ستُحفظ تلقائياً داخل سجل الفاتورة والأرشيف.';
                                          });
                                        }
                                      },
                              ),
                              FilledButton.tonalIcon(
                                icon: analyzing
                                    ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                                    : const Icon(Icons.auto_awesome, size: 17),
                                label: const Text('تحليل كامل بجدول وتفاصيل الصورة (AI)'),
                                onPressed: analyzing
                                    ? null
                                    : () async {
                                        // فتح شاشة المراجعة والتحرير الكاملة بجانب الصورة الأصلية لضمان استخراج كافة أسطر الكشف والجداول والتفقيد بالحروف بدون اختصار!
                                        Navigator.pop(ctx);
                                        if (!context.mounted) return;
                                        await Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => AiDocumentReviewScreen(
                                              initialTabIndex: 0,
                                              autoStartPicker: attachedFile == null,
                                              initialFiles: attachedFile != null ? [attachedFile!] : null,
                                              initialSupplierId: isSupplier ? partyId : null,
                                              initialCustomerId: !isSupplier ? partyId : null,
                                              initialRouteMode: isSupplier ? 'supplier_debt' : 'customer_debt',
                                            ),
                                          ),
                                        );
                                        savedOk = true;
                                      },
                              ),
                              if (attachedFile != null)
                                IconButton(
                                  tooltip: 'معاينة الصورة',
                                  icon: const Icon(Icons.visibility_outlined, color: Color(0xFF0284C7)),
                                  onPressed: () => OriginalDocumentViewerDialog.show(
                                    ctx,
                                    imagePath: attachedFile!.path,
                                    title: 'معاينة صورة الفاتورة المرفقة',
                                  ),
                                ),
                            ],
                          ),
                          if (aiStatus != null) ...[
                            const SizedBox(height: 6),
                            Text(aiStatus!, style: const TextStyle(fontSize: 11.5, color: Color(0xFF334155))),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // الاتجاه
                    DropdownButtonFormField<String>(
                      value: direction,
                      decoration: const InputDecoration(
                        labelText: 'نوع / اتجاه الرصيد',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: isSupplier
                          ? const [
                              DropdownMenuItem(value: 'credit_payable', child: Text('علينا للمورد (دائن / دين سابق علينا)')),
                              DropdownMenuItem(value: 'debit_receivable', child: Text('لنا عند المورد (مدين / رصيد لنا)')),
                            ]
                          : const [
                              DropdownMenuItem(value: 'debit_receivable', child: Text('عليه لنا (مدين / دين سابق على العميل)')),
                              DropdownMenuItem(value: 'credit_payable', child: Text('له عندنا (دائن / رصيد مقدم للعميل)')),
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
                            decoration: const InputDecoration(
                              labelText: 'المبلغ *',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: currencies.any((c) => c.code == currencyCode)
                                ? currencyCode
                                : (currencies.isNotEmpty ? currencies.first.code : 'YER_OLD'),
                            decoration: const InputDecoration(
                              labelText: 'العملة',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: currencies
                                .map((c) => DropdownMenuItem(value: c.code, child: Text('${c.code} (${c.symbol})')))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setDlg(() => currencyCode = v);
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
                            decoration: InputDecoration(
                              labelText: isSupplier ? 'رقم الفاتورة (اختياري)' : 'رقم الفاتورة / المرجع',
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: ctx,
                                initialDate: selectedDate,
                                firstDate: DateTime(2015),
                                lastDate: DateTime.now().add(const Duration(days: 365)),
                              );
                              if (picked != null) setDlg(() => selectedDate = picked);
                            },
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'تاريخ المستند',
                                border: OutlineInputBorder(),
                                isDense: true,
                                suffixIcon: Icon(Icons.calendar_today, size: 16),
                              ),
                              child: Text(dateStr, style: const TextStyle(fontSize: 13)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'البيان / الملاحظات',
                        border: OutlineInputBorder(),
                        isDense: true,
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
                icon: saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check_rounded),
                label: const Text('حفظ في الحساب الموحّد'),
                onPressed: saving
                    ? null
                    : () async {
                        final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                        if (amt <= 0) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('يرجى إدخال مبلغ صحيح أكبر من صفر'), backgroundColor: Colors.red),
                          );
                          return;
                        }
                        setDlg(() => saving = true);
                        try {
                          final newId = await repo.addLegacyBalance(
                            partyType: partyType,
                            partyId: partyId,
                            partyName: partyName,
                            invoiceNumber: invCtrl.text.trim().isEmpty ? null : invCtrl.text.trim(),
                            direction: direction,
                            amount: amt,
                            currencyCode: currencyCode,
                            docDate: dateStr,
                            notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                          );
                          if (attachedFile != null) {
                            await scanner.saveAndArchiveAttachment(
                              sourceFile: attachedFile!,
                              docType: 'legacy_balance',
                              partyType: partyType,
                              partyId: partyId,
                              partyName: partyName,
                              referenceNumber: invCtrl.text.trim().isEmpty ? 'LEG-$newId' : invCtrl.text.trim(),
                              linkedTable: 'legacy_balances',
                              linkedRecordId: newId,
                              aiSummary: notesCtrl.text.trim(),
                            );
                          }
                          savedOk = true;
                          if (ctx.mounted) Navigator.pop(ctx);
                        } catch (e) {
                          setDlg(() => saving = false);
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text('تعذر الحفظ: $e'), backgroundColor: Colors.red),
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

  invCtrl.dispose();
  amountCtrl.dispose();
  notesCtrl.dispose();
  return savedOk;
}

/// نافذة تسديد دفعة لمورد أو قبض دفعة من عميل مباشرة من الصفحة الموحّدة مع إصدار سند رسمي وتحديث فوري
Future<DebtSettlementReceipt?> showSettlePartyDebtDialog(
  BuildContext context, {
  required String partyType, // 'supplier' | 'customer'
  required int partyId,
  required String partyName,
  required double currentBalance,
  String? initialRef,
  int userId = 1,
}) async {
  final isSupplier = partyType == 'supplier';
  final fmt = NumberFormat('#,##0.##', 'en');
  final amountCtrl = TextEditingController(
    text: currentBalance > 0 ? currentBalance.toStringAsFixed(0) : '',
  );
  final refCtrl = TextEditingController(text: initialRef ?? '');
  final notesCtrl = TextEditingController();
  String paymentMethod = 'نقدي';
  bool saving = false;
  DebtSettlementReceipt? receipt;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(
                isSupplier ? Icons.payments_rounded : Icons.price_check_rounded,
                color: isSupplier ? const Color(0xFF0284C7) : const Color(0xFF059669),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isSupplier ? 'سند صرف / تسديد دفعة للمورد' : 'سند قبض / تحصيل دفعة من العميل',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    Text(partyName, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                  ],
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: currentBalance > 0 ? const Color(0xFFFEF2F2) : const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: currentBalance > 0 ? const Color(0xFFFECACA) : const Color(0xFFBBF7D0),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isSupplier ? 'صافي الرصيد الموحّد الحالي:' : 'إجمالي الرصيد المستحق على العميل:',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${fmt.format(currentBalance)} ر.ي',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: currentBalance > 0 ? const Color(0xFFDC2626) : const Color(0xFF15803D),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: amountCtrl,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'المبلغ (ر.ي) *',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: paymentMethod,
                    decoration: const InputDecoration(
                      labelText: 'طريقة الدفع / مصدر النقد',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: isSupplier
                        ? const [
                            DropdownMenuItem(value: 'نقدي', child: Text('نقدي (من درج الصندوق)')),
                            DropdownMenuItem(value: 'محفظة', child: Text('محفظة إلكترونية / تحويل بنكي')),
                            DropdownMenuItem(value: 'تمويل المدير', child: Text('تمويل مباشر من المدير (لا ينقص الدرج)')),
                          ]
                        : const [
                            DropdownMenuItem(value: 'نقدي', child: Text('نقدي (إلى درج الصندوق)')),
                            DropdownMenuItem(value: 'محفظة', child: Text('محفظة إلكترونية / تحويل بنكي')),
                          ],
                    onChanged: (v) {
                      if (v != null) setDlg(() => paymentMethod = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: refCtrl,
                    decoration: const InputDecoration(
                      labelText: 'رقم الفاتورة المرجعية (اختياري)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظات / رقم الحوالة',
                      border: OutlineInputBorder(),
                      isDense: true,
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
              style: FilledButton.styleFrom(
                backgroundColor: isSupplier ? const Color(0xFF0284C7) : const Color(0xFF059669),
              ),
              icon: saving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check_circle_outline),
              label: Text(isSupplier ? 'اعتماد سند الصرف وتحديث الرصيد' : 'اعتماد سند القبض وتحديث الرصيد'),
              onPressed: saving
                  ? null
                  : () async {
                      final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                      if (amt <= 0) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('يرجى إدخال مبلغ صحيح أكبر من صفر'), backgroundColor: Colors.red),
                        );
                        return;
                      }
                      setDlg(() => saving = true);
                      try {
                        receipt = await sl<OpeningBalancesRepository>().settlePartyDebt(
                          partyType: partyType,
                          partyId: partyId,
                          partyName: partyName,
                          amount: amt,
                          paymentMethod: paymentMethod,
                          referenceInvoiceNo: refCtrl.text.trim().isEmpty ? null : refCtrl.text.trim(),
                          notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                          userId: userId,
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        setDlg(() => saving = false);
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text('تعذر تنفيذ السداد: $e'), backgroundColor: Colors.red),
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

  amountCtrl.dispose();
  refCtrl.dispose();
  notesCtrl.dispose();
  return receipt;
}
