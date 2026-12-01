import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../domain/entities/inventory_entity.dart';
import '../../domain/repositories/inventory_repository.dart';
import '../providers/inventory_provider.dart';

class WriteOffStockDialog extends ConsumerStatefulWidget {
  final StockSummary stock;

  const WriteOffStockDialog({
    super.key,
    required this.stock,
  });

  static Future<bool?> show(
    BuildContext context, {
    required StockSummary stock,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => WriteOffStockDialog(stock: stock),
    );
  }

  @override
  ConsumerState<WriteOffStockDialog> createState() => _WriteOffStockDialogState();
}

class _WriteOffStockDialogState extends ConsumerState<WriteOffStockDialog> {
  final _cartonsCtrl = TextEditingController(text: '0');
  final _packsCtrl = TextEditingController(text: '0');
  final _stripsCtrl = TextEditingController(text: '0');
  final _pillsCtrl = TextEditingController(text: '0');
  final _reasonCtrl = TextEditingController(text: 'منتهي الصلاحية');
  final _notesCtrl = TextEditingController();

  List<BatchEntity> _batches = [];
  BatchEntity? _selectedBatch;
  bool _isLoadingBatches = true;
  bool _isSubmitting = false;
  DateTime _writeOffDate = DateTime.now();

  static const _quickReasons = [
    'منتهي الصلاحية',
    'تالف / سوء تخزين',
    'مكسور / متسرب',
    'مسحوب من الشركة',
    'أخرى',
  ];

  @override
  void initState() {
    super.initState();
    for (final ctrl in [_cartonsCtrl, _packsCtrl, _stripsCtrl, _pillsCtrl]) {
      ctrl.addListener(_onQuantityChanged);
    }
    _loadBatches();
  }

  @override
  void dispose() {
    for (final ctrl in [_cartonsCtrl, _packsCtrl, _stripsCtrl, _pillsCtrl]) {
      ctrl.removeListener(_onQuantityChanged);
      ctrl.dispose();
    }
    _reasonCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  void _onQuantityChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadBatches() async {
    try {
      final batches = await sl<InventoryRepository>().getBatchesForMedicine(widget.stock.medicineId);
      if (!mounted) return;

      BatchEntity? initial;
      if (widget.stock.batchId != null) {
        initial = batches.where((b) => b.id == widget.stock.batchId).firstOrNull;
      }
      initial ??= batches.firstOrNull;

      setState(() {
        _batches = batches;
        _selectedBatch = initial;
        _isLoadingBatches = false;
        if (initial?.expiryDate != null && initial!.expiryDate!.isAfter(DateTime.now())) {
          // إذا كانت الدفعة غير منتهية الصلاحية بعد، نجعل السبب الافتراضي أكثر ملاءمة
          if (_reasonCtrl.text == 'منتهي الصلاحية') {
            _reasonCtrl.text = 'تالف / سوء تخزين';
          }
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoadingBatches = false;
        });
      }
    }
  }

  bool get _hasCarton => widget.stock.qtyPerCarton != null && widget.stock.qtyPerCarton! > 0;

  bool get _hasPack =>
      widget.stock.medicineType != 3 &&
      widget.stock.medicineType != 4 &&
      widget.stock.qtyPerPack != null &&
      widget.stock.qtyPerPack! > 0;

  bool get _hasStrip =>
      widget.stock.medicineType != 2 &&
      widget.stock.medicineType != 3 &&
      widget.stock.medicineType != 4 &&
      widget.stock.qtyPerStrip != null &&
      widget.stock.qtyPerStrip! > 0;

  String get _baseUnitLabel {
    switch (widget.stock.medicineType) {
      case 2:
        return 'إبرة / حقنة';
      case 3:
        return 'علبة / زجاجة';
      case 4:
        return 'حبة / قطعة';
      case 0:
      case 5:
        return widget.stock.unit.isNotEmpty ? widget.stock.unit : 'وحدة';
      default:
        return 'حبة / قرص';
    }
  }

  int get _availableQty => _selectedBatch?.quantity ?? widget.stock.totalQuantity;

  DateTime? get _selectedExpiryDate =>
      _selectedBatch != null ? _selectedBatch!.expiryDate : widget.stock.expiryDate;

  String? get _selectedBatchNumber =>
      _selectedBatch != null ? _selectedBatch!.batchNumber : widget.stock.batchNumber;

  int get _cartons => _hasCarton ? (int.tryParse(_cartonsCtrl.text.trim()) ?? 0) : 0;
  int get _packs => _hasPack ? (int.tryParse(_packsCtrl.text.trim()) ?? 0) : 0;
  int get _strips => _hasStrip ? (int.tryParse(_stripsCtrl.text.trim()) ?? 0) : 0;
  int get _pills => int.tryParse(_pillsCtrl.text.trim()) ?? 0;

  int get _totalToWriteOff => UnitConverter.toTotalPills(
        cartons: _cartons,
        packs: _packs,
        strips: _strips,
        pills: _pills,
        qtyPerCarton: widget.stock.qtyPerCarton,
        qtyPerPack: widget.stock.qtyPerPack,
        qtyPerStrip: widget.stock.qtyPerStrip,
        medicineType: widget.stock.medicineType,
      );

  void _selectFullBatch() {
    final parts = UnitConverter.decomposeQuantity(
      totalPills: _availableQty,
      qtyPerCarton: widget.stock.qtyPerCarton,
      qtyPerPack: widget.stock.qtyPerPack,
      qtyPerStrip: widget.stock.qtyPerStrip,
      medicineType: widget.stock.medicineType,
    );
    _cartonsCtrl.text = parts.cartons.toString();
    _packsCtrl.text = parts.packs.toString();
    _stripsCtrl.text = parts.strips.toString();
    _pillsCtrl.text = parts.pills.toString();
  }

  void _clearQuantities() {
    _cartonsCtrl.text = '0';
    _packsCtrl.text = '0';
    _stripsCtrl.text = '0';
    _pillsCtrl.text = '0';
  }

  Future<void> _pickWriteOffDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _writeOffDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() => _writeOffDate = picked);
    }
  }

  String _formatExpiryStatus(DateTime? expiry) {
    if (expiry == null) return 'بدون تاريخ انتهاء';
    final dateStr = DateFormat('yyyy-MM-dd').format(expiry);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expDay = DateTime(expiry.year, expiry.month, expiry.day);
    if (expDay.isBefore(today)) {
      return '$dateStr (منتهي الصلاحية)';
    }
    if (expDay.difference(today).inDays <= 90) {
      return '$dateStr (قريب الانتهاء)';
    }
    return dateStr;
  }

  Future<void> _submit() async {
    final currentUser = ref.read(authNotifierProvider).user;
    if (currentUser == null || !currentUser.can(AppPermission.editInventory)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade800,
          content: Text('عفواً، ليس لديك صلاحية (${RoleGuard.labelFor(AppPermission.editInventory)})'),
        ),
      );
      return;
    }

    final total = _totalToWriteOff;
    final reason = _reasonCtrl.text.trim();

    if (total <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Colors.orange, content: Text('الرجاء تحديد كمية صالحة للإتلاف أكبر من صفر')),
      );
      return;
    }
    if (total > _availableQty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text('الكمية المطلوب إتلافها ($total) تتجاوز المتوفر في الدفعة ($_availableQty)'),
        ),
      );
      return;
    }
    if (reason.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Colors.orange, content: Text('الرجاء إدخال سبب الإتلاف')),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    final writeOffFormatted = UnitConverter.formatQuantity(
      totalPills: total,
      qtyPerCarton: widget.stock.qtyPerCarton,
      qtyPerPack: widget.stock.qtyPerPack,
      qtyPerStrip: widget.stock.qtyPerStrip,
      medicineType: widget.stock.medicineType,
    );
    final writeOffDateStr = DateFormat('yyyy-MM-dd').format(_writeOffDate);
    final expiryStr = _selectedExpiryDate != null
        ? DateFormat('yyyy-MM-dd').format(_selectedExpiryDate!)
        : 'بدون تاريخ';
    final batchText = (_selectedBatchNumber != null && _selectedBatchNumber!.isNotEmpty)
        ? 'دفعة #$_selectedBatchNumber'
        : (_selectedBatch != null ? 'دفعة ID:${_selectedBatch!.id}' : 'FEFO');
    final extraNote = _notesCtrl.text.trim();

    final composedNotes = [
      'المُتلف: $writeOffFormatted ($total)',
      'تاريخ الإتلاف: $writeOffDateStr',
      'انتهاء الكمية: $expiryStr ($batchText)',
      if (extraNote.isNotEmpty) 'ملاحظة: $extraNote',
    ].join(' | ');

    final success = await ref.read(inventoryNotifierProvider.notifier).writeOffStock(
          medicineId: widget.stock.medicineId,
          batchId: _selectedBatch?.id ?? widget.stock.batchId,
          quantity: total,
          reason: reason,
          notes: composedNotes,
          recordedBy: currentUser.id,
        );

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (success) {
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.green.shade700,
          content: Text('تم إتلاف $writeOffFormatted بنجاح وتحديث الرصيد والقيد المحاسبي'),
        ),
      );
    } else {
      final error = ref.read(inventoryNotifierProvider).errorMessage;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: Colors.red.shade700, content: Text(error ?? 'فشل تسجيل الإتلاف')),
      );
    }
  }

  Widget _buildUnitField({
    required TextEditingController controller,
    required String label,
    required String helper,
    required IconData icon,
  }) {
    return Expanded(
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        textAlign: TextAlign.center,
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 2,
          prefixIcon: Icon(icon, size: 18),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          isDense: true,
          filled: true,
          fillColor: Colors.grey.shade50,
        ),
        onTap: () {
          if (controller.text == '0') {
            controller.selection = TextSelection(baseOffset: 0, extentOffset: controller.text.length);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = ref.watch(authNotifierProvider).user;
    final packingSummary = UnitConverter.formatPacking(
      qtyPerCarton: widget.stock.qtyPerCarton,
      qtyPerPack: widget.stock.qtyPerPack,
      qtyPerStrip: widget.stock.qtyPerStrip,
      medicineType: widget.stock.medicineType,
      fallbackUnit: widget.stock.unit,
    );
    final availableFormatted = UnitConverter.formatQuantity(
      totalPills: _availableQty,
      qtyPerCarton: widget.stock.qtyPerCarton,
      qtyPerPack: widget.stock.qtyPerPack,
      qtyPerStrip: widget.stock.qtyPerStrip,
      medicineType: widget.stock.medicineType,
    );

    final totalWriteOff = _totalToWriteOff;
    final remaining = _availableQty - totalWriteOff;
    final isExceeding = totalWriteOff > _availableQty;
    final writeOffFormatted = UnitConverter.formatQuantity(
      totalPills: totalWriteOff,
      qtyPerCarton: widget.stock.qtyPerCarton,
      qtyPerPack: widget.stock.qtyPerPack,
      qtyPerStrip: widget.stock.qtyPerStrip,
      medicineType: widget.stock.medicineType,
    );
    final remainingFormatted = remaining >= 0
        ? UnitConverter.formatQuantity(
            totalPills: remaining,
            qtyPerCarton: widget.stock.qtyPerCarton,
            qtyPerPack: widget.stock.qtyPerPack,
            qtyPerStrip: widget.stock.qtyPerStrip,
            medicineType: widget.stock.medicineType,
          )
        : 'تجاوز المتوفر';

    final unitFields = <Widget>[
      if (_hasCarton)
        _buildUnitField(
          controller: _cartonsCtrl,
          label: 'كرتون',
          helper: widget.stock.medicineType == 3 || widget.stock.medicineType == 4
              ? '${widget.stock.qtyPerCarton} $_baseUnitLabel'
              : '${widget.stock.qtyPerCarton} باكت',
          icon: Icons.all_inbox_outlined,
        ),
      if (_hasPack)
        _buildUnitField(
          controller: _packsCtrl,
          label: 'باكت',
          helper: widget.stock.medicineType == 2
              ? '${widget.stock.qtyPerPack} إبرة'
              : _hasStrip
                  ? '${widget.stock.qtyPerPack} شريط (${(widget.stock.qtyPerPack ?? 1) * (widget.stock.qtyPerStrip ?? 1)})'
                  : '${widget.stock.qtyPerPack} حبة',
          icon: Icons.inventory_2_outlined,
        ),
      if (_hasStrip)
        _buildUnitField(
          controller: _stripsCtrl,
          label: 'شريط',
          helper: '${widget.stock.qtyPerStrip} حبة',
          icon: Icons.view_module_outlined,
        ),
      _buildUnitField(
        controller: _pillsCtrl,
        label: _baseUnitLabel,
        helper: 'الوحدة الصغرى',
        icon: Icons.medication_outlined,
      ),
    ];

    final spacedUnitFields = <Widget>[];
    for (int i = 0; i < unitFields.length; i++) {
      if (i > 0) spacedUnitFields.add(const SizedBox(width: 8));
      spacedUnitFields.add(unitFields[i]);
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── العنوان والشارة ─────────────────────────────
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.delete_sweep, color: Colors.red.shade700, size: 26),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'إتلاف صنف: ${widget.stock.medicineName}',
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            packingSummary.isNotEmpty
                                ? 'التعبئة المعتمدة: $packingSummary'
                                : 'الوحدة: $_baseUnitLabel',
                            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.green.shade50,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.green.shade200),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.verified_user_outlined, size: 14, color: Colors.green.shade800),
                          const SizedBox(width: 4),
                          Text(
                            currentUser?.fullName ?? 'مصرح له',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.green.shade800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(height: 22),

                // ── 1. اختيار الدفعة وتاريخ الصلاحية ─────────────
                Text(
                  '1. الدفعة وتاريخ الصلاحية المراد الإتلاف منها',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.blueGrey.shade800),
                ),
                const SizedBox(height: 8),
                if (_isLoadingBatches)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: LinearProgressIndicator(minHeight: 3),
                  )
                else if (_batches.isNotEmpty)
                  DropdownButtonFormField<int>(
                    value: _selectedBatch?.id,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'تاريخ الانتهاء / الدفعة المتوفرة',
                      prefixIcon: const Icon(Icons.event_available, color: Colors.redAccent),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      isDense: true,
                    ),
                    items: _batches.map((b) {
                      final expLabel = _formatExpiryStatus(b.expiryDate);
                      final qtyLabel = UnitConverter.formatQuantity(
                        totalPills: b.quantity,
                        qtyPerCarton: widget.stock.qtyPerCarton,
                        qtyPerPack: widget.stock.qtyPerPack,
                        qtyPerStrip: widget.stock.qtyPerStrip,
                        medicineType: widget.stock.medicineType,
                      );
                      final batchCode = (b.batchNumber != null && b.batchNumber!.isNotEmpty)
                          ? 'تشغيلة ${b.batchNumber}'
                          : 'دفعة #${b.id}';
                      return DropdownMenuItem<int>(
                        value: b.id,
                        child: Text(
                          'انتهاء: $expLabel  •  $qtyLabel (${b.quantity})  •  $batchCode',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      );
                    }).toList(),
                    onChanged: (batchId) {
                      if (batchId == null) return;
                      final chosen = _batches.where((b) => b.id == batchId).firstOrNull;
                      if (chosen != null) {
                        setState(() {
                          _selectedBatch = chosen;
                        });
                      }
                    },
                  ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.blue.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.inventory_outlined, color: Colors.blue.shade800, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'الرصيد المتاح في هذه الدفعة: $availableFormatted ($_availableQty وحدة صغرى)',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                                color: Colors.blue.shade900,
                              ),
                            ),
                            Text(
                              'تاريخ الانتهاء المحدد: ${_formatExpiryStatus(_selectedExpiryDate)}'
                              '${(_selectedBatchNumber != null && _selectedBatchNumber!.isNotEmpty) ? '  |  تشغيلة: $_selectedBatchNumber' : ''}',
                              style: TextStyle(fontSize: 11.5, color: Colors.blueGrey.shade700),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // ── 2. تحديد الكمية حسب الوحدات ──────────────────
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '2. تحديد الكمية المراد إتلافها (بالوحدات)',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.blueGrey.shade800),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _availableQty > 0 ? _selectFullBatch : null,
                      icon: const Icon(Icons.select_all, size: 16),
                      label: const Text('تحديد كامل الدفعة', style: TextStyle(fontSize: 12)),
                    ),
                    TextButton(
                      onPressed: _clearQuantities,
                      child: const Text('تصفير', style: TextStyle(fontSize: 12, color: Colors.grey)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: spacedUnitFields,
                ),
                const SizedBox(height: 10),

                // معاينة حية لكمية الإتلاف والمتبقي
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: isExceeding
                        ? Colors.red.shade50
                        : (totalWriteOff > 0 ? Colors.amber.shade50 : Colors.grey.shade100),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isExceeding
                          ? Colors.red.shade300
                          : (totalWriteOff > 0 ? Colors.amber.shade300 : Colors.grey.shade300),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            isExceeding
                                ? Icons.error_outline
                                : (totalWriteOff > 0 ? Icons.calculate_outlined : Icons.info_outline),
                            size: 18,
                            color: isExceeding
                                ? Colors.red.shade800
                                : (totalWriteOff > 0 ? Colors.amber.shade900 : Colors.grey.shade700),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              totalWriteOff > 0
                                  ? 'المراد إتلافه: $writeOffFormatted ($totalWriteOff وحدة صغرى)'
                                  : 'أدخل عدد البواكت أو الأشرطة أو الحبات المراد إتلافها',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                                color: isExceeding ? Colors.red.shade900 : const Color(0xFF1E293B),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (totalWriteOff > 0) ...[
                        const SizedBox(height: 4),
                        Text(
                          isExceeding
                              ? 'تحذير: الكمية المدخلة تتجاوز المتوفر في الدفعة بـ ${totalWriteOff - _availableQty} وحدة!'
                              : 'الرصيد المتبقي بعد الإتلاف: $remainingFormatted ($remaining)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isExceeding ? Colors.red.shade800 : Colors.green.shade800,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // ── 3. تاريخ الإتلاف والسبب والملاحظات ───────────
                Text(
                  '3. التاريخ والسبب وتفاصيل العملية',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.blueGrey.shade800),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: _pickWriteOffDate,
                        borderRadius: BorderRadius.circular(10),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'تاريخ الإتلاف',
                            prefixIcon: const Icon(Icons.calendar_month, color: Colors.teal),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            isDense: true,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                DateFormat('yyyy-MM-dd').format(_writeOffDate),
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              const Icon(Icons.edit_calendar, size: 16, color: Colors.teal),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: 'تاريخ انتهاء الكمية',
                          prefixIcon: const Icon(Icons.event_busy, color: Colors.orange),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          isDense: true,
                          filled: true,
                          fillColor: Colors.grey.shade50,
                        ),
                        child: Text(
                          _selectedExpiryDate != null
                              ? DateFormat('yyyy-MM-dd').format(_selectedExpiryDate!)
                              : 'بدون تاريخ',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _quickReasons.map((r) {
                    final selected = _reasonCtrl.text.trim() == r;
                    return ChoiceChip(
                      label: Text(r, style: const TextStyle(fontSize: 12)),
                      selected: selected,
                      selectedColor: Colors.red.shade100,
                      onSelected: (_) {
                        setState(() {
                          _reasonCtrl.text = r == 'أخرى' ? '' : r;
                        });
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _reasonCtrl,
                  decoration: InputDecoration(
                    labelText: 'سبب الإتلاف (إلزامي)',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _notesCtrl,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: 'ملاحظات إضافية (اختياري)',
                    hintText: 'مثال: تلف أثناء النقل أو انتهاء صلاحية الرف...',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    isDense: true,
                  ),
                ),

                const SizedBox(height: 18),

                // ── الأزرار ──────────────────────────────────────
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _isSubmitting ? null : () => Navigator.pop(context, false),
                      child: const Text('إلغاء'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.red.shade700,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      ),
                      icon: _isSubmitting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.delete_forever),
                      label: Text(_isSubmitting ? 'جاري التنفيذ...' : 'تأكيد الإتلاف'),
                      onPressed: (_isSubmitting || totalWriteOff <= 0 || isExceeding) ? null : _submit,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

