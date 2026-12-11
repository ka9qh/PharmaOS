// شاشة المخزون المتوفر + كتالوج الـ 33,558 دواء + الدفعات والصلاحية + النواقص (جداول نظام كاملة)
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/catalog_db_service.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';
import '../widgets/scope_filter_bar.dart';

class RemoteInventoryScreen extends StatefulWidget {
  final OwnerConfig config;

  const RemoteInventoryScreen({super.key, required this.config});

  @override
  State<RemoteInventoryScreen> createState() => _RemoteInventoryScreenState();
}

class _RemoteInventoryScreenState extends State<RemoteInventoryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _searchCtrl = TextEditingController();
  final _fmt = NumberFormat('#,##0.##', 'en');

  String _selectedType = 'الكل';
  static const List<String> _typeFilters = [
    'الكل',
    'حبوب وأقراص',
    'إبر وحقن',
    'علب وزجاج ومغديات',
    'فراشات وسرنجات',
    'أدوية أخرى',
  ];

  // بيانات السحابة المباشرة
  List<CloudMedicine> _liveMedicines = [];
  List<CloudBatch> _batches = [];
  List<CloudWantedItem> _wanted = [];
  bool _loadingCloud = true;

  // بيانات الكتالوج المدمج (33,558 دواء)
  List<CatalogMedicineRow> _catalogRows = [];
  int _catalogTotalMatched = 0;
  int _catalogPage = 0;
  static const int _pageSize = 60;
  bool _loadingCatalog = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([_loadCloudData(), _loadCatalogPage(resetPage: true)]);
  }

  Future<void> _loadCloudData() async {
    if (mounted) setState(() => _loadingCloud = true);
    try {
      final results = await Future.wait([
        OwnerApiService.fetchMedicinesLive(widget.config, limit: 800),
        OwnerApiService.fetchBatches(widget.config, limit: 500),
        OwnerApiService.fetchWantedItems(widget.config),
      ]);
      if (!mounted) return;
      setState(() {
        _liveMedicines = results[0] as List<CloudMedicine>;
        _batches = results[1] as List<CloudBatch>;
        _wanted = results[2] as List<CloudWantedItem>;
        _loadingCloud = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingCloud = false);
    }
  }

  Future<void> _loadCatalogPage({bool resetPage = false}) async {
    if (resetPage) _catalogPage = 0;
    if (mounted) setState(() => _loadingCatalog = true);
    final q = _searchCtrl.text.trim();
    final filterType = _selectedType == 'الكل' ? null : _selectedType;
    final rows = await CatalogDbService.searchMedicines(
      query: q,
      medicineType: filterType,
      limit: _pageSize,
      offset: _catalogPage * _pageSize,
    );
    final count = await CatalogDbService.countMedicines(
      query: q,
      medicineType: filterType,
    );
    if (!mounted) return;
    setState(() {
      _catalogRows = rows;
      _catalogTotalMatched = count;
      _loadingCatalog = false;
    });
  }

  List<CloudMedicine> get _filteredLiveMedicines {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _liveMedicines.where((m) {
      if (_selectedType != 'الكل' && m.medicineType != _selectedType) {
        return false;
      }
      if (q.isEmpty) return true;
      return m.nameAr.toLowerCase().contains(q) ||
          m.nameEn.toLowerCase().contains(q) ||
          m.nameScientific.toLowerCase().contains(q) ||
          m.barcode.toLowerCase().contains(q) ||
          m.companyName.toLowerCase().contains(q);
    }).toList();
  }

  List<CloudBatch> get _filteredBatches {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _batches.where((b) {
      if (q.isEmpty) return true;
      return b.medicineName.toLowerCase().contains(q) ||
          b.barcode.toLowerCase().contains(q) ||
          b.batchNumber.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _openPriceEditDialog({
    required int localMedicineId,
    required String barcode,
    required String medicineName,
    required double currentSellingPrice,
    required double currentStripPrice,
    required double currentPackPrice,
    required double currentCartonPrice,
  }) async {
    final unitCtrl = TextEditingController(text: currentSellingPrice.toString());
    final stripCtrl = TextEditingController(text: currentStripPrice.toString());
    final packCtrl = TextEditingController(text: currentPackPrice.toString());
    final cartonCtrl = TextEditingController(text: currentCartonPrice.toString());

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('تعديل أسعار: $medicineName', style: const TextStyle(fontSize: 15)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: unitCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'سعر بيع الحبة/الأساسي'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: stripCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'سعر بيع الشريط'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: packCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'سعر بيع الباكت/العلبة'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: cartonCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'سعر بيع الكرتون'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('إرسال التعديل للنظام'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;

    final ok = await OwnerApiService.updateMedicinePrice(
      cfg: widget.config,
      localMedicineId: localMedicineId,
      barcode: barcode,
      medicineName: medicineName,
      newSellingPrice: double.tryParse(unitCtrl.text) ?? currentSellingPrice,
      newStripPrice: double.tryParse(stripCtrl.text),
      newPackPrice: double.tryParse(packCtrl.text),
      newCartonPrice: double.tryParse(cartonCtrl.text),
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'تم إرسال تعديل الأسعار لنظام الصيدلية بنجاح'
              : 'تعذر إرسال التعديل — تحقق من اتصال السحابة',
        ),
        backgroundColor: ok ? OwnerTheme.successGreen : OwnerTheme.dangerRed,
      ),
    );
  }

  Future<void> _showAlternativesSheet(int id, String title, String scientificName) async {
    final alts = await CatalogDbService.getAlternatives(id, scientificName);
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: OwnerTheme.cardBg,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          builder: (_, scrollCtrl) => Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'بدائل $title',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
                Text(
                  'المادة العلمية: ${scientificName.isEmpty ? 'غير محددة' : scientificName}',
                  style: const TextStyle(fontSize: 12, color: OwnerTheme.textSecondary),
                ),
                const Divider(height: 18),
                Expanded(
                  child: alts.isEmpty
                      ? const Center(child: Text('لا توجد بدائل مسجلة لهذه المادة العلمية'))
                      : ListView(
                          controller: scrollCtrl,
                          children: [
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: DataTable(
                                columns: const [
                                  DataColumn(label: Text('الاسم التجاري')),
                                  DataColumn(label: Text('الشركة')),
                                  DataColumn(label: Text('سعر الباكت')),
                                  DataColumn(label: Text('سعر الحبة')),
                                ],
                                rows: alts
                                    .map((a) => DataRow(cells: [
                                          DataCell(Text(a.nameAr)),
                                          DataCell(Text(a.companyName ?? '-')),
                                          DataCell(Text('${_fmt.format(a.packSellingPrice)} ر.ي')),
                                          DataCell(Text('${_fmt.format(a.sellingPrice)} ر.ي')),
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
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: OwnerTheme.lightBg,
      appBar: AppBar(
        title: const Text('إدارة المخزون وكتالوج الأدوية'),
        actions: [
          IconButton(
            tooltip: 'تحديث البيانات',
            onPressed: _loadAll,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          labelColor: OwnerTheme.primaryTeal,
          unselectedLabelColor: OwnerTheme.textSecondary,
          indicatorColor: OwnerTheme.primaryTeal,
          tabs: [
            Tab(text: 'المخزون المتوفر (${_liveMedicines.length})'),
            Tab(text: 'دليل الأدوية (${_fmt.format(_catalogTotalMatched)})'),
            Tab(text: 'الدفعات والصلاحية (${_batches.length})'),
            Tab(text: 'النواقص والطلبات (${_wanted.length})'),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: ScopeFilterBar(
              config: widget.config,
              onScopeChanged: () => _loadCloudData(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => _loadCatalogPage(resetPage: true),
              decoration: InputDecoration(
                hintText: 'ابحث بالاسم العربي، الإنجليزي، المادة العلمية، أو الباركود...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchCtrl.clear();
                          _loadCatalogPage(resetPage: true);
                        },
                      )
                    : null,
              ),
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              scrollDirection: Axis.horizontal,
              itemBuilder: (_, i) {
                final t = _typeFilters[i];
                final selected = _selectedType == t;
                return ChoiceChip(
                  label: Text(t, style: const TextStyle(fontSize: 11.5)),
                  selected: selected,
                  selectedColor: OwnerTheme.primaryTealSoft,
                  onSelected: (_) {
                    setState(() => _selectedType = t);
                    _loadCatalogPage(resetPage: true);
                  },
                );
              },
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemCount: _typeFilters.length,
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildLiveInventoryTable(),
                _buildCatalogTable(),
                _buildBatchesTable(),
                _buildWantedTable(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveInventoryTable() {
    if (_loadingCloud && _liveMedicines.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final list = _filteredLiveMedicines;
    if (list.isEmpty) {
      return const Center(
        child: Text(
          'لا توجد أصناف مخزون مطابقة متزامنة من النظام بعد',
          style: TextStyle(color: OwnerTheme.textMuted),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.all(10),
      decoration: OwnerTheme.cardDecoration(),
      child: Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 12,
              columns: const [
                DataColumn(label: Text('الاسم التجاري (عربي)')),
                DataColumn(label: Text('الاسم الإنجليزي')),
                DataColumn(label: Text('المادة العلمية')),
                DataColumn(label: Text('الشركة المصنعة')),
                DataColumn(label: Text('المورد / الوكيل')),
                DataColumn(label: Text('التعبئة')),
                DataColumn(label: Text('سعر الباكت')),
                DataColumn(label: Text('سعر الشريط')),
                DataColumn(label: Text('سعر الحبة')),
                DataColumn(label: Text('الرصيد الفعلي')),
                DataColumn(label: Text('حد التنبيه')),
                DataColumn(label: Text('الباركود')),
                DataColumn(label: Text('إجراءات')),
              ],
              rows: list.map((m) {
                final low = m.availableQuantity <= m.reorderLevel;
                final packDesc = '${m.qtyPerStrip} شريط × ${m.qtyPerPack} حبة';
                return DataRow(
                  cells: [
                    DataCell(Text(m.nameAr, style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(Text(m.nameEn)),
                    DataCell(Text(m.nameScientific, style: const TextStyle(color: OwnerTheme.primaryTeal))),
                    DataCell(Text(m.companyName.isEmpty ? '-' : m.companyName)),
                    DataCell(Text(m.supplierName.isEmpty ? '-' : m.supplierName)),
                    DataCell(Text(packDesc)),
                    DataCell(Text('${_fmt.format(m.packSellingPrice)} ر.ي')),
                    DataCell(Text('${_fmt.format(m.stripSellingPrice)} ر.ي')),
                    DataCell(Text('${_fmt.format(m.sellingPrice)} ر.ي', style: const TextStyle(fontWeight: FontWeight.w700, color: OwnerTheme.successGreen))),
                    DataCell(
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: (low ? OwnerTheme.dangerRed : OwnerTheme.primaryTeal).withOpacity(0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${m.availableQuantity} ${m.unit}',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: low ? OwnerTheme.dangerRed : OwnerTheme.primaryTeal,
                          ),
                        ),
                      ),
                    ),
                    DataCell(Text('${m.reorderLevel}')),
                    DataCell(Text(m.barcode)),
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'تعديل الأسعار',
                            icon: const Icon(Icons.edit_outlined, size: 18, color: OwnerTheme.accentBlue),
                            onPressed: () => _openPriceEditDialog(
                              localMedicineId: m.localId,
                              barcode: m.barcode,
                              medicineName: m.nameAr,
                              currentSellingPrice: m.sellingPrice,
                              currentStripPrice: m.stripSellingPrice,
                              currentPackPrice: m.packSellingPrice,
                              currentCartonPrice: m.cartonSellingPrice,
                            ),
                          ),
                          IconButton(
                            tooltip: 'البدائل العلمية',
                            icon: const Icon(Icons.alt_route_rounded, size: 18, color: OwnerTheme.primaryTeal),
                            onPressed: () => _showAlternativesSheet(
                              m.localId,
                              m.nameAr,
                              m.nameScientific,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCatalogTable() {
    if (_loadingCatalog && _catalogRows.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    final totalPages = (_catalogTotalMatched / _pageSize).ceil().clamp(1, 99999);
    final currentPageDisplay = _catalogPage + 1;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'النتائج: ${_fmt.format(_catalogTotalMatched)} دواء (صفحة $currentPageDisplay من $totalPages)',
                style: const TextStyle(fontSize: 11.5, color: OwnerTheme.textSecondary, fontWeight: FontWeight.w600),
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _catalogPage > 0
                        ? () {
                            _catalogPage--;
                            _loadCatalogPage();
                          }
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: (_catalogPage + 1) < totalPages
                        ? () {
                            _catalogPage++;
                            _loadCatalogPage();
                          }
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            decoration: OwnerTheme.cardDecoration(),
            child: Scrollbar(
              child: SingleChildScrollView(
                scrollDirection: Axis.vertical,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columnSpacing: 16,
                    horizontalMargin: 12,
                    columns: const [
                      DataColumn(label: Text('#')),
                      DataColumn(label: Text('الاسم التجاري (عربي)')),
                      DataColumn(label: Text('الاسم الإنجليزي')),
                      DataColumn(label: Text('المادة العلمية')),
                      DataColumn(label: Text('التصنيف/الشكل')),
                      DataColumn(label: Text('الشركة المصنعة')),
                      DataColumn(label: Text('المورد')),
                      DataColumn(label: Text('سعر الباكت')),
                      DataColumn(label: Text('سعر الشريط')),
                      DataColumn(label: Text('سعر الحبة')),
                      DataColumn(label: Text('الباركود')),
                      DataColumn(label: Text('إجراءات')),
                    ],
                    rows: _catalogRows.map((m) {
                      return DataRow(
                        cells: [
                          DataCell(Text('${m.id}')),
                          DataCell(Text(m.nameAr, style: const TextStyle(fontWeight: FontWeight.w700))),
                          DataCell(Text(m.nameEn)),
                          DataCell(Text(m.nameScientific, style: const TextStyle(color: OwnerTheme.primaryTeal))),
                          DataCell(Text(m.medicineType)),
                          DataCell(Text(m.companyName ?? '-')),
                          DataCell(Text(m.supplierName ?? '-')),
                          DataCell(Text('${_fmt.format(m.packSellingPrice)} ر.ي')),
                          DataCell(Text('${_fmt.format(m.stripSellingPrice)} ر.ي')),
                          DataCell(Text('${_fmt.format(m.sellingPrice)} ر.ي')),
                          DataCell(Text(m.barcode)),
                          DataCell(
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'تعديل السعر بالنظام',
                                  icon: const Icon(Icons.edit_outlined, size: 18, color: OwnerTheme.accentBlue),
                                  onPressed: () => _openPriceEditDialog(
                                    localMedicineId: m.id,
                                    barcode: m.barcode,
                                    medicineName: m.nameAr,
                                    currentSellingPrice: m.sellingPrice,
                                    currentStripPrice: m.stripSellingPrice,
                                    currentPackPrice: m.packSellingPrice,
                                    currentCartonPrice: m.cartonSellingPrice,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'عرض البدائل',
                                  icon: const Icon(Icons.alt_route_rounded, size: 18, color: OwnerTheme.primaryTeal),
                                  onPressed: () => _showAlternativesSheet(
                                    m.id,
                                    m.nameAr,
                                    m.nameScientific,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBatchesTable() {
    final list = _filteredBatches;
    if (list.isEmpty) {
      return const Center(
        child: Text('لا توجد دفعات متزامنة حالياً', style: TextStyle(color: OwnerTheme.textMuted)),
      );
    }

    return Container(
      margin: const EdgeInsets.all(10),
      decoration: OwnerTheme.cardDecoration(),
      child: Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 12,
              columns: const [
                DataColumn(label: Text('اسم الدواء')),
                DataColumn(label: Text('الباركود')),
                DataColumn(label: Text('رقم التشغيلة')),
                DataColumn(label: Text('الكمية')),
                DataColumn(label: Text('تاريخ الانتهاء')),
                DataColumn(label: Text('سعر الشراء')),
                DataColumn(label: Text('سعر البيع')),
                DataColumn(label: Text('الحالة')),
              ],
              rows: list.map((b) {
                final expired = b.isExpired;
                final near = b.daysUntilExpiry <= 90;
                final color = expired
                    ? OwnerTheme.dangerRed
                    : (near ? OwnerTheme.accentAmber : OwnerTheme.successGreen);
                final status = expired
                    ? 'منتهي'
                    : (near ? 'قريب الانتهاء (${b.daysUntilExpiry} ي)' : 'صالح');
                return DataRow(
                  cells: [
                    DataCell(Text(b.medicineName, style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(Text(b.barcode)),
                    DataCell(Text(b.batchNumber)),
                    DataCell(Text('${b.quantity}')),
                    DataCell(Text(DateFormat('yyyy-MM-dd').format(b.expiryDate))),
                    DataCell(Text('${_fmt.format(b.purchasePrice)} ر.ي')),
                    DataCell(Text('${_fmt.format(b.sellingPrice)} ر.ي')),
                    DataCell(Text(status, style: TextStyle(color: color, fontWeight: FontWeight.w700))),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWantedTable() {
    if (_wanted.isEmpty) {
      return const Center(
        child: Text('لا توجد نواقص مسجلة من العملاء', style: TextStyle(color: OwnerTheme.textMuted)),
      );
    }

    return Container(
      margin: const EdgeInsets.all(10),
      decoration: OwnerTheme.cardDecoration(),
      child: Scrollbar(
        child: SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 12,
              columns: const [
                DataColumn(label: Text('الدواء المطلوب')),
                DataColumn(label: Text('الشركة / التفاصيل')),
                DataColumn(label: Text('عدد الطلبات')),
                DataColumn(label: Text('العملاء')),
                DataColumn(label: Text('الهاتف')),
                DataColumn(label: Text('الحالة')),
                DataColumn(label: Text('التاريخ')),
              ],
              rows: _wanted.map((w) {
                return DataRow(
                  cells: [
                    DataCell(Text(w.medicineName, style: const TextStyle(fontWeight: FontWeight.w700))),
                    DataCell(Text(w.scientificName.isEmpty ? '-' : w.scientificName)),
                    DataCell(Text('${w.requestedQty}')),
                    DataCell(Text(w.customerName.isEmpty ? '-' : w.customerName)),
                    DataCell(Text(w.customerPhone.isEmpty ? '-' : w.customerPhone)),
                    DataCell(
                      Text(
                        w.isFulfilled ? 'تم التوفير' : 'مطلوب',
                        style: TextStyle(
                          color: w.isFulfilled ? OwnerTheme.successGreen : OwnerTheme.dangerRed,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    DataCell(Text(DateFormat('yyyy/MM/dd').format(w.createdAt))),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }
}
