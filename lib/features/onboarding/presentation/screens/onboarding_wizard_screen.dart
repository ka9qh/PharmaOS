// معالج الإعداد والتشغيل والتهيئة لأول مرة - PharmaOS
// يظهر تلقائياً عند أول تفعيل للنظام ليُدخل الصيدلي كافة البيانات الحقيقية خطوة بخطوة:
// 1. بيانات الصيدلية الرسمية
// 2. رصيد درج الصيدلية الافتتاحي والالتزامات السابقة (قيد أونكس رسمي)
// 3. شركات الأدوية المتعامل معها (جدول كامل لـ 856 شركة + اختيار + تعديل + إضافة)
// 4. الموردون والموزعون المتعامل معهم (جدول كامل لـ 275 مورد + اختيار + تعديل + إضافة)
// 5. هيكلية الأجهزة والفروع والنسخ السحابي
// 6. قراءة فواتير الشراء بالذكاء الاصطناعي (اختياري)
// 7. الجرد الأولي للمخزون (جدول كامل لـ 33,558 دواء + اختيار بالباكت/الشريط/الحبة + تعديل + باركود)
// 8. ملخص التهيئة والانطلاق — مع زر "تخطي" مستقل لكل واجهة.

import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' as drift;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../../core/services/device_branch_manager_service.dart';
import '../../../../core/services/gemini_online_ai_service.dart';
import '../../../../core/services/google_drive_service.dart';
import '../../../../core/services/license_service.dart';
import '../../../../core/services/onyx_treasury_guard.dart';
import '../../../../core/services/partnered_entities_service.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../backup/presentation/widgets/google_drive_oauth_dialog.dart';
import '../../../companies/domain/entities/companies_entity.dart';
import '../../../companies/domain/repositories/companies_repository.dart';
import '../../../inventory/domain/repositories/inventory_repository.dart';
import '../../../medicines/domain/entities/medicines_entity.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../medicines/presentation/screens/medicine_form_screen.dart';
import '../../../settings/domain/repositories/settings_repository.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/domain/repositories/suppliers_repository.dart';

class OnboardingWizardScreen extends ConsumerStatefulWidget {
  const OnboardingWizardScreen({super.key});

  @override
  ConsumerState<OnboardingWizardScreen> createState() => _OnboardingWizardScreenState();
}

class _OnboardingWizardScreenState extends ConsumerState<OnboardingWizardScreen> {
  final _scrollController = ScrollController();
  int _currentStep = 0;
  final int _totalSteps = 8;
  bool _isFinishing = false;

  // ---------------- Step 1: Pharmacy Identity ----------------
  final _pharmacyNameCtrl = TextEditingController();
  final _pharmacyPhoneCtrl = TextEditingController();
  final _currencyCtrl = TextEditingController(text: 'ر.ي');
  final _reorderLevelCtrl = TextEditingController(text: '5');
  String _activatedLicenseKey = '';
  String _activatedLicenseType = 'single';

  // ---------------- Step 2: Opening Drawer Cash & Previous Debts (Onyx) ----------------
  final _openingDrawerCashCtrl = TextEditingController(text: '0');
  final _debtCreditorCtrl = TextEditingController();
  final _debtReasonCtrl = TextEditingController();
  final _debtAmountCtrl = TextEditingController();
  final List<ExternalDebtItem> _openingDebts = [];
  bool _openingCashRecorded = false;
  double _recordedOpeningCash = 0.0;

  // ---------------- Step 3: Companies (Real Full Paginated Table) ----------------
  List<CompanyEntity> _allCompanies = [];
  final Set<int> _selectedCompanyIds = {};
  final _companySearchCtrl = TextEditingController();
  final _newCompanyCtrl = TextEditingController();
  bool _loadingCompanies = false;
  bool _showCompaniesTable = true;
  bool _showSelectedCompaniesOnly = false;
  int _companiesPage = 0;
  static const int _companiesPageSize = 50;

  // ---------------- Step 4: Suppliers (Real Full Paginated Table) ----------------
  List<SupplierEntity> _allSuppliers = [];
  final Set<int> _selectedSupplierIds = {};
  final _supplierSearchCtrl = TextEditingController();
  final _newSupplierNameCtrl = TextEditingController();
  final _newSupplierPhoneCtrl = TextEditingController();
  bool _loadingSuppliers = false;
  bool _showSuppliersTable = true;
  bool _showSelectedSuppliersOnly = false;
  int _suppliersPage = 0;
  static const int _suppliersPageSize = 50;

  // ---------------- Step 5: Devices, Branches & Real Google Drive OAuth2 ----------------
  TopologyMode _topologyMode = TopologyMode.singleDevice;
  final List<DeviceConfig> _wizardDevices = [];
  final _newDeviceNameCtrl = TextEditingController();
  bool _isConnectingCloud = false;
  bool _isDriveReallyConnected = false;
  String _driveVerifiedEmail = '';
  String _driveVerifiedName = '';
  String? _cloudMessage;
  bool _cloudMsgIsError = false;

  // ---------------- Step 6: AI Invoice Scanner ----------------
  File? _invoiceImageFile;
  bool _isAnalyzingInvoice = false;
  String? _aiErrorMsg;
  List<Map<String, dynamic>> _extractedInvoiceItems = [];

  // ---------------- Step 7: Real Full Paginated Medicines Table + Pack/Strip/Pill Audit ----------------
  final _medSearchCtrl = TextEditingController();
  List<MedicineEntity> _pagedMedicines = [];
  int _totalMedicinesCount = 0;
  int _medicinesPage = 0;
  static const int _medicinesPageSize = 25;
  bool _loadingMedicinesTable = false;
  bool _showMedicinesTable = true;
  MedicineEntity? _selectedMedicine;

  final _stripsPerPackCtrl = TextEditingController(text: '2');
  final _pillsPerStripCtrl = TextEditingController(text: '10');
  final _qtyPacksCtrl = TextEditingController(text: '1');
  final _qtyStripsCtrl = TextEditingController(text: '0');
  final _qtyPillsCtrl = TextEditingController(text: '0');
  final _packPurchasePriceCtrl = TextEditingController();
  final _packSellingPriceCtrl = TextEditingController();
  final _barcodeCtrl = TextEditingController();
  final _batchNoCtrl = TextEditingController();
  DateTime _expiryDate = DateTime.now().add(const Duration(days: 365));
  bool _savingStockItem = false;
  final List<Map<String, dynamic>> _savedStockItems = [];

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _pharmacyNameCtrl.dispose();
    _pharmacyPhoneCtrl.dispose();
    _currencyCtrl.dispose();
    _reorderLevelCtrl.dispose();
    _openingDrawerCashCtrl.dispose();
    _debtCreditorCtrl.dispose();
    _debtReasonCtrl.dispose();
    _debtAmountCtrl.dispose();
    _companySearchCtrl.dispose();
    _newCompanyCtrl.dispose();
    _supplierSearchCtrl.dispose();
    _newSupplierNameCtrl.dispose();
    _newSupplierPhoneCtrl.dispose();
    _newDeviceNameCtrl.dispose();
    _medSearchCtrl.dispose();
    _stripsPerPackCtrl.dispose();
    _pillsPerStripCtrl.dispose();
    _qtyPacksCtrl.dispose();
    _qtyStripsCtrl.dispose();
    _qtyPillsCtrl.dispose();
    _packPurchasePriceCtrl.dispose();
    _packSellingPriceCtrl.dispose();
    _barcodeCtrl.dispose();
    _batchNoCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    try {
      final tenant = await LicenseService.getTenantConfig();
      final settings = await sl<SettingsRepository>().load();
      final devices = await DeviceBranchManagerService.getDevices();
      final topology = await DeviceBranchManagerService.getTopologyMode();
      final partneredCompanies = await PartneredEntitiesService.getPartneredCompanyIds();
      final partneredSuppliers = await PartneredEntitiesService.getPartneredSupplierIds();
      final driveInfo = await GoogleDriveService.getDriveInfo();

      if (!mounted) return;
      setState(() {
        _isDriveReallyConnected = driveInfo['isConnected'] == true;
        _driveVerifiedEmail = (driveInfo['email'] ?? '').toString();
        _driveVerifiedName = (driveInfo['displayName'] ?? '').toString();
        _activatedLicenseKey = tenant.licenseKey;
        _activatedLicenseType = tenant.licenseType;
        _pharmacyNameCtrl.text = settings.pharmacyName.trim().isNotEmpty
            ? settings.pharmacyName
            : (tenant.pharmacyName.trim().isNotEmpty && tenant.pharmacyName != 'غير مفعل'
                ? tenant.pharmacyName
                : 'صيدليتي');
        _pharmacyPhoneCtrl.text = settings.pharmacyPhone;
        _currencyCtrl.text = settings.currencyLabel.isNotEmpty ? settings.currencyLabel : 'ر.ي';
        _reorderLevelCtrl.text = settings.defaultReorderLevel.toString();
        _wizardDevices
          ..clear()
          ..addAll(devices);
        _topologyMode = topology;
        _selectedCompanyIds.addAll(partneredCompanies);
        _selectedSupplierIds.addAll(partneredSuppliers);
      });

      await Future.wait([
        _loadCompaniesAndSuppliers(),
        _loadMedicinesPage(resetPage: true),
      ]);
    } catch (_) {}
  }

  Future<void> _loadCompaniesAndSuppliers() async {
    setState(() {
      _loadingCompanies = true;
      _loadingSuppliers = true;
    });
    try {
      final companies = await sl<CompaniesRepository>().getAll();
      final suppliers = await sl<SuppliersRepository>().getAll();
      if (!mounted) return;
      setState(() {
        _allCompanies = companies;
        _allSuppliers = suppliers;
        _loadingCompanies = false;
        _loadingSuppliers = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingCompanies = false;
          _loadingSuppliers = false;
        });
      }
    }
  }

  /// جلب صفحة سريعة ومباشرة من جدول الأدوية الكامل (33,558 دواء) مع البحث والترقيم
  Future<void> _loadMedicinesPage({bool resetPage = false}) async {
    if (resetPage) _medicinesPage = 0;
    setState(() => _loadingMedicinesTable = true);
    try {
      final db = sl<AppDatabase>();
      final q = _medSearchCtrl.text.trim();
      final offset = _medicinesPage * _medicinesPageSize;

      int totalCount = 0;
      List<drift.QueryRow> rows = [];

      if (q.isEmpty) {
        final cntRow = await db
            .customSelect('SELECT COUNT(*) AS c FROM medicines WHERE is_active = 1')
            .getSingle();
        totalCount = cntRow.read<int>('c');

        rows = await db.customSelect(
          'SELECT m.*, c.name AS company_name, s.name AS supplier_name, cat.name AS category_name '
          'FROM medicines m '
          'LEFT JOIN companies c ON m.company_id = c.id '
          'LEFT JOIN suppliers s ON m.supplier_id = s.id '
          'LEFT JOIN categories cat ON m.category_id = cat.id '
          'WHERE m.is_active = 1 '
          'ORDER BY m.name_ar ASC '
          'LIMIT ? OFFSET ?',
          variables: [
            drift.Variable.withInt(_medicinesPageSize),
            drift.Variable.withInt(offset),
          ],
        ).get();
      } else {
        final like = '%$q%';
        final cntRow = await db.customSelect(
          'SELECT COUNT(*) AS c FROM medicines m '
          'WHERE m.is_active = 1 AND ('
          'm.name_ar LIKE ? OR m.name_en LIKE ? OR m.name_scientific LIKE ? OR m.barcode LIKE ?)',
          variables: [
            drift.Variable.withString(like),
            drift.Variable.withString(like),
            drift.Variable.withString(like),
            drift.Variable.withString(like),
          ],
        ).getSingle();
        totalCount = cntRow.read<int>('c');

        rows = await db.customSelect(
          'SELECT m.*, c.name AS company_name, s.name AS supplier_name, cat.name AS category_name '
          'FROM medicines m '
          'LEFT JOIN companies c ON m.company_id = c.id '
          'LEFT JOIN suppliers s ON m.supplier_id = s.id '
          'LEFT JOIN categories cat ON m.category_id = cat.id '
          'WHERE m.is_active = 1 AND ('
          'm.name_ar LIKE ? OR m.name_en LIKE ? OR m.name_scientific LIKE ? OR m.barcode LIKE ?) '
          'ORDER BY m.name_ar ASC '
          'LIMIT ? OFFSET ?',
          variables: [
            drift.Variable.withString(like),
            drift.Variable.withString(like),
            drift.Variable.withString(like),
            drift.Variable.withString(like),
            drift.Variable.withInt(_medicinesPageSize),
            drift.Variable.withInt(offset),
          ],
        ).get();
      }

      final mapped = rows
          .map((r) => MedicineEntity(
                id: r.read<int>('id'),
                nameAr: r.read<String>('name_ar'),
                nameEn: r.readNullable<String>('name_en'),
                nameScientific: r.readNullable<String>('name_scientific'),
                categoryId: r.readNullable<int>('category_id'),
                categoryName: r.readNullable<String>('category_name'),
                companyId: r.readNullable<int>('company_id'),
                companyName: r.readNullable<String>('company_name'),
                supplierId: r.readNullable<int>('supplier_id'),
                supplierName: r.readNullable<String>('supplier_name'),
                sku: r.readNullable<String>('sku') ?? '',
                barcode: r.readNullable<String>('barcode') ?? '',
                unit: r.readNullable<String>('unit') ?? 'باكت',
                purchasePrice: (r.data['purchase_price'] as num?)?.toDouble() ?? 0.0,
                sellingPrice: (r.data['selling_price'] as num?)?.toDouble() ?? 0.0,
                qtyPerPack: r.readNullable<int>('qty_per_pack'),
                qtyPerStrip: r.readNullable<int>('qty_per_strip'),
                qtyPerCarton: r.readNullable<int>('qty_per_carton'),
                packPurchasePrice: (r.data['pack_purchase_price'] as num?)?.toDouble(),
                packSellingPrice: (r.data['pack_selling_price'] as num?)?.toDouble(),
                stripPurchasePrice: (r.data['strip_purchase_price'] as num?)?.toDouble(),
                stripSellingPrice: (r.data['strip_selling_price'] as num?)?.toDouble(),
                cartonPurchasePrice: (r.data['carton_purchase_price'] as num?)?.toDouble(),
                cartonSellingPrice: (r.data['carton_selling_price'] as num?)?.toDouble(),
                reorderLevel: r.readNullable<int>('reorder_level') ?? 5,
                isActive: (r.readNullable<int>('is_active') ?? 1) == 1,
                reserveField1: r.readNullable<String>('reserve_field1'),
                reserveField2: r.readNullable<String>('reserve_field2'),
                reserveField3: r.readNullable<String>('reserve_field3'),
                medicineType: r.readNullable<int>('medicine_type') ?? 1,
              ))
          .toList();

      if (!mounted) return;
      setState(() {
        _totalMedicinesCount = totalCount;
        _pagedMedicines = mapped;
        _loadingMedicinesTable = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMedicinesTable = false);
    }
  }

  Future<void> _editCompanyDialog(CompanyEntity company) async {
    final nameCtrl = TextEditingController(text: company.name);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text('تعديل بيانات الشركة', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: 420,
            child: TextField(
              controller: nameCtrl,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: _darkInput('اسم الشركة الجديد', Icons.business_rounded),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء', style: TextStyle(color: Colors.grey))),
            FilledButton.icon(
              icon: const Icon(Icons.save_rounded),
              label: const Text('حفظ التعديل'),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    final newName = nameCtrl.text.trim();
    nameCtrl.dispose();
    if (saved == true && newName.isNotEmpty) {
      try {
        await sl<CompaniesRepository>().update(company.id, newName);
        await _loadCompaniesAndSuppliers();
        _showMsg('تم تعديل اسم الشركة بنجاح ✓');
      } catch (e) {
        _showMsg('تعذر تعديل الشركة: $e', isError: true);
      }
    }
  }

  Future<void> _editSupplierDialog(SupplierEntity supplier) async {
    final nameCtrl = TextEditingController(text: supplier.name);
    final phoneCtrl = TextEditingController(text: supplier.contactInfo ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text('تعديل بيانات المورد / الوكيل', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  style: const TextStyle(color: Colors.white),
                  decoration: _darkInput('اسم المورد', Icons.local_shipping_rounded),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phoneCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: _darkInput('رقم الهاتف / بيانات التواصل', Icons.phone_rounded),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء', style: TextStyle(color: Colors.grey))),
            FilledButton.icon(
              icon: const Icon(Icons.save_rounded),
              label: const Text('حفظ التعديل'),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    final newName = nameCtrl.text.trim();
    final newPhone = phoneCtrl.text.trim();
    nameCtrl.dispose();
    phoneCtrl.dispose();
    if (saved == true && newName.isNotEmpty) {
      try {
        await sl<SuppliersRepository>().update(supplier.id, newName);
        await sl<AppDatabase>().customStatement(
          'UPDATE suppliers SET contact_info = ? WHERE id = ?',
          [newPhone, supplier.id],
        );
        await _loadCompaniesAndSuppliers();
        _showMsg('تم تعديل بيانات المورد بنجاح ✓');
      } catch (e) {
        _showMsg('تعذر تعديل المورد: $e', isError: true);
      }
    }
  }

  Future<void> _openMedicineEditor(MedicineEntity? med) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MedicineFormScreen(existing: med)),
    );
    await _loadMedicinesPage();
    if (med != null && _selectedMedicine?.id == med.id) {
      final refreshed = await sl<MedicinesRepository>().getById(med.id);
      if (refreshed != null && mounted) {
        _selectMedicineForStock(refreshed);
      }
    }
  }

  void _selectMedicineForStock(MedicineEntity med) {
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
      _stripsPerPackCtrl.text = pricing.qtyPerPack.toString();
      _pillsPerStripCtrl.text = pricing.qtyPerStrip.toString();
      _qtyPacksCtrl.text = '1';
      _qtyStripsCtrl.text = '0';
      _qtyPillsCtrl.text = '0';
      _packPurchasePriceCtrl.text = UnitConverter.formatPrice(pricing.packPurchase ?? pricing.unitPurchase);
      _packSellingPriceCtrl.text = UnitConverter.formatPrice(pricing.packSell ?? pricing.unitSell);
      _barcodeCtrl.text = med.barcode.startsWith('CLR-') ? '' : med.barcode;
      _batchNoCtrl.clear();
    });
    if (_scrollController.hasClients) {
      _scrollController.animateTo(0, duration: const Duration(milliseconds: 280), curve: Curves.easeOut);
    }
  }

  Future<void> _saveCurrentStockItemToDb() async {
    final med = _selectedMedicine;
    if (med == null) {
      _showMsg('يرجى اختيار الدواء من الجدول أو البحث أولاً', isError: true);
      return;
    }

    final stripsPerPack = (int.tryParse(_stripsPerPackCtrl.text) ?? 1).clamp(1, 500);
    final pillsPerStrip = (int.tryParse(_pillsPerStripCtrl.text) ?? 1).clamp(1, 500);
    final packs = (int.tryParse(_qtyPacksCtrl.text) ?? 0).clamp(0, 999999);
    final strips = (int.tryParse(_qtyStripsCtrl.text) ?? 0).clamp(0, 999999);
    final pills = (int.tryParse(_qtyPillsCtrl.text) ?? 0).clamp(0, 999999);

    final totalPills = UnitConverter.toTotalPills(
      packs: packs,
      strips: strips,
      pills: pills,
      qtyPerPack: stripsPerPack,
      qtyPerStrip: pillsPerStrip,
      medicineType: med.medicineType,
    );

    if (totalPills <= 0) {
      _showMsg('يرجى إدخال كمية صحيحة (باكت أو شريط أو حبة)', isError: true);
      return;
    }

    final packPurch = double.tryParse(_packPurchasePriceCtrl.text) ?? 0.0;
    final packSell = double.tryParse(_packSellingPriceCtrl.text) ?? 0.0;
    final pillsPerPack = med.medicineType == 1
        ? (stripsPerPack * pillsPerStrip)
        : (med.medicineType == 2 ? stripsPerPack : 1);
    final unitPurch = pillsPerPack > 0 ? packPurch / pillsPerPack : packPurch;
    final unitSell = pillsPerPack > 0 ? packSell / pillsPerPack : packSell;
    final stripPurch = med.medicineType == 1 ? packPurch / stripsPerPack : null;
    final stripSell = med.medicineType == 1 ? packSell / stripsPerPack : null;

    setState(() => _savingStockItem = true);
    try {
      await sl<InventoryRepository>().receiveStock(
        medicineId: med.id,
        batchNumber: _batchNoCtrl.text.trim().isEmpty
            ? 'INIT-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}'
            : _batchNoCtrl.text.trim(),
        expiryDate: _expiryDate,
        quantity: totalPills,
        purchasePrice: unitPurch,
        fundingSource: 'owner_capital',
      );

      final newBarcode = _barcodeCtrl.text.trim();
      final updatedMed = MedicineEntity(
        id: med.id,
        nameAr: med.nameAr,
        nameEn: med.nameEn,
        nameScientific: med.nameScientific,
        categoryId: med.categoryId,
        categoryName: med.categoryName,
        companyId: med.companyId,
        companyName: med.companyName,
        supplierId: med.supplierId,
        supplierName: med.supplierName,
        sku: med.sku,
        barcode: newBarcode.isNotEmpty ? newBarcode : med.barcode,
        unit: med.unit,
        purchasePrice: unitPurch,
        sellingPrice: unitSell,
        qtyPerPack: stripsPerPack,
        qtyPerStrip: pillsPerStrip,
        qtyPerCarton: med.qtyPerCarton,
        packPurchasePrice: packPurch > 0 ? packPurch : med.packPurchasePrice,
        packSellingPrice: packSell > 0 ? packSell : med.packSellingPrice,
        stripPurchasePrice: stripPurch ?? med.stripPurchasePrice,
        stripSellingPrice: stripSell ?? med.stripSellingPrice,
        cartonPurchasePrice: med.cartonPurchasePrice,
        cartonSellingPrice: med.cartonSellingPrice,
        reorderLevel: med.reorderLevel,
        isActive: med.isActive,
        reserveField1: med.reserveField1,
        reserveField2: med.reserveField2,
        reserveField3: med.reserveField3,
        medicineType: med.medicineType,
      );
      await sl<MedicinesRepository>().update(updatedMed);

      final formattedQty = UnitConverter.formatQuantity(
        totalPills: totalPills,
        qtyPerPack: stripsPerPack,
        qtyPerStrip: pillsPerStrip,
        medicineType: med.medicineType,
      );

      if (!mounted) return;
      setState(() {
        _savingStockItem = false;
        _savedStockItems.insert(0, {
          'name': med.nameAr,
          'qtyFormatted': formattedQty,
          'totalCost': unitPurch * totalPills,
          'packSell': packSell,
          'barcode': newBarcode.isEmpty ? 'بدون باركود' : newBarcode,
          'expiry': DateFormat('yyyy-MM-dd').format(_expiryDate),
        });
        _selectedMedicine = null;
        _barcodeCtrl.clear();
        _batchNoCtrl.clear();
      });
      await _loadMedicinesPage();
      _showMsg('تم إدراج (${med.nameAr} - $formattedQty) في المخزون الفعلي بنجاح ✓');
    } catch (e) {
      if (mounted) {
        setState(() => _savingStockItem = false);
        _showMsg('تعذر حفظ الصنف بالمخزون: $e', isError: true);
      }
    }
  }

  Future<void> _saveCurrentStepAndAdvance({bool isSkipping = false}) async {
    if (!isSkipping) {
      if (_currentStep == 0) {
        await _persistStep1Identity();
      } else if (_currentStep == 1) {
        await _persistStep2Treasury();
      } else if (_currentStep == 2) {
        await _persistStep3Companies();
      } else if (_currentStep == 3) {
        await _persistStep4Suppliers();
      } else if (_currentStep == 4) {
        await DeviceBranchManagerService.setTopologyMode(_topologyMode);
        await DeviceBranchManagerService.saveDevices(_wizardDevices);
      }
    }

    if (_currentStep < _totalSteps - 1) {
      setState(() => _currentStep++);
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
    } else {
      await _finishOnboarding();
    }
  }

  Future<void> _persistStep1Identity() async {
    try {
      final name = _pharmacyNameCtrl.text.trim();
      final phone = _pharmacyPhoneCtrl.text.trim();
      final currency = _currencyCtrl.text.trim().isEmpty ? 'ر.ي' : _currencyCtrl.text.trim();
      final reorder = int.tryParse(_reorderLevelCtrl.text.trim()) ?? 5;

      final repo = sl<SettingsRepository>();
      final current = await repo.load();
      await repo.save(current.copyWith(
        pharmacyName: name.isNotEmpty ? name : current.pharmacyName,
        pharmacyPhone: phone,
        currencyLabel: currency,
        defaultReorderLevel: reorder,
      ));

      if (name.isNotEmpty) {
        final cfg = await LicenseService.getTenantConfig();
        await LicenseService.saveTenantConfig(cfg.copyWith(pharmacyName: name));
      }
    } catch (_) {}
  }

  Future<void> _persistStep2Treasury() async {
    try {
      final cash = double.tryParse(_openingDrawerCashCtrl.text.trim()) ?? 0.0;
      if (cash > 0 && !_openingCashRecorded) {
        await OnyxTreasuryGuard.recordOwnerCapitalInjection(
          amount: cash,
          reason: 'الرصيد النقدي الافتتاحي لدرج الصيدلية (التهيئة الأولية)',
          userId: 1,
        );
        _openingCashRecorded = true;
        _recordedOpeningCash = cash;
      }

      if (_openingDebts.isNotEmpty) {
        final existing = await PartneredEntitiesService.getExternalDebts();
        final existingIds = existing.map((e) => e.id).toSet();
        for (final d in _openingDebts) {
          if (!existingIds.contains(d.id)) {
            await PartneredEntitiesService.addExternalDebt(d);
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _persistStep3Companies() async {
    for (final id in _selectedCompanyIds) {
      await PartneredEntitiesService.addPartneredCompany(id);
    }
  }

  Future<void> _persistStep4Suppliers() async {
    for (final id in _selectedSupplierIds) {
      await PartneredEntitiesService.addPartneredSupplier(id);
    }
  }

  Future<void> _finishOnboarding({bool skipAll = false}) async {
    if (_isFinishing) return;
    setState(() => _isFinishing = true);
    try {
      if (!skipAll) {
        await _persistStep1Identity();
        await _persistStep2Treasury();
        await _persistStep3Companies();
        await _persistStep4Suppliers();
        await DeviceBranchManagerService.setTopologyMode(_topologyMode);
        await DeviceBranchManagerService.saveDevices(_wizardDevices);
      }
      await DeviceBranchManagerService.markFirstRunCompleted();
      CloudSyncService.scheduleSync(reason: 'onboarding_completed');
    } catch (_) {}

    if (!mounted) return;
    final isLoggedIn = ref.read(authNotifierProvider).isLoggedIn;
    context.go(isLoggedIn ? '/pos' : '/login');
  }

  void _prevStep() {
    if (_currentStep > 0) {
      setState(() => _currentStep--);
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
    }
  }

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        body: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1180),
                    child: _buildCurrentStepContent(),
                  ),
                ),
              ),
            ),
            _buildBottomNav(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final stepTitles = [
      'بيانات الصيدلية الرسمية',
      'رصيد درج الصيدلية والديون السابقة (أونكس)',
      'جدول وقائمة شركات الأدوية المتعامل معها',
      'جدول وقائمة الموردين والموزعين المتعامل معهم',
      'الأجهزة والفروع والنسخ السحابي',
      'قراءة فواتير الموردين بالذكاء الاصطناعي',
      'جدول الأدوية الشامل والجرد الأولي للمخزون (باكت/شريط/حبة)',
      'مراجعة واعتماد البيانات والانطلاق',
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      decoration: const BoxDecoration(
        color: Color(0xFF1E293B),
        border: Border(bottom: BorderSide(color: Colors.white10)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.cyanAccent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.medical_services_rounded, color: Colors.cyanAccent, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'PharmaOS - معالج التهيئة الشاملة لأول تشغيل',
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'المرحلة ${_currentStep + 1} من $_totalSteps: ${stepTitles[_currentStep]}',
                      style: const TextStyle(color: Colors.cyanAccent, fontSize: 12),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: Colors.amberAccent),
                icon: const Icon(Icons.fast_forward_rounded, size: 18),
                label: const Text('تخطي المعالج بالكامل'),
                onPressed: _isFinishing ? null : () => _finishOnboarding(skipAll: true),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LinearProgressIndicator(
            value: (_currentStep + 1) / _totalSteps,
            backgroundColor: Colors.white12,
            color: Colors.cyanAccent,
            minHeight: 5,
            borderRadius: BorderRadius.circular(4),
          ),
        ],
      ),
    );
  }

  Widget _buildStepInfoBanner({required String title, required String description, IconData? icon}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.cyanAccent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.cyanAccent.withValues(alpha: 0.2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon ?? Icons.info_outline_rounded, color: Colors.cyanAccent, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13.5)),
                const SizedBox(height: 4),
                Text(description, style: const TextStyle(color: Colors.white70, fontSize: 12, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCurrentStepContent() {
    switch (_currentStep) {
      case 0:
        return _buildStep1PharmacyIdentity();
      case 1:
        return _buildStep2OpeningDrawerAndDebts();
      case 2:
        return _buildStep3Companies();
      case 3:
        return _buildStep4Suppliers();
      case 4:
        return _buildStep5DevicesAndCloud();
      case 5:
        return _buildStep6InvoicesAi();
      case 6:
        return _buildStep7InitialStock();
      case 7:
        return _buildStep8Finish();
      default:
        return const SizedBox();
    }
  }

  // ==========================================
  // Step 1: Pharmacy Identity
  // ==========================================
  Widget _buildStep1PharmacyIdentity() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'تم تفعيل النظام بنجاح ✓ — أدخل بيانات صيدليتك الرسمية',
          description: 'سيظهر اسم الصيدلية ورقم الهاتف على الفواتير المطبوعة وتطبيق المدير، ويمكنك تعديلها لاحقاً من الإعدادات أو تخطي هذه الخطوة.',
          icon: Icons.verified_rounded,
        ),
        if (_activatedLicenseKey.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 18),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.greenAccent.withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: Colors.greenAccent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'الترخيص النشط: $_activatedLicenseKey (${_activatedLicenseType == 'multi_branch' ? 'شبكة فروع متعددة' : 'صيدلية فردية'})',
                    style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
        const Text('اسم الصيدلية الرسمي *', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
        const SizedBox(height: 8),
        TextField(
          controller: _pharmacyNameCtrl,
          style: const TextStyle(color: Colors.white),
          decoration: _darkInput('مثال: صيدلية الشفاء الحديثة', Icons.local_pharmacy_rounded),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('رقم هاتف الصيدلية (للفواتير والتواصل)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _pharmacyPhoneCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: _darkInput('مثال: 777000000', Icons.phone_rounded),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('رمز العملة', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _currencyCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: _darkInput('ر.ي', Icons.currency_exchange_rounded),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('حد التنبيه الافتراضي', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _reorderLevelCtrl,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white),
                    decoration: _darkInput('5', Icons.notifications_active_outlined),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ==========================================
  // Step 2: Opening Drawer Cash & Previous Debts (Onyx)
  // ==========================================
  Widget _buildStep2OpeningDrawerAndDebts() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'إدخال النقد الموجود فعلياً في درج الصيدلية والالتزامات الافتتاحية',
          description: 'أدخل المبلغ النقدي الموجود حالياً داخل درج الصيدلية ليتم ترحيله فوراً كقيد افتتاحي رسمي (مدين: 1101 صندوق المعرض / دائن: 3101 رأس المال) ويظهر في شاشة البيع والوردية الأولى.',
          icon: Icons.point_of_sale_rounded,
        ),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.greenAccent.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.account_balance_wallet_rounded, color: Colors.greenAccent, size: 22),
                  SizedBox(width: 8),
                  Text('الرصيد النقدي الموجود حالياً في درج الصيدلية (الكاش)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _openingDrawerCashCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: Colors.greenAccent, fontSize: 20, fontWeight: FontWeight.bold),
                decoration: _darkInput('0', Icons.payments_rounded, suffixText: _currencyCtrl.text.isEmpty ? 'ر.ي' : _currencyCtrl.text),
              ),
              if (_openingCashRecorded)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '✓ تم تسجيل الرصيد الافتتاحي ($_recordedOpeningCash ${_currencyCtrl.text}) في قيد أونكس بنجاح.',
                    style: const TextStyle(color: Colors.greenAccent, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('ديون أو التزامات سابقة على الصيدلية قبل بدء النظام (اختياري):', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13.5)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _debtCreditorCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: _darkInput('اسم الدائن (مورد / مؤجر / جهة)', Icons.person_outline),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _debtReasonCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: _darkInput('البيان / سبب الدين', Icons.notes_rounded),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _debtAmountCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold),
                      decoration: _darkInput('المبلغ', Icons.money_rounded),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    icon: const Icon(Icons.add),
                    label: const Text('إضافة'),
                    onPressed: () {
                      final creditor = _debtCreditorCtrl.text.trim();
                      final amt = double.tryParse(_debtAmountCtrl.text.trim()) ?? 0;
                      if (creditor.isEmpty || amt <= 0) {
                        _showMsg('أدخل اسم الجهة والمبلغ الصحيح', isError: true);
                        return;
                      }
                      setState(() {
                        _openingDebts.insert(
                          0,
                          ExternalDebtItem(
                            id: 'INIT-DEBT-${DateTime.now().millisecondsSinceEpoch}',
                            creditorName: creditor,
                            reason: _debtReasonCtrl.text.trim().isEmpty ? 'رصيد افتتاحي سابق' : _debtReasonCtrl.text.trim(),
                            totalAmount: amt,
                            date: DateTime.now(),
                          ),
                        );
                        _debtCreditorCtrl.clear();
                        _debtReasonCtrl.clear();
                        _debtAmountCtrl.clear();
                      });
                    },
                  ),
                ],
              ),
              if (_openingDebts.isNotEmpty) ...[
                const SizedBox(height: 12),
                ..._openingDebts.map(
                  (d) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.receipt_long_rounded, color: Colors.amberAccent),
                    title: Text(d.creditorName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    subtitle: Text(d.reason, style: const TextStyle(color: Colors.grey, fontSize: 11)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${d.totalAmount.toStringAsFixed(0)} ${_currencyCtrl.text}', style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold)),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                          onPressed: () => setState(() => _openingDebts.removeWhere((x) => x.id == d.id)),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================
  // Step 3: Full Paginated Companies Table + Select + Edit + Add
  // ==========================================
  Widget _buildStep3Companies() {
    final q = _companySearchCtrl.text.trim().toLowerCase();
    final filteredAll = _allCompanies.where((c) {
      if (_showSelectedCompaniesOnly && !_selectedCompanyIds.contains(c.id)) return false;
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) ||
          (c.nameEn?.toLowerCase().contains(q) ?? false) ||
          (c.countryAr?.toLowerCase().contains(q) ?? false);
    }).toList();

    final totalPages = (filteredAll.length / _companiesPageSize).ceil().clamp(1, 9999);
    final safePage = _companiesPage.clamp(0, totalPages - 1);
    final startIdx = safePage * _companiesPageSize;
    final pageItems = filteredAll.skip(startIdx).take(_companiesPageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'شركات الأدوية المتعامل معها (${_selectedCompanyIds.length} شركة محددة من أصل ${_allCompanies.length})',
          description: 'اعرض جدول جميع الشركات، ابحث أو صفّح بين الصفحات، حدد الشركات المتعامل معها، وعدّل اسم أي شركة أو أضف شركة جديدة مباشرة.',
          icon: Icons.business_rounded,
        ),

        // شريط الأدوات: زر عرض الجدول + بحث + إضافة شركة
        Row(
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _showCompaniesTable ? Colors.teal : Colors.cyanAccent,
                foregroundColor: _showCompaniesTable ? Colors.white : Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              ),
              icon: Icon(_showCompaniesTable ? Icons.table_rows_rounded : Icons.list_alt_rounded),
              label: Text(_showCompaniesTable ? 'جدول جميع الشركات (${_allCompanies.length})' : 'عرض قائمة وجدول جميع الشركات (${_allCompanies.length})'),
              onPressed: () => setState(() => _showCompaniesTable = !_showCompaniesTable),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _companySearchCtrl,
                style: const TextStyle(color: Colors.white),
                onChanged: (_) => setState(() => _companiesPage = 0),
                decoration: _darkInput('ابحث بالاسم العربي أو الإنجليزي أو الدولة...', Icons.search),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _newCompanyCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: _darkInput('إضافة شركة جديدة...', Icons.add_business_rounded),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.cyanAccent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              ),
              icon: const Icon(Icons.add),
              label: const Text('إضافة'),
              onPressed: () async {
                final val = _newCompanyCtrl.text.trim();
                if (val.isEmpty) return;
                try {
                  final created = await sl<CompaniesRepository>().create(val);
                  if (!mounted) return;
                  setState(() {
                    _allCompanies.insert(0, created);
                    _selectedCompanyIds.add(created.id);
                    _newCompanyCtrl.clear();
                    _companiesPage = 0;
                  });
                  _showMsg('تمت إضافة الشركة ($val) وتحديدها ✓');
                } catch (e) {
                  _showMsg('تعذر إضافة الشركة: $e', isError: true);
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 12),

        // فلاتر سريعة
        Row(
          children: [
            FilterChip(
              label: Text('عرض المحددة فقط (${_selectedCompanyIds.length})', style: TextStyle(color: _showSelectedCompaniesOnly ? Colors.black : Colors.white, fontSize: 12)),
              selected: _showSelectedCompaniesOnly,
              selectedColor: Colors.cyanAccent,
              backgroundColor: const Color(0xFF1E293B),
              onSelected: (v) => setState(() {
                _showSelectedCompaniesOnly = v;
                _companiesPage = 0;
              }),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.cyanAccent, side: const BorderSide(color: Colors.cyanAccent)),
              icon: const Icon(Icons.select_all_rounded, size: 17),
              label: const Text('تحديد شركات هذه الصفحة'),
              onPressed: () => setState(() {
                for (final c in pageItems) {
                  _selectedCompanyIds.add(c.id);
                }
              }),
            ),
            const Spacer(),
            Text(
              'عرض ${filteredAll.isEmpty ? 0 : startIdx + 1} - ${(startIdx + pageItems.length)} من ${filteredAll.length} شركة',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (_loadingCompanies)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else if (_showCompaniesTable)
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white12),
            ),
            child: Column(
              children: [
                // ترويسة الجدول
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFF0F2942),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
                  ),
                  child: const Row(
                    children: [
                      SizedBox(width: 48, child: Text('اختيار', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      Expanded(flex: 3, child: Text('اسم الشركة (عربي)', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      Expanded(flex: 2, child: Text('الاسم بالإنجليزي', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      Expanded(flex: 2, child: Text('الدولة', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      SizedBox(width: 90, child: Text('تعديل', textAlign: TextAlign.center, style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                    ],
                  ),
                ),
                if (pageItems.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('لا توجد شركات مطابقة للبحث.', style: TextStyle(color: Colors.grey)),
                  )
                else
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: pageItems.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white10),
                    itemBuilder: (_, i) {
                      final c = pageItems[i];
                      final selected = _selectedCompanyIds.contains(c.id);
                      return InkWell(
                        onTap: () => setState(() {
                          if (selected) {
                            _selectedCompanyIds.remove(c.id);
                          } else {
                            _selectedCompanyIds.add(c.id);
                          }
                        }),
                        child: Container(
                          color: selected ? Colors.cyanAccent.withValues(alpha: 0.08) : Colors.transparent,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 48,
                                child: Checkbox(
                                  value: selected,
                                  activeColor: Colors.cyanAccent,
                                  checkColor: Colors.black,
                                  onChanged: (v) => setState(() {
                                    if (v == true) {
                                      _selectedCompanyIds.add(c.id);
                                    } else {
                                      _selectedCompanyIds.remove(c.id);
                                    }
                                  }),
                                ),
                              ),
                              Expanded(
                                flex: 3,
                                child: Text(c.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(c.nameEn ?? '-', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(c.countryAr ?? c.countryEn ?? '-', style: const TextStyle(color: Colors.grey, fontSize: 12)),
                              ),
                              SizedBox(
                                width: 90,
                                child: TextButton.icon(
                                  style: TextButton.styleFrom(foregroundColor: Colors.amberAccent),
                                  icon: const Icon(Icons.edit_rounded, size: 16),
                                  label: const Text('تعديل', style: TextStyle(fontSize: 12)),
                                  onPressed: () => _editCompanyDialog(c),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                // شريط الترقيم
                _buildPaginationBar(
                  currentPage: safePage,
                  totalPages: totalPages,
                  onPrev: safePage > 0 ? () => setState(() => _companiesPage = safePage - 1) : null,
                  onNext: safePage < totalPages - 1 ? () => setState(() => _companiesPage = safePage + 1) : null,
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ==========================================
  // Step 4: Full Paginated Suppliers Table + Select + Edit + Add
  // ==========================================
  Widget _buildStep4Suppliers() {
    final q = _supplierSearchCtrl.text.trim().toLowerCase();
    final filteredAll = _allSuppliers.where((s) {
      if (_showSelectedSuppliersOnly && !_selectedSupplierIds.contains(s.id)) return false;
      if (q.isEmpty) return true;
      return s.name.toLowerCase().contains(q) ||
          (s.contactInfo?.toLowerCase().contains(q) ?? false) ||
          (s.representedCompanies?.toLowerCase().contains(q) ?? false);
    }).toList();

    final totalPages = (filteredAll.length / _suppliersPageSize).ceil().clamp(1, 9999);
    final safePage = _suppliersPage.clamp(0, totalPages - 1);
    final startIdx = safePage * _suppliersPageSize;
    final pageItems = filteredAll.skip(startIdx).take(_suppliersPageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'الموردون والوكلاء المعتمدون (${_selectedSupplierIds.length} مورد محدد من أصل ${_allSuppliers.length})',
          description: 'اعرض جدول جميع الموردين والوكلاء، حدد من تتعامل معهم، عدّل اسم أو هاتف أي مورد، أو أضف مورداً جديداً فوراً.',
          icon: Icons.local_shipping_rounded,
        ),

        // إضافة مورد جديد
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(14)),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _newSupplierNameCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: _darkInput('اسم مورد أو مستودع جديد...', Icons.store_rounded),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _newSupplierPhoneCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: _darkInput('رقم الهاتف', Icons.phone_rounded),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('إضافة مورد'),
                onPressed: () async {
                  final name = _newSupplierNameCtrl.text.trim();
                  if (name.isEmpty) return;
                  try {
                    final created = await sl<SuppliersRepository>().create(
                      name: name,
                      contactInfo: _newSupplierPhoneCtrl.text.trim().isEmpty ? null : _newSupplierPhoneCtrl.text.trim(),
                    );
                    if (!mounted) return;
                    setState(() {
                      _allSuppliers.insert(0, created);
                      _selectedSupplierIds.add(created.id);
                      _newSupplierNameCtrl.clear();
                      _newSupplierPhoneCtrl.clear();
                      _suppliersPage = 0;
                    });
                    _showMsg('تمت إضافة المورد ($name) وتحديده ✓');
                  } catch (e) {
                    _showMsg('تعذر إضافة المورد: $e', isError: true);
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // شريط الأدوات والبحث
        Row(
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _showSuppliersTable ? Colors.teal : Colors.cyanAccent,
                foregroundColor: _showSuppliersTable ? Colors.white : Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              ),
              icon: Icon(_showSuppliersTable ? Icons.table_rows_rounded : Icons.list_alt_rounded),
              label: Text(_showSuppliersTable ? 'جدول جميع الموردين (${_allSuppliers.length})' : 'عرض قائمة وجدول جميع الموردين (${_allSuppliers.length})'),
              onPressed: () => setState(() => _showSuppliersTable = !_showSuppliersTable),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _supplierSearchCtrl,
                style: const TextStyle(color: Colors.white),
                onChanged: (_) => setState(() => _suppliersPage = 0),
                decoration: _darkInput('ابحث في دليل الموردين (${_allSuppliers.length} مورد)...', Icons.search),
              ),
            ),
            const SizedBox(width: 10),
            FilterChip(
              label: Text('المحددون فقط (${_selectedSupplierIds.length})', style: TextStyle(color: _showSelectedSuppliersOnly ? Colors.black : Colors.white, fontSize: 12)),
              selected: _showSelectedSuppliersOnly,
              selectedColor: Colors.cyanAccent,
              backgroundColor: const Color(0xFF1E293B),
              onSelected: (v) => setState(() {
                _showSelectedSuppliersOnly = v;
                _suppliersPage = 0;
              }),
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (_loadingSuppliers)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else if (_showSuppliersTable)
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white12),
            ),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFF0F2942),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
                  ),
                  child: const Row(
                    children: [
                      SizedBox(width: 48, child: Text('اختيار', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      Expanded(flex: 3, child: Text('اسم المورد / الوكيل', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      Expanded(flex: 2, child: Text('رقم الهاتف / التواصل', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      Expanded(flex: 2, child: Text('الوكالات والشركات', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      SizedBox(width: 90, child: Text('تعديل', textAlign: TextAlign.center, style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                    ],
                  ),
                ),
                if (pageItems.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('لا يوجد موردون مطابقون للبحث.', style: TextStyle(color: Colors.grey)),
                  )
                else
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: pageItems.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white10),
                    itemBuilder: (_, i) {
                      final s = pageItems[i];
                      final selected = _selectedSupplierIds.contains(s.id);
                      return InkWell(
                        onTap: () => setState(() {
                          if (selected) {
                            _selectedSupplierIds.remove(s.id);
                          } else {
                            _selectedSupplierIds.add(s.id);
                          }
                        }),
                        child: Container(
                          color: selected ? Colors.cyanAccent.withValues(alpha: 0.08) : Colors.transparent,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 48,
                                child: Checkbox(
                                  value: selected,
                                  activeColor: Colors.cyanAccent,
                                  checkColor: Colors.black,
                                  onChanged: (v) => setState(() {
                                    if (v == true) {
                                      _selectedSupplierIds.add(s.id);
                                    } else {
                                      _selectedSupplierIds.remove(s.id);
                                    }
                                  }),
                                ),
                              ),
                              Expanded(
                                flex: 3,
                                child: Text(s.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text((s.contactInfo != null && s.contactInfo!.isNotEmpty) ? s.contactInfo! : '-', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(s.representedCompanies ?? '-', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.grey, fontSize: 12)),
                              ),
                              SizedBox(
                                width: 90,
                                child: TextButton.icon(
                                  style: TextButton.styleFrom(foregroundColor: Colors.amberAccent),
                                  icon: const Icon(Icons.edit_rounded, size: 16),
                                  label: const Text('تعديل', style: TextStyle(fontSize: 12)),
                                  onPressed: () => _editSupplierDialog(s),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                _buildPaginationBar(
                  currentPage: safePage,
                  totalPages: totalPages,
                  onPrev: safePage > 0 ? () => setState(() => _suppliersPage = safePage - 1) : null,
                  onNext: safePage < totalPages - 1 ? () => setState(() => _suppliersPage = safePage + 1) : null,
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ==========================================
  // Step 5: Devices, Branches & Cloud Backup
  // ==========================================
  Widget _buildStep5DevicesAndCloud() {
    final allowBranches = _activatedLicenseType == 'multi_branch';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'هيكلية الأجهزة والفروع والنسخ الاحتياطي السحابي',
          description: 'حدد إن كانت الصيدلية تعمل بجهاز واحد أو عدة أجهزة كاشير، ويمكنك ربط حساب Google Drive للنسخ الاحتياطي أو تخطي هذه الخطوة.',
          icon: Icons.hub_rounded,
        ),
        Row(
          children: [
            _buildTopologyChoiceCard(
              mode: TopologyMode.singleDevice,
              title: 'جهاز فردي مستقل',
              subtitle: 'كاشير وإدارة على جهاز واحد',
              icon: Icons.computer_rounded,
              enabled: true,
            ),
            const SizedBox(width: 12),
            _buildTopologyChoiceCard(
              mode: TopologyMode.multiDeviceNetwork,
              title: 'عدة كاشيرات بالصيدلية',
              subtitle: 'أكثر من نقطة بيع بنفس الصيدلية',
              icon: Icons.lan_rounded,
              enabled: true,
            ),
            const SizedBox(width: 12),
            _buildTopologyChoiceCard(
              mode: TopologyMode.multiBranch,
              title: 'فروع متعددة',
              subtitle: allowBranches ? 'متاح ضمن ترخيصك' : 'يتطلب ترخيص فروع',
              icon: Icons.storefront_rounded,
              enabled: allowBranches,
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('الأجهزة ونقاط البيع المسجلة:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13.5)),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.cyanAccent.withValues(alpha: 0.15),
                foregroundColor: Colors.cyanAccent,
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('إضافة جهاز كاشير'),
              onPressed: _showAddDeviceDialog,
            ),
          ],
        ),
        const SizedBox(height: 10),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _wizardDevices.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (ctx, i) {
            final dev = _wizardDevices[i];
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(10)),
              child: Row(
                children: [
                  Icon(dev.isMainServer ? Icons.dns_rounded : Icons.point_of_sale_rounded, color: Colors.cyanAccent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(dev.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                        Text('رمز الاقتران: ${dev.token}', style: const TextStyle(color: Colors.amberAccent, fontSize: 11, fontFamily: 'monospace')),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy_rounded, color: Colors.cyanAccent, size: 18),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: dev.token));
                      _showMsg('تم نسخ رمز الجهاز (${dev.name}) ✓');
                    },
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _isDriveReallyConnected ? Colors.greenAccent.withValues(alpha: 0.45) : Colors.lightBlueAccent.withValues(alpha: 0.25),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    _isDriveReallyConnected ? Icons.cloud_done_rounded : Icons.add_to_drive_rounded,
                    color: _isDriveReallyConnected ? Colors.greenAccent : Colors.lightBlueAccent,
                    size: 24,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isDriveReallyConnected
                              ? 'حساب Google Drive مربوط وموثّق رسمياً ✓'
                              : 'ربط حساب Google Drive الرسمي (تسجيل دخول فعلي عبر المتصفح - اختياري)',
                          style: TextStyle(
                            color: _isDriveReallyConnected ? Colors.greenAccent : Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _isDriveReallyConnected
                              ? 'الحساب الموثّق من Google: ${_driveVerifiedName.isNotEmpty ? '$_driveVerifiedName ($_driveVerifiedEmail)' : _driveVerifiedEmail}'
                              : 'يفتح شاشة تسجيل دخول Google الرسمية في المتصفح (OAuth2) دون طلب كلمة سرك هنا، ثم يرفع نسخة فعلية إلى مجلد PharmaOS_Backups.',
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.blue.shade700,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                    ),
                    icon: _isConnectingCloud
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.login_rounded),
                    label: Text(_isDriveReallyConnected ? 'تبديل حساب Google Drive' : 'تسجيل الدخول بحساب Google Drive'),
                    onPressed: _isConnectingCloud
                        ? null
                        : () async {
                            if (!await GoogleDriveService.hasValidOAuthCredentials()) {
                              if (!mounted) return;
                              final saved = await GoogleDriveOAuthDialog.show(context);
                              if (!saved || !mounted) return;
                            }
                            setState(() {
                              _isConnectingCloud = true;
                              _cloudMessage = 'تم فتح المتصفح... أكمل تسجيل الدخول والموافقة في صفحة Google الرسمية.';
                              _cloudMsgIsError = false;
                            });
                            final res = await GoogleDriveService.connectGoogleAccount();
                            final info = await GoogleDriveService.getDriveInfo();
                            if (mounted) {
                              setState(() {
                                _isConnectingCloud = false;
                                _isDriveReallyConnected = info['isConnected'] == true;
                                _driveVerifiedEmail = (info['email'] ?? '').toString();
                                _driveVerifiedName = (info['displayName'] ?? '').toString();
                                _cloudMessage = res.message;
                                _cloudMsgIsError = !res.success;
                              });
                            }
                          },
                  ),
                  if (_isDriveReallyConnected)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.greenAccent,
                        side: const BorderSide(color: Colors.greenAccent),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 17),
                      label: const Text('فتح النسخة في Google Drive للتأكد'),
                      onPressed: GoogleDriveService.openGoogleDriveInBrowser,
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.amberAccent,
                      side: const BorderSide(color: Colors.amberAccent),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    ),
                    icon: const Icon(Icons.vpn_key_outlined, size: 17),
                    label: const Text('إعداد مفاتيح Google OAuth'),
                    onPressed: () async {
                      final saved = await GoogleDriveOAuthDialog.show(context);
                      if (saved && mounted) {
                        _showMsg('تم حفظ مفاتيح Google OAuth بنجاح ✓ اضغط الآن "تسجيل الدخول بحساب Google Drive"');
                      }
                    },
                  ),
                ],
              ),
              if (_cloudMessage != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _cloudMessage!,
                    style: TextStyle(color: _cloudMsgIsError ? Colors.orangeAccent : Colors.greenAccent, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 10),
              const Text(
                'ملاحظة: النسخ الاحتياطي التلقائي المحلي وعلى سحابة Supabase وخزينة التليجرام يعمل تلقائياً حتى لو تخطيت ربط Google Drive الآن.',
                style: TextStyle(color: Colors.grey, fontSize: 11.5),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTopologyChoiceCard({
    required TopologyMode mode,
    required String title,
    required String subtitle,
    required IconData icon,
    required bool enabled,
  }) {
    final isSelected = _topologyMode == mode;
    return Expanded(
      child: InkWell(
        onTap: enabled ? () => setState(() => _topologyMode = mode) : null,
        borderRadius: BorderRadius.circular(14),
        child: Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isSelected ? Colors.cyanAccent.withValues(alpha: 0.12) : const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: isSelected ? Colors.cyanAccent : Colors.white10, width: isSelected ? 1.5 : 1),
            ),
            child: Column(
              children: [
                Icon(icon, color: isSelected ? Colors.cyanAccent : Colors.grey, size: 28),
                const SizedBox(height: 8),
                Text(title, style: TextStyle(color: isSelected ? Colors.white : Colors.white70, fontWeight: FontWeight.bold, fontSize: 12), textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text(subtitle, style: const TextStyle(color: Colors.grey, fontSize: 10), textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showAddDeviceDialog() {
    _newDeviceNameCtrl.text = 'كاشير ${_wizardDevices.length + 1}';
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text('إضافة جهاز نقطة بيع / كاشير جديد', style: TextStyle(color: Colors.white, fontSize: 15)),
          content: TextField(
            controller: _newDeviceNameCtrl,
            style: const TextStyle(color: Colors.white),
            decoration: _darkInput('اسم الجهاز', Icons.point_of_sale_rounded),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء', style: TextStyle(color: Colors.grey))),
            FilledButton(
              onPressed: () async {
                final name = _newDeviceNameCtrl.text.trim();
                if (name.isNotEmpty) {
                  final newDev = await DeviceBranchManagerService.addDevice(branchId: 'main', name: name);
                  if (mounted) setState(() => _wizardDevices.add(newDev));
                  if (ctx.mounted) Navigator.pop(ctx);
                }
              },
              child: const Text('إضافة وتوليد الرمز'),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // Step 6: AI Invoice Ingestion
  // ==========================================
  Widget _buildStep6InvoicesAi() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'إدخال فواتير الموردين بالذكاء الاصطناعي (اختياري)',
          description: 'يمكنك رفع صورة أي فاتورة ورقية لتحليل بنودها تلقائياً، أو تخطي هذه الخطوة والانتقال مباشرة لجدول الأدوية والجرد.',
          icon: Icons.auto_awesome_rounded,
        ),
        InkWell(
          onTap: _pickAndAnalyzeInvoiceImage,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.cyanAccent.withValues(alpha: 0.35)),
            ),
            child: Column(
              children: [
                Icon(_invoiceImageFile != null ? Icons.image_rounded : Icons.add_a_photo_rounded, color: Colors.cyanAccent, size: 46),
                const SizedBox(height: 12),
                Text(
                  _invoiceImageFile != null
                      ? 'تم اختيار الفاتورة: ${_invoiceImageFile!.path.split(Platform.pathSeparator).last}'
                      : 'اضغط لاختيار صورة الفاتورة الورقية للتحليل الفوري',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const SizedBox(height: 6),
                const Text('يدعم صور الفواتير (JPG, PNG)', style: TextStyle(color: Colors.grey, fontSize: 11)),
              ],
            ),
          ),
        ),
        if (_isAnalyzingInvoice)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Column(
              children: [
                LinearProgressIndicator(color: Colors.cyanAccent),
                SizedBox(height: 10),
                Text('جاري قراءة الفاتورة وتحليل بنودها بالذكاء الاصطناعي...', style: TextStyle(color: Colors.cyanAccent, fontSize: 12)),
              ],
            ),
          ),
        if (_aiErrorMsg != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_aiErrorMsg!, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5)),
          ),
        if (_extractedInvoiceItems.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('البنود المستخرجة (${_extractedInvoiceItems.length} صنف):', style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _extractedInvoiceItems.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (ctx, i) {
              final itm = _extractedInvoiceItems[i];
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(10)),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: Text(itm['name']?.toString() ?? 'صنف', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12.5))),
                    Text('الكمية: ${itm['qty']} | التكلفة: ${itm['cost']} ${_currencyCtrl.text}', style: const TextStyle(color: Colors.cyanAccent, fontSize: 11.5)),
                  ],
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Future<void> _pickAndAnalyzeInvoiceImage() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    final file = File(picked.path);
    setState(() {
      _invoiceImageFile = file;
      _isAnalyzingInvoice = true;
      _aiErrorMsg = null;
    });

    try {
      final bytes = await file.readAsBytes();
      final base64 = base64Encode(bytes);
      const prompt = 'استخرج قائمة الأدوية والكميات والتكلفة بصيغة JSON: {"items":[{"name":"...","qty":1,"cost":0}]}';
      final res = await GeminiOnlineAiService.askAi(
        prompt: prompt,
        imageBase64: base64,
        jsonMode: true,
      );
      final clean = res.replaceAll('```json', '').replaceAll('```', '').trim();
      final decoded = jsonDecode(clean);

      final items = <Map<String, dynamic>>[];
      if (decoded is Map && decoded['items'] is List) {
        for (final item in decoded['items']) {
          items.add({
            'name': item['name'] ?? item['itemName'] ?? 'صنف',
            'qty': item['quantity'] ?? item['qty'] ?? 1,
            'cost': item['price'] ?? item['cost'] ?? 0.0,
          });
        }
      }
      if (!mounted) return;
      setState(() {
        _isAnalyzingInvoice = false;
        _extractedInvoiceItems = items;
        if (items.isEmpty) {
          _aiErrorMsg = 'لم يتم العثور على بنود واضحة في الصورة. يمكنك المتابعة لجدول الأدوية في الخطوة التالية.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isAnalyzingInvoice = false;
        _aiErrorMsg = 'تعذر الاتصال بخدمة التحليل الذكي حالياً. يمكنك تخطي هذه الخطوة وإدخال الجرد من جدول الأدوية في الخطوة التالية.';
      });
    }
  }

  // ==========================================
  // Step 7: Full Paginated Medicines Table (33,558) + Select for Stock + Full Edit
  // ==========================================
  Widget _buildStep7InitialStock() {
    final totalPages = (_totalMedicinesCount / _medicinesPageSize).ceil().clamp(1, 99999);
    final safePage = _medicinesPage.clamp(0, totalPages - 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'جدول جميع الأدوية ($_totalMedicinesCount دواء) والجرد الأولي بالباكت / الشريط / الحبة',
          description: 'استعرض جدول الأدوية الكامل أو ابحث بالاسم أو الباركود، واختر أي دواء لإدراجه بالمخزون الفعلي أو اضغط "تعديل" لتعديل بياناته وأسعاره وتعبئته مباشرة.',
          icon: Icons.inventory_2_rounded,
        ),

        // بطاقة إدخال الكمية للدواء المختار حالياً
        if (_selectedMedicine != null) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF102A43),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.cyanAccent, width: 1.4),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.medication_rounded, color: Colors.cyanAccent, size: 24),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _selectedMedicine!.nameAr,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                          Text(
                            '${_selectedMedicine!.nameEn ?? ''} • ${_selectedMedicine!.companyName ?? ''} • ${UnitConverter.describePacking(medicineType: _selectedMedicine!.medicineType, qtyPerCarton: _selectedMedicine!.qtyPerCarton, qtyPerPack: _selectedMedicine!.qtyPerPack, qtyPerStrip: _selectedMedicine!.qtyPerStrip)}',
                            style: const TextStyle(color: Colors.cyanAccent, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.amberAccent, side: const BorderSide(color: Colors.amberAccent)),
                      icon: const Icon(Icons.edit_rounded, size: 16),
                      label: const Text('تعديل بطاقة الدواء'),
                      onPressed: () => _openMedicineEditor(_selectedMedicine),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'إغلاق البطاقة',
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => setState(() => _selectedMedicine = null),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (_selectedMedicine!.medicineType == 1) ...[
                      Expanded(
                        child: TextField(
                          controller: _stripsPerPackCtrl,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: Colors.white),
                          decoration: _darkInput('شريط / باكت', Icons.view_week_outlined),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _pillsPerStripCtrl,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: Colors.white),
                          decoration: _darkInput('حبة / شريط', Icons.circle_outlined),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: TextField(
                        controller: _qtyPacksCtrl,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold),
                        decoration: _darkInput('عدد البواكت', Icons.inventory_2_outlined),
                      ),
                    ),
                    if (_selectedMedicine!.medicineType == 1) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _qtyStripsCtrl,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold),
                          decoration: _darkInput('أشرطة إضافية', Icons.linear_scale),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _qtyPillsCtrl,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold),
                        decoration: _darkInput('حبات إضافية', Icons.scatter_plot_outlined),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _packPurchasePriceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        style: const TextStyle(color: Colors.white),
                        decoration: _darkInput('سعر شراء الباكت', Icons.shopping_cart_outlined),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _packSellingPriceCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold),
                        decoration: _darkInput('سعر بيع الباكت', Icons.sell_outlined),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _barcodeCtrl,
                        style: const TextStyle(color: Colors.amberAccent),
                        decoration: _darkInput('باركود الشركة (بالقارئ)', Icons.qr_code_scanner_rounded),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: InkWell(
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: _expiryDate,
                            firstDate: DateTime.now(),
                            lastDate: DateTime.now().add(const Duration(days: 365 * 10)),
                          );
                          if (picked != null) setState(() => _expiryDate = picked);
                        },
                        child: InputDecorator(
                          decoration: _darkInput('تاريخ الصلاحية', Icons.calendar_today),
                          child: Text(DateFormat('yyyy-MM-dd').format(_expiryDate), style: const TextStyle(color: Colors.white, fontSize: 13)),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.greenAccent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                    ),
                    icon: _savingStockItem
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                        : const Icon(Icons.add_task_rounded),
                    label: const Text('حفظ وإدراج بالمخزون الفعلي الآن', style: TextStyle(fontWeight: FontWeight.bold)),
                    onPressed: _savingStockItem ? null : _saveCurrentStockItemToDb,
                  ),
                ),
              ],
            ),
          ),
        ],

        // شريط الأدوات: زر عرض جدول الأدوية + بحث + إضافة دواء جديد
        Row(
          children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: _showMedicinesTable ? Colors.teal : Colors.cyanAccent,
                foregroundColor: _showMedicinesTable ? Colors.white : Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              ),
              icon: Icon(_showMedicinesTable ? Icons.table_rows_rounded : Icons.list_alt_rounded),
              label: Text(_showMedicinesTable ? 'جدول جميع الأدوية ($_totalMedicinesCount)' : 'عرض قائمة وجدول جميع الأدوية ($_totalMedicinesCount)'),
              onPressed: () {
                setState(() => _showMedicinesTable = !_showMedicinesTable);
                if (_showMedicinesTable && _pagedMedicines.isEmpty) {
                  _loadMedicinesPage(resetPage: true);
                }
              },
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _medSearchCtrl,
                style: const TextStyle(color: Colors.white),
                onChanged: (_) => _loadMedicinesPage(resetPage: true),
                decoration: _darkInput('ابحث في جدول الأدوية بالاسم العربي أو الإنجليزي أو العلمي أو الباركود...', Icons.search),
              ),
            ),
            const SizedBox(width: 10),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.cyanAccent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              ),
              icon: const Icon(Icons.add_rounded),
              label: const Text('إضافة دواء جديد', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () => _openMedicineEditor(null),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // جدول جميع الأدوية المرقّم
        if (_showMedicinesTable)
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white12),
            ),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFF0F2942),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
                  ),
                  child: const Row(
                    children: [
                      Expanded(flex: 3, child: Text('اسم الدواء (التجاري والعلمي)', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      Expanded(flex: 2, child: Text('الشركة المصنعة', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      Expanded(flex: 2, child: Text('التعبئة', style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      Expanded(flex: 1, child: Text('بيع الباكت', textAlign: TextAlign.center, style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      Expanded(flex: 1, child: Text('الباركود', textAlign: TextAlign.center, style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                      SizedBox(width: 185, child: Text('إجراءات (اختيار / تعديل)', textAlign: TextAlign.center, style: TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12))),
                    ],
                  ),
                ),
                if (_loadingMedicinesTable)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator(color: Colors.cyanAccent)),
                  )
                else if (_pagedMedicines.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('لا توجد أدوية مطابقة للبحث.', style: TextStyle(color: Colors.grey)),
                  )
                else
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _pagedMedicines.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white10),
                    itemBuilder: (_, i) {
                      final m = _pagedMedicines[i];
                      final pricing = UnitConverter.resolvePricing(
                        medicineType: m.medicineType,
                        unit: m.unit,
                        purchasePrice: m.purchasePrice,
                        sellingPrice: m.sellingPrice,
                        qtyPerCarton: m.qtyPerCarton,
                        qtyPerPack: m.qtyPerPack,
                        qtyPerStrip: m.qtyPerStrip,
                        cartonPurchasePrice: m.cartonPurchasePrice,
                        cartonSellingPrice: m.cartonSellingPrice,
                        packPurchasePrice: m.packPurchasePrice,
                        packSellingPrice: m.packSellingPrice,
                        stripPurchasePrice: m.stripPurchasePrice,
                        stripSellingPrice: m.stripSellingPrice,
                      );
                      final isChosen = _selectedMedicine?.id == m.id;
                      final displayBarcode = (m.barcode.isEmpty || m.barcode.startsWith('CLR-')) ? '—' : m.barcode;

                      return Container(
                        color: isChosen ? Colors.cyanAccent.withValues(alpha: 0.1) : Colors.transparent,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(m.nameAr, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12.5)),
                                  if ((m.nameEn ?? '').isNotEmpty || (m.nameScientific ?? '').isNotEmpty)
                                    Text(
                                      '${m.nameEn ?? ''}${(m.nameScientific ?? '').isNotEmpty ? ' • ${m.nameScientific}' : ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.grey, fontSize: 11),
                                    ),
                                ],
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(m.companyName ?? '-', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                UnitConverter.describePacking(
                                  medicineType: m.medicineType,
                                  qtyPerCarton: m.qtyPerCarton,
                                  qtyPerPack: m.qtyPerPack,
                                  qtyPerStrip: m.qtyPerStrip,
                                ).replaceFirst('التعبئة: ', ''),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                              ),
                            ),
                            Expanded(
                              flex: 1,
                              child: Text(
                                UnitConverter.formatPrice(pricing.packSell ?? pricing.unitSell),
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 12),
                              ),
                            ),
                            Expanded(
                              flex: 1,
                              child: Text(
                                displayBarcode,
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.amberAccent, fontSize: 11, fontFamily: 'monospace'),
                              ),
                            ),
                            SizedBox(
                              width: 185,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  FilledButton.tonal(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.cyanAccent.withValues(alpha: 0.2),
                                      foregroundColor: Colors.cyanAccent,
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      minimumSize: Size.zero,
                                    ),
                                    onPressed: () => _selectMedicineForStock(m),
                                    child: const Text('اختيار للجرد', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                                  ),
                                  const SizedBox(width: 6),
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      foregroundColor: Colors.amberAccent,
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                      minimumSize: Size.zero,
                                    ),
                                    icon: const Icon(Icons.edit_rounded, size: 15),
                                    label: const Text('تعديل', style: TextStyle(fontSize: 11.5)),
                                    onPressed: () => _openMedicineEditor(m),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                _buildPaginationBar(
                  currentPage: safePage,
                  totalPages: totalPages,
                  onPrev: safePage > 0
                      ? () {
                          _medicinesPage = safePage - 1;
                          _loadMedicinesPage();
                        }
                      : null,
                  onNext: safePage < totalPages - 1
                      ? () {
                          _medicinesPage = safePage + 1;
                          _loadMedicinesPage();
                        }
                      : null,
                ),
              ],
            ),
          ),

        const SizedBox(height: 16),
        if (_savedStockItems.isNotEmpty) ...[
          Text('الأصناف المُدرجة فعلياً في المخزون (${_savedStockItems.length} صنف):', style: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold, fontSize: 13.5)),
          const SizedBox(height: 8),
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _savedStockItems.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (ctx, i) {
              final itm = _savedStockItems[i];
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(10)),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(itm['name'] ?? '', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                    ),
                    Text(
                      '${itm['qtyFormatted']} • بيع الباكت: ${itm['packSell']} ${_currencyCtrl.text} • صلاحية: ${itm['expiry']}',
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 11.5),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildPaginationBar({
    required int currentPage,
    required int totalPages,
    required VoidCallback? onPrev,
    required VoidCallback? onNext,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: const BoxDecoration(
        color: Color(0xFF162133),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(14)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white70, side: const BorderSide(color: Colors.white24)),
            icon: const Icon(Icons.chevron_right_rounded, size: 18),
            label: const Text('الصفحة السابقة'),
            onPressed: onPrev,
          ),
          Text(
            'صفحة ${currentPage + 1} من $totalPages',
            style: const TextStyle(color: Colors.cyanAccent, fontWeight: FontWeight.bold, fontSize: 12.5),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white70, side: const BorderSide(color: Colors.white24)),
            icon: const Icon(Icons.chevron_left_rounded, size: 18),
            label: const Text('الصفحة التالية'),
            onPressed: onNext,
          ),
        ],
      ),
    );
  }

  // ==========================================
  // Step 8: Real Summary & Launch
  // ==========================================
  Widget _buildStep8Finish() {
    final openingCash = _openingCashRecorded
        ? _recordedOpeningCash
        : (double.tryParse(_openingDrawerCashCtrl.text.trim()) ?? 0.0);
    final totalStockCost = _savedStockItems.fold<double>(0.0, (s, e) => s + ((e['totalCost'] as num?)?.toDouble() ?? 0.0));

    return Column(
      children: [
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.greenAccent.withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.rocket_launch_rounded, color: Colors.greenAccent, size: 56),
        ),
        const SizedBox(height: 16),
        Text(
          'تهانينا! ${_pharmacyNameCtrl.text.trim().isEmpty ? 'صيدليتك' : _pharmacyNameCtrl.text.trim()} جاهزة للعمل الآن 🚀',
          style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.center,
          children: [
            _summaryCard('رصيد الدرج الافتتاحي', '${openingCash.toStringAsFixed(0)} ${_currencyCtrl.text}', Icons.point_of_sale_rounded, Colors.greenAccent),
            _summaryCard('الشركات المعتمدة', '${_selectedCompanyIds.length} شركة', Icons.business_rounded, Colors.cyanAccent),
            _summaryCard('الموردون المعتمدون', '${_selectedSupplierIds.length} مورد', Icons.local_shipping_rounded, Colors.lightBlueAccent),
            _summaryCard('أصناف الجرد الأولي', '${_savedStockItems.length} صنف (${totalStockCost.toStringAsFixed(0)} ${_currencyCtrl.text})', Icons.inventory_2_rounded, Colors.amberAccent),
          ],
        ),
        const SizedBox(height: 28),
        SizedBox(
          width: 340,
          height: 52,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.greenAccent,
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
            icon: _isFinishing
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                : const Icon(Icons.check_circle_rounded, size: 24),
            label: const Text('اعتماد البيانات وبدء استخدام النظام الآن', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            onPressed: _isFinishing ? null : () => _finishOnboarding(skipAll: false),
          ),
        ),
      ],
    );
  }

  Widget _summaryCard(String title, String value, IconData icon, Color color) {
    return Container(
      width: 200,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 6),
          Text(title, style: const TextStyle(color: Colors.grey, fontSize: 11)),
          const SizedBox(height: 4),
          Text(value, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 13.5), textAlign: TextAlign.center),
        ],
      ),
    );
  }

  InputDecoration _darkInput(String label, IconData icon, {String? suffixText}) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: Colors.grey, fontSize: 12.5),
      suffixText: suffixText,
      suffixStyle: const TextStyle(color: Colors.greenAccent, fontWeight: FontWeight.bold),
      filled: true,
      fillColor: const Color(0xFF0F172A),
      prefixIcon: Icon(icon, color: Colors.cyanAccent, size: 19),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    );
  }

  // ==========================================
  // Bottom Navigation Bar (Prev, Skip on EVERY step, Next)
  // ==========================================
  Widget _buildBottomNav() {
    final isFirstStep = _currentStep == 0;
    final isLastStep = _currentStep == _totalSteps - 1;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
      decoration: const BoxDecoration(
        color: Color(0xFF1E293B),
        border: Border(top: BorderSide(color: Colors.white10)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (!isFirstStep)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white70,
                side: const BorderSide(color: Colors.white24),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              label: const Text('السابق'),
              onPressed: _prevStep,
            )
          else
            const SizedBox(width: 90),

          if (!isLastStep)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.amberAccent),
              icon: const Icon(Icons.skip_next_rounded, size: 20),
              label: const Text('تخطي هذه الخطوة', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () => _saveCurrentStepAndAdvance(isSkipping: true),
            )
          else
            const SizedBox(),

          if (!isLastStep)
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.cyanAccent,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: const Text('حفظ والمتابعة للتالي', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () => _saveCurrentStepAndAdvance(isSkipping: false),
            )
          else
            const SizedBox(width: 90),
        ],
      ),
    );
  }
}
