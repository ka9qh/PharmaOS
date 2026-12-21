// شاشة كشف ديون الصيدلية الشاملة (المحاسب الذكي الأقوى) - PharmaOS
// تدعم: ديون فواتير التوريد، والديون والالتزامات العامة الأخرى (إيجار، كهرباء، قروض، صيانة...)،
// والسداد الفوري المباشر مع توثيق السندات وتحديث الصندوق، والبحث الخارق والفلترة بالتاريخ.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:drift/drift.dart' as drift;

import '../providers/pharmacy_debts_provider.dart';
import '../../../purchases/presentation/screens/vendor_payments_screen.dart';
import '../../../wallets/presentation/providers/wallets_provider.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/database/app_database.dart';
import '../screens/supplier_ledger_screen.dart';
import '../screens/supplier_profile_screen.dart';
import '../../domain/entities/suppliers_entity.dart';
import '../../domain/repositories/suppliers_repository.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/partnered_entities_service.dart';
import '../../../../core/widgets/section_help_button.dart';
import '../../../opening_balances/presentation/widgets/inline_party_debt_review_panel.dart';
import '../../../opening_balances/presentation/widgets/party_quick_action_dialogs.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../../core/services/onyx_treasury_guard.dart';

class PharmacyDebtsScreen extends ConsumerStatefulWidget {
  const PharmacyDebtsScreen({super.key});

  @override
  ConsumerState<PharmacyDebtsScreen> createState() => _PharmacyDebtsScreenState();
}

class _PharmacyDebtsScreenState extends ConsumerState<PharmacyDebtsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _searchController = TextEditingController();
  String _searchQuery = '';
  List<ExternalDebtItem> _externalDebts = [];
  bool _isLoadingExternal = true;
  String _dateFilter = 'all'; // all, today, this_week, this_month, custom
  DateTimeRange? _customDateRange;

  void _onBusRefresh() {
    if (!mounted) return;
    _loadExternalDebts();
    ref.read(pharmacyDebtsNotifierProvider.notifier).loadDebts();
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    AppRefreshBus.version.addListener(_onBusRefresh);
    _loadExternalDebts();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadExternalDebts() async {
    setState(() => _isLoadingExternal = true);
    final list = await PartneredEntitiesService.getExternalDebts();
    if (mounted) {
      setState(() {
        _externalDebts = list;
        _isLoadingExternal = false;
      });
    }
  }

  void _showAddGeneralDebtDialog() {
    final creditorCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final paidCtrl = TextEditingController(text: '0');
    final notesCtrl = TextEditingController();
    DateTime debtDate = DateTime.now();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.add_card, color: Colors.red),
                SizedBox(width: 8),
                Text('تسجيل دين / التزام مالي جديد على الصيدلية'),
              ],
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: creditorCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'اسم الجهة الدائنة / الشخص الدائن *',
                        hintText: 'مثال: مالك العقار، شركة الكهرباء، بنك، مهندس صيانة...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: reasonCtrl,
                      decoration: const InputDecoration(
                        labelText: 'سبب وبيان الدين *',
                        hintText: 'مثال: إيجار شهر 8، فاتورة كهرباء مؤجلة، صيانة ديكور...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: amountCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'المبلغ الإجمالي (ر.ي) *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: paidCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'المدفوع مقدماً إن وجد',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: debtDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now().add(const Duration(days: 365)),
                        );
                        if (picked != null) {
                          setDialogState(() => debtDate = picked);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade400),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('تاريخ نشوء الدين / الاستحقاق:'),
                            Text(
                              DateFormat('yyyy-MM-dd').format(debtDate),
                              style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.blue),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'ملاحظات / شروط السداد',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('تسجيل الدين في الحسابات'),
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () async {
                  final creditor = creditorCtrl.text.trim();
                  final reason = reasonCtrl.text.trim();
                  final total = double.tryParse(amountCtrl.text.trim()) ?? 0;
                  final paid = double.tryParse(paidCtrl.text.trim()) ?? 0;

                  if (creditor.isEmpty || reason.isEmpty || total <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('يرجى استكمال الحقول الإلزامية والمبلغ'), backgroundColor: Colors.red),
                    );
                    return;
                  }

                  final newDebt = ExternalDebtItem(
                    id: 'DEBT-${DateTime.now().millisecondsSinceEpoch}',
                    creditorName: creditor,
                    reason: reason,
                    totalAmount: total,
                    paidAmount: paid,
                    date: debtDate,
                    notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                  );

                  await PartneredEntitiesService.addExternalDebt(newDebt);
                  await _loadExternalDebts();

                  if (mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('تم تسجيل دين "$reason" بمبلغ ${total.toStringAsFixed(0)} ر.ي بنجاح ✓'), backgroundColor: Colors.green),
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showPayExternalDebtDialog(ExternalDebtItem debt) async {
    if (debt.remainingDebt <= 0.01) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('الدين "${debt.reason}" مسدّد بالكامل بالفعل (المتبقي 0 ر.ي) ✓'),
          backgroundColor: Colors.teal,
        ),
      );
      return;
    }

    final amountCtrl = TextEditingController(text: debt.remainingDebt.toStringAsFixed(0));
    final notesCtrl = TextEditingController();
    String method = 'نقدي';
    final wallets = await OnyxTreasuryGuard.getWalletBalances();
    int? selectedWalletId = wallets.isNotEmpty ? wallets.first.id : null;
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.payment, color: Colors.green),
                const SizedBox(width: 8),
                Expanded(child: Text('سداد دين: ${debt.creditorName}')),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('البيان: ${debt.reason}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Text('المتبقي كدين: ${debt.remainingDebt.toStringAsFixed(0)} ر.ي', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 14),
                    TextField(
                      controller: amountCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'المبلغ المراد تسديده (ر.ي) *', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: method,
                      decoration: const InputDecoration(labelText: 'طريقة السداد / مصدر النقد (أونكس)', border: OutlineInputBorder()),
                      items: const [
                        DropdownMenuItem(value: 'نقدي', child: Text('نقدي (من درج الصندوق)')),
                        DropdownMenuItem(value: 'محفظة إلكترونية', child: Text('محفظة إلكترونية (بعد فحص الرصيد)')),
                        DropdownMenuItem(value: 'تمويل المدير', child: Text('تمويل مباشر من المدير / رأس المال')),
                      ],
                      onChanged: (val) {
                        if (val != null) setDialogState(() => method = val);
                      },
                    ),
                    if (method == 'محفظة إلكترونية') ...[
                      const SizedBox(height: 12),
                      if (wallets.isEmpty)
                        const Text('لا توجد محافظ إلكترونية مضافة في النظام', style: TextStyle(color: Colors.red, fontSize: 12))
                      else
                        DropdownButtonFormField<int>(
                          value: selectedWalletId,
                          decoration: const InputDecoration(labelText: 'اختر المحفظة (بالرصيد الفعلي)', border: OutlineInputBorder()),
                          items: wallets
                              .map((w) => DropdownMenuItem<int>(
                                    value: w.id,
                                    child: Text('${w.name} — المتاح: ${w.balance.toStringAsFixed(0)} ر.ي'),
                                  ))
                              .toList(),
                          onChanged: (v) => setDialogState(() => selectedWalletId = v),
                        ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(labelText: 'ملاحظات / رقم السند', border: OutlineInputBorder()),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.green),
                onPressed: () async {
                  var amt = double.tryParse(amountCtrl.text.trim()) ?? 0;
                  if (amt <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('يرجى إدخال مبلغ صحيح أكبر من صفر'), backgroundColor: Colors.red),
                    );
                    return;
                  }
                  if (amt > debt.remainingDebt + 0.01) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('مرفوض محاسبياً: المبلغ (${amt.toStringAsFixed(0)}) أكبر من المتبقي (${debt.remainingDebt.toStringAsFixed(0)} ر.ي).'),
                        backgroundColor: Colors.red,
                      ),
                    );
                    return;
                  }
                  final currentUserId = ref.read(authNotifierProvider).user?.id;
                  if (method == 'نقدي') {
                    final res = await OnyxTreasuryGuard.guardCashOutflow(
                      context,
                      requestedCash: amt,
                      operationTitle: 'سداد دين خارجي (${debt.creditorName})',
                      partyName: debt.creditorName,
                      canDeferRemainderAsDebt: true,
                      canConvertFullToCredit: false,
                      userId: currentUserId,
                    );
                    if (!res.approved || res.finalPaidAmount <= 0) return;
                    amt = res.finalPaidAmount;
                  } else if (method == 'محفظة إلكترونية') {
                    final walletOk = await OnyxTreasuryGuard.guardWalletOutflow(
                      context,
                      walletId: selectedWalletId,
                      requestedAmount: amt,
                      operationTitle: 'سداد دين خارجي (${debt.creditorName})',
                    );
                    if (!walletOk) return;
                  }
                  await PartneredEntitiesService.recordPaymentForExternalDebt(
                    debt.id,
                    amt,
                    method,
                    notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                  );
                  await _loadExternalDebts();
                  if (mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('تم توثيق سداد مبلغ ${amt.toStringAsFixed(0)} ر.ي بنجاح ✓'), backgroundColor: Colors.green),
                    );
                  }
                },
                child: const Text('تأكيد السداد'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showQuickSupplierPaymentDialog(BuildContext context, WidgetRef ref, dynamic debt) async {
    if ((debt.remainingDebt as num).toDouble() <= 0.01) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('حساب المورد ${debt.supplierName} مسدّد بالكامل (المتبقي 0 ر.ي) ✓'),
          backgroundColor: Colors.teal,
        ),
      );
      return;
    }

    final currentUserId = ref.read(authNotifierProvider).user?.id ?? 1;
    final receipt = await showSettlePartyDebtDialog(
      context,
      partyType: 'supplier',
      partyId: debt.supplierId,
      partyName: debt.supplierName,
      currentBalance: (debt.remainingDebt as num).toDouble(),
      userId: currentUserId,
    );

    if (receipt != null && mounted) {
      await ref.read(pharmacyDebtsNotifierProvider.notifier).loadDebts();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تم اعتماد ${receipt.voucherNumber} بمبلغ ${receipt.paidAmount.toStringAsFixed(0)} ر.ي — المتبقي الآن: ${receipt.newRemainingBalance.toStringAsFixed(0)} ر.ي ✓',
          ),
          backgroundColor: Colors.green,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final debtsState = ref.watch(pharmacyDebtsNotifierProvider);

    final q = _searchQuery.trim().toLowerCase();

    // فلترة ديون الموردين
    final filteredSupplierDebts = debtsState.items.where((d) {
      final matchQ = d.supplierName.toLowerCase().contains(q) ||
          d.remainingDebt.toString().contains(q) ||
          d.totalPurchases.toString().contains(q);
      return matchQ;
    }).toList();

    // فلترة الديون العامة
    final filteredExternalDebts = _externalDebts.where((d) {
      final matchQ = d.creditorName.toLowerCase().contains(q) ||
          d.reason.toLowerCase().contains(q) ||
          d.remainingDebt.toString().contains(q);
      return matchQ;
    }).toList();

    final supplierDebtsTotal = debtsState.totalDebts;
    final externalDebtsTotal = _externalDebts.fold<double>(0.0, (sum, d) => sum + d.remainingDebt);
    final grandTotalDebts = supplierDebtsTotal + externalDebtsTotal;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('كشف ديون الصيدلية (المحاسب الذكي الشامل)'),
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              Tab(icon: const Icon(Icons.local_shipping_outlined), text: 'ديون فواتير الموردين (${filteredSupplierDebts.length})'),
              Tab(icon: const Icon(Icons.assignment_outlined), text: 'الديون والالتزامات العامة (${filteredExternalDebts.length})'),
            ],
          ),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.pharmacyDebts),
            IconButton(
              icon: const Icon(Icons.history),
              tooltip: 'سجل سندات السداد',
              onPressed: () {
                Navigator.push(context, MaterialPageRoute(builder: (_) => const VendorPaymentsScreen()));
              },
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث الحسابات',
              onPressed: () {
                _loadExternalDebts();
                ref.read(pharmacyDebtsNotifierProvider.notifier).loadDebts();
              },
            ),
          ],
        ),
        body: Column(
          children: [
            // بطاقات الإحصائيات المالية العلوية
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('إجمالي كافة ديون والتزامات الصيدلية', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
                              const SizedBox(height: 4),
                              Text(
                                '${grandTotalDebts.toStringAsFixed(0)} ر.ي',
                                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.red),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.orange.shade50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.orange.shade200),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('ديون فواتير التوريد', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
                              const SizedBox(height: 4),
                              Text(
                                '${supplierDebtsTotal.toStringAsFixed(0)} ر.ي',
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.deepOrange),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.blue.shade50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.blue.shade200),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('الديون والالتزامات العامة', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
                              const SizedBox(height: 4),
                              Text(
                                '${externalDebtsTotal.toStringAsFixed(0)} ر.ي',
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.blue),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // شريط البحث وأزرار الإضافة والفلترة
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchController,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search, color: Colors.red),
                            hintText: 'ابحث باسم الدائن، سبب الدين، أو المبلغ...',
                            suffixIcon: _searchController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear),
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() => _searchQuery = '');
                                    },
                                  )
                                : null,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            isDense: true,
                          ),
                          onChanged: (val) => setState(() => _searchQuery = val),
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        icon: const Icon(Icons.add_card),
                        label: const Text('إضافة دين / التزام عام'),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.red.shade700,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: _showAddGeneralDebtDialog,
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // محتوى التبويبين
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  // تبويب ديون فواتير الموردين
                  debtsState.isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : filteredSupplierDebts.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.verified_outlined, size: 72, color: Colors.green.shade400),
                                  const SizedBox(height: 12),
                                  const Text(
                                    'لا توجد ديون فواتير توريد مستحقة على الصيدلية حالياً ✓\nكافة فواتير الموردين مسددة',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 16, color: Colors.blueGrey, fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(12),
                              itemCount: filteredSupplierDebts.length,
                              itemBuilder: (context, index) {
                                final debt = filteredSupplierDebts[index];
                                final hasDebt = debt.remainingDebt > 0;

                                return Card(
                                  margin: const EdgeInsets.symmetric(vertical: 6),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                  elevation: 1,
                                  child: Column(
                                    children: [
                                      ListTile(
                                    onTap: () async {
                                      await Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => SupplierProfileScreen(
                                            supplier: SupplierEntity(
                                              id: debt.supplierId,
                                              name: debt.supplierName,
                                              contactInfo: null,
                                              notes: null,
                                            ),
                                          ),
                                        ),
                                      );
                                      if (mounted) {
                                        ref.read(pharmacyDebtsNotifierProvider.notifier).loadDebts();
                                      }
                                    },
                                    contentPadding: const EdgeInsets.all(14),
                                    leading: CircleAvatar(
                                      backgroundColor: hasDebt ? Colors.red.shade50 : Colors.green.shade50,
                                      child: Icon(
                                        hasDebt ? Icons.account_balance_wallet : Icons.check_circle_outline,
                                        color: hasDebt ? Colors.red : Colors.green,
                                      ),
                                    ),
                                    title: Row(
                                      children: [
                                        Text(
                                          debt.supplierName,
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.grey.shade100,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            'إجمالي التوريدات والديون: ${debt.totalPurchases.toStringAsFixed(0)} ر.ي',
                                            style: const TextStyle(fontSize: 11, color: Colors.blueGrey),
                                          ),
                                        ),
                                      ],
                                    ),
                                    subtitle: Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Row(
                                        children: [
                                          Text(
                                            'المسدد والمرتجع: ${debt.totalPaid.toStringAsFixed(0)} ر.ي',
                                            style: const TextStyle(fontSize: 12, color: Colors.green, fontWeight: FontWeight.bold),
                                          ),
                                          const SizedBox(width: 14),
                                          Text(
                                            'الصافي المتبقي الحقيقي: ${debt.remainingDebt.toStringAsFixed(0)} ر.ي',
                                            style: const TextStyle(fontSize: 13, color: Colors.red, fontWeight: FontWeight.bold),
                                          ),
                                        ],
                                      ),
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        FilledButton.icon(
                                          icon: const Icon(Icons.account_balance_wallet_rounded, size: 16),
                                          label: const Text('الحساب الموحّد'),
                                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF6D28D9)),
                                          onPressed: () async {
                                            await Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (_) => SupplierProfileScreen(
                                                  supplier: SupplierEntity(
                                                    id: debt.supplierId,
                                                    name: debt.supplierName,
                                                    contactInfo: null,
                                                    notes: null,
                                                  ),
                                                ),
                                              ),
                                            );
                                            if (mounted) {
                                              ref.read(pharmacyDebtsNotifierProvider.notifier).loadDebts();
                                            }
                                          },
                                        ),
                                        const SizedBox(width: 8),
                                        FilledButton.icon(
                                          icon: const Icon(Icons.payment, size: 16),
                                          label: const Text('سداد دفعة'),
                                          style: FilledButton.styleFrom(backgroundColor: Colors.green),
                                          onPressed: () => _showQuickSupplierPaymentDialog(context, ref, debt),
                                        ),
                                        const SizedBox(width: 8),
                                        OutlinedButton.icon(
                                          icon: const Icon(Icons.receipt_long, size: 16),
                                          label: const Text('كشف الحساب'),
                                          onPressed: () {
                                            Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (_) => SupplierLedgerScreen(
                                                  supplier: SupplierEntity(
                                                    id: debt.supplierId,
                                                    name: debt.supplierName,
                                                    contactInfo: null,
                                                    notes: null,
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                                        child: InlinePartyDebtReviewPanel(
                                          partyType: 'supplier',
                                          partyId: debt.supplierId,
                                          partyName: debt.supplierName,
                                          onSettled: () => ref.read(pharmacyDebtsNotifierProvider.notifier).loadDebts(),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),

                  // تبويب الديون والالتزامات العامة
                  _isLoadingExternal
                      ? const Center(child: CircularProgressIndicator())
                      : filteredExternalDebts.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.thumb_up_alt_outlined, size: 72, color: Colors.blue.shade300),
                                  const SizedBox(height: 12),
                                  const Text(
                                    'لا توجد ديون والتزامات عامة مسجلة حالياً ✓',
                                    style: TextStyle(fontSize: 16, color: Colors.blueGrey, fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(height: 6),
                                  const Text('اضغط على "إضافة دين / التزام عام" لتسجيل إيجارات أو فواتير مؤجلة أو التزامات أخرى.'),
                                ],
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(12),
                              itemCount: filteredExternalDebts.length,
                              itemBuilder: (context, index) {
                                final debt = filteredExternalDebts[index];
                                final hasDebt = debt.remainingDebt > 0;

                                return Card(
                                  margin: const EdgeInsets.symmetric(vertical: 6),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                  elevation: 1,
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.all(14),
                                    leading: CircleAvatar(
                                      backgroundColor: hasDebt ? Colors.red.shade50 : Colors.green.shade50,
                                      child: Icon(
                                        hasDebt ? Icons.assignment_late_outlined : Icons.check_circle_outline,
                                        color: hasDebt ? Colors.red : Colors.green,
                                      ),
                                    ),
                                    title: Row(
                                      children: [
                                        Text(
                                          debt.creditorName,
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.blue.shade50,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            debt.reason,
                                            style: TextStyle(fontSize: 12, color: Colors.blue.shade900, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ],
                                    ),
                                    subtitle: Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Row(
                                        children: [
                                          Text('المبلغ الإجمالي: ${debt.totalAmount.toStringAsFixed(0)} ر.ي'),
                                          const SizedBox(width: 14),
                                          Text(
                                            'المتبقي: ${debt.remainingDebt.toStringAsFixed(0)} ر.ي',
                                            style: const TextStyle(fontSize: 13, color: Colors.red, fontWeight: FontWeight.bold),
                                          ),
                                          const SizedBox(width: 14),
                                          Text(
                                            'التاريخ: ${DateFormat("yyyy-MM-dd").format(debt.date)}',
                                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                                          ),
                                        ],
                                      ),
                                    ),
                                    trailing: hasDebt
                                        ? FilledButton.icon(
                                            icon: const Icon(Icons.payment, size: 16),
                                            label: const Text('سداد دفعة'),
                                            style: FilledButton.styleFrom(backgroundColor: Colors.green),
                                            onPressed: () => _showPayExternalDebtDialog(debt),
                                          )
                                        : const Chip(
                                            label: Text('مسدد بالكامل ✓', style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
                                            backgroundColor: Color(0xFFE8F5E9),
                                          ),
                                  ),
                                );
                              },
                            ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
