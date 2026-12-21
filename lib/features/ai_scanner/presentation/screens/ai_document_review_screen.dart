// شاشة الاستيراد الذكي السريع بالذكاء الاصطناعي (Gemini 2.5 Flash) + المراجعة والتوجيه + الأرشفة الإلكترونية المربوطة - PharmaOS
import 'dart:io';
import 'package:drift/drift.dart' as drift;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/utils/smart_pricing_engine.dart';
import '../../../../core/widgets/original_document_viewer_dialog.dart';
import '../../../../core/widgets/searchable_entity_picker.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../customers/domain/entities/customers_entity.dart';
import '../../../customers/domain/repositories/customers_repository.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../../opening_balances/presentation/screens/legacy_balances_screen.dart';
import '../../../purchases/domain/entities/purchases_entity.dart';
import '../../../purchases/domain/repositories/purchases_repository.dart';
import '../../../purchases/presentation/screens/purchases_screen.dart';
import '../../../stocktake/data/stocktake_repository.dart';
import '../../../stocktake/presentation/screens/stocktake_screen.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/domain/repositories/suppliers_repository.dart';
import '../../data/ai_document_scanner_service.dart';
import '../widgets/ai_invoice_copilot_panel.dart';

import '../../../../core/widgets/section_help_button.dart';
class AiDocumentReviewScreen extends ConsumerStatefulWidget {
  final int initialTabIndex;
  final bool autoStartPicker;
  final int? initialSupplierId;
  final int? initialCustomerId;
  final String? initialRouteMode; // 'purchase_invoice' | 'supplier_debt' | 'customer_debt' | 'stocktake'
  final List<File>? initialFiles;
  final bool forcePurchaseRoute;

  const AiDocumentReviewScreen({
    super.key,
    this.initialTabIndex = 0,
    this.autoStartPicker = false,
    this.initialSupplierId,
    this.initialCustomerId,
    this.initialRouteMode,
    this.initialFiles,
    this.forcePurchaseRoute = false,
  });

  @override
  ConsumerState<AiDocumentReviewScreen> createState() => _AiDocumentReviewScreenState();
}

class _AiDocumentReviewScreenState extends ConsumerState<AiDocumentReviewScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<File> _pickedFiles = [];
  List<File> _enhancedFiles = [];
  bool _showClarifiedTextPanel = false; // التبديل بين الصورة الأصلية النقية وعرض النص الموضّح بالذكاء الاصطناعي
  int _manualRotation = 0;
  String _analyzeStepText = '🤖 جاري توضيح النصوص وقراءة الجداول عبر Gemini 4 Hydrogen...';
  int _activePreviewIndex = 0;
  bool _analyzing = false;
  bool _saving = false;

  File get _activeDisplayFile {
    if (_activePreviewIndex < _enhancedFiles.length &&
        _enhancedFiles[_activePreviewIndex].existsSync()) {
      return _enhancedFiles[_activePreviewIndex];
    }
    return _pickedFiles[_activePreviewIndex];
  }

  AiDocumentScanResult? _result;
  List<AiExtractedPurchaseItem> _purchaseItems = [];
  List<AiExtractedStatementRow> _statementRows = [];

  final _partyNameCtrl = TextEditingController();
  final _partyFocusNode = FocusNode();
  final _invNoCtrl = TextEditingController();
  final _invNoFocusNode = FocusNode();
  final _docDateCtrl = TextEditingController(text: DateFormat('yyyy-MM-dd').format(DateTime.now()));
  final _manualAmountCtrl = TextEditingController();
  bool _validationHighlight = false;
  String _currency = 'YER_OLD';
  String _targetRoute = 'purchase_invoice'; // purchase_invoice | supplier_debt | customer_debt | stocktake
  bool _importStatementDetailed = true;
  bool _showCoPilot = true;
  bool _payPurchaseCash = false; // false = آجل على حساب المورد الموحّد | true = مدفوع نقداً من الصندوق
  final _customMarginCtrl = TextEditingController(text: '25');

  double get _liveTotalDebit => _statementRows.fold(0.0, (s, r) => s + r.debit);
  double get _liveTotalCredit => _statementRows.fold(0.0, (s, r) => s + r.credit);
  double get _liveNetBalance => double.parse((_liveTotalDebit - _liveTotalCredit).abs().toStringAsFixed(2));
  bool get _isLiveBalanced {
    final rep = _result?.reportedFinalBalance ?? 0.0;
    return rep == 0 || (_liveNetBalance - rep.abs()).abs() <= 5.0;
  }

  List<SupplierEntity> _suppliers = [];
  List<CustomerEntity> _customers = [];
  int? _matchedSupplierId;
  int? _matchedCustomerId;

  List<ArchivedDocumentEntity> _archive = [];
  final _archiveSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 1),
    );
    _loadInitial().then((_) {
      if (!mounted) return;
      if (widget.initialSupplierId != null) {
        final match = _suppliers.where((s) => s.id == widget.initialSupplierId).firstOrNull;
        if (match != null) {
          setState(() {
            _matchedSupplierId = match.id;
            _partyNameCtrl.text = match.name;
          });
        }
      }
      if (widget.initialCustomerId != null) {
        final match = _customers.where((c) => c.id == widget.initialCustomerId).firstOrNull;
        if (match != null) {
          setState(() {
            _matchedCustomerId = match.id;
            _partyNameCtrl.text = match.name;
          });
        }
      }
      if (widget.initialRouteMode != null && widget.initialRouteMode!.isNotEmpty) {
        setState(() => _targetRoute = widget.initialRouteMode!);
      }
      if (widget.initialFiles != null && widget.initialFiles!.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _analyzeFiles(widget.initialFiles!);
        });
      } else if (widget.autoStartPicker) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _pickAndAnalyze();
        });
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _partyNameCtrl.dispose();
    _partyFocusNode.dispose();
    _invNoCtrl.dispose();
    _invNoFocusNode.dispose();
    _docDateCtrl.dispose();
    _manualAmountCtrl.dispose();
    _archiveSearchCtrl.dispose();
    _customMarginCtrl.dispose();
    super.dispose();
  }

  void _applyMarginToAll(double pct) {
    if (_purchaseItems.isEmpty) return;
    setState(() {
      for (final it in _purchaseItems) {
        it.applyProfitMargin(pct);
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم تسعير جميع الأصناف (${_purchaseItems.length}) بنسبة ربح +${pct.toStringAsFixed(pct % 1 == 0 ? 0 : 1)}% (باكت / شريط / حبة) ✓'),
        backgroundColor: const Color(0xFF059669),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _roundAllPrices(double step) {
    if (_purchaseItems.isEmpty) return;
    setState(() {
      for (final it in _purchaseItems) {
        it.roundSellingPriceToNearest(step);
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم تقريب أسعار البيع لأقرب ${step.toStringAsFixed(0)} ر.ي ✓'),
        backgroundColor: const Color(0xFF0284C7),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _showCustomMarginDialog() async {
    final ctrl = TextEditingController(text: _customMarginCtrl.text);
    final pct = await showDialog<double>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تسعير جميع الأصناف بنسبة ربح مخصصة %'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'نسبة الربح المطلوبة % (مثال: 18 أو 35)',
              border: OutlineInputBorder(),
              suffixText: '%',
            ),
            onSubmitted: (_) {
              final v = double.tryParse(ctrl.text.trim());
              Navigator.pop(ctx, v);
            },
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, double.tryParse(ctrl.text.trim())),
              child: const Text('تطبيق على الكل'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (pct != null && pct >= 0 && pct <= 500 && mounted) {
      _customMarginCtrl.text = pct.toStringAsFixed(pct % 1 == 0 ? 0 : 1);
      _applyMarginToAll(pct);
    }
  }

  Future<void> _loadInitial() async {
    final sups = await sl<SuppliersRepository>().getAll();
    final custs = await sl<CustomersRepository>().getAll();
    final docs = await sl<AiDocumentScannerService>().listArchivedDocuments(searchQuery: _archiveSearchCtrl.text);
    if (!mounted) return;
    setState(() {
      _suppliers = sups;
      _customers = custs;
      _archive = docs;
    });
  }

  Future<void> _pickAndAnalyze() async {
    final picked = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (picked == null || picked.files.isEmpty) return;

    final files = picked.paths.whereType<String>().map((path) => File(path)).toList();
    await _analyzeFiles(files);
  }

  Future<void> _analyzeFiles(List<File> files, {int rotationDegrees = 0}) async {
    if (files.isEmpty) return;
    setState(() {
      _pickedFiles = files;
      _enhancedFiles = [];
      _manualRotation = rotationDegrees;
      _showClarifiedTextPanel = false;
      _activePreviewIndex = 0;
      _analyzing = true;
      _analyzeStepText = '🤖 جاري توضيح النصوص وقراءة كافة الجداول وتفقيد المبلغ عبر Gemini 4 Hydrogen...';
      _result = null;
    });

    final defaultMargin = await SmartPricingEngine.getDefaultMarginPct();
    final res = await sl<AiDocumentScannerService>().analyzeImages(
      files,
      defaultMarginPct: defaultMargin,
      enhanceWithAi: true,
      manualRotationDegrees: rotationDegrees,
      onProgress: (step) {
        if (mounted) setState(() => _analyzeStepText = step);
      },
    );
    if (!mounted) return;

    int? matchedSupId;
    int? matchedCustId;
    String resolvedPartyName = res.partyName;

    // إذا تم فتح الشاشة من داخل صفحة مورد أو عميل محدد، نُبقي نفس الجهة مثبتة بدقة دون استبدالها باسم الصيدلية
    if (widget.initialSupplierId != null) {
      final preset = _suppliers.where((s) => s.id == widget.initialSupplierId).firstOrNull;
      if (preset != null) {
        matchedSupId = preset.id;
        resolvedPartyName = preset.name;
      }
    } else if (widget.initialCustomerId != null) {
      final preset = _customers.where((c) => c.id == widget.initialCustomerId).firstOrNull;
      if (preset != null) {
        matchedCustId = preset.id;
        resolvedPartyName = preset.name;
      }
    } else if (res.partyName.isNotEmpty) {
      final norm = res.partyName.toLowerCase();
      final supMatch = _suppliers.where((s) => s.name.toLowerCase().contains(norm) || norm.contains(s.name.toLowerCase())).firstOrNull;
      matchedSupId = supMatch?.id;
      final custMatch = _customers.where((c) => c.name.toLowerCase().contains(norm) || norm.contains(c.name.toLowerCase())).firstOrNull;
      matchedCustId = custMatch?.id;
    }

    String defaultRoute = widget.initialRouteMode ?? 'purchase_invoice';
    if (!widget.forcePurchaseRoute && widget.initialRouteMode == null) {
      if (res.documentType == 'supplier_statement' || res.statementRows.isNotEmpty) {
        defaultRoute = 'supplier_debt';
      } else if (res.documentType == 'legacy_debt') {
        defaultRoute = matchedCustId != null && matchedSupId == null ? 'customer_debt' : 'supplier_debt';
      }
    }

    final estAmount = res.reportedFinalBalance > 0
        ? res.reportedFinalBalance
        : (res.purchaseItems.isNotEmpty
            ? res.purchaseItems.fold<double>(0, (s, i) => s + i.lineTotal)
            : res.computedNetBalance);

    setState(() {
      _analyzing = false;
      _result = res;
      _enhancedFiles = List.of(res.enhancedFiles);
      _purchaseItems = List.of(res.purchaseItems);
      _statementRows = List.of(res.statementRows);
      _partyNameCtrl.text = resolvedPartyName;
      _invNoCtrl.text = res.invoiceNumber;
      if (res.docDate.isNotEmpty) _docDateCtrl.text = res.docDate;
      _manualAmountCtrl.text = estAmount > 0 ? estAmount.toStringAsFixed(0) : '';
      _currency = res.currencyCode;
      _matchedSupplierId = matchedSupId;
      _matchedCustomerId = matchedCustId;
      _targetRoute = defaultRoute;
    });

    if (res.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.errorMessage!), backgroundColor: Colors.red.shade700, duration: const Duration(seconds: 6)),
      );
    }
  }

  Future<void> _pickSupplierDialog() async {
    final chosen = await showSearchableEntityPicker<SupplierEntity>(
      context: context,
      items: _suppliers,
      title: 'اختر المورد أو الشركة',
      searchHint: 'ابحث باسم المورد...',
      itemLabelBuilder: (s) => s.name,
      searchFilter: (s, q) => s.name.toLowerCase().contains(q.toLowerCase()),
    );
    if (chosen != null && mounted) {
      setState(() {
        _matchedSupplierId = chosen.id;
        _partyNameCtrl.text = chosen.name;
      });
    }
  }

  Future<void> _pickCustomerDialog() async {
    final chosen = await showSearchableEntityPicker<CustomerEntity>(
      context: context,
      items: _customers,
      title: 'اختر العميل',
      searchHint: 'ابحث باسم العميل...',
      itemLabelBuilder: (c) => c.name,
      searchFilter: (c, q) => c.name.toLowerCase().contains(q.toLowerCase()),
    );
    if (chosen != null && mounted) {
      setState(() {
        _matchedCustomerId = chosen.id;
        _partyNameCtrl.text = chosen.name;
      });
    }
  }

  Future<int?> _ensureSupplier() async {
    if (_matchedSupplierId != null) return _matchedSupplierId;
    final name = _partyNameCtrl.text.trim();
    if (name.isEmpty) return null;
    final created = await sl<SuppliersRepository>().create(name: name);
    await _loadInitial();
    if (mounted) setState(() => _matchedSupplierId = created.id);
    return created.id;
  }

  Future<int?> _ensureCustomer() async {
    if (_matchedCustomerId != null) return _matchedCustomerId;
    final name = _partyNameCtrl.text.trim();
    if (name.isEmpty) return null;
    final created = await sl<CustomersRepository>().create(name: name);
    await _loadInitial();
    if (mounted) setState(() => _matchedCustomerId = created.id);
    return created.id;
  }

  Future<void> _createPartyInline({required bool isCustomer}) async {
    final nameCtrl = TextEditingController(text: _partyNameCtrl.text.trim());
    final phoneCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(isCustomer ? 'إضافة عميل جديد فورياً' : 'إضافة مورد / شركة جديدة فورياً'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'الاسم *', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'رقم الهاتف / الواتساب', border: OutlineInputBorder())),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ واختيار')),
          ],
        ),
      ),
    );
    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      if (isCustomer) {
        final created = await sl<CustomersRepository>().create(name: nameCtrl.text.trim(), phone: phoneCtrl.text.trim());
        await _loadInitial();
        if (mounted) {
          setState(() {
            _matchedCustomerId = created.id;
            _partyNameCtrl.text = created.name;
          });
        }
      } else {
        final created = await sl<SuppliersRepository>().create(name: nameCtrl.text.trim(), contactInfo: phoneCtrl.text.trim());
        await _loadInitial();
        if (mounted) {
          setState(() {
            _matchedSupplierId = created.id;
            _partyNameCtrl.text = created.name;
          });
        }
      }
    }
    nameCtrl.dispose();
    phoneCtrl.dispose();
  }

  Future<void> _executeRouting() async {
    if (_pickedFiles.isEmpty && _result == null) return;

    // تحقق إلزامي قبل الحفظ: اسم الشركة/المورد (أو العميل) ورقم الفاتورة/الكشف
    final partyText = _partyNameCtrl.text.trim();
    final invText = _invNoCtrl.text.trim();
    final needsParty = _targetRoute != 'stocktake';
    final needsInvoiceNo = _targetRoute != 'stocktake';

    if (needsParty && partyText.isEmpty) {
      setState(() => _validationHighlight = true);
      _partyFocusNode.requestFocus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_targetRoute == 'customer_debt'
              ? '⚠️ لا يمكن الحفظ قبل كتابة أو اختيار اسم العميل.'
              : '⚠️ لا يمكن الحفظ قبل كتابة أو اختيار اسم الشركة / المورد.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }

    if (needsParty &&
        _targetRoute != 'customer_debt' &&
        _matchedSupplierId == null &&
        (partyText == 'مؤسسة دوائية يمنية' || partyText == 'مورد' || partyText == 'غير محدد')) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تأكيد اسم الشركة / المورد'),
            content: Text(
              'اسم المورد الحالي «$partyText» يبدو عاماً ولم يتم ربطه بمورد مسجل.\nيرجى اختيار المورد/الشركة الحقيقية من القائمة أو تعديل الاسم قبل الحفظ.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('تعديل واختيار المورد'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('الحفظ بهذا الاسم'),
              ),
            ],
          ),
        ),
      );
      if (proceed != true) {
        if (mounted) {
          setState(() => _validationHighlight = true);
          _partyFocusNode.requestFocus();
        }
        return;
      }
    }

    if (needsInvoiceNo && invText.isEmpty) {
      if (!mounted) return;
      setState(() => _validationHighlight = true);
      _invNoFocusNode.requestFocus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('⚠️ لا يمكن الحفظ قبل كتابة رقم الفاتورة / رقم الكشف (لأنه غير ظاهر أو غير مقروء في الصورة).'),
          backgroundColor: Colors.red.shade700,
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    setState(() {
      _validationHighlight = false;
      _saving = true;
    });

    try {
      final scanner = sl<AiDocumentScannerService>();
      final medRepo = sl<MedicinesRepository>();
      final openRepo = sl<OpeningBalancesRepository>();
      final stkRepo = sl<StocktakeRepository>();
      final purchRepo = sl<PurchasesRepository>();

      if (_targetRoute == 'purchase_invoice') {
        if (_purchaseItems.isEmpty) {
          throw Exception('لا توجد أصناف مستخرجة لإضافتها كفاتورة مشتريات. يمكنك تغيير الوجهة إلى «دين/كشف حساب للمورد».');
        }
        final supId = await _ensureSupplier();
        if (supId == null) throw Exception('يرجى اختيار المورد أو كتابة اسمه قبل الاعتماد.');

        final db = sl<AppDatabase>();
        final lineItems = <PurchaseLineInput>[];
        final itemExtras = <({int medicineId, int bonusQty, double marginPct})>[];

        for (final item in _purchaseItems) {
          if (item.name.trim().isEmpty) continue;
          final found = await medRepo.getAll(searchQuery: item.name.trim());
          final packCost = item.effectiveUnitCost > 0 ? item.effectiveUnitCost : item.unitCost;
          final packSell = item.packSellingPrice;
          final stripCost = double.parse((packCost / item.safeStripsPerPack).toStringAsFixed(2));
          final stripSell = item.stripSellingPrice;
          final pillCost = double.parse((packCost / item.pillsPerPack).toStringAsFixed(2));
          final pillSell = item.pillSellingPrice;

          int medId;
          String medName = item.name.trim();
          if (found.isNotEmpty) {
            medId = found.first.id;
            medName = found.first.nameAr;
            // تحديث التعبئة وأسعار البيع المتعددة (باكت / شريط / حبة) للدواء المطابق
            await (db.update(db.medicines)..where((m) => m.id.equals(medId))).write(
              MedicinesCompanion(
                purchasePrice: drift.Value(pillCost > 0 ? pillCost : packCost),
                sellingPrice: drift.Value(pillSell > 0 ? pillSell : packSell),
                qtyPerPack: drift.Value(item.safeStripsPerPack),
                qtyPerStrip: drift.Value(item.safePillsPerStrip),
                packPurchasePrice: drift.Value(packCost),
                packSellingPrice: drift.Value(packSell),
                stripPurchasePrice: drift.Value(stripCost),
                stripSellingPrice: drift.Value(stripSell),
              ),
            );
          } else {
            final created = await medRepo.create(
              nameAr: item.name.trim(),
              nameEn: item.name.trim(),
              unit: item.pillsPerPack > 1 ? 'حبة' : 'باكت',
              reorderLevel: 5,
              purchasePrice: pillCost > 0 ? pillCost : packCost,
              sellingPrice: pillSell > 0 ? pillSell : packSell,
              qtyPerPack: item.safeStripsPerPack,
              qtyPerStrip: item.safePillsPerStrip,
              packPurchasePrice: packCost,
              packSellingPrice: packSell,
              stripPurchasePrice: stripCost,
              stripSellingPrice: stripSell,
            );
            medId = created.id;
          }
          final totalPacks = (item.qty + item.bonusQty).clamp(1, 999999);
          final totalBaseQty = totalPacks * item.pillsPerPack;
          final exp = DateTime.tryParse(item.expiryDate) ?? DateTime.now().add(const Duration(days: 365));
          lineItems.add(PurchaseLineInput(
            medicineId: medId,
            medicineName: medName,
            quantity: totalBaseQty,
            unitCost: item.pillsPerPack > 1 ? pillCost : packCost,
            sellingPrice: item.pillsPerPack > 1 ? pillSell : packSell,
            unitName: 'باكت',
            selectedQuantity: totalPacks,
            batchNumber: item.batchNo.isNotEmpty ? item.batchNo : 'AI-${DateTime.now().millisecondsSinceEpoch % 10000}',
            expiryDate: exp,
            qtyCarton: 0,
            qtyPack: totalPacks,
            qtyStrip: 0,
            qtyPill: 0,
          ));
          itemExtras.add((medicineId: medId, bonusQty: item.bonusQty, marginPct: item.profitMarginPct));
        }

        // حفظ الصورة الأصلية أولاً وتمريرها مباشرة لفاتورة المشتريات + ربطها بجدول الأرشفة
        String? savedPath;
        int? archiveId;
        if (_pickedFiles.isNotEmpty) {
          final arch = await scanner.saveAndArchiveAttachment(
            sourceFile: _activeDisplayFile,
            docType: 'purchase_invoice',
            partyType: 'supplier',
            partyId: supId,
            partyName: _partyNameCtrl.text.trim(),
            referenceNumber: _invNoCtrl.text.trim(),
            aiSummary: _result?.rawSummary ?? 'فاتورة مشتريات مستوردة بالذكاء الاصطناعي',
          );
          savedPath = arch.savedPath;
          archiveId = arch.archiveId;
        }

        final computedInvoiceTotal = lineItems.fold<double>(0.0, (s, l) => s + (l.unitCost * l.quantity));
        final createdPurchase = await purchRepo.createPurchase(
          supplierId: supId,
          supplierInvoiceRef: _invNoCtrl.text.trim().isNotEmpty ? _invNoCtrl.text.trim() : null,
          items: lineItems,
          paidAmount: _payPurchaseCash ? computedInvoiceTotal : 0.0,
          invoiceImagePath: savedPath,
        );

        // حفظ العملة وسعر الصرف والبونص ونسبة الربح والربط الثنائي للأرشفة
        final rate = await openRepo.getRateForCurrency(_currency);
        await db.customStatement(
          'UPDATE purchases SET currency_code = ?, exchange_rate = ? WHERE id = ?;',
          [_currency, rate, createdPurchase.id],
        );
        for (final ex in itemExtras) {
          await db.customStatement(
            'UPDATE purchase_items SET bonus_qty = ?, margin_pct = ? WHERE purchase_id = ? AND medicine_id = ?;',
            [ex.bonusQty, ex.marginPct, createdPurchase.id, ex.medicineId],
          );
        }

        // ربط ثنائي الاتجاه بين سجل الفاتورة والأرشيف الإلكتروني
        if (savedPath != null && archiveId != null) {
          await db.customStatement(
            'UPDATE purchases SET invoice_image_path = ?, attachment_image_path = ?, archived_document_id = ? WHERE id = ?;',
            [savedPath, savedPath, archiveId, createdPurchase.id],
          );
          await db.customStatement(
            'UPDATE archived_documents SET reference_id = ?, linked_table = \'purchases\', linked_record_id = ?, reference_number = ? WHERE id = ?;',
            [createdPurchase.id, createdPurchase.id, createdPurchase.purchaseNumber, archiveId],
          );
        }
        AppRefreshBus.notify('ai_purchase_saved_${createdPurchase.id}');

        await _loadInitial();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تم حفظ فاتورة المشتريات #${createdPurchase.purchaseNumber} في المخزون والفواتير الشاملة مع الصورة الأصلية ✓'),
            backgroundColor: const Color(0xFF059669),
          ),
        );
      } else if (_targetRoute == 'supplier_debt') {
        final supId = await _ensureSupplier();
        if (supId == null) throw Exception('يرجى اختيار المورد أو كتابة اسمه.');
        final supName = _partyNameCtrl.text.trim();

        String? savedPath;
        int? archiveId;
        if (_pickedFiles.isNotEmpty) {
          final arch = await scanner.saveAndArchiveAttachment(
            sourceFile: _activeDisplayFile,
            docType: 'supplier_statement',
            partyType: 'supplier',
            partyId: supId,
            partyName: supName,
            referenceNumber: _invNoCtrl.text.trim(),
            aiSummary: _result?.rawSummary ?? 'كشف حساب / دين سابق لمورد',
          );
          savedPath = arch.savedPath;
          archiveId = arch.archiveId;
        }

        int? firstRecordId;
        if (_importStatementDetailed && _statementRows.isNotEmpty) {
          for (final row in _statementRows) {
            final isCreditPayable = row.debit >= row.credit;
            final amt = isCreditPayable ? row.debit : row.credit;
            if (amt <= 0) continue;
            final effectiveInvNo = row.docNumber.trim().isNotEmpty
                ? row.docNumber.trim()
                : (_invNoCtrl.text.trim().isNotEmpty ? _invNoCtrl.text.trim() : null);
            final id = await openRepo.addLegacyBalance(
              partyType: 'supplier',
              partyId: supId,
              partyName: supName,
              invoiceNumber: effectiveInvNo,
              direction: isCreditPayable ? 'credit_payable' : 'debit_receivable',
              amount: amt,
              currencyCode: row.currencyCode,
              docDate: row.docDate.isNotEmpty ? row.docDate : _docDateCtrl.text.trim(),
              docType: row.docType,
              referenceNo: row.referenceNo.isNotEmpty ? row.referenceNo : null,
              notes: row.description,
              attachmentImagePath: savedPath,
              archivedDocumentId: archiveId,
            );
            firstRecordId ??= id;
          }
        } else {
          final parsedManual = double.tryParse(_manualAmountCtrl.text.trim());
          final finalBal = (parsedManual != null && parsedManual > 0)
              ? parsedManual
              : ((_result?.reportedFinalBalance ?? 0) > 0
                  ? _result!.reportedFinalBalance
                  : (_result?.computedNetBalance ?? 0.0));
          if (finalBal <= 0) throw Exception('أدخل مبلغاً أكبر من صفر للترحيل.');
          firstRecordId = await openRepo.addLegacyBalance(
            partyType: 'supplier',
            partyId: supId,
            partyName: supName,
            invoiceNumber: _invNoCtrl.text.trim().isNotEmpty ? _invNoCtrl.text.trim() : null,
            direction: 'credit_payable',
            amount: finalBal,
            currencyCode: _currency,
            docDate: _docDateCtrl.text.trim(),
            docType: 'opening_balance',
            notes: _result?.rawSummary ?? 'رصيد سابق مستورد بالذكاء الاصطناعي',
            attachmentImagePath: savedPath,
            archivedDocumentId: archiveId,
          );
        }

        if (archiveId != null && firstRecordId != null) {
          await sl<AppDatabase>().customStatement(
            'UPDATE archived_documents SET reference_id = ?, linked_table = \'legacy_balances\', linked_record_id = ? WHERE id = ?;',
            [firstRecordId, firstRecordId, archiveId],
          );
        }
        await _loadInitial();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تم ترحيل كشف/دين المورد وحفظ الصورة الأصلية داخل نفس السجل والأرشيف الإلكتروني ✓'),
            backgroundColor: Color(0xFF059669),
          ),
        );
      } else if (_targetRoute == 'customer_debt') {
        final custId = await _ensureCustomer();
        if (custId == null) throw Exception('يرجى اختيار العميل أو كتابة اسمه.');
        final custName = _partyNameCtrl.text.trim();
        final parsedAmt = double.tryParse(_manualAmountCtrl.text.trim());
        final amt = (parsedAmt != null && parsedAmt > 0)
            ? parsedAmt
            : ((_result?.reportedFinalBalance ?? 0) > 0
                ? _result!.reportedFinalBalance
                : _purchaseItems.fold<double>(0, (s, i) => s + i.lineTotal));
        if (amt <= 0) throw Exception('أدخل مبلغ دين العميل للترحيل.');

        String? savedPath;
        int? archiveId;
        if (_pickedFiles.isNotEmpty) {
          final arch = await scanner.saveAndArchiveAttachment(
            sourceFile: _activeDisplayFile,
            docType: 'customer_debt',
            partyType: 'customer',
            partyId: custId,
            partyName: custName,
            referenceNumber: _invNoCtrl.text.trim(),
            aiSummary: _result?.rawSummary ?? 'دين عميل سابق مستورد بالذكاء الاصطناعي',
          );
          savedPath = arch.savedPath;
          archiveId = arch.archiveId;
        }

        final recId = await openRepo.addLegacyBalance(
          partyType: 'customer',
          partyId: custId,
          partyName: custName,
          invoiceNumber: _invNoCtrl.text.trim().isNotEmpty ? _invNoCtrl.text.trim() : null,
          direction: 'debit_receivable',
          amount: amt,
          currencyCode: _currency,
          docDate: _docDateCtrl.text.trim(),
          docType: 'opening_balance',
          notes: _result?.rawSummary ?? 'دين سابق لعميل مستورد بالذكاء الاصطناعي',
          attachmentImagePath: savedPath,
          archivedDocumentId: archiveId,
        );

        if (archiveId != null) {
          await sl<AppDatabase>().customStatement(
            'UPDATE archived_documents SET reference_id = ?, linked_table = \'legacy_balances\', linked_record_id = ? WHERE id = ?;',
            [recId, recId, archiveId],
          );
        }
        await _loadInitial();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تم ترحيل دين العميل مع حفظ الصورة الأصلية داخل نفس الفاتورة والأرشيف ✓'),
            backgroundColor: Color(0xFF059669),
          ),
        );
      } else {
        // إرسال لجلسة جرد سريع
        final sessionId = await stkRepo.createDraftSession(
          type: 'opening',
          notes: 'جرد مستورد بالذكاء الاصطناعي — ${_partyNameCtrl.text.trim()}',
          createdBy: ref.read(authNotifierProvider).user?.id,
        );
        for (final item in _purchaseItems) {
          if (item.name.trim().isEmpty) continue;
          final found = await medRepo.getAll(searchQuery: item.name.trim());
          int medId;
          if (found.isNotEmpty) {
            medId = found.first.id;
          } else {
            final created = await medRepo.create(
              nameAr: item.name.trim(),
              nameEn: item.name.trim(),
              unit: 'باكت',
              reorderLevel: 5,
              purchasePrice: item.effectiveUnitCost,
              sellingPrice: item.sellingPrice > 0 ? item.sellingPrice : item.effectiveUnitCost * 1.2,
            );
            medId = created.id;
          }
          await stkRepo.upsertStocktakeItem(
            sessionId: sessionId,
            medicineId: medId,
            actualQtyPills: (item.qty + item.bonusQty).clamp(1, 999999),
            unitCostPerPill: item.effectiveUnitCost,
            sellingPricePerPill: item.sellingPrice,
            profitMarginPct: item.profitMarginPct,
            expiryDate: item.expiryDate,
            batchNo: item.batchNo,
            categorySection: item.section,
          );
        }
        if (_pickedFiles.isNotEmpty) {
          await scanner.saveAndArchiveAttachment(
            sourceFile: _activeDisplayFile,
            docType: 'stocktake',
            partyName: _partyNameCtrl.text.trim(),
            referenceNumber: 'STK-$sessionId',
            linkedTable: 'stocktake_sessions',
            linkedRecordId: sessionId,
            aiSummary: _result?.rawSummary ?? 'ورقة جرد مستوردة بالذكاء الاصطناعي',
          );
        }
        AppRefreshBus.notify('ai_stocktake_$sessionId');
        await _loadInitial();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تم إرسال ${_purchaseItems.length} صنفاً لجلسة الجرد #$sessionId وأرشفة الصورة الأصلية ✓'),
            backgroundColor: Colors.teal,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر الاعتماد: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCustomerRoute = _targetRoute == 'customer_debt';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('الاستيراد الذكي السريع بالذكاء الاصطناعي + الأرشفة الإلكترونية'),
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              const Tab(icon: Icon(Icons.document_scanner_rounded), text: 'قراءة ومراجعة وتوجيه الفواتير والكشوفات (AI)'),
              Tab(icon: const Icon(Icons.folder_copy_outlined), text: 'الأرشفة الإلكترونية (${_archive.length})'),
            ],
          ),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.aiScanner),
            if (_pickedFiles.isNotEmpty && _targetRoute == 'purchase_invoice')
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: _showCoPilot ? const Color(0xFFDBEAFE) : Colors.grey.shade100,
                    foregroundColor: const Color(0xFF1D4ED8),
                  ),
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  label: Text(_showCoPilot ? 'إخفاء Co-Pilot' : 'فتح دردشة Co-Pilot'),
                  onPressed: () => setState(() => _showCoPilot = !_showCoPilot),
                ),
              ),
            FilledButton.icon(
              icon: const Icon(Icons.add_a_photo_rounded, size: 18),
              label: const Text('رفع صورة / صور للتحليل السريع'),
              onPressed: _analyzing ? null : _pickAndAnalyze,
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: TabBarView(
          controller: _tabController,
          children: [
            // التبويب 1: المراجعة والتوجيه
            _analyzing
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 14),
                        Text(
                          _analyzeStepText,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'يتم تدوير الورقة تلقائياً وإزالة الظلال ورفع حدة الحروف بالذكاء الاصطناعي ثم قراءة الجداول وتفقيد المبلغ بدقة عالية',
                          style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                        ),
                      ],
                    ),
                  )
                : _pickedFiles.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.auto_awesome_rounded, size: 72, color: Colors.teal.shade300),
                            const SizedBox(height: 14),
                            const Text('ارفع صورة فاتورة مشتريات أو كشف حساب مورد/عميل أو ورقة دين سابق', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 6),
                            const Text('تُحفظ الصورة الأصلية تلقائياً داخل نفس الفاتورة وفي الأرشفة الإلكترونية مع إمكانية التكبير والطباعة', style: TextStyle(color: Colors.blueGrey)),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              icon: const Icon(Icons.upload_file_rounded),
                              label: const Text('اختيار صورة / صور الآن'),
                              onPressed: _pickAndAnalyze,
                            ),
                          ],
                        ),
                      )
                    : Row(
                        children: [
                          // اليمين: معاينة الصورة الأصلية
                          Expanded(
                            flex: 4,
                            child: Container(
                              margin: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F172A),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    child: Row(
                                      children: [
                                        Text('الصورة ${_activePreviewIndex + 1}/${_pickedFiles.length}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                                        const SizedBox(width: 6),
                                        SegmentedButton<bool>(
                                          style: ButtonStyle(
                                            visualDensity: VisualDensity.compact,
                                            backgroundColor: WidgetStateProperty.resolveWith((states) {
                                              if (states.contains(WidgetState.selected)) return const Color(0xFF0D9488);
                                              return const Color(0xFF1E293B);
                                            }),
                                            foregroundColor: WidgetStateProperty.all(Colors.white),
                                            side: WidgetStateProperty.all(const BorderSide(color: Color(0xFF334155))),
                                          ),
                                          segments: const [
                                            ButtonSegment(value: false, label: Text('📷 الصورة الأصلية', style: TextStyle(fontSize: 11))),
                                            ButtonSegment(value: true, label: Text('✨ النص الموضّح AI', style: TextStyle(fontSize: 11))),
                                          ],
                                          selected: {_showClarifiedTextPanel},
                                          onSelectionChanged: (s) => setState(() => _showClarifiedTextPanel = s.first),
                                        ),
                                        const Spacer(),
                                        IconButton(
                                          tooltip: 'تدوير الصورة 90° وإعادة القراءة بالذكاء الاصطناعي',
                                          icon: const Icon(Icons.rotate_right_rounded, color: Colors.amberAccent, size: 20),
                                          onPressed: _analyzing
                                              ? null
                                              : () => _analyzeFiles(_pickedFiles, rotationDegrees: (_manualRotation + 90) % 360),
                                        ),
                                        IconButton(
                                          tooltip: 'تكبير وطباعة الصورة الأصلية',
                                          icon: const Icon(Icons.zoom_out_map_rounded, color: Colors.tealAccent, size: 20),
                                          onPressed: () => OriginalDocumentViewerDialog.show(
                                            context,
                                            imagePath: _activeDisplayFile.path,
                                            title: 'الصورة الأصلية المرفوعة',
                                          ),
                                        ),
                                        if (_pickedFiles.length > 1) ...[
                                          IconButton(
                                            icon: const Icon(Icons.chevron_right, color: Colors.white),
                                            onPressed: _activePreviewIndex > 0 ? () => setState(() => _activePreviewIndex--) : null,
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.chevron_left, color: Colors.white),
                                            onPressed: _activePreviewIndex < _pickedFiles.length - 1 ? () => setState(() => _activePreviewIndex++) : null,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  if (_result != null && _result!.doubleChecked)
                                    Container(
                                      width: double.infinity,
                                      margin: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF0F766E).withValues(alpha: 0.3),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: const Color(0xFF14B8A6).withValues(alpha: 0.5)),
                                      ),
                                      child: const Text(
                                        '✨ تم توضيح النصوص والتدقيق المزدوج للأرقام وتفقيد المبلغ عبر Gemini 4 Hydrogen ✓',
                                        style: TextStyle(color: Color(0xFFCCFBF1), fontSize: 11, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  Expanded(
                                    child: _showClarifiedTextPanel
                                        ? Container(
                                            width: double.infinity,
                                            margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                                            padding: const EdgeInsets.all(14),
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: SingleChildScrollView(
                                              child: SelectableText(
                                                (_result?.clarifiedTranscript.isNotEmpty == true)
                                                    ? _result!.clarifiedTranscript
                                                    : (_result?.rawSummary.isNotEmpty == true
                                                        ? _result!.rawSummary
                                                        : 'لا يوجد نص موضّح مستخرج بعد — اضغط رفع صورة للتحليل.'),
                                                style: const TextStyle(fontSize: 13.5, height: 1.7, color: Color(0xFF0F172A)),
                                              ),
                                            ),
                                          )
                                        : InteractiveViewer(
                                            minScale: 0.5,
                                            maxScale: 5.0,
                                            child: Image.file(_activeDisplayFile, fit: BoxFit.contain),
                                          ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // اليسار: التوجيه والجدول القابل للتعديل
                          Expanded(
                            flex: 6,
                            child: Column(
                              children: [
                                Container(
                                  margin: const EdgeInsets.fromLTRB(12, 12, 0, 8),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: Colors.teal.shade200),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (_result != null)
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: 8),
                                          child: Chip(
                                            backgroundColor: Colors.teal.shade50,
                                            label: Text(
                                              'النوع المكتشف تلقائياً: ${_result!.documentType == 'purchase_invoice' ? 'فاتورة مشتريات تفصيلية' : (_result!.documentType == 'supplier_statement' ? 'كشف حساب مورد/عميل' : 'دين سابق')}',
                                              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade900, fontSize: 12),
                                            ),
                                          ),
                                        ),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          SizedBox(
                                            width: 220,
                                            child: TextField(
                                              controller: _partyNameCtrl,
                                              focusNode: _partyFocusNode,
                                              onChanged: (_) {
                                                if (_matchedSupplierId != null || _matchedCustomerId != null) {
                                                  setState(() {
                                                    _matchedSupplierId = null;
                                                    _matchedCustomerId = null;
                                                  });
                                                }
                                              },
                                              decoration: InputDecoration(
                                                labelText: isCustomerRoute ? 'اسم العميل *' : 'اسم المورد / الشركة *',
                                                border: const OutlineInputBorder(),
                                                enabledBorder: _validationHighlight && _partyNameCtrl.text.trim().isEmpty
                                                    ? const OutlineInputBorder(borderSide: BorderSide(color: Colors.red, width: 1.8))
                                                    : null,
                                                isDense: true,
                                              ),
                                            ),
                                          ),
                                          FilledButton.tonalIcon(
                                            icon: const Icon(Icons.search, size: 17),
                                            label: Text(isCustomerRoute ? 'اختيار عميل' : 'اختيار مورد'),
                                            onPressed: isCustomerRoute ? _pickCustomerDialog : _pickSupplierDialog,
                                          ),
                                          OutlinedButton.icon(
                                            icon: const Icon(Icons.add, size: 17),
                                            label: Text(isCustomerRoute ? '+ عميل جديد' : '+ مورد جديد'),
                                            onPressed: () => _createPartyInline(isCustomer: isCustomerRoute),
                                          ),
                                          SizedBox(
                                            width: 145,
                                            child: TextField(
                                              controller: _invNoCtrl,
                                              focusNode: _invNoFocusNode,
                                              onChanged: (_) {
                                                if (_validationHighlight) setState(() {});
                                              },
                                              decoration: InputDecoration(
                                                labelText: 'رقم الفاتورة / الكشف *',
                                                hintText: 'إلزامي قبل الحفظ',
                                                border: const OutlineInputBorder(),
                                                enabledBorder: _validationHighlight && _invNoCtrl.text.trim().isEmpty
                                                    ? const OutlineInputBorder(borderSide: BorderSide(color: Colors.red, width: 1.8))
                                                    : null,
                                                isDense: true,
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            width: 155,
                                            child: TextField(
                                              controller: _docDateCtrl,
                                              readOnly: true,
                                              onTap: () async {
                                                final cur = DateTime.tryParse(_docDateCtrl.text.trim()) ?? DateTime.now();
                                                final picked = await showDatePicker(
                                                  context: context,
                                                  initialDate: cur,
                                                  firstDate: DateTime(2015),
                                                  lastDate: DateTime(2035),
                                                );
                                                if (picked != null) {
                                                  setState(() => _docDateCtrl.text = DateFormat('yyyy-MM-dd').format(picked));
                                                }
                                              },
                                              decoration: const InputDecoration(
                                                labelText: 'التاريخ (اختر)',
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                                suffixIcon: Icon(Icons.calendar_month_rounded, size: 18, color: Colors.teal),
                                              ),
                                            ),
                                          ),
                                          if (_targetRoute == 'supplier_debt' || _targetRoute == 'customer_debt')
                                            SizedBox(
                                              width: 120,
                                              child: TextField(
                                                controller: _manualAmountCtrl,
                                                keyboardType: TextInputType.number,
                                                decoration: const InputDecoration(labelText: 'المبلغ/الرصيد', border: OutlineInputBorder(), isDense: true),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          const Text('وجهة الحفظ والموافقة:', style: TextStyle(fontWeight: FontWeight.bold)),
                                          ChoiceChip(
                                            label: const Text('حفظ في الفواتير والمخزون'),
                                            selected: _targetRoute == 'purchase_invoice',
                                            onSelected: (_) => setState(() => _targetRoute = 'purchase_invoice'),
                                          ),
                                          ChoiceChip(
                                            label: const Text('دين / كشف حساب مورد'),
                                            selected: _targetRoute == 'supplier_debt',
                                            onSelected: (_) => setState(() => _targetRoute = 'supplier_debt'),
                                          ),
                                          ChoiceChip(
                                            label: const Text('دين لعميل'),
                                            selected: _targetRoute == 'customer_debt',
                                            onSelected: (_) => setState(() => _targetRoute = 'customer_debt'),
                                          ),
                                          ChoiceChip(
                                            label: const Text('إرسال للجرد'),
                                            selected: _targetRoute == 'stocktake',
                                            onSelected: (_) => setState(() => _targetRoute = 'stocktake'),
                                          ),
                                          if (_targetRoute == 'purchase_invoice')
                                            FilterChip(
                                              avatar: Icon(
                                                _payPurchaseCash ? Icons.payments_outlined : Icons.account_balance_wallet_outlined,
                                                size: 16,
                                                color: _payPurchaseCash ? Colors.green.shade800 : const Color(0xFF6D28D9),
                                              ),
                                              label: Text(_payPurchaseCash ? 'الدفع: نقداً من الصندوق' : 'الدفع: آجل على حساب المورد'),
                                              selected: _payPurchaseCash,
                                              onSelected: (v) => setState(() => _payPurchaseCash = v),
                                            ),
                                          if (_targetRoute == 'supplier_debt' && _statementRows.isNotEmpty)
                                            FilterChip(
                                              label: Text(_importStatementDetailed ? 'استيراد كل حركات الكشف (${_statementRows.length})' : 'حفظ الرصيد النهائي فقط'),
                                              selected: _importStatementDetailed,
                                              onSelected: (v) => setState(() => _importStatementDetailed = v),
                                            ),
                                          FilledButton.icon(
                                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                                            icon: _saving
                                                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                                : const Icon(Icons.verified_rounded),
                                            label: const Text('موافقة وحفظ مع الصورة الأصلية'),
                                            onPressed: _saving ? null : _executeRouting,
                                          ),
                                        ],
                                      ),
                                        if (_result != null && (_statementRows.isNotEmpty || _result!.finalBalanceInWords.isNotEmpty)) ...[
                                          const SizedBox(height: 8),
                                          Container(
                                            padding: const EdgeInsets.all(8),
                                            decoration: BoxDecoration(
                                              color: _isLiveBalanced ? Colors.green.shade50 : Colors.orange.shade50,
                                              borderRadius: BorderRadius.circular(8),
                                              border: Border.all(color: _isLiveBalanced ? Colors.green.shade200 : Colors.orange.shade300),
                                            ),
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                if (_statementRows.isNotEmpty)
                                                  Text(
                                                    'فحص توازن الكشف (مباشر): إجمالي المدين (${_fmt.format(_liveTotalDebit)}) - إجمالي الدائن (${_fmt.format(_liveTotalCredit)}) = ${_fmt.format(_liveNetBalance)} | الرصيد بالكشف: ${_fmt.format(_result!.reportedFinalBalance)} ${_isLiveBalanced ? '✓ متوازن' : '⚠️ يمكنك التعديل أو إضافة سطر ناقص أدناه'}',
                                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                                  ),
                                                if (_result!.finalBalanceInWords.isNotEmpty) ...[
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    '📝 تفقيد المبلغ بالحروف من الورقة: «${_result!.finalBalanceInWords}»',
                                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ],
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.fromLTRB(12, 0, 0, 12),
                                    child: ((_targetRoute == 'supplier_debt' || _targetRoute == 'customer_debt') && _statementRows.isNotEmpty)
                                        ? _buildStatementTable()
                                        : _buildPurchaseItemsTable(),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // لوحة الدردشة التفاعلية المدمجة بجانب الفاتورة (AI Invoice Co-Pilot)
                          if (_showCoPilot && _targetRoute == 'purchase_invoice')
                            AiInvoiceCoPilotPanel(
                              items: _purchaseItems,
                              reportedInvoiceTotal: _result?.reportedFinalBalance ?? 0.0,
                              currencyCode: _currency,
                              invoiceImages: _pickedFiles,
                              onItemsUpdated: (updated) => setState(() => _purchaseItems = updated),
                              onClose: () => setState(() => _showCoPilot = false),
                            ),
                        ],
                      ),

            // التبويب 2: الأرشفة الإلكترونية مع البحث والفتح المباشر للفاتورة والصورة
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _archiveSearchCtrl,
                          onChanged: (_) => _loadInitial(),
                          decoration: InputDecoration(
                            labelText: 'ابحث في الأرشيف باسم المورد أو العميل أو رقم الفاتورة أو التاريخ (YYYY-MM-DD)...',
                            prefixIcon: const Icon(Icons.search),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            filled: true,
                            fillColor: Colors.white,
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: 'تحديث الأرشيف',
                        icon: const Icon(Icons.refresh),
                        onPressed: _loadInitial,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _archive.isEmpty
                      ? const Center(child: Text('لا توجد مستندات مؤرشفة مطابقة للبحث.'))
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          itemCount: _archive.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final doc = _archive[idx];
                            final file = File(doc.filePath);
                            return Card(
                              child: ListTile(
                                leading: file.existsSync()
                                    ? ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.file(file, width: 52, height: 52, fit: BoxFit.cover),
                                      )
                                    : const Icon(Icons.image_not_supported_outlined),
                                title: Text(
                                  '${doc.partyName ?? 'مستند'} ${doc.referenceNumber != null && doc.referenceNumber!.isNotEmpty ? '• #${doc.referenceNumber}' : ''}',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                subtitle: Text(
                                  'النوع: ${doc.docType} • التاريخ: ${DateFormat('yyyy-MM-dd HH:mm').format(doc.createdAt)}\n${doc.aiSummary ?? ''}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Wrap(
                                  spacing: 6,
                                  children: [
                                    FilledButton.tonalIcon(
                                      icon: const Icon(Icons.zoom_in_rounded, size: 17),
                                      label: const Text('عرض / طباعة'),
                                      onPressed: () => OriginalDocumentViewerDialog.show(
                                        context,
                                        imagePath: doc.filePath,
                                        title: '${doc.partyName ?? 'مستند'} #${doc.referenceNumber ?? ''}',
                                        subtitle: DateFormat('yyyy-MM-dd HH:mm').format(doc.createdAt),
                                      ),
                                    ),
                                    if (doc.linkedTable != null)
                                      OutlinedButton.icon(
                                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                                        label: const Text('فتح السجل'),
                                        onPressed: () {
                                          if (doc.linkedTable == 'purchases') {
                                            Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchasesScreen()));
                                          } else if (doc.linkedTable == 'legacy_balances') {
                                            Navigator.push(context, MaterialPageRoute(builder: (_) => const LegacyBalancesScreen()));
                                          } else if (doc.linkedTable == 'stocktake_sessions') {
                                            Navigator.push(context, MaterialPageRoute(builder: (_) => const StocktakeScreen()));
                                          }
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
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editOrAddStatementRowDialog({int? index}) async {
    final existing = index != null ? _statementRows[index] : null;
    DateTime pickedDate = DateTime.tryParse(existing?.docDate ?? '') ??
        DateTime.tryParse(_docDateCtrl.text.trim()) ??
        DateTime.now();
    final typeCtrl = TextEditingController(text: existing?.docType ?? 'فاتورة مبيعات آجل');
    final docNoCtrl = TextEditingController(text: existing?.docNumber ?? '');
    final refCtrl = TextEditingController(text: existing?.referenceNo ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final debitCtrl = TextEditingController(
      text: existing != null && existing.debit > 0 ? existing.debit.toStringAsFixed(0) : '0',
    );
    final creditCtrl = TextEditingController(
      text: existing != null && existing.credit > 0 ? existing.credit.toStringAsFixed(0) : '0',
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(index == null ? 'إضافة سطر ناقص في كشف الحساب' : 'تعديل سطر كشف الحساب #${index + 1}'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final d = await showDatePicker(
                                context: ctx,
                                initialDate: pickedDate,
                                firstDate: DateTime(2015),
                                lastDate: DateTime(2035),
                              );
                              if (d != null) setD(() => pickedDate = d);
                            },
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'التاريخ (اختر)',
                                border: OutlineInputBorder(),
                                isDense: true,
                                suffixIcon: Icon(Icons.calendar_month_rounded, size: 18, color: Colors.teal),
                              ),
                              child: Text(DateFormat('yyyy-MM-dd').format(pickedDate), style: const TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: typeCtrl,
                            decoration: const InputDecoration(labelText: 'نوع المستند', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: docNoCtrl,
                            decoration: const InputDecoration(labelText: 'رقم المستند / الفاتورة', border: OutlineInputBorder(), isDense: true),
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
                    TextField(
                      controller: descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'البيان / التفاصيل', border: OutlineInputBorder(), isDense: true),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: debitCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'مدين / علينا للمورد',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: creditCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'دائن / مسدّد أو مرتجع',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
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
                label: Text(index == null ? 'إضافة السطر' : 'حفظ التعديل'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      ),
    );

    if (ok == true) {
      final newRow = AiExtractedStatementRow(
        docDate: DateFormat('yyyy-MM-dd').format(pickedDate),
        docType: typeCtrl.text.trim().isNotEmpty ? typeCtrl.text.trim() : 'حركة كشف',
        docNumber: docNoCtrl.text.trim(),
        description: descCtrl.text.trim(),
        referenceNo: refCtrl.text.trim(),
        debit: double.tryParse(debitCtrl.text.trim()) ?? 0.0,
        credit: double.tryParse(creditCtrl.text.trim()) ?? 0.0,
        currencyCode: existing?.currencyCode ?? _currency,
        isBalancedWarning: false,
      );
      setState(() {
        if (index == null) {
          _statementRows.add(newRow);
        } else {
          _statementRows[index] = newRow;
        }
        _manualAmountCtrl.text = _liveNetBalance.toStringAsFixed(0);
      });
    }

    typeCtrl.dispose();
    docNoCtrl.dispose();
    refCtrl.dispose();
    descCtrl.dispose();
    debitCtrl.dispose();
    creditCtrl.dispose();
  }

  Future<void> _editOrAddPurchaseItemDialog({int? index}) async {
    final existing = index != null ? _purchaseItems[index] : null;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final qtyCtrl = TextEditingController(text: '${existing?.qty ?? 1}');
    final bonusCtrl = TextEditingController(text: '${existing?.bonusQty ?? 0}');
    final costCtrl = TextEditingController(text: existing != null ? existing.unitCost.toStringAsFixed(2) : '0');
    final discCtrl = TextEditingController(text: existing != null ? existing.discountPct.toStringAsFixed(1) : '0');
    final marginCtrl = TextEditingController(text: existing != null ? existing.profitMarginPct.toStringAsFixed(1) : '20');
    final stripsCtrl = TextEditingController(text: '${existing?.safeStripsPerPack ?? 1}');
    final pillsCtrl = TextEditingController(text: '${existing?.safePillsPerStrip ?? 1}');
    final batchCtrl = TextEditingController(text: existing?.batchNo ?? '');
    DateTime expiryDate = DateTime.tryParse(existing?.expiryDate ?? '') ?? DateTime.now().add(const Duration(days: 365));

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(index == null ? 'إضافة صنف ناقص للفاتورة' : 'تعديل الصنف #${index + 1}'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'اسم الدواء / الصنف *', border: OutlineInputBorder(), isDense: true),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: qtyCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'الكمية', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: bonusCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'البونص (المجاني)', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: costCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'سعر الشراء', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: discCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'الخصم %', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: marginCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'نسبة الربح %', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: batchCtrl,
                            decoration: const InputDecoration(labelText: 'رقم التشغيلة', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: stripsCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'شرائط في الباكت', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: pillsCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'حبات في الشريط', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    InkWell(
                      onTap: () async {
                        final d = await showDatePicker(
                          context: ctx,
                          initialDate: expiryDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2040),
                        );
                        if (d != null) setD(() => expiryDate = d);
                      },
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'تاريخ الصلاحية (اختر)',
                          border: OutlineInputBorder(),
                          isDense: true,
                          suffixIcon: Icon(Icons.calendar_month_rounded, color: Colors.teal),
                        ),
                        child: Text(DateFormat('yyyy-MM-dd').format(expiryDate), style: const TextStyle(fontWeight: FontWeight.bold)),
                      ),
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
                label: Text(index == null ? 'إضافة الصنف' : 'حفظ التعديل'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      ),
    );

    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      final qty = (int.tryParse(qtyCtrl.text.trim()) ?? 1).clamp(1, 999999);
      final bonus = (int.tryParse(bonusCtrl.text.trim()) ?? 0).clamp(0, 999999);
      final cost = double.tryParse(costCtrl.text.trim()) ?? 0.0;
      final disc = double.tryParse(discCtrl.text.trim()) ?? 0.0;
      final margin = double.tryParse(marginCtrl.text.trim()) ?? 20.0;
      final strips = (int.tryParse(stripsCtrl.text.trim()) ?? 1).clamp(1, 500);
      final pills = (int.tryParse(pillsCtrl.text.trim()) ?? 1).clamp(1, 500);
      final effCost = SmartPricingEngine.calculateEffectiveUnitCostWithBonus(
        unitCost: cost,
        paidQty: qty,
        bonusQty: bonus,
        discountPct: disc,
      );
      final item = AiExtractedPurchaseItem(
        name: nameCtrl.text.trim(),
        qty: qty,
        bonusQty: bonus,
        unitCost: cost,
        discountPct: disc,
        profitMarginPct: margin,
        sellingPrice: SmartPricingEngine.calculateSellingPrice(cost: effCost > 0 ? effCost : cost, marginPct: margin),
        stripsPerPack: strips,
        pillsPerStrip: pills,
        expiryDate: DateFormat('yyyy-MM-dd').format(expiryDate),
        batchNo: batchCtrl.text.trim(),
        section: existing?.section ?? 'أدوية',
      );
      setState(() {
        if (index == null) {
          _purchaseItems.add(item);
        } else {
          _purchaseItems[index] = item;
        }
      });
    }

    nameCtrl.dispose();
    qtyCtrl.dispose();
    bonusCtrl.dispose();
    costCtrl.dispose();
    discCtrl.dispose();
    marginCtrl.dispose();
    stripsCtrl.dispose();
    pillsCtrl.dispose();
    batchCtrl.dispose();
  }

  Widget _buildPurchaseItemsTable() {
    final totalPurchaseCost = _purchaseItems.fold<double>(0.0, (s, i) => s + i.lineTotal);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // شريط أزرار التسعير الفورية بالنسبة (+20% | +25% | +30% | نسبة مخصصة % | تقريب 50)
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFF0FDF4),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFBBF7D0)),
          ),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Icon(Icons.price_change_outlined, size: 18, color: Color(0xFF15803D)),
              const Text('تسعير فوري للكل:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF166534))),
              ActionChip(
                backgroundColor: Colors.white,
                side: const BorderSide(color: Color(0xFF86EFAC)),
                label: const Text('+20%', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                onPressed: () => _applyMarginToAll(20),
              ),
              ActionChip(
                backgroundColor: Colors.white,
                side: const BorderSide(color: Color(0xFF86EFAC)),
                label: const Text('+25%', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                onPressed: () => _applyMarginToAll(25),
              ),
              ActionChip(
                backgroundColor: Colors.white,
                side: const BorderSide(color: Color(0xFF86EFAC)),
                label: const Text('+30%', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                onPressed: () => _applyMarginToAll(30),
              ),
              ActionChip(
                backgroundColor: const Color(0xFFDCFCE7),
                side: const BorderSide(color: Color(0xFF4ADE80)),
                label: const Text('نسبة مخصصة %', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF166534))),
                onPressed: _showCustomMarginDialog,
              ),
              ActionChip(
                backgroundColor: Colors.white,
                side: const BorderSide(color: Color(0xFF93C5FD)),
                label: const Text('تقريب لأقرب 50 ر.ي', style: TextStyle(fontSize: 11.5, color: Color(0xFF1D4ED8))),
                onPressed: () => _roundAllPrices(50),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Text(
                'الأصناف المستخرجة (${_purchaseItems.length}) • الإجمالي: ${_fmt.format(totalPurchaseCost)} $_currency',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.add_circle_outline, size: 17),
                label: const Text('+ إضافة صنف ناقص'),
                onPressed: () => _editOrAddPurchaseItemDialog(),
              ),
            ],
          ),
        ),
        if (_purchaseItems.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('لا توجد أصناف تفصيلية مستخرجة. يمكنك إضافة صنف يدوياً أو حفظ المستند كدين مورد/عميل أعلاه.'),
          )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowColor: WidgetStateProperty.all(const Color(0xFFE2E8F0)),
              columnSpacing: 16,
              columns: const [
                DataColumn(label: Text('#')),
                DataColumn(label: Text('الصنف')),
                DataColumn(label: Text('الكمية + بونص')),
                DataColumn(label: Text('التعبئة')),
                DataColumn(label: Text('التكلفة')),
                DataColumn(label: Text('ربح %')),
                DataColumn(label: Text('بيع: باكت / شريط / حبة')),
                DataColumn(label: Text('الصلاحية / التشغيلة')),
                DataColumn(label: Text('تعديل / حذف')),
              ],
              rows: List.generate(_purchaseItems.length, (i) {
                final item = _purchaseItems[i];
                final packLabel = '${item.safeStripsPerPack}×${item.safePillsPerStrip}';
                return DataRow(cells: [
                  DataCell(Text('${i + 1}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.blueGrey))),
                  DataCell(SizedBox(width: 155, child: Text(item.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)))),
                  DataCell(Text(item.bonusQty > 0 ? '${item.qty} + ${item.bonusQty} بونص' : '${item.qty}')),
                  DataCell(Text(packLabel, style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)))),
                  DataCell(Text(_fmt.format(item.unitCost))),
                  DataCell(Text('${item.profitMarginPct.toStringAsFixed(0)}%', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0284C7)))),
                  DataCell(
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('باكت: ${_fmt.format(item.packSellingPrice)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF15803D))),
                        if (item.safeStripsPerPack > 1 || item.safePillsPerStrip > 1)
                          Text(
                            'شريط: ${_fmt.format(item.stripSellingPrice)} | حبة: ${_fmt.format(item.pillSellingPrice)}',
                            style: const TextStyle(fontSize: 10, color: Color(0xFF475569)),
                          ),
                      ],
                    ),
                  ),
                  DataCell(Text('${item.expiryDate.isNotEmpty ? item.expiryDate : '-'}${item.batchNo.isNotEmpty ? ' (${item.batchNo})' : ''}', style: const TextStyle(fontSize: 11.5))),
                  DataCell(Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'تعديل الصنف والتعبئة',
                        icon: const Icon(Icons.edit_outlined, color: Color(0xFF0284C7), size: 18),
                        onPressed: () => _editOrAddPurchaseItemDialog(index: i),
                      ),
                      IconButton(
                        tooltip: 'حذف الصنف',
                        icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                        onPressed: () => setState(() => _purchaseItems.removeAt(i)),
                      ),
                    ],
                  )),
                ]);
              }),
            ),
          ),
      ],
    );
  }

  Widget _buildStatementTable() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Text('سطور كشف الحساب المستخرجة (${_statementRows.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const Spacer(),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.add_circle_outline, size: 17),
                label: const Text('+ إضافة سطر ناقص'),
                onPressed: () => _editOrAddStatementRowDialog(),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowColor: WidgetStateProperty.all(const Color(0xFFE2E8F0)),
            columns: const [
              DataColumn(label: Text('التاريخ')),
              DataColumn(label: Text('نوع المستند')),
              DataColumn(label: Text('الرقم')),
              DataColumn(label: Text('البيان')),
              DataColumn(label: Text('المرجع')),
              DataColumn(label: Text('مدين')),
              DataColumn(label: Text('دائن')),
              DataColumn(label: Text('تعديل / حذف')),
            ],
            rows: List.generate(_statementRows.length, (i) {
              final r = _statementRows[i];
              return DataRow(
                color: r.isBalancedWarning ? WidgetStateProperty.all(Colors.orange.shade50) : null,
                cells: [
                  DataCell(Text(r.docDate)),
                  DataCell(Text(r.docType)),
                  DataCell(Text(r.docNumber)),
                  DataCell(SizedBox(width: 170, child: Text(r.description, overflow: TextOverflow.ellipsis))),
                  DataCell(Text(r.referenceNo)),
                  DataCell(Text(_fmt.format(r.debit), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red))),
                  DataCell(Text(_fmt.format(r.credit), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green))),
                  DataCell(Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'تعديل السطر',
                        icon: const Icon(Icons.edit_outlined, color: Color(0xFF0284C7), size: 18),
                        onPressed: () => _editOrAddStatementRowDialog(index: i),
                      ),
                      IconButton(
                        tooltip: 'حذف السطر',
                        icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                        onPressed: () => setState(() {
                          _statementRows.removeAt(i);
                          _manualAmountCtrl.text = _liveNetBalance.toStringAsFixed(0);
                        }),
                      ),
                    ],
                  )),
                ],
              );
            }),
          ),
        ),
      ],
    );
  }
}
