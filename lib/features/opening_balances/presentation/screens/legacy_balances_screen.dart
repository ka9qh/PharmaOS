// شاشة الديون القديمة والفواتير السابقة بدون أصناف (مع إرفاق صورة الفاتورة أو تحليلها بالذكاء الاصطناعي) - PharmaOS
// قاعدة محاسبية صارمة: لا تؤثر على كميات المخزون ولا على رصيد الصندوق النقدي (Cash 1101).
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/widgets/original_document_viewer_dialog.dart';
import '../../../ai_scanner/data/ai_document_scanner_service.dart';
import '../../../customers/domain/entities/customers_entity.dart';
import '../../../customers/domain/repositories/customers_repository.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/domain/repositories/suppliers_repository.dart';
import '../../data/opening_balances_repository.dart';
import 'capital_reconciliation_screen.dart';
import 'exchange_rates_screen.dart';

class LegacyBalancesScreen extends ConsumerStatefulWidget {
  const LegacyBalancesScreen({super.key});

  @override
  ConsumerState<LegacyBalancesScreen> createState() => _LegacyBalancesScreenState();
}

class _LegacyBalancesScreenState extends ConsumerState<LegacyBalancesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<LegacyBalanceEntity> _customerBalances = [];
  List<LegacyBalanceEntity> _supplierBalances = [];
  List<CustomerEntity> _customers = [];
  List<SupplierEntity> _suppliers = [];
  List<ExchangeRateEntity> _currencies = [];
  bool _loading = true;

  void _onBusRefresh() {
    if (mounted) _loadAll();
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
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
        sl<CustomersRepository>().getAll(),
        sl<SuppliersRepository>().getAll(),
        repo.getExchangeRates(),
      ]);
      if (!mounted) return;
      setState(() {
        _customerBalances = results[0] as List<LegacyBalanceEntity>;
        _supplierBalances = results[1] as List<LegacyBalanceEntity>;
        _customers = results[2] as List<CustomerEntity>;
        _suppliers = results[3] as List<SupplierEntity>;
        _currencies = results[4] as List<ExchangeRateEntity>;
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
                                label: const Text('قراءة الصورة بالذكاء الاصطناعي (Gemini AI)'),
                                onPressed: analyzingAi
                                    ? null
                                    : () async {
                                        final picked = await FilePicker.platform.pickFiles(
                                          type: FileType.custom,
                                          allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
                                        );
                                        if (picked == null || picked.files.single.path == null) return;
                                        final file = File(picked.files.single.path!);
                                        setD(() {
                                          attachedImage = file;
                                          analyzingAi = true;
                                          aiHint = 'جاري تحليل صورة الفاتورة عبر Gemini AI...';
                                        });
                                        final res = await sl<AiDocumentScannerService>().analyzeImages([file]);
                                        setD(() {
                                          analyzingAi = false;
                                          if (res.errorMessage != null) {
                                            aiHint = '⚠️ ${res.errorMessage}';
                                          } else {
                                            if (res.invoiceNumber.isNotEmpty) invCtrl.text = res.invoiceNumber;
                                            final parsedDate = DateTime.tryParse(res.docDate);
                                            if (parsedDate != null) docDate = parsedDate;
                                            final bestAmt = res.reportedFinalBalance > 0
                                                ? res.reportedFinalBalance
                                                : (res.computedNetBalance > 0
                                                    ? res.computedNetBalance
                                                    : res.purchaseItems.fold<double>(0, (s, i) => s + i.lineTotal));
                                            if (bestAmt > 0) amtCtrl.text = bestAmt.toStringAsFixed(0);
                                            if (_currencies.any((c) => c.code == res.currencyCode)) {
                                              currencyCode = res.currencyCode;
                                            }
                                            if (res.rawSummary.isNotEmpty) notesCtrl.text = res.rawSummary;
                                            if (res.partyName.isNotEmpty && selectedPartyId == null) {
                                              newPartyCtrl.text = res.partyName;
                                            }
                                            aiHint = '✅ تم استخراج بيانات الفاتورة تلقائياً وستبقى الصورة مرفقة داخل السجل!';
                                          }
                                        });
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

  @override
  Widget build(BuildContext context) {
    final totalCustRec = _customerBalances.where((b) => b.direction == 'debit_receivable').fold<double>(0, (s, b) => s + b.baseAmount);
    final totalSupPay = _supplierBalances.where((b) => b.direction == 'credit_payable').fold<double>(0, (s, b) => s + b.baseAmount);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('الديون القديمة والفواتير السابقة (الأرصدة الافتتاحية)'),
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              Tab(icon: const Icon(Icons.people_outline), text: 'العملاء (${_customerBalances.length})'),
              Tab(icon: const Icon(Icons.local_shipping_outlined), text: 'الموردون والشركات (${_supplierBalances.length})'),
            ],
          ),
          actions: [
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
                          'قاعدة محاسبية: تُسجَّل كـ «رصيد افتتاحي / فاتورة سابقة» مع إمكانية إرفاق صورة الفاتورة أو قراءتها بالذكاء الاصطناعي دون مساس بالمخزون أو الصندوق.',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        Text('ديون العملاء لنا: ${_fmt.format(totalCustRec)} ر.ي', style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold)),
                        Text('ديون الموردين علينا: ${_fmt.format(totalSupPay)} ر.ي', style: const TextStyle(color: Color(0xFFFBBF24), fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _buildList(_customerBalances, isCustomer: true),
                        _buildList(_supplierBalances, isCustomer: false),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildList(List<LegacyBalanceEntity> list, {required bool isCustomer}) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              FilledButton.icon(
                icon: const Icon(Icons.add),
                label: Text(isCustomer ? 'إضافة دين / فاتورة سابقة لعميل (+ صورة / AI)' : 'إضافة دين / فاتورة سابقة لمورد (+ صورة / AI)'),
                onPressed: () => _openAddDialog(isCustomer: isCustomer),
              ),
            ],
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Text(
                    isCustomer ? 'لا توجد ديون قديمة مسجلة للعملاء بعد.' : 'لا توجد ديون قديمة مسجلة للموردين بعد.',
                    style: const TextStyle(color: Colors.blueGrey),
                  ),
                )
              : ListView.separated(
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
                        title: Row(
                          children: [
                            Text(item.partyName, style: const TextStyle(fontWeight: FontWeight.bold)),
                            const SizedBox(width: 8),
                            Chip(
                              label: Text(
                                item.invoiceNumber != null ? 'فاتورة سابقة #${item.invoiceNumber}' : 'رصيد افتتاحي بدون رقم',
                                style: const TextStyle(fontSize: 11),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            if (item.attachmentImagePath != null && item.attachmentImagePath!.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              OriginalDocumentThumbnailBadge(
                                imagePath: item.attachmentImagePath,
                                title: '${item.partyName} — ${item.invoiceNumber ?? 'رصيد سابق'}',
                                subtitle: 'تاريخ: ${item.docDate} • المبلغ: ${_fmt.format(item.amount)} ${item.currencyCode}',
                                compact: true,
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          'التاريخ: ${item.docDate} • الاتجاه: ${isDebit ? 'مدين (لنا)' : 'دائن (علينا)'} • ${item.notes ?? ''}',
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
                            const SizedBox(width: 8),
                            IconButton(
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
                ),
        ),
      ],
    );
  }
}
