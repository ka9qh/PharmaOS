// لوحة المراجعة والتدقيق الفوري للديون والتسديد داخل شاشات الديون نفسها (بدون تشتت في شاشات خارجية) - PharmaOS
// تعرض المعادلة الموحّدة الحقيقية (قديم + جديد - مرتجعات - تسديدات = الصافي) وآخر الحركات والسندات مع تسديد فوري
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/widgets/original_document_viewer_dialog.dart';
import '../../data/opening_balances_repository.dart';
import 'party_quick_action_dialogs.dart';

class InlinePartyDebtReviewPanel extends StatefulWidget {
  final String partyType; // 'supplier' | 'customer'
  final int partyId;
  final String partyName;
  final int userId;
  final VoidCallback? onSettled;

  const InlinePartyDebtReviewPanel({
    super.key,
    required this.partyType,
    required this.partyId,
    required this.partyName,
    this.userId = 1,
    this.onSettled,
  });

  @override
  State<InlinePartyDebtReviewPanel> createState() =>
      _InlinePartyDebtReviewPanelState();
}

class _InlinePartyDebtReviewPanelState
    extends State<InlinePartyDebtReviewPanel> {
  bool _expanded = false;
  bool _loading = false;
  UnifiedPartyAccountEntity? _account;
  final _fmt = NumberFormat('#,##0.##', 'en');

  void _onBusRefresh() {
    if (_expanded && mounted) _load();
  }

  @override
  void initState() {
    super.initState();
    AppRefreshBus.version.addListener(_onBusRefresh);
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final acc = await sl<OpeningBalancesRepository>().getUnifiedPartyAccount(
        partyType: widget.partyType,
        partyId: widget.partyId,
      );
      if (mounted) {
        setState(() {
          _account = acc;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isSup = widget.partyType == 'supplier';
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _expanded
              ? const Color(0xFF0F766E).withValues(alpha: 0.45)
              : Colors.blueGrey.shade100,
        ),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          leading: Icon(
            Icons.fact_check_rounded,
            size: 20,
            color: _expanded ? const Color(0xFF0F766E) : Colors.blueGrey,
          ),
          title: const Text(
            'مراجعة وتدقيق التفصيل الكامل (قديم + جديد - مرتجعات - تسديدات)',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
          ),
          onExpansionChanged: (open) {
            setState(() => _expanded = open);
            if (open) _load();
          },
          children: [
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(14),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (_account == null)
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text('تعذر تحميل التفصيل حالياً.'),
              )
            else ...[
              // شريط المعادلة المحاسبية الحقيقية الموحّدة
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _metricBadge(
                    'ديون قديمة',
                    '${_fmt.format(_account!.legacyPrimaryTotal - _account!.legacyOffsetTotal)} ر.ي',
                    const Color(0xFF6D28D9),
                  ),
                  _metricBadge(
                    isSup ? '+ فواتير مشتريات جديدة' : '+ مبيعات آجلة جديدة',
                    '${_fmt.format(_account!.invoicesTotal)} ر.ي',
                    const Color(0xFF0284C7),
                  ),
                  _metricBadge(
                    '- مرتجعات',
                    '${_fmt.format(_account!.returnsTotal)} ر.ي',
                    const Color(0xFFEA580C),
                  ),
                  _metricBadge(
                    '- إجمالي المسدّد (فوري + سندات)',
                    '${_fmt.format(_account!.paymentsTotal)} ر.ي',
                    const Color(0xFF059669),
                  ),
                  _metricBadge(
                    '= الصافي المتبقي الحقيقي',
                    '${_fmt.format(_account!.netBaseBalance)} ر.ي',
                    _account!.netBaseBalance > 0.01
                        ? const Color(0xFFDC2626)
                        : const Color(0xFF059669),
                    highlight: true,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_account!.lines.isEmpty)
                const Text('لا توجد حركات مسجلة.',
                    style: TextStyle(fontSize: 12, color: Colors.blueGrey))
              else
                Container(
                  constraints: const BoxConstraints(maxHeight: 240),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.blueGrey.shade100),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _account!.lines.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      // عرض الأحدث أولاً لسرعة المراجعة
                      final l =
                          _account!.lines[_account!.lines.length - 1 - idx];
                      final isPayment = l.source == 'payment';
                      final isReturn = l.source == 'return';
                      final isLegacy = l.source == 'legacy';
                      final color = isPayment
                          ? const Color(0xFF059669)
                          : (isReturn
                              ? Colors.deepOrange
                              : (isLegacy
                                  ? const Color(0xFF6D28D9)
                                  : const Color(0xFF0284C7)));
                      final amt = l.credit > 0 ? l.credit : l.debit;

                      return ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        leading: Icon(
                          isPayment
                              ? Icons.payments_rounded
                              : (isReturn
                                  ? Icons.keyboard_return_rounded
                                  : (isLegacy
                                      ? Icons.history_edu_rounded
                                      : Icons.receipt_long_rounded)),
                          color: color,
                          size: 18,
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${l.docType} ${l.docNumber != '-' ? '(${l.docNumber})' : ''}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 12),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (l.attachmentImagePath != null &&
                                l.attachmentImagePath!.isNotEmpty)
                              OriginalDocumentThumbnailBadge(
                                imagePath: l.attachmentImagePath,
                                title: '${widget.partyName} — ${l.docNumber}',
                                subtitle: l.docDate,
                                compact: true,
                              ),
                          ],
                        ),
                        subtitle: Text(
                          '${l.docDate} • ${l.description}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 11, color: Colors.blueGrey),
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '${isPayment || isReturn ? '-' : '+'}${_fmt.format(amt)} ر.ي',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: color,
                              ),
                            ),
                            Text(
                              'الرصيد: ${_fmt.format(l.runningBalance)}',
                              style: const TextStyle(
                                  fontSize: 10, color: Colors.grey),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (_account!.netBaseBalance > 0.01)
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF059669),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.payments_rounded, size: 16),
                      label: Text(isSup
                          ? 'تسديد دفعة الآن وخصمها فوراً'
                          : 'تحصيل دفعة الآن وخصمها فوراً'),
                      onPressed: () async {
                        final receipt = await showSettlePartyDebtDialog(
                          context,
                          partyType: widget.partyType,
                          partyId: widget.partyId,
                          partyName: widget.partyName,
                          currentBalance: _account!.netBaseBalance,
                          userId: widget.userId,
                        );
                        if (receipt != null && mounted) {
                          await _load();
                          widget.onSettled?.call();
                        }
                      },
                    )
                  else
                    const Chip(
                      avatar: Icon(Icons.verified_rounded, size: 16, color: Color(0xFF059669)),
                      backgroundColor: Color(0xFFECFDF5),
                      label: Text(
                        'الحساب مسدّد بالكامل ✓',
                        style: TextStyle(color: Color(0xFF065F46), fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _metricBadge(String label, String value, Color color,
      {bool highlight = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: highlight ? color : color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              color: highlight ? Colors.white70 : Colors.blueGrey,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.bold,
              color: highlight ? Colors.white : color,
            ),
          ),
        ],
      ),
    );
  }
}
