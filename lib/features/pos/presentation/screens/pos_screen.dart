// شاشة نقطة البيع (POS) المتقدمة - PharmaOS
// تدعم: قراءة الباركود، البحث اليدوي مع اختيار وحدات البيع (باكت/شريط/حبة)،
// الدفع النقدي، الدفع عبر المحافظ الإلكترونية، الدفع الآجل مع إضافة العميل فورياً،
// والخصومات، وحساب الباقي، وجدول البدائل التفاعلي المباشر، والطباعة الفورية.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/pos_provider.dart';
import '../widgets/pos_widget.dart';
import '../widgets/manual_add_dialog.dart';
import '../widgets/pos_returns_dialog.dart';
import '../widgets/bind_unrecognized_barcode_dialog.dart';
import '../widgets/clinical_interaction_banner.dart';
import '../widgets/smart_alternatives_dialog.dart';
import '../widgets/cash_drawer_breakdown_dialog.dart';
import '../../../customers/presentation/providers/customers_provider.dart';
import '../../../wallets/presentation/providers/wallets_provider.dart';
import '../../../wallets/domain/entities/wallet_entity.dart';
import '../../../wallets/presentation/widgets/wallets_management_widget.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../medicines/domain/entities/medicines_entity.dart';
import '../../../inventory/domain/repositories/inventory_repository.dart';
import '../../../ai/presentation/screens/ai_chat_screen.dart';
import '../../../medicines/presentation/screens/wanted_medicines_screen.dart';
import '../../../../core/widgets/floating_ai_assistant.dart';
import '../../../../core/widgets/internet_status_badge.dart';
import '../../../../core/widgets/searchable_entity_picker.dart';
import '../../../../core/database/app_database.dart';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../doctors/presentation/providers/doctors_provider.dart';
import '../../../prescriptions/presentation/providers/prescriptions_provider.dart';
import '../../../prescriptions/presentation/screens/tele_consultation_dialog.dart';
import '../../../sales/domain/repositories/sales_repository.dart';
import '../../domain/entities/pos_entity.dart';
import '../../../../core/services/shift_manager_service.dart';
import '../../../../core/services/official_date_time_service.dart';
import '../../../closing/presentation/widgets/shift_start_dialog.dart';
import '../../../closing/presentation/widgets/pre_exit_shift_closing_dialog.dart';

import '../../../../core/widgets/section_help_button.dart';
class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});

  @override
  ConsumerState<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends ConsumerState<PosScreen> {
  final _barcodeController = TextEditingController();
  final _barcodeFocusNode = FocusNode();
  final _rapidQtyController = TextEditingController(text: '1');
  final _rapidQtyFocusNode = FocusNode();
  MedicineEntity? _rapidSelectedMed;
  int _rapidSelectedStock = 0;
  String _rapidUnitName = 'باكت';
  int _rapidUnitMultiplier = 1;
  double _rapidUnitPrice = 0.0;
  List<({MedicineEntity med, int stock})> _rapidSuggestions = [];
  Timer? _rapidSearchDebounce;
  final _discountController = TextEditingController(text: '0');
  final _amountReceivedController = TextEditingController();
  final _referenceNumberController = TextEditingController();
  String? _discountError;
  int? _selectedWalletId;

  int _selectedCartIndex = 0;
  ActiveShiftModel? _activeShift;
  DateTime _currentClock = DateTime.now();
  StreamSubscription? _clockSub;

  double? _aiBtnLeft;
  double? _aiBtnTop;
  bool _isDraggingAiBtn = false;

  static const _prefAiBtnLeft = 'pos_ai_btn_left';
  static const _prefAiBtnTop = 'pos_ai_btn_top';

  bool _handleGlobalHardwareKey(KeyEvent event) {
    if (!mounted || event is! KeyDownEvent) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;

    if (event.logicalKey == LogicalKeyboardKey.f2) {
      _barcodeFocusNode.requestFocus();
      _barcodeController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _barcodeController.text.length,
      );
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.f9) {
      final st = ref.read(posNotifierProvider);
      if (!st.isProcessing && st.items.isNotEmpty) {
        if (!st.isCreditSale && st.amountReceived <= 0) {
          _amountReceivedController.text = st.total.toStringAsFixed(0);
          ref.read(posNotifierProvider.notifier).setAmountReceived(st.total);
        }
        _checkout();
      }
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_rapidSuggestions.isNotEmpty || _rapidSelectedMed != null || _barcodeController.text.isNotEmpty) {
        setState(() {
          _rapidSelectedMed = null;
          _rapidSuggestions = [];
          _barcodeController.clear();
        });
        _barcodeFocusNode.requestFocus();
        return true;
      }
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleGlobalHardwareKey);
    _clockSub = OfficialDateTimeService.secondStream.listen((time) {
      if (mounted) setState(() => _currentClock = time);
    });
    ShiftManagerService.activeShiftNotifier.addListener(_onActiveShiftChanged);
    _loadAiButtonPosition();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _checkAndPromptShift();
      if (mounted) {
        ref.read(posNotifierProvider.notifier).refreshStats();
      }
    });
  }

  void _onActiveShiftChanged() {
    if (!mounted) return;
    setState(() {
      _activeShift = ShiftManagerService.activeShiftNotifier.value;
    });
    ref.read(posNotifierProvider.notifier).refreshStats();
  }

  Future<void> _loadAiButtonPosition() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedLeft = prefs.getDouble(_prefAiBtnLeft);
      final savedTop = prefs.getDouble(_prefAiBtnTop);
      if (mounted && savedLeft != null && savedTop != null) {
        setState(() {
          _aiBtnLeft = savedLeft;
          _aiBtnTop = savedTop;
        });
      }
    } catch (_) {}
  }

  Future<void> _saveAiButtonPosition() async {
    if (_aiBtnLeft == null || _aiBtnTop == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_prefAiBtnLeft, _aiBtnLeft!);
      await prefs.setDouble(_prefAiBtnTop, _aiBtnTop!);
    } catch (_) {}
  }

  Future<void> _checkAndPromptShift({bool forceDialog = false}) async {
    // 1. فحص ذكي لليومية المفتوحة في نفس اليوم (مع الإصلاح التلقائي لرصيد العهدة المرحّل)
    final todayActive = await ShiftManagerService.getOrAutoResumeTodayShift();
    if (todayActive != null && !forceDialog) {
      if (mounted) {
        setState(() {
          _activeShift = todayActive;
        });
      }
      return;
    }

    // 2. إذا لم توجد يومية لليوم (يوم جديد أو طلب المستخدم فتح شاشة الإدارة يدوياً) نعرض نافذة بدء/استئناف اليومية
    final anyActive = todayActive ?? await ShiftManagerService.getActiveShift();
    if (!mounted) return;
    final newShift = await ShiftStartDialog.show(context, isDismissible: anyActive != null);
    if (mounted && newShift != null) {
      setState(() {
        _activeShift = newShift;
      });
      ref.read(posNotifierProvider.notifier).refreshStats();
    } else if (mounted && anyActive != null) {
      setState(() {
        _activeShift = anyActive;
      });
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalHardwareKey);
    ShiftManagerService.activeShiftNotifier.removeListener(_onActiveShiftChanged);
    _clockSub?.cancel();
    _rapidSearchDebounce?.cancel();
    _barcodeController.dispose();
    _barcodeFocusNode.dispose();
    _rapidQtyController.dispose();
    _rapidQtyFocusNode.dispose();
    _discountController.dispose();
    _amountReceivedController.dispose();
    _referenceNumberController.dispose();
    super.dispose();
  }

  Future<void> _swapMedicineWithAlternative(CartItem targetItem, MedicineEntity newMedicine) async {
    final availableQty = await sl<InventoryRepository>().getAvailableQuantity(newMedicine.id);
    if (availableQty <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: Colors.white),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'عذراً، الدواء البديل "${newMedicine.nameAr}" غير متوفر حالياً في المخزون (الرصيد 0).',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            backgroundColor: Colors.red.shade700,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 4),
          ),
        );
      }
      return;
    }

    ref.read(posNotifierProvider.notifier).replaceMedicineInCart(targetItem, newMedicine);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.swap_horiz, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'تم استبدال "${targetItem.medicineName}" بـ "${newMedicine.nameAr}" فورياً بنجاح 🔄',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF059669),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  void _onRapidSearchChanged(String raw) {
    _rapidSearchDebounce?.cancel();
    final q = raw.trim();
    if (q.isEmpty) {
      if (_rapidSuggestions.isNotEmpty) {
        setState(() => _rapidSuggestions = []);
      }
      return;
    }
    _rapidSearchDebounce = Timer(const Duration(milliseconds: 110), () async {
      try {
        final meds = await sl<MedicinesRepository>().getAll(searchQuery: q, limit: 10);
        final top = meds.take(8).toList();
        final invRepo = sl<InventoryRepository>();
        final enriched = <({MedicineEntity med, int stock})>[];
        for (final m in top) {
          final st = await invRepo.getAvailableQuantity(m.id);
          enriched.add((med: m, stock: st));
        }
        if (mounted && _barcodeController.text.trim() == q) {
          setState(() => _rapidSuggestions = enriched);
        }
      } catch (_) {}
    });
  }

  Future<void> _selectForRapidEntry(MedicineEntity med, {int? knownStock}) async {
    final stock = knownStock ?? await sl<InventoryRepository>().getAvailableQuantity(med.id);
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

    String unitName;
    int multiplier;
    double unitPrice;
    if (med.medicineType == 1 && pricing.packSell != null && pricing.packSell! > 0) {
      unitName = 'باكت';
      multiplier = pricing.qtyPerPack * pricing.qtyPerStrip;
      unitPrice = pricing.packSell!;
    } else if (med.medicineType == 2 && pricing.packSell != null && pricing.packSell! > 0) {
      unitName = 'باكت';
      multiplier = pricing.qtyPerPack;
      unitPrice = pricing.packSell!;
    } else if (med.medicineType == 6 && pricing.packSell != null && pricing.packSell! > 0) {
      // حفاضات / باكت + حبة مفردة (بدون شريط)
      unitName = 'باكت';
      multiplier = pricing.qtyPerPack;
      unitPrice = pricing.packSell!;
    } else if (med.medicineType == 7 && pricing.packSell != null && pricing.packSell! > 0) {
      // عطور تعبئة بالملي
      unitName = 'زجاجة';
      multiplier = pricing.qtyPerPack;
      unitPrice = pricing.packSell!;
    } else {
      // يشمل النوع 5 (حليب أطفال / بيسكي / ريري / رضاعات / مشهيات / مراهم / شامبو / عطر مغلف — يباع بالعلبة/العبوة الكاملة فقط)
      unitName = pricing.effectiveUnitName;
      multiplier = 1;
      unitPrice = pricing.unitSell;
    }

    if (!mounted) return;
    setState(() {
      _rapidSelectedMed = med;
      _rapidSelectedStock = stock;
      _rapidUnitName = unitName;
      _rapidUnitMultiplier = multiplier;
      _rapidUnitPrice = unitPrice;
      _rapidSuggestions = [];
      _barcodeController.text = med.nameAr;
      _rapidQtyController.text = '1';
      _rapidQtyController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _rapidQtyController.text.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _rapidQtyFocusNode.requestFocus();
        _rapidQtyController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _rapidQtyController.text.length,
        );
      }
    });
  }

  void _setRapidUnit(String uName, int mult, double price) {
    setState(() {
      _rapidUnitName = uName;
      _rapidUnitMultiplier = mult;
      _rapidUnitPrice = price;
    });
    _rapidQtyFocusNode.requestFocus();
    _rapidQtyController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _rapidQtyController.text.length,
    );
  }

  void _commitRapidEntry() {
    final med = _rapidSelectedMed;
    if (med == null) return;
    final qty = int.tryParse(_rapidQtyController.text.trim()) ?? 1;
    if (qty <= 0) {
      _rapidQtyFocusNode.requestFocus();
      return;
    }
    ref.read(posNotifierProvider.notifier).addMedicineWithQuantity(
          med,
          qty,
          _rapidUnitName,
          _rapidUnitMultiplier,
          _rapidUnitPrice,
        );
    setState(() {
      _rapidSelectedMed = null;
      _rapidSuggestions = [];
      _barcodeController.clear();
      _rapidQtyController.text = '1';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _barcodeFocusNode.requestFocus();
    });
  }

  void _cancelRapidEntry() {
    setState(() {
      _rapidSelectedMed = null;
      _rapidSuggestions = [];
      _barcodeController.clear();
      _rapidQtyController.text = '1';
    });
    _barcodeFocusNode.requestFocus();
  }

  Future<void> _openSmartAlternativesForMedicine(MedicineEntity med) async {
    final chosen = await SmartAlternativesDialog.show(
      context,
      targetMedicine: med,
    );
    if (chosen != null && mounted) {
      await _selectForRapidEntry(chosen);
    }
  }

  Future<void> _submitBarcode(String value) async {
    final barcode = value.trim();
    if (barcode.isEmpty) return;

    // إذا كان هناك اقتراحات ظاهرة، نختار الأول مباشرة بسرعة فائقة
    if (_rapidSuggestions.isNotEmpty) {
      final exact = _rapidSuggestions.where((s) => s.med.barcode == barcode).firstOrNull ?? _rapidSuggestions.first;
      await _selectForRapidEntry(exact.med, knownStock: exact.stock);
      return;
    }

    // البحث الفوري المباشر عبر فهرس الباركود أولاً (مطابقة دقيقة لباركود الشركة)
    MedicineEntity? medicine = await sl<MedicinesRepository>().getByBarcode(barcode);
    if (medicine == null) {
      final medicines = await sl<MedicinesRepository>().getAll(searchQuery: barcode);
      medicine = medicines.where((m) => m.barcode == barcode).firstOrNull ??
          medicines.where((m) => m.sku == barcode).firstOrNull ??
          medicines.firstOrNull;
    }

    if (medicine == null) {
      _barcodeController.clear();
      if (!mounted) return;
      final boundMedicine = await BindUnrecognizedBarcodeDialog.show(
        context,
        scannedBarcode: barcode,
      );

      if (boundMedicine != null && mounted) {
        await _selectForRapidEntry(boundMedicine);
      } else {
        _barcodeFocusNode.requestFocus();
      }
      return;
    }

    await _selectForRapidEntry(medicine);
  }

  void _showAddNewCustomerDialog() {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.person_add, color: Colors.blue),
              SizedBox(width: 8),
              Text('إضافة عميل جديد للبيع الآجل'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'اسم العميل (إلزامي)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'رقم الهاتف (اختياري)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;
                final ok = await ref.read(customersNotifierProvider.notifier).add(
                      name: name,
                      phone: phoneCtrl.text.trim().isEmpty ? null : phoneCtrl.text.trim(),
                    );
                if (ok && mounted) {
                  Navigator.pop(ctx);
                  final updatedCustomers = ref.read(customersNotifierProvider).items;
                  final newCustomer = updatedCustomers.where((c) => c.name == name).firstOrNull;
                  if (newCustomer != null) {
                    ref.read(posNotifierProvider.notifier).setCustomer(newCustomer.id, newCustomer.name);
                  }
                }
              },
              child: const Text('حفظ واختيار'),
            ),
          ],
        ),
      ),
    );
  }

  void _showSuspendDialog() {
    final noteCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تعليق الفاتورة'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('هل تريد تعليق الفاتورة الحالية لإكمالها لاحقاً؟'),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: 'ملاحظة مرجعية (اختياري)',
                  hintText: 'مثلاً: العميل ذهب للصراف',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () async {
                final ok = await ref.read(posNotifierProvider.notifier).suspendCurrentSale(noteCtrl.text.trim());
                if (ok && mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('تم تعليق الفاتورة بنجاح'), backgroundColor: Colors.green),
                  );
                }
              },
              child: const Text('تعليق'),
            ),
          ],
        ),
      ),
    );
  }

  void _showSuspendedSalesDialog() async {
    final suspendedSales = await sl<SalesRepository>().getSuspendedSales();
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('الفواتير المعلقة'),
          content: SizedBox(
            width: double.maxFinite,
            height: 400,
            child: suspendedSales.isEmpty
                ? const Center(child: Text('لا توجد فواتير معلقة حالياً'))
                : ListView.separated(
                    itemCount: suspendedSales.length,
                    separatorBuilder: (_, __) => const Divider(),
                    itemBuilder: (context, index) {
                      final sale = suspendedSales[index];
                      final dt = DateTime.parse(sale['createdAt']).toLocal();
                      final timeStr = '${dt.hour}:${dt.minute.toString().padLeft(2, '0')}';
                      return ListTile(
                        leading: const Icon(Icons.pause_circle_outline, color: Colors.amber),
                        title: Text(sale['referenceNote']?.toString().isEmpty ?? true ? 'بدون ملاحظة' : sale['referenceNote']),
                        subtitle: Text('الوقت: $timeStr'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.restore, color: Colors.blue),
                              tooltip: 'استرجاع الفاتورة',
                              onPressed: () async {
                                Navigator.pop(ctx);
                                await ref.read(posNotifierProvider.notifier).loadSuspendedSale(sale);
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, color: Colors.red),
                              tooltip: 'حذف التعليق',
                              onPressed: () async {
                                await sl<SalesRepository>().deleteSuspendedSale(sale['id']);
                                if (mounted) {
                                  Navigator.pop(ctx);
                                  _showSuspendedSalesDialog();
                                }
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  void _showUnitChangeDialog(BuildContext context, WidgetRef ref, CartItem item) async {
    final medRepo = sl<MedicinesRepository>();
    final medicine = await medRepo.getById(item.medicineId);
    if (medicine == null || !context.mounted) return;

    final pricing = UnitConverter.resolvePricing(
      medicineType: medicine.medicineType,
      unit: medicine.unit,
      purchasePrice: medicine.purchasePrice,
      sellingPrice: medicine.sellingPrice,
      qtyPerCarton: medicine.qtyPerCarton,
      qtyPerPack: medicine.qtyPerPack,
      qtyPerStrip: medicine.qtyPerStrip,
      cartonPurchasePrice: medicine.cartonPurchasePrice,
      cartonSellingPrice: medicine.cartonSellingPrice,
      packPurchasePrice: medicine.packPurchasePrice,
      packSellingPrice: medicine.packSellingPrice,
      stripPurchasePrice: medicine.stripPurchasePrice,
      stripSellingPrice: medicine.stripSellingPrice,
    );

    final qtyPerCarton = pricing.qtyPerCarton > 0 ? pricing.qtyPerCarton : 1;
    final qtyPerPack = pricing.qtyPerPack;
    final qtyPerStrip = pricing.qtyPerStrip;
    final pillPrice = pricing.unitSell > 0 ? pricing.unitSell : 10.0;

    final packPrice = (pricing.packSell != null && pricing.packSell! > 0)
        ? pricing.packSell!
        : (medicine.medicineType == 2 ? pillPrice * qtyPerPack : pillPrice * qtyPerPack * qtyPerStrip);

    final stripPrice = (pricing.stripSell != null && pricing.stripSell! > 0)
        ? pricing.stripSell!
        : (pillPrice * qtyPerStrip);

    final cartonPrice = (pricing.cartonSell != null && pricing.cartonSell! > 0)
        ? pricing.cartonSell!
        : (medicine.medicineType == 3 || medicine.medicineType == 4 || medicine.medicineType == 5
            ? pillPrice * qtyPerCarton
            : packPrice * qtyPerCarton);

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('تغيير وحدة البيع: ${medicine.nameAr}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (medicine.medicineType == 5) ...[
                  // مستحضرات تجميل / حليب أطفال / بيسكي / ريري / رضاعات / مشهيات / مراهم / شامبوهات: وحدة مفردة فقط (+ كرتون اختياري)
                  if (medicine.qtyPerCarton != null && medicine.qtyPerCarton! > 1)
                    ListTile(
                      leading: const Icon(Icons.archive_outlined, color: Colors.teal),
                      title: Text('كرتون ($qtyPerCarton ${pricing.effectiveUnitName})'),
                      subtitle: Text('السعر: $cartonPrice ر.ي'),
                      onTap: () {
                        ref.read(posNotifierProvider.notifier).changeItemUnit(
                          item.medicineId,
                          item.selectedUnitMultiplier,
                          'كرتون',
                          qtyPerCarton,
                          cartonPrice,
                        );
                        Navigator.pop(ctx);
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.spa_outlined, color: Colors.teal),
                    title: Text('${pricing.effectiveUnitName} كاملة (وحدة واحدة فقط)'),
                    subtitle: Text('السعر: $pillPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        pricing.effectiveUnitName,
                        1,
                        pillPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                ] else if (medicine.medicineType == 6) ...[
                  // حفاضات / باكت + حبة مفردة (بدون شريط)
                  if (medicine.qtyPerCarton != null && medicine.qtyPerCarton! > 1)
                    ListTile(
                      leading: const Icon(Icons.archive_outlined, color: Colors.teal),
                      title: Text('كرتون ($qtyPerCarton باكت = ${qtyPerCarton * qtyPerPack} حبة)'),
                      subtitle: Text('السعر: $cartonPrice ر.ي'),
                      onTap: () {
                        ref.read(posNotifierProvider.notifier).changeItemUnit(
                          item.medicineId,
                          item.selectedUnitMultiplier,
                          'كرتون',
                          qtyPerCarton * qtyPerPack,
                          cartonPrice,
                        );
                        Navigator.pop(ctx);
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.inventory_2_outlined, color: Colors.teal),
                    title: Text('باكت / كيس ($qtyPerPack حبة)'),
                    subtitle: Text('السعر: $packPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'باكت',
                        qtyPerPack,
                        packPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.baby_changing_station_rounded, color: Colors.teal),
                    title: Text('${pricing.effectiveUnitName} مفردة (1)'),
                    subtitle: Text('السعر: $pillPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        pricing.effectiveUnitName,
                        1,
                        pillPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                ] else if (medicine.medicineType == 7) ...[
                  // عطور تعبئة بالملي: زجاجة كاملة أو بالملي
                  ListTile(
                    leading: const Icon(Icons.auto_awesome_outlined, color: Colors.purple),
                    title: Text('زجاجة كاملة ($qtyPerPack مل)'),
                    subtitle: Text('السعر: $packPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'زجاجة',
                        qtyPerPack,
                        packPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.water_drop_outlined, color: Colors.purple),
                    title: const Text('بالملي (1 مل)'),
                    subtitle: Text('السعر: $pillPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'مل',
                        1,
                        pillPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                ] else if (medicine.medicineType == 2) ...[
                  ListTile(
                    leading: const Icon(Icons.archive_outlined, color: Colors.blue),
                    title: Text('كرتون ($qtyPerCarton باكت = ${qtyPerCarton * qtyPerPack} إبرة)'),
                    subtitle: Text('السعر: $cartonPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'كرتون',
                        qtyPerCarton * qtyPerPack,
                        cartonPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.inventory_2_outlined, color: Colors.blue),
                    title: Text('باكت ($qtyPerPack إبرة)'),
                    subtitle: Text('السعر: $packPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'باكت',
                        qtyPerPack,
                        packPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.colorize_outlined, color: Colors.blue),
                    title: const Text('حبة (إبرة واحدة)'),
                    subtitle: Text('السعر: $pillPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'حبة',
                        1,
                        pillPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                ] else if (medicine.medicineType == 3) ...[
                  ListTile(
                    leading: const Icon(Icons.archive_outlined, color: Colors.blue),
                    title: Text('كرتون ($qtyPerCarton علبة)'),
                    subtitle: Text('السعر: $cartonPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'كرتون',
                        qtyPerCarton,
                        cartonPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.water_drop_outlined, color: Colors.blue),
                    title: const Text('علبة واحدة'),
                    subtitle: Text('السعر: $pillPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'علبة',
                        1,
                        pillPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                ] else if (medicine.medicineType == 4) ...[
                  ListTile(
                    leading: const Icon(Icons.archive_outlined, color: Colors.blue),
                    title: Text('كرتون ($qtyPerCarton حبة)'),
                    subtitle: Text('السعر: $cartonPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'كرتون',
                        qtyPerCarton,
                        cartonPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.medical_services_outlined, color: Colors.blue),
                    title: const Text('حبة واحدة'),
                    subtitle: Text('السعر: $pillPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'حبة',
                        1,
                        pillPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                ] else ...[
                  if (medicine.qtyPerCarton != null && medicine.qtyPerCarton! > 0)
                    ListTile(
                      leading: const Icon(Icons.archive_outlined, color: Colors.blue),
                      title: Text('كرتون ($qtyPerCarton باكت = ${qtyPerCarton * qtyPerPack * qtyPerStrip} حبة)'),
                      subtitle: Text('السعر: $cartonPrice ر.ي'),
                      onTap: () {
                        ref.read(posNotifierProvider.notifier).changeItemUnit(
                          item.medicineId,
                          item.selectedUnitMultiplier,
                          'كرتون',
                          qtyPerCarton * qtyPerPack * qtyPerStrip,
                          cartonPrice,
                        );
                        Navigator.pop(ctx);
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.inventory_2_outlined, color: Colors.blue),
                    title: Text('باكت (${qtyPerPack * qtyPerStrip} حبة)'),
                    subtitle: Text('السعر: $packPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'باكت',
                        qtyPerPack * qtyPerStrip,
                        packPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                  if (qtyPerStrip > 1)
                    ListTile(
                      leading: const Icon(Icons.view_headline, color: Colors.blue),
                      title: Text('شريط ($qtyPerStrip حبة)'),
                      subtitle: Text('السعر: $stripPrice ر.ي'),
                      onTap: () {
                        ref.read(posNotifierProvider.notifier).changeItemUnit(
                          item.medicineId,
                          item.selectedUnitMultiplier,
                          'شريط',
                          qtyPerStrip,
                          stripPrice,
                        );
                        Navigator.pop(ctx);
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.circle, size: 14, color: Colors.blue),
                    title: const Text('حبة (1 حبة)'),
                    subtitle: Text('السعر: $pillPrice ر.ي'),
                    onTap: () {
                      ref.read(posNotifierProvider.notifier).changeItemUnit(
                        item.medicineId,
                        item.selectedUnitMultiplier,
                        'حبة',
                        1,
                        pillPrice,
                      );
                      Navigator.pop(ctx);
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showAlternativesDialog(BuildContext context, CartItem item) async {
    final medRepo = sl<MedicinesRepository>();
    final medicine = await medRepo.getById(item.medicineId);
    if (medicine == null || !context.mounted) return;

    final selectedAlt = await SmartAlternativesDialog.show(
      context,
      targetMedicine: medicine,
    );

    if (selectedAlt != null && mounted) {
      await _swapMedicineWithAlternative(item, selectedAlt);
    }
  }

  Future<void> _checkout() async {
    final state = ref.read(posNotifierProvider);
    final rawDisc = double.tryParse(_discountController.text.trim()) ?? 0.0;
    String? error;
    if (rawDisc < 0) {
      error = 'الخصم لا يكون سالباً';
    } else if (state.discountIsPercent && rawDisc > 100) {
      error = 'النسبة بين 0 و 100%';
    } else if (!state.discountIsPercent && rawDisc > state.subtotal && state.subtotal > 0) {
      error = 'الخصم يتجاوز الإجمالي';
    }
    setState(() => _discountError = error);
    if (error != null) return;

    ref.read(posNotifierProvider.notifier).setDiscount(rawDisc);

    final ok = await ref.read(posNotifierProvider.notifier).checkout();
    if (ok && mounted) {
      final completedState = ref.read(posNotifierProvider);
      await showDialog(
        context: context,
        builder: (context) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: Colors.green.shade50, shape: BoxShape.circle),
                  child: const Icon(Icons.check_circle, color: Colors.green, size: 28),
                ),
                const SizedBox(width: 10),
                const Text('تمت عملية البيع بنجاح'),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'رقم الفاتورة: ${completedState.lastCompletedInvoice}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                const SizedBox(height: 8),
                Text(
                  'الإجمالي: ${completedState.lastCompletedTotal?.toStringAsFixed(0)} ريال',
                  style: const TextStyle(fontSize: 15, color: Colors.green, fontWeight: FontWeight.bold),
                ),
                if ((completedState.lastCompletedChange ?? 0) > 0)
                  Text(
                    'المبلغ المتبقي للعميل: ${completedState.lastCompletedChange!.toStringAsFixed(0)} ريال',
                    style: const TextStyle(fontSize: 14, color: Colors.blue, fontWeight: FontWeight.bold),
                  ),
                if (state.isCreditSale)
                  Text(
                    'العميل المدين: ${state.selectedCustomerName}',
                    style: const TextStyle(fontSize: 13, color: Colors.purple),
                  ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'المساعد الصيدلاني الذكي (AI)',
                icon: const Icon(Icons.smart_toy_outlined, color: Colors.teal),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const AiChatScreen()),
                  );
                },
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('تم'),
              ),
            ],
          ),
        ),
      );
      _discountController.text = '0';
      _amountReceivedController.clear();
      _referenceNumberController.clear();
      _barcodeFocusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(posNotifierProvider);
    final walletsAsync = ref.watch(walletsNotifierProvider);



    return Directionality(
      textDirection: TextDirection.rtl,
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.f2): () {
            _barcodeFocusNode.requestFocus();
            _barcodeController.selection = TextSelection(
              baseOffset: 0,
              extentOffset: _barcodeController.text.length,
            );
          },
          const SingleActivator(LogicalKeyboardKey.f9): () {
            if (!state.isProcessing && state.items.isNotEmpty) {
              _checkout();
            }
          },
          const SingleActivator(LogicalKeyboardKey.escape): _cancelRapidEntry,
        },
        child: Scaffold(
        backgroundColor: const Color(0xFFF1F5F9),
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leadingWidth: 56,
          titleSpacing: 6,
          leading: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Tooltip(
              message: 'لوحة التحكم وبقية الأقسام',
              child: Material(
                color: const Color(0xFF6366F1).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () {
                    if (Navigator.canPop(context)) {
                      Navigator.pop(context);
                    } else {
                      context.go('/dashboard');
                    }
                  },
                  child: const Center(
                    child: Icon(Icons.dashboard_rounded, color: Color(0xFF4F46E5), size: 22),
                  ),
                ),
              ),
            ),
          ),
          title: Row(
            children: [
              // عنوان نقطة البيع على اليمين بمساحة مريحة ومستقلة تماماً عن الأزرار
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: const Color(0xFF6366F1).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.point_of_sale_rounded, color: Color(0xFF6366F1), size: 20),
              ),
              const SizedBox(width: 8),
              const Text(
                'نقطة البيع',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(width: 14),
              // جميع الأزرار والشارات مرتبة من اليسار وقابلة للتمرير السلس في الشاشات الصغيرة دون تغطية أي زر
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const InternetStatusBadge(compact: true),
                        const SizedBox(width: 4),
                        const SectionHelpButton(sectionKey: SectionHelpKey.pos),
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.green.shade50,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.green.shade200),
                          ),
                          child: Text(
                            'المبيعات: ${state.todaySalesTotal.toStringAsFixed(0)} ر.ي',
                            style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green, fontSize: 11.5),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.orange.shade50,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.orange.shade200),
                          ),
                          child: Text(
                            'المرتجع: ${state.todayReturnsTotal.toStringAsFixed(0)} ر.ي',
                            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.orange.shade900, fontSize: 11.5),
                          ),
                        ),
                        const SizedBox(width: 5),
                        InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () async {
                            await CashDrawerBreakdownDialog.show(
                              context,
                              onRefresh: () => ref.read(posNotifierProvider.notifier).refreshStats(),
                            );
                            if (mounted) {
                              ref.read(posNotifierProvider.notifier).refreshStats();
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.blue.shade50,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.blue.shade300),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.point_of_sale, size: 13, color: Color(0xFF0284C7)),
                                const SizedBox(width: 4),
                                Text(
                                  'الدرج: ${state.cashInDrawerTotal.toStringAsFixed(0)} ر.ي 🔍',
                                  style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blue.shade900, fontSize: 11.5),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            backgroundColor: _activeShift != null ? const Color(0xFF10B981).withValues(alpha: 0.15) : Colors.amber.shade100,
                            foregroundColor: _activeShift != null ? const Color(0xFF047857) : Colors.amber.shade900,
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: Icon(_activeShift != null ? Icons.verified_user : Icons.warning_amber_rounded, size: 14),
                          label: Text(
                            _activeShift != null
                                ? 'وردية #${_activeShift!.shiftNumber} (${_activeShift!.cashierName})'
                                : 'بدء وردية',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5),
                          ),
                          onPressed: () => _checkAndPromptShift(forceDialog: true),
                        ),
                        const SizedBox(width: 5),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF8B5CF6).withValues(alpha: 0.15),
                            foregroundColor: const Color(0xFF6D28D9),
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.assessment_outlined, size: 14),
                          label: const Text('إغلاق اليومية', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11.5)),
                          onPressed: () async {
                            await PreExitShiftClosingDialog.show(
                              context,
                              isAppExitMode: false,
                              onProceedToBackupAndExit: () {
                                if (mounted) {
                                  _checkAndPromptShift(forceDialog: true);
                                }
                              },
                            );
                            if (mounted) {
                              final currentShift = await ShiftManagerService.getOrAutoResumeTodayShift() ??
                                  await ShiftManagerService.getActiveShift();
                              setState(() => _activeShift = currentShift);
                              ref.read(posNotifierProvider.notifier).refreshStats();
                            }
                          },
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF334155)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.access_time_filled, color: Color(0xFF38BDF8), size: 13),
                              const SizedBox(width: 5),
                              Text(
                                '${OfficialDateTimeService.formatDateArabicWithDay(_currentClock)} | ${OfficialDateTimeService.formatLiveTime(_currentClock)}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontFamily: 'monospace',
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.refresh, size: 19),
                          tooltip: 'تحديث بيانات الدرج والمبيعات',
                          onPressed: () => ref.read(posNotifierProvider.notifier).refreshStats(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            const double btnWidth = 235.0;
            const double btnHeight = 46.0;
            final double maxLeft = (constraints.maxWidth - btnWidth - 8.0).clamp(8.0, double.infinity);
            final double maxTop = (constraints.maxHeight - btnHeight - 8.0).clamp(8.0, double.infinity);
            final double effectiveLeft = (_aiBtnLeft ?? 16.0).clamp(8.0, maxLeft);
            final double effectiveTop = (_aiBtnTop ?? (constraints.maxHeight - 235.0)).clamp(8.0, maxTop);

            return Stack(
              children: [
                Column(
                  children: [
            // السطر الثاني: شريط الإجراءات والخدمات السريعة (Secondary Action Toolbar)
            Container(
              width: double.infinity,
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF6366F1).withValues(alpha: 0.12),
                        foregroundColor: const Color(0xFF6366F1),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      icon: const Icon(Icons.wifi_channel_rounded, size: 18),
                      label: const Text('استشارة المدير / قراءة روشتة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      onPressed: () => TeleConsultationDialog.show(
                        context,
                        onAddSuggestedMedicineToCart: (medName) => _submitBarcode(medName),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.orange.shade50,
                        foregroundColor: Colors.deepOrange,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      icon: const Icon(Icons.keyboard_return, size: 18),
                      label: const Text('مرتجعات', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      onPressed: () async {
                        await showDialog(context: context, builder: (_) => const POSReturnsDialog());
                        ref.read(posNotifierProvider.notifier).refreshStats();
                      },
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.deepOrange.shade50,
                        foregroundColor: Colors.deepOrange,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      icon: const Icon(Icons.add_alert_outlined, size: 18),
                      label: const Text('تسجيل علاج ناقص / طلب عميل', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const WantedMedicinesScreen()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0EA5E9).withValues(alpha: 0.12),
                        foregroundColor: const Color(0xFF0284C7),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      icon: const Icon(Icons.playlist_add, size: 18),
                      label: const Text('إضافة دواء يدويًا', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      onPressed: () => showManualAddToCartDialog(
                        context,
                        onAdd: (medicine, qty, unitName, multiplier, unitPrice) {
                          ref.read(posNotifierProvider.notifier).addMedicineWithQuantity(medicine, qty, unitName, multiplier, unitPrice);
                          _barcodeFocusNode.requestFocus();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (state.items.isNotEmpty)
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.amber.shade100,
                          foregroundColor: Colors.brown.shade800,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        icon: const Icon(Icons.pause_circle_outline, size: 18),
                        label: const Text('تعليق الفاتورة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        onPressed: _showSuspendDialog,
                      ),
                    if (state.items.isNotEmpty) const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.blue.shade50,
                        foregroundColor: Colors.blue.shade900,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      icon: const Icon(Icons.list_alt, size: 18),
                      label: const Text('الفواتير المعلقة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      onPressed: _showSuspendedSalesDialog,
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: Color(0xFFE2E8F0)),

            // شريط الإدخال السريع الفوري (Keyboard/Enter-First Auto-Focus + اختصارات F2/F9/Esc)
            Container(
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: TextField(
                          controller: _barcodeController,
                          focusNode: _barcodeFocusNode,
                          autofocus: true,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.qr_code_scanner, color: Colors.blue),
                            hintText: 'ابحث باسم الدواء أو امسح الباركود ثم Enter... (F2 بحث • F9 حفظ الفاتورة • Esc إلغاء)',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                          onChanged: _onRapidSearchChanged,
                          onSubmitted: _submitBarcode,
                        ),
                      ),
                      if (_rapidSelectedMed != null) ...[
                        const SizedBox(width: 8),
                        // اختيار الوحدة السريع (باكت / شريط / حبة)
                        Builder(builder: (_) {
                          final m = _rapidSelectedMed!;
                          final pr = UnitConverter.resolvePricing(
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
                          final unitChoices = <({String name, int mult, double price})>[];
                          if (m.medicineType == 1) {
                            unitChoices.add((name: 'باكت', mult: pr.qtyPerPack * pr.qtyPerStrip, price: pr.packSell ?? pr.unitSell));
                            unitChoices.add((name: 'شريط', mult: pr.qtyPerStrip, price: pr.stripSell ?? pr.unitSell));
                            unitChoices.add((name: 'حبة', mult: 1, price: pr.unitSell));
                          } else if (m.medicineType == 2) {
                            unitChoices.add((name: 'باكت', mult: pr.qtyPerPack, price: pr.packSell ?? pr.unitSell));
                            unitChoices.add((name: 'إبرة', mult: 1, price: pr.unitSell));
                          } else if (m.medicineType == 6) {
                            unitChoices.add((name: 'باكت', mult: pr.qtyPerPack, price: pr.packSell ?? pr.unitSell));
                            unitChoices.add((name: pr.effectiveUnitName, mult: 1, price: pr.unitSell));
                          } else if (m.medicineType == 7) {
                            unitChoices.add((name: 'زجاجة', mult: pr.qtyPerPack, price: pr.packSell ?? pr.unitSell));
                            unitChoices.add((name: 'مل', mult: 1, price: pr.unitSell));
                          } else {
                            // يشمل النوع 5 (حليب أطفال، بيسكي/ريري، رضاعات، مشهيات ومغذيات، مراهم/فازلين، شامبو، عطر مغلف)
                            unitChoices.add((name: pr.effectiveUnitName, mult: 1, price: pr.unitSell));
                          }
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: unitChoices.map((u) {
                              final sel = _rapidUnitName == u.name;
                              return Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: ChoiceChip(
                                  label: Text('${u.name} (${u.price.toStringAsFixed(0)})', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                                  selected: sel,
                                  selectedColor: const Color(0xFF0EA5E9),
                                  labelStyle: TextStyle(color: sel ? Colors.white : Colors.black87),
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) => _setRapidUnit(u.name, u.mult, u.price),
                                ),
                              );
                            }).toList(),
                          );
                        }),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 90,
                          child: TextField(
                            controller: _rapidQtyController,
                            focusNode: _rapidQtyFocusNode,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                            decoration: InputDecoration(
                              labelText: 'الكمية',
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                            ),
                            onSubmitted: (_) => _commitRapidEntry(),
                          ),
                        ),
                        const SizedBox(width: 6),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF059669),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          ),
                          icon: const Icon(Icons.check, size: 18),
                          label: const Text('تم (Enter)', style: TextStyle(fontWeight: FontWeight.bold)),
                          onPressed: _commitRapidEntry,
                        ),
                        if (_rapidSelectedStock <= 0) ...[
                          const SizedBox(width: 6),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.orange.shade100,
                              foregroundColor: Colors.deepOrange.shade900,
                            ),
                            icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                            label: const Text('عرض البدائل المتوفرة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                            onPressed: () => _openSmartAlternativesForMedicine(_rapidSelectedMed!),
                          ),
                        ],
                      ],
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        icon: const Icon(Icons.delete_outline_rounded),
                        style: IconButton.styleFrom(
                          foregroundColor: state.items.isNotEmpty ? Colors.red.shade700 : Colors.grey.shade600,
                          backgroundColor: state.items.isNotEmpty ? Colors.red.shade50 : null,
                        ),
                        tooltip: 'إفراغ السلة',
                        onPressed: state.items.isNotEmpty
                            ? () => ref.read(posNotifierProvider.notifier).clearCart()
                            : null,
                      ),
                    ],
                  ),
                  if (_rapidSuggestions.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      constraints: const BoxConstraints(maxHeight: 220),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.blue.shade200),
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _rapidSuggestions.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final entry = _rapidSuggestions[idx];
                          final m = entry.med;
                          final stockText = UnitConverter.formatQuantity(
                            totalPills: entry.stock,
                            qtyPerCarton: m.qtyPerCarton,
                            qtyPerPack: m.qtyPerPack,
                            qtyPerStrip: m.qtyPerStrip,
                            medicineType: m.medicineType,
                          );
                          return ListTile(
                            dense: true,
                            onTap: () => _selectForRapidEntry(m, knownStock: entry.stock),
                            leading: Icon(
                              entry.stock > 0 ? Icons.medication_rounded : Icons.warning_amber_rounded,
                              color: entry.stock > 0 ? Colors.teal : Colors.orange.shade800,
                              size: 20,
                            ),
                            title: Text(m.nameAr, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                            subtitle: Text(
                              '${m.nameScientific ?? m.nameEn ?? ''} • الرصيد: $stockText',
                              style: TextStyle(fontSize: 11, color: entry.stock > 0 ? Colors.blueGrey : Colors.red.shade700),
                            ),
                            trailing: entry.stock <= 0
                                ? TextButton.icon(
                                    icon: const Icon(Icons.swap_horiz, size: 16, color: Colors.deepOrange),
                                    label: const Text('عرض البدائل المتوفرة', style: TextStyle(fontSize: 11, color: Colors.deepOrange, fontWeight: FontWeight.bold)),
                                    onPressed: () => _openSmartAlternativesForMedicine(m),
                                  )
                                : Text(
                                    '${(m.packSellingPrice ?? m.sellingPrice).toStringAsFixed(0)} ر.ي',
                                    style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF059669)),
                                  ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),

            if (state.errorMessage != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Text(
                  state.errorMessage!,
                  style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
              ),

            if (state.items.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: ClinicalInteractionBanner(
                  cartMedicines: state.cartMedicines,
                ),
              ),

            // منطقة سلة المبيعات الشاملة الواسعة (Full-height Cart Table)
            Expanded(
              child: state.items.isEmpty
                  ? _buildEmptyCartState()
                  : Container(
                      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.05),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Scrollbar(
                          thumbVisibility: true,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SizedBox(
                              width: 1250,
                              child: Column(
                                children: [
                                  _buildCartTableHeader(),
                                  Expanded(
                                    child: ListView.builder(
                                      itemCount: state.items.length,
                                      itemBuilder: (context, index) {
                                        final item = state.items[index];
                                        return CartItemRow(
                                          item: item,
                                          index: index,
                                          isSelected: index == _selectedCartIndex,
                                          onSelect: () {
                                            setState(() => _selectedCartIndex = index);
                                          },
                                          onQuantityChanged: (q) => ref
                                              .read(posNotifierProvider.notifier)
                                              .updateQuantity(item.medicineId, item.selectedUnitMultiplier, q),
                                          onPriceChanged: (p) => ref
                                              .read(posNotifierProvider.notifier)
                                              .updateItemPrice(item.medicineId, item.selectedUnitMultiplier, p),
                                          onBatchChanged: (batchId, expiryDate) => ref
                                              .read(posNotifierProvider.notifier)
                                              .updateCartItemBatch(item.medicineId, item.selectedUnitMultiplier, batchId, expiryDate),
                                          onRemove: () {
                                            ref
                                                .read(posNotifierProvider.notifier)
                                                .removeItem(item.medicineId, item.selectedUnitMultiplier);
                                          },
                                          onUnitChangeRequested: () => _showUnitChangeDialog(context, ref, item),
                                          onFindAlternatives: () => _showAlternativesDialog(context, item),
                                          onDuplicateUnitBatch: () async {
                                            final medRepo = sl<MedicinesRepository>();
                                            final medicine = await medRepo.getById(item.medicineId);
                                            if (medicine != null && mounted) {
                                              await showManualAddToCartDialog(
                                                context,
                                                initialMedicine: medicine,
                                                onAdd: (med, qty, unitName, multiplier, unitPrice) {
                                                  ref.read(posNotifierProvider.notifier).addMedicineWithQuantity(med, qty, unitName, multiplier, unitPrice);
                                                  _barcodeFocusNode.requestFocus();
                                                },
                                              );
                                            }
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),

            // الشريط السفلي العريض لملخص الفاتورة وإتمام البيع
            _buildBottomInvoiceSummaryBar(context, state, walletsAsync),
                  ],
                ),

                // زر المساعد الصيدلاني (AI) العائم القابل للسحب والتحريك في أي مكان
                Positioned(
                  left: effectiveLeft,
                  top: effectiveTop,
                  child: MouseRegion(
                    cursor: _isDraggingAiBtn ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
                    child: GestureDetector(
                      onPanStart: (_) {
                        setState(() {
                          _isDraggingAiBtn = true;
                          _aiBtnLeft ??= effectiveLeft;
                          _aiBtnTop ??= effectiveTop;
                        });
                      },
                      onPanUpdate: (details) {
                        setState(() {
                          _aiBtnLeft = ((_aiBtnLeft ?? effectiveLeft) + details.delta.dx).clamp(8.0, maxLeft);
                          _aiBtnTop = ((_aiBtnTop ?? effectiveTop) + details.delta.dy).clamp(8.0, maxTop);
                        });
                      },
                      onPanEnd: (_) {
                        setState(() => _isDraggingAiBtn = false);
                        _saveAiButtonPosition();
                      },
                      onPanCancel: () {
                        setState(() => _isDraggingAiBtn = false);
                      },
                      child: Material(
                        color: const Color(0xFF6366F1),
                        elevation: _isDraggingAiBtn ? 12 : 6,
                        shadowColor: const Color(0xFF6366F1).withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(28),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(28),
                          onTap: () {
                            if (!_isDraggingAiBtn) {
                              FloatingAiDialog.show(context);
                            }
                          },
                          child: const Tooltip(
                            message: 'اضغط لفتح المساعد الصيدلاني (AI) — اسحب لتحريك الزر في أي مكان',
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.drag_indicator_rounded, color: Colors.white70, size: 18),
                                  SizedBox(width: 4),
                                  Icon(Icons.auto_awesome, color: Colors.white, size: 19),
                                  SizedBox(width: 8),
                                  Text(
                                    'المساعد الصيدلاني (AI)',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      ),
    );
  }

  Widget _buildEmptyCartState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.shopping_cart_outlined, size: 72, color: Colors.grey.shade400),
          const SizedBox(height: 12),
          const Text(
            'السلة فارغة - امسح الباركود أو ابحث عن دواء للبدء',
            style: TextStyle(fontSize: 15, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  Widget _buildCartTableHeader() {
    const headerBorder = Border(left: BorderSide(color: Color(0xFF334155), width: 1));
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1E293B),
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      padding: EdgeInsets.zero,
      child: Row(
        children: [
          Container(
            width: 45,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            decoration: const BoxDecoration(border: headerBorder),
            alignment: Alignment.center,
            child: const Text('#', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 12)),
          ),
          Container(
            width: 240,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            decoration: const BoxDecoration(border: headerBorder),
            alignment: Alignment.centerRight,
            child: const Text('اسم الدواء والتركيب', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 12)),
          ),
          Container(
            width: 120,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            decoration: const BoxDecoration(border: headerBorder),
            alignment: Alignment.center,
            child: const Text('الشركة المصنعة', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFBAE6FD), fontSize: 12)),
          ),
          Container(
            width: 110,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            decoration: const BoxDecoration(border: headerBorder),
            alignment: Alignment.center,
            child: const Text('المورد / الوكيل', style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFE2E8F0), fontSize: 12)),
          ),
          Container(
            width: 100,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            decoration: const BoxDecoration(border: headerBorder),
            alignment: Alignment.center,
            child: const Text('الوحدة', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 12)),
          ),
          Container(
            width: 110,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            decoration: const BoxDecoration(border: headerBorder),
            alignment: Alignment.center,
            child: const Text('سعر الوحدة ✏️', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 12)),
          ),
          Container(
            width: 135,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            decoration: const BoxDecoration(border: headerBorder),
            alignment: Alignment.center,
            child: const Text('الكمية (+/-)', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 12)),
          ),
          Container(
            width: 135,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            decoration: const BoxDecoration(border: headerBorder),
            alignment: Alignment.center,
            child: const Text('الانتهاء / الدفعة 📅', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 12)),
          ),
          Container(
            width: 115,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            decoration: const BoxDecoration(border: headerBorder),
            alignment: Alignment.center,
            child: const Text('الإجمالي', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 12)),
          ),
          Container(
            width: 110,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            decoration: const BoxDecoration(border: headerBorder),
            alignment: Alignment.center,
            child: const Text('تكرار بوحدة ➕', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF818CF8), fontSize: 12)),
          ),
          Container(
            width: 110,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            alignment: Alignment.center,
            child: const Text('الإجراءات والبدائل', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 12)),
          ),
        ],
      ),
    );
  }



  Widget _buildBottomInvoiceSummaryBar(BuildContext context, PosCartState state, AsyncValue<List<WalletEntity>> walletsAsync) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(top: BorderSide(color: Color(0xFFCBD5E1), width: 1.5)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 10, offset: const Offset(0, -3)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // شريط معلومات الوردية والتوقيت المباشر
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            decoration: const BoxDecoration(
              color: Color(0xFF0F172A),
              border: Border(bottom: BorderSide(color: Color(0xFF1E293B))),
            ),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: _activeShift != null ? const Color(0xFF10B981) : Colors.amber,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  _activeShift != null
                      ? 'الوردية النشطة #${_activeShift!.id} | الكاشير: ${_activeShift!.cashierName} | رصيد الافتتاح: ${_activeShift!.countedOpeningCash.toStringAsFixed(0)} ر.ي'
                      : 'لا توجد وردية نشطة حالياً - يرجى بدء اليومية للبيع المنظم',
                  style: TextStyle(
                    color: _activeShift != null ? const Color(0xFFE2E8F0) : Colors.amber.shade200,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => _checkAndPromptShift(forceDialog: true),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.settings_outlined, size: 13, color: Color(0xFF94A3B8)),
                        const SizedBox(width: 4),
                        Text(
                          _activeShift != null ? 'إدارة الوردية / تقرير اليومية' : 'فتح وردية الآن',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF38BDF8), fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.timer_outlined, size: 13, color: Color(0xFF38BDF8)),
                      const SizedBox(width: 4),
                      Text(
                        '${OfficialDateTimeService.formatDateArabicWithDay(_currentClock)} - ${OfficialDateTimeService.formatLiveTime(_currentClock)}',
                        style: const TextStyle(
                          color: Color(0xFFF8FAFC),
                          fontSize: 11,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
            // القسم 1: الربط الطبي (Doctor / Prescription)
            SizedBox(
              width: 220,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.medical_services_outlined, size: 14, color: Color(0xFF64748B)),
                      SizedBox(width: 4),
                      Text('الربط الطبي (اختياري):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11, color: Color(0xFF475569))),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Consumer(
                    builder: (context, ref, _) {
                      final doctors = ref.watch(doctorsProvider).value ?? [];
                      return InkWell(
                        onTap: () async {
                          final selected = await showSearchableEntityPicker<DoctorRow>(
                            context: context,
                            items: doctors,
                            title: 'اختر الطبيب',
                            searchHint: 'ابحث عن طبيب...',
                            itemLabelBuilder: (d) => '${d.name} - ${d.specialty ?? ""}',
                            searchFilter: (d, query) => d.name.toLowerCase().contains(query.toLowerCase()),
                          );
                          if (selected != null) {
                            ref.read(posNotifierProvider.notifier).copyWithState(
                              selectedDoctorId: selected.id,
                              selectedDoctorName: selected.name,
                            );
                          } else {
                            ref.read(posNotifierProvider.notifier).copyWithState(clearMedical: true);
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.person, size: 14, color: Colors.teal),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  state.selectedDoctorName ?? 'بدون طبيب',
                                  style: const TextStyle(fontSize: 11),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 4),
                  Consumer(
                    builder: (context, ref, _) {
                      final prescriptions = ref.watch(prescriptionsProvider).value ?? [];
                      return InkWell(
                        onTap: () async {
                          final selected = await showSearchableEntityPicker<PrescriptionRow>(
                            context: context,
                            items: prescriptions,
                            title: 'اختر الوصفة الطبية',
                            searchHint: 'ابحث عن وصفة...',
                            itemLabelBuilder: (p) => 'وصفة ${p.prescriptionNumber ?? p.id} - ${p.diagnosis ?? ""}',
                            searchFilter: (p, query) =>
                                (p.prescriptionNumber ?? '').toLowerCase().contains(query.toLowerCase()) ||
                                (p.diagnosis ?? '').toLowerCase().contains(query.toLowerCase()),
                          );
                          if (selected != null) {
                            ref.read(posNotifierProvider.notifier).copyWithState(
                              selectedPrescriptionId: selected.id,
                              selectedPrescriptionNumber: selected.prescriptionNumber,
                            );
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.receipt_long, size: 14, color: Colors.blue),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  state.selectedPrescriptionNumber != null
                                      ? 'وصفة ${state.selectedPrescriptionNumber}'
                                      : (state.selectedPrescriptionId != null ? 'وصفة ${state.selectedPrescriptionId}' : 'بدون وصفة'),
                                  style: const TextStyle(fontSize: 11),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),

            const VerticalDivider(width: 24, thickness: 1, color: Color(0xFFE2E8F0)),

            // القسم 2: طريقة الدفع والتفاصيل
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      const Text('طريقة الدفع: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF334155))),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.payments_outlined, size: 15),
                        label: const Text('نقدي', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        selected: state.paymentMethod == 'نقدي',
                        selectedColor: const Color(0xFFDCFCE7),
                        onSelected: (_) => ref.read(posNotifierProvider.notifier).setPaymentMethod('نقدي'),
                      ),
                      const SizedBox(width: 6),
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.account_balance_wallet_outlined, size: 15),
                        label: const Text('محفظة إلكترونية', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        selected: state.paymentMethod == 'محفظة',
                        selectedColor: const Color(0xFFE0E7FF),
                        onSelected: (_) {
                          ref.read(posNotifierProvider.notifier).setPaymentMethod('محفظة');
                          final wallets = ref.read(walletsNotifierProvider).value;
                          if (wallets != null && wallets.isNotEmpty) {
                            final w = wallets.firstWhere((element) => element.id == _selectedWalletId, orElse: () => wallets.first);
                            _selectedWalletId = w.id;
                            ref.read(posNotifierProvider.notifier).setWalletInfo(walletId: w.id, walletName: w.name);
                          }
                        },
                      ),
                      const SizedBox(width: 6),
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.person_outline, size: 15),
                        label: const Text('آجل (دين)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        selected: state.paymentMethod == 'آجل',
                        selectedColor: const Color(0xFFFEF3C7),
                        onSelected: (_) => ref.read(posNotifierProvider.notifier).setPaymentMethod('آجل'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (state.paymentMethod == 'محفظة')
                    walletsAsync.when(
                      data: (wallets) {
                        if (wallets.isEmpty) {
                          return Row(
                            children: [
                              const Text('لا توجد محافظ إلكترونية مضافة', style: TextStyle(fontSize: 11, color: Colors.orange)),
                              const SizedBox(width: 8),
                              TextButton.icon(
                                onPressed: () => WalletsManagementWidget.show(context),
                                icon: const Icon(Icons.add_circle_outline, size: 15),
                                label: const Text('إضافة محفظة الآن', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                              ),
                            ],
                          );
                        }
                        if (state.walletId == null && wallets.isNotEmpty) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            _selectedWalletId = wallets.first.id;
                            ref.read(posNotifierProvider.notifier).setWalletInfo(
                              walletId: wallets.first.id,
                              walletName: wallets.first.name,
                            );
                          });
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: SizedBox(
                                    height: 38,
                                    child: DropdownButtonFormField<int>(
                                      decoration: InputDecoration(
                                        labelText: 'المحفظة / الحساب البنكي',
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                                      ),
                                      value: state.walletId ?? _selectedWalletId ?? (wallets.isNotEmpty ? wallets.first.id : null),
                                      items: wallets
                                          .map((w) => DropdownMenuItem(
                                                value: w.id,
                                                child: Text(w.name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                              ))
                                          .toList(),
                                      onChanged: (val) {
                                        if (val != null) {
                                          setState(() => _selectedWalletId = val);
                                          final selectedW = wallets.firstWhere((w) => w.id == val);
                                          ref.read(posNotifierProvider.notifier).setWalletInfo(
                                                walletId: selectedW.id,
                                                walletName: selectedW.name,
                                              );
                                        }
                                      },
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                IconButton(
                                  icon: const Icon(Icons.settings_outlined, size: 18, color: Color(0xFF64748B)),
                                  tooltip: 'إدارة وتعديل المحافظ',
                                  onPressed: () => WalletsManagementWidget.show(context),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: SizedBox(
                                    height: 36,
                                    child: TextField(
                                      controller: _referenceNumberController,
                                      style: const TextStyle(fontSize: 11),
                                      decoration: InputDecoration(
                                        labelText: 'رقم الإشعار / الحوالة',
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                                      ),
                                      onChanged: (val) => ref.read(posNotifierProvider.notifier).setWalletInfo(walletReference: val),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  flex: 2,
                                  child: SizedBox(
                                    height: 36,
                                    child: TextField(
                                      controller: _amountReceivedController,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                                      decoration: InputDecoration(
                                        labelText: 'المبلغ المقبوض',
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                        suffixText: 'ر.ي',
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                                      ),
                                      onChanged: (value) => ref
                                          .read(posNotifierProvider.notifier)
                                          .setAmountReceived(double.tryParse(value) ?? 0),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  label: const Text('كامل', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                                  onPressed: () {
                                    _amountReceivedController.text = state.total.toStringAsFixed(0);
                                    ref.read(posNotifierProvider.notifier).setAmountReceived(state.total);
                                  },
                                ),
                                const SizedBox(width: 4),
                                if (_amountReceivedController.text.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: state.changeOwed >= 0 ? Colors.green.shade50 : Colors.amber.shade50,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: state.changeOwed >= 0 ? Colors.green.shade200 : Colors.amber.shade200),
                                    ),
                                    child: Text(
                                      state.changeOwed >= 0 ? 'مسدد بالكامل' : 'ناقص: ${(-state.changeOwed).toStringAsFixed(0)}',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: state.changeOwed >= 0 ? Colors.green.shade800 : Colors.amber.shade900,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        );
                      },
                      loading: () => const LinearProgressIndicator(),
                      error: (_, __) => const Text('تعذر تحميل المحافظ', style: TextStyle(fontSize: 11, color: Colors.red)),
                    )
                  else if (state.isCreditSale)
                    Consumer(
                      builder: (context, ref, _) {
                        final customers = ref.watch(customersNotifierProvider).items;
                        return Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: 38,
                                child: DropdownButtonFormField<int>(
                                  value: state.selectedCustomerId,
                                  hint: const Text('اختر العميل المدين', style: TextStyle(fontSize: 11)),
                                  decoration: InputDecoration(
                                    labelText: 'العميل المدين (تسجيل آجل)',
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                                  ),
                                  items: customers.map((c) => DropdownMenuItem(value: c.id, child: Text(c.name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)))).toList(),
                                  onChanged: (value) {
                                    if (value == null) return;
                                    final name = customers.firstWhere((c) => c.id == value).name;
                                    ref.read(posNotifierProvider.notifier).setCustomer(value, name);
                                  },
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              icon: const Icon(Icons.person_add, size: 20, color: Colors.blue),
                              tooltip: 'إضافة عميل جديد فورياً',
                              onPressed: _showAddNewCustomerDialog,
                            ),
                          ],
                        );
                      },
                    )
                  else
                    Row(
                      children: [
                        SizedBox(
                          width: 140,
                          height: 38,
                          child: TextField(
                            controller: _amountReceivedController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                            decoration: InputDecoration(
                              labelText: 'المستلم من العميل',
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              suffixText: 'ر.ي',
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                            ),
                            onChanged: (value) => ref
                                .read(posNotifierProvider.notifier)
                                .setAmountReceived(double.tryParse(value) ?? 0),
                          ),
                        ),
                        const SizedBox(width: 6),
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: const Text('المبلغ كامل', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                          onPressed: () {
                            _amountReceivedController.text = state.total.toStringAsFixed(0);
                            ref.read(posNotifierProvider.notifier).setAmountReceived(state.total);
                          },
                        ),
                        const SizedBox(width: 8),
                        if (_amountReceivedController.text.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                            decoration: BoxDecoration(
                              color: state.changeOwed >= 0 ? Colors.green.shade50 : Colors.red.shade50,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: state.changeOwed >= 0 ? Colors.green.shade200 : Colors.red.shade200),
                            ),
                            child: Text(
                              state.changeOwed >= 0
                                  ? 'الباقي للعميل: ${state.changeOwed.toStringAsFixed(0)} ر.ي'
                                  : 'المتبقي: ${(-state.changeOwed).toStringAsFixed(0)} ر.ي',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: state.changeOwed >= 0 ? Colors.green.shade800 : Colors.red.shade800,
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),

            const VerticalDivider(width: 24, thickness: 1, color: Color(0xFFE2E8F0)),

            // القسم 3: الإجمالي والخصم والضريبة
            Expanded(
              flex: 4,
              child: Row(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          const Text('الإجمالي الفرعي: ', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                          Text(
                            '${state.subtotal.toStringAsFixed(0)} ر.ي',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Text('الخصم: ', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                          SizedBox(
                            width: 72,
                            height: 30,
                            child: TextField(
                              controller: _discountController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                              decoration: InputDecoration(
                                errorText: _discountError,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                suffixText: state.discountIsPercent ? '%' : 'ر.ي',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                              ),
                              onChanged: (val) {
                                final v = double.tryParse(val.trim()) ?? 0.0;
                                ref.read(posNotifierProvider.notifier).setDiscount(v);
                                if (_discountError != null) setState(() => _discountError = null);
                              },
                            ),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: () => ref.read(posNotifierProvider.notifier).setDiscountMode(!state.discountIsPercent),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                              decoration: BoxDecoration(
                                color: state.discountIsPercent ? const Color(0xFF0EA5E9) : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                state.discountIsPercent ? '%' : 'ر.ي',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: state.discountIsPercent ? Colors.white : const Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (state.effectiveDiscount > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            'قيمة الخصم: -${state.effectiveDiscount.toStringAsFixed(0)} ر.ي (${state.effectiveDiscountPercent.toStringAsFixed(1)}%)',
                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.deepOrange),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF86EFAC)),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('الصافي المطلوب (F9):', style: TextStyle(fontSize: 11, color: Color(0xFF166534), fontWeight: FontWeight.w600)),
                          Text(
                            '${state.total.toStringAsFixed(0)} ر.ي',
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFF15803D)),
                          ),
                          if (state.items.isNotEmpty)
                            Text(
                              'صافي الربح: ${state.estimatedNetProfitAfterDiscount.toStringAsFixed(0)} ر.ي',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: state.estimatedNetProfitAfterDiscount >= 0 ? Colors.teal.shade700 : Colors.red.shade700,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const VerticalDivider(width: 24, thickness: 1, color: Color(0xFFE2E8F0)),

            // القسم 4: زر الحفظ والإتمام
            SizedBox(
              width: 200,
              child: FilledButton.icon(
                icon: state.isProcessing
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : const Icon(Icons.check_circle_outline, size: 20),
                label: const Text(
                  'إتمام عملية البيع\nوحفظ الفاتورة',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, height: 1.2),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                onPressed: state.isProcessing ? null : _checkout,
              ),
            ),
          ],
        ),
      ),
    ),
  ],
),
);
}
}
