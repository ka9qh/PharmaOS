// الوحدات الإدارية والمخزنية المتقدمة (المستودعات والتحويلات + الأصول الثابتة + الشيكات + عروض الأسعار) - PharmaOS
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';

class ErpAdvancedModulesScreen extends StatefulWidget {
  const ErpAdvancedModulesScreen({super.key});

  @override
  State<ErpAdvancedModulesScreen> createState() => _ErpAdvancedModulesScreenState();
}

class _ErpAdvancedModulesScreenState extends State<ErpAdvancedModulesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<Map<String, dynamic>> _warehouses = [];
  List<Map<String, dynamic>> _transfers = [];
  List<Map<String, dynamic>> _assets = [];
  List<Map<String, dynamic>> _cheques = [];
  List<Map<String, dynamic>> _quotations = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    final db = sl<AppDatabase>();
    try {
      final whs = await db.customSelect('SELECT * FROM warehouses ORDER BY id ASC;').get();
      if (whs.isEmpty) {
        final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        await db.customStatement(
          'INSERT INTO warehouses (name, type, location, is_default, created_at) VALUES (?, \'Shop\', ?, 1, ?);',
          ['الصيدلية الرئيسية (المعرض)', 'الفرع الرئيسي', nowTs],
        );
        await db.customStatement(
          'INSERT INTO warehouses (name, type, location, is_default, created_at) VALUES (?, \'Warehouse\', ?, 0, ?);',
          ['المخزن الخلفي', 'المستودع الداخلي', nowTs],
        );
      }
      final whList = await db.customSelect('SELECT * FROM warehouses ORDER BY id ASC;').get();
      final trList = await db.customSelect('SELECT * FROM stock_transfers ORDER BY id DESC LIMIT 100;').get();
      final asList = await db.customSelect('SELECT * FROM fixed_assets WHERE is_active = 1 ORDER BY id DESC;').get();
      final chList = await db.customSelect('SELECT * FROM cheques ORDER BY due_date ASC, id DESC;').get();
      final qtList = await db.customSelect('SELECT * FROM quotations ORDER BY id DESC;').get();

      if (!mounted) return;
      setState(() {
        _warehouses = whList.map((r) => r.data).toList();
        _transfers = trList.map((r) => r.data).toList();
        _assets = asList.map((r) => r.data).toList();
        _cheques = chList.map((r) => r.data).toList();
        _quotations = qtList.map((r) => r.data).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addWarehouseDialog() async {
    final nameCtrl = TextEditingController();
    final locCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة مستودع جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم المستودع *', border: OutlineInputBorder())),
              const SizedBox(height: 10),
              TextField(controller: locCtrl, decoration: const InputDecoration(labelText: 'الموقع / الوصف', border: OutlineInputBorder())),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
          ],
        ),
      ),
    );
    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await sl<AppDatabase>().customStatement(
        'INSERT INTO warehouses (name, type, location, is_default, created_at) VALUES (?, \'Warehouse\', ?, 0, ?);',
        [nameCtrl.text.trim(), locCtrl.text.trim(), nowTs],
      );
      await _loadAll();
    }
    nameCtrl.dispose();
    locCtrl.dispose();
  }

  Future<void> _addFixedAssetDialog() async {
    final nameCtrl = TextEditingController();
    final catCtrl = TextEditingController(text: 'تجهيزات وأجهزة');
    final costCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة أصل ثابت (يُحسب ضمن المركز المالي)'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'اسم الأصل (مثال: ثلاجة أدوية / منظومة شمسية) *', border: OutlineInputBorder())),
              const SizedBox(height: 10),
              TextField(controller: catCtrl, decoration: const InputDecoration(labelText: 'التصنيف', border: OutlineInputBorder())),
              const SizedBox(height: 10),
              TextField(controller: costCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'القيمة الحالية (ر.ي) *', border: OutlineInputBorder())),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ الأصل')),
          ],
        ),
      ),
    );
    final cost = double.tryParse(costCtrl.text.trim()) ?? 0;
    if (ok == true && nameCtrl.text.trim().isNotEmpty && cost > 0) {
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await sl<AppDatabase>().customStatement(
        'INSERT INTO fixed_assets (name, category, purchase_cost, current_value, purchase_date, is_active, created_at) VALUES (?, ?, ?, ?, ?, 1, ?);',
        [nameCtrl.text.trim(), catCtrl.text.trim(), cost, cost, DateFormat('yyyy-MM-dd').format(DateTime.now()), nowTs],
      );
      await _loadAll();
    }
    nameCtrl.dispose();
    catCtrl.dispose();
    costCtrl.dispose();
  }

  Future<void> _addChequeDialog() async {
    final numCtrl = TextEditingController();
    final bankCtrl = TextEditingController();
    final partyCtrl = TextEditingController();
    final amtCtrl = TextEditingController();
    String dir = 'outgoing';
    DateTime due = DateTime.now().add(const Duration(days: 15));

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسجيل شيك جديد'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'outgoing', label: Text('شيك صادر (لمورد)')),
                      ButtonSegment(value: 'incoming', label: Text('شيك وارد (من عميل)')),
                    ],
                    selected: {dir},
                    onSelectionChanged: (s) => setD(() => dir = s.first),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: numCtrl, decoration: const InputDecoration(labelText: 'رقم الشيك *', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(controller: bankCtrl, decoration: const InputDecoration(labelText: 'اسم البنك', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(controller: partyCtrl, decoration: const InputDecoration(labelText: 'اسم المستفيد / الساحب *', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(controller: amtCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ (ر.ي) *', border: OutlineInputBorder())),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ الشيك')),
            ],
          ),
        ),
      ),
    );
    final amt = double.tryParse(amtCtrl.text.trim()) ?? 0;
    if (ok == true && numCtrl.text.trim().isNotEmpty && amt > 0) {
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await sl<AppDatabase>().customStatement(
        'INSERT INTO cheques (cheque_number, bank_name, party_type, party_name, direction, amount, currency_code, due_date, status, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?, \'YER_OLD\', ?, \'pending\', ?);',
        [
          numCtrl.text.trim(),
          bankCtrl.text.trim(),
          dir == 'outgoing' ? 'supplier' : 'customer',
          partyCtrl.text.trim(),
          dir,
          amt,
          DateFormat('yyyy-MM-dd').format(due),
          nowTs,
        ],
      );
      await _loadAll();
    }
    numCtrl.dispose();
    bankCtrl.dispose();
    partyCtrl.dispose();
    amtCtrl.dispose();
  }

  Future<void> _addQuotationDialog() async {
    final custCtrl = TextEditingController();
    final amtCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إنشاء عرض سعر جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: custCtrl, decoration: const InputDecoration(labelText: 'اسم العميل / الجهة *', border: OutlineInputBorder())),
              const SizedBox(height: 8),
              TextField(controller: amtCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'إجمالي عرض السعر (ر.ي) *', border: OutlineInputBorder())),
              const SizedBox(height: 8),
              TextField(controller: noteCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'تفاصيل الأصناف والشروط', border: OutlineInputBorder())),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ العرض')),
          ],
        ),
      ),
    );
    final amt = double.tryParse(amtCtrl.text.trim()) ?? 0;
    if (ok == true && custCtrl.text.trim().isNotEmpty && amt > 0) {
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final qNum = 'QT-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
      await sl<AppDatabase>().customStatement(
        'INSERT INTO quotations (quotation_number, customer_name, total_amount, currency_code, status, notes, created_at) '
        'VALUES (?, ?, ?, \'YER_OLD\', \'draft\', ?, ?);',
        [qNum, custCtrl.text.trim(), amt, noteCtrl.text.trim(), nowTs],
      );
      await _loadAll();
    }
    custCtrl.dispose();
    amtCtrl.dispose();
    noteCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final totalAssetsVal = _assets.fold<double>(0.0, (s, a) => s + ((a['current_value'] as num?)?.toDouble() ?? 0));

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('المستودعات، الأصول الثابتة، الشيكات، وعروض الأسعار'),
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              Tab(icon: const Icon(Icons.warehouse_outlined), text: 'المستودعات (${_warehouses.length})'),
              Tab(icon: const Icon(Icons.apartment_rounded), text: 'الأصول الثابتة (${_assets.length})'),
              Tab(icon: const Icon(Icons.payments_outlined), text: 'الشيكات (${_cheques.length})'),
              Tab(icon: const Icon(Icons.request_quote_outlined), text: 'عروض الأسعار (${_quotations.length})'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                controller: _tabController,
                children: [
                  // 1. المستودعات والتحويلات
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            FilledButton.icon(icon: const Icon(Icons.add), label: const Text('إضافة مستودع'), onPressed: _addWarehouseDialog),
                            const SizedBox(width: 10),
                            Text('التحويلات المخزنية المسجلة: ${_transfers.length}', style: const TextStyle(fontWeight: FontWeight.bold)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: ListView.separated(
                            itemCount: _warehouses.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, i) {
                              final w = _warehouses[i];
                              final isMain = w['is_default'] == 1 || w['is_default'] == true;
                              return Card(
                                child: ListTile(
                                  leading: Icon(Icons.warehouse_rounded, color: isMain ? Colors.teal : Colors.blueGrey),
                                  title: Text('${w['name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                  subtitle: Text('${w['location'] ?? ''}'),
                                  trailing: isMain ? const Chip(label: Text('رئيسي')) : null,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 2. الأصول الثابتة
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            FilledButton.icon(icon: const Icon(Icons.add), label: const Text('إضافة أصل ثابت'), onPressed: _addFixedAssetDialog),
                            const SizedBox(width: 14),
                            Text('إجمالي الأصول الثابتة: ${_fmt.format(totalAssetsVal)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal, fontSize: 15)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: _assets.isEmpty
                              ? const Center(child: Text('لا توجد أصول ثابتة مسجلة بعد.'))
                              : ListView.separated(
                                  itemCount: _assets.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                                  itemBuilder: (_, i) {
                                    final a = _assets[i];
                                    return Card(
                                      child: ListTile(
                                        leading: const Icon(Icons.apartment_rounded, color: Colors.indigo),
                                        title: Text('${a['name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                        subtitle: Text('${a['category']} • تاريخ الشراء: ${a['purchase_date'] ?? '-'}'),
                                        trailing: Text('${_fmt.format((a['current_value'] as num?)?.toDouble() ?? 0)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal)),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),

                  // 3. الشيكات
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FilledButton.icon(icon: const Icon(Icons.add), label: const Text('تسجيل شيك جديد'), onPressed: _addChequeDialog),
                        const SizedBox(height: 10),
                        Expanded(
                          child: _cheques.isEmpty
                              ? const Center(child: Text('لا توجد شيكات مسجلة بعد.'))
                              : ListView.separated(
                                  itemCount: _cheques.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                                  itemBuilder: (_, i) {
                                    final c = _cheques[i];
                                    final st = c['status']?.toString() ?? 'pending';
                                    return Card(
                                      child: ListTile(
                                        leading: Icon(Icons.payments_rounded, color: st == 'cleared' ? Colors.green : Colors.orange),
                                        title: Text('شيك #${c['cheque_number']} — ${c['party_name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                        subtitle: Text('البنك: ${c['bank_name']} • الاستحقاق: ${c['due_date']} • الحالة: $st'),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text('${_fmt.format((c['amount'] as num?)?.toDouble() ?? 0)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold)),
                                            if (st == 'pending')
                                              TextButton(
                                                onPressed: () async {
                                                  await sl<AppDatabase>().customStatement('UPDATE cheques SET status = \'cleared\' WHERE id = ?;', [c['id']]);
                                                  await _loadAll();
                                                },
                                                child: const Text('تم الصرف ✓'),
                                              ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),

                  // 4. عروض الأسعار
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FilledButton.icon(icon: const Icon(Icons.add), label: const Text('إنشاء عرض سعر'), onPressed: _addQuotationDialog),
                        const SizedBox(height: 10),
                        Expanded(
                          child: _quotations.isEmpty
                              ? const Center(child: Text('لا توجد عروض أسعار مسجلة بعد.'))
                              : ListView.separated(
                                  itemCount: _quotations.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                                  itemBuilder: (_, i) {
                                    final q = _quotations[i];
                                    final converted = q['status'] == 'converted';
                                    return Card(
                                      child: ListTile(
                                        leading: Icon(Icons.request_quote_rounded, color: converted ? Colors.green : Colors.blue),
                                        title: Text('${q['quotation_number']} — ${q['customer_name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                        subtitle: Text('${q['notes'] ?? ''} • الحالة: ${converted ? 'تم التحويل لفاتورة ✓' : 'مسودة'}'),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text('${_fmt.format((q['total_amount'] as num?)?.toDouble() ?? 0)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold)),
                                            if (!converted)
                                              TextButton(
                                                onPressed: () async {
                                                  await sl<AppDatabase>().customStatement('UPDATE quotations SET status = \'converted\' WHERE id = ?;', [q['id']]);
                                                  await _loadAll();
                                                },
                                                child: const Text('تحويل لفاتورة'),
                                              ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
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
