import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/hardware/label_printer_service.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/utils/barcode_generator.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../inventory/domain/entities/inventory_entity.dart';
import '../../../inventory/domain/repositories/inventory_repository.dart';
import '../../../medicines/domain/entities/medicines_entity.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import 'barcode_widget.dart';

class ScanMedicineBarcodeDialog extends ConsumerStatefulWidget {
  final int medicineId;
  final String medicineName;
  final String currentBarcode;
  final double sellingPrice;
  final double? purchasePrice;
  final String? companyName;
  final String? supplierName;
  final DateTime? stockExpiryDate;
  final String? stockBatchNumber;
  final int? stockTotalQuantity;
  final Future<bool> Function(String newBarcode)? onBarcodeSaved;
  final Future<bool> Function(String newBarcode, bool forceOverride)? onBarcodeSavedWithOverride;

  const ScanMedicineBarcodeDialog({
    super.key,
    required this.medicineId,
    required this.medicineName,
    required this.currentBarcode,
    required this.sellingPrice,
    this.purchasePrice,
    this.companyName,
    this.supplierName,
    this.stockExpiryDate,
    this.stockBatchNumber,
    this.stockTotalQuantity,
    this.onBarcodeSaved,
    this.onBarcodeSavedWithOverride,
  });

  static Future<bool?> show(
    BuildContext context, {
    required int medicineId,
    required String medicineName,
    required String currentBarcode,
    required double sellingPrice,
    double? purchasePrice,
    String? companyName,
    String? supplierName,
    DateTime? stockExpiryDate,
    String? stockBatchNumber,
    int? stockTotalQuantity,
    Future<bool> Function(String newBarcode)? onBarcodeSaved,
    Future<bool> Function(String newBarcode, bool forceOverride)? onBarcodeSavedWithOverride,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => ScanMedicineBarcodeDialog(
        medicineId: medicineId,
        medicineName: medicineName,
        currentBarcode: currentBarcode,
        sellingPrice: sellingPrice,
        purchasePrice: purchasePrice,
        companyName: companyName,
        supplierName: supplierName,
        stockExpiryDate: stockExpiryDate,
        stockBatchNumber: stockBatchNumber,
        stockTotalQuantity: stockTotalQuantity,
        onBarcodeSaved: onBarcodeSaved,
        onBarcodeSavedWithOverride: onBarcodeSavedWithOverride,
      ),
    );
  }

  @override
  ConsumerState<ScanMedicineBarcodeDialog> createState() => _ScanMedicineBarcodeDialogState();
}

class _ScanMedicineBarcodeDialogState extends ConsumerState<ScanMedicineBarcodeDialog>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _barcodeCtrl;
  final FocusNode _scannerFocusNode = FocusNode();
  late final AnimationController _pulseCtrl;
  late final Animation<double> _pulseAnim;

  Timer? _debounce;
  MedicineEntity? _medicine;
  int? _availableQuantity;
  List<BatchEntity> _batches = [];
  bool _isLoadingDetails = true;

  MedicineEntity? _conflictingMedicine;
  bool _isCheckingConflict = false;
  bool _forceOverride = false;
  bool _autoSaveOnScan = true;
  bool _isSaving = false;
  bool _isPrinting = false;

  static String _cleanBarcode(String? raw) {
    final val = (raw ?? '').trim();
    if (val.isEmpty || val.startsWith('CLR-')) return '';
    return val;
  }

  String get _initialCleanBarcode => _cleanBarcode(widget.currentBarcode);

  void _onScannerFocusChanged() {
    if (_scannerFocusNode.hasFocus && _barcodeCtrl.text.isNotEmpty) {
      _barcodeCtrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _barcodeCtrl.text.length,
      );
    }
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _barcodeCtrl = TextEditingController(text: _initialCleanBarcode);
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.94, end: 1.04).animate(
      CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
    );

    _scannerFocusNode.addListener(_onScannerFocusChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scannerFocusNode.requestFocus();
      if (_barcodeCtrl.text.isNotEmpty) {
        _barcodeCtrl.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _barcodeCtrl.text.length,
        );
      }
    });

    _loadDetails();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scannerFocusNode.removeListener(_onScannerFocusChanged);
    _pulseCtrl.dispose();
    _scannerFocusNode.dispose();
    _barcodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDetails() async {
    try {
      final medFuture = sl<MedicinesRepository>().getById(widget.medicineId);
      final qtyFuture = widget.stockTotalQuantity != null
          ? Future.value(widget.stockTotalQuantity!)
          : sl<InventoryRepository>().getAvailableQuantity(widget.medicineId);
      final batchesFuture = sl<InventoryRepository>().getBatchesForMedicine(widget.medicineId);

      final results = await Future.wait([medFuture, qtyFuture, batchesFuture]);
      if (!mounted) return;
      setState(() {
        _medicine = results[0] as MedicineEntity?;
        _availableQuantity = results[1] as int;
        _batches = results[2] as List<BatchEntity>;
        _isLoadingDetails = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingDetails = false);
      }
    }
  }

  void _onBarcodeTextChanged(String val) {
    setState(() {
      _forceOverride = false;
    });
    _debounce?.cancel();
    final trimmed = val.trim();
    if (trimmed.isEmpty || trimmed == _initialCleanBarcode) {
      setState(() {
        _conflictingMedicine = null;
        _isCheckingConflict = false;
      });
      return;
    }

    setState(() => _isCheckingConflict = true);
    _debounce = Timer(const Duration(milliseconds: 220), () {
      _checkConflictNow(trimmed);
    });
  }

  Future<void> _checkConflictNow(String rawCode) async {
    final trimmed = rawCode.trim();
    if (trimmed.isEmpty) {
      if (mounted) {
        setState(() {
          _conflictingMedicine = null;
          _isCheckingConflict = false;
        });
      }
      return;
    }
    try {
      final found = await sl<MedicinesRepository>().getByBarcode(trimmed);
      if (!mounted) return;
      if (trimmed != _barcodeCtrl.text.trim()) return;
      setState(() {
        _conflictingMedicine = (found != null && found.id != widget.medicineId) ? found : null;
        _isCheckingConflict = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _isCheckingConflict = false);
      }
    }
  }

  Future<void> _onScannerSubmitted(String rawValue) async {
    final trimmed = rawValue.trim();
    _barcodeCtrl.text = trimmed;
    await _checkConflictNow(trimmed);
    if (!mounted) return;

    final user = ref.read(authNotifierProvider).user;
    final canEdit = user != null && user.can(AppPermission.editMedicineData);
    if (!canEdit) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade800,
          content: Text('ليس لديك صلاحية (${RoleGuard.labelFor(AppPermission.editMedicineData)}) لحفظ الباركود'),
        ),
      );
      return;
    }

    if (_autoSaveOnScan && trimmed.isNotEmpty && _conflictingMedicine == null) {
      await _saveBarcode();
    } else if (_conflictingMedicine != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.orange.shade800,
          content: Text(
            'تنبيه: هذا الباركود مرتبط مسبقاً بصنف "${_conflictingMedicine!.nameAr}". '
            'اختر فك الربط وتجاوزه إذا كنت متأكداً.',
          ),
        ),
      );
    }
  }

  Future<void> _saveBarcode({bool allowEmptyClear = false}) async {
    if (_isSaving) return;

    final user = ref.read(authNotifierProvider).user;
    if (user == null || !user.can(AppPermission.editMedicineData)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade800,
          content: Text('عفواً، ليس لديك صلاحية (${RoleGuard.labelFor(AppPermission.editMedicineData)})'),
        ),
      );
      return;
    }

    final canOverride = user.role == AppRole.owner ||
        user.role == AppRole.manager ||
        user.can(AppPermission.editInventory);

    final newCode = allowEmptyClear ? '' : _barcodeCtrl.text.trim();
    if (!allowEmptyClear && newCode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.orange,
          content: Text('الرجاء قراءة باركود الشركة بالقارئ أو إدخاله أولاً'),
        ),
      );
      _scannerFocusNode.requestFocus();
      return;
    }

    setState(() => _isSaving = true);
    try {
      if (newCode.isNotEmpty) {
        await _checkConflictNow(newCode);
      }
      if (!mounted) return;

      if (_conflictingMedicine != null && !_forceOverride) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: Text(
              'هذا الباركود مستخدم لصنف آخر (${_conflictingMedicine!.nameAr}). '
              'فعّل خيار فك الربط أولاً أو امسح باركوداً آخر.',
            ),
          ),
        );
        return;
      }

      if (_conflictingMedicine != null && _forceOverride && !canOverride) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade800,
            content: const Text('فك ارتباط باركود صنف آخر يتطلب صلاحية مدير أو تعديل المخزون.'),
          ),
        );
        return;
      }

      bool ok = false;
      if (widget.onBarcodeSavedWithOverride != null) {
        ok = await widget.onBarcodeSavedWithOverride!(newCode, _forceOverride);
      } else if (newCode.isEmpty || (_forceOverride && _conflictingMedicine != null)) {
        ok = await sl<MedicinesRepository>().updateBarcode(
          widget.medicineId,
          newCode,
          forceOverride: _forceOverride,
        );
        if (ok && newCode.isNotEmpty && widget.onBarcodeSaved != null) {
          await widget.onBarcodeSaved!(newCode);
        }
      } else if (widget.onBarcodeSaved != null) {
        ok = await widget.onBarcodeSaved!(newCode);
      } else {
        ok = await sl<MedicinesRepository>().updateBarcode(
          widget.medicineId,
          newCode,
          forceOverride: _forceOverride,
        );
      }

      if (!mounted) return;
      setState(() => _isSaving = false);

      if (ok) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade700,
            content: Text(
              newCode.isEmpty
                  ? 'تم مسح باركود "${widget.medicineName}" بنجاح'
                  : 'تم اعتماد باركود الشركة ($newCode) لصنف "${widget.medicineName}" — جاهز للبيع المباشر',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Colors.red,
            content: Text('تعذر حفظ الباركود، تأكد من عدم تعارضه مع صنف آخر'),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: Colors.red.shade700, content: Text('خطأ أثناء الحفظ: $e')),
      );
    }
  }

  Future<void> _printOptionalLabel() async {
    final code = _barcodeCtrl.text.trim();
    if (code.isEmpty || _isPrinting) return;

    setState(() => _isPrinting = true);
    try {
      await LabelPrinterService.printMedicineLabel(
        medicineName: widget.medicineName,
        barcodeValue: code,
        price: widget.sellingPrice,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: Colors.red, content: Text('فشل طباعة الملصق: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  String _medicineTypeLabel(int type) {
    switch (type) {
      case 1:
        return 'حبوب وأقراص';
      case 2:
        return 'إبر وحقن';
      case 3:
        return 'علب وزجاج ومغذيات';
      case 4:
        return 'فراشات وشرنجات';
      case 5:
        return 'مراهم وأخرى';
      default:
        return 'صنف موحد';
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authNotifierProvider).user;
    final canEditBarcode = user != null && user.can(AppPermission.editMedicineData);
    final canViewProfits = user != null && user.can(AppPermission.viewProfits);
    final canPrint = user != null && (user.can(AppPermission.printReports) || canEditBarcode);
    final canOverrideConflict = user != null &&
        (user.role == AppRole.owner ||
            user.role == AppRole.manager ||
            user.can(AppPermission.editInventory));

    final previewBarcode = _barcodeCtrl.text.trim();
    final med = _medicine;
    final resolvedCompany = (med?.companyName?.isNotEmpty == true)
        ? med!.companyName!
        : (widget.companyName ?? '');
    final resolvedSupplier = (med?.supplierName?.isNotEmpty == true)
        ? med!.supplierName!
        : (widget.supplierName ?? '');

    final pricing = med != null
        ? UnitConverter.resolvePricing(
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
          )
        : null;

    final packingText = med != null
        ? UnitConverter.formatPacking(
            qtyPerCarton: med.qtyPerCarton,
            qtyPerPack: med.qtyPerPack,
            qtyPerStrip: med.qtyPerStrip,
            medicineType: med.medicineType,
            fallbackUnit: med.unit,
          )
        : '';

    final qtyText = (med != null && _availableQuantity != null)
        ? UnitConverter.formatQuantity(
            totalPills: _availableQuantity!,
            qtyPerCarton: med.qtyPerCarton,
            qtyPerPack: med.qtyPerPack,
            qtyPerStrip: med.qtyPerStrip,
            medicineType: med.medicineType,
          )
        : (_availableQuantity != null ? '$_availableQuantity' : '...');

    final nearestExpiry = widget.stockExpiryDate ?? _batches.where((b) => b.expiryDate != null).firstOrNull?.expiryDate;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 650),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── رأس الحوار وشارة الصلاحيات ─────────────────
                Row(
                  children: [
                    ScaleTransition(
                      scale: _scannerFocusNode.hasFocus ? _pulseAnim : const AlwaysStoppedAnimation(1.0),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _scannerFocusNode.hasFocus ? Colors.teal.shade50 : Colors.blueGrey.shade50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _scannerFocusNode.hasFocus ? Colors.teal.shade300 : Colors.grey.shade300,
                          ),
                        ),
                        child: Icon(
                          Icons.qr_code_scanner,
                          color: _scannerFocusNode.hasFocus ? Colors.teal.shade700 : Colors.blueGrey.shade700,
                          size: 26,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'قارئ وربط باركود الشركة',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.medicineName,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.teal.shade800,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: canEditBarcode ? Colors.green.shade50 : Colors.red.shade50,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: canEditBarcode ? Colors.green.shade200 : Colors.red.shade200,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            canEditBarcode ? Icons.verified_user_outlined : Icons.lock_outline,
                            size: 14,
                            color: canEditBarcode ? Colors.green.shade800 : Colors.red.shade800,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            canEditBarcode
                                ? 'صلاحية تعديل الباركود (${user.fullName})'
                                : 'عرض فقط (بدون صلاحية تعديل)',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: canEditBarcode ? Colors.green.shade800 : Colors.red.shade800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(height: 22),

                // ── شريط حالة الاتصال بالماسح الضوئي ──────────────
                InkWell(
                  onTap: () => _scannerFocusNode.requestFocus(),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _scannerFocusNode.hasFocus ? Colors.teal.shade50 : Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _scannerFocusNode.hasFocus ? Colors.teal.shade300 : Colors.orange.shade300,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _scannerFocusNode.hasFocus ? Icons.usb_rounded : Icons.touch_app_outlined,
                          color: _scannerFocusNode.hasFocus ? Colors.teal.shade800 : Colors.orange.shade800,
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _scannerFocusNode.hasFocus
                                    ? 'جهاز القارئ متصل وجاهز للاستقبال (امسح علبة الشركة الآن)'
                                    : 'انقر هنا أو داخل حقل الباركود لتنشيط الاستقبال من جهاز القارئ',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                  color: _scannerFocusNode.hasFocus
                                      ? Colors.teal.shade900
                                      : Colors.orange.shade900,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'يُعتمد باركود الشركة كباركود أساسي للعلاج، وبمجرد قراءته في نقطة البيع يظهر الصنف تلقائياً دون طباعة ملصق جديد.',
                                style: TextStyle(fontSize: 11.5, color: Colors.blueGrey.shade700),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),

                // ── حقل الباركود وأزرار القارئ ────────────────────
                TextField(
                  controller: _barcodeCtrl,
                  focusNode: _scannerFocusNode,
                  enabled: canEditBarcode && !_isSaving,
                  autofocus: true,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.0,
                  ),
                  decoration: InputDecoration(
                    labelText: 'الباركود الأساسي للعلاج (باركود الشركة / أو الماسح)',
                    hintText: 'وجّه القارئ إلى باركود علبة الدواء...',
                    prefixIcon: const Icon(Icons.qr_code_2),
                    suffixIcon: _isCheckingConflict
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : (_barcodeCtrl.text.isNotEmpty && canEditBarcode
                            ? IconButton(
                                tooltip: 'تفريغ لقراءة جديدة',
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  _barcodeCtrl.clear();
                                  _onBarcodeTextChanged('');
                                  _scannerFocusNode.requestFocus();
                                },
                              )
                            : null),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    filled: true,
                    fillColor: Colors.grey.shade50,
                  ),
                  onChanged: _onBarcodeTextChanged,
                  onSubmitted: _onScannerSubmitted,
                ),

                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (canEditBarcode)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.qr_code_scanner, size: 16),
                        label: const Text('تفريغ لقراءة جديدة', style: TextStyle(fontSize: 12)),
                        onPressed: () {
                          _barcodeCtrl.clear();
                          _onBarcodeTextChanged('');
                          _scannerFocusNode.requestFocus();
                        },
                      ),
                    if (canEditBarcode && _initialCleanBarcode.isNotEmpty)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.restore, size: 16),
                        label: const Text('استعادة الحالي', style: TextStyle(fontSize: 12)),
                        onPressed: () {
                          _barcodeCtrl.text = _initialCleanBarcode;
                          _onBarcodeTextChanged(_initialCleanBarcode);
                          _scannerFocusNode.requestFocus();
                        },
                      ),
                    if (canEditBarcode)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.auto_fix_high, size: 16),
                        label: const Text('توليد باركود داخلي', style: TextStyle(fontSize: 12)),
                        onPressed: () {
                          final generated = BarcodeGenerator.generate(
                            companyId: med?.companyId,
                            categoryId: med?.categoryId,
                          );
                          _barcodeCtrl.text = generated;
                          _onBarcodeTextChanged(generated);
                          _scannerFocusNode.requestFocus();
                        },
                      ),
                    if (canEditBarcode && _initialCleanBarcode.isNotEmpty)
                      TextButton.icon(
                        icon: const Icon(Icons.link_off, size: 16, color: Colors.red),
                        label: const Text(
                          'إزالة الباركود',
                          style: TextStyle(fontSize: 12, color: Colors.red),
                        ),
                        onPressed: () => _saveBarcode(allowEmptyClear: true),
                      ),
                  ],
                ),

                if (canEditBarcode)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _autoSaveOnScan,
                    onChanged: (v) {
                      setState(() => _autoSaveOnScan = v ?? true);
                      _scannerFocusNode.requestFocus();
                    },
                    title: const Text(
                      'حفظ واعتماد الباركود تلقائياً فور مسحه بجهاز القارئ (Enter)',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                    ),
                  ),

                // ── بطاقة تحذير التعارض إن وُجد ──────────────────
                if (_conflictingMedicine != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.red.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.warning_amber_rounded, color: Colors.red.shade800),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'هذا الباركود مرتبط مسبقاً بصنف: "${_conflictingMedicine!.nameAr}" '
                                '(رقم ${_conflictingMedicine!.id})',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                  color: Colors.red.shade900,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (canOverrideConflict)
                          SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            activeColor: Colors.red.shade700,
                            value: _forceOverride,
                            onChanged: (v) => setState(() => _forceOverride = v),
                            title: Text(
                              'فك ارتباط الباركود عن "${_conflictingMedicine!.nameAr}" واعتماده لهذا الصنف',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          )
                        else
                          Text(
                            'لتجاوز هذا التعارض وفك ربط الصنف الآخر يلزم صلاحية مدير أو تعديل المخزون.',
                            style: TextStyle(fontSize: 11.5, color: Colors.red.shade800),
                          ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 14),

                // ── تفاصيل العلاج والأسعار والمخزون ────────────────
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: _isLoadingDetails
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: LinearProgressIndicator(minHeight: 3),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.medication_liquid_outlined, size: 18, color: Colors.indigo.shade700),
                                const SizedBox(width: 6),
                                const Text(
                                  'تفاصيل الصنف والتسعير والمخزون',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                _InfoChip(
                                  label: 'الباركود المحفوظ',
                                  value: _initialCleanBarcode.isNotEmpty ? _initialCleanBarcode : 'غير محدد بعد',
                                  color: _initialCleanBarcode.isNotEmpty ? Colors.teal : Colors.orange,
                                ),
                                if (med != null && med.sku.isNotEmpty)
                                  _InfoChip(label: 'SKU', value: med.sku, color: Colors.blueGrey),
                                if (med != null)
                                  _InfoChip(
                                    label: 'التصنيف',
                                    value: _medicineTypeLabel(med.medicineType),
                                    color: Colors.indigo,
                                  ),
                                if (packingText.isNotEmpty)
                                  _InfoChip(label: 'التعبئة', value: packingText, color: Colors.purple),
                                if (resolvedCompany.isNotEmpty)
                                  _InfoChip(label: 'الشركة', value: resolvedCompany, color: Colors.blue),
                                if (resolvedSupplier.isNotEmpty)
                                  _InfoChip(label: 'المورد', value: resolvedSupplier, color: Colors.cyan),
                                _InfoChip(
                                  label: 'المتوفر',
                                  value: '$qtyText (${_availableQuantity ?? 0})',
                                  color: (_availableQuantity ?? 0) > 0 ? Colors.green : Colors.red,
                                ),
                                if (nearestExpiry != null)
                                  _InfoChip(
                                    label: 'انتهاء الصلاحية',
                                    value: DateFormat('yyyy-MM-dd').format(nearestExpiry),
                                    color: nearestExpiry.isBefore(DateTime.now()) ? Colors.red : Colors.amber.shade900,
                                  ),
                                if (widget.stockBatchNumber != null && widget.stockBatchNumber!.isNotEmpty)
                                  _InfoChip(
                                    label: 'رقم الدفعة',
                                    value: widget.stockBatchNumber!,
                                    color: Colors.blueGrey,
                                  ),
                              ],
                            ),
                            if (med != null &&
                                ((med.nameEn != null && med.nameEn!.isNotEmpty) ||
                                    (med.nameScientific != null && med.nameScientific!.isNotEmpty))) ...[
                              const SizedBox(height: 8),
                              Text(
                                [
                                  if (med.nameEn != null && med.nameEn!.isNotEmpty) 'الاسم الإنجليزي: ${med.nameEn}',
                                  if (med.nameScientific != null && med.nameScientific!.isNotEmpty)
                                    'العلمي: ${med.nameScientific}',
                                ].join('  |  '),
                                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade700),
                              ),
                            ],
                            const SizedBox(height: 8),
                            if (pricing != null)
                              Wrap(
                                spacing: 10,
                                runSpacing: 6,
                                children: [
                                  _PriceTag(
                                    label: med!.medicineType == 3
                                        ? 'بيع العلبة'
                                        : (med.medicineType == 2 ? 'بيع الإبرة' : 'بيع الحبة'),
                                    price: pricing.unitSell,
                                    color: Colors.green.shade800,
                                  ),
                                  if (pricing.stripSell != null)
                                    _PriceTag(
                                      label: 'بيع الشريط',
                                      price: pricing.stripSell!,
                                      color: Colors.teal.shade800,
                                    ),
                                  if (pricing.packSell != null)
                                    _PriceTag(
                                      label: 'بيع الباكت',
                                      price: pricing.packSell!,
                                      color: Colors.blue.shade800,
                                    ),
                                  if (pricing.cartonSell != null)
                                    _PriceTag(
                                      label: 'بيع الكرتون',
                                      price: pricing.cartonSell!,
                                      color: Colors.indigo.shade800,
                                    ),
                                  if (canViewProfits)
                                    _PriceTag(
                                      label: 'شراء الباكت / الأساسية',
                                      price: pricing.packPurchase ?? pricing.unitPurchase,
                                      color: Colors.blueGrey.shade700,
                                    ),
                                ],
                              )
                            else
                              _PriceTag(
                                label: 'سعر البيع',
                                price: widget.sellingPrice,
                                color: Colors.green.shade800,
                              ),
                          ],
                        ),
                ),

                const SizedBox(height: 14),

                // ── معاينة ملصق الباركود ──────────────────────────
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: previewBarcode.isNotEmpty
                      ? Center(
                          child: BarcodeLabelPreview(
                            barcodeValue: previewBarcode,
                            medicineName: widget.medicineName,
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Column(
                            children: [
                              Icon(Icons.qr_code_2_outlined, size: 36, color: Colors.grey.shade400),
                              const SizedBox(height: 6),
                              Text(
                                'لا يوجد باركود محدد حالياً — امسح باركود الشركة بالقارئ لمعاينته هنا',
                                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                ),

                const SizedBox(height: 18),

                // ── أزرار الإجراءات السفلية (بدون Spacer داخل OverflowBar) ──
                Row(
                  children: [
                    if (canPrint)
                      OutlinedButton.icon(
                        icon: _isPrinting
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.print_outlined, size: 18),
                        label: const Text('طباعة ملصق (اختياري)'),
                        onPressed: (previewBarcode.isEmpty || _isPrinting) ? null : _printOptionalLabel,
                      ),
                    const Spacer(),
                    TextButton(
                      onPressed: _isSaving ? null : () => Navigator.pop(context, false),
                      child: const Text('إغلاق'),
                    ),
                    const SizedBox(width: 8),
                    if (canEditBarcode)
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF0F766E),
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        ),
                        icon: _isSaving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.save_outlined),
                        label: Text(_isSaving ? 'جاري الحفظ...' : 'اعتماد وحفظ الباركود'),
                        onPressed: _isSaving ? null : () => _saveBarcode(),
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

class _InfoChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _InfoChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text(
        '$label: $value',
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

class _PriceTag extends StatelessWidget {
  final String label;
  final double price;
  final Color color;

  const _PriceTag({
    required this.label,
    required this.price,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        '$label: ${UnitConverter.formatPrice(price)} ر.ي',
        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }
}
