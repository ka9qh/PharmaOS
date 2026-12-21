// صفحة الحساب الموحّد للعميل - PharmaOS
// تجمع في مكان واحد وبرصيد موحّد دقيق (بكل عملة + المعادل الأساسي):
// 1. الديون القديمة / الفواتير السابقة (legacy_balances)
// 2. المبيعات الآجلة (sales)
// 3. مرتجعات المبيعات الآجلة (returns)
// 4. سندات القبض والتحصيل (customer_payments)
// مع أزرار مباشرة أعلى الصفحة (+ بيع آجل | + دين/فاتورة قديمة | + قبض دفعة | تذكير واتساب)

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/widgets/original_document_viewer_dialog.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../messaging/data/messaging_service.dart';
import '../../../messaging/presentation/screens/messaging_center_screen.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../../opening_balances/presentation/widgets/party_quick_action_dialogs.dart';

import '../../../../core/widgets/section_help_button.dart';
class CustomerDetailsScreen extends ConsumerStatefulWidget {
  final int customerId;
  const CustomerDetailsScreen({super.key, required this.customerId});

  @override
  ConsumerState<CustomerDetailsScreen> createState() => _CustomerDetailsScreenState();
}

class _CustomerDetailsScreenState extends ConsumerState<CustomerDetailsScreen> {
  bool _isLoading = true;
  String? _error;
  UnifiedPartyAccountEntity? _account;
  final _fmt = NumberFormat('#,##0.##', 'en');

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
  void initState() {
    super.initState();
    AppRefreshBus.version.addListener(_onBusRefresh);
    _loadUnifiedAccount();
  }

  void _onBusRefresh() {
    if (mounted) _loadUnifiedAccount();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    super.dispose();
  }

  Future<void> _loadUnifiedAccount() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final acc = await sl<OpeningBalancesRepository>().getUnifiedPartyAccount(
        partyType: 'customer',
        partyId: widget.customerId,
      );
      if (mounted) {
        setState(() {
          _account = acc;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'تعذر تحميل الحساب الموحّد للعميل: $e';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _sendWhatsAppReminder(UnifiedPartyAccountEntity acc) async {
    final phone = (acc.phone ?? '').trim();
    if (phone.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لا يوجد رقم هاتف مسجل لهذا العميل — يمكنك فتح مركز الرسائل لإرسال تذكير يدوي.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
      Navigator.push(context, MaterialPageRoute(builder: (_) => const MessagingCenterScreen()));
      return;
    }

    final balanceStr = _fmt.format(acc.netBaseBalance.abs());
    final body = acc.netBaseBalance > 0
        ? 'السلام عليكم أ/ ${acc.partyName}، نذكّركم بلطف أن الرصيد المتبقي عليكم لدى الصيدلية هو $balanceStr ر.ي. شاكرين تعاونكم المستمر.'
        : 'السلام عليكم أ/ ${acc.partyName}، حسابكم لدى الصيدلية مطابق حالياً (الرصيد: $balanceStr ر.ي). نشكركم لثقتكم.';

    final provider = WhatsAppUrlMessagingProvider();
    final launched = await provider.sendMessage(phone: phone, body: body);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          launched ? 'تم فتح واتساب لإرسال التذكير إلى ${acc.partyName} ✓' : 'تعذر فتح واتساب — تأكد من تثبيت WhatsApp أو المتصفح',
        ),
        backgroundColor: launched ? const Color(0xFF059669) : Colors.orange,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = ref.watch(authNotifierProvider).user?.id ?? 1;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _account != null ? 'الحساب الموحّد للعميل: ${_account!.partyName}' : 'الحساب الموحّد للعميل',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              if (_account?.phone != null && _account!.phone!.isNotEmpty)
                Text('الهاتف: ${_account!.phone}', style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
            ],
          ),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.customerDetails),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث البيانات',
              onPressed: _loadUnifiedAccount,
            ),
          ],
        ),
        body: _isLoading && _account == null
            ? const Center(child: CircularProgressIndicator())
            : _error != null && _account == null
                ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
                : _buildContent(context, _account!, currentUserId),
      ),
    );
  }

  Widget _buildContent(BuildContext context, UnifiedPartyAccountEntity acc, int currentUserId) {
    final net = acc.netBaseBalance;
    final hasDebt = net > 0.01;
    final hasCredit = net < -0.01;
    final statusColor = hasDebt
        ? const Color(0xFFDC2626)
        : (hasCredit ? const Color(0xFF0284C7) : const Color(0xFF059669));
    final statusLabel = hasDebt
        ? 'صافي الدين المستحق لنا (عليه)'
        : (hasCredit ? 'رصيد دائن للعميل (له عندنا)' : 'الحساب خالص ومطابق');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // بطاقة الملخص والأزرار المباشرة
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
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
                            '${_fmt.format(net.abs())} ر.ي',
                            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: statusColor),
                          ),
                          if (acc.currencyNetBalances.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: acc.currencyNetBalances.entries.map((e) {
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: const Color(0xFFCBD5E1)),
                                  ),
                                  child: Text(
                                    '${e.key}: ${_fmt.format(e.value)} ${_currencySymbol(e.key)}',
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
                  Expanded(
                    flex: 3,
                    child: Row(
                      children: [
                        _miniMetricCard('ديون قديمة', '${_fmt.format(acc.legacyPrimaryTotal)} ر.ي', const Color(0xFF7C3AED)),
                        const SizedBox(width: 6),
                        _miniMetricCard('مبيعات آجلة', '${_fmt.format(acc.invoicesTotal)} ر.ي', const Color(0xFF2563EB)),
                        const SizedBox(width: 6),
                        _miniMetricCard('مرتجعات مبيعات', '${_fmt.format(acc.returnsTotal)} ر.ي', const Color(0xFFD97706)),
                        const SizedBox(width: 6),
                        _miniMetricCard('سندات القبض', '${_fmt.format(acc.paymentsTotal)} ر.ي', const Color(0xFF059669)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0D9488)),
                    icon: const Icon(Icons.point_of_sale_rounded, size: 18),
                    label: const Text('+ فاتورة بيع (POS)'),
                    onPressed: () => context.go('/pos'),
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
                        partyType: 'customer',
                        partyId: acc.partyId,
                        partyName: acc.partyName,
                      );
                      if (ok && mounted) {
                        _loadUnifiedAccount();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('تم تسجيل الرصيد/الفاتورة القديمة للعميل في الحساب الموحّد ✓'),
                            backgroundColor: Color(0xFF059669),
                          ),
                        );
                      }
                    },
                  ),
                  if (acc.netBaseBalance > 0.01)
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                      icon: const Icon(Icons.price_check_rounded, size: 18),
                      label: const Text('+ قبض دفعة (سند قبض)'),
                      onPressed: () async {
                        final receipt = await showSettlePartyDebtDialog(
                          context,
                          partyType: 'customer',
                          partyId: acc.partyId,
                          partyName: acc.partyName,
                          currentBalance: acc.netBaseBalance,
                          userId: currentUserId,
                        );
                        if (receipt != null && mounted) {
                          _loadUnifiedAccount();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'تم اعتماد سند القبض #${receipt.voucherNumber} بمبلغ ${_fmt.format(receipt.paidAmount)} ر.ي • المتبقي: ${_fmt.format(receipt.newRemainingBalance)} ر.ي ✓',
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
                            'حساب العميل مسدّد بالكامل ✓',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF047857)),
                          ),
                        ],
                      ),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF15803D),
                      side: const BorderSide(color: Color(0xFF86EFAC)),
                    ),
                    icon: const Icon(Icons.chat_rounded, size: 18),
                    label: const Text('تذكير واتساب'),
                    onPressed: () => _sendWhatsAppReminder(acc),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        // كشف الحساب الموحّد بالرصيد التراكمي
        Expanded(
          child: acc.lines.isEmpty
              ? const Center(
                  child: Text('لا توجد حركات مالية مسجلة لهذا العميل بعد', style: TextStyle(color: Colors.grey)),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: acc.lines.length,
                  itemBuilder: (context, index) {
                    final line = acc.lines[index];
                    final isDebit = line.debit > 0;
                    final amount = isDebit ? line.debit : line.credit;
                    final hasImg = line.attachmentImagePath != null && line.attachmentImagePath!.isNotEmpty;

                    Color badgeColor;
                    IconData icon;
                    switch (line.source) {
                      case 'legacy':
                        badgeColor = const Color(0xFF7C3AED);
                        icon = Icons.history_rounded;
                        break;
                      case 'sale':
                        badgeColor = const Color(0xFF2563EB);
                        icon = Icons.shopping_cart_checkout_rounded;
                        break;
                      case 'return':
                        badgeColor = const Color(0xFFD97706);
                        icon = Icons.assignment_return_outlined;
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
                              if (line.currencyCode != 'YER_OLD' && line.originalAmount != null)
                                Text(
                                  'العملة الأصلية: ${_fmt.format(line.originalAmount)} ${_currencySymbol(line.currencyCode)}',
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
                                  subtitle: '${acc.partyName} • ${line.docDate}',
                                ),
                              ),
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '${isDebit ? "+" : "-"} ${_fmt.format(amount)} ر.ي',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13.5,
                                    color: isDebit ? const Color(0xFFDC2626) : const Color(0xFF059669),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'الرصيد التراكمي: ${_fmt.format(line.runningBalance.abs())} ر.ي ${line.runningBalance > 0 ? "(عليه)" : (line.runningBalance < 0 ? "(له)" : "")}',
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
                ),
        ),
      ],
    );
  }

  Widget _miniMetricCard(String label, String value, Color color) {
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
          ],
        ),
      ),
    );
  }
}
