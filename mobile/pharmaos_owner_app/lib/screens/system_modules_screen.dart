// شاشة أقسام النظام المصغر (الشركات 856، الموردين 275، العملاء، الموظفين، الوصفات، الورديات، النسخ، الإعدادات)
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/catalog_db_service.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';
import 'live_chat_screen.dart';
import 'owner_ai_assistant_screen.dart';
import 'owner_messaging_center_screen.dart';
import 'remote_backup_reports_screen.dart';
import 'remote_purchases_screen.dart';
import 'settings_tab.dart';
import 'tele_pharmacy_tab.dart';

class SystemModulesScreen extends StatefulWidget {
  final OwnerConfig config;

  const SystemModulesScreen({super.key, required this.config});

  @override
  State<SystemModulesScreen> createState() => _SystemModulesScreenState();
}

class _SystemModulesScreenState extends State<SystemModulesScreen> {
  CatalogStats? _stats;

  @override
  void initState() {
    super.initState();
    CatalogDbService.getStats().then((s) {
      if (mounted) setState(() => _stats = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = _stats;
    final items = [
      (
        'المساعد الذكي (Gemini AI)',
        'تحليل مبيعاتك والديون والبدائل الدوائية فوراً',
        Icons.auto_awesome_rounded,
        const Color(0xFF0F766E),
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => OwnerAiAssistantScreen(config: widget.config))),
      ),
      (
        'مركز الرسائل (واتساب وSMS)',
        'استلام تذكيرات النظام وإرسالها من هاتفك مباشرة',
        Icons.mark_chat_unread_outlined,
        const Color(0xFF059669),
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => OwnerMessagingCenterScreen(config: widget.config))),
      ),
      (
        'الفروع والأجهزة المرتبطة',
        widget.config.licenseType == 'multi_branch'
            ? 'إدارة الفروع وكاشيرات كل فرع ومراقبتها'
            : 'أجهزة الكاشير داخل الصيدلية والهواتف المقترنة',
        Icons.devices_outlined,
        OwnerTheme.primaryTeal,
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => _BranchesDevicesTablePage(config: widget.config))),
      ),
      (
        'الشركات الدوائية',
        '${s?.companiesCount ?? 856} شركة مصنعة وبلد المنشأ',
        Icons.business_outlined,
        OwnerTheme.primaryTeal,
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _CompaniesTablePage())),
      ),
      (
        'الموردين والديون',
        '${s?.suppliersCount ?? 275} مورد مع الأرصدة والمدفوعات',
        Icons.local_shipping_outlined,
        OwnerTheme.accentBlue,
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => _SuppliersTablePage(config: widget.config))),
      ),
      (
        'العملاء والديون الآجلة',
        'متابعة حسابات العملاء وديون الآجل',
        Icons.people_outline_rounded,
        const Color(0xFF0284C7),
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => _CustomersTablePage(config: widget.config))),
      ),
      (
        'استشارات الروشتات',
        'قراءة روشتات الكاشير والرد الفوري',
        Icons.medical_information_outlined,
        OwnerTheme.primaryTeal,
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => TelePharmacyTab(config: widget.config))),
      ),
      (
        'سجل الوصفات الطبية',
        'كافة الوصفات المسجلة في النظام',
        Icons.assignment_outlined,
        OwnerTheme.successGreen,
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => _PrescriptionsTablePage(config: widget.config))),
      ),
      (
        'الدردشة مع الكاشير',
        'تواصل حي ومباشر مع طاقم الصيدلية',
        Icons.chat_bubble_outline_rounded,
        const Color(0xFF7C3AED),
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => LiveChatScreen(config: widget.config))),
      ),
      (
        'الموظفين والرواتب',
        'بيانات الموظفين والمسميات والرواتب',
        Icons.badge_outlined,
        OwnerTheme.accentAmber,
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => _WorkersTablePage(config: widget.config))),
      ),
      (
        'الورديات والصندوق والمحافظ',
        'حالة الدرج الحالي والمحافظ الإلكترونية',
        Icons.account_balance_wallet_outlined,
        OwnerTheme.primaryTeal,
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => _ShiftsWalletsPage(config: widget.config))),
      ),
      (
        'إدخال فاتورة شراء',
        'إرسال فاتورة شراء جديدة للنظام',
        Icons.add_shopping_cart_outlined,
        OwnerTheme.accentBlue,
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => RemotePurchasesScreen(config: widget.config))),
      ),
      (
        'النسخ الاحتياطي والتقارير',
        'طلب نسخة احتياطية وسجل النسخ',
        Icons.backup_outlined,
        OwnerTheme.textSecondary,
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => RemoteBackupReportsScreen(config: widget.config))),
      ),
      (
        'إعدادات الربط والحساب',
        'معلومات الصيدلية واختبار السيرفر',
        Icons.settings_outlined,
        OwnerTheme.textSecondary,
        () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsTab(config: widget.config))),
      ),
    ];

    return Scaffold(
      backgroundColor: OwnerTheme.lightBg,
      appBar: AppBar(title: const Text('أقسام نظام الصيدلية')),
      body: GridView.builder(
        padding: const EdgeInsets.all(14),
        itemCount: items.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.45,
        ),
        itemBuilder: (_, i) {
          final it = items[i];
          return InkWell(
            onTap: it.$5,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: OwnerTheme.cardDecoration(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: it.$4.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(it.$3, color: it.$4, size: 22),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        it.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        it.$2,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: OwnerTheme.textSecondary),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CompaniesTablePage extends StatefulWidget {
  const _CompaniesTablePage();

  @override
  State<_CompaniesTablePage> createState() => _CompaniesTablePageState();
}

class _CompaniesTablePageState extends State<_CompaniesTablePage> {
  final _ctrl = TextEditingController();
  List<CatalogCompanyRow> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await CatalogDbService.getCompanies(query: _ctrl.text, limit: 300);
    if (mounted) {
      setState(() {
        _rows = res;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(title: Text('دليل الشركات الدوائية (${_rows.length})')),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _ctrl,
                onChanged: (_) => _load(),
                decoration: const InputDecoration(
                  hintText: 'ابحث باسم الشركة أو الدولة...',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : Container(
                      margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                      decoration: OwnerTheme.cardDecoration(),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.vertical,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            columns: const [
                              DataColumn(label: Text('#')),
                              DataColumn(label: Text('اسم الشركة')),
                              DataColumn(label: Text('الاسم الإنجليزي')),
                              DataColumn(label: Text('الدولة')),
                              DataColumn(label: Text('عدد الأصناف')),
                            ],
                            rows: _rows
                                .map((c) => DataRow(cells: [
                                      DataCell(Text('${c.id}')),
                                      DataCell(Text(c.nameAr ?? c.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                                      DataCell(Text(c.nameEn ?? c.name)),
                                      DataCell(Text(c.countryAr ?? c.countryEn ?? '-')),
                                      DataCell(Text('${c.medicinesCount}')),
                                    ]))
                                .toList(),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SuppliersTablePage extends StatefulWidget {
  final OwnerConfig config;
  const _SuppliersTablePage({required this.config});

  @override
  State<_SuppliersTablePage> createState() => _SuppliersTablePageState();
}

class _SuppliersTablePageState extends State<_SuppliersTablePage> {
  final _ctrl = TextEditingController();
  final _fmt = NumberFormat('#,##0.##', 'en');
  List<CloudSupplier> _live = [];
  List<CatalogSupplierRow> _catalog = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final results = await Future.wait([
      OwnerApiService.fetchSuppliers(widget.config),
      CatalogDbService.getSuppliers(query: _ctrl.text, limit: 350),
    ]);
    if (mounted) {
      setState(() {
        _live = results[0] as List<CloudSupplier>;
        _catalog = results[1] as List<CatalogSupplierRow>;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveById = {for (final s in _live) s.localId: s};
    final q = _ctrl.text.trim().toLowerCase();
    final filteredCatalog = _catalog.where((c) {
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) ||
          (c.representedCompanies?.toLowerCase().contains(q) ?? false);
    }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(title: Text('الموردين والديون (${filteredCatalog.length})')),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _ctrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'ابحث باسم المورد أو الشركات الممثلة...',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : Container(
                      margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                      decoration: OwnerTheme.cardDecoration(),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.vertical,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            columns: const [
                              DataColumn(label: Text('#')),
                              DataColumn(label: Text('اسم المورد')),
                              DataColumn(label: Text('التواصل')),
                              DataColumn(label: Text('الشركات')),
                              DataColumn(label: Text('إجمالي المشتريات')),
                              DataColumn(label: Text('المدفوع')),
                              DataColumn(label: Text('الرصيد المتبقي (دين)')),
                            ],
                            rows: filteredCatalog.map((c) {
                              final ls = liveById[c.id];
                              final debt = ls?.totalDebt ?? 0.0;
                              return DataRow(cells: [
                                DataCell(Text('${c.id}')),
                                DataCell(Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                                DataCell(Text(c.contactInfo ?? ls?.phone ?? '-')),
                                DataCell(Text(c.representedCompanies ?? '-')),
                                DataCell(Text('${_fmt.format(ls?.totalPurchases ?? 0)} ر.ي')),
                                DataCell(Text('${_fmt.format(ls?.totalPaid ?? 0)} ر.ي')),
                                DataCell(
                                  Text(
                                    '${_fmt.format(debt)} ر.ي',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: debt > 0 ? OwnerTheme.dangerRed : OwnerTheme.successGreen,
                                    ),
                                  ),
                                ),
                              ]);
                            }).toList(),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CustomersTablePage extends StatefulWidget {
  final OwnerConfig config;
  const _CustomersTablePage({required this.config});

  @override
  State<_CustomersTablePage> createState() => _CustomersTablePageState();
}

class _CustomersTablePageState extends State<_CustomersTablePage> {
  final _fmt = NumberFormat('#,##0.##', 'en');
  List<CloudCustomer> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    OwnerApiService.fetchCustomers(widget.config).then((res) {
      if (mounted) {
        setState(() {
          _rows = res;
          _loading = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(title: Text('العملاء والديون (${_rows.length})')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _rows.isEmpty
                ? const Center(child: Text('لا يوجد عملاء متزامنين حالياً'))
                : Container(
                    margin: const EdgeInsets.all(10),
                    decoration: OwnerTheme.cardDecoration(),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.vertical,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columns: const [
                            DataColumn(label: Text('اسم العميل')),
                            DataColumn(label: Text('الهاتف')),
                            DataColumn(label: Text('إجمالي الدين')),
                            DataColumn(label: Text('ملاحظات')),
                          ],
                          rows: _rows
                              .map((c) => DataRow(cells: [
                                    DataCell(Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                                    DataCell(Text(c.phone.isEmpty ? '-' : c.phone)),
                                    DataCell(Text(
                                      '${_fmt.format(c.totalDebt)} ر.ي',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: c.totalDebt > 0 ? OwnerTheme.dangerRed : OwnerTheme.successGreen,
                                      ),
                                    )),
                                    DataCell(Text(c.notes.isEmpty ? '-' : c.notes)),
                                  ]))
                              .toList(),
                        ),
                      ),
                    ),
                  ),
      ),
    );
  }
}

class _PrescriptionsTablePage extends StatefulWidget {
  final OwnerConfig config;
  const _PrescriptionsTablePage({required this.config});

  @override
  State<_PrescriptionsTablePage> createState() => _PrescriptionsTablePageState();
}

class _PrescriptionsTablePageState extends State<_PrescriptionsTablePage> {
  List<CloudPrescription> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    OwnerApiService.fetchPrescriptions(widget.config).then((res) {
      if (mounted) {
        setState(() {
          _rows = res;
          _loading = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(title: Text('سجل الوصفات الطبية (${_rows.length})')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _rows.isEmpty
                ? const Center(child: Text('لا توجد وصفات مسجلة متزامنة'))
                : Container(
                    margin: const EdgeInsets.all(10),
                    decoration: OwnerTheme.cardDecoration(),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.vertical,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columns: const [
                            DataColumn(label: Text('رقم الوصفة')),
                            DataColumn(label: Text('المريض')),
                            DataColumn(label: Text('الطبيب')),
                            DataColumn(label: Text('التخصص')),
                            DataColumn(label: Text('التشخيص')),
                            DataColumn(label: Text('التاريخ')),
                          ],
                          rows: _rows
                              .map((p) => DataRow(cells: [
                                    DataCell(Text(p.prescriptionNumber, style: const TextStyle(fontWeight: FontWeight.w700))),
                                    DataCell(Text(p.customerName)),
                                    DataCell(Text(p.doctorName)),
                                    DataCell(Text(p.doctorSpecialty.isEmpty ? '-' : p.doctorSpecialty)),
                                    DataCell(Text(p.diagnosis.isEmpty ? '-' : p.diagnosis)),
                                    DataCell(Text(DateFormat('yyyy/MM/dd').format(p.issueDate))),
                                  ]))
                              .toList(),
                        ),
                      ),
                    ),
                  ),
      ),
    );
  }
}

class _WorkersTablePage extends StatefulWidget {
  final OwnerConfig config;
  const _WorkersTablePage({required this.config});

  @override
  State<_WorkersTablePage> createState() => _WorkersTablePageState();
}

class _WorkersTablePageState extends State<_WorkersTablePage> {
  final _fmt = NumberFormat('#,##0.##', 'en');
  List<CloudWorker> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    OwnerApiService.fetchWorkers(widget.config).then((res) {
      if (mounted) {
        setState(() {
          _rows = res;
          _loading = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(title: Text('طاقم العمل والرواتب (${_rows.length})')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _rows.isEmpty
                ? const Center(child: Text('لا توجد بيانات موظفين متزامنة'))
                : Container(
                    margin: const EdgeInsets.all(10),
                    decoration: OwnerTheme.cardDecoration(),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.vertical,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columns: const [
                            DataColumn(label: Text('الاسم')),
                            DataColumn(label: Text('المسمى الوظيفي')),
                            DataColumn(label: Text('الهاتف')),
                            DataColumn(label: Text('الراتب الأساسي')),
                            DataColumn(label: Text('الحالة')),
                          ],
                          rows: _rows
                              .map((w) => DataRow(cells: [
                                    DataCell(Text(w.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                                    DataCell(Text(w.role)),
                                    DataCell(Text(w.phone.isEmpty ? '-' : w.phone)),
                                    DataCell(Text('${_fmt.format(w.baseSalary)} ر.ي')),
                                    DataCell(Text(
                                      w.isActive ? 'نشط' : 'موقوف',
                                      style: TextStyle(
                                        color: w.isActive ? OwnerTheme.successGreen : OwnerTheme.dangerRed,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    )),
                                  ]))
                              .toList(),
                        ),
                      ),
                    ),
                  ),
      ),
    );
  }
}

class _ShiftsWalletsPage extends StatefulWidget {
  final OwnerConfig config;
  const _ShiftsWalletsPage({required this.config});

  @override
  State<_ShiftsWalletsPage> createState() => _ShiftsWalletsPageState();
}

class _ShiftsWalletsPageState extends State<_ShiftsWalletsPage> {
  final _fmt = NumberFormat('#,##0.##', 'en');
  CloudShift? _shift;
  List<CloudWallet> _wallets = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    Future.wait([
      OwnerApiService.fetchActiveShift(widget.config),
      OwnerApiService.fetchWallets(widget.config),
    ]).then((res) {
      if (mounted) {
        setState(() {
          _shift = res[0] as CloudShift?;
          _wallets = res[1] as List<CloudWallet>;
          _loading = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = _shift;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(title: const Text('الوردية والصندوق والمحافظ')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: OwnerTheme.cardDecoration(),
                    child: s == null
                        ? const Text('لا توجد بيانات وردية حالية متزامنة')
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.isClosed ? 'آخر صندوق مسجل (${s.cashierName})' : 'الوردية النشطة #${s.shiftNumber} • ${s.cashierName}',
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                              ),
                              const Divider(height: 18),
                              _row('الرصيد الافتتاحي', '${_fmt.format(s.openingCash)} ر.ي'),
                              _row('إجمالي المبيعات', '${_fmt.format(s.totalSales)} ر.ي'),
                              _row('المبيعات النقدية', '${_fmt.format(s.cashSales)} ر.ي'),
                              _row('مبيعات المحافظ', '${_fmt.format(s.walletSales)} ر.ي'),
                              _row('المبيعات الآجلة', '${_fmt.format(s.creditSales)} ر.ي'),
                              _row('المرتجعات', '${_fmt.format(s.totalReturns)} ر.ي'),
                              _row('المصاريف', '${_fmt.format(s.totalExpenses)} ر.ي'),
                              const Divider(),
                              _row(
                                'الرصيد المتوقع بالدرج',
                                '${_fmt.format(s.expectedCashInDrawer)} ر.ي',
                                bold: true,
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: OwnerTheme.cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('المحافظ الإلكترونية والبنوك (${_wallets.length})',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 10),
                        if (_wallets.isEmpty)
                          const Text('لا توجد محافظ متزامنة', style: TextStyle(color: OwnerTheme.textMuted))
                        else
                          DataTable(
                            columns: const [
                              DataColumn(label: Text('#')),
                              DataColumn(label: Text('اسم المحفظة / الحساب')),
                              DataColumn(label: Text('الحالة')),
                            ],
                            rows: _wallets
                                .map((w) => DataRow(cells: [
                                      DataCell(Text('${w.localId}')),
                                      DataCell(Text(w.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                                      DataCell(Text(w.isActive ? 'مفعل' : 'غير مفعل')),
                                    ]))
                                .toList(),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _row(String k, String v, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: const TextStyle(fontSize: 13, color: OwnerTheme.textSecondary)),
          Text(
            v,
            style: TextStyle(
              fontSize: bold ? 15 : 13,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: bold ? OwnerTheme.primaryTeal : OwnerTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _BranchesDevicesTablePage extends StatefulWidget {
  final OwnerConfig config;
  const _BranchesDevicesTablePage({required this.config});

  @override
  State<_BranchesDevicesTablePage> createState() => _BranchesDevicesTablePageState();
}

class _BranchesDevicesTablePageState extends State<_BranchesDevicesTablePage> {
  List<CloudBranch> _branches = [];
  List<CloudDevice> _devices = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await Future.wait([
      OwnerApiService.fetchBranches(widget.config),
      OwnerApiService.fetchDevices(widget.config),
    ]);
    if (mounted) {
      setState(() {
        _branches = res[0] as List<CloudBranch>;
        _devices = res[1] as List<CloudDevice>;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMulti = widget.config.licenseType == 'multi_branch';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(
          title: const Text('الفروع والأجهزة المرتبطة بالترخيص'),
          actions: [
            IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: OwnerTheme.cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.config.pharmacyName,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 4),
                        Text(
                          isMulti
                              ? 'نوع الترخيص: صيدلية متعددة الفروع (يسمح بعدة فروع وعدة أجهزة لكل فرع)'
                              : 'نوع الترخيص: صيدلية فردية (يسمح بعدة أجهزة كاشير داخل الصيدلية بدون فروع إضافية)',
                          style: const TextStyle(fontSize: 12.5, color: OwnerTheme.primaryTeal, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'مفتاح الترخيص: ${widget.config.licenseKey}  •  رقم الصيدلية: #${widget.config.pharmacyId}',
                          style: const TextStyle(fontSize: 11.5, color: OwnerTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    decoration: OwnerTheme.cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                          child: Text('الفروع المسجلة (${_branches.length})',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                        ),
                        if (_branches.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('الفرع الرئيسي النشط (لا توجد فروع إضافية مسجلة)'),
                          )
                        else
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: DataTable(
                              columns: const [
                                DataColumn(label: Text('#')),
                                DataColumn(label: Text('اسم الفرع')),
                                DataColumn(label: Text('رمز الفرع')),
                                DataColumn(label: Text('الحالة')),
                              ],
                              rows: _branches
                                  .map((b) => DataRow(cells: [
                                        DataCell(Text('${b.id}')),
                                        DataCell(Text(b.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                                        DataCell(Text(b.activationKey.isEmpty ? '-' : b.activationKey)),
                                        DataCell(Text(
                                          b.isActive ? 'نشط' : 'موقوف',
                                          style: TextStyle(
                                            color: b.isActive ? OwnerTheme.successGreen : OwnerTheme.dangerRed,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        )),
                                      ]))
                                  .toList(),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    decoration: OwnerTheme.cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                          child: Text('الأجهزة والكاشيرات والهواتف المقترنة (${_devices.length})',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                        ),
                        if (_devices.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('لا توجد أجهزة متزامنة بعد — تأكد من اتصال السيرفر السحابي'),
                          )
                        else
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: DataTable(
                              columns: const [
                                DataColumn(label: Text('اسم الجهاز')),
                                DataColumn(label: Text('الدور')),
                                DataColumn(label: Text('الفرع')),
                                DataColumn(label: Text('المعرّف')),
                                DataColumn(label: Text('آخر اتصال')),
                              ],
                              rows: _devices
                                  .map((d) => DataRow(cells: [
                                        DataCell(Text(d.deviceName, style: const TextStyle(fontWeight: FontWeight.w700))),
                                        DataCell(Text(d.deviceRole == 'server'
                                            ? 'جهاز رئيسي'
                                            : (d.deviceRole == 'owner_mobile' ? 'هاتف المدير' : 'كاشير'))),
                                        DataCell(Text(d.branchName)),
                                        DataCell(Text(d.deviceId)),
                                        DataCell(Text(DateFormat('MM/dd HH:mm').format(d.lastSeenAt))),
                                      ]))
                                  .toList(),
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
