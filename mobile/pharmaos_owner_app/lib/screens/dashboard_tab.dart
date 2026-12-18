// لوحة التحكم الرئيسية الشاملة للمدير (تصميم بسيط وفاتح + جداول نظام كاملة)
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/catalog_db_service.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';
import '../widgets/scope_filter_bar.dart';
import 'live_chat_screen.dart';
import 'owner_ai_assistant_screen.dart';
import 'owner_messaging_center_screen.dart';
import 'tele_pharmacy_tab.dart';

class DashboardTab extends StatefulWidget {
  final OwnerConfig config;
  final void Function(int tabIndex) onSwitchTab;

  const DashboardTab({
    super.key,
    required this.config,
    required this.onSwitchTab,
  });

  @override
  State<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<DashboardTab> {
  DashboardSummary? _summary;
  CatalogStats? _catalogStats;
  bool _loading = true;
  bool _syncingNow = false;
  bool _zeroingDrawer = false;
  Timer? _autoRefreshTimer;

  final _fmt = NumberFormat('#,##0.##', 'en');

  @override
  void initState() {
    super.initState();
    _loadData();
    _autoRefreshTimer = Timer.periodic(
      const Duration(seconds: 18),
      (_) => _loadData(silent: true),
    );
  }

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadData({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final results = await Future.wait([
        OwnerApiService.fetchDashboardSummary(widget.config),
        CatalogDbService.getStats(),
      ]);
      if (!mounted) return;
      setState(() {
        _summary = results[0] as DashboardSummary;
        _catalogStats = results[1] as CatalogStats;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _requestDesktopSync() async {
    setState(() => _syncingNow = true);
    await OwnerApiService.triggerRemoteSyncNow(widget.config);
    await Future.delayed(const Duration(seconds: 2));
    await _loadData(silent: true);
    if (mounted) setState(() => _syncingNow = false);
  }

  Future<void> _confirmRemoteZeroDrawer(DashboardSummary s) async {
    final reasonCtrl = TextEditingController(
      text: 'توريد نقدية الدرج للخزنة الرئيسية (بأمر المدير عبر الهاتف)',
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.cleaning_services_rounded, color: OwnerTheme.dangerRed),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'تصفير درج الصيدلية عن بُعد',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: OwnerTheme.primaryTealSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'النقد الحالي بالدرج: ${_fmt.format(s.cashInDrawer)} ر.ي\nسيتم تصفير الدرج إلى 0 ر.ي وتوريد المبلغ للخزنة دون التأثير على إجمالي المبيعات أو صافي الأرباح.',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, height: 1.45),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'البيان / سبب التصفير',
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: OwnerTheme.dangerRed,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.check_circle_outline, size: 18),
              label: const Text('تأكيد تصفير الدرج'),
            ),
          ],
        ),
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (confirmed != true || !mounted) return;

    setState(() => _zeroingDrawer = true);
    final ok = await OwnerApiService.sendRemoteCommand(
      cfg: widget.config,
      commandType: 'zero_cash_drawer',
      payload: {
        'reason': reason.isEmpty ? 'تصفير الدرج وتوريد للخزنة' : reason,
      },
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'تم إرسال أمر تصفير درج الصيدلية للنظام بنجاح — جارٍ تحديث الرصيد...'
              : 'تعذر إرسال الأمر للسحابة، تحقق من الاتصال بالإنترنت.',
        ),
        backgroundColor: ok ? OwnerTheme.successGreen : OwnerTheme.dangerRed,
      ),
    );
    if (ok) {
      await Future.delayed(const Duration(seconds: 3));
      await _loadData(silent: true);
    }
    if (mounted) setState(() => _zeroingDrawer = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    final cat = _catalogStats;

    return Scaffold(
      backgroundColor: OwnerTheme.lightBg,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.config.pharmacyName),
            Text(
              'صيدلية #${widget.config.pharmacyId} • فرع #${widget.config.branchId}',
              style: const TextStyle(fontSize: 11, color: OwnerTheme.textMuted),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'المساعد الذكي (AI)',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => OwnerAiAssistantScreen(config: widget.config)),
              );
            },
            icon: const Icon(Icons.auto_awesome_rounded, color: OwnerTheme.primaryTeal),
          ),
          IconButton(
            tooltip: 'مركز الرسائل والواتساب وSMS',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => OwnerMessagingCenterScreen(config: widget.config)),
              );
            },
            icon: const Icon(Icons.mark_chat_unread_outlined),
          ),
          IconButton(
            tooltip: 'مزامنة فورية مع النظام',
            onPressed: _syncingNow ? null : _requestDesktopSync,
            icon: _syncingNow
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded),
          ),
          IconButton(
            tooltip: 'الدردشة مع الكاشير',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => LiveChatScreen(config: widget.config)),
              );
            },
            icon: const Icon(Icons.chat_bubble_outline_rounded),
          ),
          IconButton(
            tooltip: 'الاستشارات والروشتات',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => TelePharmacyTab(config: widget.config)),
              );
            },
            icon: const Icon(Icons.medical_information_outlined),
          ),
        ],
      ),
      body: _loading && s == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadData,
              child: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  _buildConnectionBanner(s),
                  const SizedBox(height: 10),
                  ScopeFilterBar(
                    config: widget.config,
                    onScopeChanged: () => _loadData(),
                  ),
                  const SizedBox(height: 12),
                  if (s != null) ...[
                    if (s.alertBatches.isNotEmpty || s.expiringSoonCount > 0) ...[
                      _buildUrgentExpiryBanner(s),
                      const SizedBox(height: 10),
                    ],
                    _buildShiftDrawerBanner(s),
                    const SizedBox(height: 12),
                    _buildKpiGrid(s, cat),
                    const SizedBox(height: 14),
                    _buildQuickAlertsRow(s),
                    const SizedBox(height: 16),
                    _buildRecentSalesTable(s),
                    const SizedBox(height: 16),
                    if (s.alertBatches.isNotEmpty) _buildExpiringBatchesTable(s),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _buildConnectionBanner(DashboardSummary? s) {
    return ValueListenableBuilder<bool>(
      valueListenable: OwnerApiService.isCloudOnline,
      builder: (_, online, __) {
        final cached = s?.isFromCache ?? false;
        final color = (online && !cached) ? OwnerTheme.successGreen : OwnerTheme.accentAmber;
        final text = (online && !cached)
            ? 'متصل بالسحابة — البيانات متزامنة مع النظام المكتبي'
            : 'وضع العمل بالبيانات المحفوظة (الإنترنت ضعيف أو السيرفر غير متصل)';
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: color.withOpacity(0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withOpacity(0.28)),
          ),
          child: Row(
            children: [
              Icon(
                (online && !cached) ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
                size: 18,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildUrgentExpiryBanner(DashboardSummary s) {
    final expiredCount = s.alertBatches.where((b) => b.isExpired).length;
    final soonCount = s.alertBatches.where((b) => !b.isExpired).length;
    final totalUrgent = s.alertBatches.isNotEmpty ? s.alertBatches.length : s.expiringSoonCount;
    final hasExpired = expiredCount > 0;
    final bannerColor = hasExpired ? OwnerTheme.dangerRed : OwnerTheme.accentAmber;

    return InkWell(
      onTap: () => widget.onSwitchTab(1),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: bannerColor.withOpacity(0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: bannerColor.withOpacity(0.45)),
        ),
        child: Row(
          children: [
            Icon(
              hasExpired ? Icons.error_outline_rounded : Icons.warning_amber_rounded,
              color: bannerColor,
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hasExpired
                        ? 'تنبيه عاجل: يوجد $expiredCount دفعة منتهية الصلاحية!'
                        : 'تنبيه صلاحية: يوجد $totalUrgent صنف/دفعة قريبة الانتهاء',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: bannerColor,
                    ),
                  ),
                  if (soonCount > 0 || hasExpired)
                    Text(
                      'منتهي: $expiredCount • قريب الانتهاء (≤ 90 يوم): $soonCount — اضغط للمراجعة والارتجاع',
                      style: const TextStyle(fontSize: 11, color: OwnerTheme.textSecondary),
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_left_rounded, color: bannerColor),
          ],
        ),
      ),
    );
  }

  Widget _buildShiftDrawerBanner(DashboardSummary s) {
    final sh = s.activeShift;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: OwnerTheme.cardDecoration(),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: OwnerTheme.primaryTealSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.point_of_sale_outlined, color: OwnerTheme.primaryTeal),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sh == null || sh.isClosed
                          ? 'صندوق الصيدلية (الدرج الحالي)'
                          : 'الوردية #${sh.shiftNumber} • ${sh.cashierName}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'نقدي: ${_fmt.format(s.cashInDrawer)} ر.ي  •  محفظة: ${_fmt.format(s.walletSalesToday)}  •  آجل: ${_fmt.format(s.creditSalesToday)}',
                      style: const TextStyle(fontSize: 11.5, color: OwnerTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              Text(
                '${_fmt.format(s.cashInDrawer)}\nر.ي',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                  color: OwnerTheme.primaryTeal,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _zeroingDrawer ? null : () => _confirmRemoteZeroDrawer(s),
                  icon: _zeroingDrawer
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cleaning_services_rounded, size: 16),
                  label: const Text(
                    'تصفير الدرج (توريد للخزنة)',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: OwnerTheme.dangerRed,
                    side: BorderSide(color: OwnerTheme.dangerRed.withOpacity(0.45)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildKpiGrid(DashboardSummary s, CatalogStats? cat) {
    final cards = [
      (
        'مبيعات اليوم (${s.todayInvoicesCount})',
        '${_fmt.format(s.todaySales)} ر.ي',
        Icons.trending_up_rounded,
        OwnerTheme.primaryTeal,
        () => widget.onSwitchTab(2),
      ),
      (
        'مشتريات اليوم',
        '${_fmt.format(s.todayPurchases)} ر.ي',
        Icons.shopping_bag_outlined,
        OwnerTheme.accentBlue,
        () => widget.onSwitchTab(2),
      ),
      (
        'مرتجعات اليوم',
        '${_fmt.format(s.todayReturns)} ر.ي',
        Icons.assignment_return_outlined,
        OwnerTheme.accentAmber,
        () => widget.onSwitchTab(2),
      ),
      (
        'مصاريف اليوم',
        '${_fmt.format(s.todayExpenses)} ر.ي',
        Icons.payments_outlined,
        OwnerTheme.dangerRed,
        () => widget.onSwitchTab(2),
      ),
      (
        'ديون للموردين',
        '${_fmt.format(s.totalSupplierDebt)} ر.ي',
        Icons.local_shipping_outlined,
        const Color(0xFF7C3AED),
        () => widget.onSwitchTab(4),
      ),
      (
        'ديون على العملاء',
        '${_fmt.format(s.totalCustomerDebt)} ر.ي',
        Icons.people_outline_rounded,
        const Color(0xFF0284C7),
        () => widget.onSwitchTab(4),
      ),
      (
        'دليل الأدوية المدمج',
        '${_fmt.format(cat?.medicinesCount ?? 33558)} صنف',
        Icons.medication_outlined,
        OwnerTheme.primaryTeal,
        () => widget.onSwitchTab(1),
      ),
      (
        'صافي ربح آخر إغلاق',
        '${_fmt.format(s.lastClosingProfit)} ر.ي',
        Icons.account_balance_wallet_outlined,
        OwnerTheme.successGreen,
        () => widget.onSwitchTab(2),
      ),
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: cards.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.85,
      ),
      itemBuilder: (_, i) {
        final c = cards[i];
        return InkWell(
          onTap: c.$5,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: OwnerTheme.cardDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(c.$3, size: 18, color: c.$4),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        c.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: OwnerTheme.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  c.$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: c.$4,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildQuickAlertsRow(DashboardSummary s) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _alertChip(
          icon: Icons.warning_amber_rounded,
          label: 'قريبة الانتهاء: ${s.expiringSoonCount}',
          color: OwnerTheme.accentAmber,
          onTap: () => widget.onSwitchTab(1),
        ),
        _alertChip(
          icon: Icons.inventory_outlined,
          label: 'نواقص المخزون: ${s.lowStockCount}',
          color: OwnerTheme.dangerRed,
          onTap: () => widget.onSwitchTab(1),
        ),
        _alertChip(
          icon: Icons.medical_services_outlined,
          label: 'روشتات معلقة: ${s.pendingConsultationsCount}',
          color: OwnerTheme.primaryTeal,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => TelePharmacyTab(config: widget.config)),
          ),
        ),
        _alertChip(
          icon: Icons.add_alert_outlined,
          label: 'طلبات نواقص العملاء: ${s.unreadWantedCount}',
          color: OwnerTheme.accentBlue,
          onTap: () => widget.onSwitchTab(1),
        ),
      ],
    );
  }

  Widget _alertChip({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return ActionChip(
      onPressed: onTap,
      avatar: Icon(icon, size: 16, color: color),
      label: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
      backgroundColor: color.withOpacity(0.08),
      side: BorderSide(color: color.withOpacity(0.25)),
    );
  }

  Widget _buildRecentSalesTable(DashboardSummary s) {
    return Container(
      decoration: OwnerTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'أحدث فواتير المبيعات المباشرة',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                ),
                TextButton(
                  onPressed: () => widget.onSwitchTab(2),
                  child: const Text('عرض كل الفواتير'),
                ),
              ],
            ),
          ),
          if (s.recentSales.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(
                child: Text(
                  'لا توجد فواتير مبيعات متزامنة بعد',
                  style: TextStyle(color: OwnerTheme.textMuted, fontSize: 12),
                ),
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 18,
                horizontalMargin: 14,
                columns: const [
                  DataColumn(label: Text('رقم الفاتورة')),
                  DataColumn(label: Text('العميل')),
                  DataColumn(label: Text('الدفع')),
                  DataColumn(label: Text('الأصناف')),
                  DataColumn(label: Text('الإجمالي')),
                  DataColumn(label: Text('الوقت')),
                ],
                rows: s.recentSales.take(10).map((sale) {
                  return DataRow(
                    cells: [
                      DataCell(Text(sale.invoiceNumber, style: const TextStyle(fontWeight: FontWeight.w700))),
                      DataCell(Text(sale.customerName)),
                      DataCell(Text(sale.paymentMethod)),
                      DataCell(Text('${sale.itemsCount}')),
                      DataCell(Text('${_fmt.format(sale.totalAmount)} ر.ي', style: const TextStyle(color: OwnerTheme.primaryTeal, fontWeight: FontWeight.w700))),
                      DataCell(Text(DateFormat('MM/dd HH:mm').format(sale.createdAt))),
                    ],
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildExpiringBatchesTable(DashboardSummary s) {
    return Container(
      decoration: OwnerTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(14, 12, 14, 8),
            child: Text(
              'دفعات الصلاحية المنتهية أو القريبة (خلال 90 يوم)',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 14,
              columns: const [
                DataColumn(label: Text('الدواء')),
                DataColumn(label: Text('رقم التشغيلة')),
                DataColumn(label: Text('الرصيد')),
                DataColumn(label: Text('الانتهاء')),
                DataColumn(label: Text('الحالة')),
              ],
              rows: s.alertBatches.take(10).map((b) {
                final expired = b.isExpired;
                return DataRow(
                  cells: [
                    DataCell(Text(b.medicineName, style: const TextStyle(fontWeight: FontWeight.w600))),
                    DataCell(Text(b.batchNumber)),
                    DataCell(Text('${b.quantity}')),
                    DataCell(Text(DateFormat('yyyy-MM-dd').format(b.expiryDate))),
                    DataCell(
                      Text(
                        expired ? 'منتهي' : 'متبقي ${b.daysUntilExpiry} ي',
                        style: TextStyle(
                          color: expired ? OwnerTheme.dangerRed : OwnerTheme.accentAmber,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}
