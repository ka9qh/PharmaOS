// شاشة الاستيراد الذكي بالذكاء الاصطناعي (فواتير مشتريات + كشوفات حسابات يمنية + مراجعة وتوجيه متعدد + أرشفة إلكترونية) - PharmaOS
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/utils/smart_pricing_engine.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../../purchases/domain/entities/purchases_entity.dart';
import '../../../purchases/presentation/providers/purchases_provider.dart';
import '../../../stocktake/data/stocktake_repository.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/presentation/providers/suppliers_provider.dart';
import '../../data/ai_document_scanner_service.dart';

class AiDocumentReviewScreen extends ConsumerStatefulWidget {
  const AiDocumentReviewScreen({super.key});

  @override
  ConsumerState<AiDocumentReviewScreen> createState() => _AiDocumentReviewScreenState();
}

class _AiDocumentReviewScreenState extends ConsumerState<AiDocumentReviewScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<File> _pickedImages = [];
  int _activeImageIdx = 0;
  bool _isAnalyzing = false;
  bool _isRouting = false;
  String? _errorMsg;
  String _preferredMode = 'auto'; // auto | purchase_invoice | account_statement

  AiScannedDocumentResult? _result;
  List<AiExtractedPurchaseItem> _editablePurchaseItems = [];
  List<AiStatementRow> _editableStatementRows = [];

  int? _matchedSupplierId;
  String _routingDestination = 'purchase_invoice'; // purchase_invoice | legacy_single | legacy_all_rows | stocktake
  double _globalMarginPct = 20.0;
  final _invoiceNoCtrl = TextEditingController();
  List<ArchivedDocumentEntity> _archiveDocs = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    SmartPricingEngine.getDefaultMarginPct().then((m) {
      if (mounted) setState(() => _globalMarginPct = m);
    });
    _loadArchives();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _invoiceNoCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadArchives() async {
    try {
      final list = await sl<AiDocumentScannerService>().getArchivedDocuments();
      if (mounted) setState(() => _archiveDocs = list);
    } catch (_) {}
  }

  Future<void> _pickAndAnalyze({bool multiple = false, ImageSource source = ImageSource.gallery}) async {
    final picker = ImagePicker();
    final files = <File>[];
    if (multiple) {
      final picked = await picker.pickMultiImage(imageQuality: 88);
      for (final p in picked) {
        files.add(File(p.path));
      }
    } else {
      final picked = await picker.pickImage(source: source, imageQuality: 88);
      if (picked != null) files.add(File(picked.path));
    }
    if (files.isEmpty) return;

    setState(() {
      _pickedImages = files;
      _activeImageIdx = 0;
      _isAnalyzing = true;
      _errorMsg = null;
    });

    try {
      final scanner = sl<AiDocumentScannerService>();
      AiScannedDocumentResult? merged;
      final allPurchase = <AiExtractedPurchaseItem>[];
      final allStatement = <AiStatementRow>[];

      for (final f in files) {
        final res = await scanner.analyzeDocumentImage(
          f,
          preferredMode: _preferredMode == 'auto' ? null : _preferredMode,
        );
        merged ??= res;
        allPurchase.addAll(res.purchaseItems);
        allStatement.addAll(res.statementRows);
      }

      if (merged == null) return;
      final combined = AiScannedDocumentResult(
        detectedType: merged.detectedType,
        partyName: merged.partyName,
        invoiceNumber: merged.invoiceNumber,
        docDate: merged.docDate,
        currencyCode: merged.currencyCode,
        declaredFinalBalance: merged.declaredFinalBalance,
        purchaseItems: allPurchase,
        statementRows: allStatement,
        archivedImagePath: merged.archivedImagePath,
      );

      // مطابقة تلقائية لاسم الشركة / المورد
      final suppliers = ref.read(suppliersNotifierProvider).items;
      SupplierEntity? matched;
      if (combined.partyName.trim().isNotEmpty) {
        final q = combined.partyName.trim().toLowerCase();
        matched = suppliers
            .where((s) => s.name.toLowerCase().contains(q) || q.contains(s.name.toLowerCase()))
            .firstOrNull;
      }

      if (!mounted) return;
      setState(() {
        _result = combined;
        _editablePurchaseItems = List.from(combined.purchaseItems);
        _editableStatementRows = List.from(combined.statementRows);
        _matchedSupplierId = matched?.id;
        _invoiceNoCtrl.text = combined.invoiceNumber;
        _routingDestination = combined.detectedType == 'account_statement'
            ? 'legacy_all_rows'
            : 'purchase_invoice';
        _isAnalyzing = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isAnalyzing = false;
          _errorMsg = 'تعذر تحليل المستند عبر Gemini Vision. تأكد من مفتاح Gemini API في الإعدادات واتصال الإنترنت.\n$e';
        });
      }
    }
  }

  void _applyGlobalMarginToAllItems(double marginPct) {
    setState(() {
      _globalMarginPct = marginPct;
      for (final itm in _editablePurchaseItems) {
        itm.profitMarginPct = marginPct;
        itm.sellingPrice = SmartPricingEngine.calculateSellingPrice(
          cost: itm.unitCost,
          marginPct: marginPct,
        );
      }
    });
  }

  Future<void> _createSupplierQuickly() async {
    final nameCtrl = TextEditingController(text: _result?.partyName ?? '');
    final phoneCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إنشاء مورد / شركة جديدة'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم المورد *', border: OutlineInputBorder())),
              const SizedBox(height: 10),
              TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'رقم الهاتف', border: OutlineInputBorder())),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إنشاء واختيار')),
          ],
        ),
      ),
    );
    final name = nameCtrl.text.trim();
    final phone = phoneCtrl.text.trim();
    nameCtrl.dispose();
    phoneCtrl.dispose();
    if (ok == true && name.isNotEmpty) {
      await ref.read(suppliersNotifierProvider.notifier).add(name: name, contactInfo: phone.isEmpty ? null : phone);
      final list = ref.read(suppliersNotifierProvider).items;
      final created = list.where((s) => s.name == name).firstOrNull;
      if (created != null && mounted) {
        setState(() => _matchedSupplierId = created.id);
      }
    }
  }

  Future<void> _executeRouting() async {
    final res = _result;
    if (res == null) return;
    final suppliers = ref.read(suppliersNotifierProvider).items;
    final supName = suppliers.where((s) => s.id == _matchedSupplierId).firstOrNull?.name ?? res.partyName;
    final userId = ref.read(authNotifierProvider).user?.id ?? 1;

    setState(() => _isRouting = true);
    try {
      final scanner = sl<AiDocumentScannerService>();

      if (_routingDestination == 'purchase_invoice') {
        if (_matchedSupplierId == null) {
          throw Exception('يرجى اختيار المورد أو إنشاء مورد جديد قبل حفظ فاتورة المشتريات');
        }
        final medRepo = sl<MedicinesRepository>();
        final lines = <PurchaseLineInput>[];
        for (final item in _editablePurchaseItems) {
          final matches = await medRepo.getAll(searchQuery: item.name);
          final med = matches.firstOrNull ??
              await medRepo.create(
                nameAr: item.name,
                unit: 'باكت',
                purchasePrice: item.effectiveUnitCost,
                sellingPrice: item.sellingPrice,
                packPurchasePrice: item.effectiveUnitCost,
                packSellingPrice: item.sellingPrice,
                reorderLevel: 5,
                medicineType: 0,
              );
          final pillsPerPack = UnitConverter.toTotalPills(
            packs: 1,
            qtyPerCarton: med.qtyPerCarton,
            qtyPerPack: med.qtyPerPack,
            qtyPerStrip: med.qtyPerStrip,
            medicineType: med.medicineType,
          ).clamp(1, 999999);
          final totalPacks = item.qty + item.bonusQty;
          final totalPills = totalPacks * pillsPerPack;
          lines.add(PurchaseLineInput(
            medicineId: med.id,
            medicineName: med.nameAr,
            selectedQuantity: totalPills,
            quantity: totalPills,
            qtyPack: totalPacks,
            unitName: 'باكت',
            unitCost: totalPills > 0 ? item.lineNetTotal / totalPills : item.unitCost,
            sellingPrice: item.sellingPrice / pillsPerPack,
            batchNumber: item.batchNo.isEmpty ? null : item.batchNo,
            expiryDate: DateTime.tryParse(item.expiryDate),
          ));
        }

        final ok = await ref.read(purchasesNotifierProvider.notifier).createPurchase(
              supplierId: _matchedSupplierId!,
              supplierInvoiceRef: _invoiceNoCtrl.text.trim().isEmpty ? null : _invoiceNoCtrl.text.trim(),
              items: lines,
              paidAmount: 0.0, // آجل افتراضياً حتى يراجع الصيدلي السداد
              invoiceImagePath: res.archivedImagePath,
            );
        if (!ok) throw Exception('تعذر إنشاء فاتورة المشتريات');

        await scanner.saveArchiveRecord(
          docType: 'purchase_invoice',
          partyType: 'supplier',
          partyId: _matchedSupplierId,
          partyName: supName,
          referenceNumber: _invoiceNoCtrl.text.trim(),
          filePath: res.archivedImagePath,
          aiSummary: 'فاتورة مشتريات (${_editablePurchaseItems.length} صنف)',
        );
      } else if (_routingDestination == 'legacy_single' || _routingDestination == 'legacy_all_rows') {
        if (_matchedSupplierId == null) {
          throw Exception('يرجى اختيار المورد أو إنشاء مورد جديد قبل ترحيل الديون القديمة');
        }
        final openRepo = sl<OpeningBalancesRepository>();
        if (_routingDestination == 'legacy_single') {
          final finalBal = _editableStatementRows.isNotEmpty
              ? _editableStatementRows.fold<double>(0.0, (s, r) => s + r.debit - r.credit)
              : res.declaredFinalBalance;
          await openRepo.addLegacyBalance(
            partyType: 'supplier',
            partyId: _matchedSupplierId!,
            partyName: supName,
            invoiceNumber: _invoiceNoCtrl.text.trim().isEmpty ? null : _invoiceNoCtrl.text.trim(),
            direction: finalBal >= 0 ? 'credit_payable' : 'debit_receivable',
            amount: finalBal.abs(),
            currencyCode: res.currencyCode,
            docDate: res.docDate,
            docType: 'account_statement_summary',
            notes: 'رصيد نهائي مستورد بالذكاء الاصطناعي من كشف حساب $supName',
          );
        } else {
          for (final r in _editableStatementRows) {
            final isDebitLine = r.debit > 0;
            final amt = isDebitLine ? r.debit : r.credit;
            if (amt <= 0) continue;
            // في كشف حساب المورد (من منظور الشركة الموردة): المدين = فاتورة علينا للمورد (credit_payable)، الدائن = سند قبض/مردود يخفض ديننا (debit_receivable)
            await openRepo.addLegacyBalance(
              partyType: 'supplier',
              partyId: _matchedSupplierId!,
              partyName: supName,
              invoiceNumber: r.docNumber.isEmpty ? null : r.docNumber,
              direction: isDebitLine ? 'credit_payable' : 'debit_receivable',
              amount: amt,
              currencyCode: r.currency,
              docDate: r.date.isEmpty ? res.docDate : r.date,
              docType: r.docType.isEmpty ? 'opening_balance' : r.docType,
              referenceNo: r.referenceNo.isEmpty ? null : r.referenceNo,
              notes: r.description,
            );
          }
        }
        await scanner.saveArchiveRecord(
          docType: 'account_statement',
          partyType: 'supplier',
          partyId: _matchedSupplierId,
          partyName: supName,
          referenceNumber: _invoiceNoCtrl.text.trim(),
          filePath: res.archivedImagePath,
          aiSummary: 'كشف حساب مورد (${_editableStatementRows.length} حركة • الرصيد: ${_fmt.format(res.statementComputedBalance)} ${res.currencyCode})',
        );
      } else if (_routingDestination == 'stocktake') {
        final stkRepo = sl<StocktakeRepository>();
        final draft = await stkRepo.getLatestDraftSession();
        final sessionId = draft?.id ??
            await stkRepo.createDraftSession(
              type: 'opening',
              notes: 'مستورد عبر الماسح الذكي AI',
              createdBy: userId,
            );
        final medRepo = sl<MedicinesRepository>();
        for (final item in _editablePurchaseItems) {
          final matches = await medRepo.getAll(searchQuery: item.name);
          final med = matches.firstOrNull ??
              await medRepo.create(
                nameAr: item.name,
                unit: 'باكت',
                purchasePrice: item.effectiveUnitCost,
                sellingPrice: item.sellingPrice,
                reorderLevel: 5,
                medicineType: 0,
              );
          final pillsPerPack = UnitConverter.toTotalPills(
            packs: 1,
            qtyPerPack: med.qtyPerPack,
            qtyPerStrip: med.qtyPerStrip,
            medicineType: med.medicineType,
          ).clamp(1, 999999);
          final totalPills = (item.qty + item.bonusQty) * pillsPerPack;
          await stkRepo.upsertStocktakeItem(
            sessionId: sessionId,
            medicineId: med.id,
            actualQtyPills: totalPills,
            unitCostPerPill: item.effectiveUnitCost / pillsPerPack,
            sellingPricePerPill: item.sellingPrice / pillsPerPack,
            profitMarginPct: item.profitMarginPct,
            expiryDate: item.expiryDate,
            batchNo: item.batchNo,
            categorySection: item.section,
          );
        }
        await scanner.saveArchiveRecord(
          docType: 'stocktake_sheet',
          partyName: supName,
          filePath: res.archivedImagePath,
          aiSummary: 'ترحيل ${_editablePurchaseItems.length} صنف إلى جلسة الجرد #$sessionId',
        );
      }

      await _loadArchives();
      if (mounted) {
        setState(() => _isRouting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم حفظ وترحيل البيانات وأرشفة الصورة بنجاح ✓'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isRouting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر الترحيل: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final suppliers = ref.watch(suppliersNotifierProvider).items;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('الاستيراد الذكي للفواتير وكشوف الحسابات (Gemini AI)'),
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              const Tab(icon: Icon(Icons.document_scanner_rounded), text: 'المسح والمراجعة والتوجيه'),
              Tab(icon: const Icon(Icons.folder_copy_outlined), text: 'الأرشفة الإلكترونية (${_archiveDocs.length})'),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tabController,
          children: [
            _buildScannerAndReviewTab(suppliers),
            _buildArchiveTab(),
          ],
        ),
      ),
    );
  }

  Widget _buildScannerAndReviewTab(List<SupplierEntity> suppliers) {
    final res = _result;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          // شريط الرفع والتحليل
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.indigo.shade100)),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'auto', label: Text('تلقائي ذكي')),
                    ButtonSegment(value: 'purchase_invoice', label: Text('فاتورة مشتريات')),
                    ButtonSegment(value: 'account_statement', label: Text('كشف حساب يمني')),
                  ],
                  selected: {_preferredMode},
                  onSelectionChanged: (s) => setState(() => _preferredMode = s.first),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.upload_file_rounded),
                  label: const Text('رفع صورة فاتورة / كشف'),
                  onPressed: _isAnalyzing ? null : () => _pickAndAnalyze(multiple: false),
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.collections_rounded),
                  label: const Text('رفع عدة صور معاً'),
                  onPressed: _isAnalyzing ? null : () => _pickAndAnalyze(multiple: true),
                ),
                if (res != null && res.detectedType == 'purchase_invoice')
                  OutlinedButton.icon(
                    icon: const Icon(Icons.percent_rounded, size: 17),
                    label: Text('تطبيق نسبة ربح ${_globalMarginPct.toStringAsFixed(0)}% على الكل'),
                    onPressed: () async {
                      final ctrl = TextEditingController(text: _globalMarginPct.toStringAsFixed(0));
                      final v = await showDialog<double>(
                        context: context,
                        builder: (dctx) => Directionality(
                          textDirection: TextDirection.rtl,
                          child: AlertDialog(
                            title: const Text('تحديد نسبة الربح للتسعير التلقائي %'),
                            content: TextField(controller: ctrl, keyboardType: TextInputType.number, decoration: const InputDecoration(suffixText: '%')),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(dctx), child: const Text('إلغاء')),
                              FilledButton(onPressed: () => Navigator.pop(dctx, double.tryParse(ctrl.text)), child: const Text('تطبيق')),
                            ],
                          ),
                        ),
                      );
                      ctrl.dispose();
                      if (v != null && v >= 0) _applyGlobalMarginToAllItems(v);
                    },
                  ),
              ],
            ),
          ),

          if (_isAnalyzing)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Column(
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 10),
                  Text('جاري قراءة المستند وتحليل الأرقام والبنود بالذكاء الاصطناعي...', style: TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
            ),

          if (_errorMsg != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.red.shade200)),
              child: Text(_errorMsg!, style: const TextStyle(color: Colors.red)),
            ),

          const SizedBox(height: 10),

          // شاشة المراجعة: الصورة بجانب الجدول القابل للتعديل
          if (res != null)
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. معاينة الصورة (قابلة للتكبير)
                  Expanded(
                    flex: 4,
                    child: Container(
                      decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(12)),
                      child: Column(
                        children: [
                          Expanded(
                            child: _pickedImages.isEmpty
                                ? const Center(child: Icon(Icons.image, color: Colors.white54, size: 48))
                                : InteractiveViewer(
                                    minScale: 0.5,
                                    maxScale: 4.0,
                                    child: Image.file(_pickedImages[_activeImageIdx], fit: BoxFit.contain),
                                  ),
                          ),
                          if (_pickedImages.length > 1)
                            Padding(
                              padding: const EdgeInsets.all(6),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: List.generate(
                                  _pickedImages.length,
                                  (idx) => Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 4),
                                    child: ChoiceChip(
                                      label: Text('صورة ${idx + 1}'),
                                      selected: idx == _activeImageIdx,
                                      onSelected: (_) => setState(() => _activeImageIdx = idx),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),

                  // 2. جدول المراجعة والتوجيه الذكي
                  Expanded(
                    flex: 7,
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade300)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // مطابقة المورد + التوجيه الذكي
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: DropdownButtonFormField<int>(
                                  value: _matchedSupplierId,
                                  isDense: true,
                                  decoration: InputDecoration(
                                    labelText: 'المورد / الشركة (${res.partyName.isEmpty ? 'غير محدد' : res.partyName})',
                                    border: const OutlineInputBorder(),
                                  ),
                                  items: suppliers.map((s) => DropdownMenuItem(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis))).toList(),
                                  onChanged: (v) => setState(() => _matchedSupplierId = v),
                                ),
                              ),
                              const SizedBox(width: 6),
                              IconButton.filledTonal(
                                tooltip: 'إنشاء مورد جديد',
                                icon: const Icon(Icons.add_business_rounded),
                                onPressed: _createSupplierQuickly,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 2,
                                child: DropdownButtonFormField<String>(
                                  value: _routingDestination,
                                  isDense: true,
                                  decoration: const InputDecoration(labelText: 'توجيه البيانات إلى:', border: OutlineInputBorder()),
                                  items: const [
                                    DropdownMenuItem(value: 'purchase_invoice', child: Text('فاتورة مشتريات جديدة (مخزون + مورد)')),
                                    DropdownMenuItem(value: 'legacy_all_rows', child: Text('ديون قديمة للمورد (استيراد كل الحركات)')),
                                    DropdownMenuItem(value: 'legacy_single', child: Text('ديون قديمة للمورد (الرصيد النهائي سطر واحد)')),
                                    DropdownMenuItem(value: 'stocktake', child: Text('ترحيل لجلسة الجرد السريع')),
                                  ],
                                  onChanged: (v) => setState(() => _routingDestination = v ?? 'purchase_invoice'),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),

                          // شريط التحقق من توازن كشف الحساب
                          if (res.detectedType == 'account_statement') ...[
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: res.isStatementBalanced ? Colors.green.shade50 : Colors.orange.shade50,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: res.isStatementBalanced ? Colors.green : Colors.orange),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('إجمالي مدين: ${_fmt.format(res.statementTotalDebit)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                  Text('إجمالي دائن: ${_fmt.format(res.statementTotalCredit)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                  Text('الرصيد المحسوب: ${_fmt.format(res.statementComputedBalance)} ${res.currencyCode}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo, fontSize: 12.5)),
                                  Text(
                                    res.isStatementBalanced ? 'متوازن ✓' : 'فارق: ${_fmt.format(res.balanceDiscrepancy)} ⚠️',
                                    style: TextStyle(fontWeight: FontWeight.bold, color: res.isStatementBalanced ? Colors.green.shade800 : Colors.red),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],

                          // الجدول القابل للتعديل
                          Expanded(
                            child: res.detectedType == 'account_statement'
                                ? _buildEditableStatementList()
                                : _buildEditablePurchaseList(),
                          ),

                          const SizedBox(height: 10),
                          SizedBox(
                            height: 46,
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                              icon: _isRouting
                                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : const Icon(Icons.check_circle_outline),
                              label: const Text('اعتماد وترحيل البيانات وأرشفة المستند الآن', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5)),
                              onPressed: _isRouting ? null : _executeRouting,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEditablePurchaseList() {
    if (_editablePurchaseItems.isEmpty) {
      return const Center(child: Text('لا توجد أصناف مستخرجة.'));
    }
    return ListView.separated(
      itemCount: _editablePurchaseItems.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final itm = _editablePurchaseItems[i];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: TextFormField(
                  initialValue: itm.name,
                  decoration: const InputDecoration(labelText: 'الصنف', isDense: true, border: OutlineInputBorder()),
                  onChanged: (v) => itm.name = v,
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 64,
                child: TextFormField(
                  initialValue: itm.qty.toString(),
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'كمية', isDense: true, border: OutlineInputBorder()),
                  onChanged: (v) => setState(() => itm.qty = int.tryParse(v) ?? 1),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 60,
                child: TextFormField(
                  initialValue: itm.bonusQty.toString(),
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'بونص', isDense: true, border: OutlineInputBorder()),
                  onChanged: (v) => setState(() => itm.bonusQty = int.tryParse(v) ?? 0),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 86,
                child: TextFormField(
                  initialValue: itm.unitCost.toStringAsFixed(0),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'شراء', isDense: true, border: OutlineInputBorder()),
                  onChanged: (v) {
                    setState(() {
                      itm.unitCost = double.tryParse(v) ?? 0;
                      itm.sellingPrice = SmartPricingEngine.calculateSellingPrice(cost: itm.unitCost, marginPct: itm.profitMarginPct);
                    });
                  },
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 86,
                child: TextFormField(
                  key: ValueKey('sell_${i}_${itm.sellingPrice}'),
                  initialValue: itm.sellingPrice.toStringAsFixed(0),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'بيع تلقائي', isDense: true, border: OutlineInputBorder()),
                  onChanged: (v) => itm.sellingPrice = double.tryParse(v) ?? 0,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                onPressed: () => setState(() => _editablePurchaseItems.removeAt(i)),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildEditableStatementList() {
    if (_editableStatementRows.isEmpty) {
      return const Center(child: Text('لا توجد حركات مستخرجة من كشف الحساب.'));
    }
    return ListView.separated(
      itemCount: _editableStatementRows.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final r = _editableStatementRows[i];
        return Container(
          color: r.hasIssue ? Colors.orange.shade50 : Colors.transparent,
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(
            children: [
              SizedBox(
                width: 92,
                child: TextFormField(
                  initialValue: r.date,
                  decoration: const InputDecoration(labelText: 'التاريخ', isDense: true, border: OutlineInputBorder()),
                  onChanged: (v) => r.date = v,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                flex: 2,
                child: TextFormField(
                  initialValue: '${r.docType} ${r.docNumber}'.trim(),
                  decoration: const InputDecoration(labelText: 'المستند والرقم', isDense: true, border: OutlineInputBorder()),
                  onChanged: (v) => r.docType = v,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                flex: 2,
                child: TextFormField(
                  initialValue: r.description,
                  decoration: const InputDecoration(labelText: 'البيان', isDense: true, border: OutlineInputBorder()),
                  onChanged: (v) => r.description = v,
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 84,
                child: TextFormField(
                  initialValue: r.debit.toStringAsFixed(0),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'مدين', isDense: true, border: OutlineInputBorder()),
                  onChanged: (v) => setState(() => r.debit = double.tryParse(v) ?? 0),
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 84,
                child: TextFormField(
                  initialValue: r.credit.toStringAsFixed(0),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'دائن', isDense: true, border: OutlineInputBorder()),
                  onChanged: (v) => setState(() => r.credit = double.tryParse(v) ?? 0),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                onPressed: () => setState(() => _editableStatementRows.removeAt(i)),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildArchiveTab() {
    if (_archiveDocs.isEmpty) {
      return const Center(child: Text('لا توجد مستندات مؤرشفة إلكترونياً بعد.'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: _archiveDocs.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final d = _archiveDocs[i];
        return Card(
          child: ListTile(
            leading: const Icon(Icons.image_outlined, color: Colors.indigo),
            title: Text('${d.partyName ?? 'مستند'} — ${d.referenceNumber ?? d.docType}', style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${d.aiSummary ?? ''} • ${DateFormat('yyyy-MM-dd HH:mm').format(d.createdAt)}'),
            trailing: FilledButton.tonalIcon(
              icon: const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('عرض الصورة'),
              onPressed: () {
                final f = File(d.filePath);
                if (!f.existsSync()) return;
                showDialog(
                  context: context,
                  builder: (ctx) => Dialog(
                    child: SizedBox(
                      width: 720,
                      height: 620,
                      child: Column(
                        children: [
                          AppBar(title: Text(d.partyName ?? 'صورة المستند'), automaticallyImplyLeading: false, actions: [
                            IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
                          ]),
                          Expanded(child: InteractiveViewer(child: Image.file(f, fit: BoxFit.contain))),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}
