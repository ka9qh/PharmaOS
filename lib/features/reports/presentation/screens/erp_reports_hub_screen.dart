// مركز التقارير المالية والمخزنية الشامل (معيار التفوق سوفت / يمن سوفت / إتقان سوفت) - PharmaOS
// يدعم: كشف الحساب اليمني التفصيلي، أعمار الديون 30/60/90+، فوارق الصرف، ميزان المراجعة، المركز المالي شامل ضمار المحل،
// قائمة الدخل، الرصيد المخزني بالتكلفة والبيع، المنتهية والمقربة والراكدة والبونص، تقارير الجرد منفصلة عن التسويات،
// وتصدير CSV/Excel وPDF وطباعة A4 و80mm.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/shift_manager_service.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';

class ErpReportsHubScreen extends StatefulWidget {
  const ErpReportsHubScreen({super.key});

  @override
  State<ErpReportsHubScreen> createState() => _ErpReportsHubScreenState();
}

class _ErpReportsHubScreenState extends State<ErpReportsHubScreen> {
  final _fmt = NumberFormat('#,##0.##', 'en');
  String _selectedReport = 'statement'; // statement | aging | trial_balance | balance_sheet | income | stock_val | expiring_stagnant | bonus | stocktake_vs_recon
  String _statementPartyType = 'supplier';
  int? _statementPartyId;
  List<Map<String, dynamic>> _partyChoices = [];

  List<String> _columns = [];
  List<List<String>> _rows = [];
  Map<String, String> _kpis = {};
  String _reportTitle = 'كشف حساب تفصيلي';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadPartiesAndReport();
  }

  Future<void> _loadPartiesAndReport() async {
    await _loadPartyChoices();
    await _runSelectedReport();
  }

  Future<void> _loadPartyChoices() async {
    final db = sl<AppDatabase>();
    final tbl = _statementPartyType == 'customer' ? 'customers' : 'suppliers';
    final res = await db.customSelect('SELECT id, name FROM $tbl ORDER BY name ASC LIMIT 300;').get();
    _partyChoices = res.map((r) => {'id': r.read<int>('id'), 'name': r.read<String>('name')}).toList();
    if (_statementPartyId == null && _partyChoices.isNotEmpty) {
      _statementPartyId = _partyChoices.first['id'] as int;
    }
  }

  Future<void> _runSelectedReport() async {
    setState(() => _loading = true);
    final db = sl<AppDatabase>();
    final cols = <String>[];
    final data = <List<String>>[];
    final kpis = <String, String>{};
    String title = '';

    try {
      switch (_selectedReport) {
        case 'statement':
          title = _statementPartyType == 'customer' ? 'كشف حساب عميل تفصيلي (النظام اليمني)' : 'كشف حساب مورد / شركة تفصيلي (النظام اليمني)';
          cols.addAll(['التاريخ', 'نوع المستند', 'الرقم', 'البيان', 'المرجع', 'مدين', 'دائن', 'الرصيد']);
          final pid = _statementPartyId ?? 0;
          final rawEvents = <Map<String, dynamic>>[];

          // 1. الأرصدة الافتتاحية والفواتير السابقة
          final legacy = await sl<OpeningBalancesRepository>().getLegacyBalances(
            partyType: _statementPartyType,
            partyId: pid,
          );
          for (final l in legacy) {
            final isDebit = l.direction == 'debit_receivable';
            rawEvents.add({
              'date': l.docDate,
              'docType': 'رصيد افتتاحي / فاتورة سابقة',
              'num': l.invoiceNumber ?? '-',
              'desc': '${l.notes ?? ''} (${l.currencyCode})',
              'ref': l.referenceNo ?? '-',
              'debit': isDebit ? l.baseAmount : 0.0,
              'credit': !isDebit ? l.baseAmount : 0.0,
            });
          }

          if (_statementPartyType == 'customer') {
            final sales = await db.customSelect(
              'SELECT invoice_number, total_amount, payment_method, created_at FROM sales WHERE customer_id = $pid AND status != \'cancelled\' ORDER BY created_at ASC;',
            ).get();
            for (final s in sales) {
              final dt = DateTime.fromMillisecondsSinceEpoch(s.read<int>('created_at') * 1000);
              final amt = (s.data['total_amount'] as num?)?.toDouble() ?? 0;
              rawEvents.add({
                'date': DateFormat('yyyy-MM-dd').format(dt),
                'docType': 'فاتورة مبيعات (${s.readNullable<String>('payment_method') ?? 'نقدي'})',
                'num': s.read<String>('invoice_number'),
                'desc': 'مبيعات صيدلية',
                'ref': s.read<String>('invoice_number'),
                'debit': amt,
                'credit': (s.readNullable<String>('payment_method') == 'آجل') ? 0.0 : amt,
              });
            }
            final cpays = await db.customSelect(
              'SELECT id, amount, payment_method, notes, created_at FROM customer_payments WHERE customer_id = $pid ORDER BY created_at ASC;',
            ).get();
            for (final pRow in cpays) {
              final dt = DateTime.fromMillisecondsSinceEpoch(pRow.read<int>('created_at') * 1000);
              rawEvents.add({
                'date': DateFormat('yyyy-MM-dd').format(dt),
                'docType': 'سند قبض عميل',
                'num': 'CP-${pRow.read<int>('id')}',
                'desc': pRow.readNullable<String>('notes') ?? 'دفعة من الحساب',
                'ref': '-',
                'debit': 0.0,
                'credit': (pRow.data['amount'] as num?)?.toDouble() ?? 0,
              });
            }
          } else {
            final purch = await db.customSelect(
              'SELECT id, purchase_number, supplier_invoice_ref, total_amount, paid_amount, created_at FROM purchases WHERE supplier_id = $pid ORDER BY created_at ASC;',
            ).get();
            for (final pr in purch) {
              final dt = DateTime.fromMillisecondsSinceEpoch(pr.read<int>('created_at') * 1000);
              final tot = (pr.data['total_amount'] as num?)?.toDouble() ?? 0;
              final paid = (pr.data['paid_amount'] as num?)?.toDouble() ?? 0;
              rawEvents.add({
                'date': DateFormat('yyyy-MM-dd').format(dt),
                'docType': 'فاتورة مشتريات',
                'num': pr.read<String>('purchase_number'),
                'desc': pr.readNullable<String>('supplier_invoice_ref') ?? 'توريد أدوية',
                'ref': pr.readNullable<String>('supplier_invoice_ref') ?? '-',
                'debit': paid,
                'credit': tot,
              });
            }
            final vpays = await db.customSelect(
              'SELECT id, amount, payment_method, notes, created_at FROM vendor_payments WHERE supplier_id = $pid ORDER BY created_at ASC;',
            ).get();
            for (final vp in vpays) {
              final dt = DateTime.fromMillisecondsSinceEpoch(vp.read<int>('created_at') * 1000);
              rawEvents.add({
                'date': DateFormat('yyyy-MM-dd').format(dt),
                'docType': 'سند صرف مورد',
                'num': 'VP-${vp.read<int>('id')}',
                'desc': vp.readNullable<String>('notes') ?? 'سداد دفعة',
                'ref': '-',
                'debit': (vp.data['amount'] as num?)?.toDouble() ?? 0,
                'credit': 0.0,
              });
            }
          }

          rawEvents.sort((a, b) => (a['date'] as String).compareTo(b['date'] as String));
          double running = 0.0;
          double sumD = 0.0;
          double sumC = 0.0;
          for (final ev in rawEvents) {
            final d = ev['debit'] as double;
            final c = ev['credit'] as double;
            sumD += d;
            sumC += c;
            running += (_statementPartyType == 'customer') ? (d - c) : (c - d);
            data.add([
              ev['date'].toString(),
              ev['docType'].toString(),
              ev['num'].toString(),
              ev['desc'].toString(),
              ev['ref'].toString(),
              _fmt.format(d),
              _fmt.format(c),
              _fmt.format(running),
            ]);
          }
          kpis['إجمالي المدين'] = '${_fmt.format(sumD)} ر.ي';
          kpis['إجمالي الدائن'] = '${_fmt.format(sumC)} ر.ي';
          kpis['الرصيد النهائي'] = '${_fmt.format(running)} ر.ي';
          break;

        case 'aging':
          title = 'تقرير أعمار الديون (0-30 / 31-60 / 61-90 / +90 يوم)';
          cols.addAll(['الجهة', 'النوع', '0 - 30 يوم', '31 - 60 يوم', '61 - 90 يوم', 'أكثر من 90 يوم', 'الإجمالي']);
          final now = DateTime.now();
          final legacyAll = await sl<OpeningBalancesRepository>().getLegacyBalances();
          final buckets = <String, List<double>>{};
          final types = <String, String>{};
          for (final l in legacyAll) {
            final key = '${l.partyType}:${l.partyName}';
            types[key] = l.partyType == 'customer' ? 'عميل' : 'مورد';
            buckets.putIfAbsent(key, () => [0, 0, 0, 0]);
            final dt = DateTime.tryParse(l.docDate) ?? now;
            final days = now.difference(dt).inDays;
            final idx = days <= 30 ? 0 : (days <= 60 ? 1 : (days <= 90 ? 2 : 3));
            buckets[key]![idx] += l.baseAmount;
          }
          double grand = 0;
          for (final entry in buckets.entries) {
            final b = entry.value;
            final tot = b[0] + b[1] + b[2] + b[3];
            grand += tot;
            data.add([
              entry.key.split(':').last,
              types[entry.key] ?? '-',
              _fmt.format(b[0]),
              _fmt.format(b[1]),
              _fmt.format(b[2]),
              _fmt.format(b[3]),
              _fmt.format(tot),
            ]);
          }
          kpis['إجمالي الديون المُعمَّرة'] = '${_fmt.format(grand)} ر.ي';
          break;

        case 'trial_balance':
          title = 'ميزان المراجعة العام (الأستاذ العام)';
          cols.addAll(['رمز الحساب', 'اسم الحساب', 'النوع', 'إجمالي مدين', 'إجمالي دائن', 'الرصيد']);
          final rows = await db.customSelect(
            'SELECT a.code, a.name, a.type, '
            'COALESCE(SUM(l.debit), 0.0) AS tot_d, COALESCE(SUM(l.credit), 0.0) AS tot_c '
            'FROM accounts a LEFT JOIN journal_entry_lines l ON l.account_id = a.id '
            'WHERE a.is_header = 0 GROUP BY a.id ORDER BY a.code ASC;',
          ).get();
          double td = 0, tc = 0;
          for (final r in rows) {
            final d = (r.data['tot_d'] as num?)?.toDouble() ?? 0;
            final c = (r.data['tot_c'] as num?)?.toDouble() ?? 0;
            td += d;
            tc += c;
            data.add([r.read<String>('code'), r.read<String>('name'), r.read<String>('type'), _fmt.format(d), _fmt.format(c), _fmt.format(d - c)]);
          }
          kpis['إجمالي المدين'] = '${_fmt.format(td)} ر.ي';
          kpis['إجمالي الدائن'] = '${_fmt.format(tc)} ر.ي';
          kpis['حالة الميزان'] = (td - tc).abs() < 1 ? 'متوازن 100% ✓' : 'فارق: ${_fmt.format(td - tc)}';
          break;

        case 'balance_sheet':
          title = 'قائمة المركز المالي (شامل ضمار المحل والأصول الثابتة)';
          cols.addAll(['البند المحاسبي', 'التصنيف', 'القيمة (ر.ي)']);
          final cash = await ShiftManagerService.calculateSystemDrawerBalance();
          final invVal = ((await db.customSelect('SELECT COALESCE(SUM(quantity * purchase_price), 0) AS v FROM batches WHERE quantity > 0;').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final assetsVal = ((await db.customSelect('SELECT COALESCE(SUM(current_value), 0) AS v FROM fixed_assets WHERE is_active = 1;').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final snap = await sl<OpeningBalancesRepository>().computeCapitalReconciliation();
          final ownerCap = await sl<OpeningBalancesRepository>().getCurrentNetOwnerCapital();

          final totalAssets = cash + invVal + snap.customerReceivablesTotal + assetsVal;
          final totalLiab = snap.supplierPayablesTotal + snap.customerCreditsTotal;

          data.addAll([
            ['الصندوق النقدي (درج الصيدلية)', 'أصول متداولة', _fmt.format(cash)],
            ['المخزون الدوائي بالتكلفة', 'أصول متداولة', _fmt.format(invVal)],
            ['ذمم العملاء (الديون لنا)', 'أصول متداولة', _fmt.format(snap.customerReceivablesTotal)],
            ['الأصول الثابتة والتجهيزات', 'أصول ثابتة', _fmt.format(assetsVal)],
            ['ذمم الموردين والالتزامات', 'خصوم متداولة', _fmt.format(totalLiab)],
            ['ضمار المحل (رأس المال المعتمد)', 'حقوق ملكية', _fmt.format(ownerCap)],
          ]);
          kpis['إجمالي الأصول'] = '${_fmt.format(totalAssets)} ر.ي';
          kpis['إجمالي الخصوم'] = '${_fmt.format(totalLiab)} ر.ي';
          kpis['ضمار المحل (رأس المال)'] = '${_fmt.format(ownerCap)} ر.ي';
          break;

        case 'income':
          title = 'قائمة الدخل والأرباح والخسائر';
          cols.addAll(['البند', 'القيمة (ر.ي)']);
          final salesTot = ((await db.customSelect('SELECT COALESCE(SUM(total_amount), 0) AS v FROM sales WHERE status != \'cancelled\';').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final returnsTot = ((await db.customSelect('SELECT COALESCE(SUM(total_amount), 0) AS v FROM returns WHERE sale_id IS NOT NULL;').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final cogsTot = ((await db.customSelect('SELECT COALESCE(SUM(si.quantity * COALESCE(b.purchase_price, m.purchase_price, 0)), 0) AS v FROM sale_items si LEFT JOIN batches b ON b.id = si.batch_id LEFT JOIN medicines m ON m.id = si.medicine_id;').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final expTot = ((await db.customSelect('SELECT COALESCE(SUM(amount), 0) AS v FROM expenses;').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final netSales = salesTot - returnsTot;
          final grossProfit = netSales - cogsTot;
          final netProfit = grossProfit - expTot;

          data.addAll([
            ['إجمالي المبيعات', _fmt.format(salesTot)],
            ['(-) مردودات المبيعات', _fmt.format(returnsTot)],
            ['صافي المبيعات', _fmt.format(netSales)],
            ['(-) تكلفة البضاعة المباعة', _fmt.format(cogsTot)],
            ['مجمل الربح', _fmt.format(grossProfit)],
            ['(-) المصروفات التشغيلية', _fmt.format(expTot)],
            ['صافي الربح / الخسارة', _fmt.format(netProfit)],
          ]);
          kpis['صافي المبيعات'] = '${_fmt.format(netSales)} ر.ي';
          kpis['مجمل الربح'] = '${_fmt.format(grossProfit)} ر.ي';
          kpis['صافي الربح'] = '${_fmt.format(netProfit)} ر.ي';
          break;

        case 'stock_val':
          title = 'تقرير الرصيد المخزني بالتكلفة وسعر البيع';
          cols.addAll(['الصنف', 'الرصيد (باكت/شريط/حبة)', 'قيمة التكلفة', 'قيمة البيع المتوقعة', 'الربح المتوقع']);
          final rows = await db.customSelect(
            'SELECT m.name_ar, m.medicine_type, m.qty_per_pack, m.qty_per_strip, m.selling_price, '
            'SUM(b.quantity) AS qty, SUM(b.quantity * b.purchase_price) AS cost_val '
            'FROM batches b JOIN medicines m ON m.id = b.medicine_id '
            'WHERE b.quantity > 0 GROUP BY b.medicine_id ORDER BY cost_val DESC;',
          ).get();
          double totCost = 0, totSell = 0;
          for (final r in rows) {
            final q = (r.data['qty'] as num?)?.toInt() ?? 0;
            final cv = (r.data['cost_val'] as num?)?.toDouble() ?? 0;
            final sv = q * ((r.data['selling_price'] as num?)?.toDouble() ?? 0);
            totCost += cv;
            totSell += sv;
            final fmtQty = UnitConverter.formatQuantity(
              totalPills: q,
              qtyPerPack: r.readNullable<int>('qty_per_pack'),
              qtyPerStrip: r.readNullable<int>('qty_per_strip'),
              medicineType: r.readNullable<int>('medicine_type') ?? 1,
            );
            data.add([r.read<String>('name_ar'), fmtQty, _fmt.format(cv), _fmt.format(sv), _fmt.format(sv - cv)]);
          }
          kpis['إجمالي قيمة التكلفة'] = '${_fmt.format(totCost)} ر.ي';
          kpis['إجمالي قيمة البيع'] = '${_fmt.format(totSell)} ر.ي';
          kpis['الربح المتوقع'] = '${_fmt.format(totSell - totCost)} ر.ي';
          break;

        case 'expiring_stagnant':
          title = 'الأصناف المنتهية والمقربة (90 يوم) والراكدة (لم تُبع منذ 60 يوم)';
          cols.addAll(['الصنف', 'الحالة', 'الرصيد', 'تاريخ الانتهاء', 'القيمة بالتكلفة']);
          final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          final soonSec = DateTime.now().add(const Duration(days: 90)).millisecondsSinceEpoch ~/ 1000;
          final staleSec = DateTime.now().subtract(const Duration(days: 60)).millisecondsSinceEpoch ~/ 1000;
          final rows = await db.customSelect(
            'SELECT m.name_ar, b.quantity, b.expiry_date, b.purchase_price, '
            '(SELECT MAX(s.created_at) FROM sale_items si JOIN sales s ON s.id = si.sale_id WHERE si.medicine_id = m.id) AS last_sold '
            'FROM batches b JOIN medicines m ON m.id = b.medicine_id WHERE b.quantity > 0 ORDER BY b.expiry_date ASC;',
          ).get();
          int expCnt = 0, soonCnt = 0, staleCnt = 0;
          for (final r in rows) {
            final exp = r.readNullable<int>('expiry_date');
            final lastSold = r.readNullable<int>('last_sold');
            final q = (r.data['quantity'] as num?)?.toInt() ?? 0;
            final cost = q * ((r.data['purchase_price'] as num?)?.toDouble() ?? 0);
            String? status;
            if (exp != null && exp < nowSec) {
              status = 'منتهي الصلاحية 🔴';
              expCnt++;
            } else if (exp != null && exp <= soonSec) {
              status = 'قريب الانتهاء 🟠';
              soonCnt++;
            } else if (lastSold == null || lastSold < staleSec) {
              status = 'صنف راكد (لم يُبع) ⚪';
              staleCnt++;
            }
            if (status != null) {
              final expStr = exp != null ? DateFormat('yyyy-MM-dd').format(DateTime.fromMillisecondsSinceEpoch(exp * 1000)) : '-';
              data.add([r.read<String>('name_ar'), status, '$q وحدة', expStr, _fmt.format(cost)]);
            }
          }
          kpis['منتهي'] = '$expCnt';
          kpis['قريب الانتهاء'] = '$soonCnt';
          kpis['راكد'] = '$staleCnt';
          break;

        case 'bonus':
          title = 'تقرير البونص (الكميات المجانية) في المشتريات';
          cols.addAll(['رقم الفاتورة', 'الصنف', 'الكمية المشتراة', 'البونص المجاني', 'التكلفة الإجمالية']);
          final rows = await db.customSelect(
            'SELECT p.purchase_number, m.name_ar, pi.quantity, COALESCE(pi.bonus_qty, 0) AS bonus_qty, pi.subtotal '
            'FROM purchase_items pi JOIN purchases p ON p.id = pi.purchase_id JOIN medicines m ON m.id = pi.medicine_id '
            'WHERE COALESCE(pi.bonus_qty, 0) > 0 ORDER BY p.created_at DESC;',
          ).get();
          int totBonus = 0;
          for (final r in rows) {
            final b = (r.data['bonus_qty'] as num?)?.toInt() ?? 0;
            totBonus += b;
            data.add([r.read<String>('purchase_number'), r.read<String>('name_ar'), '${r.read<int>('quantity')}', '$b', _fmt.format((r.data['subtotal'] as num?)?.toDouble() ?? 0)]);
          }
          kpis['إجمالي وحدات البونص'] = '$totBonus';
          break;

        case 'stocktake_vs_recon':
          title = 'تقارير الجرد السنوي/الافتتاحي (منفصلة عن التسويات المخزنية)';
          cols.addAll(['المصدر', 'الرقم / الصنف', 'التفاصيل', 'القيمة / الفارق', 'التاريخ']);
          final stks = await db.customSelect('SELECT * FROM stocktake_sessions ORDER BY created_at DESC;').get();
          for (final s in stks) {
            final dt = DateTime.fromMillisecondsSinceEpoch(s.read<int>('created_at') * 1000);
            data.add([
              'جلسة جرد (${s.read<String>('type') == 'opening' ? 'افتتاحي' : 'سنوي'})',
              '#${s.read<int>('id')}',
              'الحالة: ${s.read<String>('status')} • ${s.readNullable<String>('notes') ?? ''}',
              '${_fmt.format((s.data['total_cost_value'] as num?)?.toDouble() ?? 0)} ر.ي',
              DateFormat('yyyy-MM-dd').format(dt),
            ]);
          }
          final recons = await db.customSelect(
            'SELECT r.*, m.name_ar FROM inventory_reconciliations r LEFT JOIN medicines m ON m.id = r.medicine_id ORDER BY r.created_at DESC LIMIT 50;',
          ).get();
          for (final r in recons) {
            final dt = DateTime.fromMillisecondsSinceEpoch(r.read<int>('created_at') * 1000);
            data.add([
              'تسوية مخزنية',
              r.readNullable<String>('name_ar') ?? '#${r.read<int>('medicine_id')}',
              r.readNullable<String>('note') ?? 'تسوية فورية',
              'فارق: ${r.data['difference']}',
              DateFormat('yyyy-MM-dd').format(dt),
            ]);
          }
          kpis['جلسات الجرد'] = '${stks.length}';
          kpis['التسويات المخزنية'] = '${recons.length}';
          break;
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _reportTitle = title;
      _columns = cols;
      _rows = data;
      _kpis = kpis;
      _loading = false;
    });
  }

  Future<void> _exportCsv() async {
    final buf = StringBuffer();
    buf.writeln('\uFEFF${_columns.map((c) => '"$c"').join(',')}');
    for (final row in _rows) {
      buf.writeln(row.map((c) => '"${c.replaceAll('"', '""')}"').join(','));
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'PharmaOS', 'Reports'));
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File(p.join(dir.path, '${_selectedReport}_${DateTime.now().millisecondsSinceEpoch}.csv'));
    await file.writeAsString(buf.toString());
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم تصدير Excel/CSV بنجاح: ${file.path}'), backgroundColor: Colors.green),
      );
    }
  }

  Future<void> _printPdf({bool thermal80mm = false}) async {
    final font = await PdfGoogleFonts.cairoRegular();
    final boldFont = await PdfGoogleFonts.cairoBold();
    final pdf = pw.Document();
    final format = thermal80mm ? PdfPageFormat.roll80 : PdfPageFormat.a4.landscape;

    pdf.addPage(
      pw.MultiPage(
        pageFormat: format,
        textDirection: pw.TextDirection.rtl,
        theme: pw.ThemeData.withFont(base: font, bold: boldFont),
        build: (ctx) => [
          pw.Text(_reportTitle, style: pw.TextStyle(fontSize: thermal80mm ? 11 : 16, fontWeight: pw.FontWeight.bold)),
          pw.Text('التاريخ: ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now())}', style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 8),
          if (_kpis.isNotEmpty)
            pw.Wrap(
              spacing: 12,
              children: _kpis.entries.map((e) => pw.Text('${e.key}: ${e.value}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9))).toList(),
            ),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: _columns,
            data: _rows.isEmpty ? [List.filled(_columns.length, '-')] : _rows,
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: thermal80mm ? 7 : 9),
            cellStyle: pw.TextStyle(fontSize: thermal80mm ? 7 : 8.5),
          ),
        ],
      ),
    );
    await Printing.layoutPdf(onLayout: (_) async => pdf.save());
  }

  @override
  Widget build(BuildContext context) {
    final reportItems = const [
      ('statement', 'كشف الحساب التفصيلي (يمني)', Icons.receipt_long_rounded),
      ('aging', 'أعمار الديون (30/60/90+)', Icons.hourglass_bottom_rounded),
      ('trial_balance', 'ميزان المراجعة', Icons.balance_rounded),
      ('balance_sheet', 'المركز المالي (شامل ضمار المحل)', Icons.account_balance_rounded),
      ('income', 'قائمة الدخل والأرباح والخسائر', Icons.trending_up_rounded),
      ('stock_val', 'الرصيد المخزني بالتكلفة والبيع', Icons.inventory_2_rounded),
      ('expiring_stagnant', 'المنتهية والمقربة والراكدة', Icons.warning_amber_rounded),
      ('bonus', 'تقرير البونص (المجاني)', Icons.card_giftcard_rounded),
      ('stocktake_vs_recon', 'الجرد السنوي مقابل التسويات', Icons.fact_check_rounded),
    ];

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('مركز التقارير المالية والمخزنية الشامل'),
          actions: [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.table_chart_outlined, size: 18),
              label: const Text('تصدير Excel/CSV'),
              onPressed: _rows.isEmpty ? null : _exportCsv,
            ),
            const SizedBox(width: 6),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.print_rounded, size: 18),
              label: const Text('طباعة A4 / PDF'),
              onPressed: () => _printPdf(thermal80mm: false),
            ),
            const SizedBox(width: 6),
            OutlinedButton.icon(
              icon: const Icon(Icons.receipt_outlined, size: 18),
              label: const Text('حراري 80mm'),
              onPressed: () => _printPdf(thermal80mm: true),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: Row(
          children: [
            // قائمة التقارير الجانبية
            Container(
              width: 265,
              color: Colors.white,
              child: ListView(
                padding: const EdgeInsets.all(8),
                children: reportItems.map((item) {
                  final sel = _selectedReport == item.$1;
                  return ListTile(
                    selected: sel,
                    selectedTileColor: Colors.teal.shade50,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    leading: Icon(item.$3, color: sel ? Colors.teal : Colors.blueGrey, size: 20),
                    title: Text(item.$2, style: TextStyle(fontSize: 12.5, fontWeight: sel ? FontWeight.bold : FontWeight.normal)),
                    onTap: () {
                      setState(() => _selectedReport = item.$1);
                      _runSelectedReport();
                    },
                  );
                }).toList(),
              ),
            ),
            const VerticalDivider(width: 1),
            // محتوى التقرير
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_selectedReport == 'statement')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            SegmentedButton<String>(
                              segments: const [
                                ButtonSegment(value: 'supplier', label: Text('مورد / شركة')),
                                ButtonSegment(value: 'customer', label: Text('عميل')),
                              ],
                              selected: {_statementPartyType},
                              onSelectionChanged: (s) async {
                                setState(() {
                                  _statementPartyType = s.first;
                                  _statementPartyId = null;
                                });
                                await _loadPartiesAndReport();
                              },
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<int>(
                                value: _statementPartyId,
                                isDense: true,
                                decoration: const InputDecoration(labelText: 'اختر الجهة', border: OutlineInputBorder(), filled: true, fillColor: Colors.white),
                                items: _partyChoices.map((p) => DropdownMenuItem(value: p['id'] as int, child: Text(p['name'].toString()))).toList(),
                                onChanged: (v) {
                                  setState(() => _statementPartyId = v);
                                  _runSelectedReport();
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_kpis.isNotEmpty)
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: _kpis.entries
                            .map((e) => Chip(
                                  backgroundColor: Colors.teal.shade50,
                                  label: Text('${e.key}: ${e.value}', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade900)),
                                ))
                            .toList(),
                      ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade300)),
                        child: _loading
                            ? const Center(child: CircularProgressIndicator())
                            : _rows.isEmpty
                                ? const Center(child: Text('لا توجد بيانات لهذا التقرير حالياً.', style: TextStyle(color: Colors.grey)))
                                : SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: SingleChildScrollView(
                                      child: DataTable(
                                        headingRowColor: WidgetStateProperty.all(Colors.teal.shade50),
                                        columns: _columns.map((c) => DataColumn(label: Text(c, style: const TextStyle(fontWeight: FontWeight.bold)))).toList(),
                                        rows: _rows
                                            .map((r) => DataRow(cells: r.map((cell) => DataCell(Text(cell, style: const TextStyle(fontSize: 12.5)))).toList()))
                                            .toList(),
                                      ),
                                    ),
                                  ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
