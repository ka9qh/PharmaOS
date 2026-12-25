// الوحدات الإدارية والمخزنية المتقدمة (المستودعات والتحويلات المخزنية الحقيقية + الأصول الثابتة + الشيكات + عروض الأسعار) - PharmaOS
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../../core/widgets/section_help_button.dart';
import '../../data/erp_cheques_quotations_service.dart';
class _WarehouseSummaryStats {
  final int distinctMedicines;
  final int batchesCount;
  final int totalPacks;
  final int totalStrips;
  final int totalPills;
  final double costValue;
  final double retailValue;

  const _WarehouseSummaryStats({
    this.distinctMedicines = 0,
    this.batchesCount = 0,
    this.totalPacks = 0,
    this.totalStrips = 0,
    this.totalPills = 0,
    this.costValue = 0.0,
    this.retailValue = 0.0,
  });

  String get multiUnitLabel {
    final parts = <String>[];
    if (totalPacks > 0) parts.add('$totalPacks باكت');
    if (totalStrips > 0) parts.add('$totalStrips شريط');
    if (totalPills > 0) parts.add('$totalPills حبة/قطعة');
    return parts.isEmpty ? 'فارغ (0)' : parts.join(' • ');
  }
}

class ErpAdvancedModulesScreen extends StatefulWidget {
  final int initialTabIndex;
  const ErpAdvancedModulesScreen({super.key, this.initialTabIndex = 0});

  @override
  State<ErpAdvancedModulesScreen> createState() => _ErpAdvancedModulesScreenState();
}

class _ErpAdvancedModulesScreenState extends State<ErpAdvancedModulesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<Map<String, dynamic>> _warehouses = [];
  Map<int, _WarehouseSummaryStats> _warehouseStats = {};
  List<Map<String, dynamic>> _warehouseBatches = [];
  int? _selectedWarehouseId; // null = جميع المستودعات
  bool _showWarehouseTransfersLog = false;
  final _whSearchCtrl = TextEditingController();
  List<Map<String, dynamic>> _transfers = [];
  List<Map<String, dynamic>> _assets = [];
  List<Map<String, dynamic>> _cheques = [];
  List<Map<String, dynamic>> _quotations = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 3),
    );
    AppRefreshBus.version.addListener(_onBusRefresh);
    _loadAll();
  }

  void _onBusRefresh() {
    if (mounted) _loadAll();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    _whSearchCtrl.dispose();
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
      final whNameMap = {for (final w in whList) w.read<int>('id'): w.read<String>('name')};

      // جلب كافة الدفعات المتوفرة بتفاصيل الأدوية والتعبئة لكل مستودع
      final batchRows = await db.customSelect(
        'SELECT b.id, b.medicine_id, b.batch_number, b.expiry_date, b.quantity, b.purchase_price, '
        'COALESCE(b.warehouse_id, $defaultWhId) AS wh_id, '
        'm.name_ar, m.name_en, m.barcode, m.medicine_type, m.unit, '
        'COALESCE(m.qty_per_pack, 1) AS qty_per_pack, COALESCE(m.qty_per_strip, 1) AS qty_per_strip, '
        'COALESCE(m.qty_per_carton, 1) AS qty_per_carton, COALESCE(m.selling_price, 0) AS selling_price '
        'FROM batches b '
        'JOIN medicines m ON m.id = b.medicine_id '
        'WHERE b.quantity > 0 '
        'ORDER BY m.name_ar ASC, b.expiry_date ASC;',
      ).get();

      final batchList = batchRows.map((r) {
        final d = Map<String, dynamic>.from(r.data);
        final whId = (d['wh_id'] as num?)?.toInt() ?? defaultWhId;
        d['wh_name'] = whNameMap[whId] ?? 'مستودع #$whId';
        return d;
      }).toList();

      // حساب إحصاءات متعددة الوحدات (باكت / شريط / حبة + القيمة بالتكلفة والبيع) لكل مستودع
      final statsMap = <int, _WarehouseSummaryStats>{};
      for (final w in whList) {
        final wid = w.read<int>('id');
        final wBatches = batchList.where((b) => (b['wh_id'] as num?)?.toInt() == wid).toList();
        final medIds = <int>{};
        int packs = 0;
        int strips = 0;
        int pills = 0;
        double costVal = 0.0;
        double retailVal = 0.0;

        for (final b in wBatches) {
          medIds.add((b['medicine_id'] as num).toInt());
          final qty = (b['quantity'] as num).toInt();
          final medType = (b['medicine_type'] as num?)?.toInt() ?? 1;
          final qPack = (b['qty_per_pack'] as num?)?.toInt() ?? 1;
          final qStrip = (b['qty_per_strip'] as num?)?.toInt() ?? 1;
          final pCost = (b['purchase_price'] as num?)?.toDouble() ?? 0.0;
          final sPrice = (b['selling_price'] as num?)?.toDouble() ?? 0.0;

          costVal += qty * pCost;
          retailVal += qty * sPrice;

          if (medType == 1) {
            final safeStrip = qStrip > 0 ? qStrip : 1;
            final safePackStrips = qPack > 0 ? qPack : 1;
            final pillsPerPack = safePackStrips * safeStrip;
            if (pillsPerPack > 1) {
              packs += qty ~/ pillsPerPack;
              final remAfterPack = qty % pillsPerPack;
              if (safeStrip > 1) {
                strips += remAfterPack ~/ safeStrip;
                pills += remAfterPack % safeStrip;
              } else {
                pills += remAfterPack;
              }
            } else {
              pills += qty;
            }
          } else if (medType == 2 && qPack > 1) {
            packs += qty ~/ qPack;
            pills += qty % qPack;
          } else {
            packs += qty;
          }
        }

        statsMap[wid] = _WarehouseSummaryStats(
          distinctMedicines: medIds.length,
          batchesCount: wBatches.length,
          totalPacks: packs,
          totalStrips: strips,
          totalPills: pills,
          costValue: costVal,
          retailValue: retailVal,
        );
      }

      final trList = await db.customSelect(
        'SELECT st.*, m.name_ar AS med_name, m.medicine_type, '
        'COALESCE(m.qty_per_pack, 1) AS qty_per_pack, COALESCE(m.qty_per_strip, 1) AS qty_per_strip, '
        'COALESCE(m.qty_per_carton, 1) AS qty_per_carton, m.unit, '
        'fw.name AS from_wh, tw.name AS to_wh, b.expiry_date AS batch_exp '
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
        _warehouseStats = statsMap;
        _warehouseBatches = batchList;
        _selectedWarehouseId ??= defaultWhId;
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

  String _formatBatchUnits(Map<String, dynamic> b, {int? overrideQty}) {
    final qty = overrideQty ?? (b['quantity'] as num?)?.toInt() ?? 0;
    return UnitConverter.formatQuantity(
      totalPills: qty,
      qtyPerPack: (b['qty_per_pack'] as num?)?.toInt() ?? 1,
      qtyPerStrip: (b['qty_per_strip'] as num?)?.toInt() ?? 1,
      qtyPerCarton: (b['qty_per_carton'] as num?)?.toInt() ?? 1,
      medicineType: (b['medicine_type'] as num?)?.toInt() ?? 1,
    );
  }

  /// تحويل مخزني حقيقي بين المستودعات بجميع الوحدات (باكت / شريط / حبة) مع تاريخ الصلاحية
  Future<void> _openStockTransferDialog({int? preselectedBatchId, int? preselectedFromWhId}) async {
    if (_warehouses.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف مستودعين على الأقل لتنفيذ التحويل المخزني'), backgroundColor: Colors.orange),
      );
      return;
    }

    final db = sl<AppDatabase>();
    final defaultWhId = _warehouses.first['id'] as int;
    int fromWhId = preselectedFromWhId ?? (_selectedWarehouseId ?? defaultWhId);
    int toWhId = _warehouses.where((w) => w['id'] != fromWhId).first['id'] as int;

    final batches = await db.customSelect(
      'SELECT b.id, b.medicine_id, b.batch_number, b.expiry_date, b.quantity, b.purchase_price, '
      'COALESCE(b.warehouse_id, $defaultWhId) AS wh_id, m.name_ar, m.medicine_type, m.unit, '
      'COALESCE(m.qty_per_pack, 1) AS qty_per_pack, COALESCE(m.qty_per_strip, 1) AS qty_per_strip, '
      'COALESCE(m.qty_per_carton, 1) AS qty_per_carton '
      'FROM batches b JOIN medicines m ON m.id = b.medicine_id WHERE b.quantity > 0 ORDER BY m.name_ar ASC, b.expiry_date ASC LIMIT 300;',
    ).get();

    if (!mounted) return;
    if (batches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا توجد دفعات متوفرة في المخزون لتحويلها حالياً.'), backgroundColor: Colors.orange),
      );
      return;
    }

    int? selectedBatchId = preselectedBatchId ?? batches.first.read<int>('id');
    final packCtrl = TextEditingController(text: '1');
    final stripCtrl = TextEditingController(text: '0');
    final pillCtrl = TextEditingController(text: '0');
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
          final medType = chosenBatch.read<int>('medicine_type');
          final qPack = chosenBatch.read<int>('qty_per_pack');
          final qStrip = chosenBatch.read<int>('qty_per_strip');
          final qCarton = chosenBatch.read<int>('qty_per_carton');
          final availFormatted = _formatBatchUnits(chosenBatch.data);
          final packingDesc = UnitConverter.describePacking(
            medicineType: medType,
            qtyPerPack: qPack,
            qtyPerStrip: qStrip,
            qtyPerCarton: qCarton,
          );

          final reqTotal = UnitConverter.toTotalPills(
            packs: int.tryParse(packCtrl.text.trim()) ?? 0,
            strips: int.tryParse(stripCtrl.text.trim()) ?? 0,
            pills: int.tryParse(pillCtrl.text.trim()) ?? 0,
            qtyPerPack: qPack,
            qtyPerStrip: qStrip,
            qtyPerCarton: qCarton,
            medicineType: medType,
          );
          final reqFormatted = reqTotal > 0 ? _formatBatchUnits(chosenBatch.data, overrideQty: reqTotal) : '0';

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('سند تحويل مخزني جديد (بجميع الوحدات + تاريخ الصلاحية)'),
              content: SizedBox(
                width: 540,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                            '${b.read<String>('name_ar')} | متاح: ${_formatBatchUnits(b.data)} | صلاحية: $expStr',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        );
                      }).toList(),
                      onChanged: (v) => setD(() => selectedBatchId = v),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.teal.shade200),
                      ),
                      child: Text(
                        'المتاح بالدفعة: $availFormatted  |  $packingDesc',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.teal.shade900),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: packCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setD(() {}),
                            decoration: const InputDecoration(labelText: 'باكت / علبة', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        if (medType == 1) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: stripCtrl,
                              keyboardType: TextInputType.number,
                              onChanged: (_) => setD(() {}),
                              decoration: const InputDecoration(labelText: 'شريط', border: OutlineInputBorder(), isDense: true),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: pillCtrl,
                              keyboardType: TextInputType.number,
                              onChanged: (_) => setD(() {}),
                              decoration: const InputDecoration(labelText: 'حبة', border: OutlineInputBorder(), isDense: true),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      reqTotal > maxQty
                          ? '⚠️ الكمية المطلوبة ($reqFormatted) أكبر من المتاح بالدفعة ($availFormatted)'
                          : 'الكمية المراد تحويلها: $reqFormatted',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: reqTotal > maxQty ? Colors.red : const Color(0xFF059669),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(labelText: 'ملاحظات سند التحويل', border: OutlineInputBorder(), isDense: true),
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
                  onPressed: (reqTotal <= 0 || reqTotal > maxQty) ? null : () => Navigator.pop(ctx, true),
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
        final srcBatch = batches.firstWhere((b) => b.read<int>('id') == selectedBatchId);
        final avail = srcBatch.read<int>('quantity');
        final qty = UnitConverter.toTotalPills(
          packs: int.tryParse(packCtrl.text.trim()) ?? 0,
          strips: int.tryParse(stripCtrl.text.trim()) ?? 0,
          pills: int.tryParse(pillCtrl.text.trim()) ?? 0,
          qtyPerPack: srcBatch.read<int>('qty_per_pack'),
          qtyPerStrip: srcBatch.read<int>('qty_per_strip'),
          qtyPerCarton: srcBatch.read<int>('qty_per_carton'),
          medicineType: srcBatch.read<int>('medicine_type'),
        );
        if (qty <= 0 || qty > avail) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('الكمية غير صالحة — المتاح بالدفعة: ${_formatBatchUnits(srcBatch.data)}'), backgroundColor: Colors.red),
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
              await db.customStatement(
                'UPDATE batches SET warehouse_id = ? WHERE id = ?;',
                [toWhId, selectedBatchId],
              );
            } else {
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
              SnackBar(
                content: Text('تم تحويل ${_formatBatchUnits(srcBatch.data, overrideQty: qty)} بنجاح (سند #$refNo) ✓'),
                backgroundColor: const Color(0xFF059669),
              ),
            );
          }
        }
      }
    }

    packCtrl.dispose();
    stripCtrl.dispose();
    pillCtrl.dispose();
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
      await ErpChequesQuotationsService().registerCheque(
        chequeNumber: numCtrl.text.trim(),
        bankName: bankCtrl.text.trim(),
        direction: dir,
        partyName: partyCtrl.text.trim(),
        amount: amt,
        dueDate: DateFormat('yyyy-MM-dd').format(due),
      );
      await _loadAll();
    }
    numCtrl.dispose();
    bankCtrl.dispose();
    partyCtrl.dispose();
    amtCtrl.dispose();
  }

  /// نافذة صرف/تحصيل الشيك وربطه فعلياً بسند قبض/صرف وتحديث رصيد الصندوق أو المحفظة والمورد/العميل
  Future<void> _openClearChequeDialog(Map<String, dynamic> c) async {
    final db = sl<AppDatabase>();
    final wallets = await db.customSelect('SELECT id, name FROM wallets ORDER BY id ASC;').get();
    if (!mounted) return;

    final isOutgoing = (c['direction'] ?? 'outgoing').toString() == 'outgoing';
    String method = 'نقدي';
    int? selectedWalletId;
    final notesCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(isOutgoing
                ? 'صرف شيك صادر #${c['cheque_number']} (سند صرف للمورد)'
                : 'تحصيل شيك وارد #${c['cheque_number']} (سند قبض من العميل)'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'الطرف: ${c['party_name']} • المبلغ: ${_fmt.format((c['amount'] as num?)?.toDouble() ?? 0)} ر.ي',
                    style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: method,
                    decoration: const InputDecoration(
                      labelText: 'طريقة الصرف / التحصيل (تحديث الصندوق أو المحفظة)',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem(value: 'نقدي', child: Text('نقدي (درج الصندوق)')),
                      if (wallets.isNotEmpty)
                        const DropdownMenuItem(value: 'محفظة', child: Text('محفظة إلكترونية / حساب بنكي')),
                      if (isOutgoing)
                        const DropdownMenuItem(value: 'تمويل المدير', child: Text('تمويل المدير (من خارج الدرج)')),
                    ],
                    onChanged: (v) => setD(() {
                      method = v ?? 'نقدي';
                      if (method == 'محفظة' && selectedWalletId == null && wallets.isNotEmpty) {
                        selectedWalletId = wallets.first.read<int>('id');
                      } else if (method != 'محفظة') {
                        selectedWalletId = null;
                      }
                    }),
                  ),
                  if (method == 'محفظة' && wallets.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int>(
                      value: selectedWalletId,
                      decoration: const InputDecoration(labelText: 'اختر المحفظة / الحساب البنكي', border: OutlineInputBorder()),
                      items: wallets
                          .map((w) => DropdownMenuItem(value: w.read<int>('id'), child: Text(w.read<String>('name'))))
                          .toList(),
                      onChanged: (v) => setD(() => selectedWalletId = v),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(labelText: 'ملاحظات السند (اختياري)', border: OutlineInputBorder()),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                icon: const Icon(Icons.check_circle_outline),
                label: Text(isOutgoing ? 'تأكيد الصرف وإنشاء سند صرف' : 'تأكيد التحصيل وإنشاء سند قبض'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      ),
    );

    if (ok == true) {
      try {
        final cleared = await ErpChequesQuotationsService().clearCheque(
          chequeId: (c['id'] as num).toInt(),
          settlementMethod: method,
          walletId: selectedWalletId,
          notes: notesCtrl.text.trim(),
        );
        await _loadAll();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'تم ${isOutgoing ? 'صرف' : 'تحصيل'} الشيك #${cleared.chequeNumber} وإنشاء سند #${cleared.voucherId} وتحديث الأرصدة والقيود بنجاح ✓',
              ),
              backgroundColor: const Color(0xFF059669),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('$e'), backgroundColor: Colors.red),
          );
        }
      }
    }
    notesCtrl.dispose();
  }

  /// نافذة تحويل عرض السعر مباشرة إلى فاتورة مبيعات حقيقية (مع حفظ المرجع في قاعدة البيانات)
  Future<void> _openConvertQuotationDialog(Map<String, dynamic> q) async {
    final db = sl<AppDatabase>();
    final wallets = await db.customSelect('SELECT id, name FROM wallets ORDER BY id ASC;').get();
    if (!mounted) return;

    String paymentMethod = 'نقدي';
    int? selectedWalletId;
    final discountCtrl = TextEditingController(text: '0');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text('تحويل عرض السعر ${q['quotation_number']} إلى فاتورة مبيعات'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'العميل: ${q['customer_name']} • الإجمالي: ${_fmt.format((q['total_amount'] as num?)?.toDouble() ?? 0)} ر.ي',
                    style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: paymentMethod,
                    decoration: const InputDecoration(labelText: 'طريقة الدفع للفاتورة', border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem(value: 'نقدي', child: Text('نقدي (درج الصندوق)')),
                      const DropdownMenuItem(value: 'آجل', child: Text('آجل (على حساب العميل)')),
                      if (wallets.isNotEmpty)
                        const DropdownMenuItem(value: 'محفظة', child: Text('محفظة إلكترونية')),
                    ],
                    onChanged: (v) => setD(() {
                      paymentMethod = v ?? 'نقدي';
                      if (paymentMethod == 'محفظة' && selectedWalletId == null && wallets.isNotEmpty) {
                        selectedWalletId = wallets.first.read<int>('id');
                      } else if (paymentMethod != 'محفظة') {
                        selectedWalletId = null;
                      }
                    }),
                  ),
                  if (paymentMethod == 'محفظة' && wallets.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int>(
                      value: selectedWalletId,
                      decoration: const InputDecoration(labelText: 'اختر المحفظة', border: OutlineInputBorder()),
                      items: wallets
                          .map((w) => DropdownMenuItem(value: w.read<int>('id'), child: Text(w.read<String>('name'))))
                          .toList(),
                      onChanged: (v) => setD(() => selectedWalletId = v),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: discountCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'خصم إضافي (ر.ي)', border: OutlineInputBorder()),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                icon: const Icon(Icons.receipt_long_rounded),
                label: const Text('اعتماد وتحويل لفاتورة مبيعات'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      ),
    );

    if (ok == true) {
      try {
        final conv = await ErpChequesQuotationsService().convertQuotationToSale(
          quotationId: (q['id'] as num).toInt(),
          paymentMethod: paymentMethod,
          walletId: selectedWalletId,
          discount: double.tryParse(discountCtrl.text.trim()) ?? 0.0,
        );
        await _loadAll();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('تم تحويل العرض إلى فاتورة مبيعات #${conv.invoiceNumber} (${_fmt.format(conv.totalAmount)} ر.ي) بنجاح ✓'),
              backgroundColor: const Color(0xFF059669),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('$e'), backgroundColor: Colors.red),
          );
        }
      }
    }
    discountCtrl.dispose();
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
      await ErpChequesQuotationsService().createQuotation(
        customerName: custCtrl.text.trim(),
        manualTotal: amt,
        notes: noteCtrl.text.trim(),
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
          actions: const [SectionHelpButton(sectionKey: SectionHelpKey.erpModules)],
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
                  // 1. المستودعات والتحويلات المخزنية (عرض تفصيلي بجميع الوحدات للصيدلية والمخزن الخلفي)
                  _buildWarehousesTab(),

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
                                    final isOut = (c['direction'] ?? 'outgoing').toString() == 'outgoing';
                                    final vId = c['voucher_id'];
                                    final stLabel = st == 'cleared'
                                        ? (isOut ? 'مصروف ✓ (سند صرف #$vId)' : 'محصّل ✓ (سند قبض #$vId)')
                                        : (st == 'bounced' ? 'مرتجع / مرفوض ✗' : 'قيد الانتظار');
                                    return Card(
                                      child: ListTile(
                                        leading: Icon(
                                          Icons.payments_rounded,
                                          color: st == 'cleared'
                                              ? Colors.green
                                              : (st == 'bounced' ? Colors.red : Colors.orange),
                                        ),
                                        title: Text(
                                          '${isOut ? 'شيك صادر' : 'شيك وارد'} #${c['cheque_number']} — ${c['party_name']}',
                                          style: const TextStyle(fontWeight: FontWeight.bold),
                                        ),
                                        subtitle: Text(
                                          'البنك: ${c['bank_name']} • الاستحقاق: ${c['due_date']} • $stLabel',
                                        ),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text('${_fmt.format((c['amount'] as num?)?.toDouble() ?? 0)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold)),
                                            if (st == 'pending') ...[
                                              const SizedBox(width: 8),
                                              FilledButton.tonal(
                                                onPressed: () => _openClearChequeDialog(c),
                                                child: Text(isOut ? 'صرف + سند ✓' : 'تحصيل + سند ✓'),
                                              ),
                                              IconButton(
                                                tooltip: 'تسجيل كمرتجع/مرفوض',
                                                icon: const Icon(Icons.cancel_outlined, color: Colors.redAccent, size: 20),
                                                onPressed: () async {
                                                  await ErpChequesQuotationsService().markChequeBounced(
                                                    chequeId: (c['id'] as num).toInt(),
                                                  );
                                                  await _loadAll();
                                                },
                                              ),
                                            ],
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
                                    final invRef = (q['converted_invoice_number'] ?? '').toString();
                                    return Card(
                                      child: ListTile(
                                        leading: Icon(Icons.request_quote_rounded, color: converted ? Colors.green : Colors.blue),
                                        title: Text('${q['quotation_number']} — ${q['customer_name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                        subtitle: Text(
                                          '${q['notes'] ?? ''} • الحالة: ${converted ? 'تم التحويل لفاتورة $invRef ✓' : 'مسودة'}',
                                        ),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text('${_fmt.format((q['total_amount'] as num?)?.toDouble() ?? 0)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold)),
                                            if (!converted) ...[
                                              const SizedBox(width: 8),
                                              FilledButton.tonalIcon(
                                                icon: const Icon(Icons.receipt_long_rounded, size: 16),
                                                label: const Text('تحويل لفاتورة مبيعات'),
                                                onPressed: () => _openConvertQuotationDialog(q),
                                              ),
                                              const SizedBox(width: 4),
                                              OutlinedButton.icon(
                                                icon: const Icon(Icons.point_of_sale, size: 16),
                                                label: const Text('POS'),
                                                onPressed: () => context.push('/pos'),
                                              ),
                                            ],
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

  Widget _buildWarehousesTab() {
    final query = _whSearchCtrl.text.trim().toLowerCase();
    final filteredBatches = _warehouseBatches.where((b) {
      if (_selectedWarehouseId != null && (b['wh_id'] as num?)?.toInt() != _selectedWarehouseId) {
        return false;
      }
      if (query.isEmpty) return true;
      final nAr = (b['name_ar'] ?? '').toString().toLowerCase();
      final nEn = (b['name_en'] ?? '').toString().toLowerCase();
      final bc = (b['barcode'] ?? '').toString().toLowerCase();
      final bn = (b['batch_number'] ?? '').toString().toLowerCase();
      return nAr.contains(query) || nEn.contains(query) || bc.contains(query) || bn.contains(query);
    }).toList();

    final selectedWhName = _selectedWarehouseId == null
        ? 'جميع المستودعات'
        : (_warehouses.where((w) => w['id'] == _selectedWarehouseId).firstOrNull?['name']?.toString() ?? 'المستودع');

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _infoBanner(
            'اضغط على أي مستودع (الصيدلية الرئيسية أو المخزن الخلفي) لعرض محتوياته التفصيلية بجميع الوحدات (باكت / شريط / حبة) وتواريخ الصلاحية وتحويل الأصناف بينها بضغطة زر.',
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
                onPressed: () => _openStockTransferDialog(),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('إضافة مستودع'),
                onPressed: _addWarehouseDialog,
              ),
              ChoiceChip(
                label: Text('جميع المستودعات (${_warehouseBatches.length} دفعة)'),
                selected: _selectedWarehouseId == null,
                onSelected: (_) => setState(() => _selectedWarehouseId = null),
              ),
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(
                    value: false,
                    icon: const Icon(Icons.inventory_2_outlined, size: 17),
                    label: Text('محتويات $selectedWhName (${filteredBatches.length})'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                    label: Text('سجل التحويلات (${_transfers.length})'),
                  ),
                ],
                selected: {_showWarehouseTransfersLog},
                onSelectionChanged: (s) => setState(() => _showWarehouseTransfersLog = s.first),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // بطاقات المستودعات التفصيلية التفاعلية
          SizedBox(
            height: 158,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _warehouses.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                final w = _warehouses[i];
                final whId = w['id'] as int;
                final isMain = w['is_default'] == 1 || w['is_default'] == true;
                final isSelected = _selectedWarehouseId == whId;
                final st = _warehouseStats[whId] ?? const _WarehouseSummaryStats();
                return SizedBox(
                  width: 340,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => setState(() {
                      _selectedWarehouseId = whId;
                      _showWarehouseTransfersLog = false;
                    }),
                    child: Card(
                      elevation: isSelected ? 3 : 1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: isSelected ? const Color(0xFF0F766E) : const Color(0xFFE2E8F0),
                          width: isSelected ? 2 : 1,
                        ),
                      ),
                      color: isSelected ? const Color(0xFFF0FDFA) : Colors.white,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  isMain ? Icons.local_pharmacy_rounded : Icons.warehouse_rounded,
                                  color: isSelected ? const Color(0xFF0F766E) : Colors.blueGrey,
                                  size: 20,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '${w['name']}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (isMain)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.teal.shade100,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text('رئيسي', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.teal.shade900)),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${w['location'] ?? ''} • ${st.distinctMedicines} صنف • ${st.batchesCount} دفعة',
                              style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: Colors.teal.shade100),
                              ),
                              child: Text(
                                'الرصيد: ${st.multiUnitLabel}',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F766E)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const Spacer(),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('بالتكلفة: ${_fmt.format(st.costValue)} ر.ي', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF334155))),
                                Text('بالبيع: ${_fmt.format(st.retailValue)} ر.ي', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF059669))),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),

          if (!_showWarehouseTransfersLog) ...[
            // شريط البحث في محتويات المستودع
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _whSearchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'ابحث باسم الدواء أو الباركود أو رقم التشغيلة داخل $selectedWhName...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _whSearchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              onPressed: () {
                                _whSearchCtrl.clear();
                                setState(() {});
                              },
                            )
                          : null,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      filled: true,
                      fillColor: Colors.white,
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: filteredBatches.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.inventory_2_outlined, size: 48, color: Colors.blueGrey.shade300),
                          const SizedBox(height: 8),
                          Text(
                            'لا توجد أصناف متوفرة حالياً في «$selectedWhName».',
                            style: const TextStyle(color: Colors.blueGrey, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'يمكنك تحويل أصناف من الصيدلية الرئيسية إلى المخزن الخلفي (أو العكس) عبر زر «+ تحويل مخزني جديد».',
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                        ],
                      ),
                    )
                  : Card(
                      clipBehavior: Clip.antiAlias,
                      child: SingleChildScrollView(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowColor: WidgetStateProperty.all(const Color(0xFFE2E8F0)),
                            columns: const [
                              DataColumn(label: Text('الدواء / الصنف')),
                              DataColumn(label: Text('المستودع')),
                              DataColumn(label: Text('التعبئة')),
                              DataColumn(label: Text('الرصيد بجميع الوحدات')),
                              DataColumn(label: Text('التشغيلة / الصلاحية')),
                              DataColumn(label: Text('القيمة بالتكلفة')),
                              DataColumn(label: Text('تحويل سريع')),
                            ],
                            rows: filteredBatches.map((b) {
                              final qty = (b['quantity'] as num?)?.toInt() ?? 0;
                              final cost = ((b['purchase_price'] as num?)?.toDouble() ?? 0.0) * qty;
                              final expTs = (b['expiry_date'] as num?)?.toInt();
                              final expDt = expTs != null ? DateTime.fromMillisecondsSinceEpoch(expTs * 1000) : null;
                              final expStr = expDt != null ? DateFormat('yyyy-MM-dd').format(expDt) : '-';
                              final daysLeft = expDt != null ? expDt.difference(DateTime.now()).inDays : 999;
                              final expColor = daysLeft < 0
                                  ? Colors.red
                                  : (daysLeft <= 90 ? Colors.deepOrange : const Color(0xFF059669));

                              final unitsFormatted = _formatBatchUnits(b);
                              final packDesc = UnitConverter.describePacking(
                                medicineType: (b['medicine_type'] as num?)?.toInt() ?? 1,
                                qtyPerPack: (b['qty_per_pack'] as num?)?.toInt() ?? 1,
                                qtyPerStrip: (b['qty_per_strip'] as num?)?.toInt() ?? 1,
                                qtyPerCarton: (b['qty_per_carton'] as num?)?.toInt() ?? 1,
                              );

                              return DataRow(cells: [
                                DataCell(SizedBox(
                                  width: 210,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('${b['name_ar']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13), overflow: TextOverflow.ellipsis),
                                      if ((b['barcode'] ?? '').toString().isNotEmpty)
                                        Text('باركود: ${b['barcode']}', style: const TextStyle(fontSize: 10.5, color: Colors.blueGrey)),
                                    ],
                                  ),
                                )),
                                DataCell(Chip(
                                  visualDensity: VisualDensity.compact,
                                  backgroundColor: Colors.teal.shade50,
                                  label: Text('${b['wh_name']}', style: const TextStyle(fontSize: 11)),
                                )),
                                DataCell(Text(packDesc, style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey))),
                                DataCell(Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0F766E).withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    unitsFormatted,
                                    style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF0F766E), fontSize: 12.5),
                                  ),
                                )),
                                DataCell(Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(expStr, style: TextStyle(fontWeight: FontWeight.bold, color: expColor, fontSize: 12)),
                                    if ((b['batch_number'] ?? '').toString().isNotEmpty)
                                      Text('تشغيلة: ${b['batch_number']}', style: const TextStyle(fontSize: 10.5, color: Colors.blueGrey)),
                                  ],
                                )),
                                DataCell(Text('${_fmt.format(cost)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold))),
                                DataCell(FilledButton.tonalIcon(
                                  icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                                  label: const Text('تحويل'),
                                  onPressed: () => _openStockTransferDialog(
                                    preselectedBatchId: (b['id'] as num).toInt(),
                                    preselectedFromWhId: (b['wh_id'] as num).toInt(),
                                  ),
                                )),
                              ]);
                            }).toList(),
                          ),
                        ),
                      ),
                    ),
            ),
          ] else ...[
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
                        final qtyLabel = _formatBatchUnits(t);
                        return Card(
                          child: ListTile(
                            leading: const Icon(Icons.swap_horiz_rounded, color: Colors.teal),
                            title: Text('${t['reference_number']} — ${t['med_name'] ?? 'صنف'} ($qtyLabel)', style: const TextStyle(fontWeight: FontWeight.bold)),
                            subtitle: Text('من: ${t['from_wh']} ← إلى: ${t['to_wh']} • الصلاحية: $expStr • ${t['notes'] ?? ''}'),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
