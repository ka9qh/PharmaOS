// شاشة المخزون المتوفر + كتالوج الـ 33,558 دواء + الدفعات والصلاحية + النواقص (جداول نظام كاملة)
import 'dart:async';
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
  String _batchExpiryFilter = 'all'; // all | expired | soon
  static const List<String> _typeFilters = [
    'الكل',
    'تجميل وأطفال وحفاضات',
    'حبوب وأقراص',
    'إبر وحقن',
    'علب وزجاج ومغديات',
    'فراشات وسرنجات',
    'أدوية أخرى',
  ];

  static bool _isCosmeticOrBabyItem(CloudMedicine m) {
    final t = '${m.medicineType} ${m.nameAr} ${m.nameEn} ${m.unit}'.toLowerCase();
    const keywords = [
      'تجميل', 'حفاض', 'بامبرز', 'فاين بيبي', 'رضاع', 'حليب', 'سيريلاك',
      'ريري', 'بيسكي', 'فازلين', 'شامبو', 'معجون', 'فرشاة', 'عطر', 'مل',
      'كريم', 'لوشن', 'صابون', 'مغذي', 'مشه', 'أطفال', 'pampers', 'diaper',
      'shampoo', 'vaseline', 'perfume', 'milk', 'cerelac', 'cosmetic',
    ];
    return keywords.any((k) => t.contains(k));
  }

  // بيانات السحابة المباشرة
  List<CloudMedicine> _liveMedicines = [];
  List<CloudBatch> _batches = [];
  List<CloudWantedItem> _wanted = [];
  bool _loadingCloud = true;
  Timer? _liveRefreshTimer;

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
    _liveRefreshTimer = Timer.periodic(
      const Duration(seconds: 12),
      (_) => _loadCloudData(silent: true),
    );
  }

  @override
  void dispose() {
    _liveRefreshTimer?.cancel();
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([_loadCloudData(), _loadCatalogPage(resetPage: true)]);
  }

  Future<void> _loadCloudData({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loadingCloud = true);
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
      if (_selectedType == 'تجميل وأطفال وحفاضات') {
        if (!_isCosmeticOrBabyItem(m)) return false;
      } else if (_selectedType != 'الكل' && m.medicineType != _selectedType) {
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
      if (_batchExpiryFilter == 'expired' && !b.isExpired) return false;
      if (_batchExpiryFilter == 'soon' && (b.isExpired || b.daysUntilExpiry > 90)) {
        return false;
      }
      if (q.isEmpty) return true;
      return b.medicineName.toLowerCase().contains(q) ||
          b.barcode.toLowerCase().contains(q) ||
          b.batchNumber.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _openReconcileDialog(CloudMedicine m) async {
    final sPerPack = m.qtyPerPack > 0 ? m.qtyPerPack : 1;
    final pPerStrip = m.qtyPerStrip > 0 ? m.qtyPerStrip : 1;
    final pillsPerPack = sPerPack * pPerStrip;

    final initPacks = pillsPerPack > 1 ? (m.availableQuantity ~/ pillsPerPack) : 0;
    final rem = pillsPerPack > 1 ? (m.availableQuantity % pillsPerPack) : m.availableQuantity;
    final initStrips = pPerStrip > 1 ? (rem ~/ pPerStrip) : 0;
    final initPills = pPerStrip > 1 ? (rem % pPerStrip) : rem;

    final packsCtrl = TextEditingController(text: initPacks.toString());
    final stripsCtrl = TextEditingController(text: initStrips.toString());
    final pillsCtrl = TextEditingController(text: initPills.toString());
    final noteCtrl = TextEditingController(text: 'جرد فعلي من تطبيق المدير');

    int computeTotal() {
      final pk = int.tryParse(packsCtrl.text.trim()) ?? 0;
      final st = int.tryParse(stripsCtrl.text.trim()) ?? 0;
      final pl = int.tryParse(pillsCtrl.text.trim()) ?? 0;
      if (pillsPerPack <= 1) return pl;
      return (pk * pillsPerPack) + (st * pPerStrip) + pl;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final actualPills = computeTotal();
          final diffPills = actualPills - m.availableQuantity;
          final isSurplus = diffPills > 0;
          final bookLabel = CloudMedicine.formatPackStripPill(
            totalPills: m.availableQuantity,
            qtyPerPack: m.qtyPerPack,
            qtyPerStrip: m.qtyPerStrip,
            unitLabel: m.unit,
          );
          final actualLabel = CloudMedicine.formatPackStripPill(
            totalPills: actualPills,
            qtyPerPack: m.qtyPerPack,
            qtyPerStrip: m.qtyPerStrip,
            unitLabel: m.unit,
          );
          final diffLabel = CloudMedicine.formatPackStripPill(
            totalPills: diffPills.abs(),
            qtyPerPack: m.qtyPerPack,
            qtyPerStrip: m.qtyPerStrip,
            unitLabel: m.unit,
          );
          final costImpact = diffPills.abs() * m.purchasePrice;

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: Text('جرد فعلي: ${m.nameAr}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: OwnerTheme.primaryTealSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('الرصيد الدفتري المسجل: $bookLabel', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                          const SizedBox(height: 4),
                          Text('الجرد المعدود الآن: $actualLabel', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: OwnerTheme.primaryTeal)),
                          if (diffPills != 0) ...[
                            const Divider(height: 12),
                            Text(
                              'الفارق (${isSurplus ? "فائض" : "عجز"}): ${isSurplus ? "+" : "-"} $diffLabel (${isSurplus ? "+" : "-"}${_fmt.format(costImpact)} ر.ي)',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5,
                                color: isSurplus ? OwnerTheme.successGreen : OwnerTheme.dangerRed,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        if (pillsPerPack > 1) ...[
                          Expanded(
                            child: TextField(
                              controller: packsCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'باكت'),
                              onChanged: (_) => setS(() {}),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (pPerStrip > 1) ...[
                          Expanded(
                            child: TextField(
                              controller: stripsCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'شريط'),
                              onChanged: (_) => setS(() {}),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: TextField(
                            controller: pillsCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(labelText: pillsPerPack > 1 ? 'حبة' : 'الكمية'),
                            onChanged: (_) => setS(() {}),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(labelText: 'سبب / ملاحظة القيد المحاسبي'),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('إلغاء'),
                ),
                ElevatedButton.icon(
                  onPressed: diffPills == 0 ? null : () => Navigator.pop(ctx, true),
                  icon: const Icon(Icons.check_circle_outline, size: 17),
                  label: const Text('اعتماد الجرد وترحيل القيد'),
                ),
              ],
            ),
          );
        },
      ),
    );

    if (confirmed == true && mounted) {
      final actualPills = computeTotal();
      final ok = await OwnerApiService.sendRemoteCommand(
        cfg: widget.config,
        commandType: 'reconcile_stock',
        payload: {
          'medicine_id': m.localId,
          'medicine_name': m.nameAr,
          'actual_quantity': actualPills,
          'note': noteCtrl.text.trim(),
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: ok ? OwnerTheme.successGreen : OwnerTheme.dangerRed,
            content: Text(ok ? 'تم إرسال الجرد الفعلي واعتماد القيد بالنظام ✓' : 'تعذر إرسال الجرد — تحقق من الاتصال'),
          ),
        );
        if (ok) {
          await Future.delayed(const Duration(seconds: 2));
          _loadCloudData(silent: true);
        }
      }
    }
    packsCtrl.dispose();
    stripsCtrl.dispose();
    pillsCtrl.dispose();
    noteCtrl.dispose();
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
                final packDesc = (m.qtyPerPack > 1 || m.qtyPerStrip > 1)
                    ? '${m.qtyPerPack} شريط/باكت • ${m.qtyPerStrip} حبة/شريط'
                    : 'وحدة مفردة';
                final formattedBalance = CloudMedicine.formatPackStripPill(
                  totalPills: m.availableQuantity,
                  qtyPerPack: m.qtyPerPack,
                  qtyPerStrip: m.qtyPerStrip,
                  unitLabel: m.unit,
                );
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
                          color: (low ? OwnerTheme.dangerRed : OwnerTheme.primaryTeal).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          formattedBalance,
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
                            tooltip: 'جرد فعلي (باكت/شريط/حبة)',
                            icon: const Icon(Icons.fact_check_outlined, size: 18, color: OwnerTheme.successGreen),
                            onPressed: () => _openReconcileDialog(m),
                          ),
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
    final expiredCount = _batches.where((b) => b.isExpired).length;
    final soonCount = _batches.where((b) => !b.isExpired && b.daysUntilExpiry <= 90).length;
    final list = _filteredBatches;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  label: Text('الكل (${_batches.length})', style: const TextStyle(fontSize: 11.5)),
                  selected: _batchExpiryFilter == 'all',
                  onSelected: (_) => setState(() => _batchExpiryFilter = 'all'),
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  avatar: const Icon(Icons.error_outline, size: 15, color: OwnerTheme.dangerRed),
                  label: Text(
                    'منتهي الصلاحية ($expiredCount)',
                    style: const TextStyle(fontSize: 11.5, color: OwnerTheme.dangerRed, fontWeight: FontWeight.w700),
                  ),
                  selected: _batchExpiryFilter == 'expired',
                  selectedColor: OwnerTheme.dangerRed.withOpacity(0.14),
                  onSelected: (_) => setState(() => _batchExpiryFilter = 'expired'),
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  avatar: const Icon(Icons.warning_amber_rounded, size: 15, color: OwnerTheme.accentAmber),
                  label: Text(
                    'قريب الانتهاء ≤ 90 يوم ($soonCount)',
                    style: const TextStyle(fontSize: 11.5, color: OwnerTheme.accentAmber, fontWeight: FontWeight.w700),
                  ),
                  selected: _batchExpiryFilter == 'soon',
                  selectedColor: OwnerTheme.accentAmber.withOpacity(0.14),
                  onSelected: (_) => setState(() => _batchExpiryFilter = 'soon'),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? const Center(
                  child: Text('لا توجد دفعات مطابقة لهذا الفلتر', style: TextStyle(color: OwnerTheme.textMuted)),
                )
              : Container(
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
                            final matchedMed = _liveMedicines.where((m) => m.localId == b.medicineId).firstOrNull;
                            final formattedBatchQty = matchedMed != null
                                ? CloudMedicine.formatPackStripPill(
                                    totalPills: b.quantity,
                                    qtyPerPack: matchedMed.qtyPerPack,
                                    qtyPerStrip: matchedMed.qtyPerStrip,
                                    unitLabel: matchedMed.unit,
                                  )
                                : '${b.quantity}';
                            return DataRow(
                              cells: [
                                DataCell(Text(b.medicineName, style: const TextStyle(fontWeight: FontWeight.w700))),
                                DataCell(Text(b.barcode)),
                                DataCell(Text(b.batchNumber)),
                                DataCell(Text(formattedBatchQty, style: const TextStyle(fontWeight: FontWeight.w700, color: OwnerTheme.primaryTeal))),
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
                ),
        ),
      ],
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
