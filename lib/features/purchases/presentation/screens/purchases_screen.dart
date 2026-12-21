import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/widgets/section_help_button.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/presentation/screens/supplier_profile_screen.dart';
import '../../domain/entities/purchases_entity.dart';
import '../providers/purchases_provider.dart';
import '../widgets/purchases_widget.dart';
import 'purchase_form_screen.dart';

class _SupplierSettlementRow {
  final int id;
  final int supplierId;
  final String supplierName;
  final int? purchaseId;
  final double amount;
  final String paymentMethod;
  final String? walletName;
  final DateTime paymentDate;
  final String? notes;

  const _SupplierSettlementRow({
    required this.id,
    required this.supplierId,
    required this.supplierName,
    required this.purchaseId,
    required this.amount,
    required this.paymentMethod,
    required this.walletName,
    required this.paymentDate,
    required this.notes,
  });
}

class PurchasesScreen extends ConsumerStatefulWidget {
  const PurchasesScreen({super.key});

  @override
  ConsumerState<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends ConsumerState<PurchasesScreen> {
  final TextEditingController _searchController = TextEditingController();
  final NumberFormat _fmt = NumberFormat('#,##0.##', 'en');
  String _filterStatus = 'all'; // 'all', 'unpaid', 'paid', 'settlements'

  List<_SupplierSettlementRow> _settlements = [];
  double _unifiedSupplierDebtTotal = 0.0;
  double _standaloneSettlementsTotal = 0.0;

  @override
  void initState() {
    super.initState();
    AppRefreshBus.version.addListener(_onBusRefresh);
    _loadSettlementsAndUnifiedDebts();
  }

  void _onBusRefresh() {
    if (!mounted) return;
    ref.read(purchasesNotifierProvider.notifier).loadAll();
    _loadSettlementsAndUnifiedDebts();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSettlementsAndUnifiedDebts() async {
    try {
      final db = sl<AppDatabase>();
      final openingRepo = sl<OpeningBalancesRepository>();

      final rows = await db.customSelect(
        '''
        SELECT vp.id, vp.supplier_id, vp.purchase_id, vp.amount, vp.payment_method,
               vp.created_at AS payment_date, vp.notes,
               COALESCE(s.name, 'مورد #' || vp.supplier_id) AS supplier_name,
               w.name AS wallet_name
        FROM vendor_payments vp
        LEFT JOIN suppliers s ON s.id = vp.supplier_id
        LEFT JOIN wallets w ON w.id = vp.wallet_id
        ORDER BY vp.created_at DESC, vp.id DESC
        ''',
      ).get();

      final list = <_SupplierSettlementRow>[];
      double standalonePaid = 0.0;
      for (final r in rows) {
        final rawDate = r.data['payment_date'];
        DateTime dt = DateTime.now();
        if (rawDate is int) {
          dt = rawDate > 1000000000000
              ? DateTime.fromMillisecondsSinceEpoch(rawDate)
              : DateTime.fromMillisecondsSinceEpoch(rawDate * 1000);
        } else if (rawDate is String) {
          dt = DateTime.tryParse(rawDate) ?? DateTime.now();
        }
        final purchaseId = r.readNullable<int>('purchase_id');
        final amount = (r.read<double>('amount')).toDouble();
        if (purchaseId == null) {
          standalonePaid += amount;
        }
        list.add(
          _SupplierSettlementRow(
            id: r.read<int>('id'),
            supplierId: r.read<int>('supplier_id'),
            supplierName: r.read<String>('supplier_name'),
            purchaseId: purchaseId,
            amount: amount,
            paymentMethod: r.read<String>('payment_method'),
            walletName: r.readNullable<String>('wallet_name'),
            paymentDate: dt,
            notes: r.readNullable<String>('notes'),
          ),
        );
      }

      final summaries = await openingRepo.getPartyDebtSummaries(partyType: 'supplier');
      final unifiedDebt = summaries.fold<double>(
        0.0,
        (sum, s) => sum + (s.remainingBalance > 0.01 ? s.remainingBalance : 0.0),
      );

      if (!mounted) return;
      setState(() {
        _settlements = list;
        _standaloneSettlementsTotal = standalonePaid;
        _unifiedSupplierDebtTotal = unifiedDebt;
      });
    } catch (_) {}
  }

  Future<void> _openSupplierUnified(int supplierId, String supplierName) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SupplierProfileScreen(
          supplier: SupplierEntity(
            id: supplierId,
            name: supplierName,
            contactInfo: null,
            notes: null,
          ),
        ),
      ),
    );
    if (!mounted) return;
    ref.read(purchasesNotifierProvider.notifier).loadAll();
    _loadSettlementsAndUnifiedDebts();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(purchasesNotifierProvider);

    final query = _searchController.text.trim().toLowerCase();
    final filteredItems = state.items.where((p) {
      if (_filterStatus == 'unpaid' && p.remainingAmount <= 0.01) return false;
      if (_filterStatus == 'paid' && p.remainingAmount > 0.01) return false;

      if (query.isNotEmpty) {
        final matchNum = p.purchaseNumber.toLowerCase().contains(query);
        final matchSup = p.supplierName.toLowerCase().contains(query);
        final matchRef = p.supplierInvoiceRef?.toLowerCase().contains(query) ?? false;
        if (!matchNum && !matchSup && !matchRef) return false;
      }
      return true;
    }).toList();

    final filteredSettlements = _settlements.where((s) {
      if (query.isEmpty) return true;
      return s.supplierName.toLowerCase().contains(query) ||
          'pay-sup-${s.id}'.contains(query) ||
          s.paymentMethod.toLowerCase().contains(query) ||
          (s.walletName?.toLowerCase().contains(query) ?? false) ||
          (s.notes?.toLowerCase().contains(query) ?? false);
    }).toList();

    final totalPurchases = state.items.fold<double>(0, (sum, p) => sum + p.totalAmount);
    final totalPaidPurchases = state.items.fold<double>(0, (sum, p) => sum + p.paidAmount);
    final totalPaidAll = totalPaidPurchases + _standaloneSettlementsTotal;
    final totalDebt = _unifiedSupplierDebtTotal > 0
        ? _unifiedSupplierDebtTotal
        : state.items.fold<double>(0, (sum, p) => sum + p.remainingAmount);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('المشتريات وتوريد الأدوية'),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.purchases),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث',
              onPressed: () {
                ref.read(purchasesNotifierProvider.notifier).loadAll();
                _loadSettlementsAndUnifiedDebts();
              },
            ),
          ],
        ),
        body: Column(
          children: [
            // شريط الإحصائيات العامة (متزامن مع المشتريات والديون القديمة وتسديدات الموردين)
            Container(
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      _buildStatCard(
                        title: 'إجمالي المشتريات',
                        amount: totalPurchases,
                        color: Colors.blue.shade700,
                        bgColor: Colors.blue.shade50,
                        icon: Icons.shopping_bag_outlined,
                      ),
                      const SizedBox(width: 8),
                      _buildStatCard(
                        title: 'المدفوع وتسديدات الموردين',
                        amount: totalPaidAll,
                        color: Colors.green.shade700,
                        bgColor: Colors.green.shade50,
                        icon: Icons.check_circle_outline,
                      ),
                      const SizedBox(width: 8),
                      _buildStatCard(
                        title: 'ديون للموردين (شامل القديم)',
                        amount: totalDebt,
                        color: Colors.orange.shade800,
                        bgColor: Colors.orange.shade50,
                        icon: Icons.account_balance_wallet_outlined,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: 'ابحث برقم فاتورة الشراء أو سند التسديد أو اسم المورد أو المحفظة...',
                      prefixIcon: const Icon(Icons.search, color: Colors.blue),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFFF1F5F9),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        FilterChip(
                          selected: _filterStatus == 'all',
                          label: Text('جميع فواتير الشراء (${state.items.length})'),
                          selectedColor: Colors.blue.shade100,
                          onSelected: (_) => setState(() => _filterStatus = 'all'),
                        ),
                        const SizedBox(width: 8),
                        FilterChip(
                          selected: _filterStatus == 'unpaid',
                          label: Text(
                            'متبقي عليها دين (${state.items.where((p) => p.remainingAmount > 0.01).length})',
                          ),
                          selectedColor: Colors.orange.shade100,
                          onSelected: (_) => setState(() => _filterStatus = 'unpaid'),
                        ),
                        const SizedBox(width: 8),
                        FilterChip(
                          selected: _filterStatus == 'paid',
                          label: Text(
                            'مسددة بالكامل (${state.items.where((p) => p.remainingAmount <= 0.01).length})',
                          ),
                          selectedColor: Colors.green.shade100,
                          onSelected: (_) => setState(() => _filterStatus = 'paid'),
                        ),
                        const SizedBox(width: 8),
                        FilterChip(
                          avatar: const Icon(Icons.payments_rounded, size: 16, color: Color(0xFF047857)),
                          selected: _filterStatus == 'settlements',
                          label: Text('تسديدات الموردين القديمة والجديدة (${_settlements.length})'),
                          selectedColor: const Color(0xFFD1FAE5),
                          onSelected: (_) => setState(() => _filterStatus = 'settlements'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // قائمة الفواتير أو سندات تسديد الموردين
            Expanded(
              child: _filterStatus == 'settlements'
                  ? _buildSettlementsList(filteredSettlements)
                  : state.isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : filteredItems.isEmpty && (_filterStatus != 'all' || filteredSettlements.isEmpty)
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.receipt_long_outlined, size: 64, color: Colors.grey.shade400),
                                  const SizedBox(height: 12),
                                  const Text('لا توجد فواتير شراء مطابقة للبحث', style: TextStyle(color: Colors.grey, fontSize: 15)),
                                ],
                              ),
                            )
                          : ListView(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              children: [
                                ...filteredItems.map((p) => PurchaseListTile(purchase: p)),
                                if (_filterStatus == 'all' && filteredSettlements.isNotEmpty) ...[
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.payments_rounded, size: 18, color: Color(0xFF059669)),
                                        const SizedBox(width: 6),
                                        Text(
                                          'سندات تسديد الموردين المسجّلة — قديمة وجديدة (${filteredSettlements.length})',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13.5,
                                            color: Color(0xFF065F46),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  ...filteredSettlements.map(_buildSettlementCard),
                                ],
                              ],
                            ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: const Color(0xFF0F766E),
          foregroundColor: Colors.white,
          onPressed: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PurchaseFormScreen()),
            );
            ref.read(purchasesNotifierProvider.notifier).loadAll();
            _loadSettlementsAndUnifiedDebts();
          },
          icon: const Icon(Icons.add_shopping_cart),
          label: const Text('فاتورة شراء جديدة'),
        ),
      ),
    );
  }

  Widget _buildSettlementsList(List<_SupplierSettlementRow> items) {
    if (items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.payments_outlined, size: 64, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            const Text('لا توجد سندات تسديد موردين مسجّلة حالياً', style: TextStyle(color: Colors.grey, fontSize: 15)),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: items.length,
      itemBuilder: (context, index) => _buildSettlementCard(items[index]),
    );
  }

  Widget _buildSettlementCard(_SupplierSettlementRow s) {
    final isLegacySettlement = s.purchaseId == null;
    final methodDisplay = s.walletName != null && s.walletName!.isNotEmpty
        ? '${s.paymentMethod} (${s.walletName})'
        : s.paymentMethod;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      color: const Color(0xFFECFDF5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFA7F3D0)),
      ),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: const Color(0xFF059669),
          foregroundColor: Colors.white,
          child: Icon(isLegacySettlement ? Icons.history_edu_rounded : Icons.payments_rounded, size: 20),
        ),
        title: Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'PAY-SUP-${s.id} — ${s.supplierName}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: isLegacySettlement ? const Color(0xFFEDE9FE) : const Color(0xFFDBEAFE),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                isLegacySettlement ? 'تسديد دين قديم / كشف حساب' : 'تسديد فاتورة شراء #${s.purchaseId}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: isLegacySettlement ? const Color(0xFF5B21B6) : const Color(0xFF1D4ED8),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: Text(
                methodDisplay,
                style: const TextStyle(fontSize: 11, color: Color(0xFF065F46), fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        subtitle: Text(
          'التاريخ: ${DateFormat('yyyy-MM-dd HH:mm').format(s.paymentDate)}${s.notes != null && s.notes!.isNotEmpty ? ' • ${s.notes}' : ''}',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${_fmt.format(s.amount)} ر.ي',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: Color(0xFF047857)),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'فتح الحساب الموحّد للمورد',
              icon: const Icon(Icons.account_balance_wallet_rounded, color: Color(0xFF6D28D9)),
              onPressed: () => _openSupplierUnified(s.supplierId, s.supplierName),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatCard({
    required String title,
    required double amount,
    required Color color,
    required Color bgColor,
    required IconData icon,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(0.3)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.bold)),
                  Text(
                    '${_fmt.format(amount)} ر.ي',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: color),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
