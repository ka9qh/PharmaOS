// شاشة الديون القديمة والفواتير السابقة بدون أصناف (مع إرفاق صورة الفاتورة أو تحليلها بالذكاء الاصطناعي) - PharmaOS
// قاعدة محاسبية صارمة: لا تؤثر على كميات المخزون ولا على رصيد الصندوق النقدي (Cash 1101).
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../core/di/service_locator.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/shift_manager_service.dart';
import '../../../../core/widgets/original_document_viewer_dialog.dart';
import '../../../../core/widgets/section_help_button.dart';
import '../widgets/inline_party_debt_review_panel.dart';
import '../../../ai_scanner/data/ai_document_scanner_service.dart';
import '../../../ai_scanner/presentation/screens/ai_document_review_screen.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../invoices/presentation/widgets/admin_invoice_edit_dialog.dart';
import '../../../customers/domain/entities/customers_entity.dart';
import '../../../customers/domain/repositories/customers_repository.dart';
import '../../../customers/presentation/screens/customer_details_screen.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/domain/repositories/suppliers_repository.dart';
import '../../../suppliers/presentation/screens/supplier_profile_screen.dart';
import '../../../suppliers/presentation/screens/suppliers_screen.dart';
import '../../data/opening_balances_repository.dart';
import 'capital_reconciliation_screen.dart';
import 'exchange_rates_screen.dart';

class LegacyBalancesScreen extends ConsumerStatefulWidget {
  final int initialTabIndex;
  const LegacyBalancesScreen({super.key, this.initialTabIndex = 0});

  @override
  ConsumerState<LegacyBalancesScreen> createState() => _LegacyBalancesScreenState();
}

class _LegacyBalancesScreenState extends ConsumerState<LegacyBalancesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<LegacyBalanceEntity> _customerBalances = [];
  List<LegacyBalanceEntity> _supplierBalances = [];
  List<PartyDebtSummaryEntity> _customerSummaries = [];
  List<PartyDebtSummaryEntity> _supplierSummaries = [];
  List<CustomerEntity> _customers = [];
  List<SupplierEntity> _suppliers = [];
  List<ExchangeRateEntity> _currencies = [];
  bool _loading = true;
  bool _groupedStatementView = true; // true = ملخص كشف الحساب (جهة واحدة) | false = عرض كل دين وحركة بالتفصيل

  void _onBusRefresh() {
    if (mounted) _loadAll();
  }

  Future<void> _openUnifiedPartyAccount({
    required String partyType,
    required int partyId,
    required String partyName,
    String? phone,
  }) async {
    if (partyType == 'supplier') {
      final matched = _suppliers.where((e) => e.id == partyId).firstOrNull;
      final supplier = matched ??
          SupplierEntity(
            id: partyId,
            name: partyName,
            contactInfo: phone,
            notes: null,
          );
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SupplierProfileScreen(supplier: supplier),
        ),
      );
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CustomerDetailsScreen(customerId: partyId),
        ),
      );
    }
    if (mounted) await _loadAll();
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 1),
    );
    AppRefreshBus.version.addListener(_onBusRefresh);
    _loadAll();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final repo = sl<OpeningBalancesRepository>();
      final results = await Future.wait([
        repo.getLegacyBalances(partyType: 'customer'),
        repo.getLegacyBalances(partyType: 'supplier'),
        repo.getPartyDebtSummaries(partyType: 'customer'),
        repo.getPartyDebtSummaries(partyType: 'supplier'),
        sl<CustomersRepository>().getAll(),
        sl<SuppliersRepository>().getAll(),
        repo.getExchangeRates(),
      ]);
      if (!mounted) return;
      setState(() {
        _customerBalances = results[0] as List<LegacyBalanceEntity>;
        _supplierBalances = results[1] as List<LegacyBalanceEntity>;
        _customerSummaries = results[2] as List<PartyDebtSummaryEntity>;
        _supplierSummaries = results[3] as List<PartyDebtSummaryEntity>;
        _customers = results[4] as List<CustomerEntity>;
        _suppliers = results[5] as List<SupplierEntity>;
        _currencies = results[6] as List<ExchangeRateEntity>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openAddDialog({required bool isCustomer}) async {
    int? selectedPartyId;
    String selectedPartyName = '';
    String direction = isCustomer ? 'debit_receivable' : 'credit_payable';
    String currencyCode = _currencies.isNotEmpty ? _currencies.first.code : 'YER_OLD';
    final invCtrl = TextEditingController();
    final amtCtrl = TextEditingController();
    final refCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final newPartyCtrl = TextEditingController();
    DateTime docDate = DateTime.now();

    File? attachedImage;
    bool analyzingAi = false;
    String? aiHint;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(isCustomer ? 'إضافة دين / فاتورة سابقة لعميل (بدون أصناف)' : 'إضافة دين / فاتورة سابقة لمورد أو شركة'),
            content: SizedBox(
              width: 540,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // شريط رفع صورة الفاتورة (إرفاق فقط OR قراءة بالذكاء الاصطناعي Gemini AI)
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.teal.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'صورة الفاتورة الورقية (اختياري — تُحفظ داخل نفس سجل الدين والأرشيف):',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF0F766E)),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                icon: const Icon(Icons.attach_file_rounded, size: 17),
                                label: const Text('إرفاق صورة فقط'),
                                onPressed: analyzingAi
                                    ? null
                                    : () async {
                                        final picked = await FilePicker.platform.pickFiles(
                                          type: FileType.custom,
                                          allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
                                        );
                                        if (picked != null && picked.files.single.path != null) {
                                          setD(() {
                                            attachedImage = File(picked.files.single.path!);
                                            aiHint = 'تم إرفاق الصورة — ستُحفظ داخل نفس الفاتورة والأرشيف الإلكتروني ✓';
                                          });
                                        }
                                      },
                              ),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0F766E)),
                                icon: analyzingAi
                                    ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                    : const Icon(Icons.auto_awesome_rounded, size: 17),
                                label: const Text('تحليل كامل بجدول وتفاصيل الصورة (AI)'),
                                onPressed: analyzingAi
                                    ? null
                                    : () async {
                                        Navigator.pop(ctx, false);
                                        if (!mounted) return;
                                        await Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => AiDocumentReviewScreen(
                                              initialTabIndex: 0,
                                              autoStartPicker: attachedImage == null,
                                              initialFiles: attachedImage != null ? [attachedImage!] : null,
                                              initialSupplierId: !isCustomer ? selectedPartyId : null,
                                              initialCustomerId: isCustomer ? selectedPartyId : null,
                                              initialRouteMode: isCustomer ? 'customer_debt' : 'supplier_debt',
                                            ),
                                          ),
                                        );
                                        if (mounted) _loadAll();
                                      },
                              ),
                            ],
                          ),
                          if (attachedImage != null) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.file(attachedImage!, width: 44, height: 44, fit: BoxFit.cover),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    aiHint ?? attachedImage!.path.split(Platform.pathSeparator).last,
                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'إزالة الصورة',
                                  icon: const Icon(Icons.close, size: 18, color: Colors.red),
                                  onPressed: () => setD(() {
                                    attachedImage = null;
                                    aiHint = null;
                                  }),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    if (isCustomer)
                      DropdownButtonFormField<int>(
                        value: selectedPartyId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'اختر العميل',
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        items: _customers
                            .map((c) => DropdownMenuItem(
                                  value: c.id,
                                  child: Text(c.name, overflow: TextOverflow.ellipsis, maxLines: 1),
                                ))
                            .toList(),
                        onChanged: (v) {
                          final c = _customers.where((e) => e.id == v).firstOrNull;
                          setD(() {
                            selectedPartyId = v;
                            selectedPartyName = c?.name ?? '';
                          });
                        },
                      )
                    else
                      DropdownButtonFormField<int>(
                        value: selectedPartyId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'اختر المورد / الشركة',
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        ),
                        items: _suppliers
                            .map((s) => DropdownMenuItem(
                                  value: s.id,
                                  child: Text(s.name, overflow: TextOverflow.ellipsis, maxLines: 1),
                                ))
                            .toList(),
                        onChanged: (v) {
                          final s = _suppliers.where((e) => e.id == v).firstOrNull;
                          setD(() {
                            selectedPartyId = v;
                            selectedPartyName = s?.name ?? '';
                          });
                        },
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: newPartyCtrl,
                      decoration: InputDecoration(
                        labelText: isCustomer ? 'أو أضف اسم عميل جديد مباشرة' : 'أو أضف اسم مورد/شركة جديدة مباشرة',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SegmentedButton<String>(
                      segments: isCustomer
                          ? const [
                              ButtonSegment(value: 'debit_receivable', label: Text('عليه لنا (مدين)')),
                              ButtonSegment(value: 'credit_payable', label: Text('له عندنا (دائن)')),
                            ]
                          : const [
                              ButtonSegment(value: 'credit_payable', label: Text('علينا للمورد (دائن)')),
                              ButtonSegment(value: 'debit_receivable', label: Text('لنا عند المورد (مدين)')),
                            ],
                      selected: {direction},
                      onSelectionChanged: (s) => setD(() => direction = s.first),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: amtCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'المبلغ *', border: OutlineInputBorder()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String>(
                            value: currencyCode,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'العملة',
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            ),
                            items: _currencies
                                .map((c) => DropdownMenuItem(
                                      value: c.code,
                                      child: Text('${c.nameAr} (${c.symbol})', overflow: TextOverflow.ellipsis, maxLines: 1),
                                    ))
                                .toList(),
                            onChanged: (v) => setD(() => currencyCode = v ?? 'YER_OLD'),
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
                              labelText: isCustomer ? 'رقم الفاتورة السابقة' : 'رقم الفاتورة (اختياري للموردين)',
                              hintText: isCustomer ? 'مثال: OLD-104' : 'يمكن تركه فارغاً للفواتير المفقودة',
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: refCtrl,
                            decoration: const InputDecoration(
                              labelText: 'رقم المرجع (اختياري)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text('تاريخ المستند: ${DateFormat('yyyy-MM-dd').format(docDate)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.calendar_today, size: 16),
                          label: const Text('تغيير التاريخ'),
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: ctx,
                              initialDate: docDate,
                              firstDate: DateTime(2015),
                              lastDate: DateTime.now().add(const Duration(days: 30)),
                            );
                            if (picked != null) setD(() => docDate = picked);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'ملاحظات / البيان', border: OutlineInputBorder()),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('حفظ الرصيد السابق'),
              ),
            ],
          ),
        ),
      ),
    );

    if (saved == true) {
      final amount = double.tryParse(amtCtrl.text.trim()) ?? 0.0;
      if (amount <= 0) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('أدخل مبلغاً صحيحاً أكبر من صفر'), backgroundColor: Colors.red),
          );
        }
      } else {
        if (selectedPartyId == null && newPartyCtrl.text.trim().isNotEmpty) {
          if (isCustomer) {
            final created = await sl<CustomersRepository>().create(name: newPartyCtrl.text.trim());
            selectedPartyId = created.id;
            selectedPartyName = created.name;
          } else {
            final created = await sl<SuppliersRepository>().create(name: newPartyCtrl.text.trim());
            selectedPartyId = created.id;
            selectedPartyName = created.name;
          }
        }
        if (selectedPartyId != null) {
          String? savedPath;
          int? archiveId;
          if (attachedImage != null) {
            final arch = await sl<AiDocumentScannerService>().saveAndArchiveAttachment(
              sourceFile: attachedImage!,
              docType: isCustomer ? 'customer_legacy_debt' : 'supplier_legacy_debt',
              partyType: isCustomer ? 'customer' : 'supplier',
              partyId: selectedPartyId,
              partyName: selectedPartyName,
              referenceNumber: invCtrl.text.trim(),
              aiSummary: notesCtrl.text.trim().isNotEmpty ? notesCtrl.text.trim() : 'فاتورة سابقة / رصيد افتتاحي',
            );
            savedPath = arch.savedPath;
            archiveId = arch.archiveId;
          }

          final insertedId = await sl<OpeningBalancesRepository>().addLegacyBalance(
            partyType: isCustomer ? 'customer' : 'supplier',
            partyId: selectedPartyId!,
            partyName: selectedPartyName,
            invoiceNumber: invCtrl.text.trim().isEmpty ? null : invCtrl.text.trim(),
            direction: direction,
            amount: amount,
            currencyCode: currencyCode,
            docDate: DateFormat('yyyy-MM-dd').format(docDate),
            referenceNo: refCtrl.text.trim().isEmpty ? null : refCtrl.text.trim(),
            notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
            attachmentImagePath: savedPath,
            archivedDocumentId: archiveId,
          );

          if (archiveId != null) {
            await sl<OpeningBalancesRepository>().linkArchiveToLegacyBalance(
              archiveId: archiveId,
              legacyBalanceId: insertedId,
            );
          }

          await _loadAll();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  savedPath != null
                      ? 'تم حفظ الرصيد الافتتاحي مع الصورة الأصلية داخل السجل والأرشيف (بدون التأثير على المخزون أو الصندوق) ✓'
                      : 'تم حفظ الرصيد الافتتاحي بنجاح (بدون التأثير على المخزون أو الصندوق) ✓',
                ),
                backgroundColor: const Color(0xFF059669),
              ),
            );
          }
        }
      }
    }

    invCtrl.dispose();
    amtCtrl.dispose();
    refCtrl.dispose();
    notesCtrl.dispose();
    newPartyCtrl.dispose();
  }

  Future<void> _editLegacyBalanceDialog(LegacyBalanceEntity item) async {
    final invCtrl = TextEditingController(text: item.invoiceNumber ?? '');
    final amtCtrl = TextEditingController(text: item.amount.toStringAsFixed(0));
    final refCtrl = TextEditingController(text: item.referenceNo ?? '');
    final notesCtrl = TextEditingController(text: item.notes ?? '');
    String direction = item.direction;
    String currencyCode = _currencies.any((c) => c.code == item.currencyCode)
        ? item.currencyCode
        : (_currencies.isNotEmpty ? _currencies.first.code : 'YER_OLD');
    DateTime docDate = DateTime.tryParse(item.docDate) ?? DateTime.now();
    final isCustomer = item.partyType == 'customer';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text('تعديل سطر الدين — ${item.partyName}'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SegmentedButton<String>(
                      segments: isCustomer
                          ? const [
                              ButtonSegment(value: 'debit_receivable', label: Text('عليه لنا (مدين)')),
                              ButtonSegment(value: 'credit_payable', label: Text('له عندنا (دائن)')),
                            ]
                          : const [
                              ButtonSegment(value: 'credit_payable', label: Text('علينا للمورد (دائن)')),
                              ButtonSegment(value: 'debit_receivable', label: Text('لنا / مسدّد (مدين)')),
                            ],
                      selected: {direction},
                      onSelectionChanged: (s) => setD(() => direction = s.first),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: amtCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'المبلغ *', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: currencyCode,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'العملة', border: OutlineInputBorder(), isDense: true),
                            items: _currencies
                                .map((c) => DropdownMenuItem(value: c.code, child: Text('${c.nameAr} (${c.symbol})', overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: (v) => setD(() => currencyCode = v ?? currencyCode),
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
                            decoration: const InputDecoration(labelText: 'رقم الفاتورة / المستند', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: refCtrl,
                            decoration: const InputDecoration(labelText: 'رقم المرجع', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    InkWell(
                      onTap: () async {
                        final p = await showDatePicker(context: ctx, initialDate: docDate, firstDate: DateTime(2015), lastDate: DateTime(2035));
                        if (p != null) setD(() => docDate = p);
                      },
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'تاريخ المستند (اختر)',
                          border: OutlineInputBorder(),
                          isDense: true,
                          suffixIcon: Icon(Icons.calendar_month_rounded, color: Colors.teal),
                        ),
                        child: Text(DateFormat('yyyy-MM-dd').format(docDate), style: const TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'البيان / الملاحظات', border: OutlineInputBorder(), isDense: true),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                icon: const Icon(Icons.check, size: 18),
                label: const Text('حفظ التعديل'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      ),
    );

    final amt = double.tryParse(amtCtrl.text.trim()) ?? 0.0;
    if (ok == true && amt > 0) {
      await sl<OpeningBalancesRepository>().updateLegacyBalance(
        id: item.id,
        invoiceNumber: invCtrl.text.trim().isEmpty ? null : invCtrl.text.trim(),
        direction: direction,
        amount: amt,
        currencyCode: currencyCode,
        docDate: DateFormat('yyyy-MM-dd').format(docDate),
        referenceNo: refCtrl.text.trim().isEmpty ? null : refCtrl.text.trim(),
        notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
      );
      await _loadAll();
    }

    invCtrl.dispose();
    amtCtrl.dispose();
    refCtrl.dispose();
    notesCtrl.dispose();
  }

  Future<void> _printSettlementReceipt(DebtSettlementReceipt receipt) async {
    final doc = pw.Document();
    final isSup = receipt.partyType == 'supplier';
    final arabicFont = await PdfGoogleFonts.cairoRegular();
    final arabicBold = await PdfGoogleFonts.cairoBold();

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.roll80,
        textDirection: pw.TextDirection.rtl,
        theme: pw.ThemeData.withFont(base: arabicFont, bold: arabicBold),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Center(
              child: pw.Text(
                isSup ? 'سند صرف / فاتورة تسديد مورد' : 'سند قبض / فاتورة تسديد عميل',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 13),
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Center(child: pw.Text('رقم السند: ${receipt.voucherNumber}', style: const pw.TextStyle(fontSize: 10))),
            pw.Divider(),
            pw.Text('الجهة: ${receipt.partyName}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
            pw.Text('التاريخ: ${DateFormat('yyyy-MM-dd HH:mm').format(receipt.date)}', style: const pw.TextStyle(fontSize: 9)),
            pw.Text('طريقة الدفع: ${receipt.paymentMethod}', style: const pw.TextStyle(fontSize: 9)),
            pw.SizedBox(height: 6),
            pw.Container(
              padding: const pw.EdgeInsets.all(6),
              decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.6)),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  pw.Text('الدين السابق: ${_fmt.format(receipt.previousBalance)} ر.ي', style: const pw.TextStyle(fontSize: 9.5)),
                  pw.Text('المبلغ المسدّد الآن: ${_fmt.format(receipt.paidAmount)} ر.ي', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
                  pw.Divider(height: 6),
                  pw.Text('الرصيد المتبقي بعد التسديد: ${_fmt.format(receipt.newRemainingBalance)} ر.ي', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                ],
              ),
            ),
            if (receipt.notes.isNotEmpty) ...[
              pw.SizedBox(height: 6),
              pw.Text('البيان: ${receipt.notes}', style: const pw.TextStyle(fontSize: 8.5)),
            ],
            pw.SizedBox(height: 8),
            pw.Center(child: pw.Text('نظام PharmaOS المحاسبي المتكامل', style: const pw.TextStyle(fontSize: 8))),
          ],
        ),
      ),
    );
    await Printing.layoutPdf(onLayout: (_) => doc.save(), name: '${receipt.voucherNumber}.pdf');
  }

  Future<void> _showSettlementReceiptDialog(DebtSettlementReceipt receipt) async {
    final isSup = receipt.partyType == 'supplier';
    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.receipt_long_rounded, color: Color(0xFF059669)),
              const SizedBox(width: 8),
              Expanded(child: Text(isSup ? 'تم إصدار فاتورة / سند تسديد للمورد' : 'تم إصدار سند قبض من العميل')),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF86EFAC)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('رقم السند الرسمي: ${receipt.voucherNumber}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF065F46))),
                      const SizedBox(height: 6),
                      Text('${isSup ? 'المورد / الشركة' : 'العميل'}: ${receipt.partyName}', style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text('التاريخ: ${DateFormat('yyyy-MM-dd • hh:mm a').format(receipt.date)}', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                      Text('طريقة التسديد: ${receipt.paymentMethod}', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                      const Divider(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('الرصيد قبل التسديد:'),
                          Text('${_fmt.format(receipt.previousBalance)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('المبلغ المسدّد الآن:'),
                          Text('- ${_fmt.format(receipt.paidAmount)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF059669))),
                        ],
                      ),
                      const Divider(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('الرصيد المتبقي الآن:', style: TextStyle(fontWeight: FontWeight.bold)),
                          Text(
                            '${_fmt.format(receipt.newRemainingBalance)} ر.ي',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 16,
                              color: receipt.newRemainingBalance > 0 ? Colors.deepOrange : const Color(0xFF059669),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  '✓ تم الخصم تلقائياً وتوثيق السند في: الديون القديمة + كشف حساب المورد/العميل + ديون الصيدلية + مركز التقارير + الصندوق النقدي.',
                  style: TextStyle(fontSize: 11.5, color: Colors.teal),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0284C7)),
              icon: const Icon(Icons.print_rounded, size: 18),
              label: const Text('طباعة سند التسديد 🖨️'),
              onPressed: () => _printSettlementReceipt(receipt),
            ),
          ],
        ),
      ),
    );
  }

  /// تسديد دفعة لمورد أو من عميل مع حماية رصيد الدرج وإصدار فاتورة/سند تسديد متزامن
  Future<void> _openSettleDebtDialog({
    required String partyType,
    required int partyId,
    required String partyName,
    required double currentBalance,
    String? referenceInvoiceNo,
  }) async {
    final isSup = partyType == 'supplier';
    final drawerCash = await ShiftManagerService.calculateSystemDrawerBalance();
    if (!mounted) return;

    final amtCtrl = TextEditingController(text: currentBalance > 0 ? currentBalance.toStringAsFixed(0) : '');
    final noteCtrl = TextEditingController(
      text: referenceInvoiceNo != null && referenceInvoiceNo.isNotEmpty
          ? 'تسديد عن الفاتورة/الدين #$referenceInvoiceNo'
          : 'تسديد دفعة من كشف الحساب',
    );
    String payMethod = (isSup && drawerCash < 1) ? 'تمويل المدير' : 'نقدي';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final entered = double.tryParse(amtCtrl.text.trim()) ?? 0.0;
          final exceedsDrawer = isSup && payMethod == 'نقدي' && entered > drawerCash + 0.01;
          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: Text(isSup ? 'تسديد دفعة للمورد — $partyName' : 'تحصيل دفعة من العميل — $partyName'),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('الرصيد المتبقي حالياً: ${_fmt.format(currentBalance)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.deepOrange)),
                          Text('رصيد الدرج: ${_fmt.format(drawerCash)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0284C7), fontSize: 12)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: amtCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setD(() {}),
                      decoration: const InputDecoration(
                        labelText: 'المبلغ المراد تسديده الآن (ر.ي) *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('نقدي (من/إلى الدرج)'),
                          selected: payMethod == 'نقدي',
                          onSelected: (_) => setD(() => payMethod = 'نقدي'),
                        ),
                        ChoiceChip(
                          label: const Text('محفظة / تحويل بنكي'),
                          selected: payMethod == 'محفظة',
                          onSelected: (_) => setD(() => payMethod = 'محفظة'),
                        ),
                        if (isSup)
                          ChoiceChip(
                            label: const Text('تمويل خارجي (من المدير)'),
                            selected: payMethod == 'تمويل المدير',
                            onSelected: (_) => setD(() => payMethod = 'تمويل المدير'),
                          ),
                      ],
                    ),
                    if (exceedsDrawer) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.orange.shade300),
                        ),
                        child: Text(
                          '⚠️ المبلغ المطلوب (${_fmt.format(entered)} ر.ي) أعلى من النقد المتاح بالدرج (${_fmt.format(drawerCash)} ر.ي). يمكنك اختيار «تمويل خارجي (من المدير)» أو «محفظة / تحويل بنكي» أو تقليل المبلغ.',
                          style: const TextStyle(fontSize: 11.5, color: Colors.deepOrange, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(labelText: 'البيان / رقم السند اليدوي', border: OutlineInputBorder()),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                  icon: const Icon(Icons.check_circle_outline),
                  label: const Text('اعتماد التسديد وإصدار السند'),
                  onPressed: (entered <= 0 || exceedsDrawer) ? null : () => Navigator.pop(ctx, true),
                ),
              ],
            ),
          );
        },
      ),
    );

    final amount = double.tryParse(amtCtrl.text.trim()) ?? 0.0;
    if (ok == true && amount > 0) {
      final receipt = await sl<OpeningBalancesRepository>().settlePartyDebt(
        partyType: partyType,
        partyId: partyId,
        partyName: partyName,
        amount: amount,
        paymentMethod: payMethod,
        referenceInvoiceNo: referenceInvoiceNo,
        notes: noteCtrl.text.trim(),
      );
      await _loadAll();
      if (mounted) {
        await _showSettlementReceiptDialog(receipt);
      }
    }

    amtCtrl.dispose();
    noteCtrl.dispose();
  }

  /// نافذة كشف الحساب والتفاصيل الكاملة لمورد أو عميل محدد (تجمع كل الحركات والسندات والصور مع زر تسديد فوري)
  Future<void> _openFullPartyStatementDialog(PartyDebtSummaryEntity summary) async {
    final isSup = summary.partyType == 'supplier';
    List<FullStatementLineEntity> lines = await sl<OpeningBalancesRepository>().getFullPartyStatement(
      partyType: summary.partyType,
      partyId: summary.partyId,
    );
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final currentBal = lines.isNotEmpty ? lines.last.runningBalance : 0.0;
          final totalDeb = lines.fold<double>(0.0, (s, l) => s + l.debit);
          final totalCred = lines.fold<double>(0.0, (s, l) => s + l.credit);

          return Directionality(
            textDirection: TextDirection.rtl,
            child: Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1280, maxHeight: 760),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: Colors.teal.shade50,
                            child: Icon(isSup ? Icons.local_shipping_rounded : Icons.person_rounded, color: Colors.teal),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('كشف الحساب التفصيلي الشامل — ${summary.partyName}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                                Text(
                                  'يشمل: الديون القديمة + كشوفات الحساب + الفواتير + المرتجعات + سندات التسديد (${lines.length} حركة)',
                                  style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                                ),
                              ],
                            ),
                          ),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                            icon: const Icon(Icons.payments_rounded, size: 18),
                            label: Text(isSup ? 'تسديد دفعة للمورد' : 'تحصيل دفعة من العميل'),
                            onPressed: () async {
                              await _openSettleDebtDialog(
                                partyType: summary.partyType,
                                partyId: summary.partyId,
                                partyName: summary.partyName,
                                currentBalance: currentBal > 0 ? currentBal : 0,
                              );
                              lines = await sl<OpeningBalancesRepository>().getFullPartyStatement(
                                partyType: summary.partyType,
                                partyId: summary.partyId,
                              );
                              if (ctx.mounted) setD(() {});
                            },
                          ),
                          const SizedBox(width: 8),
                          IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          Chip(
                            backgroundColor: Colors.orange.shade50,
                            label: Text(
                              isSup ? 'إجمالي الديون والفواتير (علينا): ${_fmt.format(totalCred)} ر.ي' : 'إجمالي الفواتير والديون (عليه): ${_fmt.format(totalDeb)} ر.ي',
                              style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.deepOrange),
                            ),
                          ),
                          Chip(
                            backgroundColor: Colors.green.shade50,
                            label: Text(
                              'إجمالي المسدّد والمرتجعات: ${_fmt.format(isSup ? totalDeb : totalCred)} ر.ي',
                              style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF059669)),
                            ),
                          ),
                          Chip(
                            backgroundColor: const Color(0xFF0F172A),
                            label: Text(
                              'صافي الرصيد المتبقي الآن: ${_fmt.format(currentBal)} ر.ي',
                              style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.amberAccent),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              flex: 3,
                              child: Scrollbar(
                                thumbVisibility: true,
                                child: SingleChildScrollView(
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: DataTable(
                                      columnSpacing: 16,
                                      horizontalMargin: 12,
                                      headingRowColor: WidgetStateProperty.all(const Color(0xFFE2E8F0)),
                                      columns: const [
                                        DataColumn(label: Text('التاريخ', style: TextStyle(fontWeight: FontWeight.bold))),
                                        DataColumn(label: Text('نوع المستند', style: TextStyle(fontWeight: FontWeight.bold))),
                                        DataColumn(label: Text('الرقم', style: TextStyle(fontWeight: FontWeight.bold))),
                                        DataColumn(label: Text('البيان', style: TextStyle(fontWeight: FontWeight.bold))),
                                        DataColumn(label: Text('مدين', style: TextStyle(fontWeight: FontWeight.bold))),
                                        DataColumn(label: Text('دائن', style: TextStyle(fontWeight: FontWeight.bold))),
                                        DataColumn(label: Text('الرصيد التراكمي', style: TextStyle(fontWeight: FontWeight.bold))),
                                        DataColumn(label: Text('المرفق', style: TextStyle(fontWeight: FontWeight.bold))),
                                      ],
                                      rows: lines.map((l) {
                                        final isPay = l.source == 'payment';
                                        return DataRow(
                                          color: isPay ? WidgetStateProperty.all(const Color(0xFFF0FDF4)) : null,
                                          cells: [
                                            DataCell(Text(l.docDate)),
                                            DataCell(Text(l.docType, style: TextStyle(fontWeight: isPay ? FontWeight.bold : FontWeight.normal, color: isPay ? const Color(0xFF059669) : null))),
                                            DataCell(Text(l.docNumber)),
                                            DataCell(SizedBox(width: 210, child: Text(l.description, overflow: TextOverflow.ellipsis, maxLines: 2))),
                                            DataCell(Text(l.debit > 0 ? _fmt.format(l.debit) : '-', style: const TextStyle(color: Color(0xFF059669), fontWeight: FontWeight.bold))),
                                            DataCell(Text(l.credit > 0 ? _fmt.format(l.credit) : '-', style: const TextStyle(color: Colors.deepOrange, fontWeight: FontWeight.bold))),
                                            DataCell(Text('${_fmt.format(l.runningBalance)} ر.ي', style: const TextStyle(fontWeight: FontWeight.w900))),
                                            DataCell(
                                              l.attachmentImagePath != null && l.attachmentImagePath!.isNotEmpty
                                                  ? OriginalDocumentThumbnailBadge(
                                                      imagePath: l.attachmentImagePath,
                                                      title: '${summary.partyName} — ${l.docNumber}',
                                                      subtitle: '${l.docDate} • ${l.description}',
                                                      compact: true,
                                                    )
                                                  : const Text('-', style: TextStyle(color: Colors.grey)),
                                            ),
                                          ],
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (summary.latestAttachmentPath != null &&
                                summary.latestAttachmentPath!.isNotEmpty &&
                                File(summary.latestAttachmentPath!).existsSync()) ...[
                              const SizedBox(width: 12),
                              Container(
                                width: 290,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Column(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.image_outlined, color: Colors.white70, size: 16),
                                          const SizedBox(width: 6),
                                          const Expanded(
                                            child: Text(
                                              'الصورة الأصلية للكشف',
                                              style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'تكبير الصورة',
                                            icon: const Icon(Icons.fullscreen_rounded, color: Colors.tealAccent, size: 20),
                                            onPressed: () => OriginalDocumentViewerDialog.show(
                                              ctx,
                                              imagePath: summary.latestAttachmentPath!,
                                              title: 'الصورة الأصلية — ${summary.partyName}',
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Expanded(
                                      child: InteractiveViewer(
                                        minScale: 0.8,
                                        maxScale: 5.0,
                                        child: Image.file(
                                          File(summary.latestAttachmentPath!),
                                          fit: BoxFit.contain,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totalCustNet = _customerSummaries.fold<double>(0, (s, b) => s + (b.remainingBalance > 0 ? b.remainingBalance : 0));
    final totalSupNet = _supplierSummaries.fold<double>(0, (s, b) => s + (b.remainingBalance > 0 ? b.remainingBalance : 0));

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('الديون القديمة وكشوفات الحساب والتسديدات المتزامنة'),
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              Tab(
                icon: const Icon(Icons.people_outline),
                text: 'العملاء (${_groupedStatementView ? _customerSummaries.length : _customerBalances.length})',
              ),
              Tab(
                icon: const Icon(Icons.local_shipping_outlined),
                text: 'الموردون والشركات (${_groupedStatementView ? _supplierSummaries.length : _supplierBalances.length})',
              ),
            ],
          ),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.legacyBalances),
            TextButton.icon(
              icon: const Icon(Icons.account_balance_wallet_rounded, size: 18),
              label: const Text('الحسابات الموحدة للموردين'),
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const SuppliersScreen()));
                if (mounted) _loadAll();
              },
            ),
            TextButton.icon(
              icon: const Icon(Icons.currency_exchange_rounded, size: 18),
              label: const Text('أسعار الصرف'),
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const ExchangeRatesScreen()));
                _loadAll();
              },
            ),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.account_balance_rounded, size: 18),
              label: const Text('مطابقة ضمار المحل'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CapitalReconciliationScreen()),
              ),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    color: const Color(0xFF1E293B),
                    child: Wrap(
                      spacing: 18,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Icon(Icons.shield_outlined, color: Colors.amberAccent, size: 20),
                        const Text(
                          'الأرصدة صافية وموحدة ومتزامنة لحظياً مع كشوفات الحساب وسندات التسديد والصندوق والموردين.',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        Text('صافي ديون العملاء لنا: ${_fmt.format(totalCustNet)} ر.ي', style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold)),
                        Text('صافي ديون الموردين علينا: ${_fmt.format(totalSupNet)} ر.ي', style: const TextStyle(color: Color(0xFFFBBF24), fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _buildPartyTab(isCustomer: true),
                        _buildPartyTab(isCustomer: false),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildPartyTab({required bool isCustomer}) {
    final summaries = isCustomer ? _customerSummaries : _supplierSummaries;
    final rawList = isCustomer ? _customerBalances : _supplierBalances;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.add),
                label: Text(isCustomer ? 'إضافة دين / فاتورة سابقة لعميل (+ صورة / AI)' : 'إضافة دين / فاتورة سابقة لمورد (+ صورة / AI)'),
                onPressed: () => _openAddDialog(isCustomer: isCustomer),
              ),
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment<bool>(
                    value: true,
                    icon: const Icon(Icons.summarize_rounded, size: 17),
                    label: Text('كشف الحساب المجمّع (${summaries.length})'),
                  ),
                  ButtonSegment<bool>(
                    value: false,
                    icon: const Icon(Icons.format_list_bulleted_rounded, size: 17),
                    label: Text('تفاصيل كل دين وحركة (${rawList.length})'),
                  ),
                ],
                selected: {_groupedStatementView},
                onSelectionChanged: (s) => setState(() => _groupedStatementView = s.first),
              ),
            ],
          ),
        ),
        Expanded(
          child: _groupedStatementView
              ? _buildGroupedSummariesList(summaries, isCustomer: isCustomer)
              : _buildDetailedRowsList(rawList, isCustomer: isCustomer),
        ),
      ],
    );
  }

  Widget _buildGroupedSummariesList(List<PartyDebtSummaryEntity> summaries, {required bool isCustomer}) {
    if (summaries.isEmpty) {
      return Center(
        child: Text(
          isCustomer ? 'لا توجد ديون أو كشوفات حساب مسجلة للعملاء بعد.' : 'لا توجد ديون أو كشوفات حساب مسجلة للموردين بعد.',
          style: const TextStyle(color: Colors.blueGrey),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      itemCount: summaries.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final s = summaries[i];
        return Card(
          elevation: 1.5,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: isCustomer ? Colors.blue.shade50 : Colors.orange.shade50,
                      child: Icon(isCustomer ? Icons.person_rounded : Icons.local_shipping_rounded, color: isCustomer ? Colors.blue : Colors.deepOrange),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(s.partyName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16), overflow: TextOverflow.ellipsis),
                              ),
                              const SizedBox(width: 8),
                              Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text('${s.legacyLinesCount} حركة بالكشف', style: const TextStyle(fontSize: 11)),
                              ),
                            ],
                          ),
                          Text('آخر حركة: ${s.lastDocDate}${s.phone != null && s.phone!.isNotEmpty ? ' • هاتف: ${s.phone}' : ''}', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text('صافي الرصيد المتبقي الآن', style: TextStyle(fontSize: 11, color: Colors.blueGrey)),
                        Text(
                          '${_fmt.format(s.remainingBalance)} ر.ي',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: s.remainingBalance > 0 ? Colors.deepOrange : const Color(0xFF059669),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    Text('إجمالي الديون والفواتير: ${_fmt.format(s.totalCharges)} ر.ي', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    Text('إجمالي المسدّد (الكشف + السندات): ${_fmt.format(s.totalCreditsAndPayments)} ر.ي', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF059669))),
                    if (s.vouchersPaidTotal > 0)
                      Text('منها سندات تسديد جديدة: ${_fmt.format(s.vouchersPaidTotal)} ر.ي', style: const TextStyle(fontSize: 12, color: Colors.teal, fontWeight: FontWeight.bold)),
                  ],
                ),
                const Divider(height: 18),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF6D28D9)),
                      icon: const Icon(Icons.account_balance_wallet_rounded, size: 18),
                      label: Text(isCustomer
                          ? 'الحساب الموحّد للعميل'
                          : 'الحساب الموحّد (فواتير • مرتجعات • تسديد)'),
                      onPressed: () => _openUnifiedPartyAccount(
                        partyType: s.partyType,
                        partyId: s.partyId,
                        partyName: s.partyName,
                        phone: s.phone,
                      ),
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.receipt_long_rounded, size: 18),
                      label: const Text('كشف الحساب والتفاصيل الكاملة'),
                      onPressed: () => _openFullPartyStatementDialog(s),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                      icon: const Icon(Icons.payments_rounded, size: 18),
                      label: Text(isCustomer ? 'تحصيل دفعة (سند قبض)' : 'تسديد دفعة (إصدار فاتورة/سند تسديد)'),
                      onPressed: () => _openSettleDebtDialog(
                        partyType: s.partyType,
                        partyId: s.partyId,
                        partyName: s.partyName,
                        currentBalance: s.remainingBalance > 0 ? s.remainingBalance : 0,
                      ),
                    ),
                    if (s.latestAttachmentPath != null && s.latestAttachmentPath!.isNotEmpty)
                      OriginalDocumentThumbnailBadge(
                        imagePath: s.latestAttachmentPath,
                        title: 'كشف حساب ${s.partyName}',
                        subtitle: 'صافي الرصيد المتبقي: ${_fmt.format(s.remainingBalance)} ر.ي',
                        compact: true,
                      ),
                  ],
                ),
                InlinePartyDebtReviewPanel(
                  partyType: s.partyType,
                  partyId: s.partyId,
                  partyName: s.partyName,
                  userId: ref.read(authNotifierProvider).user?.id ?? 1,
                  onSettled: _loadAll,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetailedRowsList(List<LegacyBalanceEntity> list, {required bool isCustomer}) {
    if (list.isEmpty) {
      return Center(
        child: Text(
          isCustomer ? 'لا توجد ديون قديمة مسجلة للعملاء بعد.' : 'لا توجد ديون قديمة مسجلة للموردين بعد.',
          style: const TextStyle(color: Colors.blueGrey),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final item = list[i];
        final isDebit = item.direction == 'debit_receivable';
        return Card(
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: isDebit ? Colors.blue.shade50 : Colors.orange.shade50,
              child: Icon(isDebit ? Icons.arrow_downward : Icons.arrow_upward, color: isDebit ? Colors.blue : Colors.deepOrange),
            ),
            title: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(item.partyName, style: const TextStyle(fontWeight: FontWeight.bold)),
                Chip(
                  label: Text(
                    item.invoiceNumber != null ? 'فاتورة سابقة #${item.invoiceNumber}' : 'رصيد افتتاحي بدون رقم',
                    style: const TextStyle(fontSize: 11),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                if (item.docType.isNotEmpty && item.docType != 'opening_balance')
                  Chip(
                    backgroundColor: Colors.teal.shade50,
                    label: Text(item.docType, style: const TextStyle(fontSize: 10.5)),
                    visualDensity: VisualDensity.compact,
                  ),
                if (item.attachmentImagePath != null && item.attachmentImagePath!.isNotEmpty)
                  OriginalDocumentThumbnailBadge(
                    imagePath: item.attachmentImagePath,
                    title: '${item.partyName} — ${item.invoiceNumber ?? 'رصيد سابق'}',
                    subtitle: 'تاريخ: ${item.docDate} • المبلغ: ${_fmt.format(item.amount)} ${item.currencyCode}',
                    compact: true,
                  ),
              ],
            ),
            subtitle: Text(
              'التاريخ: ${item.docDate} • الاتجاه: ${isDebit ? 'مدين (لنا)' : 'دائن (علينا)'}${item.referenceNo != null && item.referenceNo!.isNotEmpty ? ' • المرجع: ${item.referenceNo}' : ''} • ${item.notes ?? ''}',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('${_fmt.format(item.amount)} ${item.currencyCode}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    if (item.currencyCode != 'YER_OLD')
                      Text('≈ ${_fmt.format(item.baseAmount)} ر.ي', style: const TextStyle(fontSize: 11, color: Colors.teal)),
                  ],
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: isCustomer ? 'فتح الحساب الموحّد للعميل' : 'فتح الحساب الموحّد للمورد (فواتير • مرتجعات • تسديد)',
                  icon: const Icon(Icons.account_balance_wallet_rounded, color: Color(0xFF6D28D9)),
                  onPressed: () => _openUnifiedPartyAccount(
                    partyType: item.partyType,
                    partyId: item.partyId,
                    partyName: item.partyName,
                  ),
                ),
                IconButton(
                  tooltip: 'تسديد دفعة عن هذا الدين',
                  icon: const Icon(Icons.payments_outlined, color: Color(0xFF059669)),
                  onPressed: () => _openSettleDebtDialog(
                    partyType: item.partyType,
                    partyId: item.partyId,
                    partyName: item.partyName,
                    currentBalance: item.baseAmount,
                    referenceInvoiceNo: item.invoiceNumber,
                  ),
                ),
                if (ref.watch(authNotifierProvider).user != null &&
                    RoleGuard.isAdminRole(ref.watch(authNotifierProvider).user!.role) &&
                    ref.watch(authNotifierProvider).user!.can(AppPermission.editInvoice))
                  IconButton(
                    tooltip: 'تعديل السطر (للمدير فقط)',
                    icon: const Icon(Icons.edit_outlined, color: Color(0xFF7C3AED)),
                    onPressed: () async {
                      final ok = await AdminInvoiceEditDialog.showForLegacyBalance(
                        context,
                        currentUser: ref.read(authNotifierProvider).user,
                        balance: item,
                        currencies: _currencies,
                      );
                      if (ok && mounted) {
                        await _loadAll();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('تم تعديل سجل الدين القديم وتوثيقه في سجل الرقابة ✓'),
                              backgroundColor: Color(0xFF059669),
                            ),
                          );
                        }
                      }
                    },
                  ),
                IconButton(
                  tooltip: 'حذف السطر',
                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                  onPressed: () async {
                    await sl<OpeningBalancesRepository>().deleteLegacyBalance(item.id);
                    await _loadAll();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
