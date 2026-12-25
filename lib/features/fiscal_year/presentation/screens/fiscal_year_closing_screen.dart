// شاشة إقفال وترحيل السنة المالية (Year-End Fiscal Rollover) - PharmaOS
// مقفلة للمدير فقط (Owner/Admin) مع أخذ نسخة احتياطية إلزامية قبل الإقفال
// وعرض أرشيف السنوات المقفلة ولقطاتها الافتتاحية والختامية بالكامل.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../accounting/data/repositories/general_ledger_repository_impl.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../data/fiscal_year_closing_service.dart';

class FiscalYearClosingScreen extends ConsumerStatefulWidget {
  const FiscalYearClosingScreen({super.key});

  @override
  ConsumerState<FiscalYearClosingScreen> createState() => _FiscalYearClosingScreenState();
}

class _FiscalYearClosingScreenState extends ConsumerState<FiscalYearClosingScreen> {
  final _fmt = NumberFormat('#,##0.##', 'en_US');
  late final FiscalYearClosingService _service;

  bool _isLoading = true;
  bool _isClosing = false;
  String? _error;
  List<FiscalYearEntity> _years = [];
  Map<String, FiscalYearSnapshotEntity> _snapshotsByYear = {};
  FiscalYearClosingPreview? _preview;
  String _selectedYearCode = '${DateTime.now().year}';

  @override
  void initState() {
    super.initState();
    final db = sl<AppDatabase>();
    _service = FiscalYearClosingService(db, GeneralLedgerRepositoryImpl(db));
    AppRefreshBus.version.addListener(_onBusRefresh);
    _loadData();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    super.dispose();
  }

  void _onBusRefresh() {
    if (mounted && !_isClosing) {
      _loadData();
    }
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final openYear = await _service.ensureCurrentOpenYear();
      final years = await _service.listFiscalYears();
      final snaps = await _service.listSnapshots();
      final snapMap = <String, FiscalYearSnapshotEntity>{
        for (final s in snaps) s.yearCode: s,
      };
      final activeCode = years.any((y) => y.yearCode == _selectedYearCode && !y.isClosed)
          ? _selectedYearCode
          : openYear.yearCode;
      final preview = await _service.previewClosing(yearCode: activeCode);

      if (mounted) {
        setState(() {
          _years = years;
          _snapshotsByYear = snapMap;
          _selectedYearCode = activeCode;
          _preview = preview;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'تعذر تحميل بيانات السنة المالية: $e';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _confirmAndExecuteRollover() async {
    final user = ref.read(authNotifierProvider).user;
    if (user == null || !RoleGuard.isAdminRole(user.role)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Colors.red,
          content: Text('🔒 إقفال وترحيل السنة المالية محصور بالمدير العام فقط (Owner/Admin).'),
        ),
      );
      return;
    }

    final preview = _preview;
    if (preview == null || preview.isAlreadyClosed) return;

    final passCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    bool obscure = true;
    String? errText;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                const Icon(Icons.lock_clock_rounded, color: Color(0xFFDC2626), size: 26),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('تأكيد إقفال وترحيل السنة المالية ${preview.yearCode} ← ${preview.nextYearCode}'),
                ),
              ],
            ),
            content: SizedBox(
              width: 500,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'سيقوم النظام داخل معاملة ذرّية واحدة بما يلي:',
                          style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF991B1B), fontSize: 13),
                        ),
                        const SizedBox(height: 6),
                        Text('1. أخذ نسخة احتياطية إلزامية والتحقق من سلامتها قبل أي تعديل.', style: TextStyle(fontSize: 12, color: Colors.grey.shade800)),
                        Text('2. ترحيل صافي الربح (${_fmt.format(preview.incomeStatement.netProfit)} ر.ي) بقيد متوازن إلى الأرباح المحتجزة / ضمار المحل (3201).', style: TextStyle(fontSize: 12, color: Colors.grey.shade800)),
                        Text('3. تثبيت لقطة أرصدة افتتاحية كاملة للسنة ${preview.nextYearCode} بدون أي مضاعفة أو ضياع.', style: TextStyle(fontSize: 12, color: Colors.grey.shade800)),
                        Text('4. قفل السنة ${preview.yearCode} نهائياً ضد أي تعديل أو حذف مع إبقاء تقاريرها متاحة للأرشيف.', style: TextStyle(fontSize: 12, color: Colors.grey.shade800)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظات الإقفال السنوي (اختياري)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: passCtrl,
                    obscureText: obscure,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: 'أدخل كلمة مرور المدير العام للتأكيد النهائي *',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      errorText: errText,
                      prefixIcon: const Icon(Icons.password_rounded, size: 18),
                      suffixIcon: IconButton(
                        icon: Icon(obscure ? Icons.visibility : Icons.visibility_off, size: 18),
                        onPressed: () => setDialogState(() => obscure = !obscure),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
                icon: const Icon(Icons.verified_rounded, size: 18),
                label: const Text('اعتماد الإقفال والترحيل الآن'),
                onPressed: () {
                  if (passCtrl.text.trim().isEmpty) {
                    setDialogState(() => errText = 'كلمة مرور المدير مطلوبة لتنفيذ الإقفال السنوي');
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
      setState(() => _isClosing = true);
      try {
        final result = await _service.closeAndRolloverFiscalYear(
          yearCode: preview.yearCode,
          actingUserId: user.id,
          actingRole: user.role,
          adminPassword: passCtrl.text.trim(),
          requireAdminPassword: true,
          notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
        );
        await _loadData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF059669),
              duration: const Duration(seconds: 6),
              content: Text(
                '✅ تم إقفال السنة المالية ${result.closedYear.yearCode} وترحيل الأرصدة إلى ${result.newOpenYear.yearCode} بنجاح '
                '(قيد إقفال #${result.closingJournalEntryId} | نسخة احتياطية محفوظة)',
              ),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.red.shade800,
              duration: const Duration(seconds: 6),
              content: Text(e.toString().replaceAll('Exception: ', '')),
            ),
          );
        }
      } finally {
        if (mounted) setState(() => _isClosing = false);
      }
    }

    Future.delayed(const Duration(milliseconds: 300), () {
      passCtrl.dispose();
      notesCtrl.dispose();
    });
  }

  void _showSnapshotDialog(FiscalYearEntity year, FiscalYearSnapshotEntity snap) {
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              const Icon(Icons.inventory_rounded, color: Color(0xFF0284C7)),
              const SizedBox(width: 8),
              Expanded(child: Text('أرشيف ولقطة أرصدة السنة ${year.yearCode} ← ${snap.nextYearCode}')),
            ],
          ),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _kvRow('فترة السنة المقفلة', '${year.startDate} إلى ${year.endDate}'),
                  _kvRow('المدير المعتمد للإقفال', year.closedByName ?? '-'),
                  _kvRow('رقم قيد الإقفال المتوازن', '#${year.closingJournalEntryId ?? '-'}'),
                  const Divider(),
                  _kvRow('المخزون المرحّل (بالتكلفة)', '${_fmt.format(snap.inventoryCostValue)} ر.ي (${snap.inventoryBatchesCount} دفعة / ${snap.inventoryTotalQty} وحدة)'),
                  _kvRow('ذمم العملاء (المدينون)', '${_fmt.format(snap.customerReceivables)} ر.ي'),
                  _kvRow('أرصدة العملاء الدائنة', '${_fmt.format(snap.customerCredits)} ر.ي'),
                  _kvRow('ذمم الموردين (الدائنون)', '${_fmt.format(snap.supplierPayables)} ر.ي'),
                  _kvRow('النقدية بالصندوق (الدرج)', '${_fmt.format(snap.cashInDrawer)} ر.ي'),
                  _kvRow('إجمالي المحافظ الإلكترونية', '${_fmt.format(snap.walletsTotal)} ر.ي'),
                  _kvRow('الأصول الثابتة', '${_fmt.format(snap.fixedAssetsValue)} ر.ي'),
                  const Divider(),
                  _kvRow('ضمار المحل قبل الإقفال', '${_fmt.format(snap.ownerCapitalBefore)} ر.ي'),
                  _kvRow('صافي الربح/الخسارة المرحّل', '${_fmt.format(snap.netProfitClosed)} ر.ي', bold: true),
                  _kvRow('ضمار المحل بعد الإقفال (افتتاحي ${snap.nextYearCode})', '${_fmt.format(snap.ownerCapitalAfter)} ر.ي', bold: true),
                  if (year.backupFilePath != null && year.backupFilePath!.isNotEmpty) ...[
                    const Divider(),
                    _kvRow('مسار النسخة الاحتياطية قبل الإقفال', year.backupFilePath!),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  Widget _kvRow(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(label, style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.left,
              style: TextStyle(
                fontWeight: bold ? FontWeight.bold : FontWeight.w600,
                fontSize: 13,
                color: const Color(0xFF0F172A),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authNotifierProvider).user;
    final isAdmin = user != null && RoleGuard.isAdminRole(user.role);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('إقفال وترحيل السنة المالية (Year-End Rollover)'),
          backgroundColor: const Color(0xFF0F172A),
          foregroundColor: Colors.white,
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'تحديث الأرصدة',
              onPressed: _isClosing ? null : _loadData,
            ),
          ],
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline, color: Colors.red, size: 48),
                        const SizedBox(height: 10),
                        Text(_error!, style: const TextStyle(color: Colors.red)),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _loadData, child: const Text('إعادة المحاولة')),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_preview != null) _buildPreviewSection(_preview!, isAdmin),
                        const SizedBox(height: 24),
                        _buildYearsArchiveSection(),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _buildPreviewSection(FiscalYearClosingPreview p, bool isAdmin) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0284C7).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.event_repeat_rounded, color: Color(0xFF0284C7), size: 28),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'السنة المالية المفتوحة: ${p.yearCode} (الترحيل إلى ${p.nextYearCode})',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                    ),
                    Text(
                      'الفترة المحاسبية: ${p.startDate} حتى ${p.endDate} — قفل برمجي آمن + نسخة احتياطية إلزامية',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                    ),
                  ],
                ),
              ),
              if (isAdmin && !p.isAlreadyClosed)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  ),
                  onPressed: _isClosing ? null : _confirmAndExecuteRollover,
                  icon: _isClosing
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.lock_rounded),
                  label: Text(_isClosing ? 'جاري النسخ الاحتياطي والإقفال...' : 'إقفال وترحيل السنة ${p.yearCode}'),
                )
              else if (!isAdmin)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_outline, size: 16, color: Color(0xFF92400E)),
                      SizedBox(width: 6),
                      Text('الإقفال محصور بالمدير فقط', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF92400E))),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _statCard('صافي مبيعات السنة', '${_fmt.format(p.incomeStatement.netSales)} ر.ي', Colors.teal),
              _statCard('صافي ربح السنة (يُرحّل لـ 3201)', '${_fmt.format(p.incomeStatement.netProfit)} ر.ي',
                  p.incomeStatement.netProfit >= 0 ? Colors.green.shade700 : Colors.red.shade700),
              _statCard('المخزون المرحّل (${p.activeBatchesCount} دفعة)', '${_fmt.format(p.balanceSheet.inventoryCostValue)} ر.ي', Colors.indigo),
              _statCard('ذمم العملاء (${p.openCustomersCount})', '${_fmt.format(p.balanceSheet.customerReceivables)} ر.ي', Colors.blue.shade700),
              _statCard('ذمم الموردين (${p.openSuppliersCount})', '${_fmt.format(p.balanceSheet.supplierPayables)} ر.ي', Colors.deepOrange),
              _statCard('الصندوق + المحافظ', '${_fmt.format(p.balanceSheet.cashInDrawer + p.balanceSheet.walletsTotal)} ر.ي', Colors.cyan.shade800),
              _statCard('ضمار المحل قبل ← بعد', '${_fmt.format(p.ownerCapitalBefore)} ← ${_fmt.format(p.ownerCapitalAfter)} ر.ي', Colors.purple.shade700),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statCard(String title, String value, Color color) {
    return Container(
      width: 245,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 12, color: Colors.grey.shade700, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: color)),
        ],
      ),
    );
  }

  Widget _buildYearsArchiveSection() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.history_edu_rounded, color: Color(0xFF0F172A)),
              SizedBox(width: 8),
              Text(
                'سجل وأرشيف السنوات المالية (المفتوحة والمقفلة)',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_years.isEmpty)
            const Text('لا توجد سنوات مالية مسجلة بعد.')
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _years.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (ctx, i) {
                final y = _years[i];
                final snap = _snapshotsByYear[y.yearCode];
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: y.isClosed ? Colors.red.shade50 : Colors.green.shade50,
                    child: Icon(
                      y.isClosed ? Icons.lock_rounded : Icons.lock_open_rounded,
                      color: y.isClosed ? Colors.red.shade700 : Colors.green.shade700,
                    ),
                  ),
                  title: Text(
                    '${y.label} (${y.startDate} ← ${y.endDate})',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    y.isClosed
                        ? 'مقفلة ومُرحَّلة • صافي الربح: ${_fmt.format(y.netProfit)} ر.ي • بواسطة: ${y.closedByName ?? '-'} • قيد #${y.closingJournalEntryId ?? '-'}'
                        : 'سنة مالية مفتوحة للعمليات اليومية',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: y.isClosed && snap != null
                      ? OutlinedButton.icon(
                          icon: const Icon(Icons.visibility_outlined, size: 16),
                          label: const Text('عرض لقطة الأرصدة'),
                          onPressed: () => _showSnapshotDialog(y, snap),
                        )
                      : Chip(
                          label: Text(y.isClosed ? 'مقفلة 🔒' : 'مفتوحة 🟢'),
                          backgroundColor: y.isClosed ? Colors.red.shade50 : Colors.green.shade50,
                        ),
                );
              },
            ),
        ],
      ),
    );
  }
}
