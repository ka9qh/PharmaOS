import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/services/official_date_time_service.dart';
import '../../../../core/services/shift_manager_service.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../cash_register/domain/repositories/cash_register_repository.dart';

class CashDrawerBreakdownDialog extends ConsumerStatefulWidget {
  final VoidCallback? onRefresh;

  const CashDrawerBreakdownDialog({super.key, this.onRefresh});

  static Future<void> show(BuildContext context, {VoidCallback? onRefresh}) {
    return showDialog(
      context: context,
      builder: (context) => CashDrawerBreakdownDialog(onRefresh: onRefresh),
    );
  }

  @override
  ConsumerState<CashDrawerBreakdownDialog> createState() => _CashDrawerBreakdownDialogState();
}

class _CashDrawerBreakdownDialogState extends ConsumerState<CashDrawerBreakdownDialog> {
  bool _isLoading = true;
  bool _isZeroing = false;
  bool _showFullDay = true; // افتراضياً نعرض ملخص اليوم بالكامل ليطابق «مبيعات اليوم» و«درج الصيدلية» بلا أي تضارب
  String? _statusMessage;
  bool _statusIsError = false;
  LiveShiftStats? _todayStats;
  LiveShiftStats? _shiftStats;
  ActiveShiftModel? _shift;
  List<dynamic> _todayTransactions = [];
  List<dynamic> _shiftTransactions = [];

  LiveShiftStats? get _stats => _showFullDay ? _todayStats : _shiftStats;
  List<dynamic> get _recentTransactions => _showFullDay ? _todayTransactions : _shiftTransactions;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final shift = await ShiftManagerService.getOrAutoResumeTodayShift() ??
          await ShiftManagerService.getActiveShift();
      final todayStats = await ShiftManagerService.calculateTodayFullStats();
      final shiftStats = await ShiftManagerService.getLiveStats();
      final todayTxs = await sl<CashRegisterRepository>().getTransactions(walletId: null, fullDay: true);
      final shiftTxs = await sl<CashRegisterRepository>().getTransactions(walletId: null, fullDay: false);

      if (mounted) {
        setState(() {
          _shift = shift;
          _todayStats = todayStats;
          _shiftStats = shiftStats;
          _todayTransactions = todayTxs.take(25).toList();
          _shiftTransactions = shiftTxs.take(25).toList();
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _confirmAndZeroDrawer() async {
    if (_isZeroing) return;
    final user = ref.read(authNotifierProvider).user;
    if (user == null) {
      setState(() {
        _statusMessage = '🔒 يرجى تسجيل الدخول أولاً لتنفيذ هذا الإجراء.';
        _statusIsError = true;
      });
      return;
    }

    final isDirectAdmin = RoleGuard.isAdminRole(user.role);
    final todayBal = _todayStats?.expectedCashInDrawer ?? 0.0;
    final shiftBal = _shiftStats?.expectedCashInDrawer ?? 0.0;
    final currentBal = todayBal >= shiftBal ? todayBal : shiftBal;
    if (currentBal.abs() < 0.01) {
      setState(() {
        _statusMessage = 'رصيد الدرج يساوي 0 ر.ي بالفعل ✓';
        _statusIsError = false;
      });
      return;
    }

    final reasonCtrl = TextEditingController(text: 'توريد النقدية للخزنة الرئيسية (استلام المدير)');
    final adminPassCtrl = TextEditingController();
    bool obscurePass = true;
    String? passError;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(
                  isDirectAdmin ? Icons.cleaning_services_rounded : Icons.admin_panel_settings_rounded,
                  color: const Color(0xFFDC2626),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isDirectAdmin
                        ? 'تأكيد تصفير درج الصيدلية'
                        : 'تصفير الدرج — يتطلب موافقة المدير 🔐',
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
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFCA5A5)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'المبلغ الحالي بالدرج: ${currentBal.toStringAsFixed(0)} ر.ي',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF991B1B)),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'تحويل داخلي من الدرج للخزنة ليصبح 0 ر.ي دون احتسابه مصروفاً في قائمة الدخل، مع توثيق إلزامي في سجل الرقابة (Audit Log).',
                        style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'سبب التصفير / جهة التوريد',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (!isDirectAdmin) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFCD34D)),
                    ),
                    child: const Text(
                      '⚠️ هذه العملية محصورة بالمدير العام فقط. لإتمامها من شاشة الكاشير، يرجى إدخال كلمة مرور المدير شخصياً للموافقة:',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF92400E), fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: adminPassCtrl,
                    obscureText: obscurePass,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: 'كلمة مرور المدير العام *',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      errorText: passError,
                      prefixIcon: const Icon(Icons.lock_outline, size: 18),
                      suffixIcon: IconButton(
                        icon: Icon(obscurePass ? Icons.visibility : Icons.visibility_off, size: 18),
                        onPressed: () => setDialogState(() => obscurePass = !obscurePass),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
                icon: const Icon(Icons.check_circle_outline, size: 18),
                label: Text(isDirectAdmin ? 'تأكيد تصفير الدرج إلى 0 ر.ي' : 'موافقة المدير وتصفير الدرج'),
                onPressed: () {
                  if (!isDirectAdmin && adminPassCtrl.text.trim().isEmpty) {
                    setDialogState(() => passError = 'يرجى إدخال كلمة مرور المدير العام');
                    return;
                  }
                  Navigator.pop(ctx, true);
                },
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed == true && mounted) {
      setState(() {
        _isZeroing = true;
        _statusMessage = null;
      });
      try {
        final res = await ShiftManagerService.zeroCashDrawer(
          actingUserId: user.id,
          actingUserName: user.fullName,
          actingRole: user.role,
          approvingAdminPassword: isDirectAdmin ? null : adminPassCtrl.text.trim(),
          reason: reasonCtrl.text.trim().isEmpty ? 'تصفير الدرج وتوريد للخزنة' : reasonCtrl.text.trim(),
        );
        await _loadData();
        widget.onRefresh?.call();
        if (mounted) {
          final successText =
              '✅ تم تصفير الدرج بموافقة المدير (${res.approvedByAdminName}) — سُحب ${res.withdrawnAmount.toStringAsFixed(0)} ر.ي وأصبح الرصيد 0 ر.ي';
          setState(() {
            _isZeroing = false;
            _statusMessage = successText;
            _statusIsError = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF059669),
              content: Text(successText),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          final errText = e.toString().replaceAll('Exception: ', '').replaceAll('AppException: ', '');
          setState(() {
            _isZeroing = false;
            _statusMessage = errText;
            _statusIsError = true;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.red.shade800,
              content: Text(errText),
            ),
          );
        }
      }
    }
    Future.delayed(const Duration(milliseconds: 300), () {
      reasonCtrl.dispose();
      adminPassCtrl.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        backgroundColor: Colors.white,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: _isLoading
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(40),
                      child: CircularProgressIndicator(),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Header
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0284C7).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.point_of_sale, color: Color(0xFF0284C7), size: 24),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'تفصيل رصيد درج الصيدلية (الكاشير)',
                                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _shift != null
                                      ? 'الوردية #${_shift!.id} | الكاشير: ${_shift!.cashierName} | البدء: ${OfficialDateTimeService.formatDateArabicWithDay(_shift!.startTime)}'
                                      : 'لا توجد وردية نشطة حالياً',
                                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.refresh, color: Color(0xFF64748B)),
                            tooltip: 'تحديث الحسابات',
                            onPressed: _loadData,
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, color: Color(0xFF64748B)),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Divider(height: 1, color: Color(0xFFE2E8F0)),
                      if (_statusMessage != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: _statusIsError ? const Color(0xFFFEF2F2) : const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _statusIsError ? const Color(0xFFFCA5A5) : const Color(0xFF6EE7B7),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                _statusIsError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
                                size: 18,
                                color: _statusIsError ? const Color(0xFFDC2626) : const Color(0xFF059669),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _statusMessage!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: _statusIsError ? const Color(0xFF991B1B) : const Color(0xFF065F46),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),

                      // محول العرض الذكي: اليوم بالكامل مقابل الوردية الحالية فقط
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => setState(() => _showFullDay = true),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  decoration: BoxDecoration(
                                    color: _showFullDay ? const Color(0xFF0284C7) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    'ملخص اليوم بالكامل (تطابق فوري مع مبيعات اليوم)',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: _showFullDay ? Colors.white : const Color(0xFF475569),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => setState(() => _showFullDay = false),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  decoration: BoxDecoration(
                                    color: !_showFullDay ? const Color(0xFF0F172A) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    _shift != null ? 'الوردية الحالية (#${_shift!.shiftNumber}) فقط' : 'الفترة الحالية فقط',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: !_showFullDay ? Colors.white : const Color(0xFF475569),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Formula Cards Grid
                      if (_stats != null) ...[
                        Row(
                          children: [
                            Expanded(
                              child: _buildMetricTile(
                                label: _showFullDay ? 'الرصيد المرحّل قبل اليوم' : 'العهدة الافتتاحية للوردية',
                                amount: _stats!.openingCash,
                                icon: Icons.lock_open,
                                color: const Color(0xFF6366F1),
                                badgeText: _showFullDay ? 'مرحّل سابق' : 'رصيد البداية',
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildMetricTile(
                                label: _showFullDay ? 'المبيعات النقدية اليوم (+)' : 'مبيعات الوردية النقدية (+)',
                                amount: _stats!.totalCashSales,
                                icon: Icons.arrow_downward,
                                color: const Color(0xFF10B981),
                                badgeText: '+ وارد للدرج',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _buildMetricTile(
                                label: 'المرتجعات النقدية (-)',
                                amount: _stats!.cashReturnsAmount,
                                icon: Icons.keyboard_return,
                                color: const Color(0xFFF59E0B),
                                badgeText: '- منصرف نقدي',
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildMetricTile(
                                label: 'المصروفات ودفعات الموردين (-)',
                                amount: _stats!.totalExpensesAmount +
                                    _stats!.totalVendorPaymentsAmount +
                                    _stats!.cashPurchasesAmount,
                                icon: Icons.arrow_upward,
                                color: const Color(0xFFEF4444),
                                badgeText: '- منصرف نقدي',
                              ),
                            ),
                          ],
                        ),
                        if (_stats!.cashCustomerPayments > 0 || _stats!.cashVendorReturns > 0) ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: _buildMetricTile(
                                  label: 'تحصيل ديون العملاء نقداً (+)',
                                  amount: _stats!.cashCustomerPayments,
                                  icon: Icons.payments_outlined,
                                  color: const Color(0xFF0D9488),
                                  badgeText: '+ وارد للدرج',
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _buildMetricTile(
                                  label: 'استرداد مرتجع موردين (+)',
                                  amount: _stats!.cashVendorReturns,
                                  icon: Icons.assignment_returned_outlined,
                                  color: const Color(0xFF2563EB),
                                  badgeText: '+ وارد للدرج',
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 14),

                        // Total Net In Drawer Big Banner
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                              begin: Alignment.topRight,
                              end: Alignment.bottomLeft,
                            ),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.15),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981).withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(Icons.account_balance_wallet, color: Color(0xFF34D399), size: 28),
                              ),
                              const SizedBox(width: 14),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'صافي النقد المتوقع بالدرج الآن (=)',
                                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13, fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      '(العهدة الافتتاحية + المبيعات النقدية - المرتجعات - المصروفات)',
                                      style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                '${_stats!.expectedCashInDrawer.toStringAsFixed(0)} ر.ي',
                                style: const TextStyle(
                                  color: Color(0xFF34D399),
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 14),
                      const Text(
                        'آخر الحركات النقدية بالدرج:',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF334155)),
                      ),
                      const SizedBox(height: 8),

                      // Transactions List
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: _recentTransactions.isEmpty
                              ? const Center(
                                  child: Text('لا توجد حركات مسجلة بالدرج حتى الآن', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                                )
                              : ListView.separated(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  itemCount: _recentTransactions.length,
                                  separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                                  itemBuilder: (context, index) {
                                    final tx = _recentTransactions[index];
                                    final isIncome = tx.type == 'IN';
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 6),
                                      child: Row(
                                        children: [
                                          Icon(
                                            isIncome ? Icons.arrow_downward : Icons.arrow_upward,
                                            size: 16,
                                            color: isIncome ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              tx.description,
                                              style: const TextStyle(fontSize: 12, color: Color(0xFF1E293B)),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          Text(
                                            '${isIncome ? '+' : '-'}${tx.amount.toStringAsFixed(0)} ر.ي',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: isIncome ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ),

                      const SizedBox(height: 14),
                      Row(
                        children: [
                          if (ref.watch(authNotifierProvider).user != null)
                            OutlinedButton.icon(
                              onPressed: _confirmAndZeroDrawer,
                              icon: Icon(
                                RoleGuard.isAdminRole(ref.watch(authNotifierProvider).user!.role)
                                    ? Icons.cleaning_services_rounded
                                    : Icons.lock_person_rounded,
                                size: 17,
                              ),
                              label: Text(
                                RoleGuard.isAdminRole(ref.watch(authNotifierProvider).user!.role)
                                    ? 'تصفير الدرج (توريد للخزنة)'
                                    : 'تصفير الدرج (بموافقة المدير 🔐)',
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: RoleGuard.isAdminRole(ref.watch(authNotifierProvider).user!.role)
                                    ? const Color(0xFFDC2626)
                                    : const Color(0xFFB45309),
                                side: BorderSide(
                                  color: RoleGuard.isAdminRole(ref.watch(authNotifierProvider).user!.role)
                                      ? const Color(0xFFFCA5A5)
                                      : const Color(0xFFFCD34D),
                                ),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              ),
                            ),
                          const Spacer(),
                          FilledButton.tonal(
                            onPressed: () => Navigator.of(context).pop(),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                            ),
                            child: const Text('إغلاق'),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildMetricTile({
    required String label,
    required double amount,
    required IconData icon,
    required Color color,
    required String badgeText,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(badgeText, style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: color)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${amount.toStringAsFixed(0)} ر.ي',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: color),
          ),
        ],
      ),
    );
  }
}
