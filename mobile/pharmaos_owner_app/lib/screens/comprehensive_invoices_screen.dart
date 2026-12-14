// شاشة الفواتير والمالية الشاملة (المبيعات، المشتريات، المرتجعات، المصاريف، إغلاق اليوميات)
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';
import '../widgets/scope_filter_bar.dart';
import 'remote_purchases_screen.dart';

class ComprehensiveInvoicesScreen extends StatefulWidget {
  final OwnerConfig config;

  const ComprehensiveInvoicesScreen({super.key, required this.config});

  @override
  State<ComprehensiveInvoicesScreen> createState() =>
      _ComprehensiveInvoicesScreenState();
}

class _ComprehensiveInvoicesScreenState
    extends State<ComprehensiveInvoicesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _searchCtrl = TextEditingController();
  final _fmt = NumberFormat('#,##0.##', 'en');

  bool _loading = true;
  Timer? _liveRefreshTimer;
  List<CloudSale> _sales = [];
  List<CloudPurchase> _purchases = [];
  List<CloudReturn> _returns = [];
  List<CloudExpense> _expenses = [];
  List<CloudDayClosing> _closings = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _loadAll();
    _liveRefreshTimer = Timer.periodic(
      const Duration(seconds: 12),
      (_) => _loadAll(silent: true),
    );
  }

  @override
  void dispose() {
    _liveRefreshTimer?.cancel();
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final results = await Future.wait([
        OwnerApiService.fetchSales(widget.config, limit: 250),
        OwnerApiService.fetchPurchases(widget.config, limit: 180),
        OwnerApiService.fetchReturns(widget.config, limit: 150),
        OwnerApiService.fetchExpenses(widget.config, limit: 150),
        OwnerApiService.fetchDayClosings(widget.config, limit: 60),
      ]);
      if (!mounted) return;
      setState(() {
        _sales = (results[0] as ({List<CloudSale> items, bool fromCache})).items;
        _purchases = results[1] as List<CloudPurchase>;
        _returns = results[2] as List<CloudReturn>;
        _expenses = results[3] as List<CloudExpense>;
        _closings = results[4] as List<CloudDayClosing>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showSaleDetails(CloudSale sale) async {
    final items = await OwnerApiService.fetchSaleItems(widget.config, sale.id);
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: OwnerTheme.cardBg,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          builder: (_, sc) => Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'تفاصيل فاتورة مبيعات: ${sale.invoiceNumber}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(
                  'العميل: ${sale.customerName}  •  الكاشير: ${sale.cashierName}  •  الدفع: ${sale.paymentMethod}',
                  style: const TextStyle(fontSize: 12, color: OwnerTheme.textSecondary),
                ),
                Text(
                  'الإجمالي: ${_fmt.format(sale.totalAmount)} ر.ي  •  الخصم: ${_fmt.format(sale.discount)} ر.ي',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: OwnerTheme.primaryTeal),
                ),
                const Divider(height: 18),
                Expanded(
                  child: items.isEmpty
                      ? const Center(child: Text('لا توجد بنود تفصيلية متزامنة لهذه الفاتورة بعد'))
                      : ListView(
                          controller: sc,
                          children: [
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: DataTable(
                                columns: const [
                                  DataColumn(label: Text('الصنف')),
                                  DataColumn(label: Text('الوحدة')),
                                  DataColumn(label: Text('الكمية')),
                                  DataColumn(label: Text('السعر')),
                                  DataColumn(label: Text('الإجمالي')),
                                ],
                                rows: items
                                    .map((it) => DataRow(cells: [
                                          DataCell(Text(it.medicineName, style: const TextStyle(fontWeight: FontWeight.w600))),
                                          DataCell(Text(it.unit)),
                                          DataCell(Text('${it.quantity}')),
                                          DataCell(Text('${_fmt.format(it.unitPrice)} ر.ي')),
                                          DataCell(Text('${_fmt.format(it.totalPrice)} ر.ي')),
                                        ]))
                                    .toList(),
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showPurchaseDetails(CloudPurchase p) async {
    final items = await OwnerApiService.fetchPurchaseItems(widget.config, p.purchaseNumber);
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: OwnerTheme.cardBg,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          builder: (_, sc) => Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'تفاصيل فاتورة شراء: ${p.purchaseNumber}',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
                Text(
                  'المورد: ${p.supplierName}  •  مرجع المورد: ${p.supplierInvoiceRef}',
                  style: const TextStyle(fontSize: 12, color: OwnerTheme.textSecondary),
                ),
                Text(
                  'الإجمالي: ${_fmt.format(p.totalAmount)}  •  المدفوع: ${_fmt.format(p.paidAmount)}  •  المتبقي: ${_fmt.format(p.remainingAmount)} ر.ي',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: OwnerTheme.accentBlue),
                ),
                const Divider(height: 18),
                Expanded(
                  child: items.isEmpty
                      ? const Center(child: Text('لا توجد بنود تفصيلية متزامنة لهذه الفاتورة بعد'))
                      : ListView(
                          controller: sc,
                          children: [
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: DataTable(
                                columns: const [
                                  DataColumn(label: Text('الصنف')),
                                  DataColumn(label: Text('التشغيلة')),
                                  DataColumn(label: Text('الانتهاء')),
                                  DataColumn(label: Text('الكمية')),
                                  DataColumn(label: Text('سعر التكلفة')),
                                  DataColumn(label: Text('سعر البيع')),
                                  DataColumn(label: Text('الإجمالي')),
                                ],
                                rows: items
                                    .map((it) => DataRow(cells: [
                                          DataCell(Text(it.medicineName, style: const TextStyle(fontWeight: FontWeight.w600))),
                                          DataCell(Text(it.batchNumber)),
                                          DataCell(Text(it.expiryDate)),
                                          DataCell(Text('${it.quantity}')),
                                          DataCell(Text('${_fmt.format(it.unitCost)}')),
                                          DataCell(Text('${_fmt.format(it.sellingPrice)}')),
                                          DataCell(Text('${_fmt.format(it.totalCost)} ر.ي')),
                                        ]))
                                    .toList(),
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OwnerTheme.lightBg,
      appBar: AppBar(
        title: const Text('الفواتير والحركة المالية'),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => RemotePurchasesScreen(config: widget.config),
                ),
              );
              _loadAll();
            },
            icon: const Icon(Icons.add_circle_outline, size: 18),
            label: const Text('إضافة مشتريات'),
          ),
          IconButton(
            tooltip: 'تحديث',
            onPressed: _loadAll,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          labelColor: OwnerTheme.primaryTeal,
          unselectedLabelColor: OwnerTheme.textSecondary,
          indicatorColor: OwnerTheme.primaryTeal,
          tabs: [
            Tab(text: 'المبيعات (${_sales.length})'),
            Tab(text: 'المشتريات (${_purchases.length})'),
            Tab(text: 'المرتجعات (${_returns.length})'),
            Tab(text: 'المصاريف (${_expenses.length})'),
            Tab(text: 'إغلاق اليوميات (${_closings.length})'),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: ScopeFilterBar(
              config: widget.config,
              onScopeChanged: () => _loadAll(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'ابحث برقم الفاتورة، العميل، المورد، الصنف، أو التاريخ...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () => setState(() => _searchCtrl.clear()),
                      )
                    : null,
              ),
            ),
          ),
          Expanded(
            child: _loading && _sales.isEmpty && _purchases.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildSalesTable(),
                      _buildPurchasesTable(),
                      _buildReturnsTable(),
                      _buildExpensesTable(),
                      _buildClosingsTable(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSalesTable() {
    final q = _searchCtrl.text.trim().toLowerCase();
    final rows = _sales.where((s) {
      if (q.isEmpty) return true;
      return s.invoiceNumber.toLowerCase().contains(q) ||
          s.customerName.toLowerCase().contains(q) ||
          s.cashierName.toLowerCase().contains(q) ||
          s.paymentMethod.toLowerCase().contains(q);
    }).toList();

    if (rows.isEmpty) {
      return const Center(child: Text('لا توجد فواتير مبيعات', style: TextStyle(color: OwnerTheme.textMuted)));
    }

    return Container(
      margin: const EdgeInsets.all(10),
      decoration: OwnerTheme.cardDecoration(),
      child: Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 12,
              columns: const [
                DataColumn(label: Text('رقم الفاتورة')),
                DataColumn(label: Text('التاريخ والوقت')),
                DataColumn(label: Text('العميل')),
                DataColumn(label: Text('الكاشير')),
                DataColumn(label: Text('الدفع')),
                DataColumn(label: Text('الأصناف')),
                DataColumn(label: Text('الخصم')),
                DataColumn(label: Text('الإجمالي')),
                DataColumn(label: Text('التفاصيل')),
              ],
              rows: rows.map((s) {
                return DataRow(
                  onSelectChanged: (_) => _showSaleDetails(s),
                  cells: [
                    DataCell(Text(s.invoiceNumber, style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(Text(DateFormat('yyyy/MM/dd HH:mm').format(s.createdAt))),
                    DataCell(Text(s.customerName)),
                    DataCell(Text(s.cashierName)),
                    DataCell(Text(s.paymentMethod)),
                    DataCell(Text('${s.itemsCount}')),
                    DataCell(Text('${_fmt.format(s.discount)} ر.ي')),
                    DataCell(Text('${_fmt.format(s.totalAmount)} ر.ي', style: const TextStyle(color: OwnerTheme.primaryTeal, fontWeight: FontWeight.w700))),
                    DataCell(
                      IconButton(
                        icon: const Icon(Icons.list_alt_rounded, color: OwnerTheme.primaryTeal, size: 19),
                        onPressed: () => _showSaleDetails(s),
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPurchasesTable() {
    final q = _searchCtrl.text.trim().toLowerCase();
    final rows = _purchases.where((p) {
      if (q.isEmpty) return true;
      return p.purchaseNumber.toLowerCase().contains(q) ||
          p.supplierName.toLowerCase().contains(q) ||
          p.supplierInvoiceRef.toLowerCase().contains(q);
    }).toList();

    if (rows.isEmpty) {
      return const Center(child: Text('لا توجد فواتير شراء', style: TextStyle(color: OwnerTheme.textMuted)));
    }

    return Container(
      margin: const EdgeInsets.all(10),
      decoration: OwnerTheme.cardDecoration(),
      child: Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 12,
              columns: const [
                DataColumn(label: Text('رقم الفاتورة')),
                DataColumn(label: Text('التاريخ')),
                DataColumn(label: Text('المورد')),
                DataColumn(label: Text('مرجع المورد')),
                DataColumn(label: Text('الأصناف')),
                DataColumn(label: Text('الإجمالي')),
                DataColumn(label: Text('المدفوع')),
                DataColumn(label: Text('المتبقي')),
                DataColumn(label: Text('التفاصيل')),
              ],
              rows: rows.map((p) {
                return DataRow(
                  onSelectChanged: (_) => _showPurchaseDetails(p),
                  cells: [
                    DataCell(Text(p.purchaseNumber, style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(Text(DateFormat('yyyy/MM/dd HH:mm').format(p.createdAt))),
                    DataCell(Text(p.supplierName)),
                    DataCell(Text(p.supplierInvoiceRef)),
                    DataCell(Text('${p.itemsCount}')),
                    DataCell(Text('${_fmt.format(p.totalAmount)} ر.ي')),
                    DataCell(Text('${_fmt.format(p.paidAmount)} ر.ي', style: const TextStyle(color: OwnerTheme.successGreen))),
                    DataCell(
                      Text(
                        '${_fmt.format(p.remainingAmount)} ر.ي',
                        style: TextStyle(
                          color: p.remainingAmount > 0 ? OwnerTheme.dangerRed : OwnerTheme.textSecondary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    DataCell(
                      IconButton(
                        icon: const Icon(Icons.list_alt_rounded, color: OwnerTheme.accentBlue, size: 19),
                        onPressed: () => _showPurchaseDetails(p),
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReturnsTable() {
    final q = _searchCtrl.text.trim().toLowerCase();
    final rows = _returns.where((r) {
      if (q.isEmpty) return true;
      return r.medicineName.toLowerCase().contains(q) ||
          r.referenceNumber.toLowerCase().contains(q) ||
          r.customerOrSupplier.toLowerCase().contains(q);
    }).toList();

    if (rows.isEmpty) {
      return const Center(child: Text('لا توجد مرتجعات مسجلة', style: TextStyle(color: OwnerTheme.textMuted)));
    }

    return Container(
      margin: const EdgeInsets.all(10),
      decoration: OwnerTheme.cardDecoration(),
      child: Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 12,
              columns: const [
                DataColumn(label: Text('نوع المرتجع')),
                DataColumn(label: Text('المرجع')),
                DataColumn(label: Text('الطرف')),
                DataColumn(label: Text('الدواء')),
                DataColumn(label: Text('الكمية')),
                DataColumn(label: Text('القيمة')),
                DataColumn(label: Text('التسوية')),
                DataColumn(label: Text('السبب')),
                DataColumn(label: Text('التاريخ')),
              ],
              rows: rows.map((r) {
                return DataRow(
                  cells: [
                    DataCell(Text(r.returnType, style: const TextStyle(fontWeight: FontWeight.w700, color: OwnerTheme.accentAmber))),
                    DataCell(Text(r.referenceNumber)),
                    DataCell(Text(r.customerOrSupplier)),
                    DataCell(Text(r.medicineName)),
                    DataCell(Text('${r.quantity}')),
                    DataCell(Text('${_fmt.format(r.totalAmount)} ر.ي', style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(Text(r.paymentMethod)),
                    DataCell(Text(r.reason.isEmpty ? '-' : r.reason)),
                    DataCell(Text(DateFormat('yyyy/MM/dd HH:mm').format(r.createdAt))),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpensesTable() {
    final q = _searchCtrl.text.trim().toLowerCase();
    final rows = _expenses.where((e) {
      if (q.isEmpty) return true;
      return e.title.toLowerCase().contains(q) ||
          e.category.toLowerCase().contains(q);
    }).toList();

    if (rows.isEmpty) {
      return const Center(child: Text('لا توجد مصاريف متزامنة', style: TextStyle(color: OwnerTheme.textMuted)));
    }

    return Container(
      margin: const EdgeInsets.all(10),
      decoration: OwnerTheme.cardDecoration(),
      child: Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 12,
              columns: const [
                DataColumn(label: Text('البيان')),
                DataColumn(label: Text('التصنيف')),
                DataColumn(label: Text('المبلغ')),
                DataColumn(label: Text('طريقة الصرف')),
                DataColumn(label: Text('ملاحظات')),
                DataColumn(label: Text('التاريخ')),
              ],
              rows: rows.map((e) {
                return DataRow(
                  cells: [
                    DataCell(Text(e.title, style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(Text(e.category)),
                    DataCell(Text('${_fmt.format(e.amount)} ر.ي', style: const TextStyle(color: OwnerTheme.dangerRed, fontWeight: FontWeight.w700))),
                    DataCell(Text(e.paymentMethod)),
                    DataCell(Text(e.notes.isEmpty ? '-' : e.notes)),
                    DataCell(Text(DateFormat('yyyy/MM/dd HH:mm').format(e.createdAt))),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildClosingsTable() {
    if (_closings.isEmpty) {
      return const Center(child: Text('لا توجد تقارير إغلاق يومية متزامنة', style: TextStyle(color: OwnerTheme.textMuted)));
    }

    return Container(
      margin: const EdgeInsets.all(10),
      decoration: OwnerTheme.cardDecoration(),
      child: Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 12,
              columns: const [
                DataColumn(label: Text('تاريخ الإغلاق')),
                DataColumn(label: Text('المبيعات')),
                DataColumn(label: Text('المرتجعات')),
                DataColumn(label: Text('المصاريف')),
                DataColumn(label: Text('سداد الموردين')),
                DataColumn(label: Text('التكلفة COGS')),
                DataColumn(label: Text('صافي الربح')),
                DataColumn(label: Text('النقدية بالدرج')),
                DataColumn(label: Text('المستخدم')),
              ],
              rows: _closings.map((c) {
                return DataRow(
                  cells: [
                    DataCell(Text(c.closingDate.length >= 16 ? c.closingDate.substring(0, 16) : c.closingDate, style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(Text('${_fmt.format(c.totalSales)}')),
                    DataCell(Text('${_fmt.format(c.totalReturns)}')),
                    DataCell(Text('${_fmt.format(c.totalExpenses)}')),
                    DataCell(Text('${_fmt.format(c.totalVendorPayments)}')),
                    DataCell(Text('${_fmt.format(c.costOfGoodsSold)}')),
                    DataCell(
                      Text(
                        '${_fmt.format(c.netProfit)} ر.ي',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: c.netProfit >= 0 ? OwnerTheme.successGreen : OwnerTheme.dangerRed,
                        ),
                      ),
                    ),
                    DataCell(Text('${_fmt.format(c.cashInDrawer)} ر.ي')),
                    DataCell(Text(c.closingUser)),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }
}
