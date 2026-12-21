// حزمة التقارير المالية والمخزنية الشاملة (Single Source of Truth + التسديد المباشر + عرض صور الفواتير + تذكير واتساب) - PharmaOS
import 'dart:io';
import 'package:drift/drift.dart' as drift;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../../core/services/shift_manager_service.dart';
import '../../../../core/utils/unit_converter.dart';
import '../../../../core/widgets/original_document_viewer_dialog.dart';
import '../../../accounting/domain/entities/accounting_entities.dart';
import '../../../accounting/domain/repositories/general_ledger_repository.dart';
import '../../../customers/domain/entities/customers_entity.dart';
import '../../../customers/domain/repositories/customers_repository.dart';
import '../../../messaging/data/messaging_service.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/domain/repositories/suppliers_repository.dart';

import '../../../../core/widgets/section_help_button.dart';
class ErpReportsHubScreen extends StatefulWidget {
  const ErpReportsHubScreen({super.key});

  @override
  State<ErpReportsHubScreen> createState() => _ErpReportsHubScreenState();
}

class _ErpReportsHubScreenState extends State<ErpReportsHubScreen> {
  final _fmt = NumberFormat('#,##0.##', 'en');
  String _selectedReport = 'statement';
  bool _loading = false;

  // مرشحات كشف الحساب
  String _statementPartyType = 'supplier';
  int? _selectedPartyId;
  List<SupplierEntity> _suppliers = [];
  List<CustomerEntity> _customers = [];

  String _reportTitle = 'كشف حساب تفصيلي';
  List<String> _columns = [];
  List<List<String>> _rows = [];
  List<String?> _rowImagePaths = [];
  Map<String, String> _kpis = {};
  double _currentStatementBalance = 0.0;

  static const _reportDefs = [
    ('statement', 'كشف حساب تفصيلي', Icons.receipt_long_rounded),
    ('aging', 'أعمار الديون (30/60/90+)', Icons.hourglass_bottom_rounded),
    ('trial_balance', 'ميزان المراجعة', Icons.balance_rounded),
    ('balance_sheet', 'المركز المالي (شامل ضمار المحل والأصول)', Icons.account_balance_rounded),
    ('income', 'قائمة الدخل والأرباح', Icons.trending_up_rounded),
    ('stock_val', 'تقييم المخزون (تكلفة/بيع)', Icons.inventory_2_rounded),
    ('expiring_stagnant', 'المنتهي والمقرب والراكد', Icons.warning_amber_rounded),
    ('bonus', 'تقرير البونص (المجاني)', Icons.card_giftcard_rounded),
    ('stocktake_vs_recon', 'تقارير الجرد مقابل التسويات', Icons.fact_check_rounded),
  ];

  void _onBusRefresh() {
    if (mounted) _loadReport();
  }

  @override
  void initState() {
    super.initState();
    AppRefreshBus.version.addListener(_onBusRefresh);
    _initParties();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    super.dispose();
  }

  Future<void> _initParties() async {
    final sups = await sl<SuppliersRepository>().getAll();
    final custs = await sl<CustomersRepository>().getAll();
    if (!mounted) return;
    setState(() {
      _suppliers = sups;
      _customers = custs;
      _selectedPartyId = sups.isNotEmpty ? sups.first.id : null;
    });
    await _loadReport();
  }

  String _currentPartyName() {
    if (_statementPartyType == 'customer') {
      return _customers.where((c) => c.id == _selectedPartyId).firstOrNull?.name ?? 'عميل';
    }
    return _suppliers.where((s) => s.id == _selectedPartyId).firstOrNull?.name ?? 'مورد';
  }

  String _currentPartyPhone() {
    if (_statementPartyType == 'customer') {
      return _customers.where((c) => c.id == _selectedPartyId).firstOrNull?.phone ?? '';
    }
    return _suppliers.where((s) => s.id == _selectedPartyId).firstOrNull?.contactInfo ?? '';
  }

  /// تسديد دفعة / سند قبض أو صرف مباشرة من داخل كشف الحساب مع تحديث فوري للصندوق والتقارير واللوحة
  Future<void> _openDirectSettlementDialog() async {
    final pid = _selectedPartyId;
    if (pid == null) return;
    final isCustomer = _statementPartyType == 'customer';
    final partyName = _currentPartyName();
    final amtCtrl = TextEditingController(
      text: _currentStatementBalance > 0 ? _currentStatementBalance.toStringAsFixed(0) : '',
    );
    final noteCtrl = TextEditingController(
      text: isCustomer ? 'سند قبض من داخل كشف الحساب' : 'سند صرف لمورد من داخل كشف الحساب',
    );
    String payMethod = 'نقدي';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(isCustomer ? 'سند قبض / تسديد دفعة من عميل — $partyName' : 'سند صرف / تسديد دفعة لمورد — $partyName'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'الرصيد الحالي بالكشف: ${_fmt.format(_currentStatementBalance)} ر.ي',
                    style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: amtCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'المبلغ المسدد (ر.ي) *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'نقدي', label: Text('نقدي (من/إلى الصندوق)')),
                      ButtonSegment(value: 'محفظة', label: Text('محفظة / تحويل بنكي')),
                    ],
                    selected: {payMethod},
                    onSelectionChanged: (s) => setD(() => payMethod = s.first),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(labelText: 'البيان / الملاحظة', border: OutlineInputBorder()),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('اعتماد السند وتحديث الرصيد'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ],
          ),
        ),
      ),
    );

    final amount = double.tryParse(amtCtrl.text.trim()) ?? 0.0;
    if (ok == true && amount > 0) {
      final db = sl<AppDatabase>();
      final glRepo = sl<GeneralLedgerRepository>();
      final now = DateTime.now();

      try {
        if (isCustomer) {
          final payId = await db.into(db.customerPayments).insert(
                CustomerPaymentsCompanion.insert(
                  customerId: pid,
                  amount: amount,
                  paymentMethod: drift.Value(payMethod),
                  notes: drift.Value(noteCtrl.text.trim()),
                  createdAt: drift.Value(now),
                ),
              );
          // قيد الأستاذ العام: مدين الصندوق/البنك — دائن ذمم العملاء
          try {
            final cashAccId = await glRepo.getAccountIdByCode(payMethod == 'محفظة' ? '1104' : '1101') ??
                await glRepo.getAccountIdByCode('1101');
            final arAccId = await glRepo.getAccountIdByCode('1103');
            if (cashAccId != null && arAccId != null) {
              await glRepo.postJournalEntry(
                referenceNumber: 'CP-$payId',
                date: now,
                description: 'سند قبض من العميل $partyName',
                source: 'CustomerPayment',
                sourceId: payId,
                createdBy: 1,
                lines: [
                  JournalEntryLineEntity(id: 0, journalEntryId: 0, accountId: cashAccId, accountName: '', debit: amount, credit: 0, description: 'تحصيل $payMethod'),
                  JournalEntryLineEntity(id: 0, journalEntryId: 0, accountId: arAccId, accountName: '', debit: 0, credit: amount, description: 'تخفيض ذمة العميل $partyName'),
                ],
              );
            }
          } catch (_) {}
        } else {
          final payId = await db.into(db.vendorPayments).insert(
                VendorPaymentsCompanion.insert(
                  supplierId: pid,
                  amount: amount,
                  paymentMethod: drift.Value(payMethod),
                  notes: drift.Value(noteCtrl.text.trim()),
                  createdAt: drift.Value(now),
                ),
              );
          // قيد الأستاذ العام: مدين ذمم الموردين — دائن الصندوق/البنك
          try {
            final cashAccId = await glRepo.getAccountIdByCode(payMethod == 'محفظة' ? '1104' : '1101') ??
                await glRepo.getAccountIdByCode('1101');
            final apAccId = await glRepo.getAccountIdByCode('2101');
            if (cashAccId != null && apAccId != null) {
              await glRepo.postJournalEntry(
                referenceNumber: 'VP-$payId',
                date: now,
                description: 'سند صرف للمورد $partyName',
                source: 'VendorPayment',
                sourceId: payId,
                createdBy: 1,
                lines: [
                  JournalEntryLineEntity(id: 0, journalEntryId: 0, accountId: apAccId, accountName: '', debit: amount, credit: 0, description: 'سداد للمورد $partyName'),
                  JournalEntryLineEntity(id: 0, journalEntryId: 0, accountId: cashAccId, accountName: '', debit: 0, credit: amount, description: 'صرف $payMethod'),
                ],
              );
            }
          } catch (_) {}
        }

        CloudSyncService.scheduleSync(reason: 'statement_settlement_${_statementPartyType}_$pid');
        AppRefreshBus.notify('statement_settlement_${_statementPartyType}_$pid');
        await _loadReport();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('تم تسجيل السند بمبلغ ${_fmt.format(amount)} ر.ي وتحديث الرصيد والصندوق ولوحة التحكم فوراً ✓'),
              backgroundColor: const Color(0xFF059669),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر تسجيل السند: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }

    amtCtrl.dispose();
    noteCtrl.dispose();
  }

  /// تذكير واتساب مباشر للعميل أو المورد من داخل كشف الحساب
  Future<void> _sendWhatsAppReminderFromStatement() async {
    final pid = _selectedPartyId;
    if (pid == null) return;
    final name = _currentPartyName();
    final phone = _currentPartyPhone();
    if (phone.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لا يوجد رقم هاتف مسجل لهذا الحساب. أضف رقم الهاتف أولاً.'), backgroundColor: Colors.orange),
      );
      return;
    }
    final template = _statementPartyType == 'customer'
        ? MessagingService.defaultTemplates[0]
        : MessagingService.defaultTemplates[1];
    final body = MessagingService.renderTemplate(
      template.body,
      name: name,
      balance: _currentStatementBalance.abs(),
      currency: 'ر.ي',
      date: DateFormat('yyyy-MM-dd').format(DateTime.now()),
    );
    final ok = await sl<MessagingService>().sendAndLog(
      partyType: _statementPartyType,
      partyId: pid,
      partyName: name,
      phone: phone,
      templateName: template.name,
      body: body,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok ? 'تم فتح واتساب وتوثيق التذكير لـ $name ✓' : 'تعذر فتح واتساب للرقم: $phone'),
          backgroundColor: ok ? Colors.teal : Colors.orange,
        ),
      );
    }
  }

  Future<void> _loadReport() async {
    setState(() => _loading = true);
    final db = sl<AppDatabase>();
    final cols = <String>[];
    final data = <List<String>>[];
    final imgs = <String?>[];
    final kpis = <String, String>{};
    String title = '';
    double stmtBal = 0.0;

    try {
      switch (_selectedReport) {
        case 'statement':
          title = _statementPartyType == 'customer' ? 'كشف حساب عميل تفصيلي (مصدر حقيقة واحد)' : 'كشف حساب مورد/شركة تفصيلي (مصدر حقيقة واحد)';
          cols.addAll(['التاريخ', 'نوع المستند', 'رقم المستند', 'البيان', 'رقم المرجع', 'مدين', 'دائن', 'الرصيد', 'الصورة']);
          final pid = _selectedPartyId;
          if (pid == null) break;

          final rawEvents = <Map<String, dynamic>>[];
          // 1. الأرصدة القديمة والفواتير السابقة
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
              'img': l.attachmentImagePath,
            });
          }

          if (_statementPartyType == 'customer') {
            final sales = await db.customSelect(
              'SELECT invoice_number, total_amount, discount, payment_method, attachment_image_path, created_at '
              'FROM sales WHERE customer_id = $pid AND status NOT IN (\'cancelled\', \'void\') ORDER BY created_at ASC;',
            ).get();
            for (final s in sales) {
              final dt = DateTime.fromMillisecondsSinceEpoch(s.read<int>('created_at') * 1000);
              final amt = (s.data['total_amount'] as num?)?.toDouble() ?? 0;
              final disc = (s.data['discount'] as num?)?.toDouble() ?? 0;
              rawEvents.add({
                'date': DateFormat('yyyy-MM-dd').format(dt),
                'docType': 'فاتورة مبيعات (${s.readNullable<String>('payment_method') ?? 'نقدي'})',
                'num': s.read<String>('invoice_number'),
                'desc': disc > 0 ? 'مبيعات صيدلية (خصم ${_fmt.format(disc)})' : 'مبيعات صيدلية',
                'ref': s.read<String>('invoice_number'),
                'debit': amt,
                'credit': (s.readNullable<String>('payment_method') == 'آجل') ? 0.0 : amt,
                'img': s.readNullable<String>('attachment_image_path'),
              });
            }
            final cpays = await db.customSelect(
              'SELECT id, amount, payment_method, notes, created_at FROM customer_payments WHERE customer_id = $pid ORDER BY created_at ASC;',
            ).get();
            for (final pRow in cpays) {
              final dt = DateTime.fromMillisecondsSinceEpoch(pRow.read<int>('created_at') * 1000);
              rawEvents.add({
                'date': DateFormat('yyyy-MM-dd').format(dt),
                'docType': 'سند قبض عميل (${pRow.readNullable<String>('payment_method') ?? 'نقدي'})',
                'num': 'CP-${pRow.read<int>('id')}',
                'desc': pRow.readNullable<String>('notes') ?? 'دفعة من الحساب',
                'ref': '-',
                'debit': 0.0,
                'credit': (pRow.data['amount'] as num?)?.toDouble() ?? 0,
                'img': null,
              });
            }
          } else {
            final purch = await db.customSelect(
              'SELECT id, purchase_number, supplier_invoice_ref, total_amount, paid_amount, '
              'COALESCE(attachment_image_path, invoice_image_path) AS img_path, created_at '
              'FROM purchases WHERE supplier_id = $pid ORDER BY created_at ASC;',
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
                'img': pr.readNullable<String>('img_path'),
              });
            }
            final vpays = await db.customSelect(
              'SELECT id, amount, payment_method, notes, created_at FROM vendor_payments WHERE supplier_id = $pid ORDER BY created_at ASC;',
            ).get();
            for (final vp in vpays) {
              final dt = DateTime.fromMillisecondsSinceEpoch(vp.read<int>('created_at') * 1000);
              rawEvents.add({
                'date': DateFormat('yyyy-MM-dd').format(dt),
                'docType': 'سند صرف مورد (${vp.readNullable<String>('payment_method') ?? 'نقدي'})',
                'num': 'VP-${vp.read<int>('id')}',
                'desc': vp.readNullable<String>('notes') ?? 'سداد دفعة',
                'ref': '-',
                'debit': (vp.data['amount'] as num?)?.toDouble() ?? 0,
                'credit': 0.0,
                'img': null,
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
            final imgPath = ev['img'] as String?;
            imgs.add(imgPath);
            data.add([
              ev['date'].toString(),
              ev['docType'].toString(),
              ev['num'].toString(),
              ev['desc'].toString(),
              ev['ref'].toString(),
              _fmt.format(d),
              _fmt.format(c),
              _fmt.format(running),
              (imgPath != null && imgPath.isNotEmpty) ? 'IMG' : '-',
            ]);
          }
          stmtBal = running;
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
            imgs.add(null);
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
            imgs.add(null);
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

          final bsRows = [
            ['الصندوق النقدي (درج الصيدلية)', 'أصول متداولة', _fmt.format(cash)],
            ['المخزون الدوائي بالتكلفة', 'أصول متداولة', _fmt.format(invVal)],
            ['ذمم العملاء (الديون لنا)', 'أصول متداولة', _fmt.format(snap.customerReceivablesTotal)],
            ['الأصول الثابتة والتجهيزات (مربوطة تلقائياً)', 'أصول ثابتة', _fmt.format(assetsVal)],
            ['ذمم الموردين والالتزامات', 'خصوم متداولة', _fmt.format(totalLiab)],
            ['ضمار المحل (رأس المال المعتمد)', 'حقوق ملكية', _fmt.format(ownerCap)],
          ];
          data.addAll(bsRows);
          imgs.addAll(List.filled(bsRows.length, null));
          kpis['إجمالي الأصول'] = '${_fmt.format(totalAssets)} ر.ي';
          kpis['الأصول الثابتة'] = '${_fmt.format(assetsVal)} ر.ي';
          kpis['إجمالي الخصوم'] = '${_fmt.format(totalLiab)} ر.ي';
          kpis['ضمار المحل (رأس المال)'] = '${_fmt.format(ownerCap)} ر.ي';
          break;

        case 'income':
          title = 'قائمة الدخل والأرباح والخسائر (شامل الخصومات الفعلية)';
          cols.addAll(['البند', 'القيمة (ر.ي)']);
          final grossSalesTot = ((await db.customSelect('SELECT COALESCE(SUM(sub_total), 0) AS v FROM sales WHERE status NOT IN (\'cancelled\', \'void\');').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final discTot = ((await db.customSelect('SELECT COALESCE(SUM(discount), 0) AS v FROM sales WHERE status NOT IN (\'cancelled\', \'void\');').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final salesTot = ((await db.customSelect('SELECT COALESCE(SUM(total_amount), 0) AS v FROM sales WHERE status NOT IN (\'cancelled\', \'void\');').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final returnsTot = ((await db.customSelect('SELECT COALESCE(SUM(total_amount), 0) AS v FROM returns WHERE sale_id IS NOT NULL;').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final cogsTot = ((await db.customSelect('SELECT COALESCE(SUM(si.quantity * COALESCE(b.purchase_price, m.purchase_price, 0)), 0) AS v FROM sale_items si LEFT JOIN batches b ON b.id = si.batch_id LEFT JOIN medicines m ON m.id = si.medicine_id;').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final expTot = ((await db.customSelect('SELECT COALESCE(SUM(amount), 0) AS v FROM expenses;').getSingle()).data['v'] as num?)?.toDouble() ?? 0;
          final netSales = salesTot - returnsTot;
          final grossProfit = netSales - cogsTot;
          final netProfit = grossProfit - expTot;

          final incRows = [
            ['إجمالي المبيعات قبل الخصم', _fmt.format(grossSalesTot > 0 ? grossSalesTot : salesTot)],
            ['(-) خصومات المبيعات', _fmt.format(discTot)],
            ['(-) مردودات المبيعات', _fmt.format(returnsTot)],
            ['صافي المبيعات', _fmt.format(netSales)],
            ['(-) تكلفة البضاعة المباعة', _fmt.format(cogsTot)],
            ['مجمل الربح', _fmt.format(grossProfit)],
            ['(-) المصروفات التشغيلية', _fmt.format(expTot)],
            ['صافي الربح / الخسارة', _fmt.format(netProfit)],
          ];
          data.addAll(incRows);
          imgs.addAll(List.filled(incRows.length, null));
          kpis['صافي المبيعات'] = '${_fmt.format(netSales)} ر.ي';
          kpis['إجمالي الخصومات'] = '${_fmt.format(discTot)} ر.ي';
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
            imgs.add(null);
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
              imgs.add(null);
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
            imgs.add(null);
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
            imgs.add(null);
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
            imgs.add(null);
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
      _rowImagePaths = imgs;
      _kpis = kpis;
      _currentStatementBalance = stmtBal;
      _loading = false;
    });
  }

  Future<void> _exportCsv() async {
    final sb = StringBuffer('\uFEFF');
    sb.writeln(_columns.map((c) => '"$c"').join(','));
    for (final row in _rows) {
      sb.writeln(row.map((cell) => '"${cell.replaceAll('"', '""')}"').join(','));
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'PharmaOS', 'Reports'));
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File(p.join(dir.path, '${_selectedReport}_${DateTime.now().millisecondsSinceEpoch}.csv'));
    await file.writeAsString(sb.toString());
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم تصدير Excel/CSV بنجاح إلى:\n${file.path}'), backgroundColor: Colors.teal),
      );
    }
  }

  Future<void> _printPdf({bool thermal80mm = false}) async {
    final doc = pw.Document();
    pw.Font? arabicFont;
    try {
      final fontData = await rootBundle.load('assets/fonts/Cairo-Regular.ttf');
      arabicFont = pw.Font.ttf(fontData);
    } catch (_) {}

    final pageFormat = thermal80mm ? PdfPageFormat.roll80 : PdfPageFormat.a4;
    final theme = arabicFont != null ? pw.ThemeData.withFont(base: arabicFont, bold: arabicFont) : null;

    doc.addPage(
      pw.MultiPage(
        pageFormat: pageFormat,
        theme: theme,
        textDirection: pw.TextDirection.rtl,
        build: (_) => [
          pw.Text(_reportTitle, style: pw.TextStyle(fontSize: thermal80mm ? 11 : 16, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 4),
          pw.Text('تاريخ التقرير: ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now())}', style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 8),
          if (_kpis.isNotEmpty)
            pw.Wrap(
              spacing: 12,
              children: _kpis.entries
                  .map((e) => pw.Text('${e.key}: ${e.value}', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)))
                  .toList(),
            ),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: _columns,
            data: _rows.take(150).toList(),
            cellStyle: pw.TextStyle(fontSize: thermal80mm ? 6.5 : 8.5),
            headerStyle: pw.TextStyle(fontSize: thermal80mm ? 7 : 9, fontWeight: pw.FontWeight.bold),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
          ),
        ],
      ),
    );
    await Printing.layoutPdf(onLayout: (_) async => doc.save());
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('مركز التقارير المالية والمخزنية الشامل (ERP)'),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.erpReports),
            TextButton.icon(icon: const Icon(Icons.table_chart_outlined), label: const Text('تصدير Excel/CSV'), onPressed: _rows.isEmpty ? null : _exportCsv),
            TextButton.icon(icon: const Icon(Icons.print_outlined), label: const Text('طباعة A4'), onPressed: _rows.isEmpty ? null : () => _printPdf(thermal80mm: false)),
            TextButton.icon(icon: const Icon(Icons.receipt_outlined), label: const Text('طباعة 80mm'), onPressed: _rows.isEmpty ? null : () => _printPdf(thermal80mm: true)),
            const SizedBox(width: 8),
          ],
        ),
        body: Row(
          children: [
            Container(
              width: 270,
              color: Colors.white,
              child: ListView(
                padding: const EdgeInsets.all(8),
                children: _reportDefs.map((def) {
                  final sel = _selectedReport == def.$1;
                  return ListTile(
                    selected: sel,
                    selectedTileColor: Colors.teal.shade50,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    leading: Icon(def.$3, color: sel ? Colors.teal : Colors.blueGrey),
                    title: Text(def.$2, style: TextStyle(fontSize: 13, fontWeight: sel ? FontWeight.bold : FontWeight.w500)),
                    onTap: () {
                      setState(() => _selectedReport = def.$1);
                      _loadReport();
                    },
                  );
                }).toList(),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_selectedReport == 'statement')
                    Container(
                      padding: const EdgeInsets.all(12),
                      color: Colors.white,
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(value: 'supplier', label: Text('مورد / شركة')),
                              ButtonSegment(value: 'customer', label: Text('عميل')),
                            ],
                            selected: {_statementPartyType},
                            onSelectionChanged: (s) {
                              final next = s.first;
                              setState(() {
                                _statementPartyType = next;
                                _selectedPartyId = next == 'supplier'
                                    ? (_suppliers.isNotEmpty ? _suppliers.first.id : null)
                                    : (_customers.isNotEmpty ? _customers.first.id : null);
                              });
                              _loadReport();
                            },
                          ),
                          SizedBox(
                            width: 310,
                            child: DropdownButtonFormField<int>(
                              value: _selectedPartyId,
                              isExpanded: true,
                              isDense: true,
                              decoration: InputDecoration(
                                labelText: 'اختر الحساب',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              ),
                              items: (_statementPartyType == 'supplier'
                                      ? _suppliers.map((s) => DropdownMenuItem(
                                            value: s.id,
                                            child: Text(s.name, overflow: TextOverflow.ellipsis, maxLines: 1),
                                          ))
                                      : _customers.map((c) => DropdownMenuItem(
                                            value: c.id,
                                            child: Text(c.name, overflow: TextOverflow.ellipsis, maxLines: 1),
                                          )))
                                  .toList(),
                              onChanged: (v) {
                                setState(() => _selectedPartyId = v);
                                _loadReport();
                              },
                            ),
                          ),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                            icon: const Icon(Icons.payments_rounded, size: 18),
                            label: Text(_statementPartyType == 'customer' ? 'تسديد دفعة / سند قبض' : 'تسديد دفعة / سند صرف'),
                            onPressed: _selectedPartyId == null ? null : _openDirectSettlementDialog,
                          ),
                          FilledButton.tonalIcon(
                            icon: const Icon(Icons.chat_rounded, size: 18, color: Colors.teal),
                            label: const Text('تذكير واتساب'),
                            onPressed: _selectedPartyId == null ? null : _sendWhatsAppReminderFromStatement,
                          ),
                        ],
                      ),
                    ),
                  if (_kpis.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: _kpis.entries.map((e) {
                          return Chip(
                            backgroundColor: const Color(0xFF0F172A),
                            label: Text('${e.key}: ${e.value}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                          );
                        }).toList(),
                      ),
                    ),
                  Expanded(
                    child: _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _rows.isEmpty
                            ? const Center(child: Text('لا توجد بيانات مطابقة لهذا التقرير حالياً.'))
                            : SingleChildScrollView(
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: DataTable(
                                    headingRowColor: WidgetStateProperty.all(const Color(0xFFE2E8F0)),
                                    columns: _columns.map((c) => DataColumn(label: Text(c, style: const TextStyle(fontWeight: FontWeight.bold)))).toList(),
                                    rows: List.generate(_rows.length, (rowIdx) {
                                      final r = _rows[rowIdx];
                                      final imgPath = rowIdx < _rowImagePaths.length ? _rowImagePaths[rowIdx] : null;
                                      return DataRow(
                                        cells: List.generate(r.length, (colIdx) {
                                          final cell = r[colIdx];
                                          if (_selectedReport == 'statement' && colIdx == r.length - 1 && cell == 'IMG' && imgPath != null) {
                                            return DataCell(
                                              OriginalDocumentThumbnailBadge(
                                                imagePath: imgPath,
                                                title: '${_currentPartyName()} — ${r[2]}',
                                                subtitle: '${r[0]} • ${r[1]}',
                                                compact: true,
                                              ),
                                            );
                                          }
                                          return DataCell(Text(cell));
                                        }),
                                      );
                                    }),
                                  ),
                                ),
                              ),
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
