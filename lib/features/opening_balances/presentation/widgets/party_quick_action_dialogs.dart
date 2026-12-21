// نوافذ الإجراءات السريعة الموحّدة داخل صفحة المورد والعميل (إضافة دين قديم بالصورة + AI | تسديد/قبض دفعة) - PharmaOS
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/services/onyx_treasury_guard.dart';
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

/// نافذة التسديد الاحترافية (معيار أونكس):
/// - تتحقق لحظياً من صافي الدين الحقيقي وتمنع التسديد على حساب مسدّد أو بمبلغ أكبر من الدين
/// - تتحقق من الرصيد الفعلي في درج الصندوق ومن الرصيد الفعلي لكل محفظة إلكترونية
/// - تدعم الدفع من مصدر واحد أو التقسيم المشترك بين (الدرج + عدة محافظ إلكترونية + تمويل المدير)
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

  // جلب الأرصدة الحقيقية اللحظية (صافي الدين الموحّد + رصيد الدرج + أرصدة جميع المحافظ الإلكترونية)
  final repo = sl<OpeningBalancesRepository>();
  final liveAccount = await repo.getUnifiedPartyAccount(
    partyType: partyType,
    partyId: partyId,
  );
  final double realRemainingDebt = liveAccount.netBaseBalance;
  final double drawerCash = await OnyxTreasuryGuard.getAvailableCashInDrawer();
  final List<WalletBalanceInfo> wallets = await OnyxTreasuryGuard.getWalletBalances();
  if (!context.mounted) return null;

  // منع قاطع لفتح سداد على حساب مسدّد بالكامل (<= 0)
  if (realRemainingDebt <= 0.01) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.verified_rounded, color: Color(0xFF059669)),
              SizedBox(width: 8),
              Text('الحساب مسدّد بالكامل ✓', style: TextStyle(fontWeight: FontWeight.bold)),
            ],
          ),
          content: Text(
            'حساب "$partyName" لا يوجد عليه أي دين مستحق حالياً (الرصيد الموحّد الحالي: ${fmt.format(realRemainingDebt)} ر.ي).\nلا يمكن تسجيل دفعة تسديد إضافية بدون رصيد مستحق.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('حسناً'),
            ),
          ],
        ),
      ),
    );
    return null;
  }

  final amountCtrl = TextEditingController(
    text: realRemainingDebt.toStringAsFixed(0),
  );
  final refCtrl = TextEditingController(text: initialRef ?? '');
  final notesCtrl = TextEditingController();

  // mode: 'cash' | 'wallet' | 'owner' | 'split'
  String mode = isSupplier
      ? (drawerCash >= realRemainingDebt - 0.01
          ? 'cash'
          : (wallets.any((w) => w.balance >= realRemainingDebt - 0.01)
              ? 'wallet'
              : 'split'))
      : 'cash';

  int? selectedWalletId = wallets.isNotEmpty
      ? (wallets.where((w) => w.balance > 0).firstOrNull?.id ?? wallets.first.id)
      : null;

  // حقول التوزيع المشترك (أونكس): الدرج + كل محفظة إلكترونية + تمويل المدير
  final splitCashCtrl = TextEditingController(
    text: isSupplier && drawerCash > 0
        ? (drawerCash < realRemainingDebt ? drawerCash : realRemainingDebt).toStringAsFixed(0)
        : '0',
  );
  final splitOwnerCtrl = TextEditingController(text: '0');
  final Map<int, TextEditingController> splitWalletCtrls = {
    for (final w in wallets) w.id: TextEditingController(text: '0'),
  };

  void autoFillSplitOwnerRemainder() {
    if (!isSupplier) return;
    final target = double.tryParse(amountCtrl.text.trim()) ?? realRemainingDebt;
    final c = double.tryParse(splitCashCtrl.text.trim()) ?? 0.0;
    final wSum = splitWalletCtrls.values.fold<double>(
      0.0,
      (s, ctrl) => s + (double.tryParse(ctrl.text.trim()) ?? 0.0),
    );
    final rem = (target - c - wSum).clamp(0.0, double.infinity);
    splitOwnerCtrl.text = rem.toStringAsFixed(0);
  }

  if (mode == 'split') {
    autoFillSplitOwnerRemainder();
  }

  bool saving = false;
  DebtSettlementReceipt? receipt;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) {
        final enteredAmt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
        final exceedsDebt = enteredAmt > realRemainingDebt + 0.01;
        final selectedWallet =
            wallets.where((w) => w.id == selectedWalletId).firstOrNull;

        // بناء شرائح الدفع الحالية والتحقق اللحظي من كل شرط
        final List<PaymentFundingSlice> currentSlices = [];
        String? validationError;

        if (enteredAmt <= 0.001) {
          validationError = 'يرجى إدخال مبلغ صحيح أكبر من صفر.';
        } else if (exceedsDebt) {
          validationError =
              'ممنوع التسديد بمبلغ (${fmt.format(enteredAmt)} ر.ي) أكبر من صافي الدين المتبقي الفعلي (${fmt.format(realRemainingDebt)} ر.ي)!';
        } else if (mode == 'cash') {
          if (isSupplier && enteredAmt > drawerCash + 0.01) {
            validationError =
                'رصيد درج الصندوق الفعلي (${fmt.format(drawerCash)} ر.ي) لا يكفي لصرف ${fmt.format(enteredAmt)} ر.ي نقداً. اختر «دفع مشترك (أونكس)» أو «تمويل المدير» أو «محفظة إلكترونية».';
          } else {
            currentSlices.add(PaymentFundingSlice(
              paymentMethod: 'نقدي',
              amount: enteredAmt,
            ));
          }
        } else if (mode == 'wallet') {
          if (selectedWallet == null) {
            validationError = 'لا توجد محفظة إلكترونية محددة.';
          } else if (isSupplier && enteredAmt > selectedWallet.balance + 0.01) {
            validationError =
                'رصيد محفظة "${selectedWallet.name}" الفعلي (${fmt.format(selectedWallet.balance)} ر.ي) أقل من المبلغ المطلوب (${fmt.format(enteredAmt)} ر.ي)! اختر «دفع مشترك (عدة محافظ)» لتقسيم المبلغ.';
          } else {
            currentSlices.add(PaymentFundingSlice(
              paymentMethod: 'محفظة',
              walletId: selectedWallet.id,
              walletName: selectedWallet.name,
              amount: enteredAmt,
            ));
          }
        } else if (mode == 'owner') {
          currentSlices.add(PaymentFundingSlice(
            paymentMethod: 'تمويل المدير',
            amount: enteredAmt,
          ));
        } else if (mode == 'split') {
          final sCash = double.tryParse(splitCashCtrl.text.trim()) ?? 0.0;
          final sOwner =
              isSupplier ? (double.tryParse(splitOwnerCtrl.text.trim()) ?? 0.0) : 0.0;
          if (sCash < 0 || sOwner < 0) {
            validationError = 'لا يمكن إدخال قيم سالبة في التوزيع.';
          } else {
            if (sCash > 0.001) {
              if (isSupplier && sCash > drawerCash + 0.01) {
                validationError =
                    'المبلغ المسحوب من الدرج (${fmt.format(sCash)} ر.ي) يتجاوز الرصيد الفعلي بالدرج (${fmt.format(drawerCash)} ر.ي)!';
              } else {
                currentSlices.add(PaymentFundingSlice(
                  paymentMethod: 'نقدي',
                  amount: sCash,
                ));
              }
            }
            for (final w in wallets) {
              final wAmt = double.tryParse(splitWalletCtrls[w.id]!.text.trim()) ?? 0.0;
              if (wAmt < 0) {
                validationError ??= 'قيمة محفظة ${w.name} لا يمكن أن تكون سالبة.';
              } else if (wAmt > 0.001) {
                if (isSupplier && wAmt > w.balance + 0.01) {
                  validationError ??=
                      'المبلغ من محفظة "${w.name}" (${fmt.format(wAmt)} ر.ي) يتجاوز رصيدها الفعلي (${fmt.format(w.balance)} ر.ي)!';
                } else {
                  currentSlices.add(PaymentFundingSlice(
                    paymentMethod: 'محفظة',
                    walletId: w.id,
                    walletName: w.name,
                    amount: wAmt,
                  ));
                }
              }
            }
            if (isSupplier && sOwner > 0.001) {
              currentSlices.add(PaymentFundingSlice(
                paymentMethod: 'تمويل المدير',
                amount: sOwner,
              ));
            }
            final splitTotal = currentSlices.fold<double>(0.0, (s, e) => s + e.amount);
            if (validationError == null && (splitTotal - enteredAmt).abs() > 0.01) {
              validationError =
                  'مجموع التوزيع (${fmt.format(splitTotal)} ر.ي) يجب أن يساوي المبلغ الإجمالي المطلوب (${fmt.format(enteredAmt)} ر.ي). المتبقي للتوزيع: ${fmt.format(enteredAmt - splitTotal)} ر.ي.';
            }
          }
        }

        final canSubmit = !saving && validationError == null && currentSlices.isNotEmpty;

        return Directionality(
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
                        isSupplier
                            ? 'سند صرف / تسديد دفعة للمورد (معيار أونكس)'
                            : 'سند قبض / تحصيل دفعة من العميل',
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                      ),
                      Text(partyName, style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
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
                    // شريط الأرصدة الحقيقية اللحظية (الدين الفعلي + رصيد الدرج الفعلي)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.blueGrey.shade200),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isSupplier ? 'صافي الدين الموحّد المتبقي:' : 'المستحق على العميل:',
                                  style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                                ),
                                Text(
                                  '${fmt.format(realRemainingDebt)} ر.ي',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFFDC2626),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(width: 1, height: 34, color: Colors.blueGrey.shade200),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'رصيد درج الصندوق الفعلي الآن:',
                                  style: TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                                ),
                                Text(
                                  '${fmt.format(drawerCash)} ر.ي',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: drawerCash > 0 ? const Color(0xFF059669) : Colors.red.shade700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // المبلغ الإجمالي المراد تسديده
                    TextField(
                      controller: amountCtrl,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setDlg(() {}),
                      decoration: InputDecoration(
                        labelText: 'المبلغ المراد تسديده (الحد الأقصى: ${fmt.format(realRemainingDebt)} ر.ي) *',
                        border: const OutlineInputBorder(),
                        isDense: true,
                        suffixIcon: TextButton(
                          onPressed: () {
                            amountCtrl.text = realRemainingDebt.toStringAsFixed(0);
                            setDlg(() {});
                          },
                          child: const Text('كامل الدين'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // اختيار مصدر الدفع
                    const Text(
                      'مصدر النقد / التمويل:',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          avatar: const Icon(Icons.point_of_sale_rounded, size: 16),
                          label: Text('نقدي من الدرج (${fmt.format(drawerCash)})'),
                          selected: mode == 'cash',
                          onSelected: (_) => setDlg(() => mode = 'cash'),
                        ),
                        if (wallets.isNotEmpty)
                          ChoiceChip(
                            avatar: const Icon(Icons.account_balance_wallet_rounded, size: 16),
                            label: const Text('محفظة إلكترونية'),
                            selected: mode == 'wallet',
                            onSelected: (_) => setDlg(() => mode = 'wallet'),
                          ),
                        ChoiceChip(
                          avatar: const Icon(Icons.call_split_rounded, size: 16),
                          label: Text(isSupplier
                              ? 'دفع مشترك (عدة محافظ + درج + مدير)'
                              : 'تحصيل مشترك (نقدي + محافظ)'),
                          selected: mode == 'split',
                          onSelected: (_) => setDlg(() {
                            mode = 'split';
                            autoFillSplitOwnerRemainder();
                          }),
                        ),
                        if (isSupplier)
                          ChoiceChip(
                            avatar: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                            label: const Text('تمويل مباشر من المدير'),
                            selected: mode == 'owner',
                            onSelected: (_) => setDlg(() => mode = 'owner'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // اختيار محفظة واحدة مع عرض رصيدها الفعلي
                    if (mode == 'wallet' && wallets.isNotEmpty)
                      DropdownButtonFormField<int>(
                        value: selectedWalletId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'اختر المحفظة الإلكترونية (مع الرصيد الفعلي)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: wallets
                            .map((w) => DropdownMenuItem<int>(
                                  value: w.id,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(w.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                                      Text(
                                        'الرصيد: ${fmt.format(w.balance)} ر.ي',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: w.balance > 0 ? const Color(0xFF059669) : Colors.red,
                                        ),
                                      ),
                                    ],
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) => setDlg(() => selectedWalletId = v),
                      ),

                    // واجهة الدفع المشترك (عدة محافظ + الدرج + تمويل المدير) — معيار أونكس
                    if (mode == 'split')
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDFA),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.teal.shade200),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'توزيع المبلغ بين الصندوق والمحافظ الإلكترونية:',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F766E)),
                                ),
                                if (isSupplier)
                                  TextButton.icon(
                                    icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
                                    label: const Text('إكمال الباقي بتمويل المدير', style: TextStyle(fontSize: 11)),
                                    onPressed: () => setDlg(autoFillSplitOwnerRemainder),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Text(
                                    'درج الصندوق (المتاح: ${fmt.format(drawerCash)} ر.ي)',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                ),
                                SizedBox(
                                  width: 140,
                                  child: TextField(
                                    controller: splitCashCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    onChanged: (_) => setDlg(() {}),
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.white,
                                      border: OutlineInputBorder(),
                                      suffixText: 'ر.ي',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            ...wallets.map((w) => Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: Text(
                                          'محفظة ${w.name} (المتاح: ${fmt.format(w.balance)} ر.ي)',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: w.balance > 0 ? Colors.black87 : Colors.blueGrey,
                                          ),
                                        ),
                                      ),
                                      SizedBox(
                                        width: 140,
                                        child: TextField(
                                          controller: splitWalletCtrls[w.id],
                                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                          onChanged: (_) => setDlg(() {}),
                                          decoration: const InputDecoration(
                                            isDense: true,
                                            filled: true,
                                            fillColor: Colors.white,
                                            border: OutlineInputBorder(),
                                            suffixText: 'ر.ي',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                )),
                            if (isSupplier)
                              Row(
                                children: [
                                  const Expanded(
                                    flex: 3,
                                    child: Text(
                                      'تمويل المدير (جاري المالك 3101)',
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 140,
                                    child: TextField(
                                      controller: splitOwnerCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      onChanged: (_) => setDlg(() {}),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        filled: true,
                                        fillColor: Colors.white,
                                        border: OutlineInputBorder(),
                                        suffixText: 'ر.ي',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),

                    // شريط التحقق الفوري (يمنع أي خلل أو تجاوز للرصيد أو الدين)
                    if (validationError != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.red.shade300),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.gpp_bad_rounded, color: Colors.red.shade700, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                validationError,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.red.shade900,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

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
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.verified_rounded),
                label: Text(isSupplier
                    ? 'اعتماد سند الصرف وتحديث الرصيد'
                    : 'اعتماد سند القبض وتحديث الرصيد'),
                onPressed: !canSubmit
                    ? null
                    : () async {
                        setDlg(() => saving = true);
                        try {
                          receipt = await repo.settlePartyDebt(
                            partyType: partyType,
                            partyId: partyId,
                            partyName: partyName,
                            amount: enteredAmt,
                            paymentMethod: currentSlices.first.paymentMethod,
                            walletId: currentSlices.first.walletId,
                            walletName: currentSlices.first.walletName,
                            fundingSlices: currentSlices,
                            referenceInvoiceNo:
                                refCtrl.text.trim().isEmpty ? null : refCtrl.text.trim(),
                            notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                            userId: userId,
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                        } catch (e) {
                          setDlg(() => saving = false);
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(
                                content: Text('تعذر تنفيذ السداد: $e'),
                                backgroundColor: Colors.red,
                              ),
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

  amountCtrl.dispose();
  refCtrl.dispose();
  notesCtrl.dispose();
  splitCashCtrl.dispose();
  splitOwnerCtrl.dispose();
  for (final c in splitWalletCtrls.values) {
    c.dispose();
  }
  return receipt;
}
