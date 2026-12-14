import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../../../medicines/presentation/providers/medicines_provider.dart';
import '../../../medicines/domain/entities/medicines_entity.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../barcode/presentation/widgets/scan_medicine_barcode_dialog.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../../core/services/onyx_treasury_guard.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../providers/inventory_provider.dart';

class ReceiveStockDialog extends ConsumerStatefulWidget {
  final int? initialMedicineId;

  const ReceiveStockDialog({super.key, this.initialMedicineId});

  @override
  ConsumerState<ReceiveStockDialog> createState() => _ReceiveStockDialogState();
}

class _ReceiveStockDialogState extends ConsumerState<ReceiveStockDialog> {
  MedicineEntity? _selectedMedicine;
  final _searchController = TextEditingController();

  // نوع الدواء: 1: حبوب، 2: إبر، 3: زجاجي/سوائل، 0: أخرى
  int _medicineType = 1;

  // وحدات التعبئة والكميات
  final _cartonsController = TextEditingController(text: '0');
  final _packsPerCartonController = TextEditingController(text: '48');
  final _directPacksController = TextEditingController(text: '0');
  final _stripsPerPackController = TextEditingController(text: '2');
  final _pillsPerStripController = TextEditingController(text: '10');

  // الأسعار
  final _packPurchasePriceController = TextEditingController();
  final _packSellingPriceController = TextEditingController();
  final _stripPurchasePriceController = TextEditingController();
  final _stripSellingPriceController = TextEditingController();
  final _unitPurchasePriceController = TextEditingController();
  final _unitSellingPriceController = TextEditingController();

  // بيانات الدفعة وطريقة التمويل المحاسبية (أونكس)
  final _batchNumberController = TextEditingController();
  DateTime? _expiryDate;
  String _fundingSource = 'owner_capital'; // 'owner_capital' | 'cash_drawer' | 'supplier_credit'

  // الحسابات المحسوبة
  int _calculatedTotalPacks = 0;
  int _calculatedTotalStrips = 0;
  int _calculatedTotalPills = 0;

  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    if (widget.initialMedicineId != null) {
      _loadInitialMedicine(widget.initialMedicineId!);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _cartonsController.dispose();
    _packsPerCartonController.dispose();
    _directPacksController.dispose();
    _stripsPerPackController.dispose();
    _pillsPerStripController.dispose();
    _packPurchasePriceController.dispose();
    _packSellingPriceController.dispose();
    _stripPurchasePriceController.dispose();
    _stripSellingPriceController.dispose();
    _unitPurchasePriceController.dispose();
    _unitSellingPriceController.dispose();
    _batchNumberController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialMedicine(int id) async {
    final list = ref.read(medicinesNotifierProvider).items;
    final med = list.where((m) => m.id == id).firstOrNull;
    if (med != null) {
      _selectMedicine(med);
    }
  }

  void _selectMedicine(MedicineEntity med) {
    final safeType = (med.medicineType >= 0 && med.medicineType <= 3) ? med.medicineType : 0;
    final pricing = UnitConverter.resolvePricing(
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

    setState(() {
      _selectedMedicine = med;
      _medicineType = safeType;

      _stripsPerPackController.text = pricing.qtyPerPack.toString();
      _pillsPerStripController.text = pricing.qtyPerStrip.toString();
      if (pricing.qtyPerCarton > 0) {
        _packsPerCartonController.text = pricing.qtyPerCarton.toString();
      } else {
        _packsPerCartonController.text = _medicineType == 3 ? '12' : '48';
      }

      _packSellingPriceController.text =
          UnitConverter.formatPrice(pricing.packSell ?? pricing.unitSell);
      _packPurchasePriceController.text =
          UnitConverter.formatPrice(pricing.packPurchase ?? pricing.unitPurchase);
      _stripSellingPriceController.text =
          UnitConverter.formatPrice(pricing.stripSell ?? pricing.unitSell);
      _stripPurchasePriceController.text =
          UnitConverter.formatPrice(pricing.stripPurchase ?? pricing.unitPurchase);
      _unitSellingPriceController.text = UnitConverter.formatPrice(pricing.unitSell);
      _unitPurchasePriceController.text = UnitConverter.formatPrice(pricing.unitPurchase);

      _recalculateQuantities();
    });
  }

  void _recalculateQuantities() {
    final cartons = int.tryParse(_cartonsController.text) ?? 0;
    final packsPerCarton = int.tryParse(_packsPerCartonController.text) ?? 1;
    final directPacks = int.tryParse(_directPacksController.text) ?? 0;

    final totalPacks = (cartons * packsPerCarton) + directPacks;

    final stripsPerPack = (_medicineType == 1 || _medicineType == 2)
        ? (int.tryParse(_stripsPerPackController.text) ?? 1)
        : 1;
    final pillsPerStrip = _medicineType == 1
        ? (int.tryParse(_pillsPerStripController.text) ?? 1)
        : 1;

    final totalStrips = _medicineType == 1 ? totalPacks * stripsPerPack : 0;
    final totalPills = totalPacks * stripsPerPack * pillsPerStrip;

    setState(() {
      _calculatedTotalPacks = totalPacks;
      _calculatedTotalStrips = totalStrips;
      _calculatedTotalPills = totalPills;
    });
  }

  void _recalculatePricesFromPack() {
    final packSell = double.tryParse(_packSellingPriceController.text) ?? 0;
    final packPurch = double.tryParse(_packPurchasePriceController.text) ?? (packSell * 0.8);

    final stripsPerPack = (_medicineType == 1 || _medicineType == 2)
        ? ((int.tryParse(_stripsPerPackController.text) ?? 1) > 0
            ? int.tryParse(_stripsPerPackController.text)!
            : 1)
        : 1;
    final pillsPerStrip = _medicineType == 1
        ? ((int.tryParse(_pillsPerStripController.text) ?? 1) > 0
            ? int.tryParse(_pillsPerStripController.text)!
            : 1)
        : 1;

    final stripSell = _medicineType == 1 ? (packSell / stripsPerPack) : packSell;
    final stripPurch = _medicineType == 1 ? (packPurch / stripsPerPack) : packPurch;

    final unitSell = packSell / (stripsPerPack * pillsPerStrip);
    final unitPurch = packPurch / (stripsPerPack * pillsPerStrip);

    _stripSellingPriceController.text = UnitConverter.formatPrice(stripSell);
    _stripPurchasePriceController.text = UnitConverter.formatPrice(stripPurch);
    _unitSellingPriceController.text = UnitConverter.formatPrice(unitSell);
    _unitPurchasePriceController.text = UnitConverter.formatPrice(unitPurch);
  }

  Future<void> _saveStock() async {
    if (_selectedMedicine == null) {
      setState(() => _errorMessage = 'يرجى اختيار الدواء أولاً');
      return;
    }

    if (_calculatedTotalPills <= 0 && _calculatedTotalPacks <= 0) {
      setState(() => _errorMessage = 'يرجى إدخال كمية صحيحة (كراتين أو بواكت)');
      return;
    }

    if (_expiryDate == null) {
      setState(() => _errorMessage = 'يرجى إدخال تاريخ الصلاحية');
      return;
    }

    final unitPurchPrice = double.tryParse(_unitPurchasePriceController.text) ??
        (double.tryParse(_packPurchasePriceController.text) ?? 0);
    final unitSellPrice = double.tryParse(_unitSellingPriceController.text) ??
        _selectedMedicine!.sellingPrice;
    final totalBaseQuantity = _calculatedTotalPills > 0 ? _calculatedTotalPills : _calculatedTotalPacks;
    final totalPurchaseCost = unitPurchPrice * totalBaseQuantity;

    String effectiveFunding = _fundingSource;
    double? effectivePaidAmount;

    // حماية الخزينة (أونكس): إذا اختار الدفع النقدي من درج الصيدلية وكان المبلغ أعلى من رصيد الدرج الفعلي
    if (_fundingSource == 'cash_drawer' && totalPurchaseCost > 0) {
      final userId = ref.read(authNotifierProvider).user?.id ?? 1;
      final resolution = await OnyxTreasuryGuard.guardCashOutflow(
        context,
        requestedCash: totalPurchaseCost,
        operationTitle: 'توريد مخزون نقدي (${_selectedMedicine!.nameAr})',
        partyName: _selectedMedicine!.supplierName ?? 'المورد',
        canDeferRemainderAsDebt: true,
        canConvertFullToCredit: true,
        userId: userId,
      );
      if (!resolution.approved || !mounted) return;
      effectivePaidAmount = resolution.finalPaidAmount;
      if (effectivePaidAmount <= 0) {
        effectiveFunding = 'supplier_credit';
      }
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final ok = await ref.read(inventoryNotifierProvider.notifier).receiveStock(
            medicineId: _selectedMedicine!.id,
            batchNumber: _batchNumberController.text.trim().isEmpty ? null : _batchNumberController.text.trim(),
            expiryDate: _expiryDate,
            quantity: totalBaseQuantity,
            purchasePrice: unitPurchPrice,
            fundingSource: effectiveFunding,
            paidAmount: effectivePaidAmount,
          );

      // تحديث أسعار وتعبئة الدواء بشكل متطابق تماماً
      final packsPerCarton = int.tryParse(_packsPerCartonController.text);
      final qtyPerPack = (_medicineType == 1 || _medicineType == 2)
          ? (int.tryParse(_stripsPerPackController.text) ?? 1)
          : 1;
      final qtyPerStrip = _medicineType == 1
          ? (int.tryParse(_pillsPerStripController.text) ?? 1)
          : 1;
      final packSell = double.tryParse(_packSellingPriceController.text);
      final packPurch = double.tryParse(_packPurchasePriceController.text);
      final stripSell = _medicineType == 1 ? double.tryParse(_stripSellingPriceController.text) : null;
      final stripPurch = _medicineType == 1 ? double.tryParse(_stripPurchasePriceController.text) : null;

      final effectiveUnit = _medicineType == 2
          ? 'حبة (إبرة)'
          : (_medicineType == 3
              ? 'علبة'
              : (_medicineType == 1 ? 'حبة' : _selectedMedicine!.unit));

      final existing = _selectedMedicine!;
      final updatedMed = MedicineEntity(
        id: existing.id,
        nameAr: existing.nameAr,
        nameEn: existing.nameEn,
        nameScientific: existing.nameScientific,
        categoryId: existing.categoryId,
        categoryName: existing.categoryName,
        companyId: existing.companyId,
        companyName: existing.companyName,
        supplierId: existing.supplierId,
        supplierName: existing.supplierName,
        sku: existing.sku,
        barcode: existing.barcode,
        unit: effectiveUnit,
        purchasePrice: unitPurchPrice,
        sellingPrice: unitSellPrice,
        qtyPerPack: qtyPerPack,
        qtyPerStrip: qtyPerStrip,
        qtyPerCarton: (packsPerCarton != null && packsPerCarton > 0) ? packsPerCarton : existing.qtyPerCarton,
        packPurchasePrice: (_medicineType == 1 || _medicineType == 2) ? packPurch : null,
        packSellingPrice: (_medicineType == 1 || _medicineType == 2) ? packSell : null,
        stripPurchasePrice: stripPurch,
        stripSellingPrice: stripSell,
        cartonPurchasePrice: (_medicineType == 3 && packsPerCarton != null && packsPerCarton > 0)
            ? unitPurchPrice * packsPerCarton
            : existing.cartonPurchasePrice,
        cartonSellingPrice: (_medicineType == 3 && packsPerCarton != null && packsPerCarton > 0)
            ? unitSellPrice * packsPerCarton
            : existing.cartonSellingPrice,
        reorderLevel: existing.reorderLevel,
        isActive: existing.isActive,
        reserveField1: existing.reserveField1,
        reserveField2: existing.reserveField2,
        reserveField3: existing.reserveField3,
        medicineType: _medicineType,
      );
      await ref.read(medicinesNotifierProvider.notifier).updateMedicine(updatedMed);

      if (ok && mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تمت إضافة ${_selectedMedicine!.nameAr} إلى مخزون الصيدلية بنجاح ✓'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      setState(() {
        _isSaving = false;
        _errorMessage = 'حدث خطأ أثناء الحفظ: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final allMedicines = ref.watch(medicinesNotifierProvider).items;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        insetPadding: const EdgeInsets.all(20),
        child: Container(
          width: 750,
          constraints: const BoxConstraints(maxHeight: 700),
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // العنوان
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.add_business, color: Colors.green, size: 28),
                  ),
                  const SizedBox(width: 12),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'إضافة دواء إلى مخزون الصيدلية',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        'حدد الدواء والكميات والتعبئة (كرتون -> باكت -> شريط -> حبة)',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ],
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 24),

              Expanded(
                child: ListView(
                  children: [
                    // 1. اختيار الدواء
                    if (_selectedMedicine == null) ...[
                      const Text('1. ابحث عن الدواء في دليل أدوية السوق:', style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _searchController,
                        decoration: InputDecoration(
                          hintText: 'اكتب اسم الدواء بالعربي أو الإنجليزي أو الباركود...',
                          prefixIcon: const Icon(Icons.search, color: Colors.blue),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          filled: true,
                          fillColor: Colors.grey.shade50,
                        ),
                        onChanged: (val) {
                          ref.read(medicinesNotifierProvider.notifier).search(val);
                        },
                      ),
                      const SizedBox(height: 8),
                      Container(
                        height: 180,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: ListView.separated(
                          itemCount: allMedicines.take(30).length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final med = allMedicines[index];
                            return ListTile(
                              dense: true,
                              title: Text(med.nameAr, style: const TextStyle(fontWeight: FontWeight.bold)),
                              subtitle: Text('${med.nameEn ?? ""} | ${med.nameScientific ?? ""} | الباركود: ${med.barcode}'),
                              trailing: FilledButton.tonal(
                                onPressed: () => _selectMedicine(med),
                                child: const Text('اختيار'),
                              ),
                            );
                          },
                        ),
                      ),
                    ] else ...[
                      // بطاقة الدواء المختار
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.blue.shade50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.blue.shade200),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.medication, color: Colors.blue, size: 32),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _selectedMedicine!.nameAr,
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    '${_selectedMedicine!.nameEn ?? ""} | علمي: ${_selectedMedicine!.nameScientific ?? ""} | باركود: ${(_selectedMedicine!.barcode.isEmpty || _selectedMedicine!.barcode.startsWith('CLR-')) ? 'غير محدد' : _selectedMedicine!.barcode}',
                                    style: TextStyle(fontSize: 12, color: Colors.blue.shade900),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.qr_code_scanner, color: Color(0xFF2563EB)),
                              tooltip: 'قراءة ومسح باركود الشركة بالقارئ',
                              onPressed: () async {
                                final med = _selectedMedicine!;
                                final pricing = UnitConverter.resolvePricing(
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
                                await ScanMedicineBarcodeDialog.show(
                                  context,
                                  medicineId: med.id,
                                  medicineName: med.nameAr,
                                  currentBarcode: med.barcode,
                                  sellingPrice: pricing.packSell ?? pricing.unitSell,
                                  purchasePrice: pricing.packPurchase ?? pricing.unitPurchase,
                                  companyName: med.companyName,
                                  supplierName: med.supplierName,
                                  onBarcodeSavedWithOverride: (newBarcode, forceOverride) async {
                                    final medRepo = sl<MedicinesRepository>();
                                    final ok = await medRepo.updateBarcode(
                                      med.id,
                                      newBarcode,
                                      forceOverride: forceOverride,
                                    );
                                    if (ok) {
                                      final refreshed = await medRepo.getById(med.id);
                                      if (mounted && refreshed != null) {
                                        setState(() {
                                          _selectedMedicine = refreshed;
                                        });
                                      }
                                      await ref.read(medicinesNotifierProvider.notifier).loadAll();
                                      return true;
                                    }
                                    return false;
                                  },
                                );
                              },
                            ),
                            const SizedBox(width: 4),
                            TextButton.icon(
                              icon: const Icon(Icons.change_circle_outlined),
                              label: const Text('تغيير'),
                              onPressed: () => setState(() => _selectedMedicine = null),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 16),

                    // 2. نوع الدواء
                    const Text('2. تصنيف وشكل الدواء:', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 1, label: Text('حبوب وأقراص'), icon: Icon(Icons.circle_outlined)),
                        ButtonSegment(value: 2, label: Text('إبر وحقن'), icon: Icon(Icons.colorize_outlined)),
                        ButtonSegment(value: 3, label: Text('زجاجي وسوائل'), icon: Icon(Icons.water_drop_outlined)),
                        ButtonSegment(value: 0, label: Text('مراهم وأخرى'), icon: Icon(Icons.medical_services_outlined)),
                      ],
                      selected: {_medicineType},
                      onSelectionChanged: (newSet) {
                        setState(() {
                          _medicineType = newSet.first;
                          if (_medicineType == 2) {
                            if ((int.tryParse(_stripsPerPackController.text) ?? 0) <= 1) {
                              _stripsPerPackController.text = '5';
                            }
                            _pillsPerStripController.text = '1';
                          } else if (_medicineType != 1) {
                            _stripsPerPackController.text = '1';
                            _pillsPerStripController.text = '1';
                          }
                          _recalculateQuantities();
                          _recalculatePricesFromPack();
                        });
                      },
                    ),

                    const SizedBox(height: 16),

                    // 3. إدخال الكميات والحساب الهرمي
                    const Text('3. الكميات المستلمة (الحساب الهرمي التلقائي):', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.grey.shade300),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _cartonsController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'عدد الكراتين',
                                    border: OutlineInputBorder(),
                                    prefixIcon: Icon(Icons.inventory_2),
                                  ),
                                  onChanged: (_) => _recalculateQuantities(),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  controller: _packsPerCartonController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'كم باكت داخل الكرتون؟',
                                    border: OutlineInputBorder(),
                                    helperText: 'مثال: 48 باكت',
                                  ),
                                  onChanged: (_) => _recalculateQuantities(),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  controller: _directPacksController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'بواكت إضافية فردية',
                                    border: OutlineInputBorder(),
                                    helperText: 'إن وُجد',
                                  ),
                                  onChanged: (_) => _recalculateQuantities(),
                                ),
                              ),
                            ],
                          ),
                          if (_medicineType == 1) ...[
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _stripsPerPackController,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'كم شريط داخل الباكت؟',
                                      border: OutlineInputBorder(),
                                      helperText: 'مثال: 2 أو 3 شريط',
                                    ),
                                    onChanged: (_) {
                                      _recalculateQuantities();
                                      _recalculatePricesFromPack();
                                    },
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextField(
                                    controller: _pillsPerStripController,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'كم حبة داخل الشريط؟',
                                      border: OutlineInputBorder(),
                                      helperText: 'مثال: 10 أو 12 حبة',
                                    ),
                                    onChanged: (_) {
                                      _recalculateQuantities();
                                      _recalculatePricesFromPack();
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 12),
                          // بطاقة ملخص الحساب التلقائي
                          Container(
                            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
                            decoration: BoxDecoration(
                              color: Colors.green.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.green.shade200),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceAround,
                              children: [
                                Text(
                                  'إجمالي البواكت: $_calculatedTotalPacks باكت',
                                  style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green),
                                ),
                                if (_medicineType == 1) ...[
                                  Text(
                                    'إجمالي الأشرطة: $_calculatedTotalStrips شريط',
                                    style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal),
                                  ),
                                  Text(
                                    'إجمالي الحبات: $_calculatedTotalPills حبة',
                                    style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // 4. أسعار الشراء والبيع
                    const Text('4. أسعار الشراء والبيع لكل مستوى:', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _packPurchasePriceController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'سعر شراء الباكت',
                              border: OutlineInputBorder(),
                              suffixText: 'ر.ي',
                            ),
                            onChanged: (_) => _recalculatePricesFromPack(),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: _packSellingPriceController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'سعر بيع الباكت',
                              border: OutlineInputBorder(),
                              suffixText: 'ر.ي',
                            ),
                            onChanged: (_) => _recalculatePricesFromPack(),
                          ),
                        ),
                      ],
                    ),
                    if (_medicineType == 1) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _stripPurchasePriceController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'سعر شراء الشريط',
                                border: OutlineInputBorder(),
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (val) {
                                final stripPurch = double.tryParse(val) ?? 0;
                                final s = (int.tryParse(_stripsPerPackController.text) ?? 1).clamp(1, 9999);
                                final p = (int.tryParse(_pillsPerStripController.text) ?? 1).clamp(1, 9999);
                                _packPurchasePriceController.text = UnitConverter.formatPrice(stripPurch * s);
                                _unitPurchasePriceController.text = UnitConverter.formatPrice(stripPurch / p);
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _stripSellingPriceController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'سعر بيع الشريط',
                                border: OutlineInputBorder(),
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (val) {
                                final stripSell = double.tryParse(val) ?? 0;
                                final s = (int.tryParse(_stripsPerPackController.text) ?? 1).clamp(1, 9999);
                                final p = (int.tryParse(_pillsPerStripController.text) ?? 1).clamp(1, 9999);
                                _packSellingPriceController.text = UnitConverter.formatPrice(stripSell * s);
                                _unitSellingPriceController.text = UnitConverter.formatPrice(stripSell / p);
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitSellingPriceController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(
                                labelText: 'سعر بيع الحبة',
                                border: OutlineInputBorder(),
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (val) {
                                final unitSell = double.tryParse(val) ?? 0;
                                final s = (int.tryParse(_stripsPerPackController.text) ?? 1).clamp(1, 9999);
                                final p = (int.tryParse(_pillsPerStripController.text) ?? 1).clamp(1, 9999);
                                _stripSellingPriceController.text = UnitConverter.formatPrice(unitSell * p);
                                _packSellingPriceController.text = UnitConverter.formatPrice(unitSell * p * s);
                              },
                            ),
                          ),
                        ],
                      ),
                    ],

                    const SizedBox(height: 16),

                    // 5. الصلاحية ورقم التشغيلة
                    const Text('5. رقم التشغيلة وتاريخ الصلاحية:', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _batchNumberController,
                            decoration: const InputDecoration(
                              labelText: 'رقم التشغيلة (Batch No - اختياري)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: DateTime.now().add(const Duration(days: 365)),
                                firstDate: DateTime.now().subtract(const Duration(days: 30)),
                                lastDate: DateTime.now().add(const Duration(days: 365 * 10)),
                              );
                              if (picked != null) {
                                setState(() => _expiryDate = picked);
                              }
                            },
                            child: InputDecorator(
                              decoration: InputDecoration(
                                labelText: 'تاريخ الصلاحية (إلزامي)',
                                border: const OutlineInputBorder(),
                                prefixIcon: const Icon(Icons.calendar_today),
                                errorText: _errorMessage != null && _expiryDate == null ? 'يرجى إدخال تاريخ الصلاحية' : null,
                              ),
                              child: Text(
                                _expiryDate != null ? DateFormat('yyyy-MM-dd').format(_expiryDate!) : 'انقر لتحديد التاريخ',
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    // 6. التوجيه المحاسبي للتوريد (نظام أونكس)
                    const Text('6. المعالجة المحاسبية للتوريد (نظام أونكس):', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(
                          value: 'owner_capital',
                          label: Text('رصيد مخزني / تمويل المالك'),
                          icon: Icon(Icons.account_balance_outlined),
                        ),
                        ButtonSegment(
                          value: 'cash_drawer',
                          label: Text('شراء نقدي من الدرج'),
                          icon: Icon(Icons.point_of_sale_outlined),
                        ),
                        ButtonSegment(
                          value: 'supplier_credit',
                          label: Text('شراء آجل (دين للمورد)'),
                          icon: Icon(Icons.receipt_long_outlined),
                        ),
                      ],
                      selected: {_fundingSource},
                      onSelectionChanged: (newSet) {
                        setState(() => _fundingSource = newSet.first);
                      },
                    ),

                    if (_errorMessage != null) ...[
                      const SizedBox(height: 12),
                      Text(_errorMessage!, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 16),
              // أزرار الحفظ والإلغاء
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('إلغاء'),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    icon: _isSaving
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Icon(Icons.check),
                    label: const Text('إضافة إلى المخزون'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.green,
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                    ),
                    onPressed: _isSaving ? null : _saveStock,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
