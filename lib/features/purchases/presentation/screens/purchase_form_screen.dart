
// شاشة إنشاء فاتورة شراء جديدة - قائمة أسطر ديناميكية (كل سطر = دواء + كمية +
// تكلفة + رقم دفعة اختياري + تاريخ صلاحية اختياري). كل سطر يُنشئ Batch جديدة عند الحفظ.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/purchases_provider.dart';
import '../controllers/purchases_controller.dart';
import '../../domain/entities/purchases_entity.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/widgets/live_medicine_search_field.dart';
import '../../../../core/widgets/searchable_entity_picker.dart';
import '../../../suppliers/presentation/providers/suppliers_provider.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../medicines/presentation/screens/medicine_form_screen.dart';
import '../../../../core/widgets/multi_unit_quantity_widget.dart';
import '../../../../core/services/onyx_treasury_guard.dart';
import '../../../../core/utils/smart_pricing_engine.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../medicines/domain/entities/medicines_entity.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../ai_scanner/presentation/screens/ai_document_review_screen.dart';

import '../../../../core/widgets/section_help_button.dart';
class _DraftLine {
  int? medicineId;
  String medicineName = '';
  int totalPills = 0;
  int qtyCarton = 0;
  int qtyPack = 0;
  int qtyStrip = 0;
  int qtyPill = 0;
  
  int? qtyPerCarton;
  int? qtyPerPack;
  int? qtyPerStrip;
  int medicineType = 1;
  
  final costController = TextEditingController();
  final sellingPriceController = TextEditingController();
  final batchNumberController = TextEditingController();
  DateTime? expiryDate;
}

class PurchaseFormScreen extends ConsumerStatefulWidget {
  final int? initialSupplierId;
  const PurchaseFormScreen({super.key, this.initialSupplierId});

  @override
  ConsumerState<PurchaseFormScreen> createState() => _PurchaseFormScreenState();
}

class _PurchaseFormScreenState extends ConsumerState<PurchaseFormScreen> {
  int? _supplierId;
  final _supplierInvoiceController = TextEditingController();
  final _paidAmountController = TextEditingController(text: '0');
  final List<_DraftLine> _lines = [_DraftLine()];
  bool _isSaving = false;
  String? _supplierError;
  String? _invoiceImagePath;

  // الإدخال السريع والتسعير التلقائي بنسبة الربح (Rapid Auto-Focus + Smart Pricing)
  final _rapidSearchCtrl = TextEditingController();
  final _rapidSearchFocus = FocusNode();
  final _rapidPacksCtrl = TextEditingController(text: '1');
  final _rapidPacksFocus = FocusNode();
  final _rapidBonusCtrl = TextEditingController(text: '0');
  final _rapidBonusFocus = FocusNode();
  final _rapidPackCostCtrl = TextEditingController();
  final _rapidPackCostFocus = FocusNode();
  final _rapidMarginCtrl = TextEditingController(text: '20');
  final _rapidMarginFocus = FocusNode();
  final _rapidPackSellCtrl = TextEditingController();
  final _rapidPackSellFocus = FocusNode();
  MedicineEntity? _rapidMed;
  List<MedicineEntity> _rapidMatches = [];
  Timer? _rapidSearchDebounce;
  int _rapidSearchSeq = 0;
  bool _isRapidSearching = false;
  double _defaultMarginPct = 20.0;

  bool _handleGlobalHardwareKey(KeyEvent event) {
    if (!mounted || event is! KeyDownEvent) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    if (event.logicalKey == LogicalKeyboardKey.f2) {
      _rapidSearchFocus.requestFocus();
      _rapidSearchCtrl.selection = TextSelection(baseOffset: 0, extentOffset: _rapidSearchCtrl.text.length);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.f9) {
      if (!_isSaving) _save();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_rapidMatches.isNotEmpty || _rapidSearchCtrl.text.isNotEmpty) {
        setState(() {
          _rapidMatches = [];
          _rapidSearchCtrl.clear();
          _rapidMed = null;
        });
        _rapidSearchFocus.requestFocus();
        return true;
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _supplierId = widget.initialSupplierId;
    HardwareKeyboard.instance.addHandler(_handleGlobalHardwareKey);
    SmartPricingEngine.getDefaultMarginPct().then((pct) {
      if (mounted) {
        setState(() {
          _defaultMarginPct = pct;
          _rapidMarginCtrl.text = pct.toStringAsFixed(pct % 1 == 0 ? 0 : 1);
        });
      }
    });
  }

  @override
  void dispose() {
    _rapidSearchDebounce?.cancel();
    HardwareKeyboard.instance.removeHandler(_handleGlobalHardwareKey);
    _supplierInvoiceController.dispose();
    _paidAmountController.dispose();
    _rapidSearchCtrl.dispose();
    _rapidSearchFocus.dispose();
    _rapidPacksCtrl.dispose();
    _rapidPacksFocus.dispose();
    _rapidBonusCtrl.dispose();
    _rapidBonusFocus.dispose();
    _rapidPackCostCtrl.dispose();
    _rapidPackCostFocus.dispose();
    _rapidMarginCtrl.dispose();
    _rapidMarginFocus.dispose();
    _rapidPackSellCtrl.dispose();
    _rapidPackSellFocus.dispose();
    super.dispose();
  }

  void _onRapidSearchChanged(String val) {
    _rapidSearchDebounce?.cancel();
    final q = val.trim();
    if (q.isEmpty) {
      setState(() {
        _rapidMatches = [];
        _isRapidSearching = false;
      });
      return;
    }
    final seq = ++_rapidSearchSeq;
    setState(() => _isRapidSearching = true);
    _rapidSearchDebounce = Timer(const Duration(milliseconds: 110), () async {
      try {
        final meds = await sl<MedicinesRepository>().getAll(
          searchQuery: q,
          limit: 15,
        );
        if (!mounted || seq != _rapidSearchSeq) return;
        setState(() {
          _rapidMatches = meds;
          _isRapidSearching = false;
        });
      } catch (_) {
        if (!mounted || seq != _rapidSearchSeq) return;
        setState(() => _isRapidSearching = false);
      }
    });
  }

  Future<void> _onRapidSearchSubmitted(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) return;
    final repo = sl<MedicinesRepository>();
    final byBarcode = await repo.getByBarcode(q);
    if (byBarcode != null && mounted) {
      _selectRapidMedicine(byBarcode);
      return;
    }
    if (_rapidMatches.isNotEmpty) {
      _selectRapidMedicine(_rapidMatches.first);
      return;
    }
    final meds = await repo.getAll(searchQuery: q, limit: 1);
    if (meds.isNotEmpty && mounted) {
      _selectRapidMedicine(meds.first);
    }
  }

  void _selectRapidMedicine(MedicineEntity med) {
    final pr = UnitConverter.resolvePricing(
      medicineType: med.medicineType,
      unit: med.unit,
      purchasePrice: med.purchasePrice,
      sellingPrice: med.sellingPrice,
      qtyPerCarton: med.qtyPerCarton,
      qtyPerPack: med.qtyPerPack,
      qtyPerStrip: med.qtyPerStrip,
      cartonPurchasePrice: med.cartonPurchasePrice,
      cartonSellingPrice: med.cartonSellingPrice,
      packPurchasePrice: med.packPurchasePrice,
      packSellingPrice: med.packSellingPrice,
      stripPurchasePrice: med.stripPurchasePrice,
      stripSellingPrice: med.stripSellingPrice,
    );
    final packCost = pr.packPurchase ?? pr.unitPurchase;
    final margin = double.tryParse(_rapidMarginCtrl.text) ?? _defaultMarginPct;
    final suggestedSell = packCost > 0
        ? SmartPricingEngine.calculateSellingPrice(cost: packCost, marginPct: margin)
        : (pr.packSell ?? pr.unitSell);

    setState(() {
      _rapidMed = med;
      _rapidMatches = [];
      _rapidSearchCtrl.text = med.nameAr;
      _rapidPacksCtrl.text = '1';
      _rapidBonusCtrl.text = '0';
      _rapidPackCostCtrl.text = packCost > 0 ? UnitConverter.formatPrice(packCost) : '';
      _rapidPackSellCtrl.text = suggestedSell > 0 ? UnitConverter.formatPrice(suggestedSell) : '';
    });
    _focusAndSelect(_rapidPacksFocus, _rapidPacksCtrl);
  }

  void _focusAndSelect(FocusNode node, TextEditingController ctrl) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      node.requestFocus();
      ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
    });
  }

  void _recalcRapidSellFromCostOrMargin() {
    final cost = double.tryParse(_rapidPackCostCtrl.text.trim()) ?? 0.0;
    final margin = double.tryParse(_rapidMarginCtrl.text.trim()) ?? _defaultMarginPct;
    if (cost > 0) {
      final sell = SmartPricingEngine.calculateSellingPrice(cost: cost, marginPct: margin);
      _rapidPackSellCtrl.text = UnitConverter.formatPrice(sell);
    }
    setState(() {});
  }

  void _recalcRapidMarginFromSell() {
    final cost = double.tryParse(_rapidPackCostCtrl.text.trim()) ?? 0.0;
    final sell = double.tryParse(_rapidPackSellCtrl.text.trim()) ?? 0.0;
    if (cost > 0 && sell > 0) {
      final margin = SmartPricingEngine.calculateMarginPct(cost: cost, sellingPrice: sell);
      _rapidMarginCtrl.text = margin.toStringAsFixed(margin % 1 == 0 ? 0 : 1);
    }
    setState(() {});
  }

  void _commitRapidPurchaseLine() {
    final med = _rapidMed;
    if (med == null) return;
    final paidPacks = (int.tryParse(_rapidPacksCtrl.text.trim()) ?? 0).clamp(0, 999999);
    final bonusPacks = (int.tryParse(_rapidBonusCtrl.text.trim()) ?? 0).clamp(0, 999999);
    final totalPacks = paidPacks + bonusPacks;
    if (totalPacks <= 0) {
      _focusAndSelect(_rapidPacksFocus, _rapidPacksCtrl);
      return;
    }

    final packCost = double.tryParse(_rapidPackCostCtrl.text.trim()) ?? 0.0;
    final packSell = double.tryParse(_rapidPackSellCtrl.text.trim()) ?? 0.0;
    final pillsPerPack = UnitConverter.toTotalPills(
      packs: 1,
      qtyPerCarton: med.qtyPerCarton,
      qtyPerPack: med.qtyPerPack,
      qtyPerStrip: med.qtyPerStrip,
      medicineType: med.medicineType,
    ).clamp(1, 999999);

    final line = _DraftLine()
      ..medicineId = med.id
      ..medicineName = med.nameAr
      ..qtyPack = totalPacks
      ..totalPills = totalPacks * pillsPerPack
      ..qtyPerCarton = med.qtyPerCarton
      ..qtyPerPack = med.qtyPerPack
      ..qtyPerStrip = med.qtyPerStrip
      ..medicineType = med.medicineType
      ..costController.text = (paidPacks * packCost).toStringAsFixed(2)
      ..sellingPriceController.text = (packSell / pillsPerPack).toStringAsFixed(2);

    setState(() {
      _lines.removeWhere((l) => l.medicineId == null);
      _lines.insert(0, line);
      _rapidMed = null;
      _rapidMatches = [];
      _rapidSearchCtrl.clear();
      _rapidPacksCtrl.text = '1';
      _rapidBonusCtrl.text = '0';
      _rapidPackCostCtrl.clear();
      _rapidPackSellCtrl.clear();
    });
    _focusAndSelect(_rapidSearchFocus, _rapidSearchCtrl);
  }

  void _resetRapidPurchaseStrip() {
    setState(() {
      _rapidMed = null;
      _rapidMatches = [];
      _rapidSearchCtrl.clear();
      _rapidPacksCtrl.text = '1';
      _rapidBonusCtrl.text = '0';
      _rapidPackCostCtrl.clear();
      _rapidPackSellCtrl.clear();
    });
    _rapidSearchFocus.requestFocus();
  }

  double get _totalAmount => _lines.fold(0.0, (sum, l) {
        final cost = double.tryParse(l.costController.text) ?? 0;
        return sum + cost;
      });

  void _addLine() => setState(() => _lines.add(_DraftLine()));

  void _removeLine(int index) => setState(() => _lines.removeAt(index));

  Future<void> _scanInvoiceWithAi() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AiDocumentReviewScreen(
          initialTabIndex: 0,
          autoStartPicker: true,
          initialSupplierId: _supplierId,
          forcePurchaseRoute: true,
        ),
      ),
    );
    if (mounted) {
      await ref.read(purchasesNotifierProvider.notifier).loadAll();
    }
  }

  Future<void> _save() async {
    final supplierError = PurchasesController.validateSupplier(_supplierId);
    setState(() => _supplierError = supplierError);
    if (supplierError != null) return;

    final items = <PurchaseLineInput>[];
    for (final line in _lines) {
      if (line.medicineId == null) continue;
      if (line.totalPills <= 0) continue;
      
      final totalLineCost = double.tryParse(line.costController.text) ?? 0;
      final unitCost = totalLineCost / line.totalPills;
      final sellingPrice = double.tryParse(line.sellingPriceController.text);
      
      items.add(PurchaseLineInput(
        medicineId: line.medicineId!,
        medicineName: line.medicineName,
        selectedQuantity: line.totalPills,
        quantity: line.totalPills,
        qtyCarton: line.qtyCarton,
        qtyPack: line.qtyPack,
        qtyStrip: line.qtyStrip,
        qtyPill: line.qtyPill,
        unitName: 'Pill',
        unitCost: unitCost,
        sellingPrice: sellingPrice,
        batchNumber:
            line.batchNumberController.text.isEmpty ? null : line.batchNumberController.text,
        expiryDate: line.expiryDate,
      ));
    }

    if (items.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('أضف سطرًا واحدًا على الأقل')));
      return;
    }

    var requestedPaid = double.tryParse(_paidAmountController.text.trim()) ?? 0.0;
    if (requestedPaid > _totalAmount && _totalAmount > 0) {
      requestedPaid = _totalAmount;
    }
    if (requestedPaid > 0) {
      final suppliersList = ref.read(suppliersNotifierProvider).items;
      final supName = suppliersList.where((s) => s.id == _supplierId).firstOrNull?.name ?? 'المورد';
      final currentUserId = ref.read(authNotifierProvider).user?.id;
      final resolution = await OnyxTreasuryGuard.guardCashOutflow(
        context,
        requestedCash: requestedPaid,
        operationTitle: 'فاتورة شراء جديدة من $supName (الإجمالي: ${_totalAmount.toStringAsFixed(0)} ر.ي)',
        partyName: supName,
        canDeferRemainderAsDebt: true,
        canConvertFullToCredit: true,
        userId: currentUserId,
      );
      if (!resolution.approved) return;
      requestedPaid = resolution.finalPaidAmount;
      _paidAmountController.text = requestedPaid.toStringAsFixed(0);
    }

    setState(() => _isSaving = true);
    final ok = await ref.read(purchasesNotifierProvider.notifier).createPurchase(
          supplierId: _supplierId!,
          supplierInvoiceRef: _supplierInvoiceController.text.isEmpty
              ? null
              : _supplierInvoiceController.text,
          items: items,
          paidAmount: requestedPaid,
          invoiceImagePath: _invoiceImagePath,
        );
    setState(() => _isSaving = false);

    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final suppliers = ref.watch(suppliersNotifierProvider).items;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.f2): () => _focusAndSelect(_rapidSearchFocus, _rapidSearchCtrl),
          const SingleActivator(LogicalKeyboardKey.f9): () {
            if (!_isSaving) _save();
          },
          const SingleActivator(LogicalKeyboardKey.escape): _resetRapidPurchaseStrip,
        },
        child: Scaffold(
        appBar: AppBar(
          title: const Text('فاتورة شراء جديدة'),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.purchaseForm),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.document_scanner_rounded, size: 18),
                label: const Text('رفع فاتورة الشراء بالذكاء الاصطناعي (AI)'),
                onPressed: _scanInvoiceWithAi,
              ),
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              // بطاقة واضحة وبارزة لرفع صورة فاتورة الشراء وتحليلها بالذكاء الاصطناعي (مطبوعة أو خط يد)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0F172A), Color(0xFF1E3A8A)],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF1E3A8A).withValues(alpha: 0.18),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.auto_awesome, color: Color(0xFF38BDF8), size: 26),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'من هنا رفع صورة فاتورة الشراء لتحليلها بالذكاء الاصطناعي (AI)',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14.5),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'يقرأ الفواتير المطبوعة وحتى خط اليد بدقة فائقة، يستخرج المورد والأصناف والبونص والصلاحية، ويتيح التعديل والتسعير بالنسبة (+20%/+25%/+30%) ودردشة AI Co-Pilot قبل الحفظ.',
                            style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0D9488),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.upload_file_rounded, size: 20),
                      label: const Text('رفع صورة الفاتورة الآن', style: TextStyle(fontWeight: FontWeight.bold)),
                      onPressed: _scanInvoiceWithAi,
                    ),
                  ],
                ),
              ),
              // حقل اختيار المورد بالبحث الفوري مع أولوية المتعامل معهم
              InkWell(
                onTap: () async {
                  final picked = await SearchableSupplierPicker.show(
                    context,
                    allSuppliers: suppliers,
                    currentSelectedId: _supplierId,
                    onAddNewSupplier: (name, phone) async {
                      await ref.read(suppliersNotifierProvider.notifier).add(name: name, contactInfo: phone);
                    },
                  );
                  if (picked != null) {
                    setState(() {
                      _supplierId = picked.id;
                      _supplierError = null;
                    });
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _supplierError != null ? Colors.red : Colors.grey.shade300,
                      width: _supplierError != null ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.person_search_outlined, color: Colors.teal),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('المورد / الوكيل *', style: TextStyle(fontSize: 11, color: Colors.grey)),
                            const SizedBox(height: 2),
                            Text(
                              _supplierId != null
                                  ? (suppliers.where((s) => s.id == _supplierId).firstOrNull?.name ?? 'مورد #$_supplierId')
                                  : 'اضغط للبحث واختيار المورد (المتعامل معهم أو الدليل العام)...',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: _supplierId != null ? FontWeight.bold : FontWeight.normal,
                                color: _supplierId != null ? Colors.black87 : Colors.blueGrey,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down, color: Colors.grey),
                    ],
                  ),
                ),
              ),
              if (_supplierError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4, right: 12),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(_supplierError!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                  ),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _supplierInvoiceController,
                decoration: const InputDecoration(labelText: 'رقم فاتورة المورد (اختياري)'),
              ),
              const SizedBox(height: 20),
              // شريط الإدخال السريع والتسعير التلقائي بنسبة الربح + البونص (F2 / Enter / F9)
              Container(
                padding: const EdgeInsets.all(14),
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: Colors.teal.shade50,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.teal.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.bolt_rounded, color: Colors.teal, size: 20),
                        const SizedBox(width: 6),
                        const Text(
                          'الإدخال السريع والتسعير التلقائي (F2 بحث • Enter إضافة سريعة • F9 حفظ)',
                          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal, fontSize: 13),
                        ),
                        const Spacer(),
                        TextButton.icon(
                          icon: const Icon(Icons.percent_rounded, size: 16),
                          label: Text('نسبة الربح الافتراضية: ${_defaultMarginPct.toStringAsFixed(0)}%'),
                          onPressed: () async {
                            final ctrl = TextEditingController(text: _defaultMarginPct.toStringAsFixed(0));
                            final saved = await showDialog<double>(
                              context: context,
                              builder: (dctx) => Directionality(
                                textDirection: TextDirection.rtl,
                                child: AlertDialog(
                                  title: const Text('تحديد نسبة الربح الافتراضية %'),
                                  content: TextField(
                                    controller: ctrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    autofocus: true,
                                    decoration: const InputDecoration(labelText: 'نسبة الربح المئوية %', suffixText: '%'),
                                  ),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(dctx), child: const Text('إلغاء')),
                                    FilledButton(
                                      onPressed: () => Navigator.pop(dctx, double.tryParse(ctrl.text.trim())),
                                      child: const Text('حفظ'),
                                    ),
                                  ],
                                ),
                              ),
                            );
                            ctrl.dispose();
                            if (saved != null && saved >= 0 && mounted) {
                              await SmartPricingEngine.setDefaultMarginPct(saved);
                              setState(() {
                                _defaultMarginPct = saved;
                                _rapidMarginCtrl.text = saved.toStringAsFixed(saved % 1 == 0 ? 0 : 1);
                              });
                              _recalcRapidSellFromCostOrMargin();
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: _rapidSearchCtrl,
                            focusNode: _rapidSearchFocus,
                            autofocus: true,
                            decoration: InputDecoration(
                              labelText: 'ابحث عن الصنف أو امسح الباركود (F2)',
                              hintText: 'اكتب أول حرف من اسم الدواء أو التركيبة أو امسح الباركود...',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: _isRapidSearching
                                  ? const Padding(
                                      padding: EdgeInsets.all(10),
                                      child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                                    )
                                  : (_rapidSearchCtrl.text.isNotEmpty
                                      ? IconButton(
                                          icon: const Icon(Icons.clear, size: 18),
                                          onPressed: _resetRapidPurchaseStrip,
                                        )
                                      : null),
                              filled: true,
                              fillColor: Colors.white,
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onChanged: _onRapidSearchChanged,
                            onSubmitted: _onRapidSearchSubmitted,
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 86,
                          child: TextField(
                            controller: _rapidPacksCtrl,
                            focusNode: _rapidPacksFocus,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            decoration: InputDecoration(
                              labelText: 'الكمية',
                              filled: true,
                              fillColor: Colors.white,
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onSubmitted: (_) => _focusAndSelect(_rapidBonusFocus, _rapidBonusCtrl),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 82,
                          child: TextField(
                            controller: _rapidBonusCtrl,
                            focusNode: _rapidBonusFocus,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            decoration: InputDecoration(
                              labelText: 'بونص',
                              filled: true,
                              fillColor: Colors.white,
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onSubmitted: (_) => _focusAndSelect(_rapidPackCostFocus, _rapidPackCostCtrl),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 110,
                          child: TextField(
                            controller: _rapidPackCostCtrl,
                            focusNode: _rapidPackCostFocus,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: 'شراء الباكت',
                              filled: true,
                              fillColor: Colors.white,
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onChanged: (_) => _recalcRapidSellFromCostOrMargin(),
                            onSubmitted: (_) => _focusAndSelect(_rapidMarginFocus, _rapidMarginCtrl),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 82,
                          child: TextField(
                            controller: _rapidMarginCtrl,
                            focusNode: _rapidMarginFocus,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            textAlign: TextAlign.center,
                            decoration: InputDecoration(
                              labelText: 'الربح %',
                              filled: true,
                              fillColor: Colors.white,
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onChanged: (_) => _recalcRapidSellFromCostOrMargin(),
                            onSubmitted: (_) => _commitRapidPurchaseLine(),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 112,
                          child: TextField(
                            controller: _rapidPackSellCtrl,
                            focusNode: _rapidPackSellFocus,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(
                              labelText: 'بيع الباكت',
                              filled: true,
                              fillColor: Colors.green.shade50,
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            onChanged: (_) => _recalcRapidMarginFromSell(),
                            onSubmitted: (_) => _commitRapidPurchaseLine(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.teal.shade700,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          ),
                          icon: const Icon(Icons.add_task_rounded, size: 18),
                          label: const Text('تم'),
                          onPressed: _commitRapidPurchaseLine,
                        ),
                      ],
                    ),
                    if (_rapidMed != null) ...[
                      const SizedBox(height: 6),
                      Builder(builder: (_) {
                        final paid = int.tryParse(_rapidPacksCtrl.text) ?? 1;
                        final bonus = int.tryParse(_rapidBonusCtrl.text) ?? 0;
                        final cost = double.tryParse(_rapidPackCostCtrl.text) ?? 0;
                        final sell = double.tryParse(_rapidPackSellCtrl.text) ?? 0;
                        final effCost = SmartPricingEngine.calculateEffectiveUnitCostWithBonus(
                          unitCost: cost,
                          paidQty: paid,
                          bonusQty: bonus,
                        );
                        final profitPerPack = (sell - effCost).clamp(0.0, double.infinity);
                        return Text(
                          'الصنف المختار: ${_rapidMed!.nameAr} • التكلفة الفعلية للباكت بعد البونص: ${effCost.toStringAsFixed(1)} ر.ي • صافي الربح/باكت: ${profitPerPack.toStringAsFixed(1)} ر.ي',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.teal.shade900),
                        );
                      }),
                    ],
                    if (_rapidMatches.isNotEmpty)
                      Container(
                        margin: const EdgeInsets.only(top: 6),
                        constraints: const BoxConstraints(maxHeight: 240),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.teal.shade300),
                        ),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: _rapidMatches.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, idx) {
                            final m = _rapidMatches[idx];
                            final packDesc = UnitConverter.describePacking(
                              medicineType: m.medicineType,
                              qtyPerCarton: m.qtyPerCarton,
                              qtyPerPack: m.qtyPerPack,
                              qtyPerStrip: m.qtyPerStrip,
                            );
                            return ListTile(
                              dense: true,
                              onTap: () => _selectRapidMedicine(m),
                              leading: CircleAvatar(
                                radius: 15,
                                backgroundColor: Colors.teal.shade50,
                                child: const Icon(Icons.medication_rounded, size: 16, color: Colors.teal),
                              ),
                              title: Text(m.nameAr, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              subtitle: Text(
                                [
                                  if (m.nameEn != null && m.nameEn!.trim().isNotEmpty) m.nameEn!.trim(),
                                  if (m.nameScientific != null && m.nameScientific!.trim().isNotEmpty) m.nameScientific!.trim(),
                                  packDesc,
                                  'شراء: ${UnitConverter.formatPrice(m.packPurchasePrice ?? m.purchasePrice)} | بيع: ${UnitConverter.formatPrice(m.packSellingPrice ?? m.sellingPrice)}',
                                ].join(' • '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              ),
                            );
                          },
                        ),
                      )
                    else if (_rapidSearchCtrl.text.trim().isNotEmpty && _rapidMed == null && !_isRapidSearching)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline, size: 16, color: Colors.orange),
                            const SizedBox(width: 6),
                            const Text('لا يوجد صنف مطابق في الدليل — يمكنك إضافته مباشرة:', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
                            TextButton.icon(
                              icon: const Icon(Icons.add_circle_outline, size: 16),
                              label: const Text('إضافة دواء جديد'),
                              onPressed: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(builder: (_) => const MedicineFormScreen()),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const Align(
                alignment: Alignment.centerRight,
                child: Text('أصناف الفاتورة', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
              const SizedBox(height: 8),
              ..._lines.asMap().entries.map((entry) {
                final index = entry.key;
                final line = entry.value;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: LiveMedicineSearchField(
                                key: ValueKey('purchase_line_med_${index}_${line.medicineId ?? 0}'),
                                initialText: line.medicineName,
                                labelText: 'ابحث عن الدواء (بالعربي أو الإنجليزي أو التركيبة أو الباركود)',
                                hintText: 'اكتب أول حرف ليظهر الدواء فوراً من كامل الدليل (33,558+ صنف)...',
                                onSelected: (med) {
                                  setState(() {
                                    line.medicineId = med.id;
                                    line.medicineName = med.nameAr;
                                    line.qtyPerCarton = med.qtyPerCarton;
                                    line.qtyPerPack = med.qtyPerPack;
                                    line.qtyPerStrip = med.qtyPerStrip;
                                    line.medicineType = med.medicineType;
                                    if (line.sellingPriceController.text.trim().isEmpty && med.sellingPrice > 0) {
                                      line.sellingPriceController.text = med.sellingPrice.toStringAsFixed(2);
                                    }
                                  });
                                },
                                onAddNewMedicine: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(builder: (_) => const MedicineFormScreen()),
                                  );
                                },
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, color: Colors.red),
                              onPressed: _lines.length > 1 ? () => _removeLine(index) : null,
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: line.medicineId == null
                                ? const Text('اختر الدواء أولاً لتحديد الكمية', style: TextStyle(color: Colors.grey))
                                : MultiUnitQuantityWidget(
                                    qtyPerCarton: line.qtyPerCarton,
                                    qtyPerPack: line.qtyPerPack,
                                    qtyPerStrip: line.qtyPerStrip,
                                    medicineType: line.medicineType,
                                    onChanged: (totalPills, cartons, packs, strips, pills) {
                                      setState(() {
                                        line.totalPills = totalPills;
                                        line.qtyCarton = cartons;
                                        line.qtyPack = packs;
                                        line.qtyStrip = strips;
                                        line.qtyPill = pills;
                                      });
                                    },
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: line.costController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(labelText: 'إجمالي تكلفة الشراء (لهذا الصنف)'),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: line.sellingPriceController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(labelText: 'سعر بيع الحبة (اختياري)'),
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: line.batchNumberController,
                                decoration:
                                    const InputDecoration(labelText: 'رقم الدفعة (اختياري)'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: () async {
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: DateTime.now(),
                                  firstDate: DateTime.now(),
                                  lastDate: DateTime(2100),
                                );
                                if (picked != null) setState(() => line.expiryDate = picked);
                              },
                              child: Text(
                                line.expiryDate == null
                                    ? 'تاريخ الصلاحية'
                                    : '${line.expiryDate!.year}-${line.expiryDate!.month}-${line.expiryDate!.day}',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
              TextButton.icon(
                onPressed: _addLine,
                icon: const Icon(Icons.add),
                label: const Text('إضافة صنف آخر'),
              ),
              const Divider(height: 32),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('إجمالي الفاتورة', style: TextStyle(fontWeight: FontWeight.bold)),
                  Text('${_totalAmount.toStringAsFixed(0)} ريال',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _paidAmountController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'المبلغ المدفوع الآن'),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _save,
                  child: _isSaving
                      ? const SizedBox(
                          width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('حفظ الفاتورة'),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

