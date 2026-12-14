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
import '../../../../core/services/medicine_clinical_helper.dart';
import '../../../../core/utils/unit_converter.dart';
import '../widgets/medicine_clinical_details_dialog.dart';

class MedicineFormScreen extends ConsumerStatefulWidget {
  final MedicineEntity? existing;
  final StockSummary? stockContext;

  const MedicineFormScreen({
    super.key,
    this.existing,
    this.stockContext,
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
      // الحفاظ على نوع الدواء الحقيقي كما هو مسجل دون تحويل قسري
      _medicineType = e.medicineType == 5 ? 0 : e.medicineType;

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

      final cartonText = (_medicineType == 1 || _medicineType == 0)
          ? (e.qtyPerCarton != null && e.qtyPerCarton! > 0 ? e.qtyPerCarton.toString() : '')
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
    _reserve1Controller = TextEditingController(text: e?.reserveField1 ?? '');
    _reserve2Controller = TextEditingController(text: e?.reserveField2 ?? '');
    _reserve3Controller = TextEditingController(text: e?.reserveField3 ?? '');

    _categoryId = e?.categoryId;
    _companyId = e?.companyId;
    _supplierId = e?.supplierId;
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
    if (_medicineType == 2) {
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
    if (_medicineType == 3 || _medicineType == 4) {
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

    final int? qCarton = (_medicineType == 1 || _medicineType == 2 || _medicineType == 3 || _medicineType == 4)
        ? _qtyPerCartonOrNull()
        : null;
    final int qPack = (_medicineType == 1 || _medicineType == 2) ? _qtyPerPack() : 1;
    final int qStrip = (_medicineType == 1) ? _qtyPerStrip() : 1;

    final double? cartonPurchase = (qCarton != null && qCarton > 0)
        ? double.tryParse(_normalizeDigits(_cartonPurchasePriceController.text))
        : null;
    final double? cartonSelling = (qCarton != null && qCarton > 0)
        ? double.tryParse(_normalizeDigits(_cartonSellingPriceController.text))
        : null;
    final double? packPurchase = (_medicineType == 1 || _medicineType == 2)
        ? double.tryParse(_normalizeDigits(_packPurchasePriceController.text))
        : null;
    final double? packSelling = (_medicineType == 1 || _medicineType == 2)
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
        appBar: AppBar(title: Text(_isEditMode ? 'تعديل دواء' : 'إضافة دواء جديد')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('1. المعلومات الأساسية:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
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
                      decoration: InputDecoration(
                        labelText: 'الاسم العربي *',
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
                          child: TextField(
                            controller: _scientificController,
                            decoration: const InputDecoration(labelText: 'الاسم العلمي (اختياري)', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                      ],
                    ),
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
                          child: DropdownButtonFormField<int>(
                            value: companiesState.items.any((c) => c.id == _companyId) ? _companyId : null,
                            decoration: const InputDecoration(labelText: 'الشركة المصنعة (اختياري)', border: OutlineInputBorder(), isDense: true),
                            items: companiesState.items.map((c) => DropdownMenuItem(value: c.id, child: Text(c.name))).toList(),
                            onChanged: (value) => setState(() => _companyId = value),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            value: suppliersState.items.any((s) => s.id == _supplierId) ? _supplierId : null,
                            decoration: const InputDecoration(labelText: 'المورّد (اختياري)', border: OutlineInputBorder(), isDense: true),
                            items: suppliersState.items.map((s) => DropdownMenuItem(value: s.id, child: Text(s.name))).toList(),
                            onChanged: (value) => setState(() => _supplierId = value),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),
              const Text('2. تصنيف وشكل الدواء:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 12),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 1, label: Text('حبوب وأقراص'), icon: Icon(Icons.circle_outlined)),
                  ButtonSegment(value: 2, label: Text('إبر وحقن'), icon: Icon(Icons.colorize_outlined)),
                  ButtonSegment(value: 3, label: Text('علب وزجاج ومغذيات'), icon: Icon(Icons.water_drop_outlined)),
                  ButtonSegment(value: 4, label: Text('فراشات وشرنجات'), icon: Icon(Icons.medical_services_outlined)),
                  ButtonSegment(value: 0, label: Text('مراهم وأخرى'), icon: Icon(Icons.more_horiz)),
                ],
                selected: {_medicineType},
                onSelectionChanged: (newSet) => _onMedicineTypeChanged(newSet.first),
              ),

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
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'الرصيد الفعلي المعروض بالمخزون: ${UnitConverter.formatQuantity(
                                totalPills: _userEditedStockQty ? _computedStockTotal : widget.stockContext!.totalQuantity,
                                qtyPerCarton: _qtyPerCartonOrNull(),
                                qtyPerPack: _qtyPerPack(),
                                qtyPerStrip: _qtyPerStrip(),
                                medicineType: _medicineType,
                              )}',
                              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blue.shade900),
                            ),
                            Text(
                              'الإجمالي: ${_userEditedStockQty ? _computedStockTotal : widget.stockContext!.totalQuantity} ${_unitController.text}',
                              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.indigo.shade800),
                            ),
                          ],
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
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(child: TextField(controller: _reserve1Controller, decoration: const InputDecoration(labelText: 'دواعي الاستعمال / الوصفة الطبية', border: OutlineInputBorder(), isDense: true))),
                        const SizedBox(width: 12),
                        Expanded(child: TextField(controller: _reserve2Controller, decoration: const InputDecoration(labelText: 'حقل إضافي 2', border: OutlineInputBorder(), isDense: true))),
                        const SizedBox(width: 12),
                        Expanded(child: TextField(controller: _reserve3Controller, decoration: const InputDecoration(labelText: 'حقل إضافي 3', border: OutlineInputBorder(), isDense: true))),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),
              Row(
                children: [
                  Text('${_hasStockContext ? "6" : "5"}. الوصفة الطبية والجرعات السريرية المعتمدة:', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  const Spacer(),
                  if (_isEditMode && widget.existing != null)
                    TextButton.icon(
                      onPressed: () => MedicineClinicalDetailsDialog.show(
                        context,
                        medicineId: widget.existing!.id,
                        fallbackName: _nameController.text,
                      ),
                      icon: const Icon(Icons.preview_outlined, size: 18),
                      label: const Text('معاينة بطاقة الوصفة والبدائل الكاملة'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Builder(
                builder: (context) {
                  final profile = MedicineClinicalHelper.getFullClinicalProfile(
                    medicineName: _nameController.text,
                    scientificName: _scientificController.text,
                    rawReserve1: _reserve1Controller.text,
                  );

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
                            const Icon(Icons.person, size: 16, color: Colors.teal),
                            const SizedBox(width: 6),
                            Text('جرعة البالغين (Adult Dosage):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.teal.shade900)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(profile.prescription.adultDosage, style: const TextStyle(fontSize: 12, color: Color(0xFF1E293B))),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            const Icon(Icons.child_care, size: 16, color: Colors.blue),
                            const SizedBox(width: 6),
                            Text('جرعة الأطفال (Pediatric Dosage):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.blue.shade900)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(profile.prescription.pediatricDosage, style: const TextStyle(fontSize: 12, color: Color(0xFF1E293B))),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            const Icon(Icons.health_and_safety_outlined, size: 16, color: Colors.indigo),
                            const SizedBox(width: 6),
                            Text('طريقة الاستخدام والإرشادات:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.indigo.shade900)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(profile.prescription.instructions, style: const TextStyle(fontSize: 12, color: Color(0xFF1E293B))),
                      ],
                    ),
                  );
                },
              ),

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
