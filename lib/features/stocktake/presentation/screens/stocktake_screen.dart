// شاشة الجرد الافتتاحي والجرد السنوي المستقلة (Fast Stocktake + Auto-Focus + Auto-Save + Smart Pricing) - PharmaOS
// مستقلة تماماً عن شاشة التسوية المخزنية الموجودة في inventory_reconciliation_screen.dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/utils/smart_pricing_engine.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../medicines/domain/entities/medicines_entity.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../opening_balances/presentation/screens/capital_reconciliation_screen.dart';
import '../../data/stocktake_repository.dart';

class StocktakeScreen extends ConsumerStatefulWidget {
  const StocktakeScreen({super.key});

  @override
  ConsumerState<StocktakeScreen> createState() => _StocktakeScreenState();
}

class _StocktakeScreenState extends ConsumerState<StocktakeScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<StocktakeSessionEntity> _sessions = [];
  StocktakeSessionEntity? _activeSession;
  List<StocktakeItemEntity> _items = [];
  bool _loading = true;
  bool _approving = false;

  // الإدخال السريع Auto-Focus + الحفظ التلقائي Auto-Save
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  final _qtyPacksCtrl = TextEditingController(text: '1');
  final _qtyPacksFocus = FocusNode();
  final _qtyStripsCtrl = TextEditingController(text: '0');
  final _qtyPillsCtrl = TextEditingController(text: '0');
  final _packCostCtrl = TextEditingController();
  final _packCostFocus = FocusNode();
  final _marginCtrl = TextEditingController(text: '20');
  final _packSellCtrl = TextEditingController();
  final _batchCtrl = TextEditingController();
  DateTime _expiryDate = DateTime.now().add(const Duration(days: 365));
  String _section = 'أدوية';
  double _defaultMarginPct = 20.0;

  MedicineEntity? _selectedMed;
  List<MedicineEntity> _searchMatches = [];
  Timer? _searchDebounce;

  static const _sections = ['أدوية', 'تجميل وعناية', 'مستلزمات طبية', 'أطفال وحليب', 'فيتامينات ومكملات', 'أخرى'];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    SmartPricingEngine.getDefaultMarginPct().then((pct) {
      if (mounted) {
        setState(() {
          _defaultMarginPct = pct;
          _marginCtrl.text = pct.toStringAsFixed(pct % 1 == 0 ? 0 : 1);
        });
      }
    });
    _loadData();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _tabController.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _qtyPacksCtrl.dispose();
    _qtyPacksFocus.dispose();
    _qtyStripsCtrl.dispose();
    _qtyPillsCtrl.dispose();
    _packCostCtrl.dispose();
    _packCostFocus.dispose();
    _marginCtrl.dispose();
    _packSellCtrl.dispose();
    _batchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final repo = sl<StocktakeRepository>();
      final sessions = await repo.getSessions();
      StocktakeSessionEntity? active = _activeSession != null
          ? sessions.where((s) => s.id == _activeSession!.id).firstOrNull
          : sessions.where((s) => s.status == 'draft').firstOrNull;

      if (active == null && sessions.isEmpty) {
        final newId = await repo.createDraftSession(
          type: 'opening',
          notes: 'جلسة جرد افتتاحي تلقائية (محفوظة تلقائياً)',
          createdBy: ref.read(authNotifierProvider).user?.id,
        );
        final updatedSessions = await repo.getSessions();
        active = updatedSessions.where((s) => s.id == newId).firstOrNull;
        _sessions = updatedSessions;
      } else {
        _sessions = sessions;
      }

      final items = active != null ? await repo.getSessionItems(active.id) : <StocktakeItemEntity>[];
      if (!mounted) return;
      setState(() {
        _activeSession = active;
        _items = items;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createNewSessionDialog() async {
    String selectedType = 'annual';
    final notesCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('فتح جلسة جرد جديدة'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'opening', label: Text('جرد افتتاحي'), icon: Icon(Icons.flag_outlined)),
                      ButtonSegment(value: 'annual', label: Text('جرد سنوي / دوري'), icon: Icon(Icons.calendar_month)),
                    ],
                    selected: {selectedType},
                    onSelectionChanged: (s) => setD(() => selectedType = s.first),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(labelText: 'ملاحظات الجلسة (اختياري)', border: OutlineInputBorder()),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إنشاء الجلسة')),
            ],
          ),
        ),
      ),
    );
    final notes = notesCtrl.text.trim();
    notesCtrl.dispose();
    if (ok == true) {
      final id = await sl<StocktakeRepository>().createDraftSession(
        type: selectedType,
        notes: notes,
        createdBy: ref.read(authNotifierProvider).user?.id,
      );
      final sessions = await sl<StocktakeRepository>().getSessions();
      if (!mounted) return;
      setState(() {
        _sessions = sessions;
        _activeSession = sessions.where((s) => s.id == id).firstOrNull;
        _items = [];
      });
      _tabController.animateTo(0);
      _focusAndSelect(_searchFocus, _searchCtrl);
    }
  }

  void _focusAndSelect(FocusNode node, TextEditingController ctrl) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      node.requestFocus();
      ctrl.selection = TextSelection(baseOffset: 0, extentOffset: ctrl.text.length);
    });
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final q = raw.trim();
    if (q.length < 2) {
      setState(() => _searchMatches = []);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 140), () async {
      final meds = await sl<MedicinesRepository>().getAll(searchQuery: q);
      if (mounted && _searchCtrl.text.trim() == q) {
        setState(() => _searchMatches = meds.take(7).toList());
      }
    });
  }

  void _selectMed(MedicineEntity med) {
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
    final margin = double.tryParse(_marginCtrl.text) ?? _defaultMarginPct;
    final sell = packCost > 0
        ? SmartPricingEngine.calculateSellingPrice(cost: packCost, marginPct: margin)
        : (pr.packSell ?? pr.unitSell);

    setState(() {
      _selectedMed = med;
      _searchMatches = [];
      _searchCtrl.text = med.nameAr;
      _qtyPacksCtrl.text = '1';
      _qtyStripsCtrl.text = '0';
      _qtyPillsCtrl.text = '0';
      _packCostCtrl.text = packCost > 0 ? UnitConverter.formatPrice(packCost) : '';
      _packSellCtrl.text = sell > 0 ? UnitConverter.formatPrice(sell) : '';
      _batchCtrl.clear();
    });
    _focusAndSelect(_qtyPacksFocus, _qtyPacksCtrl);
  }

  void _recalcSellFromCostOrMargin() {
    final cost = double.tryParse(_packCostCtrl.text.trim()) ?? 0;
    final margin = double.tryParse(_marginCtrl.text.trim()) ?? _defaultMarginPct;
    if (cost > 0) {
      _packSellCtrl.text = UnitConverter.formatPrice(
        SmartPricingEngine.calculateSellingPrice(cost: cost, marginPct: margin),
      );
    }
    setState(() {});
  }

  void _recalcMarginFromSell() {
    final cost = double.tryParse(_packCostCtrl.text.trim()) ?? 0;
    final sell = double.tryParse(_packSellCtrl.text.trim()) ?? 0;
    if (cost > 0 && sell > 0) {
      final m = SmartPricingEngine.calculateMarginPct(cost: cost, sellingPrice: sell);
      _marginCtrl.text = m.toStringAsFixed(m % 1 == 0 ? 0 : 1);
    }
    setState(() {});
  }

  Future<void> _autoSaveItemAndNext() async {
    final med = _selectedMed;
    final session = _activeSession;
    if (med == null || session == null) return;
    if (session.status == 'approved') {
      _showMsg('هذه الجلسة معتمدة بالفعل. افتح جلسة جرد جديدة للتعديل.', isError: true);
      return;
    }

    final packs = (int.tryParse(_qtyPacksCtrl.text.trim()) ?? 0).clamp(0, 999999);
    final strips = (int.tryParse(_qtyStripsCtrl.text.trim()) ?? 0).clamp(0, 999999);
    final pills = (int.tryParse(_qtyPillsCtrl.text.trim()) ?? 0).clamp(0, 999999);

    final totalPills = UnitConverter.toTotalPills(
      packs: packs,
      strips: strips,
      pills: pills,
      qtyPerCarton: med.qtyPerCarton,
      qtyPerPack: med.qtyPerPack,
      qtyPerStrip: med.qtyPerStrip,
      medicineType: med.medicineType,
    );
    if (totalPills < 0) return;

    final pillsPerPack = UnitConverter.toTotalPills(
      packs: 1,
      qtyPerCarton: med.qtyPerCarton,
      qtyPerPack: med.qtyPerPack,
      qtyPerStrip: med.qtyPerStrip,
      medicineType: med.medicineType,
    ).clamp(1, 999999);

    final packCost = double.tryParse(_packCostCtrl.text.trim()) ?? 0.0;
    final packSell = double.tryParse(_packSellCtrl.text.trim()) ?? 0.0;
    final margin = double.tryParse(_marginCtrl.text.trim()) ?? _defaultMarginPct;

    await sl<StocktakeRepository>().upsertStocktakeItem(
      sessionId: session.id,
      medicineId: med.id,
      actualQtyPills: totalPills,
      unitCostPerPill: packCost / pillsPerPack,
      sellingPricePerPill: packSell / pillsPerPack,
      profitMarginPct: margin,
      expiryDate: DateFormat('yyyy-MM-dd').format(_expiryDate),
      batchNo: _batchCtrl.text.trim(),
      categorySection: _section,
    );

    await _loadData();
    if (!mounted) return;
    setState(() {
      _selectedMed = null;
      _searchMatches = [];
      _searchCtrl.clear();
      _qtyPacksCtrl.text = '1';
      _qtyStripsCtrl.text = '0';
      _qtyPillsCtrl.text = '0';
      _packCostCtrl.clear();
      _packSellCtrl.clear();
      _batchCtrl.clear();
    });
    _focusAndSelect(_searchFocus, _searchCtrl);
  }

  Future<void> _approveActiveSession() async {
    final session = _activeSession;
    if (session == null || session.status == 'approved' || _items.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('اعتماد جلسة الجرد وترحيلها'),
          content: Text(
            'سيتم اعتماد ${_items.length} صنف بإجمالي تكلفة ${_fmt.format(session.totalCostValue)} ر.ي، '
            'وتحديث الكميات الفعلية في المخزون وإرسال القيمة تلقائياً لشاشة مطابقة الجرد وضمار المحل.\n\nهل تريد المتابعة؟',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اعتماد الجرد الآن')),
          ],
        ),
      ),
    );
    if (confirm != true) return;

    setState(() => _approving = true);
    try {
      final totalVal = await sl<StocktakeRepository>().approveSession(
        session.id,
        userId: ref.read(authNotifierProvider).user?.id,
      );
      await _loadData();
      if (mounted) {
        setState(() => _approving = false);
        _showMsg('تم اعتماد الجرد وتحديث المخزون بنجاح (قيمة الجرد: ${_fmt.format(totalVal)} ر.ي) ✓');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _approving = false);
        _showMsg('تعذر اعتماد الجرد: $e', isError: true);
      }
    }
  }

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = _activeSession;
    final isDraft = session?.status == 'draft';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.f2): () => _focusAndSelect(_searchFocus, _searchCtrl),
          const SingleActivator(LogicalKeyboardKey.f9): () {
            if (isDraft && !_approving) _approveActiveSession();
          },
          const SingleActivator(LogicalKeyboardKey.escape): () {
            setState(() {
              _selectedMed = null;
              _searchMatches = [];
              _searchCtrl.clear();
            });
            _searchFocus.requestFocus();
          },
        },
        child: Scaffold(
          backgroundColor: const Color(0xFFF8FAFC),
          appBar: AppBar(
            title: const Text('الجرد الافتتاحي والسنوي السريع (Auto-Save)'),
            bottom: TabBar(
              controller: _tabController,
              tabs: const [
                Tab(icon: Icon(Icons.bolt_rounded), text: 'وضع الجرد السريع'),
                Tab(icon: Icon(Icons.history_rounded), text: 'سجل جلسات الجرد'),
              ],
            ),
            actions: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.account_balance_rounded, size: 18),
                label: const Text('مطابقة ضمار المحل'),
                onPressed: () {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const CapitalReconciliationScreen()));
                },
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('جلسة جرد جديدة'),
                onPressed: _createNewSessionDialog,
              ),
              const SizedBox(width: 12),
            ],
          ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : TabBarView(
                  controller: _tabController,
                  children: [
                    _buildFastStocktakeTab(session, isDraft),
                    _buildSessionsHistoryTab(),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildFastStocktakeTab(StocktakeSessionEntity? session, bool isDraft) {
    if (session == null) {
      return Center(
        child: FilledButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('بدء جلسة جرد جديدة'),
          onPressed: _createNewSessionDialog,
        ),
      );
    }

    final totalCost = _items.fold<double>(0.0, (s, e) => s + e.lineTotal);
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          // شريط ملخص الجلسة اللحظي
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: isDraft ? Colors.teal.shade200 : Colors.green.shade300),
            ),
            child: Row(
              children: [
                Chip(
                  avatar: Icon(isDraft ? Icons.edit_note : Icons.verified, size: 18, color: Colors.white),
                  backgroundColor: isDraft ? Colors.teal : Colors.green.shade700,
                  label: Text(
                    'جلسة #${session.id} • ${session.type == 'opening' ? 'جرد افتتاحي' : 'جرد سنوي'} • ${isDraft ? 'مسودة (حفظ تلقائي ✓)' : 'معتمدة ✓'}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(width: 14),
                Text('عدد الأصناف: ${_items.length}', style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(width: 18),
                Text(
                  'إجمالي قيمة الجرد بالتكلفة: ${_fmt.format(totalCost)} ر.ي',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: Colors.teal.shade900),
                ),
                const Spacer(),
                if (isDraft)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                    icon: _approving
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.check_circle_outline),
                    label: const Text('اعتماد الجرد وترحيله (F9)'),
                    onPressed: _approving || _items.isEmpty ? null : _approveActiveSession,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // شريط الإدخال السريع Auto-Focus + Smart Pricing
          if (isDraft)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.teal.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.teal.shade200),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _searchCtrl,
                          focusNode: _searchFocus,
                          autofocus: true,
                          decoration: InputDecoration(
                            labelText: 'باركود أو اسم الدواء (F2)',
                            prefixIcon: const Icon(Icons.qr_code_scanner),
                            filled: true,
                            fillColor: Colors.white,
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onChanged: _onSearchChanged,
                          onSubmitted: (_) async {
                            if (_searchMatches.isNotEmpty) {
                              _selectMed(_searchMatches.first);
                            } else if (_searchCtrl.text.trim().isNotEmpty) {
                              final byBc = await sl<MedicinesRepository>().getByBarcode(_searchCtrl.text.trim());
                              if (byBc != null && mounted) _selectMed(byBc);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 78,
                        child: TextField(
                          controller: _qtyPacksCtrl,
                          focusNode: _qtyPacksFocus,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          decoration: InputDecoration(
                            labelText: 'باكت',
                            filled: true,
                            fillColor: Colors.white,
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onSubmitted: (_) => _focusAndSelect(_packCostFocus, _packCostCtrl),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 68,
                        child: TextField(
                          controller: _qtyStripsCtrl,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          decoration: InputDecoration(
                            labelText: 'شريط',
                            filled: true,
                            fillColor: Colors.white,
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onSubmitted: (_) => _focusAndSelect(_packCostFocus, _packCostCtrl),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 68,
                        child: TextField(
                          controller: _qtyPillsCtrl,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          decoration: InputDecoration(
                            labelText: 'حبة',
                            filled: true,
                            fillColor: Colors.white,
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onSubmitted: (_) => _focusAndSelect(_packCostFocus, _packCostCtrl),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 100,
                        child: TextField(
                          controller: _packCostCtrl,
                          focusNode: _packCostFocus,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: 'تكلفة باكت',
                            filled: true,
                            fillColor: Colors.white,
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onChanged: (_) => _recalcSellFromCostOrMargin(),
                          onSubmitted: (_) => _autoSaveItemAndNext(),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 72,
                        child: TextField(
                          controller: _marginCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          textAlign: TextAlign.center,
                          decoration: InputDecoration(
                            labelText: 'ربح %',
                            filled: true,
                            fillColor: Colors.white,
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onChanged: (_) => _recalcSellFromCostOrMargin(),
                          onSubmitted: (_) => _autoSaveItemAndNext(),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 96,
                        child: TextField(
                          controller: _packSellCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: 'بيع باكت',
                            filled: true,
                            fillColor: Colors.green.shade50,
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onChanged: (_) => _recalcMarginFromSell(),
                          onSubmitted: (_) => _autoSaveItemAndNext(),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 120,
                        child: DropdownButtonFormField<String>(
                          value: _section,
                          isDense: true,
                          decoration: InputDecoration(
                            labelText: 'القسم',
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                          ),
                          items: _sections.map((s) => DropdownMenuItem(value: s, child: Text(s, style: const TextStyle(fontSize: 12)))).toList(),
                          onChanged: (v) => setState(() => _section = v ?? 'أدوية'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
                        icon: const Icon(Icons.save_rounded, size: 18),
                        label: const Text('تم'),
                        onPressed: _autoSaveItemAndNext,
                      ),
                    ],
                  ),
                  if (_searchMatches.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      constraints: const BoxConstraints(maxHeight: 190),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.teal.shade200)),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _searchMatches.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final m = _searchMatches[i];
                          return ListTile(
                            dense: true,
                            onTap: () => _selectMed(m),
                            title: Text(m.nameAr, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                            subtitle: Text('${m.nameEn ?? ''} • شراء: ${(m.packPurchasePrice ?? m.purchasePrice).toStringAsFixed(0)} | بيع: ${(m.packSellingPrice ?? m.sellingPrice).toStringAsFixed(0)}', style: const TextStyle(fontSize: 11)),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),

          const SizedBox(height: 10),

          // جدول أصناف الجرد المحفوظة تلقائياً
          Expanded(
            child: Container(
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade200)),
              child: _items.isEmpty
                  ? const Center(child: Text('ابدأ بمسح الباركود أو البحث عن الصنف لإدراجه في الجرد السريع (الحفظ تلقائي).', style: TextStyle(color: Colors.grey)))
                  : ListView.separated(
                      itemCount: _items.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final itm = _items[i];
                        final actualFmt = UnitConverter.formatQuantity(
                          totalPills: itm.actualQty,
                          qtyPerPack: itm.qtyPerPack,
                          qtyPerStrip: itm.qtyPerStrip,
                          medicineType: itm.medicineType,
                        );
                        final sysFmt = UnitConverter.formatQuantity(
                          totalPills: itm.systemQty,
                          qtyPerPack: itm.qtyPerPack,
                          qtyPerStrip: itm.qtyPerStrip,
                          medicineType: itm.medicineType,
                        );
                        return ListTile(
                          dense: true,
                          title: Text('${itm.medicineName} (${itm.categorySection ?? 'أدوية'})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          subtitle: Text('الفعلي: $actualFmt • الدفتري: $sysFmt • الصلاحية: ${itm.expiryDate ?? '-'} • نسبة الربح: ${itm.profitMarginPct.toStringAsFixed(0)}%'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('${_fmt.format(itm.lineTotal)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal)),
                              if (isDraft)
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                                  onPressed: () async {
                                    await sl<StocktakeRepository>().deleteStocktakeItem(itm.id, session.id);
                                    await _loadData();
                                  },
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSessionsHistoryTab() {
    if (_sessions.isEmpty) {
      return const Center(child: Text('لا توجد جلسات جرد مسجلة بعد.'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _sessions.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final s = _sessions[i];
        return Card(
          child: ListTile(
            leading: Icon(
              s.status == 'approved' ? Icons.verified_rounded : Icons.edit_note_rounded,
              color: s.status == 'approved' ? Colors.green : Colors.orange,
            ),
            title: Text('جلسة جرد #${s.id} (${s.type == 'opening' ? 'جرد افتتاحي' : 'جرد سنوي'})'),
            subtitle: Text('الأصناف: ${s.itemsCount} • التاريخ: ${DateFormat('yyyy-MM-dd HH:mm').format(s.createdAt)} • ${s.notes ?? ''}'),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${_fmt.format(s.totalCostValue)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal)),
                Text(s.status == 'approved' ? 'معتمد ✓' : 'مسودة', style: TextStyle(fontSize: 11, color: s.status == 'approved' ? Colors.green : Colors.orange)),
              ],
            ),
            onTap: () async {
              final items = await sl<StocktakeRepository>().getSessionItems(s.id);
              if (!mounted) return;
              setState(() {
                _activeSession = s;
                _items = items;
              });
              _tabController.animateTo(0);
            },
          ),
        );
      },
    );
  }
}
