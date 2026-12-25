// شاشة إقفال وترحيل السنة المالية الاحترافية (Year-End Fiscal Rollover Center) - PharmaOS
// تعرض مراجعة محاسبية كاملة قبل الإقفال:
// 1. الأرباح والخسائر والمصروفات التفصيلية والعجز والفروقات والمخزون المنتهي
// 2. ما سنبدأ به السنة الجديدة (المخزون، الدرج والمحافظ، ذمم العملاء والموردين، الأصول، وضمار المحل)
// 3. خيارات الترحيل (تسمية السنة الجديدة، وجهة ترحيل صافي الربح 3201/3101، ملاحظات المدقق، وقائمة تحقق)
// 4. أرشيف السنوات المقفلة + طباعة/تصدير تقرير إقفال السنة PDF

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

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

class _FiscalYearClosingScreenState extends ConsumerState<FiscalYearClosingScreen>
    with SingleTickerProviderStateMixin {
  final _fmt = NumberFormat('#,##0.##', 'en_US');
  late final FiscalYearClosingService _service;
  late final TabController _tabController;

  final TextEditingController _nextYearLabelCtrl = TextEditingController();
  final TextEditingController _auditorNotesCtrl = TextEditingController();

  bool _isLoading = true;
  bool _isClosing = false;
  bool _isExportingPdf = false;
  String? _error;
  List<FiscalYearEntity> _years = [];
  Map<String, FiscalYearSnapshotEntity> _snapshotsByYear = {};
  FiscalYearClosingPreview? _preview;
  String _selectedYearCode = '${DateTime.now().year}';

  // خيارات المراجعة والترحيل القابلة للتخصيص
  FiscalYearProfitTarget _profitTarget = FiscalYearProfitTarget.retainedEarnings3201;
  bool _reviewedDeficits = false;
  bool _reviewedOpeningBalances = false;
  bool _reviewedDebtsAndWallets = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    final db = sl<AppDatabase>();
    _service = FiscalYearClosingService(db, GeneralLedgerRepositoryImpl(db));
    AppRefreshBus.version.addListener(_onBusRefresh);
    _loadData();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    _tabController.dispose();
    _nextYearLabelCtrl.dispose();
    _auditorNotesCtrl.dispose();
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
          if (_nextYearLabelCtrl.text.trim().isEmpty ||
              _nextYearLabelCtrl.text.startsWith('السنة المالية ')) {
            _nextYearLabelCtrl.text = 'السنة المالية ${preview.nextYearCode}';
          }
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

  Future<void> _exportClosingReviewPdf({
    FiscalYearClosingPreview? preview,
    FiscalYearEntity? archivedYear,
    FiscalYearSnapshotEntity? archivedSnap,
  }) async {
    if (_isExportingPdf) return;
    setState(() => _isExportingPdf = true);
    try {
      pw.Font? arabicFont;
      try {
        final fontData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
        arabicFont = pw.Font.ttf(fontData);
      } catch (_) {}
      final theme = arabicFont != null ? pw.ThemeData.withFont(base: arabicFont, bold: arabicFont) : null;

      final doc = pw.Document();
      final nowStr = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());

      if (archivedYear != null && archivedSnap != null) {
        final incMap = (archivedSnap.details['income_statement'] as Map?)?.cast<String, dynamic>() ?? {};
        final defMap = (archivedSnap.details['deficits_and_expiry'] as Map?)?.cast<String, dynamic>() ?? {};
        doc.addPage(
          pw.MultiPage(
            pageFormat: PdfPageFormat.a4,
            theme: theme,
            textDirection: pw.TextDirection.rtl,
            build: (_) => [
              pw.Text(
                'تقرير أرشيف وإقفال السنة المالية ${archivedYear.yearCode} -> ${archivedSnap.nextYearCode}',
                style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                'الفترة: ${archivedYear.startDate} إلى ${archivedYear.endDate} | المعتمد: ${archivedYear.closedByName ?? '-'} | قيد الإقفال: #${archivedYear.closingJournalEntryId ?? '-'}',
                style: const pw.TextStyle(fontSize: 10),
              ),
              pw.Text('تاريخ الطباعة: $nowStr', style: const pw.TextStyle(fontSize: 9)),
              pw.Divider(),
              pw.Text('أولاً: ملخص الأرباح والخسائر والعجز', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 6),
              pw.TableHelper.fromTextArray(
                headers: ['البند المحاسبي', 'القيمة (ر.ي)'],
                data: [
                  ['إجمالي المبيعات', _fmt.format((incMap['sales_total'] as num?)?.toDouble() ?? 0)],
                  ['مرتجعات المبيعات', _fmt.format((incMap['returns_total'] as num?)?.toDouble() ?? 0)],
                  ['صافي المبيعات', _fmt.format((incMap['net_sales'] as num?)?.toDouble() ?? 0)],
                  ['صافي تكلفة البضاعة المباعة (COGS)', _fmt.format((incMap['net_cogs'] as num?)?.toDouble() ?? 0)],
                  ['المصروفات التشغيلية', _fmt.format((incMap['operating_expenses'] as num?)?.toDouble() ?? 0)],
                  ['عجز وفروقات الورديات', _fmt.format((defMap['shift_shortages_total'] as num?)?.toDouble() ?? 0)],
                  ['قيمة المخزون المنتهي الصلاحية', _fmt.format((defMap['expired_inventory_value'] as num?)?.toDouble() ?? 0)],
                  ['صافي الربح / الخسارة المرحّل', _fmt.format(archivedSnap.netProfitClosed)],
                ],
              ),
              pw.SizedBox(height: 14),
              pw.Text('ثانياً: الأرصدة الافتتاحية المرحّلة للسنة ${archivedSnap.nextYearCode}', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 6),
              pw.TableHelper.fromTextArray(
                headers: ['بند الرصيد الافتتاحي', 'القيمة / التفاصيل'],
                data: [
                  ['المخزون بالتكلفة', '${_fmt.format(archivedSnap.inventoryCostValue)} ر.ي (${archivedSnap.inventoryBatchesCount} دفعة / ${archivedSnap.inventoryTotalQty} وحدة)'],
                  ['النقدية في الدرج', '${_fmt.format(archivedSnap.cashInDrawer)} ر.ي'],
                  ['إجمالي المحافظ الإلكترونية', '${_fmt.format(archivedSnap.walletsTotal)} ر.ي'],
                  ['ذمم العملاء (المدينون)', '${_fmt.format(archivedSnap.customerReceivables)} ر.ي'],
                  ['ذمم الموردين (الدائنون)', '${_fmt.format(archivedSnap.supplierPayables)} ر.ي'],
                  ['الأصول الثابتة', '${_fmt.format(archivedSnap.fixedAssetsValue)} ر.ي'],
                  ['ضمار المحل قبل الإقفال', '${_fmt.format(archivedSnap.ownerCapitalBefore)} ر.ي'],
                  ['ضمار المحل الافتتاحي للسنة ${archivedSnap.nextYearCode}', '${_fmt.format(archivedSnap.ownerCapitalAfter)} ر.ي'],
                ],
              ),
            ],
          ),
        );
      } else if (preview != null) {
        final inc = preview.incomeStatement;
        final bs = preview.balanceSheet;
        doc.addPage(
          pw.MultiPage(
            pageFormat: PdfPageFormat.a4,
            theme: theme,
            textDirection: pw.TextDirection.rtl,
            build: (_) => [
              pw.Text(
                'تقرير مراجعة إقفال وترحيل السنة المالية ${preview.yearCode} -> ${preview.nextYearCode}',
                style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 4),
              pw.Text('الفترة: ${preview.startDate} حتى ${preview.endDate} | تاريخ الاستخراج: $nowStr', style: const pw.TextStyle(fontSize: 10)),
              pw.Divider(),
              pw.Text('1. الأرباح والخسائر والعجز خلال السنة ${preview.yearCode}', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 6),
              pw.TableHelper.fromTextArray(
                headers: ['البند المحاسبي', 'التفاصيل / القيمة'],
                data: [
                  ['إجمالي المبيعات (${preview.salesInvoicesCount} فاتورة)', '${_fmt.format(inc.salesTotal)} ر.ي'],
                  ['مرتجعات المبيعات (${preview.returnsCount} حركة)', '${_fmt.format(inc.returnsTotal)} ر.ي'],
                  ['الخصومات الممنوحة', '${_fmt.format(preview.totalDiscountsGiven)} ر.ي'],
                  ['صافي المبيعات', '${_fmt.format(inc.netSales)} ر.ي'],
                  ['صافي تكلفة البضاعة المباعة (COGS)', '${_fmt.format(inc.netCogs)} ر.ي'],
                  ['مجمل الربح', '${_fmt.format(inc.grossProfit)} ر.ي'],
                  ['المصروفات التشغيلية (${preview.expensesCount} سند)', '${_fmt.format(inc.operatingExpenses)} ر.ي'],
                  ['عجز وفروقات الورديات (${preview.shiftShortagesCount} قيد)', '${_fmt.format(preview.shiftShortagesTotal)} ر.ي'],
                  ['المخزون المنتهي الصلاحية (${preview.expiredBatchesCount} دفعة)', '${_fmt.format(preview.expiredInventoryValue)} ر.ي'],
                  ['صافي الربح / الخسارة القابل للترحيل', '${_fmt.format(inc.netProfit)} ر.ي'],
                ],
              ),
              pw.SizedBox(height: 14),
              pw.Text('2. الأرصدة الافتتاحية التي سنبدأ بها السنة ${preview.nextYearCode}', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 6),
              pw.TableHelper.fromTextArray(
                headers: ['البند الافتتاحي', 'القيمة المرحلة'],
                data: [
                  ['إجمالي المخزون (${preview.activeBatchesCount} دفعة / ${preview.totalInventoryQty} وحدة)', '${_fmt.format(bs.inventoryCostValue)} ر.ي'],
                  ['المخزون الصالح فقط (بعد استبعاد المنتهي)', '${_fmt.format(preview.healthyInventoryCostValue)} ر.ي'],
                  ['النقدية في درج الصيدلية', '${_fmt.format(bs.cashInDrawer)} ر.ي'],
                  ['إجمالي المحافظ الإلكترونية (${bs.walletBreakdown.length})', '${_fmt.format(bs.walletsTotal)} ر.ي'],
                  ['ذمم العملاء المدينين (${preview.openCustomersCount})', '${_fmt.format(bs.customerReceivables)} ر.ي'],
                  ['ذمم الموردين الدائنين (${preview.openSuppliersCount})', '${_fmt.format(bs.supplierPayables)} ر.ي'],
                  ['الأصول الثابتة', '${_fmt.format(bs.fixedAssetsValue)} ر.ي'],
                  ['ضمار المحل قبل الترحيل', '${_fmt.format(preview.ownerCapitalBefore)} ر.ي'],
                  ['ضمار المحل الافتتاحي للسنة ${preview.nextYearCode}', '${_fmt.format(preview.ownerCapitalAfter)} ر.ي'],
                ],
              ),
            ],
          ),
        );
      }

      await Printing.layoutPdf(
        name: archivedYear != null
            ? 'PharmaOS_FiscalYear_${archivedYear.yearCode}.pdf'
            : 'PharmaOS_FiscalReview_${preview?.yearCode ?? ''}.pdf',
        onLayout: (_) async => doc.save(),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: Colors.red.shade800, content: Text('تعذر تصدير تقرير PDF: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingPdf = false);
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

    final options = FiscalYearRolloverOptions(
      nextYearLabel: _nextYearLabelCtrl.text.trim().isEmpty
          ? 'السنة المالية ${preview.nextYearCode}'
          : _nextYearLabelCtrl.text.trim(),
      profitTarget: _profitTarget,
      notes: _auditorNotesCtrl.text.trim().isEmpty ? null : _auditorNotesCtrl.text.trim(),
    );

    final passCtrl = TextEditingController();
    final dialogNotesCtrl = TextEditingController(text: _auditorNotesCtrl.text.trim());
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
              width: 540,
              child: SingleChildScrollView(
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
                          Text('2. ترحيل صافي الربح (${_fmt.format(preview.incomeStatement.netProfit)} ر.ي) بقيد متوازن إلى ${options.targetAccountLabel}.', style: TextStyle(fontSize: 12, color: Colors.grey.shade800)),
                          Text('3. تثبيت لقطة أرصدة افتتاحية كاملة لـ «${options.nextYearLabel}» بدون أي مضاعفة أو ضياع.', style: TextStyle(fontSize: 12, color: Colors.grey.shade800)),
                          Text('4. قفل السنة ${preview.yearCode} نهائياً ضد أي تعديل أو حذف مع إبقاء تقاريرها متاحة للأرشيف.', style: TextStyle(fontSize: 12, color: Colors.grey.shade800)),
                          if (preview.expiredBatchesCount > 0 || preview.shiftShortagesTotal > 0) ...[
                            const SizedBox(height: 6),
                            Text(
                              '⚠️ تنبيه مراجعة: عجز ورديات (${_fmt.format(preview.shiftShortagesTotal)} ر.ي) | دفعات منتهية (${preview.expiredBatchesCount} بقيمة ${_fmt.format(preview.expiredInventoryValue)} ر.ي).',
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFFB45309)),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: dialogNotesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'ملاحظات الإقفال والمراجع السنوي (اختياري)',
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
        final finalOpts = FiscalYearRolloverOptions(
          nextYearLabel: options.nextYearLabel,
          profitTarget: _profitTarget,
          notes: dialogNotesCtrl.text.trim().isEmpty ? null : dialogNotesCtrl.text.trim(),
        );
        final result = await _service.closeAndRolloverFiscalYear(
          yearCode: preview.yearCode,
          actingUserId: user.id,
          actingRole: user.role,
          adminPassword: passCtrl.text.trim(),
          requireAdminPassword: true,
          options: finalOpts,
        );
        _auditorNotesCtrl.clear();
        await _loadData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF059669),
              duration: const Duration(seconds: 6),
              content: Text(
                '✅ تم إقفال السنة المالية ${result.closedYear.yearCode} وترحيل الأرصدة إلى ${result.newOpenYear.label} بنجاح '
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
      dialogNotesCtrl.dispose();
    });
  }

  void _showSnapshotDialog(FiscalYearEntity year, FiscalYearSnapshotEntity snap) {
    final defMap = (snap.details['deficits_and_expiry'] as Map?)?.cast<String, dynamic>() ?? {};
    final optMap = (snap.details['rollover_options'] as Map?)?.cast<String, dynamic>() ?? {};
    final walletsList = (snap.details['wallets'] as List?) ?? [];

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
            width: 580,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _kvRow('فترة السنة المقفلة', '${year.startDate} إلى ${year.endDate}'),
                  _kvRow('المدير المعتمد للإقفال', year.closedByName ?? '-'),
                  _kvRow('رقم قيد الإقفال المتوازن', '#${year.closingJournalEntryId ?? '-'}'),
                  if ((optMap['profit_target_label'] ?? '').toString().isNotEmpty)
                    _kvRow('وجهة ترحيل صافي الربح', optMap['profit_target_label'].toString()),
                  const Divider(),
                  _kvRow('المخزون المرحّل (بالتكلفة)', '${_fmt.format(snap.inventoryCostValue)} ر.ي (${snap.inventoryBatchesCount} دفعة / ${snap.inventoryTotalQty} وحدة)'),
                  _kvRow('عجز وفروقات الورديات المسجلة', '${_fmt.format((defMap['shift_shortages_total'] as num?)?.toDouble() ?? 0)} ر.ي'),
                  _kvRow('المخزون المنتهي الصلاحية وقت الإقفال', '${_fmt.format((defMap['expired_inventory_value'] as num?)?.toDouble() ?? 0)} ر.ي (${(defMap['expired_batches_count'] as num?)?.toInt() ?? 0} دفعة)'),
                  _kvRow('ذمم العملاء (المدينون)', '${_fmt.format(snap.customerReceivables)} ر.ي'),
                  _kvRow('أرصدة العملاء الدائنة', '${_fmt.format(snap.customerCredits)} ر.ي'),
                  _kvRow('ذمم الموردين (الدائنون)', '${_fmt.format(snap.supplierPayables)} ر.ي'),
                  _kvRow('النقدية بالصندوق (الدرج)', '${_fmt.format(snap.cashInDrawer)} ر.ي'),
                  _kvRow('إجمالي المحافظ الإلكترونية (${walletsList.length})', '${_fmt.format(snap.walletsTotal)} ر.ي'),
                  _kvRow('الأصول الثابتة', '${_fmt.format(snap.fixedAssetsValue)} ر.ي'),
                  const Divider(),
                  _kvRow('ضمار المحل قبل الإقفال', '${_fmt.format(snap.ownerCapitalBefore)} ر.ي'),
                  _kvRow('صافي الربح/الخسارة المرحّل', '${_fmt.format(snap.netProfitClosed)} ر.ي', bold: true),
                  _kvRow('ضمار المحل الافتتاحي للسنة ${snap.nextYearCode}', '${_fmt.format(snap.ownerCapitalAfter)} ر.ي', bold: true),
                  if ((optMap['notes'] ?? '').toString().isNotEmpty) ...[
                    const Divider(),
                    _kvRow('ملاحظات المدقق', optMap['notes'].toString()),
                  ],
                  if (year.backupFilePath != null && year.backupFilePath!.isNotEmpty) ...[
                    const Divider(),
                    _kvRow('مسار النسخة الاحتياطية قبل الإقفال', year.backupFilePath!),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton.icon(
              icon: const Icon(Icons.picture_as_pdf_rounded, size: 17),
              label: const Text('طباعة PDF'),
              onPressed: () {
                Navigator.pop(ctx);
                _exportClosingReviewPdf(archivedYear: year, archivedSnap: snap);
              },
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  Widget _kvRow(String label, String value, {bool bold = false, Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: Text(label, style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
          ),
          Expanded(
            flex: 2,
            child: Text(
              value,
              textAlign: TextAlign.left,
              style: TextStyle(
                fontWeight: bold ? FontWeight.bold : FontWeight.w600,
                fontSize: 13,
                color: valueColor ?? const Color(0xFF0F172A),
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
          title: const Text('مركز إقفال وترحيل السنة المالية (Year-End Rollover)'),
          backgroundColor: const Color(0xFF0F172A),
          foregroundColor: Colors.white,
          actions: [
            if (_preview != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white30),
                  ),
                  icon: _isExportingPdf
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.picture_as_pdf_rounded, size: 17),
                  label: const Text('تصدير تقرير PDF'),
                  onPressed: _isExportingPdf ? null : () => _exportClosingReviewPdf(preview: _preview),
                ),
              ),
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'تحديث الأرصدة',
              onPressed: _isClosing ? null : _loadData,
            ),
          ],
          bottom: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            indicatorColor: Colors.amberAccent,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            tabs: [
              const Tab(icon: Icon(Icons.analytics_rounded, size: 18), text: '1. ملخص السنة والعجز والأرباح'),
              const Tab(icon: Icon(Icons.start_rounded, size: 18), text: '2. ما سنبدأ به السنة الجديدة'),
              const Tab(icon: Icon(Icons.tune_rounded, size: 18), text: '3. خيارات الترحيل والمراجعة'),
              Tab(icon: const Icon(Icons.history_edu_rounded, size: 18), text: '4. أرشيف السنوات (${_years.length})'),
            ],
          ),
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
                : Column(
                    children: [
                      if (_preview != null) _buildTopActionHeader(_preview!, isAdmin),
                      Expanded(
                        child: TabBarView(
                          controller: _tabController,
                          children: [
                            if (_preview != null) _buildYearPerformanceAndDeficitsTab(_preview!) else const SizedBox(),
                            if (_preview != null) _buildNewYearOpeningBalancesTab(_preview!) else const SizedBox(),
                            if (_preview != null) _buildRolloverOptionsTab(_preview!, isAdmin) else const SizedBox(),
                            _buildYearsArchiveTab(),
                          ],
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }

  Widget _buildTopActionHeader(FiscalYearClosingPreview p, bool isAdmin) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF0284C7).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.event_repeat_rounded, color: Color(0xFF0284C7), size: 26),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'السنة المالية المفتوحة: ${p.yearCode} ← الترحيل إلى ${p.nextYearCode}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                ),
                Text(
                  'الفترة: ${p.startDate} حتى ${p.endDate} • فواتير المبيعات: ${p.salesInvoicesCount} • المشتريات: ${p.purchasesInvoicesCount} • المرتجعات: ${p.returnsCount}',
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
    );
  }

  // التبويب 1: ملخص السنة والأرباح والخسائر والعجز والفروقات والمصروفات التفصيلية
  Widget _buildYearPerformanceAndDeficitsTab(FiscalYearClosingPreview p) {
    final inc = p.incomeStatement;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _statCard('صافي مبيعات السنة', '${_fmt.format(inc.netSales)} ر.ي', Colors.teal, subtitle: '${p.salesInvoicesCount} فاتورة | مرتجع: ${_fmt.format(inc.returnsTotal)}'),
              _statCard('إجمالي المشتريات', '${_fmt.format(p.purchasesTotal)} ر.ي', Colors.blue.shade700, subtitle: '${p.purchasesInvoicesCount} فاتورة شراء'),
              _statCard('مجمل الربح', '${_fmt.format(inc.grossProfit)} ر.ي', Colors.indigo, subtitle: 'بعد طرح صافي COGS (${_fmt.format(inc.netCogs)})'),
              _statCard('المصروفات التشغيلية', '${_fmt.format(inc.operatingExpenses)} ر.ي', Colors.deepOrange, subtitle: '${p.expensesCount} سند (مستثني تصفير الدرج)'),
              _statCard(
                'عجز وفروقات الورديات',
                '${_fmt.format(p.shiftShortagesTotal)} ر.ي',
                p.shiftShortagesTotal > 0 ? Colors.red.shade700 : Colors.green.shade700,
                subtitle: '${p.shiftShortagesCount} قيد تسوية عجز/فوارق',
              ),
              _statCard(
                'صافي الربح / الخسارة المرحّل',
                '${_fmt.format(inc.netProfit)} ر.ي',
                inc.netProfit >= 0 ? Colors.green.shade700 : Colors.red.shade700,
                subtitle: 'يُرحّل آلياً لقائمة حقوق الملكية',
              ),
            ],
          ),
          const SizedBox(height: 18),

          // بطاقة تدقيق العجز والمنتهي الصلاحية
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: (p.expiredBatchesCount > 0 || p.shiftShortagesTotal > 0)
                  ? const Color(0xFFFFFBEB)
                  : const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: (p.expiredBatchesCount > 0 || p.shiftShortagesTotal > 0)
                    ? const Color(0xFFFCD34D)
                    : const Color(0xFF6EE7B7),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      (p.expiredBatchesCount > 0 || p.shiftShortagesTotal > 0)
                          ? Icons.warning_amber_rounded
                          : Icons.verified_rounded,
                      color: (p.expiredBatchesCount > 0 || p.shiftShortagesTotal > 0)
                          ? const Color(0xFFB45309)
                          : const Color(0xFF047857),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'تقرير العجز والفروقات وصلاحية المخزون قبل الترحيل',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _kvRow('عجز وفروقات الورديات خلال السنة (${p.shiftShortagesCount} سند)', '${_fmt.format(p.shiftShortagesTotal)} ر.ي', valueColor: p.shiftShortagesTotal > 0 ? Colors.red.shade700 : Colors.green.shade700),
                _kvRow('قيمة المخزون المنتهي الصلاحية حالياً (${p.expiredBatchesCount} دفعة)', '${_fmt.format(p.expiredInventoryValue)} ر.ي', valueColor: p.expiredBatchesCount > 0 ? Colors.red.shade700 : Colors.green.shade700),
                _kvRow('المخزون القريب الانتهاء خلال 90 يوماً (${p.nearExpiryBatchesCount} دفعة)', '${_fmt.format(p.nearExpiryInventoryValue)} ر.ي', valueColor: p.nearExpiryBatchesCount > 0 ? Colors.orange.shade800 : Colors.green.shade700),
                _kvRow('صافي قيمة المخزون الصالح لبداية السنة الجديدة', '${_fmt.format(p.healthyInventoryCostValue)} ر.ي', bold: true, valueColor: Colors.teal.shade800),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // قائمة الدخل التفصيلية + تفصيل المصروفات حسب البند
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: _sectionCard(
                  title: 'قائمة الدخل الكاملة للسنة ${p.yearCode}',
                  icon: Icons.receipt_long_rounded,
                  child: Column(
                    children: [
                      _kvRow('إجمالي المبيعات (قبل المرتجعات)', '${_fmt.format(inc.salesTotal)} ر.ي'),
                      _kvRow('(-) مرتجعات المبيعات', '${_fmt.format(inc.returnsTotal)} ر.ي', valueColor: Colors.orange.shade800),
                      _kvRow('الخصومات الممنوحة على الفواتير', '${_fmt.format(p.totalDiscountsGiven)} ر.ي'),
                      const Divider(),
                      _kvRow('= صافي المبيعات', '${_fmt.format(inc.netSales)} ر.ي', bold: true),
                      _kvRow('(-) تكلفة البضاعة المباعة الإجمالية', '${_fmt.format(inc.grossCogs)} ر.ي'),
                      _kvRow('(+) تكلفة البضاعة المرتجعة للمخزون', '${_fmt.format(inc.returnedCogs)} ر.ي', valueColor: Colors.green.shade700),
                      _kvRow('= صافي تكلفة البضاعة المباعة (COGS)', '${_fmt.format(inc.netCogs)} ر.ي', bold: true),
                      const Divider(),
                      _kvRow('= مجمل الربح', '${_fmt.format(inc.grossProfit)} ر.ي', bold: true, valueColor: Colors.indigo),
                      _kvRow('(-) المصروفات التشغيلية (مستثني تصفير الدرج)', '${_fmt.format(inc.operatingExpenses)} ر.ي', valueColor: Colors.red.shade700),
                      const Divider(),
                      _kvRow(
                        '= صافي الربح / الخسارة القابل للترحيل',
                        '${_fmt.format(inc.netProfit)} ر.ي',
                        bold: true,
                        valueColor: inc.netProfit >= 0 ? Colors.green.shade700 : Colors.red.shade700,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 2,
                child: _sectionCard(
                  title: 'تفصيل المصروفات حسب البند (${p.expensesByCategory.length})',
                  icon: Icons.pie_chart_outline_rounded,
                  child: p.expensesByCategory.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 20),
                          child: Text('لا توجد مصروفات تشغيلية مسجلة في هذه السنة.'),
                        )
                      : Column(
                          children: p.expensesByCategory
                              .map((e) => _kvRow('${e.category} (${e.count})', '${_fmt.format(e.amount)} ر.ي'))
                              .toList(),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // التبويب 2: ما سنبدأ به السنة الجديدة (الأرصدة الافتتاحية المرحّلة بالتفصيل)
  Widget _buildNewYearOpeningBalancesTab(FiscalYearClosingPreview p) {
    final bs = p.balanceSheet;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF0F172A), Color(0xFF1E293B)]),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'الأرصدة الافتتاحية التي سنبدأ بها «${_nextYearLabelCtrl.text.trim().isEmpty ? 'السنة المالية ${p.nextYearCode}' : _nextYearLabelCtrl.text.trim()}»',
                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(
                  'ضمار المحل قبل الإقفال (${_fmt.format(p.ownerCapitalBefore)} ر.ي) '
                  '${p.incomeStatement.netProfit >= 0 ? '+' : '-'} صافي الربح/الخسارة (${_fmt.format(p.incomeStatement.netProfit.abs())} ر.ي) '
                  '= ضمار المحل الافتتاحي الجديد (${_fmt.format(p.ownerCapitalAfter)} ر.ي) — بدون أي مضاعفة أو ضياع 100%',
                  style: const TextStyle(color: Colors.amberAccent, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _statCard('المخزون المرحّل بالتكلفة', '${_fmt.format(bs.inventoryCostValue)} ر.ي', Colors.indigo, subtitle: '${p.activeBatchesCount} دفعة • ${p.totalInventoryQty} وحدة'),
              _statCard('النقدية بالدرج', '${_fmt.format(bs.cashInDrawer)} ر.ي', Colors.teal, subtitle: 'نقد درج الصيدلية الفعلي'),
              _statCard('المحافظ الإلكترونية', '${_fmt.format(bs.walletsTotal)} ر.ي', Colors.cyan.shade800, subtitle: '${bs.walletBreakdown.length} محفظة فعّالة'),
              _statCard('الأصول الثابتة', '${_fmt.format(bs.fixedAssetsValue)} ر.ي', Colors.blueGrey.shade700, subtitle: 'أجهزة ومعدات وتجهيزات'),
              _statCard('متبقي لنا عند العملاء', '${_fmt.format(bs.customerReceivables)} ر.ي', Colors.blue.shade700, subtitle: '${p.openCustomersCount} عميل برصيد مفتوح'),
              _statCard('متبقي علينا للموردين', '${_fmt.format(bs.supplierPayables)} ر.ي', Colors.deepOrange, subtitle: '${p.openSuppliersCount} مورد برصيد مفتوح'),
            ],
          ),
          const SizedBox(height: 18),

          // تفصيل المحافظ الإلكترونية
          _sectionCard(
            title: 'تفصيل أرصدة الصندوق والمحافظ الإلكترونية الافتتاحية',
            icon: Icons.account_balance_wallet_rounded,
            child: Column(
              children: [
                _kvRow('الصندوق الرئيسي (درج الصيدلية النقدي)', '${_fmt.format(bs.cashInDrawer)} ر.ي', bold: true),
                for (final w in bs.walletBreakdown)
                  _kvRow('محفظة: ${w.name}', '${_fmt.format(w.balance)} ر.ي'),
                const Divider(),
                _kvRow('إجمالي السيولة النقدية والإلكترونية لبداية ${p.nextYearCode}', '${_fmt.format(p.totalCashAndWallets)} ر.ي', bold: true, valueColor: Colors.teal.shade800),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // تفصيل ذمم العملاء والموردين المرحلة
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _sectionCard(
                  title: 'ذمم العملاء المرحّلة (${p.openCustomersList.length})',
                  icon: Icons.people_alt_rounded,
                  child: p.openCustomersList.isEmpty
                      ? const Text('لا توجد ديون مفتوحة على العملاء حالياً ✓')
                      : Column(
                          children: p.openCustomersList
                              .take(25)
                              .map((c) => _kvRow(c.partyName, '${_fmt.format(c.remainingBalance)} ر.ي', valueColor: c.remainingBalance >= 0 ? Colors.blue.shade800 : Colors.green.shade700))
                              .toList(),
                        ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _sectionCard(
                  title: 'ذمم الموردين المرحّلة (${p.openSuppliersList.length})',
                  icon: Icons.local_shipping_rounded,
                  child: p.openSuppliersList.isEmpty
                      ? const Text('لا توجد ديون مفتوحة للموردين حالياً ✓')
                      : Column(
                          children: p.openSuppliersList
                              .take(25)
                              .map((s) => _kvRow(s.partyName, '${_fmt.format(s.remainingBalance)} ر.ي', valueColor: s.remainingBalance >= 0 ? Colors.deepOrange.shade800 : Colors.green.shade700))
                              .toList(),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // التبويب 3: خيارات الترحيل وقائمة التحقق قبل الاعتماد
  Widget _buildRolloverOptionsTab(FiscalYearClosingPreview p, bool isAdmin) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionCard(
            title: 'خيارات وإعدادات الترحيل للسنة الجديدة (${p.nextYearCode})',
            icon: Icons.tune_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _nextYearLabelCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'تسمية السنة المالية الجديدة',
                    hintText: 'مثال: السنة المالية 2027',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.edit_calendar_rounded),
                  ),
                ),
                const SizedBox(height: 16),
                const Text('وجهة ترحيل صافي الربح / الخسارة في القيد الختامي:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                const SizedBox(height: 8),
                RadioListTile<FiscalYearProfitTarget>(
                  value: FiscalYearProfitTarget.retainedEarnings3201,
                  groupValue: _profitTarget,
                  onChanged: (v) {
                    if (v != null) setState(() => _profitTarget = v);
                  },
                  title: const Text('الأرباح المحتجزة / ضمار المحل (حساب 3201) — الموصى به محاسبياً'),
                  subtitle: const Text('يُغلق صافي الربح في حساب الأرباح المحتجزة مع تحديث ضمار المحل بدقة.'),
                ),
                RadioListTile<FiscalYearProfitTarget>(
                  value: FiscalYearProfitTarget.ownerCapital3101,
                  groupValue: _profitTarget,
                  onChanged: (v) {
                    if (v != null) setState(() => _profitTarget = v);
                  },
                  title: const Text('ضم صافي الربح مباشرةً إلى رأس المال (حساب 3101)'),
                  subtitle: const Text('يرحّل صافي الربح/الخسارة مباشرة إلى حساب رأس المال الأساسي للمالك.'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _auditorNotesCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظات المراجع / مدير الصيدلية (تُحفظ داخل أرشيف السنة وسجل الرقابة)',
                    hintText: 'مثال: تمت مراجعة الجرد الفعلي والديون والعجز والمطابقة 100%...',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          _sectionCard(
            title: 'قائمة تحقق المراجعة الشاملة قبل الإقفال النهائي',
            icon: Icons.fact_check_rounded,
            child: Column(
              children: [
                CheckboxListTile(
                  value: _reviewedDeficits,
                  onChanged: (v) => setState(() => _reviewedDeficits = v ?? false),
                  title: Text('تمت مراجعة الأرباح والعجز والفروقات (${_fmt.format(p.shiftShortagesTotal)} ر.ي) والدفعات المنتهية (${p.expiredBatchesCount})'),
                ),
                CheckboxListTile(
                  value: _reviewedOpeningBalances,
                  onChanged: (v) => setState(() => _reviewedOpeningBalances = v ?? false),
                  title: Text('تمت مراجعة المخزون المرحّل (${_fmt.format(p.balanceSheet.inventoryCostValue)} ر.ي) والسيولة (${_fmt.format(p.totalCashAndWallets)} ر.ي)'),
                ),
                CheckboxListTile(
                  value: _reviewedDebtsAndWallets,
                  onChanged: (v) => setState(() => _reviewedDebtsAndWallets = v ?? false),
                  title: Text('تمت مراجعة ذمم العملاء (${p.openCustomersCount}) والموردين (${p.openSuppliersCount}) وضمار المحل الجديد (${_fmt.format(p.ownerCapitalAfter)} ر.ي)'),
                ),
                const Divider(),
                Row(
                  children: [
                    const Icon(Icons.shield_rounded, color: Color(0xFF059669)),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'سيأخذ النظام تلقائياً نسخة احتياطية مضغوطة ومفحوصة قبل الإقفال، ولن ينفّذ الإقفال إلا بوجود نسخة سليمة.',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF065F46)),
                      ),
                    ),
                    if (isAdmin && !p.isAlreadyClosed)
                      FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
                        icon: const Icon(Icons.lock_rounded, size: 18),
                        label: Text('تنفيذ الإقفال والترحيل إلى ${p.nextYearCode}'),
                        onPressed: _isClosing ? null : _confirmAndExecuteRollover,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // التبويب 4: أرشيف السنوات المالية
  Widget _buildYearsArchiveTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: _sectionCard(
        title: 'سجل وأرشيف السنوات المالية (المفتوحة والمقفلة)',
        icon: Icons.history_edu_rounded,
        child: _years.isEmpty
            ? const Text('لا توجد سنوات مالية مسجلة بعد.')
            : ListView.separated(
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
                        ? Wrap(
                            spacing: 6,
                            children: [
                              OutlinedButton.icon(
                                icon: const Icon(Icons.visibility_outlined, size: 16),
                                label: const Text('التفاصيل'),
                                onPressed: () => _showSnapshotDialog(y, snap),
                              ),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                                label: const Text('PDF'),
                                onPressed: () => _exportClosingReviewPdf(archivedYear: y, archivedSnap: snap),
                              ),
                            ],
                          )
                        : Chip(
                            label: Text(y.isClosed ? 'مقفلة 🔒' : 'مفتوحة 🟢'),
                            backgroundColor: y.isClosed ? Colors.red.shade50 : Colors.green.shade50,
                          ),
                  );
                },
              ),
      ),
    );
  }

  Widget _sectionCard({required String title, required IconData icon, required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: const Color(0xFF0F172A)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
              ),
            ],
          ),
          const Divider(height: 20),
          child,
        ],
      ),
    );
  }

  Widget _statCard(String title, String value, Color color, {String? subtitle}) {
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
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
          ],
        ],
      ),
    );
  }
}
