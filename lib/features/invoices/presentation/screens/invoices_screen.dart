// شاشة الفواتير الشاملة (جميع الفواتير، المبيعات، المشتريات، المرتجعات، المصاريف، والفواتير القديمة وسندات تسديدها)
// بحث متقدم وخارق: باسم الفاتورة، رقم الفاتورة، اسم العلاج، المبلغ، اسم الشركة، اسم المورد/العميل، والتاريخ
// متزامنة لحظياً عبر AppRefreshBus مع الحساب الموحّد والديون والصندوق

import 'package:drift/drift.dart' as drift;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/widgets/original_document_viewer_dialog.dart';
import '../../../../core/widgets/section_help_button.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../customers/presentation/screens/customer_details_screen.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../../opening_balances/presentation/widgets/party_quick_action_dialogs.dart';
import '../../../returns/presentation/screens/returns_screen.dart';
import '../../../supplier_returns/presentation/screens/supplier_returns_screen.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/presentation/screens/supplier_profile_screen.dart';
import '../../domain/entities/invoice_entity.dart';
import '../providers/invoices_provider.dart';
import 'invoice_details_screen.dart';

class _SettlementVoucherEntry {
  final int id;
  final String voucherNo;
  final String partyType; // 'supplier' | 'customer'
  final int partyId;
  final String partyName;
  final double amount;
  final String paymentMethod;
  final String notes;
  final DateTime date;

  const _SettlementVoucherEntry({
    required this.id,
    required this.voucherNo,
    required this.partyType,
    required this.partyId,
    required this.partyName,
    required this.amount,
    required this.paymentMethod,
    required this.notes,
    required this.date,
  });
}

class InvoicesScreen extends ConsumerStatefulWidget {
  final int initialTabIndex;
  const InvoicesScreen({super.key, this.initialTabIndex = 0});

  @override
  ConsumerState<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends ConsumerState<InvoicesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _searchController = TextEditingController();
  final _fmt = NumberFormat('#,##0.##', 'en');

  // بيانات تبويب «الفواتير القديمة وسندات تسديدها» الحقيقية من قاعدة البيانات
  bool _loadingLegacy = true;
  String _legacyFilter = 'all'; // all | supplier | customer | vouchers
  List<LegacyBalanceEntity> _legacyInvoices = [];
  Map<String, PartyDebtSummaryEntity> _partySummaryByKey = {};
  List<_SettlementVoucherEntry> _settlementVouchers = [];

  void _onBusRefresh() {
    if (!mounted) return;
    ref.read(invoicesProvider.notifier).loadInvoices();
    _loadLegacyTabData();
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 6,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 5),
    );
    AppRefreshBus.version.addListener(_onBusRefresh);
    _loadLegacyTabData();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadLegacyTabData() async {
    try {
      final repo = sl<OpeningBalancesRepository>();
      final db = sl<AppDatabase>();
      final supLegacy = await repo.getLegacyBalances(partyType: 'supplier');
      final custLegacy = await repo.getLegacyBalances(partyType: 'customer');
      final supSummaries = await repo.getPartyDebtSummaries(partyType: 'supplier');
      final custSummaries = await repo.getPartyDebtSummaries(partyType: 'customer');

      final summaryMap = <String, PartyDebtSummaryEntity>{};
      for (final s in supSummaries) {
        summaryMap['supplier_${s.partyId}'] = s;
      }
      for (final c in custSummaries) {
        summaryMap['customer_${c.partyId}'] = c;
      }

      // جلب كافة سندات الصرف للموردين وسندات القبض من العملاء المسجلة فعلياً
      final suppliers = await db.select(db.suppliers).get();
      final supNames = {for (final s in suppliers) s.id: s.name};
      final customers = await db.select(db.customers).get();
      final custNames = {for (final c in customers) c.id: c.name};

      final vPays = await (db.select(db.vendorPayments)
            ..orderBy([(v) => drift.OrderingTerm.desc(v.createdAt)]))
          .get();
      final cPays = await (db.select(db.customerPayments)
            ..orderBy([(c) => drift.OrderingTerm.desc(c.createdAt)]))
          .get();

      final vouchers = <_SettlementVoucherEntry>[
        for (final v in vPays)
          _SettlementVoucherEntry(
            id: v.id,
            voucherNo: 'PAY-SUP-${v.id}',
            partyType: 'supplier',
            partyId: v.supplierId,
            partyName: supNames[v.supplierId] ?? 'مورد #${v.supplierId}',
            amount: v.amount,
            paymentMethod: v.paymentMethod,
            notes: v.notes ?? 'سند صرف تسديد دين للمورد',
            date: v.createdAt,
          ),
        for (final c in cPays)
          _SettlementVoucherEntry(
            id: c.id,
            voucherNo: 'REC-CUS-${c.id}',
            partyType: 'customer',
            partyId: c.customerId,
            partyName: custNames[c.customerId] ?? 'عميل #${c.customerId}',
            amount: c.amount,
            paymentMethod: c.paymentMethod,
            notes: c.notes ?? 'سند قبض تحصيل دين من العميل',
            date: c.createdAt,
          ),
      ]..sort((a, b) => b.date.compareTo(a.date));

      final combinedLegacy = [...supLegacy, ...custLegacy]
        ..sort((a, b) => b.docDate.compareTo(a.docDate));

      if (!mounted) return;
      setState(() {
        _legacyInvoices = combinedLegacy;
        _partySummaryByKey = summaryMap;
        _settlementVouchers = vouchers;
        _loadingLegacy = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingLegacy = false);
    }
  }

  Future<void> _openUnifiedProfile({
    required String partyType,
    required int partyId,
    required String partyName,
  }) async {
    if (partyType == 'supplier') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SupplierProfileScreen(
            supplier: SupplierEntity(
              id: partyId,
              name: partyName,
              contactInfo: null,
              notes: null,
            ),
          ),
        ),
      );
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CustomerDetailsScreen(customerId: partyId),
        ),
      );
    }
    if (mounted) {
      await _loadLegacyTabData();
      ref.read(invoicesProvider.notifier).loadInvoices();
    }
  }

  Future<void> _settleFromOldInvoice(LegacyBalanceEntity inv) async {
    final summary = _partySummaryByKey['${inv.partyType}_${inv.partyId}'];
    final remaining = summary?.remainingBalance ?? 0.0;
    if (remaining <= 0.01) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF059669),
          content: Text(
            'حساب ${inv.partyName} مسدّد بالكامل بالفعل (المتبقي 0 ر.ي) — لا يمكن تسجيل تسديد إضافي.',
          ),
        ),
      );
      return;
    }
    final userId = ref.read(authNotifierProvider).user?.id ?? 1;
    final receipt = await showSettlePartyDebtDialog(
      context,
      partyType: inv.partyType,
      partyId: inv.partyId,
      partyName: inv.partyName,
      currentBalance: remaining,
      initialRef: inv.invoiceNumber,
      userId: userId,
    );
    if (receipt != null && mounted) {
      await _loadLegacyTabData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF059669),
          content: Text(
            'تم تسجيل ${receipt.voucherNumber} بمبلغ ${_fmt.format(receipt.paidAmount)} ر.ي وتخصيمه فورياً — الرصيد المتبقي الآن: ${_fmt.format(receipt.newRemainingBalance)} ر.ي ✓',
          ),
        ),
      );
    }
  }

  Future<void> _pickDateRange(
      BuildContext context, WidgetRef ref, InvoicesState state) async {
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: state.fromDate != null && state.toDate != null
          ? DateTimeRange(start: state.fromDate!, end: state.toDate!)
          : null,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );

    if (picked != null) {
      ref.read(invoicesProvider.notifier).setDateRange(picked.start, picked.end);
    }
  }

  Widget _buildInvoiceCard(InvoiceEntity inv) {
    final hasCustomName = inv.invoiceName != null && inv.invoiceName!.isNotEmpty;

    Color primaryColor;
    Color bgColor;
    IconData iconData;
    String typeLabel;

    if (inv.isCustomerReturn) {
      primaryColor = Colors.orange.shade800;
      bgColor = Colors.orange.shade50;
      iconData = Icons.assignment_return;
      typeLabel = 'مرتجع مبيعات';
    } else if (inv.isVendorReturn) {
      primaryColor = Colors.purple.shade800;
      bgColor = Colors.purple.shade50;
      iconData = Icons.assignment_return_outlined;
      typeLabel = 'مرتجع مشتريات';
    } else if (inv.isExpense) {
      primaryColor = Colors.brown.shade700;
      bgColor = Colors.brown.shade50;
      iconData = Icons.money_off_outlined;
      typeLabel = 'سند صرف مصروف';
    } else if (inv.isSale) {
      primaryColor = Colors.green.shade700;
      bgColor = Colors.green.shade50;
      iconData = Icons.point_of_sale;
      typeLabel = inv.paymentMethod == 'آجل' ? 'بيع آجل' : 'بيع نقدي';
    } else {
      primaryColor = Colors.blue.shade700;
      bgColor = Colors.blue.shade50;
      iconData = Icons.shopping_bag_outlined;
      typeLabel = 'مشتريات';
    }

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => InvoiceDetailsScreen(
                invoiceId: inv.id,
                invoice: inv,
                invoiceNumber: inv.invoiceNumber,
                invoiceType: inv.type,
              ),
            ),
          );
        },
        contentPadding: const EdgeInsets.all(12),
        leading: CircleAvatar(
          backgroundColor: bgColor,
          child: Icon(iconData, color: primaryColor),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                hasCustomName ? inv.invoiceName! : inv.invoiceNumber,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: primaryColor.withValues(alpha: 0.3)),
              ),
              child: Text(
                typeLabel,
                style: TextStyle(
                    fontSize: 11, fontWeight: FontWeight.bold, color: primaryColor),
              ),
            ),
            if (inv.status != null && inv.status != 'completed') ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: inv.status == 'returned'
                      ? Colors.red.shade50
                      : Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  inv.status == 'returned' ? 'مرتجع بالكامل' : 'مرتجع جزئي',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: inv.status == 'returned'
                        ? Colors.red.shade800
                        : Colors.amber.shade900,
                  ),
                ),
              ),
            ],
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Row(
              children: [
                Text(
                  'الرقم: ${inv.invoiceNumber}',
                  style: const TextStyle(
                      fontSize: 12,
                      color: Colors.blueGrey,
                      fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 10),
                if (inv.partyName.isNotEmpty)
                  Text(
                    '${inv.isSale || inv.isCustomerReturn ? "العميل" : (inv.isExpense ? "المستفيد/البند" : "المورد")}: ${inv.partyName}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
            if (inv.originalInvoiceRef != null &&
                inv.originalInvoiceRef!.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                'أصل الفاتورة: ${inv.originalInvoiceRef}',
                style: const TextStyle(
                    fontSize: 11,
                    color: Colors.deepOrange,
                    fontWeight: FontWeight.bold),
              ),
            ],
            if (inv.reason != null && inv.reason!.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                'ملاحظات/السبب: ${inv.reason}',
                style: const TextStyle(fontSize: 11, color: Colors.blueGrey),
              ),
            ],
            const SizedBox(height: 2),
            Text(
              'التاريخ: ${DateFormat('yyyy-MM-dd HH:mm').format(inv.date)} | الأصناف: ${inv.items.length} صنف/بند',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${inv.totalAmount.toStringAsFixed(0)} ر.ي',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: primaryColor,
                  ),
                ),
                if (inv.isPurchase && inv.paidAmount != null)
                  Text(
                    'المدفوع: ${inv.paidAmount!.toStringAsFixed(0)} | المتبقي: ${(inv.totalAmount - inv.paidAmount!).toStringAsFixed(0)}',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: (inv.totalAmount - inv.paidAmount!) > 0
                          ? Colors.red
                          : Colors.green,
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.arrow_forward_ios, size: 16),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => InvoiceDetailsScreen(
                      invoiceId: inv.id,
                      invoice: inv,
                      invoiceNumber: inv.invoiceNumber,
                      invoiceType: inv.type,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOldInvoicesTab() {
    if (_loadingLegacy) {
      return const Center(child: CircularProgressIndicator());
    }

    final q = _searchController.text.trim().toLowerCase();
    final filteredLegacy = _legacyInvoices.where((inv) {
      if (_legacyFilter == 'supplier' && inv.partyType != 'supplier') return false;
      if (_legacyFilter == 'customer' && inv.partyType != 'customer') return false;
      if (_legacyFilter == 'vouchers') return false;
      if (q.isEmpty) return true;
      return inv.partyName.toLowerCase().contains(q) ||
          (inv.invoiceNumber?.toLowerCase().contains(q) ?? false) ||
          (inv.referenceNo?.toLowerCase().contains(q) ?? false) ||
          (inv.notes?.toLowerCase().contains(q) ?? false) ||
          inv.docDate.contains(q);
    }).toList();

    final filteredVouchers = _settlementVouchers.where((v) {
      if (_legacyFilter == 'supplier' && v.partyType != 'supplier') return false;
      if (_legacyFilter == 'customer' && v.partyType != 'customer') return false;
      if (q.isEmpty) return true;
      return v.partyName.toLowerCase().contains(q) ||
          v.voucherNo.toLowerCase().contains(q) ||
          v.notes.toLowerCase().contains(q) ||
          v.paymentMethod.toLowerCase().contains(q);
    }).toList();

    final totalOldDebts = _legacyInvoices
        .where((i) =>
            (i.partyType == 'supplier' && i.direction == 'credit_payable') ||
            (i.partyType == 'customer' && i.direction == 'debit_receivable'))
        .fold<double>(0.0, (s, e) => s + e.baseAmount);
    final totalPriorStatementOffsets = _legacyInvoices
        .where((i) =>
            (i.partyType == 'supplier' && i.direction == 'debit_receivable') ||
            (i.partyType == 'customer' && i.direction == 'credit_payable'))
        .fold<double>(0.0, (s, e) => s + e.baseAmount);
    final totalVouchers =
        _settlementVouchers.fold<double>(0.0, (s, e) => s + e.amount);
    final totalRemainingAll = _partySummaryByKey.values
        .where((s) => s.remainingBalance > 0)
        .fold<double>(0.0, (sum, s) => sum + s.remainingBalance);

    return Column(
      children: [
        // شريط ملخص حقيقي ومتزامن للفواتير القديمة وسندات التسديد
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          color: const Color(0xFF0F172A),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Icon(Icons.history_edu_rounded,
                  color: Colors.amberAccent, size: 20),
              Text(
                'أصل الفواتير القديمة (قبل التسديد): ${_fmt.format(totalOldDebts)} ر.ي',
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 12.5),
              ),
              if (totalPriorStatementOffsets > 0.01)
                Text(
                  'دفعات سابقة بالكشف: ${_fmt.format(totalPriorStatementOffsets)} ر.ي',
                  style: const TextStyle(
                      color: Color(0xFF93C5FD),
                      fontWeight: FontWeight.bold,
                      fontSize: 12.5),
                ),
              Text(
                'سندات التسديد الجديدة (${_settlementVouchers.length}): ${_fmt.format(totalVouchers)} ر.ي',
                style: const TextStyle(
                    color: Color(0xFF34D399),
                    fontWeight: FontWeight.bold,
                    fontSize: 12.5),
              ),
              Text(
                'صافي المتبقي الفعلي الآن: ${_fmt.format(totalRemainingAll)} ر.ي',
                style: const TextStyle(
                    color: Color(0xFFFBBF24),
                    fontWeight: FontWeight.bold,
                    fontSize: 12.5),
              ),
            ],
          ),
        ),
        // فلاتر سريعة داخل تبويب الفواتير القديمة
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: Text(
                    'الكل (${_legacyInvoices.length} فاتورة قديمة + ${_settlementVouchers.length} سند تسديد)'),
                selected: _legacyFilter == 'all',
                onSelected: (_) => setState(() => _legacyFilter = 'all'),
              ),
              ChoiceChip(
                label: Text(
                    'فواتير قديمة — موردون (${_legacyInvoices.where((e) => e.partyType == 'supplier').length})'),
                selected: _legacyFilter == 'supplier',
                onSelected: (_) => setState(() => _legacyFilter = 'supplier'),
              ),
              ChoiceChip(
                label: Text(
                    'فواتير قديمة — عملاء (${_legacyInvoices.where((e) => e.partyType == 'customer').length})'),
                selected: _legacyFilter == 'customer',
                onSelected: (_) => setState(() => _legacyFilter = 'customer'),
              ),
              ChoiceChip(
                avatar: const Icon(Icons.payments_rounded,
                    size: 16, color: Color(0xFF059669)),
                label: Text(
                    'سندات التسديد المسجلة (${_settlementVouchers.length})'),
                selected: _legacyFilter == 'vouchers',
                onSelected: (_) => setState(() => _legacyFilter = 'vouchers'),
              ),
            ],
          ),
        ),
        Expanded(
          child: filteredLegacy.isEmpty && filteredVouchers.isEmpty
              ? const Center(
                  child: Text(
                    'لا توجد فواتير قديمة أو سندات تسديد مطابقة للبحث حالياً.',
                    style: TextStyle(color: Colors.blueGrey),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                  children: [
                    if (filteredVouchers.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            const Icon(Icons.verified_rounded,
                                size: 18, color: Color(0xFF059669)),
                            const SizedBox(width: 6),
                            Text(
                              'سندات التسديد والقبض المسجلة فعلياً (${filteredVouchers.length})',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                  color: Color(0xFF065F46)),
                            ),
                          ],
                        ),
                      ),
                      ...filteredVouchers.map((v) {
                        final isSup = v.partyType == 'supplier';
                        final summary =
                            _partySummaryByKey['${v.partyType}_${v.partyId}'];
                        return Card(
                          margin: const EdgeInsets.only(bottom: 6),
                          color: const Color(0xFFF0FDF4),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: Colors.green.shade200),
                          ),
                          child: ListTile(
                            dense: true,
                            leading: CircleAvatar(
                              backgroundColor: const Color(0xFF059669),
                              child: Icon(
                                isSup
                                    ? Icons.arrow_upward_rounded
                                    : Icons.arrow_downward_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                            title: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '${v.voucherNo} — ${v.partyName}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13.5),
                                ),
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  backgroundColor: Colors.white,
                                  label: Text(
                                    isSup ? 'سند صرف مورد' : 'سند قبض عميل',
                                    style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold),
                                  ),
                                ),
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  backgroundColor: Colors.teal.shade50,
                                  label: Text(v.paymentMethod,
                                      style: const TextStyle(fontSize: 10.5)),
                                ),
                              ],
                            ),
                            subtitle: Text(
                              '${DateFormat('yyyy-MM-dd HH:mm').format(v.date)} • ${v.notes}${summary != null ? ' • صافي رصيد الجهة الآن: ${_fmt.format(summary.remainingBalance)} ر.ي' : ''}',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${_fmt.format(v.amount)} ر.ي',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15,
                                    color: Color(0xFF059669),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                IconButton(
                                  tooltip: 'فتح الحساب الموحّد',
                                  icon: const Icon(
                                      Icons.account_balance_wallet_rounded,
                                      color: Color(0xFF6D28D9)),
                                  onPressed: () => _openUnifiedProfile(
                                    partyType: v.partyType,
                                    partyId: v.partyId,
                                    partyName: v.partyName,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                      const SizedBox(height: 10),
                    ],
                    if (filteredLegacy.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            const Icon(Icons.history_edu_rounded,
                                size: 18, color: Color(0xFF6D28D9)),
                            const SizedBox(width: 6),
                            Text(
                              'الفواتير القديمة والأرصدة الافتتاحية (${filteredLegacy.length})',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                  color: Color(0xFF4C1D95)),
                            ),
                          ],
                        ),
                      ),
                      ...filteredLegacy.map((inv) {
                        final isSup = inv.partyType == 'supplier';
                        final summary =
                            _partySummaryByKey['${inv.partyType}_${inv.partyId}'];
                        final partyRemaining = summary?.remainingBalance ?? 0.0;
                        final partyPaid = summary?.vouchersPaidTotal ?? 0.0;
                        final isOffsetRow =
                            (isSup && inv.direction == 'debit_receivable') ||
                            (!isSup && inv.direction == 'credit_payable');

                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    CircleAvatar(
                                      backgroundColor: isSup
                                          ? Colors.deepOrange.shade50
                                          : Colors.blue.shade50,
                                      child: Icon(
                                        isSup
                                            ? Icons.local_shipping_rounded
                                            : Icons.person_rounded,
                                        color: isSup
                                            ? Colors.deepOrange
                                            : Colors.blue,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Text(
                                                inv.partyName,
                                                style: const TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 14.5),
                                              ),
                                              Chip(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                label: Text(
                                                  inv.invoiceNumber != null &&
                                                          inv.invoiceNumber!
                                                              .isNotEmpty
                                                      ? 'فاتورة قديمة #${inv.invoiceNumber}'
                                                      : 'رصيد افتتاحي سابق',
                                                  style: const TextStyle(
                                                      fontSize: 11),
                                                ),
                                              ),
                                              if (inv.attachmentImagePath !=
                                                      null &&
                                                  inv.attachmentImagePath!
                                                      .isNotEmpty)
                                                OriginalDocumentThumbnailBadge(
                                                  imagePath:
                                                      inv.attachmentImagePath,
                                                  title:
                                                      '${inv.partyName} — ${inv.invoiceNumber ?? 'رصيد سابق'}',
                                                  subtitle:
                                                      'التاريخ: ${inv.docDate} • ${_fmt.format(inv.amount)} ${inv.currencyCode}',
                                                  compact: true,
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'التاريخ: ${inv.docDate} • ${inv.direction == 'credit_payable' ? 'دائن (علينا)' : 'مدين (لنا)'}${inv.notes != null && inv.notes!.isNotEmpty ? ' • ${inv.notes}' : ''}',
                                            style: const TextStyle(
                                                fontSize: 11.5,
                                                color: Colors.blueGrey),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          '${_fmt.format(inv.amount)} ${inv.currencyCode}',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 15),
                                        ),
                                        if (inv.currencyCode != 'YER_OLD')
                                          Text(
                                            '≈ ${_fmt.format(inv.baseAmount)} ر.ي',
                                            style: const TextStyle(
                                                fontSize: 11,
                                                color: Colors.teal),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                        color: Colors.blueGrey.shade100),
                                  ),
                                  child: Wrap(
                                    spacing: 14,
                                    runSpacing: 4,
                                    children: [
                                      Text(
                                        'المسدّد على حساب ${inv.partyName}: ${_fmt.format(partyPaid)} ر.ي',
                                        style: const TextStyle(
                                            fontSize: 11.5,
                                            color: Color(0xFF059669),
                                            fontWeight: FontWeight.bold),
                                      ),
                                      Text(
                                        partyRemaining > 0.01
                                            ? 'صافي الرصيد المتبقي الموحّد الآن: ${_fmt.format(partyRemaining)} ر.ي'
                                            : (partyRemaining < -0.01
                                                ? 'رصيد دائن فائض (لنا): ${_fmt.format(partyRemaining.abs())} ر.ي'
                                                : 'صافي الرصيد المتبقي الموحّد الآن: 0 ر.ي (مسدّد بالكامل ✓)'),
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.bold,
                                          color: partyRemaining > 0.01
                                              ? Colors.deepOrange
                                              : (partyRemaining < -0.01
                                                  ? Colors.blue.shade700
                                                  : const Color(0xFF059669)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (partyRemaining <= 0.01)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFECFDF5),
                                          borderRadius:
                                              BorderRadius.circular(20),
                                          border: Border.all(
                                              color: const Color(0xFF6EE7B7)),
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.verified_rounded,
                                                size: 16,
                                                color: Color(0xFF059669)),
                                            SizedBox(width: 6),
                                            Text(
                                              'مسدّد بالكامل ✓',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: Color(0xFF047857),
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    else if (isOffsetRow)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFEFF6FF),
                                          borderRadius:
                                              BorderRadius.circular(20),
                                          border: Border.all(
                                              color: const Color(0xFFBFDBFE)),
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.info_outline_rounded,
                                                size: 15,
                                                color: Color(0xFF1D4ED8)),
                                            SizedBox(width: 6),
                                            Text(
                                              'دفعة / خصم مسجّل سابقاً بالكشف',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.bold,
                                                color: Color(0xFF1E40AF),
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    else
                                      FilledButton.icon(
                                        style: FilledButton.styleFrom(
                                          backgroundColor:
                                              const Color(0xFF059669),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        icon: const Icon(Icons.payments_rounded,
                                            size: 16),
                                        label: Text(isSup
                                            ? 'تسديد دفعة (إصدار سند صرف)'
                                            : 'تحصيل دفعة (إصدار سند قبض)'),
                                        onPressed: () =>
                                            _settleFromOldInvoice(inv),
                                      ),
                                    FilledButton.tonalIcon(
                                      style: FilledButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      icon: const Icon(
                                          Icons.account_balance_wallet_rounded,
                                          size: 16,
                                          color: Color(0xFF6D28D9)),
                                      label: const Text('الحساب الموحّد'),
                                      onPressed: () => _openUnifiedProfile(
                                        partyType: inv.partyType,
                                        partyId: inv.partyId,
                                        partyName: inv.partyName,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(invoicesProvider);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF1F5F9),
        appBar: AppBar(
          title: const Text('الفواتير الشاملة'),
          bottom: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(
                icon: const Icon(Icons.receipt_long),
                text: 'جميع الفواتير (${state.allInvoices.length})',
              ),
              Tab(
                icon: const Icon(Icons.point_of_sale),
                text: 'فواتير المبيعات (${state.salesInvoices.length})',
              ),
              Tab(
                icon: const Icon(Icons.shopping_cart),
                text: 'فواتير المشتريات (${state.purchaseInvoices.length})',
              ),
              Tab(
                icon: const Icon(Icons.assignment_return),
                text: 'فواتير المرتجعات (${state.returnInvoices.length})',
              ),
              Tab(
                icon: const Icon(Icons.money_off),
                text: 'فواتير المصاريف (${state.expenseInvoices.length})',
              ),
              Tab(
                icon: const Icon(Icons.history_edu_rounded),
                text: 'الفواتير القديمة (${_legacyInvoices.length})',
              ),
            ],
          ),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.invoices),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                  backgroundColor: Colors.amber.shade50,
                  foregroundColor: Colors.amber.shade900),
              icon: const Icon(Icons.keyboard_return_rounded),
              label: const Text('مرتجع مورد',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SupplierReturnsScreen()),
              ),
            ),
            const SizedBox(width: 6),
            FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                  backgroundColor: Colors.orange.shade50,
                  foregroundColor: Colors.deepOrange),
              icon: const Icon(Icons.assignment_return_outlined),
              label: const Text('تسجيل مرتجع مبيعات',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ReturnsScreen()),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث الفواتير',
              onPressed: () {
                ref.read(invoicesProvider.notifier).loadInvoices();
                _loadLegacyTabData();
              },
            ),
          ],
        ),
        body: Column(
          children: [
            // شريط البحث الشامل والفلترة بالتاريخ
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search, color: Colors.blue),
                        hintText:
                            'ابحث باسم الفاتورة، رقمها، اسم العميل، التاجر/المورد، سند التسديد، أو اسم العلاج...',
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  _searchController.clear();
                                  ref
                                      .read(invoicesProvider.notifier)
                                      .setSearchQuery('');
                                  setState(() {});
                                },
                              )
                            : null,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        isDense: true,
                      ),
                      onChanged: (val) {
                        ref.read(invoicesProvider.notifier).setSearchQuery(val);
                        setState(() {});
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.date_range),
                    label: Text(
                      state.fromDate != null && state.toDate != null
                          ? '${DateFormat('MM/dd').format(state.fromDate!)} - ${DateFormat('MM/dd').format(state.toDate!)}'
                          : 'الفترة الزمنية',
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () => _pickDateRange(context, ref, state),
                  ),
                  if (state.fromDate != null) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.clear, color: Colors.red),
                      tooltip: 'إلغاء فلتر التاريخ',
                      onPressed: () => ref
                          .read(invoicesProvider.notifier)
                          .setDateRange(null, null),
                    ),
                  ],
                ],
              ),
            ),

            // محتوى التبويبات الستة
            Expanded(
              child: state.isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        // 1. جميع الفواتير
                        state.allInvoices.isEmpty
                            ? const Center(
                                child: Text('لا توجد فواتير مسجلة مطابقة للبحث'))
                            : ListView.builder(
                                padding: const EdgeInsets.only(top: 8, bottom: 8),
                                itemCount: state.allInvoices.length,
                                itemBuilder: (context, index) =>
                                    _buildInvoiceCard(state.allInvoices[index]),
                              ),

                        // 2. فواتير المبيعات
                        state.salesInvoices.isEmpty
                            ? const Center(
                                child:
                                    Text('لا توجد فواتير مبيعات مطابقة للبحث'))
                            : ListView.builder(
                                padding: const EdgeInsets.only(top: 8, bottom: 8),
                                itemCount: state.salesInvoices.length,
                                itemBuilder: (context, index) =>
                                    _buildInvoiceCard(state.salesInvoices[index]),
                              ),

                        // 3. فواتير المشتريات
                        state.purchaseInvoices.isEmpty
                            ? const Center(
                                child:
                                    Text('لا توجد فواتير مشتريات مطابقة للبحث'))
                            : ListView.builder(
                                padding: const EdgeInsets.only(top: 8, bottom: 8),
                                itemCount: state.purchaseInvoices.length,
                                itemBuilder: (context, index) =>
                                    _buildInvoiceCard(
                                        state.purchaseInvoices[index]),
                              ),

                        // 4. فواتير المرتجعات
                        state.returnInvoices.isEmpty
                            ? const Center(
                                child:
                                    Text('لا توجد فواتير مرتجعات مطابقة للبحث'))
                            : ListView.builder(
                                padding: const EdgeInsets.only(top: 8, bottom: 8),
                                itemCount: state.returnInvoices.length,
                                itemBuilder: (context, index) =>
                                    _buildInvoiceCard(
                                        state.returnInvoices[index]),
                              ),

                        // 5. فواتير المصاريف
                        state.expenseInvoices.isEmpty
                            ? const Center(
                                child:
                                    Text('لا توجد فواتير مصاريف مطابقة للبحث'))
                            : ListView.builder(
                                padding: const EdgeInsets.only(top: 8, bottom: 8),
                                itemCount: state.expenseInvoices.length,
                                itemBuilder: (context, index) =>
                                    _buildInvoiceCard(
                                        state.expenseInvoices[index]),
                              ),

                        // 6. الفواتير القديمة وسندات تسديدها (مربوطة ومتزامنة لحظياً)
                        _buildOldInvoicesTab(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
