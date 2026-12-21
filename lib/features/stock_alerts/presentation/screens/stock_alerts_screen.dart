// مركز تنبيهات انتهاء الصلاحية ونواقص المخزون مع الارتجاع والاستبدال المباشر للمورد - PharmaOS
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/services/app_refresh_bus.dart';
import '../../../supplier_returns/presentation/screens/supplier_returns_screen.dart';
import '../../domain/entities/expiry_alert_entity.dart';
import '../providers/expiry_alerts_provider.dart';
import '../providers/stock_alerts_provider.dart';
import '../widgets/stock_alerts_widget.dart';

import '../../../../core/widgets/section_help_button.dart';
class StockAlertsScreen extends ConsumerStatefulWidget {
  final int initialTabIndex; // 0 = منتهي وقريب الانتهاء | 1 = نواقص المخزون

  const StockAlertsScreen({super.key, this.initialTabIndex = 0});

  @override
  ConsumerState<StockAlertsScreen> createState() => _StockAlertsScreenState();
}

class _StockAlertsScreenState extends ConsumerState<StockAlertsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');
  final _dateFmt = DateFormat('yyyy-MM-dd');
  int _expiryFilter = -1; // -1 = الكل (6 أشهر) | 0 = منتهي | 1 = <=30 يوم | 2 = <=90 يوم

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 1),
    );
    AppRefreshBus.version.addListener(_onBus);
  }

  void _onBus() {
    if (mounted) {
      ref.read(expiryAlertsNotifierProvider.notifier).loadAll();
      ref.read(stockAlertsNotifierProvider.notifier).loadAll();
    }
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBus);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _openDirectReturn(ExpiryAlertEntity item) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SupplierReturnsScreen(
          initialSupplierId: item.supplierId,
          initialBatchId: item.batchId,
          initialReason: item.isExpired ? 'منتهي الصلاحية' : 'قريب الانتهاء',
        ),
      ),
    );
    if (mounted) {
      ref.read(expiryAlertsNotifierProvider.notifier).loadAll();
      ref.read(stockAlertsNotifierProvider.notifier).loadAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final expiryState = ref.watch(expiryAlertsNotifierProvider);
    final lowState = ref.watch(stockAlertsNotifierProvider);

    final allExpiring = expiryState.items;
    final expiredCount = allExpiring.where((e) => e.expiryStatus == 0).length;
    final critical30Count = allExpiring.where((e) => e.expiryStatus == 1).length;
    final near90Count = allExpiring.where((e) => e.expiryStatus == 2).length;
    final totalRiskCost = allExpiring.fold<double>(0.0, (s, e) => s + e.totalCostValue);

    final filteredExpiring = _expiryFilter == -1
        ? allExpiring
        : allExpiring.where((e) {
            if (_expiryFilter == 0) return e.expiryStatus == 0;
            if (_expiryFilter == 1) return e.daysUntilExpiry <= 30;
            if (_expiryFilter == 2) return e.daysUntilExpiry <= 90;
            return true;
          }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('تنبيهات انتهاء الصلاحية ونواقص المخزون'),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.stockAlerts),
            IconButton(
              tooltip: 'تحديث فوري',
              icon: const Icon(Icons.refresh),
              onPressed: () {
                ref.read(expiryAlertsNotifierProvider.notifier).loadAll();
                ref.read(stockAlertsNotifierProvider.notifier).loadAll();
              },
            ),
          ],
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              Tab(
                icon: const Icon(Icons.event_busy_rounded),
                text: 'منتهي وقريب الانتهاء (${allExpiring.length})',
              ),
              Tab(
                icon: const Icon(Icons.inventory_2_outlined),
                text: 'نواقص المخزون (${lowState.items.length})',
              ),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tabController,
          children: [
            // التبويب 1: الأصناف المنتهية وقريبة الانتهاء مع الارتجاع/الاستبدال المباشر للمورد
            Column(
              children: [
                // شريط إحصائيات الصلاحية + فلاتر سريعة
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          _statPill('منتهي الصلاحية الآن', '$expiredCount دفعة', const Color(0xFFDC2626), const Color(0xFFFEF2F2)),
                          _statPill('حرج خلال 30 يوم', '$critical30Count دفعة', const Color(0xFFEA580C), const Color(0xFFFFF7ED)),
                          _statPill('قريب خلال 90 يوم', '$near90Count دفعة', const Color(0xFFD97706), const Color(0xFFFFFBEB)),
                          _statPill('التكلفة المعرضة للانتهاء', '${_fmt.format(totalRiskCost)} ر.ي', const Color(0xFF0F172A), const Color(0xFFF1F5F9)),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: Text('الكل خلال 6 أشهر (${allExpiring.length})'),
                            selected: _expiryFilter == -1,
                            onSelected: (_) => setState(() => _expiryFilter = -1),
                          ),
                          ChoiceChip(
                            label: Text('منتهي الصلاحية فقط ($expiredCount)'),
                            selected: _expiryFilter == 0,
                            selectedColor: const Color(0xFFFEE2E2),
                            onSelected: (_) => setState(() => _expiryFilter = 0),
                          ),
                          ChoiceChip(
                            label: Text('خلال 30 يوم (${expiredCount + critical30Count})'),
                            selected: _expiryFilter == 1,
                            selectedColor: const Color(0xFFFFEDD5),
                            onSelected: (_) => setState(() => _expiryFilter = 1),
                          ),
                          ChoiceChip(
                            label: Text('خلال 90 يوم (${expiredCount + critical30Count + near90Count})'),
                            selected: _expiryFilter == 2,
                            selectedColor: const Color(0xFFFEF3C7),
                            onSelected: (_) => setState(() => _expiryFilter = 2),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: expiryState.isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : filteredExpiring.isEmpty
                          ? const Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.verified_rounded, size: 60, color: Color(0xFF10B981)),
                                  SizedBox(height: 10),
                                  Text(
                                    'ممتاز! لا توجد أصناف منتهية أو قريبة الانتهاء ضمن هذا الفلتر ✓',
                                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                                  ),
                                ],
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(14),
                              itemCount: filteredExpiring.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (ctx, i) {
                                final item = filteredExpiring[i];
                                final isExp = item.expiryStatus == 0;
                                final isCrit = item.expiryStatus == 1;
                                final accent = isExp
                                    ? const Color(0xFFDC2626)
                                    : (isCrit ? const Color(0xFFEA580C) : (item.expiryStatus == 2 ? const Color(0xFFD97706) : const Color(0xFFCA8A04)));
                                final statusBadge = isExp
                                    ? 'منتهي منذ ${item.daysUntilExpiry.abs()} يوم!'
                                    : 'متبقي ${item.daysUntilExpiry} يوم';

                                return Card(
                                  elevation: 0,
                                  color: isExp ? const Color(0xFFFEF2F2) : Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    side: BorderSide(color: accent.withValues(alpha: 0.45)),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                    child: Row(
                                      children: [
                                        CircleAvatar(
                                          backgroundColor: accent.withValues(alpha: 0.14),
                                          child: Icon(
                                            isExp ? Icons.dangerous_rounded : Icons.schedule_rounded,
                                            color: accent,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Flexible(
                                                    child: Text(
                                                      item.medicineName,
                                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: accent,
                                                      borderRadius: BorderRadius.circular(10),
                                                    ),
                                                    child: Text(
                                                      statusBadge,
                                                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Wrap(
                                                spacing: 12,
                                                runSpacing: 4,
                                                children: [
                                                  Text('تاريخ الانتهاء: ${_dateFmt.format(item.expiryDate)}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: accent)),
                                                  Text('دفعة: ${item.batchNumber}', style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
                                                  Text('المتوفر: ${item.formattedStock}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F766E))),
                                                  if (item.supplierName != null && item.supplierName!.isNotEmpty)
                                                    Text('المورد: ${item.supplierName}', style: const TextStyle(fontSize: 12, color: Color(0xFF334155))),
                                                  Text('القيمة بالتكلفة: ${_fmt.format(item.totalCostValue)} ر.ي', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        FilledButton.icon(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: accent,
                                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                          ),
                                          icon: const Icon(Icons.assignment_return_rounded, size: 17),
                                          label: const Text('إرجاع / استبدال للمورد'),
                                          onPressed: () => _openDirectReturn(item),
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

            // التبويب 2: نواقص المخزون تحت حد الطلب
            lowState.isLoading
                ? const Center(child: CircularProgressIndicator())
                : lowState.items.isEmpty
                    ? const Center(child: Text('لا توجد أدوية تحت حد التنبيه حاليًا ✓'))
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: lowState.items.length,
                        itemBuilder: (context, index) => LowStockTile(item: lowState.items[index]),
                      ),
          ],
        ),
      ),
    );
  }

  Widget _statPill(String title, String value, Color accent, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 11, color: accent)),
          Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: accent)),
        ],
      ),
    );
  }
}
