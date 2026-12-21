// شاشة التسوية الجردية الدقيقة بالباكت والشريط والحبة (متطابقة مع محاسبة أونكس) - PharmaOS
// تجمع دفعات كل دواء في سطر جرد واحد موحد، وتعرض الرصيد الدفتري والجرد الفعلي والفارق
// بالباكت والشريط والحبة مع الاحتساب المالي الدقيق لقيمة الفائض/العجز وترحيل القيد المحاسبي.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../domain/entities/inventory_entity.dart';
import '../providers/inventory_provider.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../../core/widgets/multi_unit_quantity_widget.dart';

import '../../../../core/widgets/section_help_button.dart';
class _AggregatedReconcileItem {
  final StockSummary base;
  final int totalSystemPills;
  final int batchesCount;

  const _AggregatedReconcileItem({
    required this.base,
    required this.totalSystemPills,
    required this.batchesCount,
  });
}

class InventoryReconciliationScreen extends ConsumerStatefulWidget {
  const InventoryReconciliationScreen({super.key});

  @override
  ConsumerState<InventoryReconciliationScreen> createState() =>
      _InventoryReconciliationScreenState();
}

class _InventoryReconciliationScreenState
    extends ConsumerState<InventoryReconciliationScreen> {
  final _searchController = TextEditingController();
  final _fmt = NumberFormat('#,##0.##', 'en');
  int _selectedFilter = 0; // 0: الكل, 1: المتوفر (>0), 2: بدون رصيد (0)

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(inventoryNotifierProvider.notifier).loadAll();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _formatStock(StockSummary item, int pills) {
    return UnitConverter.formatQuantity(
      totalPills: pills,
      qtyPerCarton: item.qtyPerCarton,
      qtyPerPack: item.qtyPerPack,
      qtyPerStrip: item.qtyPerStrip,
      medicineType: item.medicineType,
    );
  }

  List<_AggregatedReconcileItem> _aggregateByMedicine(List<StockSummary> raw) {
    final map = <int, ({StockSummary base, int sumQty, int count})>{};
    for (final s in raw) {
      final prev = map[s.medicineId];
      if (prev == null) {
        map[s.medicineId] = (base: s, sumQty: s.totalQuantity, count: 1);
      } else {
        map[s.medicineId] = (
          base: prev.base,
          sumQty: prev.sumQty + s.totalQuantity,
          count: prev.count + 1,
        );
      }
    }
    return map.values
        .map(
          (v) => _AggregatedReconcileItem(
            base: v.base,
            totalSystemPills: v.sumQty,
            batchesCount: v.count,
          ),
        )
        .toList();
  }

  Future<void> _reconcile(_AggregatedReconcileItem agg, int? actualPills) async {
    if (actualPills == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('الرجاء إدخال الجرد الفعلي (باكت / شريط / حبة) أولاً'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    final item = agg.base;
    final systemPills = agg.totalSystemPills;
    if (actualPills == systemPills) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('الجرد الفعلي يطابق الرصيد الدفتري تماماً — لا يوجد فارق للتسوية ✓'),
          backgroundColor: Colors.blue,
        ),
      );
      return;
    }

    final diffPills = actualPills - systemPills;
    final isSurplus = diffPills > 0;
    final unitCost = item.purchasePrice > 0
        ? item.purchasePrice
        : (item.batchPurchasePrice ?? 0.0);
    final financialImpact = diffPills.abs() * unitCost;

    final systemFormatted = _formatStock(item, systemPills);
    final actualFormatted = _formatStock(item, actualPills);
    final diffFormatted = _formatStock(item, diffPills.abs());

    final reasonCtrl = TextEditingController(
      text: isSurplus ? 'فائض جردي فعلي' : 'عجز جردي فعلي',
    );

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(
                isSurplus ? Icons.add_circle_outline : Icons.remove_circle_outline,
                color: isSurplus ? Colors.green : Colors.red,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'تسوية جردية: ${item.medicineName}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isSurplus ? Colors.green.shade50 : Colors.red.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isSurplus ? Colors.green.shade200 : Colors.red.shade200,
                    ),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('الرصيد الدفتري المسجل:'),
                          Text(
                            systemFormatted,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('الجرد الفعلي المعدود:'),
                          Text(
                            actualFormatted,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('الفارق الجردي (${isSurplus ? "فائض" : "عجز"}):'),
                          Text(
                            '${isSurplus ? "+" : "-"} $diffFormatted',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: isSurplus ? Colors.green.shade800 : Colors.red.shade800,
                            ),
                          ),
                        ],
                      ),
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('الأثر المحاسبي بالتكلفة (قيد أونكس):'),
                          Text(
                            '${isSurplus ? "+" : "-"}${_fmt.format(financialImpact)} ر.ي',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: isSurplus ? Colors.green.shade900 : Colors.red.shade900,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'سبب التسوية / ملاحظات القيد المحاسبي *',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.comment_outlined),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.check),
              label: const Text('اعتماد الجرد وترحيل القيد'),
              style: FilledButton.styleFrom(
                backgroundColor: isSurplus ? Colors.green.shade700 : Colors.red.shade700,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );

    if (confirm == true) {
      final currentUser = ref.read(authNotifierProvider).user;
      final success = await ref.read(inventoryNotifierProvider.notifier).reconcileStock(
            medicineId: item.medicineId,
            actualQuantity: actualPills.toDouble(),
            systemQuantity: systemPills.toDouble(),
            note: reasonCtrl.text.trim(),
            userId: currentUser?.id,
          );

      if (success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تمت تسوية مخزون "${item.medicineName}" وترحيل القيد المحاسبي بنجاح ✓'),
            backgroundColor: Colors.green.shade700,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(inventoryNotifierProvider);
    final aggregatedAll = _aggregateByMedicine(state.items);

    final filteredItems = aggregatedAll.where((agg) {
      if (_selectedFilter == 1) return agg.totalSystemPills > 0;
      if (_selectedFilter == 2) return agg.totalSystemPills <= 0;
      return true;
    }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: 'رجوع للرئيسية',
            onPressed: () {
              if (Navigator.canPop(context)) {
                Navigator.pop(context);
              } else {
                context.go('/dashboard');
              }
            },
          ),
          title: const Row(
            children: [
              Icon(Icons.fact_check_outlined, color: Colors.blue),
              SizedBox(width: 8),
              Text('التسوية الجردية الدقيقة (باكت • شريط • حبة)'),
            ],
          ),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.inventoryReconciliation),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث المخزون',
              onPressed: () => ref.read(inventoryNotifierProvider.notifier).loadAll(),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  labelText: 'بحث عن دواء للجرد والمطابقة (بالاسم، الباركود، المادة العلمية)...',
                  prefixIcon: const Icon(Icons.search, color: Colors.blue),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            ref.read(inventoryNotifierProvider.notifier).search('');
                          },
                        )
                      : null,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  filled: true,
                  fillColor: Colors.grey.shade50,
                ),
                onChanged: (val) => ref.read(inventoryNotifierProvider.notifier).search(val),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Row(
                children: [
                  ChoiceChip(
                    label: Text('جميع الأصناف (${aggregatedAll.length})'),
                    selected: _selectedFilter == 0,
                    onSelected: (_) => setState(() => _selectedFilter = 0),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('المتوفر فقط (>0)'),
                    selected: _selectedFilter == 1,
                    onSelected: (_) => setState(() => _selectedFilter = 1),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('أصناف بدون رصيد (0)'),
                    selected: _selectedFilter == 2,
                    onSelected: (_) => setState(() => _selectedFilter = 2),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (state.errorMessage != null)
              Container(
                color: Colors.red.shade50,
                width: double.infinity,
                padding: const EdgeInsets.all(8.0),
                child: Text(
                  state.errorMessage!,
                  style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
              ),
            Expanded(
              child: state.isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : filteredItems.isEmpty
                      ? const Center(child: Text('لا توجد أصناف تطابق معايير البحث'))
                      : Column(
                          children: [
                            Container(
                              margin: const EdgeInsets.symmetric(horizontal: 16),
                              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade900,
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                              ),
                              child: const Row(
                                children: [
                                  Expanded(flex: 3, child: Text('اسم الصنف والتعبئة', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                  Expanded(flex: 2, child: Text('الرصيد الدفتري', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                  Expanded(flex: 4, child: Text('الجرد الفعلي (باكت / شريط / حبة)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                  Expanded(flex: 2, child: Text('الفارق الجردي والمالي', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                  Expanded(flex: 2, child: Text('إجراء التسوية', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                ],
                              ),
                            ),
                            Expanded(
                              child: Container(
                                margin: const EdgeInsets.symmetric(horizontal: 16),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  border: Border.all(color: Colors.grey.shade300),
                                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.05),
                                      blurRadius: 4,
                                      offset: const Offset(0, 2),
                                    )
                                  ],
                                ),
                                child: ListView.separated(
                                  itemCount: filteredItems.length,
                                  separatorBuilder: (_, __) => const Divider(height: 1),
                                  itemBuilder: (ctx, index) {
                                    final agg = filteredItems[index];
                                    return _InventoryReconcileRow(
                                      key: ValueKey('rec_${agg.base.medicineId}_${agg.totalSystemPills}'),
                                      agg: agg,
                                      onReconcile: (actualPills) => _reconcile(agg, actualPills),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}

class _InventoryReconcileRow extends StatefulWidget {
  final _AggregatedReconcileItem agg;
  final ValueChanged<int?> onReconcile;

  const _InventoryReconcileRow({
    super.key,
    required this.agg,
    required this.onReconcile,
  });

  @override
  State<_InventoryReconcileRow> createState() => _InventoryReconcileRowState();
}

class _InventoryReconcileRowState extends State<_InventoryReconcileRow> {
  final _fmt = NumberFormat('#,##0.##', 'en');
  int? _actualPills;
  int? _diffPills;

  void _onQuantityChanged(int totalPills, int cartons, int packs, int strips, int pills) {
    setState(() {
      _actualPills = totalPills;
      _diffPills = totalPills - widget.agg.totalSystemPills;
    });
  }

  String _formatQty(int pills) {
    final item = widget.agg.base;
    return UnitConverter.formatQuantity(
      totalPills: pills,
      qtyPerCarton: item.qtyPerCarton,
      qtyPerPack: item.qtyPerPack,
      qtyPerStrip: item.qtyPerStrip,
      medicineType: item.medicineType,
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.agg.base;
    final unitCost = item.purchasePrice > 0
        ? item.purchasePrice
        : (item.batchPurchasePrice ?? 0.0);

    Color diffColor = Colors.grey.shade700;
    String diffText = '-';
    String costText = '';

    if (_diffPills != null) {
      if (_diffPills! > 0) {
        diffColor = Colors.green.shade800;
        diffText = '+ ${_formatQty(_diffPills!)} (فائض)';
        costText = '+${_fmt.format(_diffPills! * unitCost)} ر.ي';
      } else if (_diffPills! < 0) {
        diffColor = Colors.red.shade800;
        diffText = '- ${_formatQty(_diffPills!.abs())} (عجز)';
        costText = '-${_fmt.format(_diffPills!.abs() * unitCost)} ر.ي';
      } else {
        diffColor = Colors.blue.shade800;
        diffText = 'مطابق تماماً ✓';
      }
    }

    final packingHint = UnitConverter.describePacking(
      medicineType: item.medicineType,
      qtyPerCarton: item.qtyPerCarton,
      qtyPerPack: item.qtyPerPack,
      qtyPerStrip: item.qtyPerStrip,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.medicineName,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '$packingHint${widget.agg.batchesCount > 1 ? " • (${widget.agg.batchesCount} دفعات)" : ""}',
                  style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.blue.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _formatQty(widget.agg.totalSystemPills),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12.5,
                  color: Colors.blue.shade900,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          Expanded(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8.0),
              child: MultiUnitQuantityWidget(
                qtyPerCarton: item.qtyPerCarton,
                qtyPerPack: item.qtyPerPack,
                qtyPerStrip: item.qtyPerStrip,
                medicineType: item.medicineType,
                onChanged: _onQuantityChanged,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  diffText,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: diffColor),
                ),
                if (costText.isNotEmpty)
                  Text(
                    costText,
                    style: TextStyle(fontSize: 11, color: diffColor, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              icon: const Icon(Icons.check_circle, size: 17),
              label: const Text('اعتماد التسوية', style: TextStyle(fontSize: 12)),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0F766E),
                foregroundColor: Colors.white,
                elevation: 0,
              ),
              onPressed: () => widget.onReconcile(_actualPills),
            ),
          ),
        ],
      ),
    );
  }
}
