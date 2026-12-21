// صفحة الحساب الموحّد للمورد - PharmaOS
// تجمع في مكان واحد وبرصيد موحّد دقيق (بكل عملة + المعادل الأساسي):
// 1. الديون القديمة / الفواتير السابقة (legacy_balances)
// 2. فواتير المشتريات الجديدة (purchases)
// 3. مرتجعات الموردين (returns / purchase_returns / supplier_returns)
// 4. سندات الصرف والسداد للمورد (vendor_payments)
// مع أزرار مباشرة أعلى الصفحة (+ فاتورة شراء | + دين/فاتورة قديمة | + مرتجع للمورد | + تسديد دفعة)

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/widgets/original_document_viewer_dialog.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../medicines/domain/entities/medicines_entity.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../../opening_balances/presentation/widgets/party_quick_action_dialogs.dart';
import '../../../purchases/domain/entities/purchases_entity.dart';
import '../../../purchases/presentation/screens/purchase_form_screen.dart';
import '../../../supplier_returns/presentation/screens/supplier_returns_screen.dart';
import '../../domain/entities/suppliers_entity.dart';
import '../providers/supplier_profile_provider.dart';
import 'supplier_ledger_screen.dart';

import '../../../../core/widgets/section_help_button.dart';
class SupplierProfileScreen extends ConsumerWidget {
  final SupplierEntity supplier;

  const SupplierProfileScreen({super.key, required this.supplier});

  static String _currencySymbol(String code) {
    switch (code) {
      case 'SAR':
        return 'ر.س';
      case 'USD':
        return '\$';
      case 'YER_NEW':
        return 'ر.ي.ج';
      default:
        return 'ر.ي';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(supplierProfileProvider(supplier.id));
    final currentUserId = ref.watch(authNotifierProvider).user?.id ?? 1;
    final fmt = NumberFormat('#,##0.##', 'en');
    final unified = state.unifiedAccount;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: DefaultTabController(
        length: 3,
        child: Scaffold(
          backgroundColor: const Color(0xFFF8FAFC),
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('الحساب الموحّد للمورد: ${supplier.name}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                if (supplier.contactInfo != null && supplier.contactInfo!.isNotEmpty)
                  Text('التواصل: ${supplier.contactInfo}', style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
              ],
            ),
            actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.supplierProfile),
              IconButton(
                icon: const Icon(Icons.print_outlined),
                tooltip: 'كشف حساب قابل للطباعة والتصدير',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SupplierLedgerScreen(supplier: supplier),
                    ),
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'تحديث البيانات',
                onPressed: () => ref
                    .read(supplierProfileProvider(supplier.id).notifier)
                    .loadProfileData(supplier.id),
              ),
            ],
            bottom: const TabBar(
              indicatorColor: Color(0xFF7C3AED),
              indicatorWeight: 3,
              labelStyle: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
              tabs: [
                Tab(text: 'كشف الحساب الموحّد', icon: Icon(Icons.account_balance_wallet_outlined)),
                Tab(text: 'فواتير المشتريات', icon: Icon(Icons.receipt_long_outlined)),
                Tab(text: 'أصناف المورد', icon: Icon(Icons.medication_outlined)),
              ],
            ),
          ),
          body: state.isLoading && unified == null
              ? const Center(child: CircularProgressIndicator())
              : state.errorMessage != null && unified == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.error_outline, size: 56, color: Colors.redAccent),
                            const SizedBox(height: 16),
                            Text(state.errorMessage!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              icon: const Icon(Icons.refresh),
                              label: const Text('إعادة المحاولة'),
                              onPressed: () => ref
                                  .read(supplierProfileProvider(supplier.id).notifier)
                                  .loadProfileData(supplier.id),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Column(
                      children: [
                        // ==================== بطاقة الرصيد الموحّد والأزرار المباشرة ====================
                        if (unified != null)
                          _buildUnifiedHeaderAndActions(
                            context: context,
                            ref: ref,
                            account: unified,
                            fmt: fmt,
                            currentUserId: currentUserId,
                          ),

                        // ==================== محتوى التبويبات ====================
                        Expanded(
                          child: TabBarView(
                            children: [
                              _buildUnifiedStatementTab(context, unified?.lines ?? const [], fmt),
                              _buildInvoicesTab(context, state.purchases, fmt),
                              _buildMedicinesTab(state.medicines, fmt),
                            ],
                          ),
                        ),
                      ],
                    ),
        ),
      ),
    );
  }

  Widget _buildUnifiedHeaderAndActions({
    required BuildContext context,
    required WidgetRef ref,
    required UnifiedPartyAccountEntity account,
    required NumberFormat fmt,
    required int currentUserId,
  }) {
    final net = account.netBaseBalance;
    final isPayable = net > 0.01;
    final isReceivable = net < -0.01;
    final statusLabel = isPayable
        ? 'صافي المستحق للمورد (علينا)'
        : (isReceivable ? 'رصيد لنا عند المورد' : 'الحساب خالص ومطابق');
    final statusColor = isPayable
        ? const Color(0xFFDC2626)
        : (isReceivable ? const Color(0xFF059669) : const Color(0xFF0D9488));

    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // صف الرصيد الموحّد + تفاصيل المعادلة
          Row(
            children: [
              // بطاقة الرصيد الموحّد الرئيسية
              Expanded(
                flex: 2,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: statusColor.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: statusColor.withOpacity(0.35)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(statusLabel, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: statusColor)),
                      const SizedBox(height: 4),
                      Text(
                        '${fmt.format(net.abs())} ر.ي',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: statusColor),
                      ),
                      if (account.currencyNetBalances.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: account.currencyNetBalances.entries.map((e) {
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: const Color(0xFFCBD5E1)),
                              ),
                              child: Text(
                                '${e.key}: ${fmt.format(e.value)} ${_currencySymbol(e.key)}',
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              // 4 بطاقات مكونات المعادلة
              Expanded(
                flex: 3,
                child: Row(
                  children: [
                    _miniMetricCard(
                      label: 'ديون قديمة',
                      value: '${fmt.format(account.legacyPrimaryTotal)} ر.ي',
                      sub: account.legacyOffsetTotal > 0 ? 'لنا: ${fmt.format(account.legacyOffsetTotal)}' : null,
                      color: const Color(0xFF7C3AED),
                    ),
                    const SizedBox(width: 6),
                    _miniMetricCard(
                      label: 'فواتير الشراء',
                      value: '${fmt.format(account.invoicesTotal)} ر.ي',
                      color: const Color(0xFF2563EB),
                    ),
                    const SizedBox(width: 6),
                    _miniMetricCard(
                      label: 'مرتجعات المورد',
                      value: '${fmt.format(account.returnsTotal)} ر.ي',
                      color: const Color(0xFFD97706),
                    ),
                    const SizedBox(width: 6),
                    _miniMetricCard(
                      label: 'إجمالي المدفوع',
                      value: '${fmt.format(account.paymentsTotal)} ر.ي',
                      color: const Color(0xFF059669),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // ==================== شريط الأزرار المباشرة الأربعة ====================
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
                icon: const Icon(Icons.add_shopping_cart_rounded, size: 18),
                label: const Text('+ فاتورة شراء'),
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PurchaseFormScreen(initialSupplierId: supplier.id),
                    ),
                  );
                  ref.read(supplierProfileProvider(supplier.id).notifier).loadProfileData(supplier.id);
                },
              ),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFF3E8FF),
                  foregroundColor: const Color(0xFF6D28D9),
                ),
                icon: const Icon(Icons.history_rounded, size: 18),
                label: const Text('+ دين/فاتورة قديمة (صورة + AI)'),
                onPressed: () async {
                  final ok = await showAddPartyLegacyBalanceDialog(
                    context,
                    partyType: 'supplier',
                    partyId: supplier.id,
                    partyName: supplier.name,
                  );
                  if (ok && context.mounted) {
                    ref.read(supplierProfileProvider(supplier.id).notifier).loadProfileData(supplier.id);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('تم تسجيل الرصيد/الفاتورة القديمة في الحساب الموحّد بنجاح ✓'),
                        backgroundColor: Color(0xFF059669),
                      ),
                    );
                  }
                },
              ),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFFEF3C7),
                  foregroundColor: const Color(0xFFB45309),
                ),
                icon: const Icon(Icons.keyboard_return_rounded, size: 18),
                label: const Text('+ مرتجع للمورد'),
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SupplierReturnsScreen(
                        initialSupplierId: supplier.id,
                        initialTabIndex: 0,
                      ),
                    ),
                  );
                  ref.read(supplierProfileProvider(supplier.id).notifier).loadProfileData(supplier.id);
                },
              ),
              if (account.netBaseBalance > 0.01)
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                  icon: const Icon(Icons.payments_rounded, size: 18),
                  label: const Text('+ تسديد دفعة'),
                  onPressed: () async {
                    final receipt = await showSettlePartyDebtDialog(
                      context,
                      partyType: 'supplier',
                      partyId: supplier.id,
                      partyName: supplier.name,
                      currentBalance: account.netBaseBalance,
                      userId: currentUserId,
                    );
                    if (receipt != null && context.mounted) {
                      ref.read(supplierProfileProvider(supplier.id).notifier).loadProfileData(supplier.id);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'تم اعتماد سند الصرف #${receipt.voucherNumber} بمبلغ ${fmt.format(receipt.paidAmount)} ر.ي • الرصيد المتبقي: ${fmt.format(receipt.newRemainingBalance)} ر.ي ✓',
                          ),
                          backgroundColor: const Color(0xFF059669),
                        ),
                      );
                    }
                  },
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFF6EE7B7)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified_rounded, size: 17, color: Color(0xFF059669)),
                      SizedBox(width: 6),
                      Text(
                        'الحساب مسدّد بالكامل ✓',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF047857)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniMetricCard({
    required String label,
    required String value,
    String? sub,
    required Color color,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
            const SizedBox(height: 3),
            Text(value, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: color), overflow: TextOverflow.ellipsis),
            if (sub != null) Text(sub, style: const TextStyle(fontSize: 9.5, color: Color(0xFF059669))),
          ],
        ),
      ),
    );
  }

  Widget _buildUnifiedStatementTab(
    BuildContext context,
    List<FullStatementLineEntity> lines,
    NumberFormat fmt,
  ) {
    if (lines.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.receipt_long_outlined, size: 64, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            const Text(
              'لا توجد حركات مالية مسجلة لهذا المورد بعد — استخدم الأزرار بالأعلى لإضافة شراء أو دين قديم أو سداد.',
              style: TextStyle(fontSize: 14, color: Colors.grey),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: lines.length,
      itemBuilder: (context, index) {
        final line = lines[index];
        final isCharge = line.credit > 0;
        final amount = isCharge ? line.credit : line.debit;
        final hasImg = line.attachmentImagePath != null && line.attachmentImagePath!.isNotEmpty;

        Color badgeColor;
        IconData icon;
        switch (line.source) {
          case 'legacy':
            badgeColor = const Color(0xFF7C3AED);
            icon = Icons.history_rounded;
            break;
          case 'purchase':
            badgeColor = const Color(0xFF2563EB);
            icon = Icons.shopping_bag_outlined;
            break;
          case 'return':
            badgeColor = const Color(0xFFD97706);
            icon = Icons.keyboard_return_rounded;
            break;
          default:
            badgeColor = const Color(0xFF059669);
            icon = Icons.payments_outlined;
        }

        return Card(
          elevation: 0.8,
          margin: const EdgeInsets.symmetric(vertical: 4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFFE2E8F0)),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            leading: CircleAvatar(
              backgroundColor: badgeColor.withOpacity(0.12),
              child: Icon(icon, color: badgeColor, size: 20),
            ),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: badgeColor.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(line.docType, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: badgeColor)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    line.description,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 10,
                children: [
                  Text('التاريخ: ${line.docDate}', style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                  Text('رقم: ${line.docNumber}', style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                  if (line.referenceNo.isNotEmpty)
                    Text('مرجع: ${line.referenceNo}', style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                  if (line.currencyCode != 'YER_OLD' && line.originalAmount != null)
                    Text(
                      'العملة الأصلية: ${fmt.format(line.originalAmount)} ${_currencySymbol(line.currencyCode)}',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF0284C7)),
                    ),
                ],
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasImg)
                  IconButton(
                    tooltip: 'عرض صورة الفاتورة الأصلية',
                    icon: const Icon(Icons.image_outlined, color: Color(0xFF0284C7)),
                    onPressed: () => OriginalDocumentViewerDialog.show(
                      context,
                      imagePath: line.attachmentImagePath!,
                      title: '${line.docType} #${line.docNumber}',
                      subtitle: '${supplier.name} • ${line.docDate}',
                    ),
                  ),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${isCharge ? "+" : "-"} ${fmt.format(amount)} ر.ي',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                        color: isCharge ? const Color(0xFFDC2626) : const Color(0xFF059669),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'الرصيد التراكمي: ${fmt.format(line.runningBalance.abs())} ر.ي ${line.runningBalance > 0 ? "(له)" : (line.runningBalance < 0 ? "(لنا)" : "")}',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: line.runningBalance > 0 ? const Color(0xFFDC2626) : const Color(0xFF059669),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildInvoicesTab(BuildContext context, List<PurchaseEntity> purchases, NumberFormat fmt) {
    if (purchases.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.inventory_2_outlined, size: 64, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            const Text('لا توجد فواتير مشتريات مسجلة لهذا المورد', style: TextStyle(fontSize: 15, color: Colors.grey)),
          ],
        ),
      );
    }

    final dateFormatter = DateFormat('yyyy-MM-dd');

    return ListView.builder(
      padding: const EdgeInsets.all(12.0),
      itemCount: purchases.length,
      itemBuilder: (context, index) {
        final purchase = purchases[index];
        final remaining = purchase.totalAmount - purchase.paidAmount;
        final isFullyPaid = remaining <= 0.01;

        return Card(
          elevation: 1,
          margin: const EdgeInsets.symmetric(vertical: 6),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: ExpansionTile(
            leading: CircleAvatar(
              backgroundColor: isFullyPaid ? Colors.green.shade100 : Colors.amber.shade100,
              child: Icon(
                isFullyPaid ? Icons.check_circle : Icons.pending,
                color: isFullyPaid ? Colors.green.shade800 : Colors.amber.shade900,
              ),
            ),
            title: Text(
              'فاتورة #${purchase.purchaseNumber} ${purchase.supplierInvoiceRef != null && purchase.supplierInvoiceRef!.isNotEmpty ? "(مرجع: ${purchase.supplierInvoiceRef})" : ""}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            subtitle: Text(
              'التاريخ: ${dateFormatter.format(purchase.createdAt)}  •  الحالة: ${isFullyPaid ? "مسددة بالكامل" : "متبقي آجل"}',
              style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
            ),
            trailing: Text(
              '${fmt.format(purchase.totalAmount)} ر.ي',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: Color(0xFF2563EB)),
            ),
            children: [
              Padding(
                padding: const EdgeInsets.all(14.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('الإجمالي: ${fmt.format(purchase.totalAmount)} ر.ي'),
                        Text('المسدد: ${fmt.format(purchase.paidAmount)} ر.ي', style: const TextStyle(color: Colors.green, fontWeight: FontWeight.bold)),
                        Text(
                          'المتبقي: ${fmt.format(remaining)} ر.ي',
                          style: TextStyle(color: remaining > 0 ? Colors.red : Colors.green, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    if (purchase.invoiceImagePath != null && purchase.invoiceImagePath!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('صورة الفاتورة الأصلية المرفقة:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                          TextButton.icon(
                            icon: const Icon(Icons.zoom_in_rounded, size: 18),
                            label: const Text('تكبير وطباعة'),
                            onPressed: () => OriginalDocumentViewerDialog.show(
                              context,
                              imagePath: purchase.invoiceImagePath!,
                              title: 'فاتورة مشتريات #${purchase.purchaseNumber}',
                              subtitle: supplier.name,
                            ),
                          ),
                        ],
                      ),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(
                          File(purchase.invoiceImagePath!),
                          height: 180,
                          width: double.infinity,
                          fit: BoxFit.contain,
                          errorBuilder: (context, error, stackTrace) => Container(
                            height: 80,
                            color: Colors.grey.shade100,
                            alignment: Alignment.center,
                            child: const Text('تعذر تحميل الصورة أو تم نقل الملف', style: TextStyle(color: Colors.grey)),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMedicinesTab(List<MedicineEntity> medicines, NumberFormat fmt) {
    if (medicines.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.medication_outlined, size: 64, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            const Text('لم يتم توريد أي أصناف من هذا المورد حتى الآن', style: TextStyle(fontSize: 15, color: Colors.grey)),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(12.0),
      itemCount: medicines.length,
      itemBuilder: (context, index) {
        final medicine = medicines[index];
        return Card(
          elevation: 0.8,
          margin: const EdgeInsets.symmetric(vertical: 4),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: Colors.teal.shade50,
              child: const Icon(Icons.medication, color: Colors.teal),
            ),
            title: Text(medicine.nameAr, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            subtitle: Text(
              '${medicine.nameEn ?? ""}  •  الباركود: ${medicine.barcode}',
              style: const TextStyle(fontSize: 11, color: Colors.blueGrey),
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('شراء: ${fmt.format(medicine.purchasePrice)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.blueGrey)),
                Text('بيع: ${fmt.format(medicine.sellingPrice)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.teal)),
              ],
            ),
          ),
        );
      },
    );
  }
}
