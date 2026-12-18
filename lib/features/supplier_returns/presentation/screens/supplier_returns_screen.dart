// شاشة وحدة مرتجعات الموردين الكاملة (إنشاء مرتجع سريع + خصم دفعات المخزون + طباعة إشعار A4 وحراري 80mm) - PharmaOS
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/widgets/searchable_entity_picker.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../invoices/presentation/widgets/admin_invoice_edit_dialog.dart';
import '../../../medicines/domain/entities/medicines_entity.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../../settings/presentation/providers/settings_provider.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/domain/repositories/suppliers_repository.dart';
import '../../data/supplier_returns_repository.dart';

class SupplierReturnsScreen extends ConsumerStatefulWidget {
  final int? initialSupplierId;
  final int? initialBatchId;
  final String? initialReason;
  final int initialTabIndex; // 0 = إنشاء مرتجع جديد | 1 = سجل مرتجعات الموردين

  const SupplierReturnsScreen({
    super.key,
    this.initialSupplierId,
    this.initialBatchId,
    this.initialReason,
    this.initialTabIndex = 0,
  });

  @override
  ConsumerState<SupplierReturnsScreen> createState() => _SupplierReturnsScreenState();
}

class _SupplierReturnsScreenState extends ConsumerState<SupplierReturnsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');
  final _dateFmt = DateFormat('yyyy-MM-dd');

  List<SupplierEntity> _suppliers = [];
  List<ExchangeRateEntity> _currencies = [];
  List<PurchaseRow> _supplierPurchases = [];
  List<ReturnableBatchEntity> _availableBatches = [];
  List<SupplierReturnEntity> _history = [];

  int? _selectedSupplierId;
  int? _selectedPurchaseId;
  String _currencyCode = 'YER_OLD';
  String _settlementMethod = 'deduct_balance';
  String _selectedReason = 'قريب الانتهاء';
  final _notesCtrl = TextEditingController();

  // شريط الإدخال السريع للدفعات
  final _batchSearchCtrl = TextEditingController();
  final _batchSearchFocus = FocusNode();
  final _qtyCtrl = TextEditingController(text: '1');
  final _qtyFocus = FocusNode();
  final _unitCostCtrl = TextEditingController();
  ReturnableBatchEntity? _selectedBatch;
  String _selectedUnitType = 'pack'; // 'pack' | 'strip' | 'pill'

  final List<SupplierReturnDraftItem> _draftItems = [];
  final List<SupplierReturnReplacementDraft> _replacementItems = [];
  bool _initialBatchApplied = false;

  bool get _isReplacementMode =>
      _settlementMethod == 'replace_same_item' || _settlementMethod == 'replace_other_item';
  double get _replacementTotal =>
      _replacementItems.fold<double>(0.0, (s, r) => s + r.lineTotal);
  double get _replacementNetDiff =>
      double.parse((_replacementTotal - _draftTotal).toStringAsFixed(2));

  // بحث السجل
  final _historySearchCtrl = TextEditingController();
  bool _loading = true;
  bool _saving = false;

  static const _reasons = [
    'قريب الانتهاء',
    'منتهي الصلاحية',
    'تالف / مكسور',
    'زيادة عن الطلب',
    'غير مطابق للفاتورة',
    'اتفاق استرجاع مع المورد',
  ];

  bool _handleHardwareKey(KeyEvent event) {
    if (!mounted || event is! KeyDownEvent) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;

    if (event.logicalKey == LogicalKeyboardKey.f2) {
      if (_tabController.index != 0) _tabController.animateTo(0);
      _batchSearchFocus.requestFocus();
      _batchSearchCtrl.selection = TextSelection(baseOffset: 0, extentOffset: _batchSearchCtrl.text.length);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.f9 && _tabController.index == 0) {
      if (!_saving && _draftItems.isNotEmpty) {
        _submitReturn();
        return true;
      }
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_selectedBatch != null || _batchSearchCtrl.text.isNotEmpty) {
        setState(() {
          _selectedBatch = null;
          _batchSearchCtrl.clear();
        });
        _loadBatches();
        _batchSearchFocus.requestFocus();
        return true;
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _selectedSupplierId = widget.initialSupplierId;
    if (widget.initialReason != null && _reasons.contains(widget.initialReason)) {
      _selectedReason = widget.initialReason!;
    }
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 1),
    );
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
    AppRefreshBus.version.addListener(_onBusRefresh);
    _loadInitial();
  }

  void _onBusRefresh() {
    if (mounted) {
      _loadHistory();
      _loadBatches();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    AppRefreshBus.version.removeListener(_onBusRefresh);
    _tabController.dispose();
    _notesCtrl.dispose();
    _batchSearchCtrl.dispose();
    _batchSearchFocus.dispose();
    _qtyCtrl.dispose();
    _qtyFocus.dispose();
    _unitCostCtrl.dispose();
    _historySearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() => _loading = true);
    try {
      final sups = await sl<SuppliersRepository>().getAll();
      final curs = await sl<OpeningBalancesRepository>().getExchangeRates();
      if (_selectedSupplierId != null && !sups.any((s) => s.id == _selectedSupplierId)) {
        _selectedSupplierId = null;
      }
      if (!mounted) return;
      setState(() {
        _suppliers = sups;
        _currencies = curs;
      });
      if (_selectedSupplierId != null) {
        await _loadSupplierPurchases(_selectedSupplierId!);
      }
      await Future.wait([_loadBatches(), _loadHistory()]);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadSupplierPurchases(int supplierId) async {
    final pList = await sl<SupplierReturnsRepository>().listSupplierPurchases(supplierId);
    if (!mounted) return;
    setState(() {
      _supplierPurchases = pList;
      if (_selectedPurchaseId != null && !pList.any((p) => p.id == _selectedPurchaseId)) {
        _selectedPurchaseId = null;
      }
    });
  }

  Future<void> _loadBatches() async {
    final list = await sl<SupplierReturnsRepository>().listAvailableBatchesForReturn(
      supplierId: _selectedSupplierId,
      purchaseInvoiceId: _selectedPurchaseId,
      searchQuery: _batchSearchCtrl.text,
    );
    if (mounted) {
      setState(() => _availableBatches = list);
      if (!_initialBatchApplied && widget.initialBatchId != null) {
        final match = list.where((b) => b.batchId == widget.initialBatchId).firstOrNull;
        if (match != null) {
          _initialBatchApplied = true;
          _selectBatch(match);
        }
      }
    }
  }

  Future<void> _loadHistory() async {
    final list = await sl<SupplierReturnsRepository>().listSupplierReturns(
      supplierId: widget.initialSupplierId,
      searchQuery: _historySearchCtrl.text,
    );
    if (mounted) {
      setState(() => _history = list);
    }
  }

  int _alreadyDraftedQtyForBatch(int batchId) {
    return _draftItems
        .where((it) => it.batchId == batchId)
        .fold<int>(0, (sum, it) => sum + it.quantity);
  }

  void _selectBatch(ReturnableBatchEntity batch) {
    final defaultUnit = batch.pillsPerPack > 1 && batch.availableQty >= batch.pillsPerPack
        ? 'pack'
        : (batch.pillsPerStrip > 1 && batch.availableQty >= batch.pillsPerStrip ? 'strip' : 'pill');
    setState(() {
      _selectedBatch = batch;
      _selectedUnitType = defaultUnit;
      _qtyCtrl.text = '1';
      _unitCostCtrl.text = batch.costForUnit(defaultUnit).toStringAsFixed(2);
    });
    _qtyFocus.requestFocus();
    _qtyCtrl.selection = TextSelection(baseOffset: 0, extentOffset: _qtyCtrl.text.length);
  }

  void _changeUnitType(String newType) {
    if (_selectedBatch == null) return;
    setState(() {
      _selectedUnitType = newType;
      _unitCostCtrl.text = _selectedBatch!.costForUnit(newType).toStringAsFixed(2);
    });
  }

  void _addDraftLine() {
    final batch = _selectedBatch;
    if (batch == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر دفعة دواء من القائمة أولاً'), backgroundColor: Colors.orange),
      );
      return;
    }

    final enteredUnitQty = int.tryParse(_qtyCtrl.text.trim()) ?? 0;
    if (enteredUnitQty <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل كمية صحيحة أكبر من صفر'), backgroundColor: Colors.red),
      );
      return;
    }

    final mult = batch.multiplierForUnit(_selectedUnitType);
    final baseQtyToDeduct = enteredUnitQty * mult;
    final remainingAvailable = batch.availableQty - _alreadyDraftedQtyForBatch(batch.batchId);

    if (baseQtyToDeduct > remainingAvailable) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'ممنوع إرجاع كمية أكبر من المتوفر! المطلوب ($baseQtyToDeduct وحدة أساسية) أكبر من المتاح في هذه الدفعة ($remainingAvailable).',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final enteredUnitPrice = double.tryParse(_unitCostCtrl.text.trim()) ?? batch.costForUnit(_selectedUnitType);
    if (enteredUnitPrice < 0) return;

    final lineTotal = double.parse((enteredUnitQty * enteredUnitPrice).toStringAsFixed(2));
    final baseUnitCost = mult > 0 ? enteredUnitPrice / mult : enteredUnitPrice;
    final expStr = batch.expiryDate != null ? _dateFmt.format(batch.expiryDate!) : null;

    setState(() {
      _draftItems.add(
        SupplierReturnDraftItem(
          medicineId: batch.medicineId,
          medicineName: batch.medicineNameAr,
          batchId: batch.batchId,
          batchNo: batch.batchNumber,
          expiryDate: expStr,
          availableQtyAtSelection: batch.availableQty,
          quantity: baseQtyToDeduct,
          unitType: _selectedUnitType,
          unitQty: enteredUnitQty,
          unitCost: baseUnitCost,
          lineTotal: lineTotal,
          reason: _selectedReason,
        ),
      );
      _selectedBatch = null;
      _qtyCtrl.text = '1';
      _unitCostCtrl.clear();
      _batchSearchCtrl.clear();
    });
    _loadBatches();
    _batchSearchFocus.requestFocus();
  }

  double get _draftTotal => _draftItems.fold<double>(0.0, (s, i) => s + i.lineTotal);

  Future<void> _submitReturn() async {
    if (_selectedSupplierId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى اختيار المورد أولاً قبل اعتماد المرتجع'), backgroundColor: Colors.red),
      );
      return;
    }
    if (_draftItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف صنفاً واحداً على الأقل لجدول المرتجع'), backgroundColor: Colors.red),
      );
      return;
    }

    if (_isReplacementMode && _replacementItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('في وضع الاستبدال يرجى إضافة الدفعة أو الصنف البديل المستلم بتاريخ صلاحيته الجديد'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final userId = ref.read(authNotifierProvider).user?.id ?? 1;
      final selectedPurchase = _supplierPurchases.where((p) => p.id == _selectedPurchaseId).firstOrNull;
      final created = await sl<SupplierReturnsRepository>().createSupplierReturnTransactional(
        supplierId: _selectedSupplierId!,
        purchaseInvoiceId: _selectedPurchaseId,
        purchaseInvoiceRef: selectedPurchase?.purchaseNumber,
        items: List.of(_draftItems),
        replacementItems: _isReplacementMode ? List.of(_replacementItems) : const [],
        currencyCode: _currencyCode,
        settlementMethod: _settlementMethod,
        reason: _selectedReason,
        notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        createdBy: userId,
      );

      if (!mounted) return;
      setState(() {
        _draftItems.clear();
        _replacementItems.clear();
        _notesCtrl.clear();
        _selectedBatch = null;
        _saving = false;
      });
      await Future.wait([_loadBatches(), _loadHistory()]);

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: const Row(
              children: [
                Icon(Icons.check_circle, color: Color(0xFF059669), size: 28),
                SizedBox(width: 8),
                Text('تم اعتماد مرتجع المورد بنجاح'),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('رقم الإشعار: ${created.returnNumber}', style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('المورد: ${created.supplierName}'),
                Text('طريقة التسوية: ${created.settlementLabelAr}'),
                Text('قيمة المرتجع: ${_fmt.format(created.totalAmount)} ${created.currencyCode}'),
                if (created.isReplacementMode) ...[
                  Text('قيمة البديل المستلم: ${_fmt.format(created.replacementTotal)} ${created.currencyCode}'),
                  Text(
                    created.netDifference == 0
                        ? 'فارق الاستبدال: 0 (استبدال متكافئ ✓)'
                        : (created.netDifference > 0
                            ? 'فارق الاستبدال: +${_fmt.format(created.netDifference)} لصالح المورد'
                            : 'فارق الاستبدال: ${_fmt.format(created.netDifference.abs())} خصم لصالح الصيدلية'),
                    style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  created.isReplacementMode
                      ? '✓ تم خصم الدفعات المرتجعة وإضافة الدفعات البديلة الجديدة بتاريخ صلاحيتها للمخزون.\n✓ تم توثيق الاستبدال وفارقه بدقة في الحساب الموحّد للمورد.'
                      : '✓ تم خصم الكميات من الدفعات المحددة بالمخزون.\n✓ تم تحديث رصيد المورد الموحّد وتسجيل حركة مردود مشتريات في كشف حسابه.',
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF166534)),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إغلاق'),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.receipt_long_outlined, size: 17),
                label: const Text('طباعة حراري 80mm'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _printReturnNotice(created, thermal80mm: true);
                },
              ),
              FilledButton.icon(
                icon: const Icon(Icons.print_outlined, size: 17),
                label: const Text('طباعة إشعار A4'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _printReturnNotice(created, thermal80mm: false);
                },
              ),
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل اعتماد المرتجع: $e'), backgroundColor: Colors.red, duration: const Duration(seconds: 5)),
        );
      }
    }
  }

  Future<void> _printReturnNotice(SupplierReturnEntity ret, {required bool thermal80mm}) async {
    try {
      final settings = ref.read(settingsNotifierProvider).settings;
      pw.Font? regularFont;
      pw.Font? boldFont;
      try {
        regularFont = await PdfGoogleFonts.cairoRegular();
        boldFont = await PdfGoogleFonts.cairoBold();
      } catch (_) {}

      final doc = pw.Document();
      final pageFormat = thermal80mm
          ? PdfPageFormat.roll80.copyWith(marginLeft: 8, marginRight: 8, marginTop: 10, marginBottom: 10)
          : PdfPageFormat.a4;

      final theme = regularFont != null && boldFont != null
          ? pw.ThemeData.withFont(base: regularFont, bold: boldFont)
          : pw.ThemeData.base();

      doc.addPage(
        pw.Page(
          pageFormat: pageFormat,
          theme: theme,
          textDirection: pw.TextDirection.rtl,
          build: (ctx) {
            final baseSize = thermal80mm ? 8.5 : 10.5;
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Center(
                  child: pw.Text(
                    settings.pharmacyName,
                    style: pw.TextStyle(fontSize: thermal80mm ? 12 : 16, fontWeight: pw.FontWeight.bold),
                  ),
                ),
                pw.Center(
                  child: pw.Text(
                    'إشعار مردود مشتريات (مرتجع للمورد)',
                    style: pw.TextStyle(fontSize: thermal80mm ? 10 : 13, fontWeight: pw.FontWeight.bold),
                  ),
                ),
                pw.Divider(),
                pw.Text('رقم المرتجع: ${ret.returnNumber}', style: pw.TextStyle(fontSize: baseSize)),
                pw.Text('التاريخ: ${DateFormat('yyyy-MM-dd HH:mm').format(ret.createdAt)}', style: pw.TextStyle(fontSize: baseSize)),
                pw.Text('المورد: ${ret.supplierName}', style: pw.TextStyle(fontSize: baseSize, fontWeight: pw.FontWeight.bold)),
                if (ret.purchaseInvoiceRef != null && ret.purchaseInvoiceRef!.isNotEmpty)
                  pw.Text('فاتورة الشراء المرجعية: ${ret.purchaseInvoiceRef}', style: pw.TextStyle(fontSize: baseSize)),
                pw.Text('طريقة التسوية: ${ret.settlementLabelAr}', style: pw.TextStyle(fontSize: baseSize)),
                if (ret.reason != null && ret.reason!.isNotEmpty)
                  pw.Text('السبب: ${ret.reason}', style: pw.TextStyle(fontSize: baseSize)),
                pw.SizedBox(height: 8),
                pw.TableHelper.fromTextArray(
                  cellAlignment: pw.Alignment.centerRight,
                  headerStyle: pw.TextStyle(fontSize: baseSize - 0.5, fontWeight: pw.FontWeight.bold),
                  cellStyle: pw.TextStyle(fontSize: baseSize - 0.5),
                  headers: thermal80mm
                      ? const ['الصنف', 'الكمية', 'الإجمالي']
                      : const ['الصنف', 'الدفعة / الصلاحية', 'الكمية', 'التكلفة', 'الإجمالي'],
                  data: ret.items.map((it) {
                    if (thermal80mm) {
                      return [
                        it.medicineName,
                        '${it.unitQty} ${it.unitLabelAr}',
                        _fmt.format(it.lineTotal),
                      ];
                    }
                    return [
                      it.medicineName,
                      '${it.batchNo ?? '-'} / ${it.expiryDate ?? '-'}',
                      '${it.unitQty} ${it.unitLabelAr} (${it.quantity})',
                      _fmt.format(it.unitCost),
                      _fmt.format(it.lineTotal),
                    ];
                  }).toList(),
                ),
                pw.Divider(),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('إجمالي قيمة المرتجع:', style: pw.TextStyle(fontSize: baseSize + 1, fontWeight: pw.FontWeight.bold)),
                    pw.Text(
                      '${_fmt.format(ret.totalAmount)} ${ret.currencyCode}',
                      style: pw.TextStyle(fontSize: baseSize + 1, fontWeight: pw.FontWeight.bold),
                    ),
                  ],
                ),
                if (ret.notes != null && ret.notes!.isNotEmpty) ...[
                  pw.SizedBox(height: 6),
                  pw.Text('ملاحظات: ${ret.notes}', style: pw.TextStyle(fontSize: baseSize - 0.5)),
                ],
                pw.SizedBox(height: thermal80mm ? 10 : 28),
                if (!thermal80mm)
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('توقيع أمين المخزن / الصيدلي: ....................', style: pw.TextStyle(fontSize: baseSize)),
                      pw.Text('توقيع مندوب المورد المستلم: ....................', style: pw.TextStyle(fontSize: baseSize)),
                    ],
                  ),
              ],
            );
          },
        ),
      );

      await Printing.layoutPdf(
        name: 'SupplierReturn_${ret.returnNumber}.pdf',
        onLayout: (_) async => doc.save(),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذرت الطباعة: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('مرتجعات الموردين (مردود المشتريات)'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث',
              onPressed: _loadInitial,
            ),
          ],
          bottom: TabBar(
            controller: _tabController,
            indicatorColor: const Color(0xFFD97706),
            indicatorWeight: 3,
            labelStyle: const TextStyle(fontWeight: FontWeight.bold),
            tabs: [
              const Tab(icon: Icon(Icons.add_box_outlined), text: 'إنشاء مرتجع للمورد (F2 / F9)'),
              Tab(icon: const Icon(Icons.history_rounded), text: 'سجل مرتجعات الموردين (${_history.length})'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                controller: _tabController,
                children: [
                  _buildCreateReturnTab(),
                  _buildHistoryTab(),
                ],
              ),
      ),
    );
  }

  Widget _buildCreateReturnTab() {
    return Column(
      children: [
        // 1. رأس المرتجع (المورد + فاتورة الشراء الاختيارية + العملة + التسوية + السبب)
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<int>(
                      value: _selectedSupplierId,
                      decoration: const InputDecoration(
                        labelText: 'المورد / الشركة *',
                        border: OutlineInputBorder(),
                        isDense: true,
                        prefixIcon: Icon(Icons.local_shipping_outlined, size: 18),
                      ),
                      items: _suppliers
                          .map((s) => DropdownMenuItem(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis)))
                          .toList(),
                      onChanged: (val) async {
                        setState(() {
                          _selectedSupplierId = val;
                          _selectedPurchaseId = null;
                          _supplierPurchases = [];
                        });
                        if (val != null) {
                          await _loadSupplierPurchases(val);
                        }
                        await _loadBatches();
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<int?>(
                      value: _selectedPurchaseId,
                      decoration: const InputDecoration(
                        labelText: 'ربط بفاتورة شراء (اختياري)',
                        border: OutlineInputBorder(),
                        isDense: true,
                        prefixIcon: Icon(Icons.receipt_outlined, size: 18),
                      ),
                      items: [
                        const DropdownMenuItem<int?>(value: null, child: Text('بدون ربط بفاتورة محددة (كل دفعات المخزون)')),
                        ..._supplierPurchases.map(
                          (p) => DropdownMenuItem<int?>(
                            value: p.id,
                            child: Text(
                              '#${p.purchaseNumber} (${_dateFmt.format(p.createdAt)} • ${_fmt.format(p.totalAmount)} ر.ي)',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (val) {
                        setState(() => _selectedPurchaseId = val);
                        _loadBatches();
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _currencies.any((c) => c.code == _currencyCode) ? _currencyCode : 'YER_OLD',
                      decoration: const InputDecoration(
                        labelText: 'العملة',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: (_currencies.isNotEmpty
                              ? _currencies.map((c) => DropdownMenuItem(value: c.code, child: Text('${c.code} (${c.symbol})')))
                              : const [DropdownMenuItem(value: 'YER_OLD', child: Text('YER_OLD'))])
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _currencyCode = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _settlementMethod,
                      decoration: const InputDecoration(
                        labelText: 'طريقة التسوية المحاسبية',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 'deduct_balance', child: Text('خصم من دين/رصيد المورد الموحّد')),
                        DropdownMenuItem(value: 'cash_refund', child: Text('استرداد نقدي إلى الصندوق')),
                        DropdownMenuItem(value: 'replace_same_item', child: Text('استبدال بدفعة جديدة من نفس الصنف')),
                        DropdownMenuItem(value: 'replace_other_item', child: Text('استبدال بصنف آخر من نفس المورد')),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() {
                            _settlementMethod = v;
                            if (v == 'replace_same_item' && _replacementItems.isEmpty && _draftItems.isNotEmpty) {
                              _populateSameItemReplacements();
                            }
                          });
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _selectedReason,
                      decoration: const InputDecoration(
                        labelText: 'سبب الإرجاع',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: _reasons.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedReason = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'ملاحظات إضافية (اختياري)',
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
        const Divider(height: 1),

        // 2. جسم الشاشة المقسّم: يمين (اختيار الدفعات المتوفرة) | يسار (بنود المرتجع المختارة)
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // قائمة الدفعات المتوفرة بالمخزون
              Expanded(
                flex: 5,
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _batchSearchCtrl,
                        focusNode: _batchSearchFocus,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search, color: Color(0xFFD97706)),
                          hintText: 'ابحث باسم الدواء أو الباركود أو رقم الدفعة (F2)...',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          isDense: true,
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                        ),
                        onChanged: (_) => _loadBatches(),
                      ),
                      const SizedBox(height: 8),
                      if (_selectedBatch != null) _buildSelectedBatchEntryBar(_selectedBatch!),
                      const SizedBox(height: 6),
                      Expanded(
                        child: _availableBatches.isEmpty
                            ? const Center(
                                child: Text('لا توجد دفعات متوفرة بالمخزون مطابقة للبحث', style: TextStyle(color: Colors.grey)),
                              )
                            : ListView.separated(
                                itemCount: _availableBatches.length,
                                separatorBuilder: (_, __) => const Divider(height: 1),
                                itemBuilder: (ctx, i) {
                                  final b = _availableBatches[i];
                                  final rem = b.availableQty - _alreadyDraftedQtyForBatch(b.batchId);
                                  final isSelected = _selectedBatch?.batchId == b.batchId;
                                  final expText = b.expiryDate != null ? _dateFmt.format(b.expiryDate!) : 'غير محدد';
                                  final isExpired = b.expiryDate != null && b.expiryDate!.isBefore(DateTime.now());
                                  return ListTile(
                                    dense: true,
                                    selected: isSelected,
                                    selectedTileColor: const Color(0xFFFEF3C7),
                                    title: Text(b.medicineNameAr, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    subtitle: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'دفعة: ${b.batchNumber ?? '#${b.batchId}'} • صلاحية: $expText',
                                          style: TextStyle(fontSize: 11, color: isExpired ? Colors.red : const Color(0xFF475569)),
                                        ),
                                        Text(
                                          'الرصيد المتوفر: ${b.formatStockQuantity(rem)}',
                                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                                        ),
                                        if (b.pillsPerPack > 1)
                                          Text(
                                            b.packagingDescription,
                                            style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                                          ),
                                      ],
                                    ),
                                    trailing: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          '${_fmt.format(b.pillsPerPack > 1 ? b.costForUnit('pack') : b.purchasePrice)} ر.ي',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                        ),
                                        Text(
                                          b.pillsPerPack > 1 ? 'تكلفة الباكت' : 'للـ${b.unit}',
                                          style: const TextStyle(fontSize: 10, color: Colors.grey),
                                        ),
                                      ],
                                    ),
                                    onTap: rem > 0 ? () => _selectBatch(b) : null,
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              const VerticalDivider(width: 1),

              // جدول أصناف المرتجع الجاهزة للاعتماد
              Expanded(
                flex: 6,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'الأصناف المحددة للإرجاع (${_draftItems.length})',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                          if (_draftItems.isNotEmpty)
                            TextButton.icon(
                              icon: const Icon(Icons.delete_sweep_outlined, color: Colors.red, size: 18),
                              label: const Text('إفراغ القائمة', style: TextStyle(color: Colors.red)),
                              onPressed: () => setState(() => _draftItems.clear()),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: _draftItems.isEmpty
                            ? Container(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                ),
                                child: const Center(
                                  child: Text(
                                    'اختر دفعة من القائمة اليمنى ثم اضغط Enter لإضافتها لجدول المرتجع.',
                                    style: TextStyle(color: Colors.grey),
                                  ),
                                ),
                              )
                            : ListView.builder(
                                itemCount: _draftItems.length,
                                itemBuilder: (ctx, i) {
                                  final it = _draftItems[i];
                                  final uLabel = it.unitType == 'pack' ? 'باكت' : (it.unitType == 'strip' ? 'شريط' : 'حبة');
                                  return Card(
                                    margin: const EdgeInsets.symmetric(vertical: 4),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    child: ListTile(
                                      title: Text(it.medicineName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                      subtitle: Text(
                                        'دفعة: ${it.batchNo ?? '#${it.batchId}'} • صلاحية: ${it.expiryDate ?? '-'} • المرتجع: ${it.unitQty} $uLabel (تخصم ${it.quantity} من الدفعة)',
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            '${_fmt.format(it.lineTotal)} $_currencyCode',
                                            style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFD97706)),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.close, color: Colors.red, size: 18),
                                            onPressed: () => setState(() => _draftItems.removeAt(i)),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                      const SizedBox(height: 8),
                      if (_isReplacementMode) ...[
                        _buildReplacementPanel(),
                        const SizedBox(height: 8),
                      ],

                      // شريط الإجمالي واعتماد المرتجع (F9)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _isReplacementMode
                                        ? 'قيمة المرتجع: ${_fmt.format(_draftTotal)} | البديل: ${_fmt.format(_replacementTotal)}'
                                        : 'إجمالي قيمة المرتجع للمورد',
                                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                                  ),
                                  Text(
                                    _isReplacementMode
                                        ? (_replacementNetDiff == 0
                                            ? 'استبدال متكافئ (الفارق 0 $_currencyCode)'
                                            : (_replacementNetDiff > 0
                                                ? 'فارق للمورد: +${_fmt.format(_replacementNetDiff)} $_currencyCode'
                                                : 'خصم من الدين: ${_fmt.format(_replacementNetDiff.abs())} $_currencyCode'))
                                        : '${_fmt.format(_draftTotal)} $_currencyCode',
                                    style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 18, fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ),
                            ),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFFD97706),
                                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                              ),
                              icon: _saving
                                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : const Icon(Icons.check_circle_outline),
                              label: const Text('اعتماد المرتجع وخصم المخزون (F9)', style: TextStyle(fontWeight: FontWeight.bold)),
                              onPressed: _saving || _draftItems.isEmpty ? null : _submitReturn,
                            ),
                          ],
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
    );
  }

  Widget _buildSelectedBatchEntryBar(ReturnableBatchEntity batch) {
    final rem = batch.availableQty - _alreadyDraftedQtyForBatch(batch.batchId);
    final enteredQty = int.tryParse(_qtyCtrl.text.trim()) ?? 0;
    final deductBase = enteredQty * batch.multiplierForUnit(_selectedUnitType);
    final afterDeduct = rem - deductBase;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFF59E0B)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  batch.medicineNameAr,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF92400E)),
                ),
              ),
              Text(
                'دفعة: ${batch.batchNumber ?? '#${batch.batchId}'}',
                style: const TextStyle(fontSize: 11, color: Color(0xFF78350F)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'المخزون المتوفر في الدفعة: ${batch.formatStockQuantity(rem)}',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                ),
                Text(
                  batch.packagingDescription,
                  style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _selectedUnitType,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'وحدة الإرجاع', border: OutlineInputBorder(), isDense: true),
                  items: [
                    if (batch.pillsPerPack > 1)
                      DropdownMenuItem(
                        value: 'pack',
                        child: Text(batch.unitOptionLabel('pack'), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                      ),
                    if (batch.pillsPerStrip > 1)
                      DropdownMenuItem(
                        value: 'strip',
                        child: Text(batch.unitOptionLabel('strip'), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                      ),
                    DropdownMenuItem(
                      value: 'pill',
                      child: Text(batch.unitOptionLabel('pill'), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) _changeUnitType(v);
                  },
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 82,
                child: TextField(
                  controller: _qtyCtrl,
                  focusNode: _qtyFocus,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'الكمية', border: OutlineInputBorder(), isDense: true),
                  onSubmitted: (_) => _addDraftLine(),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 105,
                child: TextField(
                  controller: _unitCostCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'تكلفة الوحدة', border: OutlineInputBorder(), isDense: true),
                  onSubmitted: (_) => _addDraftLine(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('إضافة'),
                onPressed: _addDraftLine,
              ),
            ],
          ),
          if (enteredQty > 0) ...[
            const SizedBox(height: 5),
            Text(
              afterDeduct >= 0
                  ? 'سيُخصم من المخزون: ${batch.formatStockQuantity(deductBase)} • المتبقي بالدفعة بعد الإرجاع: ${batch.formatStockQuantity(afterDeduct)}'
                  : '⚠️ الكمية المطلوبة (${batch.formatStockQuantity(deductBase)}) تتجاوز المتوفر في الدفعة!',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: afterDeduct >= 0 ? const Color(0xFF166534) : Colors.red.shade700,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHistoryTab() {
    final currentUser = ref.watch(authNotifierProvider).user;
    final isAdminCanEdit = currentUser != null &&
        RoleGuard.isAdminRole(currentUser.role) &&
        currentUser.can(AppPermission.editInvoice);
    return Column(
      children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _historySearchCtrl,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'ابحث برقم المرتجع أو اسم المورد أو اسم الصنف...',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              isDense: true,
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
            ),
            onChanged: (_) => _loadHistory(),
          ),
        ),
        Expanded(
          child: _history.isEmpty
              ? const Center(child: Text('لا توجد مرتجعات موردين مسجلة بعد', style: TextStyle(color: Colors.grey)))
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _history.length,
                  itemBuilder: (ctx, i) {
                    final ret = _history[i];
                    return Card(
                      margin: const EdgeInsets.symmetric(vertical: 5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      child: ExpansionTile(
                        leading: CircleAvatar(
                          backgroundColor: const Color(0xFFFEF3C7),
                          child: const Icon(Icons.keyboard_return_rounded, color: Color(0xFFB45309)),
                        ),
                        title: Text(
                          '${ret.returnNumber} — ${ret.supplierName}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        subtitle: Text(
                          'التاريخ: ${DateFormat('yyyy-MM-dd HH:mm').format(ret.createdAt)} • ${ret.settlementLabelAr}'
                          '${ret.purchaseInvoiceRef != null ? ' • فاتورة: ${ret.purchaseInvoiceRef}' : ''}',
                          style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${_fmt.format(ret.totalAmount)} ${ret.currencyCode}',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFFB45309)),
                            ),
                            const SizedBox(width: 8),
                            if (isAdminCanEdit)
                              IconButton(
                                tooltip: 'تعديل مرتجع المورد (للمدير فقط)',
                                icon: const Icon(Icons.edit_outlined, color: Color(0xFF7C3AED)),
                                onPressed: () async {
                                  final ok = await AdminInvoiceEditDialog.showForInvoice(
                                    context,
                                    currentUser: currentUser,
                                    invoiceKind: 'SUPPLIER_RETURN',
                                    recordId: ret.id,
                                    invoiceNumber: ret.returnNumber,
                                  );
                                  if (ok && mounted) {
                                    await Future.wait([_loadBatches(), _loadHistory()]);
                                    if (mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text('تم تعديل مرتجع المورد وتحديث المخزون والحساب وتوثيقه في سجل الرقابة ✓'),
                                          backgroundColor: Color(0xFF059669),
                                        ),
                                      );
                                    }
                                  }
                                },
                              ),
                            IconButton(
                              tooltip: 'طباعة إشعار A4',
                              icon: const Icon(Icons.print_outlined, color: Color(0xFF0284C7)),
                              onPressed: () => _printReturnNotice(ret, thermal80mm: false),
                            ),
                            IconButton(
                              tooltip: 'طباعة حراري 80mm',
                              icon: const Icon(Icons.receipt_long_outlined, color: Color(0xFF0D9488)),
                              onPressed: () => _printReturnNotice(ret, thermal80mm: true),
                            ),
                          ],
                        ),
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (ret.reason != null && ret.reason!.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Text('السبب: ${ret.reason}', style: const TextStyle(fontSize: 12, color: Colors.deepOrange)),
                                  ),
                                DataTable(
                                  headingRowHeight: 34,
                                  dataRowMinHeight: 32,
                                  dataRowMaxHeight: 40,
                                  columns: const [
                                    DataColumn(label: Text('الصنف')),
                                    DataColumn(label: Text('الدفعة / الصلاحية')),
                                    DataColumn(label: Text('الكمية المرتجعة')),
                                    DataColumn(label: Text('الإجمالي')),
                                  ],
                                  rows: ret.items.map((it) {
                                    return DataRow(cells: [
                                      DataCell(Text(it.medicineName)),
                                      DataCell(Text('${it.batchNo ?? '-'} / ${it.expiryDate ?? '-'}')),
                                      DataCell(Text('${it.unitQty} ${it.unitLabelAr} (${it.quantity})')),
                                      DataCell(Text('${_fmt.format(it.lineTotal)} ${ret.currencyCode}')),
                                    ]);
                                  }).toList(),
                                ),
                                if (ret.replacements.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  const Text(
                                    'الأصناف البديلة المستلمة للمخزون:',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F766E)),
                                  ),
                                  const SizedBox(height: 4),
                                  ...ret.replacements.map(
                                    (rep) => Padding(
                                      padding: const EdgeInsets.only(bottom: 3),
                                      child: Text(
                                        '• ${rep.medicineName} | دفعة: ${rep.batchNumber ?? '-'} | صلاحية: ${rep.expiryDate ?? '-'} | الكمية: ${rep.unitQty} (${rep.quantity} أساسي) | القيمة: ${_fmt.format(rep.lineTotal)} ${ret.currencyCode}',
                                        style: const TextStyle(fontSize: 12, color: Color(0xFF115E59)),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _populateSameItemReplacements() {
    final defaultExpiry = DateTime.now().add(const Duration(days: 540));
    setState(() {
      _replacementItems
        ..clear()
        ..addAll(
          _draftItems.map(
            (it) => SupplierReturnReplacementDraft(
              medicineId: it.medicineId,
              medicineName: it.medicineName,
              quantity: it.quantity,
              unitType: it.unitType,
              unitQty: it.unitQty,
              unitCost: it.unitCost,
              batchNumber: 'NEW-${DateTime.now().millisecondsSinceEpoch % 10000}',
              expiryDate: defaultExpiry,
            ),
          ),
        );
    });
  }

  Future<void> _openAddReplacementDialog({SupplierReturnReplacementDraft? editing, int? editIndex}) async {
    MedicineEntity? pickedMed;
    if (editing == null && _settlementMethod == 'replace_other_item') {
      final allMeds = await sl<MedicinesRepository>().getAll();
      if (!mounted) return;
      pickedMed = await showSearchableEntityPicker<MedicineEntity>(
        context: context,
        items: allMeds,
        title: 'اختر الصنف البديل المستلم من المورد',
        searchHint: 'ابحث باسم الدواء أو الباركود...',
        itemLabelBuilder: (m) => '${m.nameAr} (${m.barcode})',
        searchFilter: (m, q) =>
            m.nameAr.toLowerCase().contains(q.toLowerCase()) ||
            (m.nameEn?.toLowerCase().contains(q.toLowerCase()) ?? false) ||
            m.barcode.toLowerCase().contains(q.toLowerCase()),
      );
      if (pickedMed == null || !mounted) return;
    }

    final int medId = editing?.medicineId ?? pickedMed?.id ?? (_draftItems.isNotEmpty ? _draftItems.first.medicineId : 0);
    final String medName = editing?.medicineName ?? pickedMed?.nameAr ?? (_draftItems.isNotEmpty ? _draftItems.first.medicineName : '');
    if (medId == 0) return;

    final int baseMultiplier = editing != null
        ? (editing.unitQty > 0 ? (editing.quantity ~/ editing.unitQty).clamp(1, 10000) : 1)
        : (pickedMed != null && pickedMed.medicineType == 1
            ? ((pickedMed.qtyPerPack ?? 1) * (pickedMed.qtyPerStrip ?? 1)).clamp(1, 10000)
            : (pickedMed != null && (pickedMed.medicineType == 2 || pickedMed.medicineType == 6 || pickedMed.medicineType == 7)
                ? (pickedMed.qtyPerPack ?? 1).clamp(1, 10000)
                : 1));

    final qtyCtrl = TextEditingController(text: (editing?.unitQty ?? 1).toString());
    final costCtrl = TextEditingController(
      text: (editing?.unitCost ??
              pickedMed?.packPurchasePrice ??
              (pickedMed != null ? pickedMed.purchasePrice * baseMultiplier : 0.0))
          .toStringAsFixed(2),
    );
    final batchCtrl = TextEditingController(
      text: editing?.batchNumber ?? 'REP-${DateTime.now().millisecondsSinceEpoch % 10000}',
    );
    DateTime selectedExp = editing?.expiryDate ?? DateTime.now().add(const Duration(days: 540));

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(editing != null ? 'تعديل الدفعة البديلة: $medName' : 'بيانات الدفعة البديلة: $medName'),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: qtyCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: baseMultiplier > 1 ? 'الكمية (باكت/عبوة × $baseMultiplier)' : 'الكمية',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: costCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'تكلفة الوحدة',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: batchCtrl,
                    decoration: const InputDecoration(
                      labelText: 'رقم التشغيلة / الدفعة الجديدة',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.event_available_rounded, color: Color(0xFF0F766E)),
                    title: Text('تاريخ الصلاحية الجديد: ${_dateFmt.format(selectedExp)}'),
                    trailing: OutlinedButton(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate: selectedExp,
                          firstDate: DateTime.now(),
                          lastDate: DateTime.now().add(const Duration(days: 3650)),
                        );
                        if (picked != null) setD(() => selectedExp = picked);
                      },
                      child: const Text('اختيار التاريخ'),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('حفظ الدفعة البديلة'),
              ),
            ],
          ),
        ),
      ),
    );

    if (ok == true && mounted) {
      final uQty = (int.tryParse(qtyCtrl.text.trim()) ?? 1).clamp(1, 999999);
      final cost = double.tryParse(costCtrl.text.trim()) ?? 0.0;
      final draft = SupplierReturnReplacementDraft(
        medicineId: medId,
        medicineName: medName,
        quantity: uQty * baseMultiplier,
        unitType: baseMultiplier > 1 ? 'pack' : 'pill',
        unitQty: uQty,
        unitCost: cost,
        batchNumber: batchCtrl.text.trim().isEmpty ? 'REP-${DateTime.now().millisecondsSinceEpoch % 10000}' : batchCtrl.text.trim(),
        expiryDate: selectedExp,
      );
      setState(() {
        if (editIndex != null && editIndex >= 0 && editIndex < _replacementItems.length) {
          _replacementItems[editIndex] = draft;
        } else {
          _replacementItems.add(draft);
        }
      });
    }
    qtyCtrl.dispose();
    costCtrl.dispose();
    batchCtrl.dispose();
  }

  Widget _buildReplacementPanel() {
    final isSame = _settlementMethod == 'replace_same_item';
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDFA),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF5EEAD4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.swap_horiz_rounded, color: Color(0xFF0F766E), size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isSame
                      ? 'الدفعات البديلة الجديدة من نفس الصنف (${_replacementItems.length})'
                      : 'الأصناف البديلة المستلمة من نفس المورد (${_replacementItems.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF115E59)),
                ),
              ),
              if (isSame)
                TextButton.icon(
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                  label: const Text('تجهيز تلقائي من المرتجع', style: TextStyle(fontSize: 11.5)),
                  onPressed: _draftItems.isEmpty ? null : _populateSameItemReplacements,
                )
              else
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('+ اختيار صنف بديل', style: TextStyle(fontSize: 11.5)),
                  onPressed: () => _openAddReplacementDialog(),
                ),
            ],
          ),
          if (_replacementItems.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                isSame
                    ? 'اضغط «تجهيز تلقائي من المرتجع» لتحديد تاريخ الصلاحية الجديد للدفعة البديلة.'
                    : 'اضغط «+ اختيار صنف بديل» لاختيار الأصناف البديلة المستلمة وتاريخ صلاحيتها.',
                style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 115),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _replacementItems.length,
                separatorBuilder: (_, __) => const Divider(height: 4),
                itemBuilder: (ctx, i) {
                  final rep = _replacementItems[i];
                  return Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${rep.medicineName} • دفعة ${rep.batchNumber} • صلاحية ${_dateFmt.format(rep.expiryDate)} • كمية ${rep.unitQty} (${_fmt.format(rep.lineTotal)} $_currencyCode)',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'تعديل الصلاحية/الكمية',
                        icon: const Icon(Icons.edit_outlined, size: 16, color: Color(0xFF0284C7)),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _openAddReplacementDialog(editing: rep, editIndex: i),
                      ),
                      IconButton(
                        tooltip: 'حذف',
                        icon: const Icon(Icons.close, size: 16, color: Colors.red),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _replacementItems.removeAt(i)),
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
