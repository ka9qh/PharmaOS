// شاشة إضافة/تعديل دواء
//
// تم إعادة التصميم لتكون احترافية وتشمل الوحدات المختلفة (كرتون، باكت، شريط، حبة)
// وأسعارها بشكل تلقائي وتفاعلي متبادل، مع مطابقة كاملة ومباشرة مع شاشة المخزون.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../providers/medicines_provider.dart';
import '../controllers/medicines_controller.dart';
import '../../domain/entities/medicines_entity.dart';
import '../../domain/repositories/medicines_repository.dart';
import '../../domain/usecases/medicines_usecase.dart';
import '../../../inventory/domain/entities/inventory_entity.dart';
import '../../../inventory/domain/repositories/inventory_repository.dart';
import '../../../inventory/presentation/providers/inventory_provider.dart';
import '../../../../core/di/service_locator.dart';
import '../../../categories/presentation/providers/categories_provider.dart';
import '../../../companies/presentation/providers/companies_provider.dart';
import '../../../suppliers/presentation/providers/suppliers_provider.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/services/gemini_online_ai_service.dart';
import '../../../../core/services/medicine_clinical_helper.dart';
import '../../../../core/utils/product_catalog_profiles.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../../core/widgets/searchable_entity_picker.dart';
import '../widgets/medicine_clinical_details_dialog.dart';

class MedicineFormScreen extends ConsumerStatefulWidget {
  final MedicineEntity? existing;
  final StockSummary? stockContext;
  final bool initialCosmeticMode;

  const MedicineFormScreen({
    super.key,
    this.existing,
    this.stockContext,
    this.initialCosmeticMode = false,
  });

  @override
  ConsumerState<MedicineFormScreen> createState() => _MedicineFormScreenState();
}

class _MedicineFormScreenState extends ConsumerState<MedicineFormScreen> {
  late final TextEditingController _nameController;
  late final TextEditingController _nameEnController;
  late final TextEditingController _scientificController;
  late final TextEditingController _unitController;

  // الأسعار
  late final TextEditingController _cartonPurchasePriceController;
  late final TextEditingController _cartonSellingPriceController;
  late final TextEditingController _packPurchasePriceController;
  late final TextEditingController _packSellingPriceController;
  late final TextEditingController _stripPurchasePriceController;
  late final TextEditingController _stripSellingPriceController;
  late final TextEditingController _unitPurchasePriceController;
  late final TextEditingController _unitSellingPriceController;

  // التعبئة
  late final TextEditingController _qtyPerCartonController;
  late final TextEditingController _qtyPerPackController;
  late final TextEditingController _qtyPerStripController;

  // حقول تعديل كمية وبيانات الدفعة بالمخزون (عند الفتح من شاشة المخزون)
  late final TextEditingController _stockCartonsController;
  late final TextEditingController _stockPacksController;
  late final TextEditingController _stockStripsController;
  late final TextEditingController _stockPillsController;
  late final TextEditingController _batchNumberController;
  DateTime? _batchExpiryDate;
  bool _userEditedStockQty = false;

  late final TextEditingController _reorderLevelController;
  late final TextEditingController _reserve1Controller;
  late final TextEditingController _reserve2Controller;
  late final TextEditingController _reserve3Controller;

  int? _categoryId;
  int? _companyId;
  int? _supplierId;
  int _medicineType = 1;
  bool _isCosmeticMode = false;
  List<CosmeticProductProfile> _allCosmeticProfiles = List.of(ProductCatalogProfiles.cosmeticProfiles);
  CosmeticProductProfile _selectedCosmeticProfile = ProductCatalogProfiles.cosmeticProfiles.first;
  List<MedicineFormPreset> _allMedicineForms = List.of(ProductCatalogProfiles.builtInMedicineForms);
  MedicineFormPreset? _selectedCustomMedicineForm;
  bool _isGeneratingAiRx = false;
  bool _isSaving = false;

  String? _nameError, _purchaseError, _sellingError, _reorderError;

  bool get _isEditMode => widget.existing != null;
  bool get _hasStockContext => widget.stockContext != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameController = TextEditingController(text: e?.nameAr ?? '');
    _nameEnController = TextEditingController(text: e?.nameEn ?? '');
    _scientificController = TextEditingController(text: e?.nameScientific ?? '');

    if (e != null) {
      // الحفاظ على نوع الدواء أو الصنف التجميلي الحقيقي كما هو مسجل دون تحويل قسري
      _medicineType = e.medicineType;
      _isCosmeticMode = ProductCatalogProfiles.isCosmeticType(_medicineType);
      if (_isCosmeticMode) {
        _selectedCosmeticProfile = ProductCatalogProfiles.findByKeyOrLabel(e.reserveField1, pool: _allCosmeticProfiles);
      }

      final pricing = UnitConverter.resolvePricing(
        medicineType: _medicineType,
        unit: e.unit,
        purchasePrice: e.purchasePrice,
        sellingPrice: e.sellingPrice,
        qtyPerCarton: e.qtyPerCarton,
        qtyPerPack: e.qtyPerPack,
        qtyPerStrip: e.qtyPerStrip,
        cartonPurchasePrice: e.cartonPurchasePrice,
        cartonSellingPrice: e.cartonSellingPrice,
        packPurchasePrice: e.packPurchasePrice,
        packSellingPrice: e.packSellingPrice,
        stripPurchasePrice: e.stripPurchasePrice,
        stripSellingPrice: e.stripSellingPrice,
      );

      _unitController = TextEditingController(text: pricing.effectiveUnitName);

      final cartonText = (_medicineType == 1 || _medicineType == 0 || _medicineType >= 5)
          ? (e.qtyPerCarton != null && e.qtyPerCarton! > 1 ? e.qtyPerCarton.toString() : '')
          : pricing.qtyPerCarton.toString();

      _qtyPerCartonController = TextEditingController(text: cartonText);
      _qtyPerPackController = TextEditingController(text: pricing.qtyPerPack.toString());
      _qtyPerStripController = TextEditingController(text: pricing.qtyPerStrip.toString());

      _packSellingPriceController = TextEditingController(
        text: UnitConverter.formatPrice(pricing.packSell ?? pricing.unitSell),
      );
      _packPurchasePriceController = TextEditingController(
        text: UnitConverter.formatPrice(pricing.packPurchase ?? pricing.unitPurchase),
      );
      _stripSellingPriceController = TextEditingController(
        text: pricing.stripSell != null ? UnitConverter.formatPrice(pricing.stripSell!) : '',
      );
      _stripPurchasePriceController = TextEditingController(
        text: pricing.stripPurchase != null ? UnitConverter.formatPrice(pricing.stripPurchase!) : '',
      );
      _unitSellingPriceController = TextEditingController(
        text: UnitConverter.formatPrice(pricing.unitSell),
      );
      _unitPurchasePriceController = TextEditingController(
        text: UnitConverter.formatPrice(pricing.unitPurchase),
      );
      _cartonSellingPriceController = TextEditingController(
        text: pricing.cartonSell != null ? UnitConverter.formatPrice(pricing.cartonSell!) : '',
      );
      _cartonPurchasePriceController = TextEditingController(
        text: pricing.cartonPurchase != null ? UnitConverter.formatPrice(pricing.cartonPurchase!) : '',
      );
    } else if (widget.initialCosmeticMode) {
      _isCosmeticMode = true;
      _selectedCosmeticProfile = ProductCatalogProfiles.cosmeticProfiles.first;
      _medicineType = _selectedCosmeticProfile.defaultMedicineType;
      _unitController = TextEditingController(text: _selectedCosmeticProfile.unitLabelAr);
      _qtyPerCartonController = TextEditingController(text: '');
      _qtyPerPackController = TextEditingController(text: _selectedCosmeticProfile.defaultQtyPerPack.toString());
      _qtyPerStripController = TextEditingController(text: '1');
      _packPurchasePriceController = TextEditingController(text: _medicineType == 6 ? '3500' : '');
      _packSellingPriceController = TextEditingController(text: _medicineType == 6 ? '4400' : '');
      _stripPurchasePriceController = TextEditingController();
      _stripSellingPriceController = TextEditingController();
      _unitPurchasePriceController = TextEditingController(text: _medicineType == 5 ? '800' : '');
      _unitSellingPriceController = TextEditingController(text: _medicineType == 5 ? '1000' : '');
      _cartonPurchasePriceController = TextEditingController();
      _cartonSellingPriceController = TextEditingController();
      if (_medicineType == 6 || _medicineType == 7) {
        _recalculateFromPack(notify: false);
      }
    } else {
      _medicineType = 1;
      _unitController = TextEditingController(text: 'حبة');
      _qtyPerCartonController = TextEditingController(text: '');
      _qtyPerPackController = TextEditingController(text: '1');
      _qtyPerStripController = TextEditingController(text: '10');
      _packPurchasePriceController = TextEditingController(text: '80');
      _packSellingPriceController = TextEditingController(text: '100');
      _stripPurchasePriceController = TextEditingController();
      _stripSellingPriceController = TextEditingController();
      _unitPurchasePriceController = TextEditingController();
      _unitSellingPriceController = TextEditingController();
      _cartonPurchasePriceController = TextEditingController();
      _cartonSellingPriceController = TextEditingController();
      _recalculateFromPack(notify: false);
    }

    // تهيئة حقول الدفعة بالمخزون إن تم الفتح من شاشة المخزون
    final stock = widget.stockContext;
    if (stock != null) {
      final parts = UnitConverter.decomposeQuantity(
        totalPills: stock.totalQuantity,
        qtyPerCarton: _qtyPerCartonOrNull(),
        qtyPerPack: _qtyPerPack(),
        qtyPerStrip: _qtyPerStrip(),
        medicineType: _medicineType,
      );
      _stockCartonsController = TextEditingController(text: parts.cartons.toString());
      _stockPacksController = TextEditingController(text: parts.packs.toString());
      _stockStripsController = TextEditingController(text: parts.strips.toString());
      _stockPillsController = TextEditingController(text: parts.pills.toString());
      _batchNumberController = TextEditingController(text: stock.batchNumber ?? '');
      _batchExpiryDate = stock.expiryDate;
    } else {
      _stockCartonsController = TextEditingController(text: '0');
      _stockPacksController = TextEditingController(text: '0');
      _stockStripsController = TextEditingController(text: '0');
      _stockPillsController = TextEditingController(text: '0');
      _batchNumberController = TextEditingController();
    }

    _reorderLevelController = TextEditingController(text: e != null ? e.reorderLevel.toString() : '5');
    _reserve1Controller = TextEditingController(
      text: e?.reserveField1 ?? (_isCosmeticMode ? _selectedCosmeticProfile.labelAr : ''),
    );
    _reserve2Controller = TextEditingController(text: e?.reserveField2 ?? '');
    _reserve3Controller = TextEditingController(text: e?.reserveField3 ?? '');

    _categoryId = e?.categoryId;
    _companyId = e?.companyId;
    _supplierId = e?.supplierId;
    _loadCustomCosmeticProfiles();
  }

  Future<void> _loadCustomCosmeticProfiles() async {
    final loaded = await ProductCatalogProfiles.loadAllProfiles();
    final loadedMedForms = await ProductCatalogProfiles.loadAllMedicineForms();
    if (!mounted) return;
    setState(() {
      _allCosmeticProfiles = loaded;
      _allMedicineForms = loadedMedForms;
      _selectedCosmeticProfile = ProductCatalogProfiles.findByKeyOrLabel(
        _isCosmeticMode && _reserve1Controller.text.trim().isNotEmpty
            ? _reserve1Controller.text
            : _selectedCosmeticProfile.key,
        pool: loaded,
      );
    });
  }

  Future<void> _openAddOrEditMedicineFormDialog({MedicineFormPreset? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.labelAr ?? '');
    final unitCtrl = TextEditingController(text: existing?.unitLabelAr ?? 'ظرف');
    final packCtrl = TextEditingController(text: existing?.packLabelAr ?? 'علبة');
    final qtyPackCtrl = TextEditingController(text: '${existing?.defaultQtyPerPack ?? 10}');
    final qtyStripCtrl = TextEditingController(text: '${existing?.defaultQtyPerStrip ?? 1}');
    int selType = existing?.medicineType ?? 8;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text(
              existing == null ? 'إضافة شكل صيدلاني وتعبئة مخصصة' : 'تعديل الشكل الصيدلاني (${existing.labelAr})',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'اسم الشكل الصيدلاني * (مثال: فوارات / ظروف، تحاميل، بخاخات، قطرات)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int>(
                    value: selType,
                    decoration: const InputDecoration(
                      labelText: 'نمط التعبئة والبيع',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(value: 8, child: Text('علبة = X ظرف/وحدة (مثل الفوارات والظروف بدون شرائط)')),
                      DropdownMenuItem(value: 1, child: Text('باكت ← شرائط ← حبات (مثل الأقراص والكبسولات)')),
                      DropdownMenuItem(value: 3, child: Text('علبة / زجاجة كاملة فقط (مثل الشراب والمعلقات)')),
                      DropdownMenuItem(value: 2, child: Text('باكت = X إبرة/أمبول')),
                      DropdownMenuItem(value: 0, child: Text('وحدة مفردة مرنة (مراهم / قطرات / بخاخات)')),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setS(() {
                        selType = v;
                        if (v == 8) {
                          unitCtrl.text = 'ظرف';
                          packCtrl.text = 'علبة';
                          qtyStripCtrl.text = '1';
                        } else if (v == 1) {
                          unitCtrl.text = 'حبة';
                          packCtrl.text = 'باكت';
                          if ((int.tryParse(qtyStripCtrl.text) ?? 1) <= 1) qtyStripCtrl.text = '10';
                        } else if (v == 3 || v == 0) {
                          unitCtrl.text = 'علبة';
                          qtyPackCtrl.text = '1';
                          qtyStripCtrl.text = '1';
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: unitCtrl,
                          decoration: const InputDecoration(labelText: 'اسم الوحدة الصغرى', border: OutlineInputBorder(), isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (selType == 8 || selType == 1 || selType == 2)
                        Expanded(
                          child: TextField(
                            controller: qtyPackCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: selType == 1 ? 'شرائط/باكت' : 'العدد داخل العلبة',
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      if (selType == 1) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: qtyStripCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'حبات/شريط', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              if (existing != null && existing.isCustom)
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.red),
                  icon: const Icon(Icons.delete_outline, size: 17),
                  label: const Text('حذف'),
                  onPressed: () async {
                    await ProductCatalogProfiles.deleteCustomMedicineForm(existing.key);
                    await _loadCustomCosmeticProfiles();
                    if (ctx.mounted) Navigator.pop(ctx, false);
                  },
                ),
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton.icon(
                icon: const Icon(Icons.save, size: 18),
                label: const Text('حفظ الشكل وتطبيقه'),
                onPressed: () async {
                  final label = nameCtrl.text.trim();
                  if (label.isEmpty) return;
                  final preset = MedicineFormPreset(
                    key: existing?.key ?? 'med_form_${DateTime.now().millisecondsSinceEpoch}',
                    labelAr: label,
                    medicineType: selType,
                    unitLabelAr: unitCtrl.text.trim().isEmpty ? 'ظرف' : unitCtrl.text.trim(),
                    packLabelAr: packCtrl.text.trim().isEmpty ? 'علبة' : packCtrl.text.trim(),
                    defaultQtyPerPack: (int.tryParse(qtyPackCtrl.text.trim()) ?? 10).clamp(1, 1000),
                    defaultQtyPerStrip: selType == 1 ? (int.tryParse(qtyStripCtrl.text.trim()) ?? 10).clamp(1, 1000) : 1,
                    qtyPresets: selType == 8 ? const [6, 10, 12, 20, 24] : const [1, 2, 3, 5, 10],
                    hintAr: selType == 8
                        ? 'علبة = X ${unitCtrl.text.trim().isEmpty ? "ظرف" : unitCtrl.text.trim()} (بيع بالعلبة أو بالوحدة المفردة).'
                        : 'شكل وتعبئة صيدلانية مخصصة.',
                    isCustom: existing?.isCustom ?? true,
                  );
                  await ProductCatalogProfiles.upsertCustomMedicineForm(preset);
                  await _loadCustomCosmeticProfiles();
                  _applyMedicineFormPreset(preset);
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
              ),
            ],
          ),
        ),
      ),
    );

    Future.delayed(const Duration(milliseconds: 300), () {
      nameCtrl.dispose();
      unitCtrl.dispose();
      packCtrl.dispose();
      qtyPackCtrl.dispose();
      qtyStripCtrl.dispose();
    });
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Colors.teal, content: Text('تم حفظ الشكل الصيدلاني وتطبيقه بنجاح ✓')),
      );
    }
  }

  void _applyMedicineFormPreset(MedicineFormPreset preset) {
    setState(() {
      _selectedCustomMedicineForm = preset;
      _medicineType = preset.medicineType;
      _unitController.text = preset.unitLabelAr;
      _qtyPerPackController.text = preset.defaultQtyPerPack.toString();
      _qtyPerStripController.text = preset.defaultQtyPerStrip.toString();
      if (_medicineType == 8) {
        if ((double.tryParse(_packSellingPriceController.text) ?? 0) <= 0 &&
            (double.tryParse(_unitSellingPriceController.text) ?? 0) > 0) {
          _packSellingPriceController.text = _unitSellingPriceController.text;
          _packPurchasePriceController.text = _unitPurchasePriceController.text;
        }
        _recalculateFromPack(notify: false);
      } else {
        _onMedicineTypeChanged(preset.medicineType);
      }
      _syncStockBreakdownOnPackingChange();
    });
  }

  Future<void> _openManageSizePresetsDialog() async {
    final currentPresets = List<String>.from(_selectedCosmeticProfile.sizePresets);
    final newCtrl = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.tune_rounded, color: Color(0xFF0F766E)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'إضافة وتعديل المراحل / الأوزان / المقاسات (${_selectedCosmeticProfile.labelAr})',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 500,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: newCtrl,
                          decoration: InputDecoration(
                            labelText: 'أضف مرحلة / وزن / مقاس / حجم جديد',
                            hintText: _selectedCosmeticProfile.sizeFieldLabelAr,
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          onSubmitted: (_) {
                            final v = newCtrl.text.trim();
                            if (v.isNotEmpty && !currentPresets.contains(v)) {
                              setS(() {
                                currentPresets.add(v);
                                newCtrl.clear();
                              });
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0F766E)),
                        onPressed: () {
                          final v = newCtrl.text.trim();
                          if (v.isNotEmpty && !currentPresets.contains(v)) {
                            setS(() {
                              currentPresets.add(v);
                              newCtrl.clear();
                            });
                          }
                        },
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('إضافة'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'الخيارات المتاحة (اضغط الخيار لتعديل اسمه أو × لحذفه):',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF475569)),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: currentPresets.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final val = entry.value;
                          return InputChip(
                            label: Text(val, style: const TextStyle(fontSize: 12)),
                            avatar: const Icon(Icons.edit_outlined, size: 14, color: Color(0xFF0F766E)),
                            onPressed: () async {
                              final editCtrl = TextEditingController(text: val);
                              final updated = await showDialog<String>(
                                context: ctx,
                                builder: (c2) => Directionality(
                                  textDirection: TextDirection.rtl,
                                  child: AlertDialog(
                                    title: const Text('تعديل المرحلة / الوزن / المقاس', style: TextStyle(fontSize: 15)),
                                    content: TextField(
                                      controller: editCtrl,
                                      autofocus: true,
                                      decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
                                    ),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(c2), child: const Text('إلغاء')),
                                      FilledButton(
                                        onPressed: () => Navigator.pop(c2, editCtrl.text.trim()),
                                        child: const Text('حفظ'),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                              editCtrl.dispose();
                              if (updated != null && updated.isNotEmpty) {
                                setS(() => currentPresets[idx] = updated);
                              }
                            },
                            onDeleted: () => setS(() => currentPresets.removeAt(idx)),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0F766E)),
                icon: const Icon(Icons.save, size: 18),
                label: const Text('حفظ الخيارات'),
                onPressed: () async {
                  await ProductCatalogProfiles.savePresetsForProfile(_selectedCosmeticProfile.key, currentPresets);
                  await _loadCustomCosmeticProfiles();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      ),
    );
    newCtrl.dispose();
  }

  Future<void> _openAddOrEditCosmeticTypeDialog({CosmeticProductProfile? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.labelAr ?? '');
    final unitCtrl = TextEditingController(text: existing?.unitLabelAr ?? 'علبة');
    final packCtrl = TextEditingController(text: existing?.packLabelAr ?? 'باكت');
    final qtyCtrl = TextEditingController(text: '${existing?.defaultQtyPerPack ?? 1}');
    final sizeLabelCtrl = TextEditingController(text: existing?.sizeFieldLabelAr ?? 'المرحلة / الوزن / المقاس');
    final presetsCtrl = TextEditingController(text: existing?.sizePresets.join('، ') ?? '');
    int selType = existing?.defaultMedicineType ?? 5;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (ctx, setS) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text(
              existing == null ? 'إضافة نوع صنف تجميل / أطفال جديد' : 'تعديل نوع الصنف (${existing.labelAr})',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'اسم نوع الصنف * (مثال: مناديل مبللة / واقي شمس / حليب خاص)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int>(
                      value: selType,
                      decoration: const InputDecoration(
                        labelText: 'طريقة البيع والتعبئة',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 5, child: Text('وحدة واحدة كاملة فقط (علبة / عبوة / قطعة)')),
                        DropdownMenuItem(value: 6, child: Text('باكت / كيس + حبة مفردة (مثل الحفاضات)')),
                        DropdownMenuItem(value: 7, child: Text('زجاجة كاملة + بيع بالملي (مثل العطور)')),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        setS(() {
                          selType = v;
                          if (v == 5) {
                            qtyCtrl.text = '1';
                          } else if (v == 6) {
                            unitCtrl.text = 'حبة';
                            if ((int.tryParse(qtyCtrl.text) ?? 1) <= 1) qtyCtrl.text = '24';
                          } else if (v == 7) {
                            unitCtrl.text = 'مل';
                            packCtrl.text = 'زجاجة';
                            if ((int.tryParse(qtyCtrl.text) ?? 1) <= 1) qtyCtrl.text = '100';
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: unitCtrl,
                            decoration: const InputDecoration(labelText: 'اسم الوحدة الصغرى', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (selType != 5) ...[
                          Expanded(
                            child: TextField(
                              controller: packCtrl,
                              decoration: const InputDecoration(labelText: 'اسم العبوة الكبرى', border: OutlineInputBorder(), isDense: true),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: qtyCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'الكمية داخل العبوة', border: OutlineInputBorder(), isDense: true),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: sizeLabelCtrl,
                      decoration: const InputDecoration(
                        labelText: 'عنوان خانة المقاس / المرحلة / الوزن',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: presetsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'خيارات سريعة (افصل بفاصلة ، مثل: 200 جم، 400 جم، 900 جم)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              if (existing != null && existing.isCustom)
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.red),
                  icon: const Icon(Icons.delete_outline, size: 17),
                  label: const Text('حذف النوع'),
                  onPressed: () async {
                    await ProductCatalogProfiles.deleteCustomProfile(existing.key);
                    await _loadCustomCosmeticProfiles();
                    if (ctx.mounted) Navigator.pop(ctx, false);
                  },
                ),
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0F766E)),
                icon: const Icon(Icons.save, size: 18),
                label: const Text('حفظ النوع'),
                onPressed: () async {
                  final label = nameCtrl.text.trim();
                  if (label.isEmpty) return;
                  final presets = presetsCtrl.text
                      .split(RegExp(r'[,،\n]+'))
                      .map((e) => e.trim())
                      .where((e) => e.isNotEmpty)
                      .toList();
                  final profile = CosmeticProductProfile(
                    key: existing?.key ?? 'custom_${DateTime.now().millisecondsSinceEpoch}',
                    labelAr: label,
                    icon: existing?.icon ?? Icons.category_rounded,
                    defaultMedicineType: selType,
                    allowToggleLooseSale: selType != 5,
                    unitLabelAr: unitCtrl.text.trim().isEmpty ? 'علبة' : unitCtrl.text.trim(),
                    packLabelAr: packCtrl.text.trim().isEmpty ? 'باكت' : packCtrl.text.trim(),
                    defaultQtyPerPack: (int.tryParse(qtyCtrl.text.trim()) ?? 1).clamp(1, 5000),
                    sizeFieldLabelAr: sizeLabelCtrl.text.trim().isEmpty ? 'المرحلة / الوزن / المقاس' : sizeLabelCtrl.text.trim(),
                    sizePresets: presets,
                    packingRuleHintAr: selType == 5
                        ? 'يُباع هذا الصنف بالـ«${unitCtrl.text.trim().isEmpty ? "علبة" : unitCtrl.text.trim()}» الكاملة فقط بدون تجزئة.'
                        : (selType == 7
                            ? 'يدعم البيع بالزجاجة الكاملة أو بالملي (مل) بدقة.'
                            : 'يدعم البيع بالـ«${packCtrl.text.trim().isEmpty ? "باكت" : packCtrl.text.trim()}» أو بالحبة المفردة بدون شرائط.'),
                    isCustom: existing?.isCustom ?? true,
                  );
                  await ProductCatalogProfiles.upsertCustomProfile(profile);
                  await _loadCustomCosmeticProfiles();
                  _applyCosmeticProfile(profile);
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
              ),
            ],
          ),
        ),
      ),
    );

    nameCtrl.dispose();
    unitCtrl.dispose();
    packCtrl.dispose();
    qtyCtrl.dispose();
    sizeLabelCtrl.dispose();
    presetsCtrl.dispose();
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: Color(0xFF0F766E), content: Text('تم حفظ نوع الصنف بنجاح ✓')),
      );
    }
  }

  Future<void> _generateAccurateAiPrescription() async {
    final name = _nameController.text.trim();
    final sci = _scientificController.text.trim();
    if (name.isEmpty && sci.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل اسم الدواء أو المادة العلمية أولاً لتوليد وصفة سريرية دقيقة.')),
      );
      return;
    }
    setState(() => _isGeneratingAiRx = true);
    try {
      final prompt = '''
أنت صيدلي سريري معتمد. أعطني وصفة سريرية دقيقة ومختصرة جداً بالعربية لهذا الدواء الحقيقي فقط (بدون أي تخمين عشوائي؛ وإذا كان الاسم غير دوائي أو غير معروف طبياً اكتب بوضوح: "غير معروف سريرياً"):
الاسم التجاري: $name
الاسم العلمي: $sci
اكتب الرد في 3 سطور فقط:
دواعي الاستعمال: ...
جرعة البالغين: ...
جرعة الأطفال / الإرشادات: ...
''';
      final reply = await GeminiOnlineAiService.askAi(prompt: prompt);
      if (mounted && reply.trim().isNotEmpty) {
        setState(() {
          _reserve1Controller.text = reply.trim();
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: Colors.red, content: Text('تعذر الاتصال بـ Gemini AI: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isGeneratingAiRx = false);
    }
  }

  int _qtyPerCarton() => int.tryParse(_qtyPerCartonController.text) ?? 0;
  int? _qtyPerCartonOrNull() {
    final val = int.tryParse(_qtyPerCartonController.text);
    return (val != null && val > 0) ? val : null;
  }

  int _qtyPerPack() {
    final v = int.tryParse(_qtyPerPackController.text) ?? 1;
    return v > 0 ? v : 1;
  }

  int _qtyPerStrip() {
    final v = int.tryParse(_qtyPerStripController.text) ?? 1;
    return v > 0 ? v : 1;
  }

  void _syncStockBreakdownOnPackingChange() {
    final stock = widget.stockContext;
    if (stock == null || _userEditedStockQty) return;
    final parts = UnitConverter.decomposeQuantity(
      totalPills: stock.totalQuantity,
      qtyPerCarton: _qtyPerCartonOrNull(),
      qtyPerPack: _qtyPerPack(),
      qtyPerStrip: _qtyPerStrip(),
      medicineType: _medicineType,
    );
    _stockCartonsController.text = parts.cartons.toString();
    _stockPacksController.text = parts.packs.toString();
    _stockStripsController.text = parts.strips.toString();
    _stockPillsController.text = parts.pills.toString();
  }

  int get _computedStockTotal {
    return UnitConverter.toTotalPills(
      cartons: int.tryParse(_stockCartonsController.text) ?? 0,
      packs: int.tryParse(_stockPacksController.text) ?? 0,
      strips: int.tryParse(_stockStripsController.text) ?? 0,
      pills: int.tryParse(_stockPillsController.text) ?? 0,
      qtyPerCarton: _qtyPerCartonOrNull(),
      qtyPerPack: _qtyPerPack(),
      qtyPerStrip: _qtyPerStrip(),
      medicineType: _medicineType,
    );
  }

  void _recalculateFromPack({bool notify = true}) {
    if (_medicineType == 6 || _medicineType == 7 || _medicineType == 8) {
      final packSell = double.tryParse(_packSellingPriceController.text) ?? 0;
      final packPurch = double.tryParse(_packPurchasePriceController.text) ?? (packSell * 0.8);
      final unitsInPack = _qtyPerPack();
      final packsPerCarton = _qtyPerCarton();

      final singleSell = unitsInPack > 0 ? packSell / unitsInPack : packSell;
      final singlePurch = unitsInPack > 0 ? packPurch / unitsInPack : packPurch;

      _unitSellingPriceController.text = UnitConverter.formatPrice(singleSell);
      _unitPurchasePriceController.text = UnitConverter.formatPrice(singlePurch);
      if (packsPerCarton > 1) {
        _cartonSellingPriceController.text = UnitConverter.formatPrice(packSell * packsPerCarton);
        _cartonPurchasePriceController.text = UnitConverter.formatPrice(packPurch * packsPerCarton);
      } else {
        _cartonSellingPriceController.text = '';
        _cartonPurchasePriceController.text = '';
      }
      _stripSellingPriceController.text = '';
      _stripPurchasePriceController.text = '';
      if (_medicineType == 7) {
        _unitController.text = 'مل';
      } else if (_medicineType == 8) {
        if (_unitController.text.trim().isEmpty || _unitController.text.trim() == 'حبة') {
          _unitController.text = _selectedCustomMedicineForm?.unitLabelAr ?? 'ظرف';
        }
      } else {
        _unitController.text = _selectedCosmeticProfile.unitLabelAr;
      }
    } else if (_medicineType == 2) {
      final packSell = double.tryParse(_packSellingPriceController.text) ?? 0;
      final packPurch = double.tryParse(_packPurchasePriceController.text) ?? (packSell * 0.8);

      final needlesPerPack = _qtyPerPack();
      final packsPerCarton = _qtyPerCarton();

      final needleSell = packSell / needlesPerPack;
      final needlePurch = packPurch / needlesPerPack;

      _unitSellingPriceController.text = UnitConverter.formatPrice(needleSell);
      _unitPurchasePriceController.text = UnitConverter.formatPrice(needlePurch);
      if (packsPerCarton > 0) {
        _cartonSellingPriceController.text = UnitConverter.formatPrice(packSell * packsPerCarton);
        _cartonPurchasePriceController.text = UnitConverter.formatPrice(packPurch * packsPerCarton);
      } else {
        _cartonSellingPriceController.text = '';
        _cartonPurchasePriceController.text = '';
      }
      _stripSellingPriceController.text = '';
      _stripPurchasePriceController.text = '';
      _unitController.text = 'حبة (إبرة)';
    } else if (_medicineType == 1) {
      final packSell = double.tryParse(_packSellingPriceController.text) ?? 0;
      final packPurch = double.tryParse(_packPurchasePriceController.text) ?? (packSell * 0.8);

      final stripsPerPack = _qtyPerPack();
      final pillsPerStrip = _qtyPerStrip();

      final stripSell = packSell / stripsPerPack;
      final stripPurch = packPurch / stripsPerPack;
      final pillSell = stripSell / pillsPerStrip;
      final pillPurch = stripPurch / pillsPerStrip;

      final packsPerCarton = _qtyPerCarton();
      if (packsPerCarton > 0) {
        _cartonSellingPriceController.text = UnitConverter.formatPrice(packSell * packsPerCarton);
        _cartonPurchasePriceController.text = UnitConverter.formatPrice(packPurch * packsPerCarton);
      } else {
        _cartonSellingPriceController.text = '';
        _cartonPurchasePriceController.text = '';
      }

      _stripSellingPriceController.text = UnitConverter.formatPrice(stripSell);
      _stripPurchasePriceController.text = UnitConverter.formatPrice(stripPurch);
      _unitSellingPriceController.text = UnitConverter.formatPrice(pillSell);
      _unitPurchasePriceController.text = UnitConverter.formatPrice(pillPurch);
      _unitController.text = 'حبة';
    }
    _syncStockBreakdownOnPackingChange();
    if (notify && mounted) setState(() {});
  }

  void _recalculateFromStrip({required bool isPurchase}) {
    if (_medicineType != 1) return;
    final stripsPerPack = _qtyPerPack();
    final pillsPerStrip = _qtyPerStrip();
    final packsPerCarton = _qtyPerCarton();

    if (isPurchase) {
      final stripPurch = double.tryParse(_stripPurchasePriceController.text) ?? 0;
      final packPurch = stripPurch * stripsPerPack;
      final pillPurch = stripPurch / pillsPerStrip;
      _packPurchasePriceController.text = UnitConverter.formatPrice(packPurch);
      _unitPurchasePriceController.text = UnitConverter.formatPrice(pillPurch);
      if (packsPerCarton > 0) {
        _cartonPurchasePriceController.text = UnitConverter.formatPrice(packPurch * packsPerCarton);
      }
    } else {
      final stripSell = double.tryParse(_stripSellingPriceController.text) ?? 0;
      final packSell = stripSell * stripsPerPack;
      final pillSell = stripSell / pillsPerStrip;
      _packSellingPriceController.text = UnitConverter.formatPrice(packSell);
      _unitSellingPriceController.text = UnitConverter.formatPrice(pillSell);
      if (packsPerCarton > 0) {
        _cartonSellingPriceController.text = UnitConverter.formatPrice(packSell * packsPerCarton);
      }
    }
    if (mounted) setState(() {});
  }

  void _recalculateFromUnit({required bool isPurchase}) {
    final qtyCarton = _qtyPerCarton();
    if (_medicineType == 1) {
      final stripsPerPack = _qtyPerPack();
      final pillsPerStrip = _qtyPerStrip();
      if (isPurchase) {
        final pillPurch = double.tryParse(_unitPurchasePriceController.text) ?? 0;
        final stripPurch = pillPurch * pillsPerStrip;
        final packPurch = stripPurch * stripsPerPack;
        _stripPurchasePriceController.text = UnitConverter.formatPrice(stripPurch);
        _packPurchasePriceController.text = UnitConverter.formatPrice(packPurch);
        if (qtyCarton > 0) {
          _cartonPurchasePriceController.text = UnitConverter.formatPrice(packPurch * qtyCarton);
        }
      } else {
        final pillSell = double.tryParse(_unitSellingPriceController.text) ?? 0;
        final stripSell = pillSell * pillsPerStrip;
        final packSell = stripSell * stripsPerPack;
        _stripSellingPriceController.text = UnitConverter.formatPrice(stripSell);
        _packSellingPriceController.text = UnitConverter.formatPrice(packSell);
        if (qtyCarton > 0) {
          _cartonSellingPriceController.text = UnitConverter.formatPrice(packSell * qtyCarton);
        }
      }
    } else if (_medicineType == 6 || _medicineType == 7 || _medicineType == 8) {
      final unitsInPack = _qtyPerPack();
      if (isPurchase) {
        final singlePurch = double.tryParse(_unitPurchasePriceController.text) ?? 0;
        final packPurch = singlePurch * unitsInPack;
        _packPurchasePriceController.text = UnitConverter.formatPrice(packPurch);
        if (qtyCarton > 1) {
          _cartonPurchasePriceController.text = UnitConverter.formatPrice(packPurch * qtyCarton);
        }
      } else {
        final singleSell = double.tryParse(_unitSellingPriceController.text) ?? 0;
        final packSell = singleSell * unitsInPack;
        _packSellingPriceController.text = UnitConverter.formatPrice(packSell);
        if (qtyCarton > 1) {
          _cartonSellingPriceController.text = UnitConverter.formatPrice(packSell * qtyCarton);
        }
      }
    } else if (_medicineType == 5) {
      if (qtyCarton > 1) {
        if (isPurchase) {
          final uP = double.tryParse(_unitPurchasePriceController.text) ?? 0;
          _cartonPurchasePriceController.text = UnitConverter.formatPrice(uP * qtyCarton);
        } else {
          final uS = double.tryParse(_unitSellingPriceController.text) ?? 0;
          _cartonSellingPriceController.text = UnitConverter.formatPrice(uS * qtyCarton);
        }
      } else {
        _cartonPurchasePriceController.text = '';
        _cartonSellingPriceController.text = '';
      }
    } else if (_medicineType == 2) {
      final needlesPerPack = _qtyPerPack();
      if (isPurchase) {
        final needlePurch = double.tryParse(_unitPurchasePriceController.text) ?? 0;
        final packPurch = needlePurch * needlesPerPack;
        _packPurchasePriceController.text = UnitConverter.formatPrice(packPurch);
        if (qtyCarton > 0) {
          _cartonPurchasePriceController.text = UnitConverter.formatPrice(packPurch * qtyCarton);
        }
      } else {
        final needleSell = double.tryParse(_unitSellingPriceController.text) ?? 0;
        final packSell = needleSell * needlesPerPack;
        _packSellingPriceController.text = UnitConverter.formatPrice(packSell);
        if (qtyCarton > 0) {
          _cartonSellingPriceController.text = UnitConverter.formatPrice(packSell * qtyCarton);
        }
      }
    } else if (_medicineType == 3 || _medicineType == 4) {
      final unitsPerCarton = qtyCarton > 0 ? qtyCarton : 1;
      if (isPurchase) {
        final unitPurch = double.tryParse(_unitPurchasePriceController.text) ?? 0;
        _cartonPurchasePriceController.text = UnitConverter.formatPrice(unitPurch * unitsPerCarton);
      } else {
        final unitSell = double.tryParse(_unitSellingPriceController.text) ?? 0;
        _cartonSellingPriceController.text = UnitConverter.formatPrice(unitSell * unitsPerCarton);
      }
    }
    if (mounted) setState(() {});
  }

  void _recalculateFromCarton({bool updateBoth = false}) {
    final qtyCarton = _qtyPerCarton() > 0 ? _qtyPerCarton() : 1;
    if (_medicineType == 5) {
      if (_qtyPerCarton() > 1) {
        final cartonSell = double.tryParse(_cartonSellingPriceController.text) ?? 0;
        final cartonPurch = double.tryParse(_cartonPurchasePriceController.text) ?? (cartonSell * 0.8);
        if (cartonSell > 0) _unitSellingPriceController.text = UnitConverter.formatPrice(cartonSell / qtyCarton);
        if (updateBoth && cartonPurch > 0) {
          _unitPurchasePriceController.text = UnitConverter.formatPrice(cartonPurch / qtyCarton);
        }
      }
    } else if (_medicineType == 6 || _medicineType == 7) {
      if (_qtyPerCarton() > 1) {
        final cartonSell = double.tryParse(_cartonSellingPriceController.text) ?? 0;
        _packSellingPriceController.text = UnitConverter.formatPrice(cartonSell / qtyCarton);
        if (updateBoth) {
          final cartonPurch = double.tryParse(_cartonPurchasePriceController.text) ?? (cartonSell * 0.8);
          _packPurchasePriceController.text = UnitConverter.formatPrice(cartonPurch / qtyCarton);
        }
        _recalculateFromPack(notify: false);
      }
    } else if (_medicineType == 3 || _medicineType == 4) {
      final cartonSell = double.tryParse(_cartonSellingPriceController.text) ?? 0;
      final cartonPurch = double.tryParse(_cartonPurchasePriceController.text) ?? (cartonSell * 0.8);
      _unitSellingPriceController.text = UnitConverter.formatPrice(cartonSell / qtyCarton);
      _unitPurchasePriceController.text = UnitConverter.formatPrice(cartonPurch / qtyCarton);
      _unitController.text = _medicineType == 3 ? 'علبة' : 'حبة';
    } else if (_medicineType == 2) {
      final cartonSell = double.tryParse(_cartonSellingPriceController.text) ?? 0;
      final packSell = cartonSell / qtyCarton;
      _packSellingPriceController.text = UnitConverter.formatPrice(packSell);
      if (updateBoth) {
        final cartonPurch = double.tryParse(_cartonPurchasePriceController.text) ?? (cartonSell * 0.8);
        _packPurchasePriceController.text = UnitConverter.formatPrice(cartonPurch / qtyCarton);
      }
      _recalculateFromPack(notify: false);
    } else if (_medicineType == 1) {
      if (_qtyPerCarton() > 0) {
        final cartonSell = double.tryParse(_cartonSellingPriceController.text) ?? 0;
        _packSellingPriceController.text = UnitConverter.formatPrice(cartonSell / qtyCarton);
        if (updateBoth) {
          final cartonPurch = double.tryParse(_cartonPurchasePriceController.text) ?? (cartonSell * 0.8);
          _packPurchasePriceController.text = UnitConverter.formatPrice(cartonPurch / qtyCarton);
        }
        _recalculateFromPack(notify: false);
      }
    }
    _syncStockBreakdownOnPackingChange();
    if (mounted) setState(() {});
  }

  void _onMedicineTypeChanged(int nextType) {
    final prevType = _medicineType;
    setState(() {
      _medicineType = nextType;
      if (_medicineType == 1) {
        if (_qtyPerPackController.text.isEmpty || (int.tryParse(_qtyPerPackController.text) ?? 0) <= 0) {
          _qtyPerPackController.text = '1';
        }
        if (_qtyPerStripController.text.isEmpty || (int.tryParse(_qtyPerStripController.text) ?? 0) <= 0) {
          _qtyPerStripController.text = '10';
        }
        if (prevType == 0 || (double.tryParse(_packSellingPriceController.text) ?? 0) <= 0) {
          if ((double.tryParse(_unitSellingPriceController.text) ?? 0) > 0) {
            _packSellingPriceController.text = _unitSellingPriceController.text;
          }
          if ((double.tryParse(_unitPurchasePriceController.text) ?? 0) > 0 &&
              (double.tryParse(_packPurchasePriceController.text) ?? 0) <= 0) {
            _packPurchasePriceController.text = _unitPurchasePriceController.text;
          }
        }
        _recalculateFromPack(notify: false);
      } else if (_medicineType == 2) {
        if (_qtyPerPackController.text == '1' || _qtyPerPackController.text.isEmpty) {
          _qtyPerPackController.text = '5';
        }
        if (_qtyPerCartonController.text.isEmpty || (int.tryParse(_qtyPerCartonController.text) ?? 0) <= 0) {
          _qtyPerCartonController.text = '10';
        }
        if ((double.tryParse(_packSellingPriceController.text) ?? 0) <= 0 &&
            (double.tryParse(_unitSellingPriceController.text) ?? 0) > 0) {
          _packSellingPriceController.text = _unitSellingPriceController.text;
          _packPurchasePriceController.text = _unitPurchasePriceController.text;
        }
        _recalculateFromPack(notify: false);
      } else if (_medicineType == 3) {
        if (_qtyPerCartonController.text.isEmpty || (int.tryParse(_qtyPerCartonController.text) ?? 0) <= 0) {
          _qtyPerCartonController.text = '12';
        }
        _unitController.text = 'علبة';
        if ((double.tryParse(_unitSellingPriceController.text) ?? 0) > 0) {
          final qC = _qtyPerCarton() > 0 ? _qtyPerCarton() : 12;
          final uS = double.tryParse(_unitSellingPriceController.text) ?? 0;
          final uP = double.tryParse(_unitPurchasePriceController.text) ?? (uS * 0.8);
          _cartonSellingPriceController.text = UnitConverter.formatPrice(uS * qC);
          _cartonPurchasePriceController.text = UnitConverter.formatPrice(uP * qC);
        } else {
          _recalculateFromCarton(updateBoth: true);
        }
      } else if (_medicineType == 4) {
        if (_qtyPerCartonController.text.isEmpty || (int.tryParse(_qtyPerCartonController.text) ?? 0) <= 0) {
          _qtyPerCartonController.text = '100';
        }
        _unitController.text = 'حبة';
        if ((double.tryParse(_unitSellingPriceController.text) ?? 0) > 0) {
          final qC = _qtyPerCarton() > 0 ? _qtyPerCarton() : 100;
          final uS = double.tryParse(_unitSellingPriceController.text) ?? 0;
          final uP = double.tryParse(_unitPurchasePriceController.text) ?? (uS * 0.8);
          _cartonSellingPriceController.text = UnitConverter.formatPrice(uS * qC);
          _cartonPurchasePriceController.text = UnitConverter.formatPrice(uP * qC);
        } else {
          _recalculateFromCarton(updateBoth: true);
        }
      } else if (_medicineType == 8) {
        // فوارات / ظروف (Sachets / Effervescents): علبة = X ظرف
        _qtyPerStripController.text = '1';
        if ((int.tryParse(_qtyPerPackController.text) ?? 1) <= 1) {
          _qtyPerPackController.text = '10';
        }
        if (_unitController.text.trim().isEmpty || _unitController.text.trim() == 'حبة') {
          _unitController.text = 'ظرف';
        }
        if ((double.tryParse(_packSellingPriceController.text) ?? 0) <= 0 &&
            (double.tryParse(_unitSellingPriceController.text) ?? 0) > 0) {
          _packSellingPriceController.text = _unitSellingPriceController.text;
          _packPurchasePriceController.text = _unitPurchasePriceController.text;
        }
        _recalculateFromPack(notify: false);
      } else {
        // نوع 0: مراهم وأخرى
        if (_unitController.text.trim().isEmpty || _unitController.text == 'حبة' || _unitController.text == 'حبة (إبرة)') {
          _unitController.text = widget.existing?.unit.isNotEmpty == true ? widget.existing!.unit : 'علبة';
        }
      }
      _syncStockBreakdownOnPackingChange();
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nameEnController.dispose();
    _scientificController.dispose();
    _unitController.dispose();
    _cartonPurchasePriceController.dispose();
    _cartonSellingPriceController.dispose();
    _packPurchasePriceController.dispose();
    _packSellingPriceController.dispose();
    _stripPurchasePriceController.dispose();
    _stripSellingPriceController.dispose();
    _unitPurchasePriceController.dispose();
    _unitSellingPriceController.dispose();
    _qtyPerCartonController.dispose();
    _qtyPerPackController.dispose();
    _qtyPerStripController.dispose();
    _stockCartonsController.dispose();
    _stockPacksController.dispose();
    _stockStripsController.dispose();
    _stockPillsController.dispose();
    _batchNumberController.dispose();
    _reorderLevelController.dispose();
    _reserve1Controller.dispose();
    _reserve2Controller.dispose();
    _reserve3Controller.dispose();
    super.dispose();
  }

  String _normalizeDigits(String input) {
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    var out = input.trim().replaceAll('٫', '.').replaceAll(',', '.');
    for (var i = 0; i < 10; i++) {
      out = out.replaceAll(arabic[i], '$i').replaceAll(persian[i], '$i');
    }
    return out;
  }

  Future<void> _save() async {
    final normalizedUnitPurchase = _normalizeDigits(_unitPurchasePriceController.text);
    final normalizedUnitSelling = _normalizeDigits(_unitSellingPriceController.text);
    final normalizedReorder = _normalizeDigits(_reorderLevelController.text);

    final result = MedicinesController.validate(
      nameAr: _nameController.text,
      purchasePriceText: normalizedUnitPurchase,
      sellingPriceText: normalizedUnitSelling,
      reorderLevelText: normalizedReorder,
    );
    setState(() {
      _nameError = result.nameError;
      _purchaseError = result.purchasePriceError;
      _sellingError = result.sellingPriceError;
      _reorderError = result.reorderLevelError;
    });
    if (!result.isValid) {
      final firstMsg = result.nameError ??
          result.sellingPriceError ??
          result.purchasePriceError ??
          result.reorderLevelError ??
          'يرجى مراجعة البيانات المدخلة';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: Colors.red, content: Text(firstMsg)),
      );
      return;
    }

    setState(() => _isSaving = true);

    final unitPurchase = double.parse(normalizedUnitPurchase);
    final unitSelling = double.parse(normalizedUnitSelling);

    final int? qCarton = (_medicineType >= 1 && _medicineType <= 8)
        ? _qtyPerCartonOrNull()
        : null;
    final int qPack = (_medicineType == 1 || _medicineType == 2 || _medicineType == 6 || _medicineType == 7 || _medicineType == 8)
        ? _qtyPerPack()
        : 1;
    final int qStrip = (_medicineType == 1) ? _qtyPerStrip() : 1;

    final double? cartonPurchase = (qCarton != null && qCarton > 0)
        ? double.tryParse(_normalizeDigits(_cartonPurchasePriceController.text))
        : null;
    final double? cartonSelling = (qCarton != null && qCarton > 0)
        ? double.tryParse(_normalizeDigits(_cartonSellingPriceController.text))
        : null;
    final double? packPurchase = (_medicineType == 1 || _medicineType == 2 || _medicineType == 6 || _medicineType == 7 || _medicineType == 8)
        ? double.tryParse(_normalizeDigits(_packPurchasePriceController.text))
        : null;
    final double? packSelling = (_medicineType == 1 || _medicineType == 2 || _medicineType == 6 || _medicineType == 7 || _medicineType == 8)
        ? double.tryParse(_normalizeDigits(_packSellingPriceController.text))
        : null;
    final double? stripPurchase = (_medicineType == 1)
        ? double.tryParse(_normalizeDigits(_stripPurchasePriceController.text))
        : null;
    final double? stripSelling = (_medicineType == 1)
        ? double.tryParse(_normalizeDigits(_stripSellingPriceController.text))
        : null;

    bool ok = false;
    String? saveError;

    try {
      final currentUser = ref.read(authNotifierProvider).user;

      if (_isEditMode) {
        final existing = widget.existing!;
        final updatedEntity = MedicineEntity(
          id: existing.id,
          nameAr: _nameController.text.trim(),
          nameEn: _nameEnController.text.trim().isEmpty ? null : _nameEnController.text.trim(),
          nameScientific: _scientificController.text.trim().isEmpty ? null : _scientificController.text.trim(),
          categoryId: _categoryId,
          categoryName: existing.categoryName,
          companyId: _companyId,
          companyName: existing.companyName,
          supplierId: _supplierId,
          supplierName: existing.supplierName,
          sku: existing.sku,
          barcode: existing.barcode,
          unit: _unitController.text.trim().isEmpty ? 'حبة' : _unitController.text.trim(),
          purchasePrice: unitPurchase,
          sellingPrice: unitSelling,
          qtyPerPack: qPack,
          qtyPerStrip: qStrip,
          qtyPerCarton: qCarton,
          packPurchasePrice: packPurchase,
          packSellingPrice: packSelling,
          stripPurchasePrice: stripPurchase,
          stripSellingPrice: stripSelling,
          cartonPurchasePrice: cartonPurchase,
          cartonSellingPrice: cartonSelling,
          reorderLevel: int.parse(normalizedReorder),
          isActive: existing.isActive,
          reserveField1: _reserve1Controller.text.trim().isEmpty ? null : _reserve1Controller.text.trim(),
          reserveField2: _reserve2Controller.text.trim().isEmpty ? null : _reserve2Controller.text.trim(),
          reserveField3: _reserve3Controller.text.trim().isEmpty ? null : _reserve3Controller.text.trim(),
          medicineType: _medicineType,
        );

        // الحفظ المباشر عبر المستودع لتفادي تعارض AutoDispose ولحفظ فوري وسريع
        await UpdateMedicineUseCase(sl<MedicinesRepository>())
            .call(updatedEntity, changedByUserId: currentUser?.id);

        // تحديث كمية وبيانات الدفعة في المخزون عند الفتح من المخزون
        final stock = widget.stockContext;
        if (stock != null && stock.batchId != null) {
          final canEditInventory = currentUser?.can(AppPermission.editInventory) ?? true;
          final canEditPrice = currentUser?.can(AppPermission.editPrices) ?? true;

          final newQty = _userEditedStockQty ? _computedStockTotal : stock.totalQuantity;
          final newBatchNumber = _batchNumberController.text.trim().isEmpty
              ? null
              : _batchNumberController.text.trim();
          final qtyChanged = canEditInventory && newQty != stock.totalQuantity;
          final metaChanged = canEditInventory &&
              (_batchExpiryDate != stock.expiryDate || newBatchNumber != stock.batchNumber);
          final batchCostMismatch = canEditPrice &&
              (stock.batchPurchasePrice == null ||
                  (stock.batchPurchasePrice! - unitPurchase).abs() > 0.01);

          if (qtyChanged || metaChanged || batchCostMismatch) {
            await sl<InventoryRepository>().updateBatchDetails(
              batchId: stock.batchId!,
              medicineId: stock.medicineId,
              newQuantity: qtyChanged ? newQty : stock.totalQuantity,
              expiryDate: canEditInventory ? _batchExpiryDate : stock.expiryDate,
              batchNumber: canEditInventory ? newBatchNumber : stock.batchNumber,
              purchasePrice: canEditPrice ? unitPurchase : stock.batchPurchasePrice,
              userId: currentUser?.id,
            );
          }
        }

        // تحديث قوائم المخزون والأدوية إن كانت نشطة
        try {
          ref.invalidate(inventoryNotifierProvider);
        } catch (_) {}
        try {
          ref.invalidate(medicinesNotifierProvider);
        } catch (_) {}

        ok = true;
      } else {
        ok = await ref.read(medicinesNotifierProvider.notifier).addMedicine(
              nameAr: _nameController.text,
              nameEn: _nameEnController.text.isEmpty ? null : _nameEnController.text,
              nameScientific: _scientificController.text.isEmpty ? null : _scientificController.text,
              categoryId: _categoryId,
              companyId: _companyId,
              supplierId: _supplierId,
              unit: _unitController.text,
              purchasePrice: unitPurchase,
              sellingPrice: unitSelling,
              qtyPerCarton: qCarton,
              qtyPerPack: qPack,
              qtyPerStrip: qStrip,
              cartonPurchasePrice: cartonPurchase,
              cartonSellingPrice: cartonSelling,
              packPurchasePrice: packPurchase,
              packSellingPrice: packSelling,
              stripPurchasePrice: stripPurchase,
              stripSellingPrice: stripSelling,
              reorderLevel: int.parse(normalizedReorder),
              reserveField1: _reserve1Controller.text,
              reserveField2: _reserve2Controller.text,
              reserveField3: _reserve3Controller.text,
              medicineType: _medicineType,
            );
        if (!ok) {
          saveError = 'تعذر إضافة الدواء، تحقق من البيانات المدخلة';
        }
      }
    } catch (e, st) {
      debugPrint('Error saving medicine edits: $e\n$st');
      ok = false;
      saveError = 'حدث خطأ أثناء حفظ التعديلات: $e';
    }

    if (mounted) {
      setState(() => _isSaving = false);
      if (ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade700,
            content: Text(
              _isEditMode ? 'تم حفظ التعديلات وتحديث المخزون بنجاح' : 'تم حفظ الدواء بنجاح',
            ),
          ),
        );
        Navigator.pop(context, true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: Text(saveError ?? 'تعذر حفظ التعديلات، يرجى المحاولة مجدداً'),
          ),
        );
      }
    }
  }

  void _switchProductDomain(bool cosmetic) {
    if (_isCosmeticMode == cosmetic) return;
    setState(() {
      _isCosmeticMode = cosmetic;
      if (cosmetic) {
        _applyCosmeticProfile(_selectedCosmeticProfile, notify: false);
      } else {
        _reserve1Controller.text = '';
        _medicineType = 1;
        _unitController.text = 'حبة';
        if ((int.tryParse(_qtyPerPackController.text) ?? 0) <= 0 || (int.tryParse(_qtyPerPackController.text) ?? 0) > 20) {
          _qtyPerPackController.text = '1';
        }
        if ((int.tryParse(_qtyPerStripController.text) ?? 0) <= 1) {
          _qtyPerStripController.text = '10';
        }
        _recalculateFromPack(notify: false);
      }
      _syncStockBreakdownOnPackingChange();
    });
  }

  void _applyCosmeticProfile(CosmeticProductProfile profile, {bool notify = true}) {
    void update() {
      _selectedCosmeticProfile = profile;
      _reserve1Controller.text = profile.labelAr;
      _medicineType = profile.defaultMedicineType;
      _unitController.text = profile.unitLabelAr;
      _qtyPerStripController.text = '1';
      if (_medicineType == 6 || _medicineType == 7) {
        _qtyPerPackController.text = profile.defaultQtyPerPack.toString();
        if ((double.tryParse(_packSellingPriceController.text) ?? 0) <= 0) {
          final uS = double.tryParse(_unitSellingPriceController.text) ?? 0;
          _packSellingPriceController.text = uS > 0 ? UnitConverter.formatPrice(uS) : '1000';
          final uP = double.tryParse(_unitPurchasePriceController.text) ?? 0;
          _packPurchasePriceController.text = uP > 0 ? UnitConverter.formatPrice(uP) : '800';
        }
        _recalculateFromPack(notify: false);
      } else {
        _qtyPerPackController.text = '1';
        if ((double.tryParse(_unitSellingPriceController.text) ?? 0) <= 0) {
          final pS = double.tryParse(_packSellingPriceController.text) ?? 0;
          _unitSellingPriceController.text = pS > 0 ? UnitConverter.formatPrice(pS) : '1000';
          final pP = double.tryParse(_packPurchasePriceController.text) ?? 0;
          _unitPurchasePriceController.text = pP > 0 ? UnitConverter.formatPrice(pP) : '800';
        }
      }
      _syncStockBreakdownOnPackingChange();
    }

    if (notify) {
      setState(update);
    } else {
      update();
    }
  }

  void _toggleCosmeticLooseSale(bool enableLoose) {
    setState(() {
      if (enableLoose) {
        _medicineType = _selectedCosmeticProfile.key == 'perfumes' ? 7 : 6;
        _unitController.text = _medicineType == 7 ? 'مل' : _selectedCosmeticProfile.unitLabelAr;
        if ((int.tryParse(_qtyPerPackController.text) ?? 1) <= 1) {
          _qtyPerPackController.text = _selectedCosmeticProfile.defaultQtyPerPack.toString();
        }
        if ((double.tryParse(_packSellingPriceController.text) ?? 0) <= 0 &&
            (double.tryParse(_unitSellingPriceController.text) ?? 0) > 0) {
          _packSellingPriceController.text = _unitSellingPriceController.text;
          _packPurchasePriceController.text = _unitPurchasePriceController.text;
        }
        _recalculateFromPack(notify: false);
      } else {
        _medicineType = 5;
        _unitController.text = _selectedCosmeticProfile.key == 'perfumes'
            ? 'زجاجة'
            : _selectedCosmeticProfile.unitLabelAr;
        _qtyPerPackController.text = '1';
        if ((double.tryParse(_packSellingPriceController.text) ?? 0) > 0) {
          _unitSellingPriceController.text = _packSellingPriceController.text;
          _unitPurchasePriceController.text = _packPurchasePriceController.text;
        }
      }
      _syncStockBreakdownOnPackingChange();
    });
  }

  @override
  Widget build(BuildContext context) {
    final categoriesState = ref.watch(categoriesNotifierProvider);
    final companiesState = ref.watch(companiesNotifierProvider);
    final suppliersState = ref.watch(suppliersNotifierProvider);
    final currentUser = ref.watch(authNotifierProvider).user;

    final canEditPrice = !_isEditMode || (currentUser?.can(AppPermission.editPrices) ?? false);
    final canEditInventory = currentUser?.can(AppPermission.editInventory) ?? false;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _isCosmeticMode
                ? (_isEditMode ? 'تعديل صنف تجميل / أطفال / حفاضات' : 'إضافة صنف تجميل / عناية / أطفال / حفاضات')
                : (_isEditMode ? 'تعديل دواء' : 'إضافة دواء جديد'),
          ),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // محوّل القسم الرئيسي: أدوية وعلاجات vs مستحضرات تجميل وأطفال وحفاضات
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _isCosmeticMode ? const Color(0xFFFDF2F8) : const Color(0xFFF0FDFA),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _isCosmeticMode ? const Color(0xFFF9A8D4) : const Color(0xFF99F6E4),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment<bool>(
                            value: false,
                            label: Text('💊 قسم الأدوية والعلاجات'),
                          ),
                          ButtonSegment<bool>(
                            value: true,
                            label: Text('🧴 قسم التجميل والأطفال والحفاضات والعطور'),
                          ),
                        ],
                        selected: {_isCosmeticMode},
                        onSelectionChanged: (s) => _switchProductDomain(s.first),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              Text(
                _isCosmeticMode ? '1. بيانات الصنف (التجميل / الأطفال / العناية):' : '1. المعلومات الأساسية:',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Column(
                  children: [
                    TextField(
                      controller: _nameController,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: _isCosmeticMode ? 'اسم الصنف بالعربي * (مثال: بامبرز مقاس 4 / حليب نان 1 / عطر...)' : 'الاسم العربي *',
                        errorText: _nameError,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _nameEnController,
                            decoration: const InputDecoration(labelText: 'الاسم الإنجليزي (اختياري)', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _isCosmeticMode
                              ? TextField(
                                  controller: _reserve3Controller,
                                  decoration: const InputDecoration(
                                    labelText: 'الماركة / النكهة / المرحلة (اختياري)',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                )
                              : TextField(
                                  controller: _scientificController,
                                  onChanged: (_) => setState(() {}),
                                  decoration: const InputDecoration(
                                    labelText: 'الاسم العلمي (اختياري)',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                        ),
                      ],
                    ),
                    if (_isCosmeticMode) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _reserve2Controller,
                        decoration: InputDecoration(
                          labelText: _selectedCosmeticProfile.sizeFieldLabelAr,
                          border: const OutlineInputBorder(),
                          isDense: true,
                          prefixIcon: const Icon(Icons.straighten_rounded, size: 18),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ..._selectedCosmeticProfile.sizePresets.map((preset) {
                              final selected = _reserve2Controller.text.trim() == preset;
                              return ChoiceChip(
                                label: Text(preset, style: const TextStyle(fontSize: 11.5)),
                                selected: selected,
                                onSelected: (_) {
                                  setState(() {
                                    _reserve2Controller.text = preset;
                                    // إذا كان عطر تعبئة بالملي، نضبط سعة الزجاجة تلقائياً من الرقم بالملي
                                    if (_medicineType == 7) {
                                      final m = RegExp(r'(\d+)').firstMatch(preset);
                                      if (m != null) {
                                        _qtyPerPackController.text = m.group(1)!;
                                        _recalculateFromPack(notify: false);
                                      }
                                    }
                                  });
                                },
                              );
                            }),
                            ActionChip(
                              avatar: const Icon(Icons.edit_note_rounded, size: 16, color: Color(0xFF0F766E)),
                              label: const Text(
                                '+ إضافة / تعديل مرحلة أو وزن',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF0F766E)),
                              ),
                              backgroundColor: const Color(0xFFF0FDFA),
                              side: const BorderSide(color: Color(0xFF99F6E4)),
                              onPressed: _openManageSizePresetsDialog,
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            value: categoriesState.items.any((c) => c.id == _categoryId) ? _categoryId : null,
                            decoration: const InputDecoration(labelText: 'التصنيف (اختياري)', border: OutlineInputBorder(), isDense: true),
                            items: categoriesState.items.map((c) => DropdownMenuItem(value: c.id, child: Text(c.name))).toList(),
                            onChanged: (value) => setState(() => _categoryId = value),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SearchableEntityField(
                            label: 'الشركة المصنّعة (بحث فوري)',
                            selectedText: companiesState.items.where((c) => c.id == _companyId).firstOrNull?.name,
                            placeholder: 'اضغط للبحث عن شركة أو إضافتها...',
                            icon: Icons.business_rounded,
                            onClear: _companyId != null ? () => setState(() => _companyId = null) : null,
                            onTap: () async {
                              final picked = await SearchableCompanyPicker.show(
                                context,
                                allCompanies: companiesState.items,
                                currentSelectedId: _companyId,
                                onAddNewCompany: (name) async {
                                  final ok = await ref.read(companiesNotifierProvider.notifier).add(name);
                                  if (ok) {
                                    await ref.read(companiesNotifierProvider.notifier).loadAll();
                                    final updated = ref.read(companiesNotifierProvider).items;
                                    final created = updated.where((c) => c.name.trim() == name.trim()).firstOrNull;
                                    if (created != null && mounted) {
                                      setState(() => _companyId = created.id);
                                    }
                                  }
                                },
                              );
                              if (picked != null && mounted) {
                                setState(() => _companyId = picked.id);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SearchableEntityField(
                            label: 'المورّد / الوكيل (بحث فوري)',
                            selectedText: suppliersState.items.where((s) => s.id == _supplierId).firstOrNull?.name,
                            placeholder: 'اضغط للبحث عن مورد أو إضافته...',
                            icon: Icons.local_shipping_outlined,
                            onClear: _supplierId != null ? () => setState(() => _supplierId = null) : null,
                            onTap: () async {
                              final picked = await SearchableSupplierPicker.show(
                                context,
                                allSuppliers: suppliersState.items,
                                currentSelectedId: _supplierId,
                                onAddNewSupplier: (name, phone) async {
                                  final ok = await ref.read(suppliersNotifierProvider.notifier).add(name: name, contactInfo: phone);
                                  if (ok) {
                                    await ref.read(suppliersNotifierProvider.notifier).loadAll();
                                    final updated = ref.read(suppliersNotifierProvider).items;
                                    final created = updated.where((s) => s.name.trim() == name.trim()).firstOrNull;
                                    if (created != null && mounted) {
                                      setState(() => _supplierId = created.id);
                                    }
                                  }
                                },
                              );
                              if (picked != null && mounted) {
                                setState(() => _supplierId = picked.id);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),
              if (_isCosmeticMode) ...[
                Row(
                  children: [
                    const Text('2. نوع الصنف التجميلي / الأطفال / العناية:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () => _openAddOrEditCosmeticTypeDialog(existing: _selectedCosmeticProfile),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('تعديل النوع المحدد', style: TextStyle(fontSize: 12)),
                    ),
                    const SizedBox(width: 4),
                    FilledButton.tonalIcon(
                      onPressed: () => _openAddOrEditCosmeticTypeDialog(),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('+ إضافة نوع صنف جديد', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _allCosmeticProfiles.map((prof) {
                    final isSelected = _selectedCosmeticProfile.key == prof.key;
                    return ChoiceChip(
                      avatar: Icon(
                        prof.icon,
                        size: 18,
                        color: isSelected ? Colors.white : const Color(0xFF0F766E),
                      ),
                      label: Text(
                        prof.labelAr,
                        style: TextStyle(
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                          color: isSelected ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                      selected: isSelected,
                      selectedColor: const Color(0xFF0F766E),
                      backgroundColor: Colors.white,
                      side: BorderSide(color: isSelected ? const Color(0xFF0F766E) : Colors.grey.shade300),
                      onSelected: (_) => _applyCosmeticProfile(prof),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDFA),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF99F6E4)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline_rounded, size: 18, color: Color(0xFF0F766E)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _selectedCosmeticProfile.packingRuleHintAr,
                          style: const TextStyle(fontSize: 12.5, color: Color(0xFF115E59), fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                Row(
                  children: [
                    const Text('2. تصنيف وشكل الدواء (مع اختصار الفوارات / الظروف والأشكال المخصصة):',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const Spacer(),
                    if (_selectedCustomMedicineForm != null && _selectedCustomMedicineForm!.isCustom)
                      TextButton.icon(
                        onPressed: () => _openAddOrEditMedicineFormDialog(existing: _selectedCustomMedicineForm),
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('تعديل الشكل المحدد', style: TextStyle(fontSize: 12)),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: () => _openAddOrEditMedicineFormDialog(),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('+ إضافة شكل / تعبئة مخصصة', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _allMedicineForms.map((form) {
                    final isSelected = (_selectedCustomMedicineForm != null)
                        ? _selectedCustomMedicineForm!.key == form.key
                        : _medicineType == form.medicineType;
                    return ChoiceChip(
                      avatar: Icon(
                        form.medicineType == 8
                            ? Icons.bubble_chart_rounded
                            : (form.medicineType == 1
                                ? Icons.medication_rounded
                                : (form.medicineType == 2
                                    ? Icons.colorize_outlined
                                    : (form.medicineType == 3
                                        ? Icons.water_drop_outlined
                                        : Icons.medical_services_outlined))),
                        size: 17,
                        color: isSelected ? Colors.white : const Color(0xFF0F766E),
                      ),
                      label: Text(
                        form.labelAr,
                        style: TextStyle(
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                          color: isSelected ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                      selected: isSelected,
                      selectedColor: const Color(0xFF0F766E),
                      backgroundColor: Colors.white,
                      side: BorderSide(color: isSelected ? const Color(0xFF0F766E) : Colors.grey.shade300),
                      onSelected: (_) => _applyMedicineFormPreset(form),
                    );
                  }).toList(),
                ),
              ],

              const SizedBox(height: 24),
              const Text('3. التعبئة والتسعير (محاسبة ذكية تلقائية متطابقة):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Column(
                  children: [
                    if (!canEditPrice)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Text(
                          'تعديل السعر يتطلب صلاحية "تعديل الأسعار" - غير متاحة لحسابك',
                          style: TextStyle(color: Colors.orange, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),

                    // 1. واجهة الحبوب والأقراص (1)
                    if (_medicineType == 1) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _qtyPerPackController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'كم شريط داخل الباكت؟', border: OutlineInputBorder(), isDense: true),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _qtyPerStripController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'كم حبة داخل الشريط؟', border: OutlineInputBorder(), isDense: true),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _qtyPerCartonController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'كم باكت داخل الكرتون؟ (اختياري)', border: OutlineInputBorder(), isDense: true),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _packPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر شراء الباكت', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _packSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر بيع الباكت', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _stripSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر بيع الشريط (تلقائي)', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromStrip(isPurchase: false),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر بيع الحبة (تلقائي)',
                                errorText: _sellingError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: false),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _stripPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر شراء الشريط (تلقائي)', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromStrip(isPurchase: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر شراء الحبة (تلقائي)',
                                errorText: _purchaseError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: true),
                            ),
                          ),
                        ],
                      ),
                      if (_qtyPerCarton() > 0) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _cartonPurchasePriceController,
                                enabled: canEditPrice,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(labelText: 'سعر شراء الكرتون (تلقائي)', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                                onChanged: (_) => _recalculateFromCarton(updateBoth: true),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _cartonSellingPriceController,
                                enabled: canEditPrice,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(labelText: 'سعر بيع الكرتون (تلقائي)', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                                onChanged: (_) => _recalculateFromCarton(),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],

                    // 8. واجهة الفوارات والظروف (Sachets / Effervescents): علبة = X ظرف (بدون شرائط)
                    if (_medicineType == 8) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDFA),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF99F6E4)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.bubble_chart_rounded, color: Color(0xFF0F766E), size: 18),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'قالب الفوارات / الظروف: علبة = X ظرف (يُباع بالعلبة الكاملة أو بالظرف المفرد بدون شرائط).',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF115E59)),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: const [6, 10, 12, 20, 24].map((cnt) {
                            return ActionChip(
                              label: Text('علبة = $cnt ظرف', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                              onPressed: () {
                                _qtyPerPackController.text = '$cnt';
                                _recalculateFromPack();
                              },
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _qtyPerPackController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'كم ظرف داخل العلبة؟ *', border: OutlineInputBorder(), isDense: true),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitController,
                              decoration: const InputDecoration(labelText: 'اسم الوحدة الصغرى (ظرف / كيس / قرص فوار)', border: OutlineInputBorder(), isDense: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _qtyPerCartonController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'كم علبة داخل الكرتون؟ (اختياري)', border: OutlineInputBorder(), isDense: true),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _packPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر شراء العلبة', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _packSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر بيع العلبة', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _unitPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر شراء الظرف الواحد (تلقائي)',
                                errorText: _purchaseError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر بيع الظرف الواحد (تلقائي)',
                                errorText: _sellingError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: false),
                            ),
                          ),
                        ],
                      ),
                    ],

                    // 2. واجهة الإبر والحقن (2): كرتون + باكت + حبة إبرة
                    if (_medicineType == 2) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _qtyPerCartonController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'كم باكت داخل الكرتون؟', border: OutlineInputBorder(), isDense: true),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _qtyPerPackController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'كم حبة/إبرة داخل الباكت؟', border: OutlineInputBorder(), isDense: true),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _packPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر شراء الباكت', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _packSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر بيع الباكت', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _unitPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر شراء الحبة/الإبرة (تلقائي)',
                                errorText: _purchaseError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر بيع الحبة/الإبرة (تلقائي)',
                                errorText: _sellingError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: false),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _cartonPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر شراء الكرتون (تلقائي)', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromCarton(updateBoth: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _cartonSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر بيع الكرتون (تلقائي)', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromCarton(),
                            ),
                          ),
                        ],
                      ),
                    ],

                    // 3. واجهة أدوية العلب والمعلبات وزجاج ومغذيات (3): كرتون + علبة
                    if (_medicineType == 3) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _qtyPerCartonController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'كم علبة/زجاجة داخل الكرتون؟', border: OutlineInputBorder(), isDense: true),
                              onChanged: (_) => _recalculateFromCarton(updateBoth: true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _cartonPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر شراء الكرتون', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromCarton(updateBoth: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _cartonSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر بيع الكرتون', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromCarton(),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _unitPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر شراء العلبة (تلقائي)',
                                errorText: _purchaseError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر بيع العلبة (تلقائي)',
                                errorText: _sellingError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: false),
                            ),
                          ),
                        ],
                      ),
                    ],

                    // 4. واجهة الفراشات والشرنجات والمستلزمات (4): كرتون + حبة
                    if (_medicineType == 4) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _qtyPerCartonController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'كم حبة داخل الكرتون؟', border: OutlineInputBorder(), isDense: true),
                              onChanged: (_) => _recalculateFromCarton(updateBoth: true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _cartonPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر شراء الكرتون', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromCarton(updateBoth: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _cartonSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر بيع الكرتون', border: OutlineInputBorder(), isDense: true, suffixText: 'ر.ي'),
                              onChanged: (_) => _recalculateFromCarton(),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _unitPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر شراء الحبة (تلقائي)',
                                errorText: _purchaseError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر بيع الحبة (تلقائي)',
                                errorText: _sellingError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: false),
                            ),
                          ),
                        ],
                      ),
                    ],

                    // 5. مراهم وأصناف عامة (0)
                    if (_medicineType == 0) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _unitController,
                              decoration: const InputDecoration(labelText: 'اسم الوحدة (مثال: أنبوب / علبة)', border: OutlineInputBorder(), isDense: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر الشراء',
                                errorText: _purchaseError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر البيع',
                                errorText: _sellingError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],

                    // 6. أصناف التجميل والأطفال بوحدة واحدة فقط (5): حليب أطفال، بيسكي/ريري، رضاعات، مشهيات ومغذيات، مراهم وفازلين، شامبوهات، عطور مغلفة
                    if (_medicineType == 5) ...[
                      if (_selectedCosmeticProfile.allowToggleLooseSale)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(
                            _selectedCosmeticProfile.key == 'perfumes'
                                ? 'تفعيل البيع بالملي (لعطور التعبئة المفتوحة)'
                                : 'تفعيل البيع بالتجزئة (بالباكت أو بالحبة المفردة)',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          subtitle: const Text(
                            'اتركه مغلقاً إذا كان الصنف يُباع بالعبوة/الزجاجة الكاملة فقط.',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          value: false,
                          onChanged: (v) => _toggleCosmeticLooseSale(v),
                        ),
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '🔒 نظام البيع: يُباع بالـ«${_unitController.text.trim().isEmpty ? 'علبة' : _unitController.text.trim()}» الكاملة فقط — بدون شرائط أو تجزئة فرعية في نقطة البيع.',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF92400E)),
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _unitController,
                              decoration: const InputDecoration(
                                labelText: 'وحدة البيع (علبة / عبوة / زجاجة / قطعة)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _qtyPerCartonController,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: 'كم ${_unitController.text.trim().isEmpty ? 'علبة' : _unitController.text.trim()} في الكرتون؟ (اختياري للجملة)',
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: false),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _unitPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر شراء الـ${_unitController.text.trim().isEmpty ? 'علبة' : _unitController.text.trim()}',
                                errorText: _purchaseError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: 'سعر بيع الـ${_unitController.text.trim().isEmpty ? 'علبة' : _unitController.text.trim()}',
                                errorText: _sellingError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: false),
                            ),
                          ),
                        ],
                      ),
                      if (_qtyPerCarton() > 1) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _cartonPurchasePriceController,
                                enabled: canEditPrice,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(
                                  labelText: 'سعر شراء الكرتون (تلقائي)',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                  suffixText: 'ر.ي',
                                ),
                                onChanged: (_) => _recalculateFromCarton(updateBoth: true),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _cartonSellingPriceController,
                                enabled: canEditPrice,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(
                                  labelText: 'سعر بيع الكرتون (تلقائي)',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                  suffixText: 'ر.ي',
                                ),
                                onChanged: (_) => _recalculateFromCarton(),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],

                    // 7. الحفاضات (6: باكت + حبة بدون شرائط) وعطور التعبئة بالملي (7: زجاجة + مل)
                    if (_medicineType == 6 || _medicineType == 7) ...[
                      if (_selectedCosmeticProfile.allowToggleLooseSale)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(
                            _medicineType == 7
                                ? 'وضع عطور التعبئة: البيع بالزجاجة أو بالملي (مل) مفعّل ✓'
                                : 'وضع التجزئة: البيع بالباكت أو بالحبة المفردة مفعّل ✓',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F766E)),
                          ),
                          subtitle: const Text(
                            'أغلق التبديل إذا أردت بيعه كعبوة واحدة كاملة فقط.',
                            style: TextStyle(fontSize: 11.5),
                          ),
                          value: true,
                          onChanged: (v) => _toggleCosmeticLooseSale(v),
                        ),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _qtyPerPackController,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: _medicineType == 7
                                    ? 'سعة الزجاجة بالملي (كم مل في الزجاجة؟)'
                                    : 'كم حبة/قطعة داخل الباكت (الكيس)؟',
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _qtyPerCartonController,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: _medicineType == 7
                                    ? 'كم زجاجة في الكرتون؟ (اختياري)'
                                    : 'كم باكت داخل الكرتون؟ (اختياري)',
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _packPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: _medicineType == 7 ? 'سعر شراء الزجاجة الكاملة' : 'سعر شراء الباكت (الكيس)',
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _packSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: _medicineType == 7 ? 'سعر بيع الزجاجة الكاملة' : 'سعر بيع الباكت (الكيس)',
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromPack(),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _unitPurchasePriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: _medicineType == 7 ? 'تكلفة الملي الواحد (تلقائي)' : 'سعر شراء الحبة المفردة (تلقائي)',
                                errorText: _purchaseError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _unitSellingPriceController,
                              enabled: canEditPrice,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: _medicineType == 7 ? 'سعر بيع الملي الواحد (تلقائي)' : 'سعر بيع الحبة المفردة (تلقائي)',
                                errorText: _sellingError,
                                border: const OutlineInputBorder(),
                                isDense: true,
                                suffixText: 'ر.ي',
                              ),
                              onChanged: (_) => _recalculateFromUnit(isPurchase: false),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              // قسم كمية وبيانات الدفعة بالمخزون (يظهر عند الفتح من المخزون لضمان التطابق التام)
              if (_hasStockContext) ...[
                const SizedBox(height: 24),
                const Text('4. كمية الدفعة وتفاصيلها بالمخزون (متطابقة لحظياً):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.blue.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!canEditInventory)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Text(
                            'تعديل الكميات يتطلب صلاحية "تعديل المخزون" - للعرض فقط',
                            style: TextStyle(color: Colors.orange, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.blue.shade50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'الرصيد الفعلي المعروض بالمخزون: ${UnitConverter.formatQuantity(
                            totalPills: _userEditedStockQty ? _computedStockTotal : widget.stockContext!.totalQuantity,
                            qtyPerCarton: _qtyPerCartonOrNull(),
                            qtyPerPack: _qtyPerPack(),
                            qtyPerStrip: _qtyPerStrip(),
                            medicineType: _medicineType,
                          )}',
                          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blue.shade900),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          if (_medicineType == 2 || _medicineType == 3 || _medicineType == 4 || (_medicineType == 1 && _qtyPerCarton() > 0))
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: TextField(
                                  controller: _stockCartonsController,
                                  enabled: canEditInventory,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'عدد الكراتين', border: OutlineInputBorder(), isDense: true),
                                  onChanged: (_) => setState(() => _userEditedStockQty = true),
                                ),
                              ),
                            ),
                          if (_medicineType == 1 || _medicineType == 2)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: TextField(
                                  controller: _stockPacksController,
                                  enabled: canEditInventory,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'عدد البواكت', border: OutlineInputBorder(), isDense: true),
                                  onChanged: (_) => setState(() => _userEditedStockQty = true),
                                ),
                              ),
                            ),
                          if (_medicineType == 1)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: TextField(
                                  controller: _stockStripsController,
                                  enabled: canEditInventory,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'عدد الأشرطة', border: OutlineInputBorder(), isDense: true),
                                  onChanged: (_) => setState(() => _userEditedStockQty = true),
                                ),
                              ),
                            ),
                          Expanded(
                            child: TextField(
                              controller: _stockPillsController,
                              enabled: canEditInventory,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: _medicineType == 3
                                    ? 'عدد العلب'
                                    : (_medicineType == 2
                                        ? 'عدد الإبر الفردية'
                                        : (_medicineType == 0 ? 'الكمية (${_unitController.text})' : 'عدد الحبات الفردية')),
                                border: const OutlineInputBorder(),
                                isDense: true,
                              ),
                              onChanged: (_) => setState(() => _userEditedStockQty = true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _batchNumberController,
                              enabled: canEditInventory,
                              decoration: const InputDecoration(labelText: 'رقم التشغيلة (Batch No)', border: OutlineInputBorder(), isDense: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: InkWell(
                              onTap: !canEditInventory
                                  ? null
                                  : () async {
                                      final picked = await showDatePicker(
                                        context: context,
                                        initialDate: _batchExpiryDate ?? DateTime.now().add(const Duration(days: 365)),
                                        firstDate: DateTime(2020),
                                        lastDate: DateTime(2100),
                                      );
                                      if (picked != null) {
                                        setState(() => _batchExpiryDate = picked);
                                      }
                                    },
                              child: InputDecorator(
                                decoration: const InputDecoration(
                                  labelText: 'تاريخ انتهاء الصلاحية',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                  prefixIcon: Icon(Icons.calendar_today, size: 18),
                                ),
                                child: Text(
                                  _batchExpiryDate != null ? DateFormat('yyyy-MM-dd').format(_batchExpiryDate!) : 'بدون تاريخ',
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 24),
              Text('${_hasStockContext ? "5" : "4"}. إعدادات أخرى:', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: Column(
                  children: [
                    TextField(
                      controller: _reorderLevelController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: 'حد التنبيه لنقص المخزون', errorText: _reorderError, border: const OutlineInputBorder(), isDense: true),
                    ),
                    if (!_isCosmeticMode) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _reserve1Controller,
                              maxLines: 2,
                              minLines: 1,
                              decoration: const InputDecoration(
                                labelText: 'دواعي الاستعمال / الوصفة السريرية المعتمدة (اختياري)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: TextField(controller: _reserve2Controller, decoration: const InputDecoration(labelText: 'التركيز / الشكل الصيدلاني (اختياري)', border: OutlineInputBorder(), isDense: true))),
                          const SizedBox(width: 12),
                          Expanded(child: TextField(controller: _reserve3Controller, decoration: const InputDecoration(labelText: 'ملاحظات إضافية (اختياري)', border: OutlineInputBorder(), isDense: true))),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              if (_isCosmeticMode) ...[
                // قسم التجميل والأطفال والحفاضات: لا يعرض وصفات أدوية إطلاقاً — يعرض فقط إرشادات العناية الدقيقة للفئات التي تحتاجها (ويخفيها للحفاضات والرضاعات)
                Builder(
                  builder: (context) {
                    final careHint = ProductCatalogProfiles.accurateCareHintForProfile(_selectedCosmeticProfile.key);
                    if (careHint == null || careHint.trim().isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 20),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDFA),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF99F6E4)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.spa_outlined, size: 18, color: Color(0xFF0F766E)),
                                const SizedBox(width: 8),
                                Text(
                                  'إرشادات العناية والاستخدام (${_selectedCosmeticProfile.labelAr} — غير دوائي):',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F766E)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              careHint,
                              style: const TextStyle(fontSize: 12.5, height: 1.5, color: Color(0xFF1E293B)),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ] else ...[
                const SizedBox(height: 24),
                Row(
                  children: [
                    Text('${_hasStockContext ? "6" : "5"}. الوصفة الطبية والجرعات السريرية المعتمدة (للأدوية فقط):', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const Spacer(),
                    OutlinedButton.icon(
                      onPressed: _isGeneratingAiRx ? null : _generateAccurateAiPrescription,
                      icon: _isGeneratingAiRx
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.auto_awesome, size: 16, color: Color(0xFF0F766E)),
                      label: Text(_isGeneratingAiRx ? 'جاري التحليل...' : 'جلب الوصفة الدقيقة بـ Gemini AI', style: const TextStyle(fontSize: 12)),
                    ),
                    if (_isEditMode && widget.existing != null) ...[
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: () => MedicineClinicalDetailsDialog.show(
                          context,
                          medicineId: widget.existing!.id,
                          fallbackName: _nameController.text,
                        ),
                        icon: const Icon(Icons.preview_outlined, size: 18),
                        label: const Text('معاينة بطاقة الوصفة والبدائل'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                Builder(
                  builder: (context) {
                    final profile = MedicineClinicalHelper.getFullClinicalProfile(
                      medicineName: _nameController.text,
                      scientificName: _scientificController.text,
                      rawReserve1: _reserve1Controller.text,
                      medicineType: _medicineType,
                    );
                    final rx = profile.prescription;

                    if (rx.isNonDrugCosmetic) {
                      return Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFDF2F8),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFF9A8D4)),
                        ),
                        child: const Text(
                          '🧴 يبدو أن هذا الصنف من مستحضرات التجميل أو الأطفال — يُفضّل تحويله إلى «قسم التجميل والأطفال والحفاضات» بالأعلى لضبط التعبئة بدون وصفات أدوية.',
                          style: TextStyle(fontSize: 12.5, color: Color(0xFF9D174D), fontWeight: FontWeight.w600),
                        ),
                      );
                    }

                    if (!rx.isMatchedFromClinicalDb) {
                      return Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (rx.indications.trim().isNotEmpty) ...[
                              const Text('الوصفة المدخلة / المولّدة لهذا الدواء:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F766E))),
                              const SizedBox(height: 6),
                              Text(rx.indications, style: const TextStyle(fontSize: 12.5, height: 1.5, color: Color(0xFF1E293B))),
                            ] else
                              const Text(
                                'ℹ️ لا تُعرض جرعات تلقائية عشوائية لحماية دقة الوصفات الطبية. أدخل «الاسم العلمي» بدقة ليتم مطابقته مع الدليل السريري المعتمد، أو اضغط «جلب الوصفة الدقيقة بـ Gemini AI» أو اكتبها يدوياً في خانة دواعي الاستعمال.',
                                style: TextStyle(fontSize: 12.5, height: 1.5, color: Color(0xFF475569)),
                              ),
                          ],
                        ),
                      );
                    }

                    return Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.blue.shade200),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.verified_outlined, size: 16, color: Colors.amber),
                              const SizedBox(width: 6),
                              Text('دواعي الاستعمال المعتمدة:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.amber.shade900)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(rx.indications, style: const TextStyle(fontSize: 12, color: Color(0xFF1E293B))),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              const Icon(Icons.person, size: 16, color: Colors.teal),
                              const SizedBox(width: 6),
                              Text('جرعة البالغين (Adult Dosage):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.teal.shade900)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(rx.adultDosage, style: const TextStyle(fontSize: 12, color: Color(0xFF1E293B))),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              const Icon(Icons.child_care, size: 16, color: Colors.blue),
                              const SizedBox(width: 6),
                              Text('جرعة الأطفال (Pediatric Dosage):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.blue.shade900)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(rx.pediatricDosage, style: const TextStyle(fontSize: 12, color: Color(0xFF1E293B))),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              const Icon(Icons.health_and_safety_outlined, size: 16, color: Colors.indigo),
                              const SizedBox(width: 6),
                              Text('طريقة الاستخدام والإرشادات:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.indigo.shade900)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(rx.instructions, style: const TextStyle(fontSize: 12, color: Color(0xFF1E293B))),
                        ],
                      ),
                    );
                  },
                ),
              ],

              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton.icon(
                  onPressed: _isSaving ? null : _save,
                  icon: _isSaving
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save),
                  label: Text(_isEditMode ? 'حفظ التعديلات' : 'حفظ الصنف', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0F766E),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
