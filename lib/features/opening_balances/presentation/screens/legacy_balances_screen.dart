// شاشة الديون القديمة والفواتير السابقة بدون أصناف (عملاء + موردون بعملات متعددة) - PharmaOS
// قواعد محاسبية صارمة: لا تؤثر على كميات المخزون ولا على رصيد الصندوق النقدي (Cash).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../customers/presentation/providers/customers_provider.dart';
import '../../../suppliers/presentation/providers/suppliers_provider.dart';
import '../../data/opening_balances_repository.dart';
import 'capital_reconciliation_screen.dart';

class LegacyBalancesScreen extends ConsumerStatefulWidget {
  const LegacyBalancesScreen({super.key});

  @override
  ConsumerState<LegacyBalancesScreen> createState() => _LegacyBalancesScreenState();
}

class _LegacyBalancesScreenState extends ConsumerState<LegacyBalancesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<LegacyBalanceEntity> _customerItems = [];
  List<LegacyBalanceEntity> _supplierItems = [];
  List<ExchangeRateEntity> _currencies = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final repo = sl<OpeningBalancesRepository>();
      final cust = await repo.getLegacyBalances(partyType: 'customer');
      final sup = await repo.getLegacyBalances(partyType: 'supplier');
      final rates = await repo.getExchangeRates();
      if (!mounted) return;
      setState(() {
        _customerItems = cust;
        _supplierItems = sup;
        _currencies = rates;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openAddDialog(String partyType) async {
    final isCustomer = partyType == 'customer';
    final customers = ref.read(customersNotifierProvider).items;
    final suppliers = ref.read(suppliersNotifierProvider).items;

    int? selectedPartyId;
    String selectedPartyName = '';
    String direction = isCustomer ? 'debit_receivable' : 'credit_payable';
    String currencyCode = _currencies.isNotEmpty ? _currencies.first.code : 'YER_OLD';
    double exchangeRate = _currencies.isNotEmpty ? _currencies.first.rateToBase : 1.0;

    final invCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final rateCtrl = TextEditingController(text: exchangeRate.toStringAsFixed(2));
    final notesCtrl = TextEditingController();
    DateTime docDate = DateTime.now();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(isCustomer ? 'إضافة دين/فاتورة سابقة لعميل (بدون أصناف)' : 'إضافة دين/فاتورة سابقة لمورد (بدون أصناف)'),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<int>(
                      value: selectedPartyId,
                      decoration: InputDecoration(
                        labelText: isCustomer ? 'اختر العميل *' : 'اختر المورد / الشركة *',
                        border: const OutlineInputBorder(),
                      ),
                      items: isCustomer
                          ? customers.map((c) => DropdownMenuItem(value: c.id, child: Text(c.name))).toList()
                          : suppliers.map((s) => DropdownMenuItem(value: s.id, child: Text(s.name))).toList(),
                      onChanged: (v) {
                        setD(() {
                          selectedPartyId = v;
                          selectedPartyName = isCustomer
                              ? (customers.where((c) => c.id == v).firstOrNull?.name ?? '')
                              : (suppliers.where((s) => s.id == v).firstOrNull?.name ?? '');
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: invCtrl,
                      decoration: InputDecoration(
                        labelText: isCustomer ? 'رقم الفاتورة السابقة' : 'رقم الفاتورة السابقة (اختياري - يمكن تركه فارغاً)',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SegmentedButton<String>(
                      segments: isCustomer
                          ? const [
                              ButtonSegment(value: 'debit_receivable', label: Text('عليه لنا (مدين)')),
                              ButtonSegment(value: 'credit_payable', label: Text('له عندنا (دائن)')),
                            ]
                          : const [
                              ButtonSegment(value: 'credit_payable', label: Text('له علينا (دائن/مورد)')),
                              ButtonSegment(value: 'debit_receivable', label: Text('لنا عنده (مدين)')),
                            ],
                      selected: {direction},
                      onSelectionChanged: (s) => setD(() => direction = s.first),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: amountCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'المبلغ *', border: OutlineInputBorder()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String>(
                            value: currencyCode,
                            decoration: const InputDecoration(labelText: 'العملة', border: OutlineInputBorder()),
                            items: _currencies
                                .map((c) => DropdownMenuItem(value: c.code, child: Text('${c.nameAr} (${c.symbol})')))
                                .toList(),
                            onChanged: (v) {
                              if (v == null) return;
                              final c = _currencies.where((e) => e.code == v).firstOrNull;
                              setD(() {
                                currencyCode = v;
                                exchangeRate = c?.rateToBase ?? 1.0;
                                rateCtrl.text = exchangeRate.toStringAsFixed(2);
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: rateCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'الصرف', border: OutlineInputBorder()),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: ctx,
                                initialDate: docDate,
                                firstDate: DateTime(2015),
                                lastDate: DateTime.now().add(const Duration(days: 30)),
                              );
                              if (picked != null) setD(() => docDate = picked);
                            },
                            child: InputDecorator(
                              decoration: const InputDecoration(labelText: 'تاريخ الفاتورة / الرصيد', border: OutlineInputBorder()),
                              child: Text(DateFormat('yyyy-MM-dd').format(docDate)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(labelText: 'البيان / ملاحظات', border: OutlineInputBorder()),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () {
                  final amt = double.tryParse(amountCtrl.text.trim()) ?? 0;
                  if (selectedPartyId == null || amt <= 0) return;
                  Navigator.pop(ctx, true);
                },
                child: const Text('حفظ الرصيد السابق'),
              ),
            ],
          ),
        ),
      ),
    );

    if (saved == true && selectedPartyId != null) {
      final amt = double.tryParse(amountCtrl.text.trim()) ?? 0;
      final rate = double.tryParse(rateCtrl.text.trim()) ?? exchangeRate;
      await sl<OpeningBalancesRepository>().addLegacyBalance(
        partyType: partyType,
        partyId: selectedPartyId!,
        partyName: selectedPartyName,
        invoiceNumber: invCtrl.text.trim().isEmpty ? null : invCtrl.text.trim(),
        direction: direction,
        amount: amt,
        currencyCode: currencyCode,
        exchangeRate: rate,
        docDate: DateFormat('yyyy-MM-dd').format(docDate),
        notes: notesCtrl.text.trim().isEmpty ? 'رصيد افتتاحي / فاتورة سابقة' : notesCtrl.text.trim(),
      );
      await _loadAll();
    }
    invCtrl.dispose();
    amountCtrl.dispose();
    rateCtrl.dispose();
    notesCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('الديون القديمة والفواتير السابقة (بدون أصناف)'),
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              Tab(icon: const Icon(Icons.people_outline), text: 'العملاء (${_customerItems.length})'),
              Tab(icon: const Icon(Icons.local_shipping_outlined), text: 'الموردون والشركات (${_supplierItems.length})'),
            ],
          ),
          actions: [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.account_balance_rounded, size: 18),
              label: const Text('مطابقة ضمار المحل'),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CapitalReconciliationScreen())),
            ),
            const SizedBox(width: 12),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          icon: const Icon(Icons.add),
          label: Text(_tabController.index == 0 ? 'إضافة رصيد عميل سابق' : 'إضافة رصيد مورد سابق'),
          onPressed: () => _openAddDialog(_tabController.index == 0 ? 'customer' : 'supplier'),
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: Colors.amber.shade50,
              child: const Row(
                children: [
                  Icon(Icons.shield_outlined, color: Colors.amber, size: 20),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'قاعدة محاسبية صارمة: القيود المسجلة هنا تظهر في كشف الحساب بوسم «رصيد افتتاحي / فاتورة سابقة» ولا تؤثر مطلقاً على كميات المخزون ولا على الصندوق النقدي.',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.brown),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildList(_customerItems, isCustomer: true),
                        _buildList(_supplierItems, isCustomer: false),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(List<LegacyBalanceEntity> list, {required bool isCustomer}) {
    if (list.isEmpty) {
      return Center(
        child: Text(
          isCustomer ? 'لا توجد ديون عملاء قديمة مسجلة بعد.' : 'لا توجد ديون موردين قديمة مسجلة بعد.',
          style: const TextStyle(color: Colors.grey),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(14),
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final item = list[i];
        final isDebit = item.direction == 'debit_receivable';
        return Card(
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: isDebit ? Colors.teal.shade50 : Colors.red.shade50,
              child: Icon(
                isDebit ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                color: isDebit ? Colors.teal : Colors.red,
              ),
            ),
            title: Row(
              children: [
                Text(item.partyName, style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: Colors.blue.shade50, borderRadius: BorderRadius.circular(8)),
                  child: const Text('رصيد افتتاحي / فاتورة سابقة', style: TextStyle(fontSize: 10.5, color: Colors.blue)),
                ),
              ],
            ),
            subtitle: Text(
              'رقم الفاتورة: ${item.invoiceNumber ?? 'بدون رقم'} • التاريخ: ${item.docDate} • ${item.notes ?? ''}',
              style: const TextStyle(fontSize: 12),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${_fmt.format(item.amount)} ${item.currencyCode}',
                      style: TextStyle(fontWeight: FontWeight.bold, color: isDebit ? Colors.teal.shade800 : Colors.red.shade700),
                    ),
                    Text(
                      'المعادل: ${_fmt.format(item.baseAmount)} ر.ي (${isDebit ? 'مدين' : 'دائن'})',
                      style: const TextStyle(fontSize: 11, color: Colors.blueGrey),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                  onPressed: () async {
                    await sl<OpeningBalancesRepository>().deleteLegacyBalance(item.id);
                    await _loadAll();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
