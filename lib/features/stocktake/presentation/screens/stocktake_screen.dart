// شاشة الجرد الافتتاحي والجرد السنوي المستقلة (Fast Stocktake + MM/YYYY Multi-Expiry + Auto-Pack/Strip/Pill Pricing) - PharmaOS
// مستقلة تماماً عن شاشة التسوية المخزنية الموجودة في inventory_reconciliation_screen.dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/utils/smart_pricing_engine.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../medicines/domain/entities/medicines_entity.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../medicines/presentation/screens/medicine_form_screen.dart';
import '../../../opening_balances/presentation/screens/capital_reconciliation_screen.dart';
import '../../data/stocktake_repository.dart';

import '../../../../core/widgets/section_help_button.dart';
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
  DateTime _selectedExpiryDate = DateTime.now().add(const Duration(days: 365));
  final _batchCtrl = TextEditingController();

  // خانات الأسعار التلقائية للوحدات (باكت / شريط / حبة) + نسبة الربح %
  final _packCostCtrl = TextEditingController();
  final _packCostFocus = FocusNode();
  final _stripCostCtrl = TextEditingController();
  final _pillCostCtrl = TextEditingController();
  final _marginCtrl = TextEditingController(text: '20');
  final _packSellCtrl = TextEditingController();
  final _stripSellCtrl = TextEditingController();
  final _pillSellCtrl = TextEditingController();

  String _section = 'أدوية';
  double _defaultMarginPct = 20.0;

  MedicineEntity? _selectedMed;
  int _activeQtyPerPack = 1;
  int _activeQtyPerStrip = 1;
  List<MedicineEntity> _searchMatches = [];
  Timer? _searchDebounce;

  static const _sections = ['أدوية', 'تجميل وعناية', 'مستلزمات طبية', 'أطفال وحليب', 'فيتامينات ومكملات', 'أخرى'];

  int get _pillsPerPack {
    final med = _selectedMed;
    if (med == null) return 1;
    return UnitConverter.toTotalPills(
      packs: 1,
      qtyPerPack: _activeQtyPerPack,
      qtyPerStrip: _activeQtyPerStrip,
      medicineType: med.medicineType,
    ).clamp(1, 999999);
  }

  int get _stripsPerPack {
    final med = _selectedMed;
    if (med == null) return 1;
    if (med.medicineType == 1) return _activeQtyPerPack > 0 ? _activeQtyPerPack : 1;
    return 1;
  }

  int get _pillsPerStrip {
    final med = _selectedMed;
    if (med == null) return 1;
    if (med.medicineType == 1) return _activeQtyPerStrip > 0 ? _activeQtyPerStrip : 1;
    return 1;
  }

  bool _handleGlobalKey(KeyEvent event) {
    if (!mounted || event is! KeyDownEvent) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    if (event.logicalKey == LogicalKeyboardKey.f2) {
      _searchFocus.requestFocus();
      _searchCtrl.selection = TextSelection(baseOffset: 0, extentOffset: _searchCtrl.text.length);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.f9) {
      if (_activeSession != null && _activeSession!.status == 'draft' && !_approving && _items.isNotEmpty) {
        _approveCurrentSession();
      }
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_searchMatches.isNotEmpty || _selectedMed != null || _searchCtrl.text.isNotEmpty) {
        setState(() {
          _selectedMed = null;
          _searchMatches = [];
          _searchCtrl.clear();
        });
        _searchFocus.requestFocus();
        return true;
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    HardwareKeyboard.instance.addHandler(_handleGlobalKey);
    _selectedExpiryDate = DateTime.now().add(const Duration(days: 365));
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
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    _searchDebounce?.cancel();
    _tabController.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _qtyPacksCtrl.dispose();
    _qtyPacksFocus.dispose();
    _qtyStripsCtrl.dispose();
    _qtyPillsCtrl.dispose();
    _batchCtrl.dispose();
    _packCostCtrl.dispose();
    _packCostFocus.dispose();
    _stripCostCtrl.dispose();
    _pillCostCtrl.dispose();
    _marginCtrl.dispose();
    _packSellCtrl.dispose();
    _stripSellCtrl.dispose();
    _pillSellCtrl.dispose();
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
    } catch (_) {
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
                      ButtonSegment(value: 'annual', label: Text('جرد سنوي / دوري'), icon: Icon(Icons.calendar_month_outlined)),
                    ],
                    selected: {selectedType},
                    onSelectionChanged: (s) => setD(() => selectedType = s.first),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظات الجلسة (مثال: جرد نهاية العام 2026)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إنشاء وبدء الجرد')),
            ],
          ),
        ),
      ),
    );
    if (ok == true) {
      final repo = sl<StocktakeRepository>();
      final id = await repo.createDraftSession(
        type: selectedType,
        notes: notesCtrl.text.trim(),
        createdBy: ref.read(authNotifierProvider).user?.id,
      );
      final sessions = await repo.getSessions();
      if (!mounted) return;
      setState(() {
        _sessions = sessions;
        _activeSession = sessions.where((s) => s.id == id).firstOrNull;
        _items = [];
      });
      _tabController.animateTo(0);
      _searchFocus.requestFocus();
    }
    notesCtrl.dispose();
  }

  void _onSearchChanged(String q) {
    _searchDebounce?.cancel();
    final trimmed = q.trim();
    if (trimmed.isEmpty) {
      setState(() => _searchMatches = []);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 140), () async {
      final meds = await sl<MedicinesRepository>().getAll(searchQuery: trimmed);
      if (!mounted) return;
      setState(() => _searchMatches = meds.take(12).toList());
    });
  }

  Future<void> _onSearchSubmitted(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) return;
    final repo = sl<MedicinesRepository>();
    final byBarcode = await repo.getByBarcode(q);
    if (byBarcode != null) {
      _selectMedicineForStocktake(byBarcode);
      return;
    }
    if (_searchMatches.isNotEmpty) {
      _selectMedicineForStocktake(_searchMatches.first);
    }
  }

  void _syncCostsFromPackCost(double packCost) {
    final stripCost = _stripsPerPack > 0 ? (packCost / _stripsPerPack) : packCost;
    final pillCost = _pillsPerPack > 0 ? (packCost / _pillsPerPack) : packCost;
    _stripCostCtrl.text = stripCost > 0 ? stripCost.toStringAsFixed(2) : '';
    _pillCostCtrl.text = pillCost > 0 ? pillCost.toStringAsFixed(2) : '';
    final margin = double.tryParse(_marginCtrl.text.trim()) ?? _defaultMarginPct;
    final packSell = SmartPricingEngine.calculateSellingPrice(cost: packCost, marginPct: margin);
    _packSellCtrl.text = packSell > 0 ? packSell.toStringAsFixed(2) : '';
    _syncSellsFromPackSell(packSell, updateMargin: false);
  }

  void _syncSellsFromPackSell(double packSell, {bool updateMargin = true}) {
    final stripSell = _stripsPerPack > 0 ? (packSell / _stripsPerPack) : packSell;
    final pillSell = _pillsPerPack > 0 ? (packSell / _pillsPerPack) : packSell;
    _stripSellCtrl.text = stripSell > 0 ? stripSell.toStringAsFixed(2) : '';
    _pillSellCtrl.text = pillSell > 0 ? pillSell.toStringAsFixed(2) : '';
    if (updateMargin) {
      final packCost = double.tryParse(_packCostCtrl.text.trim()) ?? 0;
      if (packCost > 0 && packSell > 0) {
        final pct = SmartPricingEngine.calculateMarginPct(cost: packCost, sellingPrice: packSell);
        _marginCtrl.text = pct.toStringAsFixed(1);
      }
    }
  }

  void _selectMedicineForStocktake(MedicineEntity med) {
    final qPack = (med.qtyPerPack != null && med.qtyPerPack! > 0) ? med.qtyPerPack! : 1;
    final qStrip = (med.qtyPerStrip != null && med.qtyPerStrip! > 0) ? med.qtyPerStrip! : 1;
    final pillsPerPack = UnitConverter.toTotalPills(
      packs: 1,
      qtyPerPack: qPack,
      qtyPerStrip: qStrip,
      medicineType: med.medicineType,
    ).clamp(1, 999999);
    final packCost = (med.packPurchasePrice != null && med.packPurchasePrice! > 0)
        ? med.packPurchasePrice!
        : (med.purchasePrice > 0 ? med.purchasePrice * pillsPerPack : 0.0);

    setState(() {
      _selectedMed = med;
      _activeQtyPerPack = qPack;
      _activeQtyPerStrip = qStrip;
      _searchMatches = [];
      _searchCtrl.text = med.nameAr;
      _qtyPacksCtrl.text = '1';
      _qtyStripsCtrl.text = '0';
      _qtyPillsCtrl.text = '0';
      _batchCtrl.clear();
      _packCostCtrl.text = packCost > 0 ? packCost.toStringAsFixed(2) : '';
      _marginCtrl.text = _defaultMarginPct.toStringAsFixed(_defaultMarginPct % 1 == 0 ? 0 : 1);
    });

    if (packCost > 0) {
      _syncCostsFromPackCost(packCost);
    } else {
      final packSell = (med.packSellingPrice != null && med.packSellingPrice! > 0)
          ? med.packSellingPrice!
          : (med.sellingPrice * pillsPerPack);
      _packSellCtrl.text = packSell > 0 ? packSell.toStringAsFixed(2) : '';
      _syncSellsFromPackSell(packSell, updateMargin: false);
      _stripCostCtrl.clear();
      _pillCostCtrl.clear();
    }

    _qtyPacksFocus.requestFocus();
    _qtyPacksCtrl.selection = TextSelection(baseOffset: 0, extentOffset: _qtyPacksCtrl.text.length);
  }

  Future<void> _editPackagingInline() async {
    final med = _selectedMed;
    if (med == null) return;
    final packCtrl = TextEditingController(text: '$_activeQtyPerPack');
    final stripCtrl = TextEditingController(text: '$_activeQtyPerStrip');
    int selType = med.medicineType;
    String selUnit = med.unit;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text('تعديل الشكل والتعبئة — ${med.nameAr}'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('اختصار سريع للشكل الصيدلاني والتعبئة:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('فوارات / ظروف (علبة = 10 ظرف)'),
                        selected: selType == 8,
                        onSelected: (_) => setS(() {
                          selType = 8;
                          selUnit = 'ظرف';
                          if ((int.tryParse(packCtrl.text) ?? 1) <= 1) packCtrl.text = '10';
                          stripCtrl.text = '1';
                        }),
                      ),
                      ChoiceChip(
                        label: const Text('حبوب وأقراص'),
                        selected: selType == 1,
                        onSelected: (_) => setS(() {
                          selType = 1;
                          selUnit = 'حبة';
                        }),
                      ),
                      ChoiceChip(
                        label: const Text('شراب / علبة كاملة'),
                        selected: selType == 3,
                        onSelected: (_) => setS(() {
                          selType = 3;
                          selUnit = 'علبة';
                          packCtrl.text = '1';
                          stripCtrl.text = '1';
                        }),
                      ),
                    ],
                  ),
                  if (selType == 8) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: const [6, 10, 12, 20, 24]
                          .map((c) => ActionChip(
                                label: Text('$c ظرف'),
                                onPressed: () => setS(() => packCtrl.text = '$c'),
                              ))
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: packCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: selType == 1
                          ? 'عدد الشرائط في الباكت'
                          : (selType == 8 ? 'عدد الظروف في العلبة' : 'عدد الوحدات في الباكت'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (selType == 1) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: stripCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'عدد الحبات في الشريط الواحد',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ التعبئة وإعادة الحساب')),
            ],
          ),
        ),
      ),
    );

    if (ok == true) {
      final newPack = (int.tryParse(packCtrl.text.trim()) ?? 1).clamp(1, 1000);
      final newStrip = selType == 1 ? (int.tryParse(stripCtrl.text.trim()) ?? 1).clamp(1, 1000) : 1;
      await sl<StocktakeRepository>().updateMedicinePackaging(
        medicineId: med.id,
        qtyPerPack: newPack,
        qtyPerStrip: newStrip,
        medicineType: selType,
        unit: selUnit,
      );
      final reloaded = await sl<MedicinesRepository>().getById(med.id);
      if (!mounted) return;
      setState(() {
        if (reloaded != null) _selectedMed = reloaded;
        _activeQtyPerPack = newPack;
        _activeQtyPerStrip = newStrip;
      });
      final pc = double.tryParse(_packCostCtrl.text.trim()) ?? 0;
      if (pc > 0) {
        _syncCostsFromPackCost(pc);
      } else {
        final ps = double.tryParse(_packSellCtrl.text.trim()) ?? 0;
        if (ps > 0) _syncSellsFromPackSell(ps, updateMargin: false);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            selType == 8
                ? 'تم تحديث التعبئة إلى: فوارات/ظروف (علبة = $newPack ظرف) ✓'
                : 'تم تحديث التعبئة إلى: الباكت = $newPack | الشريط = $newStrip ✓',
          ),
          backgroundColor: Colors.teal,
        ),
      );
    }
    Future.delayed(const Duration(milliseconds: 300), () {
      packCtrl.dispose();
      stripCtrl.dispose();
    });
  }

  Future<void> _openFullMedicineEditFromStocktake() async {
    final med = _selectedMed;
    if (med == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MedicineFormScreen(existing: med)),
    );
    final updated = await sl<MedicinesRepository>().getById(med.id);
    if (updated != null && mounted) {
      setState(() {
        _selectedMed = updated;
        _activeQtyPerPack = updated.qtyPerPack ?? 1;
        _activeQtyPerStrip = updated.qtyPerStrip ?? 1;
        _searchCtrl.text = updated.nameAr;
      });
    }
  }

  Future<void> _pickExpiryDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedExpiryDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2040),
      helpText: 'اختر تاريخ انتهاء الصلاحية',
      confirmText: 'تأكيد التاريخ',
      cancelText: 'إلغاء',
    );
    if (picked != null && mounted) {
      setState(() => _selectedExpiryDate = picked);
    }
  }

  Future<void> _duplicateExistingRow(StocktakeItemEntity item) async {
    final med = await sl<MedicinesRepository>().getById(item.medicineId);
    if (med == null || !mounted) return;
    _selectMedicineForStocktake(med);
    if (item.categorySection != null && _sections.contains(item.categorySection)) {
      setState(() => _section = item.categorySection!);
    }
    await _pickExpiryDate();
    if (mounted) {
      _qtyPacksFocus.requestFocus();
      _qtyPacksCtrl.selection = TextSelection(baseOffset: 0, extentOffset: _qtyPacksCtrl.text.length);
    }
  }

  /// ربط أو قراءة باركود الشركة للصنف المحدد اختيارياً مباشرة من شاشة الجرد
  Future<void> _bindBarcodeDialog(MedicineEntity med) async {
    final codeCtrl = TextEditingController(text: med.barcode);
    final codeFocus = FocusNode();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          codeFocus.requestFocus();
          codeCtrl.selection = TextSelection(baseOffset: 0, extentOffset: codeCtrl.text.length);
        });
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Row(
              children: [
                const Icon(Icons.qr_code_scanner_rounded, color: Colors.teal),
                const SizedBox(width: 8),
                Expanded(child: Text('ربط باركود الصنف (اختياري) — ${med.nameAr}')),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'مرّر علبة الدواء أمام قارئ الباركود الآن أو اكتب باركود الشركة يدوياً واضغط Enter ليُعتمد فوراً في البيع والجرد:',
                    style: TextStyle(fontSize: 12.5, color: Colors.blueGrey),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: codeCtrl,
                    focusNode: codeFocus,
                    autofocus: true,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, fontFamily: 'monospace'),
                    decoration: const InputDecoration(
                      labelText: 'باركود الشركة / الصنف',
                      prefixIcon: Icon(Icons.qr_code_2_rounded, color: Colors.teal),
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => Navigator.pop(ctx, true),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.teal),
                icon: const Icon(Icons.check),
                label: const Text('حفظ الباركود'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        );
      },
    );

    if (saved == true && codeCtrl.text.trim().isNotEmpty) {
      final newBarcode = codeCtrl.text.trim();
      await sl<MedicinesRepository>().updateBarcode(med.id, newBarcode, forceOverride: true);
      final refreshed = await sl<MedicinesRepository>().getById(med.id);
      if (mounted) {
        if (refreshed != null && _selectedMed?.id == med.id) {
          setState(() => _selectedMed = refreshed);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم ربط الباركود ($newBarcode) بالدواء "${med.nameAr}" بنجاح ✓'), backgroundColor: Colors.teal),
        );
      }
    }
    codeCtrl.dispose();
    codeFocus.dispose();
  }

  /// تعديل سطر صنف تم جرده مسبقاً (الكمية، الصلاحية بالتقويم، التشغيلة، القسم، التكلفة والبيع)
  Future<void> _editExistingRowDialog(StocktakeItemEntity item) async {
    final session = _activeSession;
    if (session == null || session.status != 'draft') return;

    final pillsPerPack = UnitConverter.toTotalPills(
      packs: 1,
      qtyPerPack: item.qtyPerPack,
      qtyPerStrip: item.qtyPerStrip,
      medicineType: item.medicineType,
    ).clamp(1, 999999);
    final qStrip = (item.qtyPerStrip != null && item.qtyPerStrip! > 0) ? item.qtyPerStrip! : 1;

    final initPacks = item.actualQty ~/ pillsPerPack;
    final remAfterPacks = item.actualQty % pillsPerPack;
    final initStrips = item.medicineType == 1 ? (remAfterPacks ~/ qStrip) : 0;
    final initPills = item.medicineType == 1 ? (remAfterPacks % qStrip) : remAfterPacks;

    final packsCtrl = TextEditingController(text: '$initPacks');
    final stripsCtrl = TextEditingController(text: '$initStrips');
    final pillsCtrl = TextEditingController(text: '$initPills');
    final batchCtrl = TextEditingController(text: item.batchNo ?? '');
    final packCostCtrl = TextEditingController(text: (item.unitCost * pillsPerPack).toStringAsFixed(2));
    final marginCtrl = TextEditingController(text: item.profitMarginPct.toStringAsFixed(1));
    final packSellCtrl = TextEditingController(text: (item.sellingPrice * pillsPerPack).toStringAsFixed(2));
    DateTime expDate = DateTime.tryParse(item.expiryDate ?? '') ?? DateTime.now().add(const Duration(days: 365));
    String sec = _sections.contains(item.categorySection) ? item.categorySection! : 'أدوية';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text('تعديل الصنف المجرود — ${item.medicineName}'),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(child: TextField(controller: packsCtrl, keyboardType: TextInputType.number, textAlign: TextAlign.center, decoration: const InputDecoration(labelText: 'باكت', border: OutlineInputBorder(), isDense: true))),
                        const SizedBox(width: 8),
                        Expanded(child: TextField(controller: stripsCtrl, keyboardType: TextInputType.number, textAlign: TextAlign.center, decoration: const InputDecoration(labelText: 'شريط', border: OutlineInputBorder(), isDense: true))),
                        const SizedBox(width: 8),
                        Expanded(child: TextField(controller: pillsCtrl, keyboardType: TextInputType.number, textAlign: TextAlign.center, decoration: const InputDecoration(labelText: 'حبة', border: OutlineInputBorder(), isDense: true))),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: ctx,
                                initialDate: expDate,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2040),
                              );
                              if (picked != null) setD(() => expDate = picked);
                            },
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'تاريخ الصلاحية (اختر)',
                                border: OutlineInputBorder(),
                                isDense: true,
                                suffixIcon: Icon(Icons.calendar_month_rounded, color: Colors.teal),
                              ),
                              child: Text(DateFormat('yyyy-MM-dd').format(expDate), style: const TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(controller: batchCtrl, decoration: const InputDecoration(labelText: 'رقم التشغيلة', border: OutlineInputBorder(), isDense: true)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: sec,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'القسم', border: OutlineInputBorder(), isDense: true),
                      items: _sections.map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis))).toList(),
                      onChanged: (v) => setD(() => sec = v ?? 'أدوية'),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: packCostCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'تكلفة الباكت', border: OutlineInputBorder(), isDense: true),
                            onChanged: (v) {
                              final c = double.tryParse(v) ?? 0;
                              final m = double.tryParse(marginCtrl.text) ?? 20;
                              if (c > 0) {
                                packSellCtrl.text = SmartPricingEngine.calculateSellingPrice(cost: c, marginPct: m).toStringAsFixed(2);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 85,
                          child: TextField(
                            controller: marginCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'ربح %', border: OutlineInputBorder(), isDense: true),
                            onChanged: (v) {
                              final m = double.tryParse(v) ?? 0;
                              final c = double.tryParse(packCostCtrl.text) ?? 0;
                              if (c > 0) {
                                packSellCtrl.text = SmartPricingEngine.calculateSellingPrice(cost: c, marginPct: m).toStringAsFixed(2);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: packSellCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'بيع الباكت', border: OutlineInputBorder(), isDense: true),
                            onChanged: (v) {
                              final s = double.tryParse(v) ?? 0;
                              final c = double.tryParse(packCostCtrl.text) ?? 0;
                              if (c > 0 && s > 0) {
                                marginCtrl.text = SmartPricingEngine.calculateMarginPct(cost: c, sellingPrice: s).toStringAsFixed(1);
                              }
                            },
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
                icon: const Icon(Icons.save_rounded),
                label: const Text('حفظ التعديلات'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      ),
    );

    if (ok == true) {
      final newTotalPills = UnitConverter.toTotalPills(
        packs: int.tryParse(packsCtrl.text.trim()) ?? 0,
        strips: int.tryParse(stripsCtrl.text.trim()) ?? 0,
        pills: int.tryParse(pillsCtrl.text.trim()) ?? 0,
        qtyPerPack: item.qtyPerPack,
        qtyPerStrip: item.qtyPerStrip,
        medicineType: item.medicineType,
      );
      if (newTotalPills > 0) {
        final newPackCost = double.tryParse(packCostCtrl.text.trim()) ?? 0;
        final newPackSell = double.tryParse(packSellCtrl.text.trim()) ?? 0;
        final newMargin = double.tryParse(marginCtrl.text.trim()) ?? 20;
        await sl<StocktakeRepository>().updateStocktakeItemById(
          itemId: item.id,
          sessionId: session.id,
          medicineId: item.medicineId,
          actualQtyPills: newTotalPills,
          unitCostPerPill: newPackCost / pillsPerPack,
          sellingPricePerPill: newPackSell / pillsPerPack,
          profitMarginPct: newMargin,
          expiryDate: DateFormat('yyyy-MM-dd').format(expDate),
          batchNo: batchCtrl.text.trim(),
          categorySection: sec,
        );
        await _loadData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تم تحديث بيانات الصنف "${item.medicineName}" بنجاح ✓'), backgroundColor: Colors.teal),
          );
        }
      }
    }

    packsCtrl.dispose();
    stripsCtrl.dispose();
    pillsCtrl.dispose();
    batchCtrl.dispose();
    packCostCtrl.dispose();
    marginCtrl.dispose();
    packSellCtrl.dispose();
  }

  Future<void> _saveRapidItem({bool duplicateForAnotherExpiry = false}) async {
    final session = _activeSession;
    final med = _selectedMed;
    if (session == null || session.status != 'draft' || med == null) return;

    final packs = int.tryParse(_qtyPacksCtrl.text.trim()) ?? 0;
    final strips = int.tryParse(_qtyStripsCtrl.text.trim()) ?? 0;
    final pills = int.tryParse(_qtyPillsCtrl.text.trim()) ?? 0;

    final totalPills = UnitConverter.toTotalPills(
      packs: packs,
      strips: strips,
      pills: pills,
      qtyPerPack: _activeQtyPerPack,
      qtyPerStrip: _activeQtyPerStrip,
      medicineType: med.medicineType,
    );

    if (totalPills <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل كمية أكبر من صفر للجرد'), backgroundColor: Colors.orange),
      );
      return;
    }

    final pillCost = double.tryParse(_pillCostCtrl.text.trim()) ??
        ((double.tryParse(_packCostCtrl.text.trim()) ?? 0.0) / _pillsPerPack);
    final pillSell = double.tryParse(_pillSellCtrl.text.trim()) ??
        ((double.tryParse(_packSellCtrl.text.trim()) ?? 0.0) / _pillsPerPack);
    final margin = double.tryParse(_marginCtrl.text.trim()) ?? _defaultMarginPct;
    final expIso = DateFormat('yyyy-MM-dd').format(_selectedExpiryDate);

    await sl<StocktakeRepository>().upsertStocktakeItem(
      sessionId: session.id,
      medicineId: med.id,
      actualQtyPills: totalPills,
      unitCostPerPill: pillCost,
      sellingPricePerPill: pillSell,
      profitMarginPct: margin,
      expiryDate: expIso,
      batchNo: _batchCtrl.text.trim(),
      categorySection: _section,
    );

    final updatedItems = await sl<StocktakeRepository>().getSessionItems(session.id);
    final updatedSessions = await sl<StocktakeRepository>().getSessions();
    if (!mounted) return;

    if (duplicateForAnotherExpiry) {
      setState(() {
        _items = updatedItems;
        _sessions = updatedSessions;
        _activeSession = updatedSessions.where((s) => s.id == session.id).firstOrNull;
        _qtyPacksCtrl.text = '1';
        _qtyStripsCtrl.text = '0';
        _qtyPillsCtrl.text = '0';
        _batchCtrl.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم حفظ الدفعة ($expIso) ✓ اختر الآن تاريخ الصلاحية والكمية للدفعة الثانية لنفس الصنف'),
          backgroundColor: Colors.teal,
          duration: const Duration(seconds: 3),
        ),
      );
      await _pickExpiryDate();
      if (mounted) {
        _qtyPacksFocus.requestFocus();
        _qtyPacksCtrl.selection = TextSelection(baseOffset: 0, extentOffset: _qtyPacksCtrl.text.length);
      }
      return;
    }

    setState(() {
      _items = updatedItems;
      _sessions = updatedSessions;
      _activeSession = updatedSessions.where((s) => s.id == session.id).firstOrNull;
      _selectedMed = null;
      _searchCtrl.clear();
      _searchMatches = [];
      _qtyPacksCtrl.text = '1';
      _qtyStripsCtrl.text = '0';
      _qtyPillsCtrl.text = '0';
      _packCostCtrl.clear();
      _stripCostCtrl.clear();
      _pillCostCtrl.clear();
      _packSellCtrl.clear();
      _stripSellCtrl.clear();
      _pillSellCtrl.clear();
      _batchCtrl.clear();
    });
    _searchFocus.requestFocus();
  }

  Future<void> _approveCurrentSession() async {
    final session = _activeSession;
    if (session == null || session.status != 'draft' || _items.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('اعتماد جلسة الجرد وتحديث المخزون'),
          content: Text(
            'سيتم اعتماد الجرد (${session.type == 'opening' ? 'جرد افتتاحي' : 'جرد سنوي'}) '
            'لعدد ${_items.length} دفعة/سطر بإجمالي تكلفة ${_fmt.format(session.totalCostValue)} ر.ي.\n'
            'سيُرحَّل كل سطر كدفعة مستقلة بتاريخ صلاحيتها وأسعارها وتُرسل القيمة تلقائياً لشاشة «ضمار المحل». هل تريد المتابعة؟',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('تراجع')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('اعتماد وتحديث المخزون'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;

    setState(() => _approving = true);
    try {
      final approvedTotal = await sl<StocktakeRepository>().approveSession(
        session.id,
        userId: ref.read(authNotifierProvider).user?.id,
      );
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم اعتماد الجرد بنجاح! قيمة الجرد المعتمد: ${_fmt.format(approvedTotal)} ر.ي'),
          backgroundColor: const Color(0xFF059669),
          action: SnackBarAction(
            label: 'فتح مطابقة ضمار المحل',
            textColor: Colors.white,
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (_) => const CapitalReconciliationScreen()));
            },
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر الاعتماد: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _approving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _activeSession;
    final isDraft = session != null && session.status == 'draft';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('الجرد الافتتاحي والجرد السنوي السريع (Fast Stocktake)'),
          bottom: TabBar(
            controller: _tabController,
            tabs: const [
              Tab(icon: Icon(Icons.bolt_rounded), text: 'شاشة الجرد السريع (Auto-Save)'),
              Tab(icon: Icon(Icons.history_rounded), text: 'سجل جلسات الجرد السابقة'),
            ],
          ),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.stocktake),
            TextButton.icon(
              icon: const Icon(Icons.add_circle_outline),
              label: const Text('جلسة جرد جديدة'),
              onPressed: _createNewSessionDialog,
            ),
            const SizedBox(width: 6),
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
            : TabBarView(
                controller: _tabController,
                children: [
                  _buildFastStocktakeTab(session, isDraft),
                  _buildSessionsHistoryTab(),
                ],
              ),
      ),
    );
  }

  Widget _buildFastStocktakeTab(StocktakeSessionEntity? session, bool isDraft) {
    if (session == null) {
      return Center(
        child: FilledButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('بدء جلسة جرد افتتاحي/سنوي جديدة'),
          onPressed: _createNewSessionDialog,
        ),
      );
    }

    final totalCost = _items.fold<double>(0.0, (s, i) => s + i.lineTotal);
    final totalSellValue = _items.fold<double>(0.0, (s, i) => s + (i.actualQty * i.sellingPrice));

    return Column(
      children: [
        // شريط ملخص الجلسة
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: const Color(0xFF0F172A),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Chip(
                backgroundColor: isDraft ? Colors.amber.shade700 : const Color(0xFF059669),
                label: Text(
                  'جلسة #${session.id} • ${session.type == 'opening' ? 'جرد افتتاحي' : 'جرد سنوي'} • ${isDraft ? 'مسودة (حفظ تلقائي ✓)' : 'معتمد ✓'}',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),
              Text(
                'عدد الدفعات المجرودة: ${_items.length}',
                style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.bold),
              ),
              Text(
                'قيمة الجرد بالتكلفة: ${_fmt.format(totalCost)} ر.ي',
                style: const TextStyle(color: Color(0xFF34D399), fontWeight: FontWeight.bold, fontSize: 15),
              ),
              if (totalSellValue > 0)
                Text(
                  'قيمة البيع المتوقعة: ${_fmt.format(totalSellValue)} ر.ي',
                  style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13),
                ),
              if (isDraft)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.white12,
                    disabledForegroundColor: Colors.white54,
                  ),
                  icon: _approving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.verified_rounded, size: 18),
                  label: const Text('اعتماد الجرد وتحديث المخزون (F9)'),
                  onPressed: (_approving || _items.isEmpty) ? null : _approveCurrentSession,
                ),
            ],
          ),
        ),

        // شريط الإدخال السريع المتطور (MM/YYYY + تعديل التعبئة + أسعار الباكت/الشريط/الحبة التلقائية)
        if (isDraft)
          Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.teal.shade200, width: 1.4),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8)],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // السطر الأول: بحث الصنف + القسم + الكميات + تاريخ الصلاحية MM/YYYY + التشغيلة + زر تم
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 260,
                      child: TextField(
                        controller: _searchCtrl,
                        focusNode: _searchFocus,
                        autofocus: true,
                        onChanged: _onSearchChanged,
                        onSubmitted: _onSearchSubmitted,
                        decoration: InputDecoration(
                          labelText: 'ابحث بالاسم أو الباركود (F2)',
                          prefixIcon: const Icon(Icons.qr_code_scanner, size: 20, color: Colors.teal),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          isDense: true,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 165,
                      child: DropdownButtonFormField<String>(
                        value: _section,
                        isExpanded: true,
                        isDense: true,
                        decoration: InputDecoration(
                          labelText: 'القسم',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                        items: _sections
                            .map((s) => DropdownMenuItem(
                                  value: s,
                                  child: Text(s, style: const TextStyle(fontSize: 12.5), overflow: TextOverflow.ellipsis, maxLines: 1),
                                ))
                            .toList(),
                        onChanged: (v) => setState(() => _section = v ?? 'أدوية'),
                      ),
                    ),
                    SizedBox(
                      width: 74,
                      child: TextField(
                        controller: _qtyPacksCtrl,
                        focusNode: _qtyPacksFocus,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        decoration: InputDecoration(labelText: 'باكت', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)), isDense: true),
                        onSubmitted: (_) {
                          _packCostFocus.requestFocus();
                          _packCostCtrl.selection = TextSelection(baseOffset: 0, extentOffset: _packCostCtrl.text.length);
                        },
                      ),
                    ),
                    SizedBox(
                      width: 70,
                      child: TextField(
                        controller: _qtyStripsCtrl,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        decoration: InputDecoration(labelText: 'شريط', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)), isDense: true),
                      ),
                    ),
                    SizedBox(
                      width: 70,
                      child: TextField(
                        controller: _qtyPillsCtrl,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        decoration: InputDecoration(labelText: 'حبة', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)), isDense: true),
                      ),
                    ),
                    SizedBox(
                      width: 170,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: _pickExpiryDate,
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'تاريخ الصلاحية (اختر)',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            suffixIcon: const Icon(Icons.calendar_month_rounded, size: 19, color: Colors.teal),
                          ),
                          child: Text(
                            DateFormat('yyyy-MM-dd').format(_selectedExpiryDate),
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 130,
                      child: TextField(
                        controller: _batchCtrl,
                        decoration: InputDecoration(
                          labelText: 'رقم التشغيلة',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          isDense: true,
                        ),
                      ),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF059669),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                      ),
                      icon: const Icon(Icons.check, size: 18),
                      label: const Text('حفظ الصنف (Enter)'),
                      onPressed: _selectedMed == null ? null : () => _saveRapidItem(),
                    ),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.teal.shade50,
                        foregroundColor: Colors.teal.shade900,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                      ),
                      icon: const Icon(Icons.copy_all_rounded, size: 18),
                      label: const Text('حفظ وتكرار بتاريخ آخر'),
                      onPressed: _selectedMed == null ? null : () => _saveRapidItem(duplicateForAnotherExpiry: true),
                    ),
                  ],
                ),

                // شريط التعبئة الحالية + زر تعديل التعبئة + الحسبة التلقائية لأسعار الباكت/الشريط/الحبة
                if (_selectedMed != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.teal.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.teal.shade200),
                    ),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Icon(Icons.inventory_2_outlined, size: 18, color: Colors.teal),
                        Text(
                          _selectedMed!.medicineType == 1
                              ? 'التعبئة الحالية: الباكت = $_activeQtyPerPack شرائط | الشريط = $_activeQtyPerStrip حبات (الإجمالي $_pillsPerPack حبة/باكت)'
                              : 'التعبئة الحالية: الباكت = $_activeQtyPerPack وحدة',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Colors.teal.shade900),
                        ),
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.tune_rounded, size: 16),
                          label: const Text('تعديل الشكل والتعبئة (فوارات/حبوب)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.teal.shade800,
                          ),
                          onPressed: _editPackagingInline,
                        ),
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.edit_note_rounded, size: 16),
                          label: const Text('تعديل بيانات الدواء (الاسم/الشركة/المورد)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.blue.shade800,
                          ),
                          onPressed: _openFullMedicineEditFromStocktake,
                        ),
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                          label: Text(
                            _selectedMed!.barcode.isNotEmpty
                                ? 'باركود الصنف: ${_selectedMed!.barcode} (تغيير)'
                                : '+ ربط باركود الصنف (اختياري)',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.indigo.shade800,
                          ),
                          onPressed: () => _bindBarcodeDialog(_selectedMed!),
                        ),
                        const Text(
                          '💡 يمكنك إدخال نفس الصنف أكثر من مرة بتواريخ صلاحية مختلفة (كل تاريخ يُحفظ كدفعة مستقلة)',
                          style: TextStyle(fontSize: 11, color: Colors.blueGrey),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _priceField(
                        ctrl: _packCostCtrl,
                        focusNode: _packCostFocus,
                        label: 'تكلفة الباكت',
                        color: Colors.indigo.shade50,
                        onChanged: (v) {
                          final pc = double.tryParse(v.trim()) ?? 0;
                          if (pc > 0) _syncCostsFromPackCost(pc);
                        },
                        onSubmitted: (_) => _saveRapidItem(),
                      ),
                      if (_selectedMed!.medicineType == 1)
                        _priceField(
                          ctrl: _stripCostCtrl,
                          label: 'تكلفة الشريط',
                          color: Colors.indigo.shade50,
                          onChanged: (v) {
                            final sc = double.tryParse(v.trim()) ?? 0;
                            if (sc > 0) {
                              final pc = sc * _stripsPerPack;
                              _packCostCtrl.text = pc.toStringAsFixed(2);
                              _pillCostCtrl.text = (sc / _pillsPerStrip).toStringAsFixed(2);
                              final margin = double.tryParse(_marginCtrl.text.trim()) ?? _defaultMarginPct;
                              final ps = SmartPricingEngine.calculateSellingPrice(cost: pc, marginPct: margin);
                              _packSellCtrl.text = ps.toStringAsFixed(2);
                              _syncSellsFromPackSell(ps, updateMargin: false);
                            }
                          },
                        ),
                      _priceField(
                        ctrl: _pillCostCtrl,
                        label: 'تكلفة الحبة',
                        color: Colors.indigo.shade50,
                        onChanged: (v) {
                          final hc = double.tryParse(v.trim()) ?? 0;
                          if (hc > 0) {
                            final pc = hc * _pillsPerPack;
                            _packCostCtrl.text = pc.toStringAsFixed(2);
                            _stripCostCtrl.text = (hc * _pillsPerStrip).toStringAsFixed(2);
                            final margin = double.tryParse(_marginCtrl.text.trim()) ?? _defaultMarginPct;
                            final ps = SmartPricingEngine.calculateSellingPrice(cost: pc, marginPct: margin);
                            _packSellCtrl.text = ps.toStringAsFixed(2);
                            _syncSellsFromPackSell(ps, updateMargin: false);
                          }
                        },
                      ),
                      SizedBox(
                        width: 78,
                        child: TextField(
                          controller: _marginCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          textAlign: TextAlign.center,
                          decoration: InputDecoration(
                            labelText: 'ربح %',
                            filled: true,
                            fillColor: Colors.amber.shade50,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            isDense: true,
                          ),
                          onChanged: (v) {
                            final pct = double.tryParse(v.trim()) ?? 0;
                            final pc = double.tryParse(_packCostCtrl.text.trim()) ?? 0;
                            if (pc > 0) {
                              final ps = SmartPricingEngine.calculateSellingPrice(cost: pc, marginPct: pct);
                              _packSellCtrl.text = ps.toStringAsFixed(2);
                              _syncSellsFromPackSell(ps, updateMargin: false);
                            }
                          },
                        ),
                      ),
                      _priceField(
                        ctrl: _packSellCtrl,
                        label: 'بيع الباكت',
                        color: Colors.green.shade50,
                        onChanged: (v) {
                          final ps = double.tryParse(v.trim()) ?? 0;
                          if (ps > 0) _syncSellsFromPackSell(ps, updateMargin: true);
                        },
                        onSubmitted: (_) => _saveRapidItem(),
                      ),
                      if (_selectedMed!.medicineType == 1)
                        _priceField(
                          ctrl: _stripSellCtrl,
                          label: 'بيع الشريط',
                          color: Colors.green.shade50,
                          onChanged: (v) {
                            final ss = double.tryParse(v.trim()) ?? 0;
                            if (ss > 0) {
                              final ps = ss * _stripsPerPack;
                              _packSellCtrl.text = ps.toStringAsFixed(2);
                              _pillSellCtrl.text = (ss / _pillsPerStrip).toStringAsFixed(2);
                              final pc = double.tryParse(_packCostCtrl.text.trim()) ?? 0;
                              if (pc > 0) {
                                _marginCtrl.text = SmartPricingEngine.calculateMarginPct(cost: pc, sellingPrice: ps).toStringAsFixed(1);
                              }
                            }
                          },
                        ),
                      _priceField(
                        ctrl: _pillSellCtrl,
                        label: 'بيع الحبة',
                        color: Colors.green.shade50,
                        onChanged: (v) {
                          final hs = double.tryParse(v.trim()) ?? 0;
                          if (hs > 0) {
                            final ps = hs * _pillsPerPack;
                            _packSellCtrl.text = ps.toStringAsFixed(2);
                            _stripSellCtrl.text = (hs * _pillsPerStrip).toStringAsFixed(2);
                            final pc = double.tryParse(_packCostCtrl.text.trim()) ?? 0;
                            if (pc > 0) {
                              _marginCtrl.text = SmartPricingEngine.calculateMarginPct(cost: pc, sellingPrice: ps).toStringAsFixed(1);
                            }
                          }
                        },
                      ),
                    ],
                  ),
                ],

                if (_searchMatches.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    constraints: const BoxConstraints(maxHeight: 200),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.teal.shade200),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _searchMatches.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, idx) {
                        final m = _searchMatches[idx];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.medication_outlined, color: Colors.teal),
                          title: Text(m.nameAr, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          subtitle: Text(
                            '${m.nameEn ?? ''} • التعبئة: ${m.qtyPerPack ?? 1}×${m.qtyPerStrip ?? 1} • باركود: ${m.barcode}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: Text(
                            'بيع: ${(m.packSellingPrice ?? m.sellingPrice).toStringAsFixed(0)} ر.ي',
                            style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal),
                          ),
                          onTap: () => _selectMedicineForStocktake(m),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),

        // جدول الأصناف والدفعات المجرودة
        Expanded(
          child: _items.isEmpty
              ? const Center(
                  child: Text(
                    'ابدأ بمسح الباركود أو البحث عن أول صنف (F2) — يُحفظ كل صنف ودفعة وتاريخ صلاحية تلقائياً (Auto-Save).',
                    style: TextStyle(color: Colors.blueGrey, fontSize: 14),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      headingRowColor: WidgetStateProperty.all(const Color(0xFFE2E8F0)),
                      columns: const [
                        DataColumn(label: Text('الصنف', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('القسم', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('الصلاحية / التشغيلة', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('الكمية المجرودة', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('تكلفة الباكت/الحبة', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('بيع الباكت/الحبة', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('إجمالي التكلفة', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('إجراءات', style: TextStyle(fontWeight: FontWeight.bold))),
                      ],
                      rows: _items.map((item) {
                        final pillsPerPack = UnitConverter.toTotalPills(
                          packs: 1,
                          qtyPerPack: item.qtyPerPack,
                          qtyPerStrip: item.qtyPerStrip,
                          medicineType: item.medicineType,
                        ).clamp(1, 999999);
                        final actualFmt = UnitConverter.formatQuantity(
                          totalPills: item.actualQty,
                          qtyPerPack: item.qtyPerPack,
                          qtyPerStrip: item.qtyPerStrip,
                          medicineType: item.medicineType,
                        );
                        return DataRow(cells: [
                          DataCell(Text(item.medicineName, style: const TextStyle(fontWeight: FontWeight.bold))),
                          DataCell(Text(item.categorySection ?? 'أدوية')),
                          DataCell(Text('${item.expiryDate ?? '-'}${(item.batchNo != null && item.batchNo!.isNotEmpty) ? ' • ${item.batchNo}' : ''}')),
                          DataCell(Text(actualFmt, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal))),
                          DataCell(Text('${_fmt.format(item.unitCost * pillsPerPack)} / ${_fmt.format(item.unitCost)}')),
                          DataCell(Text('${_fmt.format(item.sellingPrice * pillsPerPack)} / ${_fmt.format(item.sellingPrice)}', style: const TextStyle(color: Colors.green))),
                          DataCell(Text('${_fmt.format(item.lineTotal)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold))),
                          DataCell(
                            isDraft
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Tooltip(
                                        message: 'تعديل الصنف المجرود',
                                        child: IconButton(
                                          icon: const Icon(Icons.edit_outlined, color: Colors.blue, size: 18),
                                          onPressed: () => _editExistingRowDialog(item),
                                        ),
                                      ),
                                      Tooltip(
                                        message: 'تكرار الصنف بكمية وتاريخ صلاحية آخر',
                                        child: IconButton(
                                          icon: const Icon(Icons.copy_all_rounded, color: Colors.teal, size: 18),
                                          onPressed: () => _duplicateExistingRow(item),
                                        ),
                                      ),
                                      if (ref.watch(authNotifierProvider).user?.can(AppPermission.deleteInventory) ?? false)
                                        IconButton(
                                          tooltip: 'حذف السطر (للمدير فقط)',
                                          icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                                          onPressed: () async {
                                            final u = ref.read(authNotifierProvider).user;
                                            await sl<StocktakeRepository>().deleteStocktakeItem(
                                              item.id,
                                              session.id,
                                              actingUserId: u?.id,
                                              actingRole: u?.role,
                                            );
                                            await _loadData();
                                          },
                                        ),
                                    ],
                                  )
                                : const Icon(Icons.lock_outline, size: 16, color: Colors.grey),
                          ),
                        ]);
                      }).toList(),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _priceField({
    required TextEditingController ctrl,
    required String label,
    required Color color,
    FocusNode? focusNode,
    ValueChanged<String>? onChanged,
    ValueChanged<String>? onSubmitted,
  }) {
    return SizedBox(
      width: 108,
      child: TextField(
        controller: ctrl,
        focusNode: focusNode,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textAlign: TextAlign.center,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
        decoration: InputDecoration(
          labelText: label,
          filled: true,
          fillColor: color,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          isDense: true,
        ),
        onChanged: onChanged,
        onSubmitted: onSubmitted,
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
      itemBuilder: (_, idx) {
        final s = _sessions[idx];
        final approved = s.status == 'approved';
        return Card(
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: approved ? Colors.green.shade100 : Colors.amber.shade100,
              child: Icon(approved ? Icons.verified : Icons.edit_note, color: approved ? Colors.green : Colors.orange),
            ),
            title: Text(
              'جلسة جرد #${s.id} (${s.type == 'opening' ? 'افتتاحي' : 'سنوي'}) — ${s.itemsCount} دفعة',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              'التاريخ: ${DateFormat('yyyy-MM-dd HH:mm').format(s.createdAt)} • التكلفة: ${_fmt.format(s.totalCostValue)} ر.ي • ${s.notes ?? ''}',
            ),
            trailing: FilledButton.tonal(
              onPressed: () async {
                final items = await sl<StocktakeRepository>().getSessionItems(s.id);
                if (!mounted) return;
                setState(() {
                  _activeSession = s;
                  _items = items;
                });
                _tabController.animateTo(0);
              },
              child: Text(approved ? 'عرض اللقطة' : 'استكمال الجرد'),
            ),
          ),
        );
      },
    );
  }
}
