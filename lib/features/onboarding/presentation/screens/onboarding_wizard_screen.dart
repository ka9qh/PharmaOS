// معالج الإعداد والتشغيل والتهيئة لأول مرة - PharmaOS
// يظهر تلقائياً عند أول تفعيل للنظام ليُدخل الصيدلي كافة البيانات الحقيقية خطوة بخطوة:
// 1. بيانات الصيدلية الرسمية
// 2. رصيد درج الصيدلية الافتتاحي والالتزامات السابقة (قيد أونكس رسمي)
// 3. شركات الأدوية المتعامل معها (من الدليل الحقيقي + إضافة)
// 4. الموردون والموزعون المتعامل معهم (من الدليل الحقيقي + إضافة)
// 5. هيكلية الأجهزة والفروع والنسخ السحابي
// 6. قراءة فواتير الشراء بالذكاء الاصطناعي (اختياري)
// 7. الجرد الأولي للمخزون بالباكت/الشريط/الحبة وربط باركود الشركة
// 8. ملخص التهيئة والانطلاق — مع زر "تخطي" مستقل لكل واجهة.

import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/services/cloud_backup_service.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../../core/services/device_branch_manager_service.dart';
import '../../../../core/services/gemini_online_ai_service.dart';
import '../../../../core/services/license_service.dart';
import '../../../../core/services/onyx_treasury_guard.dart';
import '../../../../core/services/partnered_entities_service.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../companies/domain/entities/companies_entity.dart';
import '../../../companies/domain/repositories/companies_repository.dart';
import '../../../inventory/domain/repositories/inventory_repository.dart';
import '../../../medicines/domain/entities/medicines_entity.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../settings/domain/repositories/settings_repository.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/domain/repositories/suppliers_repository.dart';

class OnboardingWizardScreen extends ConsumerStatefulWidget {
  const OnboardingWizardScreen({super.key});

  @override
  ConsumerState<OnboardingWizardScreen> createState() => _OnboardingWizardScreenState();
}

class _OnboardingWizardScreenState extends ConsumerState<OnboardingWizardScreen> {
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

  // ---------------- Step 3: Companies (Real DB) ----------------
  List<CompanyEntity> _allCompanies = [];
  final Set<int> _selectedCompanyIds = {};
  final _companySearchCtrl = TextEditingController();
  final _newCompanyCtrl = TextEditingController();
  bool _loadingCompanies = false;

  // ---------------- Step 4: Suppliers (Real DB) ----------------
  List<SupplierEntity> _allSuppliers = [];
  final Set<int> _selectedSupplierIds = {};
  final _supplierSearchCtrl = TextEditingController();
  final _newSupplierNameCtrl = TextEditingController();
  final _newSupplierPhoneCtrl = TextEditingController();
  bool _loadingSuppliers = false;

  // ---------------- Step 5: Devices, Branches & Cloud ----------------
  TopologyMode _topologyMode = TopologyMode.singleDevice;
  final List<DeviceConfig> _wizardDevices = [];
  final _newDeviceNameCtrl = TextEditingController();
  final _cloudEmailCtrl = TextEditingController();
  final _cloudPassCtrl = TextEditingController();
  bool _isConnectingCloud = false;
  String? _cloudMessage;

  // ---------------- Step 6: AI Invoice Scanner ----------------
  File? _invoiceImageFile;
  bool _isAnalyzingInvoice = false;
  String? _aiErrorMsg;
  List<Map<String, dynamic>> _extractedInvoiceItems = [];

  // ---------------- Step 7: Real Initial Stock Audit (Pack/Strip/Pill + Barcode) ----------------
  final _medSearchCtrl = TextEditingController();
  List<MedicineEntity> _medSearchResults = [];
  bool _searchingMeds = false;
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
    _cloudEmailCtrl.dispose();
    _cloudPassCtrl.dispose();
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

      if (!mounted) return;
      setState(() {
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

      _loadCompaniesAndSuppliers();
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

  Future<void> _searchMedicines(String q) async {
    final clean = q.trim();
    if (clean.length < 2) {
      setState(() => _medSearchResults = []);
      return;
    }
    setState(() => _searchingMeds = true);
    try {
      final list = await sl<MedicinesRepository>().getAll(searchQuery: clean);
      if (!mounted) return;
      setState(() {
        _medSearchResults = list.take(20).toList();
        _searchingMeds = false;
      });
    } catch (_) {
      if (mounted) setState(() => _searchingMeds = false);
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
      _medSearchResults = [];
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
  }

  Future<void> _saveCurrentStockItemToDb() async {
    final med = _selectedMedicine;
    if (med == null) {
      _showMsg('يرجى البحث واختيار الدواء أولاً', isError: true);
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
      // 1. إدراج الدفعة كرصيد افتتاحي بتمويل المالك (قيد أونكس: مدين 1102 المخزون / دائن 3101 رأس المال)
      await sl<InventoryRepository>().receiveStock(
        medicineId: med.id,
        batchNumber: _batchNoCtrl.text.trim().isEmpty ? 'INIT-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}' : _batchNoCtrl.text.trim(),
        expiryDate: _expiryDate,
        quantity: totalPills,
        purchasePrice: unitPurch,
        fundingSource: 'owner_capital',
      );

      // 2. تحديث أسعار وتعبئة الدواء وباركود الشركة إن تم مسحه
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
        _medSearchCtrl.clear();
        _barcodeCtrl.clear();
        _batchNoCtrl.clear();
      });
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
      // حفظ تلقائي لبيانات كل خطوة عند الضغط على "المتابعة والتالي"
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
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 920),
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
      'شركات الأدوية المتعامل معها',
      'الموردون والموزعون المتعامل معهم',
      'الأجهزة والفروع والنسخ السحابي',
      'قراءة فواتير الموردين بالذكاء الاصطناعي',
      'الجرد الأولي للمخزون (باكت/شريط/حبة) والباركود',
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
      margin: const EdgeInsets.only(bottom: 20),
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
  // Step 3: Real Companies from DB + Add New
  // ==========================================
  Widget _buildStep3Companies() {
    final q = _companySearchCtrl.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _allCompanies.take(60).toList()
        : _allCompanies.where((c) => c.name.toLowerCase().contains(q) || (c.nameEn?.toLowerCase().contains(q) ?? false)).take(60).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'شركات الأدوية المتعامل معها (${_selectedCompanyIds.length} شركة محددة من أصل ${_allCompanies.length})',
          description: 'ابحث واختر شركات الأدوية التي تتعامل معها الصيدلية من الدليل الرسمي أو أضف شركة جديدة ليتم اعتمادها فوراً.',
          icon: Icons.business_rounded,
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _companySearchCtrl,
                style: const TextStyle(color: Colors.white),
                onChanged: (_) => setState(() {}),
                decoration: _darkInput('ابحث في دليل الشركات (${_allCompanies.length} شركة)...', Icons.search),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _newCompanyCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: _darkInput('أو أضف اسم شركة جديدة...', Icons.add_business_rounded),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.cyanAccent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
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
                  });
                  _showMsg('تمت إضافة الشركة ($val) واختيارها ✓');
                } catch (e) {
                  _showMsg('تعذر إضافة الشركة: $e', isError: true);
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loadingCompanies)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: filtered.map((c) {
              final isSelected = _selectedCompanyIds.contains(c.id);
              return FilterChip(
                selected: isSelected,
                label: Text(c.name, style: TextStyle(color: isSelected ? Colors.black : Colors.white, fontSize: 12)),
                selectedColor: Colors.cyanAccent,
                backgroundColor: const Color(0xFF1E293B),
                checkmarkColor: Colors.black,
                onSelected: (sel) {
                  setState(() {
                    if (sel) {
                      _selectedCompanyIds.add(c.id);
                    } else {
                      _selectedCompanyIds.remove(c.id);
                    }
                  });
                },
              );
            }).toList(),
          ),
      ],
    );
  }

  // ==========================================
  // Step 4: Real Suppliers from DB + Add New
  // ==========================================
  Widget _buildStep4Suppliers() {
    final q = _supplierSearchCtrl.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _allSuppliers.take(50).toList()
        : _allSuppliers.where((s) => s.name.toLowerCase().contains(q) || (s.contactInfo?.toLowerCase().contains(q) ?? false)).take(50).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'الموردون والوكلاء المعتمدون (${_selectedSupplierIds.length} مورد محدد من أصل ${_allSuppliers.length})',
          description: 'حدد الموردين والوكلاء الذين تشتري منهم الصيدلية أو أضف مورداً جديداً لربطه بفواتير الشراء وحسابات الديون.',
          icon: Icons.local_shipping_rounded,
        ),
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
                    });
                    _showMsg('تمت إضافة المورد ($name) واختياره ✓');
                  } catch (e) {
                    _showMsg('تعذر إضافة المورد: $e', isError: true);
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _supplierSearchCtrl,
          style: const TextStyle(color: Colors.white),
          onChanged: (_) => setState(() {}),
          decoration: _darkInput('ابحث في دليل الموردين (${_allSuppliers.length} مورد)...', Icons.search),
        ),
        const SizedBox(height: 12),
        if (_loadingSuppliers)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: filtered.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (ctx, i) {
              final s = filtered[i];
              final isSelected = _selectedSupplierIds.contains(s.id);
              return CheckboxListTile(
                value: isSelected,
                dense: true,
                title: Text(s.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: Text(
                  (s.contactInfo != null && s.contactInfo!.isNotEmpty) ? 'تواصل: ${s.contactInfo}' : 'مورد معتمد بالدليل',
                  style: const TextStyle(color: Colors.grey, fontSize: 11),
                ),
                activeColor: Colors.cyanAccent,
                checkColor: Colors.black,
                tileColor: const Color(0xFF1E293B),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                onChanged: (val) {
                  setState(() {
                    if (val == true) {
                      _selectedSupplierIds.add(s.id);
                    } else {
                      _selectedSupplierIds.remove(s.id);
                    }
                  });
                },
              );
            },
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
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(14)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('ربط حساب النسخ الاحتياطي السحابي (اختياري):', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _cloudEmailCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: _darkInput('البريد الإلكتروني (Gmail)', Icons.alternate_email_rounded),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _cloudPassCtrl,
                      obscureText: true,
                      style: const TextStyle(color: Colors.white),
                      decoration: _darkInput('كلمة مرور الأمان', Icons.lock_outline_rounded),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    icon: _isConnectingCloud
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.cloud_done_rounded),
                    label: const Text('ربط'),
                    onPressed: _isConnectingCloud
                        ? null
                        : () async {
                            setState(() => _isConnectingCloud = true);
                            final res = await CloudBackupService.loginAndConnectAccount(
                              email: _cloudEmailCtrl.text.trim(),
                              password: _cloudPassCtrl.text.trim(),
                            );
                            if (mounted) {
                              setState(() {
                                _isConnectingCloud = false;
                                _cloudMessage = res.message;
                              });
                            }
                          },
                  ),
                ],
              ),
              if (_cloudMessage != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_cloudMessage!, style: const TextStyle(color: Colors.greenAccent, fontSize: 12)),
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
  // Step 6: AI Invoice Ingestion (Optional, Zero Fake Fallback)
  // ==========================================
  Widget _buildStep6InvoicesAi() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'إدخال فواتير الموردين بالذكاء الاصطناعي (اختياري)',
          description: 'يمكنك رفع صورة أي فاتورة ورقية لتحليل بنودها تلقائياً، أو تخطي هذه الخطوة والانتقال مباشرة للجرد اليدوي السريع.',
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
          _aiErrorMsg = 'لم يتم العثور على بنود واضحة في الصورة. يمكنك المتابعة للجرد اليدوي في الخطوة التالية.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isAnalyzingInvoice = false;
        _aiErrorMsg = 'تعذر الاتصال بخدمة التحليل الذكي حالياً (تأكد من الإنترنت ومفتاح AI في الإعدادات). يمكنك تخطي هذه الخطوة وإدخال الجرد في الخطوة التالية.';
      });
    }
  }

  // ==========================================
  // Step 7: Real Initial Stock Audit (Pack / Strip / Pill + Barcode)
  // ==========================================
  Widget _buildStep7InitialStock() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildStepInfoBanner(
          title: 'الجرد الأولي لمخزون الصيدلية (باكت / شريط / حبة) وربط باركود الشركة',
          description: 'ابحث في دليل الـ 33,558 دواء الحقيقي، وأدخل الكميات الموجودة على الرفوف مع تاريخ الصلاحية وسعر الشراء والبيع وباركود العلبة — يُحفظ كل صنف فوراً في قاعدة البيانات كرصيد افتتاحي بتمويل المالك (لا يُخصم من درج الكاشير).',
          icon: Icons.inventory_2_rounded,
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(14)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('1. ابحث واختر الدواء من دليل السوق:', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 8),
              TextField(
                controller: _medSearchCtrl,
                style: const TextStyle(color: Colors.white),
                onChanged: _searchMedicines,
                decoration: _darkInput('اكتب اسم الدواء بالعربي أو الإنجليزي أو الباركود...', Icons.search),
              ),
              if (_searchingMeds)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: LinearProgressIndicator(color: Colors.cyanAccent),
                ),
              if (_medSearchResults.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  constraints: const BoxConstraints(maxHeight: 180),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _medSearchResults.length,
                    separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white10),
                    itemBuilder: (_, i) {
                      final m = _medSearchResults[i];
                      return ListTile(
                        dense: true,
                        title: Text(m.nameAr, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12.5)),
                        subtitle: Text('${m.nameEn ?? ''} • ${m.nameScientific ?? ''}', style: const TextStyle(color: Colors.grey, fontSize: 11)),
                        trailing: FilledButton.tonal(
                          onPressed: () => _selectMedicineForStock(m),
                          child: const Text('اختيار'),
                        ),
                      );
                    },
                  ),
                ),
              if (_selectedMedicine != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.cyanAccent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.cyanAccent.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.medication_rounded, color: Colors.cyanAccent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${_selectedMedicine!.nameAr} (${_selectedMedicine!.nameEn ?? ''})',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _selectedMedicine = null),
                        child: const Text('تغيير', style: TextStyle(color: Colors.amberAccent)),
                      ),
                    ],
                  ),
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
                      backgroundColor: Colors.cyanAccent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                    ),
                    icon: _savingStockItem
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                        : const Icon(Icons.add_task_rounded),
                    label: const Text('حفظ وإدراج بالمخزون الفعلي', style: TextStyle(fontWeight: FontWeight.bold)),
                    onPressed: _savingStockItem ? null : _saveCurrentStockItemToDb,
                  ),
                ),
              ],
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

          // زر تخطي ظاهر في جميع الواجهات (1 حتى 7)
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
