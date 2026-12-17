// الوحدات الإدارية والمخزنية المتقدمة (المستودعات والتحويلات المخزنية الحقيقية + الأصول الثابتة + الشيكات + عروض الأسعار) - PharmaOS
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/cloud_sync_service.dart';

class ErpAdvancedModulesScreen extends StatefulWidget {
  const ErpAdvancedModulesScreen({super.key});

  @override
  State<ErpAdvancedModulesScreen> createState() => _ErpAdvancedModulesScreenState();
}

class _ErpAdvancedModulesScreenState extends State<ErpAdvancedModulesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<Map<String, dynamic>> _warehouses = [];
  Map<int, int> _warehouseStockUnits = {};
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
      final defaultWhId = whList.isNotEmpty ? whList.first.read<int>('id') : 1;

      // حساب إجمالي الوحدات في كل مستودع (الدفعات غير المعينة تُحسب على المستودع الرئيسي افتراضياً)
      final stockRows = await db.customSelect(
        'SELECT COALESCE(warehouse_id, $defaultWhId) AS wh_id, COALESCE(SUM(quantity), 0) AS qty '
        'FROM batches WHERE quantity > 0 GROUP BY COALESCE(warehouse_id, $defaultWhId);',
      ).get();
      final stockMap = <int, int>{};
      for (final r in stockRows) {
        stockMap[r.read<int>('wh_id')] = (r.data['qty'] as num?)?.toInt() ?? 0;
      }

      final trList = await db.customSelect(
        'SELECT st.*, m.name_ar AS med_name, fw.name AS from_wh, tw.name AS to_wh, b.expiry_date AS batch_exp '
        'FROM stock_transfers st '
        'LEFT JOIN medicines m ON m.id = st.medicine_id '
        'LEFT JOIN warehouses fw ON fw.id = st.from_warehouse_id '
        'LEFT JOIN warehouses tw ON tw.id = st.to_warehouse_id '
        'LEFT JOIN batches b ON b.id = st.batch_id '
        'ORDER BY st.id DESC LIMIT 100;',
      ).get();
      final asList = await db.customSelect('SELECT * FROM fixed_assets WHERE is_active = 1 ORDER BY id DESC;').get();
      final chList = await db.customSelect('SELECT * FROM cheques ORDER BY due_date ASC, id DESC;').get();
      final qtList = await db.customSelect('SELECT * FROM quotations ORDER BY id DESC;').get();

      if (!mounted) return;
      setState(() {
        _warehouses = whList.map((r) => r.data).toList();
        _warehouseStockUnits = stockMap;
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

  /// تحويل مخزني حقيقي بين المستودعات مع نقل الدفعة وتاريخ صلاحيتها وتحديث الأرصدة
  Future<void> _openStockTransferDialog() async {
    if (_warehouses.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف مستودعين على الأقل لتنفيذ التحويل المخزني'), backgroundColor: Colors.orange),
      );
      return;
    }

    final db = sl<AppDatabase>();
    final defaultWhId = _warehouses.first['id'] as int;
    int fromWhId = _warehouses.first['id'] as int;
    int toWhId = _warehouses[1]['id'] as int;

    // تحميل الدفعات المتوفرة ذات الكمية > 0
    final batches = await db.customSelect(
      'SELECT b.id, b.medicine_id, b.batch_number, b.expiry_date, b.quantity, b.purchase_price, '
      'COALESCE(b.warehouse_id, $defaultWhId) AS wh_id, m.name_ar '
      'FROM batches b JOIN medicines m ON m.id = b.medicine_id WHERE b.quantity > 0 ORDER BY m.name_ar ASC, b.expiry_date ASC LIMIT 300;',
    ).get();

    if (!mounted) return;
    if (batches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا توجد دفعات متوفرة في المخزون لتحويلها حالياً.'), backgroundColor: Colors.orange),
      );
      return;
    }

    int? selectedBatchId = batches.first.read<int>('id');
    final qtyCtrl = TextEditingController(text: '1');
    final noteCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final whBatches = batches.where((b) => b.read<int>('wh_id') == fromWhId).toList();
          final selectableBatches = whBatches.isNotEmpty ? whBatches : batches;
          if (!selectableBatches.any((b) => b.read<int>('id') == selectedBatchId)) {
            selectedBatchId = selectableBatches.first.read<int>('id');
          }
          final chosenBatch = selectableBatches.firstWhere((b) => b.read<int>('id') == selectedBatchId);
          final maxQty = chosenBatch.read<int>('quantity');

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('سند تحويل مخزني جديد (مع تاريخ الصلاحية)'),
              content: SizedBox(
                width: 500,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            value: fromWhId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'من مستودع',
                              border: OutlineInputBorder(),
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                            items: _warehouses
                                .map((w) => DropdownMenuItem(
                                      value: w['id'] as int,
                                      child: Text('${w['name']}', overflow: TextOverflow.ellipsis, maxLines: 1),
                                    ))
                                .toList(),
                            onChanged: (v) => setD(() => fromWhId = v ?? fromWhId),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: Icon(Icons.arrow_back_rounded, color: Colors.teal),
                        ),
                        Expanded(
                          child: DropdownButtonFormField<int>(
                            value: toWhId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'إلى مستودع',
                              border: OutlineInputBorder(),
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                            items: _warehouses
                                .map((w) => DropdownMenuItem(
                                      value: w['id'] as int,
                                      child: Text('${w['name']}', overflow: TextOverflow.ellipsis, maxLines: 1),
                                    ))
                                .toList(),
                            onChanged: (v) => setD(() => toWhId = v ?? toWhId),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      value: selectedBatchId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'اختر الدواء والدفعة (تاريخ الصلاحية)', border: OutlineInputBorder()),
                      items: selectableBatches.map((b) {
                        final expTs = b.readNullable<int>('expiry_date');
                        final expStr = expTs != null
                            ? DateFormat('yyyy-MM-dd').format(DateTime.fromMillisecondsSinceEpoch(expTs * 1000))
                            : 'بدون تاريخ';
                        return DropdownMenuItem(
                          value: b.read<int>('id'),
                          child: Text(
                            '${b.read<String>('name_ar')} | متاح: ${b.read<int>('quantity')} | صلاحية: $expStr',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        );
                      }).toList(),
                      onChanged: (v) => setD(() => selectedBatchId = v),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'الكمية المراد تحويلها (المتاح بالدفعة: $maxQty) *',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(labelText: 'ملاحظات سند التحويل', border: OutlineInputBorder()),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.teal),
                  icon: const Icon(Icons.swap_horiz_rounded),
                  label: const Text('تنفيذ التحويل المخزني'),
                  onPressed: () => Navigator.pop(ctx, true),
                ),
              ],
            ),
          );
        },
      ),
    );

    if (ok == true && selectedBatchId != null) {
      if (fromWhId == toWhId) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('يجب اختيار مستودعين مختلفين للتحويل.'), backgroundColor: Colors.red),
          );
        }
      } else {
        final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
        final srcBatch = batches.firstWhere((b) => b.read<int>('id') == selectedBatchId);
        final avail = srcBatch.read<int>('quantity');
        if (qty <= 0 || qty > avail) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('الكمية يجب أن تكون بين 1 و $avail'), backgroundColor: Colors.red),
            );
          }
        } else {
          final medId = srcBatch.read<int>('medicine_id');
          final expTs = srcBatch.readNullable<int>('expiry_date');
          final batchNo = srcBatch.readNullable<String>('batch_number');
          final purchasePrice = (srcBatch.data['purchase_price'] as num?)?.toDouble() ?? 0.0;
          final refNo = 'TRF-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
          final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;

          await db.transaction(() async {
            if (qty == avail) {
              // نقل الدفعة بالكامل للمستودع الوجهة
              await db.customStatement(
                'UPDATE batches SET warehouse_id = ? WHERE id = ?;',
                [toWhId, selectedBatchId],
              );
            } else {
              // خصم من الدفعة المصدر وإنشاء دفعة جديدة بنفس تاريخ الصلاحية في المستودع الوجهة
              await db.customStatement(
                'UPDATE batches SET quantity = quantity - ?, warehouse_id = ? WHERE id = ?;',
                [qty, fromWhId, selectedBatchId],
              );
              await db.customStatement(
                'INSERT INTO batches (medicine_id, batch_number, expiry_date, quantity, purchase_price, warehouse_id, received_at) '
                'VALUES (?, ?, ?, ?, ?, ?, ?);',
                [medId, batchNo, expTs, qty, purchasePrice, toWhId, nowTs],
              );
            }

            await db.customStatement(
              'INSERT INTO stock_transfers (reference_number, from_warehouse_id, to_warehouse_id, medicine_id, batch_id, quantity, transferred_by, notes, created_at) '
              'VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?);',
              [refNo, fromWhId, toWhId, medId, selectedBatchId, qty, noteCtrl.text.trim(), nowTs],
            );
          });

          CloudSyncService.scheduleSync(reason: 'stock_transfer_$refNo');
          AppRefreshBus.notify('stock_transfer_$refNo');
          await _loadAll();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('تم تنفيذ التحويل المخزني #$refNo وتحديث أرصدة المستودعين بنجاح ✓'), backgroundColor: const Color(0xFF059669)),
            );
          }
        }
      }
    }

    qtyCtrl.dispose();
    noteCtrl.dispose();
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
          title: const Text('إضافة أصل ثابت (يُحسب تلقائياً ضمن المركز المالي)'),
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
      AppRefreshBus.notify('fixed_asset_added');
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
                  const SizedBox(height: 8),
                  InkWell(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: due,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035),
                      );
                      if (picked != null) setD(() => due = picked);
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'تاريخ الاستحقاق (اضغط للاختيار)',
                        border: OutlineInputBorder(),
                        suffixIcon: Icon(Icons.calendar_month_rounded, color: Colors.teal),
                      ),
                      child: Text(DateFormat('yyyy-MM-dd').format(due), style: const TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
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

  Widget _infoBanner(String text, IconData icon) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.teal.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.teal.shade200),
      ),
      child: Row(
        children: [
          Icon(icon, color: Colors.teal.shade800, size: 19),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.teal.shade900)),
          ),
        ],
      ),
    );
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
                  // 1. المستودعات والتحويلات المخزنية
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _infoBanner(
                          'إدارة المستودعات وتنفيذ سندات التحويل المخزني لنقل دفعات الأدوية (بتواريخ صلاحيتها) بين المخزن الخلفي ومعرض الصيدلية الرئيسية.',
                          Icons.warehouse_rounded,
                        ),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilledButton.icon(
                              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                              icon: const Icon(Icons.swap_horiz_rounded),
                              label: const Text('+ تحويل مخزني جديد'),
                              onPressed: _openStockTransferDialog,
                            ),
                            OutlinedButton.icon(icon: const Icon(Icons.add), label: const Text('إضافة مستودع'), onPressed: _addWarehouseDialog),
                            Text('التحويلات المسجلة: ${_transfers.length}', style: const TextStyle(fontWeight: FontWeight.bold)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 145,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _warehouses.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 10),
                            itemBuilder: (_, i) {
                              final w = _warehouses[i];
                              final whId = w['id'] as int;
                              final isMain = w['is_default'] == 1 || w['is_default'] == true;
                              final units = _warehouseStockUnits[whId] ?? 0;
                              return SizedBox(
                                width: 260,
                                child: Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Icon(Icons.warehouse_rounded, color: isMain ? Colors.teal : Colors.blueGrey),
                                            const SizedBox(width: 6),
                                            Expanded(child: Text('${w['name']}', style: const TextStyle(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                                            if (isMain) const Chip(label: Text('رئيسي', style: TextStyle(fontSize: 10)), visualDensity: VisualDensity.compact),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text('${w['location'] ?? ''}', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                                        const Spacer(),
                                        Text('الرصيد المتاح: ${_fmt.format(units)} وحدة', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal)),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text('سجل سندات التحويل المخزني:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        const SizedBox(height: 6),
                        Expanded(
                          child: _transfers.isEmpty
                              ? const Center(child: Text('لا توجد تحويلات مخزنية بعد — اضغط «+ تحويل مخزني جديد» للبدء.'))
                              : ListView.separated(
                                  itemCount: _transfers.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                                  itemBuilder: (_, i) {
                                    final t = _transfers[i];
                                    final expTs = (t['batch_exp'] as num?)?.toInt();
                                    final expStr = expTs != null
                                        ? DateFormat('yyyy-MM-dd').format(DateTime.fromMillisecondsSinceEpoch(expTs * 1000))
                                        : '-';
                                    return Card(
                                      child: ListTile(
                                        leading: const Icon(Icons.swap_horiz_rounded, color: Colors.teal),
                                        title: Text('${t['reference_number']} — ${t['med_name'] ?? 'صنف'} (${t['quantity']} وحدة)', style: const TextStyle(fontWeight: FontWeight.bold)),
                                        subtitle: Text('من: ${t['from_wh']} ← إلى: ${t['to_wh']} • الصلاحية: $expStr • ${t['notes'] ?? ''}'),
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
                        _infoBanner(
                          'توثيق الأصول الثابتة للصيدلية (الثلاجات، الديكور، المنظومة الشمسية، الأجهزة) — تُجمع تلقائياً كبند رسمي داخل تقرير المركز المالي.',
                          Icons.apartment_rounded,
                        ),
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
                        _infoBanner(
                          'متابعة الشيكات الصادرة للموردين والشيكات الواردة من العملاء مع تواريخ الاستحقاق وتأكيد الصرف.',
                          Icons.payments_outlined,
                        ),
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
                                        subtitle: Text('البنك: ${c['bank_name']} • الاستحقاق: ${c['due_date']} • الحالة: ${st == 'cleared' ? 'مصروف ✓' : 'قيد الانتظار'}'),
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
                        _infoBanner(
                          'إعداد عروض أسعار للشركات والعيادات والمنظمات وحفظ تفاصيلها مع إمكانية اعتمادها وتحويلها لفاتورة بضغطة زر.',
                          Icons.request_quote_outlined,
                        ),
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
