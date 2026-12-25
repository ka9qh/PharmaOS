// خدمة الاتصال الشامل بالسحابة + البث المباشر الفوري WebSocket + الكاش المحلي - PharmaOS Owner App
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/supabase_config.dart';
import '../models/models.dart';
import 'catalog_db_service.dart';

class OwnerApiService {
  static const String _prefConfigKey = 'pharmaos_owner_config_v1';

  // حالة الاتصال والسحابة + نطاق العرض (الكل / فرع محدد / جهاز محدد)
  static final ValueNotifier<bool> isCloudOnline = ValueNotifier<bool>(true);
  static final ValueNotifier<String?> lastSyncError = ValueNotifier<String?>(null);
  static final ValueNotifier<String?> licenseBlockedReason = ValueNotifier<String?>(null);
  static final ValueNotifier<OwnerViewScope> activeScope =
      ValueNotifier<OwnerViewScope>(OwnerViewScope.all);
  static final ValueNotifier<List<CloudBranch>> branchesNotifier =
      ValueNotifier<List<CloudBranch>>([]);
  static final ValueNotifier<List<CloudDevice>> devicesNotifier =
      ValueNotifier<List<CloudDevice>>([]);

  static String _branchFilter() {
    final bId = activeScope.value.branchId;
    return bId != null ? '&branch_id=eq.$bId' : '';
  }

  static String _deviceFilter() {
    final dId = activeScope.value.deviceId;
    return (dId != null && dId.isNotEmpty)
        ? '&device_id=eq.${Uri.encodeComponent(dId)}'
        : '';
  }

  static String _scopeCacheTag() => activeScope.value.cacheSuffix;

  static int effectiveBranchId(OwnerConfig cfg) =>
      activeScope.value.branchId ?? cfg.branchId;

  // =====================================================================
  // إدارة الإعدادات وتسجيل الدخول
  // =====================================================================
  static Future<OwnerConfig?> getConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefConfigKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final cfg = OwnerConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      if (cfg.licenseKey.isEmpty) return null;
      return cfg;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveConfig(OwnerConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefConfigKey, jsonEncode(config.toJson()));
  }

  static Future<void> clearConfig() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefConfigKey);
  }

  static Map<String, String> _headers(OwnerConfig cfg, {bool preferUpsert = false}) => {
        'apikey': cfg.supabaseKey.isNotEmpty ? cfg.supabaseKey : SupabaseConfig.anonKey,
        'Authorization':
            'Bearer ${cfg.supabaseKey.isNotEmpty ? cfg.supabaseKey : SupabaseConfig.anonKey}',
        'x-license-key': cfg.licenseKey.trim(),
        'Content-Type': 'application/json',
        if (preferUpsert) 'Prefer': 'resolution=merge-duplicates,return=minimal',
      };

  static String _baseUrl(OwnerConfig cfg) {
    final url = cfg.supabaseUrl.trim().isNotEmpty ? cfg.supabaseUrl.trim() : SupabaseConfig.url;
    return url.endsWith('/') ? url.substring(0, url.length - 1) : url;
  }

  static Future<Map<String, dynamic>?> testConnection(OwnerConfig cfg) async {
    try {
      final res = await http
          .get(
            Uri.parse(
              '${_baseUrl(cfg)}/rest/v1/cloud_sales?pharmacy_id=eq.${cfg.pharmacyId}&limit=1',
            ),
            headers: _headers(cfg),
          )
          .timeout(SupabaseConfig.requestTimeout);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        isCloudOnline.value = true;
        lastSyncError.value = null;
        return {'ok': true};
      }
      isCloudOnline.value = false;
      return {'ok': false, 'error': 'HTTP ${res.statusCode}: ${res.body}'};
    } catch (e) {
      isCloudOnline.value = false;
      final err = e.toString();
      final isDns = err.contains('Failed host lookup') ||
          err.contains('No address associated with hostname') ||
          err.contains('errno = 7');
      final friendly = isDns
          ? 'عنوان سيرفر Supabase لا يستجيب (المشروع متوقف/Paused في Supabase بعد 7 أيام أو تغير رابطه). افتح لوحة Supabase واضغط Restore Project أو عدّل الرابط هنا.'
          : err;
      lastSyncError.value = friendly;
      return {'ok': false, 'error': friendly, 'isDnsError': isDns};
    }
  }

  /// جلب الاسم الرسمي للصيدلية ونوع الترخيص (single / multi_branch) من السحابة وتحديثه محلياً
  static Future<OwnerConfig> fetchPharmacyProfile(OwnerConfig cfg) async {
    try {
      final res = await http
          .get(
            Uri.parse(
              '${_baseUrl(cfg)}/rest/v1/pharmacies?license_key=eq.${Uri.encodeComponent(cfg.licenseKey)}&select=id,name,license_type,is_active&limit=1',
            ),
            headers: _headers(cfg),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is List && data.isEmpty) {
          licenseBlockedReason.value =
              'تم إلغاء وحذف ترخيص هذه الصيدلية من لوحة تحكم المطور.';
          await clearConfig();
          return cfg;
        }
        if (data is List && data.isNotEmpty) {
          final p = data.first as Map<String, dynamic>;
          if (p['is_active'] != true) {
            licenseBlockedReason.value =
                'تم إيقاف ترخيص هذه الصيدلية مؤقتاً من قِبل الإدارة.';
            await clearConfig();
            return cfg;
          }
          licenseBlockedReason.value = null;
          final updated = OwnerConfig(
            pharmacyId: (p['id'] as num?)?.toInt() ?? cfg.pharmacyId,
            branchId: cfg.branchId,
            pharmacyName: (p['name']?.toString().trim().isNotEmpty == true)
                ? p['name'].toString().trim()
                : cfg.pharmacyName,
            licenseKey: cfg.licenseKey,
            licenseType: p['license_type']?.toString() ?? cfg.licenseType,
            supabaseUrl: cfg.supabaseUrl,
            supabaseKey: cfg.supabaseKey,
          );
          await saveConfig(updated);
          return updated;
        }
      }
    } catch (_) {}
    return cfg;
  }

  /// جلب جميع الفروع المرتبطة بالصيدلية (مع استبعاد سجلات هواتف المدير من قائمة الفروع)
  static Future<List<CloudBranch>> fetchBranches(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'branches_${cfg.pharmacyId}',
      queryPath:
          'branches?pharmacy_id=eq.${cfg.pharmacyId}&order=id.asc',
    );
    final all = res.rows.map(CloudBranch.fromJson).toList();
    final branchesOnly = all.where((b) => !b.isOwnerPhone).toList();
    branchesNotifier.value = branchesOnly;
    return branchesOnly;
  }

  /// جلب جميع الأجهزة (الكاشيرات، السيرفر الرئيسي، وهواتف المدير المقترنة)
  static Future<List<CloudDevice>> fetchDevices(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'devices_${cfg.pharmacyId}',
      queryPath:
          'cloud_devices?pharmacy_id=eq.${cfg.pharmacyId}&order=is_main_server.desc,branch_id.asc,device_name.asc',
    );
    final list = res.rows.map(CloudDevice.fromJson).toList();
    devicesNotifier.value = list;
    return list;
  }

  /// تسجيل هاتف المدير في السحابة ليظهر تلقائياً في شاشة النظام (الهواتف المقترنة)
  static Future<void> registerOwnerDevice(OwnerConfig cfg) async {
    final ownerKey = 'OWNER-${cfg.pharmacyId}-${Platform.operatingSystem.toUpperCase()}';
    final devId = 'owner-${Platform.operatingSystem}-${cfg.pharmacyId}';
    try {
      await http
          .post(
            Uri.parse('${_baseUrl(cfg)}/rest/v1/cloud_devices'),
            headers: _headers(cfg, preferUpsert: true),
            body: jsonEncode({
              'pharmacy_id': cfg.pharmacyId,
              'branch_id': cfg.branchId,
              'branch_name': 'تطبيق المدير',
              'device_id': devId,
              'device_name': 'هاتف المدير (${Platform.operatingSystem})',
              'device_role': 'owner_mobile',
              'device_token': ownerKey,
              'is_main_server': false,
              'is_active': true,
              'last_seen_at': DateTime.now().toIso8601String(),
            }),
          )
          .timeout(const Duration(seconds: 7));
    } catch (_) {}

    // التسجيل التوافقي في جدول branches ليظهر في بطاقة "الهواتف والأجهزة المقترنة بتطبيق المدير"
    try {
      final checkRes = await http
          .get(
            Uri.parse(
              '${_baseUrl(cfg)}/rest/v1/branches?pharmacy_id=eq.${cfg.pharmacyId}&branch_activation_key=eq.${Uri.encodeComponent(ownerKey)}&limit=1',
            ),
            headers: _headers(cfg),
          )
          .timeout(const Duration(seconds: 7));
      if (checkRes.statusCode == 200) {
        final existing = jsonDecode(checkRes.body);
        if (existing is List && existing.isEmpty) {
          await http
              .post(
                Uri.parse('${_baseUrl(cfg)}/rest/v1/branches'),
                headers: _headers(cfg),
                body: jsonEncode({
                  'pharmacy_id': cfg.pharmacyId,
                  'name': 'هاتف المدير (${Platform.operatingSystem})',
                  'branch_activation_key': ownerKey,
                  'is_active': true,
                }),
              )
              .timeout(const Duration(seconds: 7));
        }
      }
    } catch (_) {}
  }

  // =====================================================================
  // مساعد طلبات HTTP مع كاش محلي تلقائي للنت الضعيف والانقطاع
  // =====================================================================
  static Future<({List<Map<String, dynamic>> rows, bool fromCache})> _getListWithCache({
    required OwnerConfig cfg,
    required String cacheKey,
    required String queryPath,
    Duration timeout = const Duration(seconds: 14),
  }) async {
    final url = '${_baseUrl(cfg)}/rest/v1/$queryPath';
    try {
      final res = await http.get(Uri.parse(url), headers: _headers(cfg)).timeout(timeout);
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is List) {
          final rows = decoded.whereType<Map<String, dynamic>>().toList();
          await CatalogDbService.writeCache(cacheKey, rows);
          isCloudOnline.value = true;
          lastSyncError.value = null;
          return (rows: rows, fromCache: false);
        }
      }
      lastSyncError.value = 'HTTP ${res.statusCode}';
    } catch (e) {
      isCloudOnline.value = false;
      lastSyncError.value = 'ضعف/انقطاع الاتصال: $e';
    }

    final cached = await CatalogDbService.readCache(cacheKey);
    if (cached is List) {
      return (rows: cached.whereType<Map<String, dynamic>>().toList(), fromCache: true);
    }
    return (rows: <Map<String, dynamic>>[], fromCache: true);
  }

  // =====================================================================
  // 1. لوحة المعلومات الشاملة (Dashboard Summary)
  // =====================================================================
  static Future<DashboardSummary> fetchDashboardSummary(OwnerConfig cfg) async {
    final results = await Future.wait([
      fetchSales(cfg, limit: 120),
      fetchPurchases(cfg, limit: 80),
      fetchReturns(cfg, limit: 80),
      fetchExpenses(cfg, limit: 80),
      fetchSuppliers(cfg),
      fetchCustomers(cfg),
      fetchBatches(cfg, limit: 300),
      fetchActiveShift(cfg),
      fetchConsultations(cfg),
      fetchWantedItems(cfg),
      fetchDayClosings(cfg, limit: 5),
      fetchMedicinesLive(cfg, limit: 400),
    ]);

    final salesRes = results[0] as ({List<CloudSale> items, bool fromCache});
    final purchases = results[1] as List<CloudPurchase>;
    final returns = results[2] as List<CloudReturn>;
    final expenses = results[3] as List<CloudExpense>;
    final suppliers = results[4] as List<CloudSupplier>;
    final customers = results[5] as List<CloudCustomer>;
    final batches = results[6] as List<CloudBatch>;
    final shift = results[7] as CloudShift?;
    final consultations = results[8] as List<TeleConsultation>;
    final wanted = results[9] as List<CloudWantedItem>;
    final closings = results[10] as List<CloudDayClosing>;
    final meds = results[11] as List<CloudMedicine>;

    final now = DateTime.now();
    bool isToday(DateTime dt) =>
        dt.year == now.year && dt.month == now.month && dt.day == now.day;

    final todaySalesList = salesRes.items
        .where((s) => isToday(s.createdAt) && s.status != 'cancelled' && s.status != 'void')
        .toList();
    final todaySalesTotal =
        todaySalesList.fold<double>(0.0, (sum, s) => sum + s.totalAmount);
    final walletToday = todaySalesList
        .where((s) => s.paymentMethod.contains('محفظة') || s.paymentMethod.contains('بطاقة'))
        .fold<double>(0.0, (sum, s) => sum + s.totalAmount);
    final creditToday = todaySalesList
        .where((s) => s.paymentMethod.contains('آجل') || s.paymentMethod.contains('اجل'))
        .fold<double>(0.0, (sum, s) => sum + s.totalAmount);

    final todayPurchasesTotal = purchases
        .where((p) => isToday(p.createdAt))
        .fold<double>(0.0, (sum, p) => sum + p.totalAmount);

    final todayReturnsTotal = returns
        .where((r) => isToday(r.createdAt))
        .fold<double>(0.0, (sum, r) => sum + r.totalAmount);

    final todayExpensesTotal = expenses
        .where((e) => isToday(e.createdAt))
        .fold<double>(0.0, (sum, e) => sum + e.amount);

    final cashDrawer = shift?.expectedCashInDrawer ??
        (todaySalesTotal - walletToday - creditToday - todayReturnsTotal - todayExpensesTotal);

    final expiringBatches = batches
        .where((b) => b.quantity > 0 && b.daysUntilExpiry <= 90)
        .toList()
      ..sort((a, b) => a.expiryDate.compareTo(b.expiryDate));

    final lowStockCount =
        meds.where((m) => m.availableQuantity > 0 && m.availableQuantity <= m.reorderLevel).length;

    return DashboardSummary(
      todaySales: todaySalesTotal,
      todayInvoicesCount: todaySalesList.length,
      todayPurchases: todayPurchasesTotal,
      todayReturns: todayReturnsTotal,
      todayExpenses: todayExpensesTotal,
      cashInDrawer: cashDrawer,
      walletSalesToday: walletToday,
      creditSalesToday: creditToday,
      totalSupplierDebt: suppliers.fold<double>(0.0, (s, x) => s + x.totalDebt),
      totalCustomerDebt: customers.fold<double>(0.0, (s, x) => s + x.totalDebt),
      expiringSoonCount: expiringBatches.length,
      lowStockCount: lowStockCount,
      pendingConsultationsCount:
          consultations.where((c) => c.status == 'pending').length,
      unreadWantedCount: wanted.where((w) => !w.isFulfilled).length,
      lastClosingProfit: closings.isNotEmpty ? closings.first.netProfit : 0.0,
      activeShift: shift,
      recentSales: salesRes.items.take(25).toList(),
      alertBatches: expiringBatches.take(20).toList(),
      isFromCache: salesRes.fromCache,
    );
  }

  // =====================================================================
  // 2. المبيعات وبنود الفواتير والمشتريات والمرتجعات
  // =====================================================================
  static Future<({List<CloudSale> items, bool fromCache})> fetchSales(
    OwnerConfig cfg, {
    int limit = 200,
  }) async {
    var res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'sales_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_sales?select=*,cloud_sale_items(count)&pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}${_deviceFilter()}&order=created_at.desc&limit=$limit',
    );
    if (res.fromCache && res.rows.isEmpty) {
      res = await _getListWithCache(
        cfg: cfg,
        cacheKey: 'sales_${cfg.pharmacyId}_${_scopeCacheTag()}',
        queryPath:
            'cloud_sales?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}${_deviceFilter()}&order=created_at.desc&limit=$limit',
      );
    }
    return (
      items: res.rows.map(CloudSale.fromJson).toList(),
      fromCache: res.fromCache,
    );
  }

  static Future<List<CloudSaleItem>> fetchSaleItems(
    OwnerConfig cfg,
    String saleId,
  ) async {
    final encoded = Uri.encodeComponent(saleId);
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'sale_items_${cfg.pharmacyId}_$saleId',
      queryPath:
          'cloud_sale_items?pharmacy_id=eq.${cfg.pharmacyId}&sale_id=eq.$encoded&order=id.asc',
    );
    return res.rows.map(CloudSaleItem.fromJson).toList();
  }

  static Future<List<CloudPurchase>> fetchPurchases(
    OwnerConfig cfg, {
    int limit = 150,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'purchases_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_purchases?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}&order=created_at.desc&limit=$limit',
    );
    return res.rows.map(CloudPurchase.fromJson).toList();
  }

  static Future<List<CloudPurchaseItem>> fetchPurchaseItems(
    OwnerConfig cfg,
    String purchaseNumber,
  ) async {
    final encoded = Uri.encodeComponent(purchaseNumber);
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'purchase_items_${cfg.pharmacyId}_$purchaseNumber',
      queryPath:
          'cloud_purchase_items?pharmacy_id=eq.${cfg.pharmacyId}&purchase_number=eq.$encoded&order=id.asc',
    );
    return res.rows.map(CloudPurchaseItem.fromJson).toList();
  }

  static Future<List<CloudReturn>> fetchReturns(
    OwnerConfig cfg, {
    int limit = 150,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'returns_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_returns?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}&order=created_at.desc&limit=$limit',
    );
    return res.rows.map(CloudReturn.fromJson).toList();
  }

  // =====================================================================
  // 3. المخزون المتوفر والدفعات والأدوية (مطابق 100% للمخزون الحقيقي بالنظام)
  // =====================================================================
  static Future<List<CloudMedicine>> fetchMedicinesLive(
    OwnerConfig cfg, {
    int limit = 800,
  }) async {
    final results = await Future.wait([
      _getListWithCache(
        cfg: cfg,
        cacheKey: 'medicines_live_${cfg.pharmacyId}',
        queryPath:
            'cloud_medicines?pharmacy_id=eq.${cfg.pharmacyId}&order=updated_at.desc&limit=$limit',
      ),
      _getListWithCache(
        cfg: cfg,
        cacheKey: 'batches_${cfg.pharmacyId}_${_scopeCacheTag()}',
        queryPath:
            'cloud_batches?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}&quantity=gt.0&order=expiry_date.asc&limit=500',
      ),
    ]);

    final cloudMedsList = results[0].rows.map(CloudMedicine.fromJson).toList();
    final cloudMedByLocalId = <int, CloudMedicine>{
      for (final m in cloudMedsList)
        if (m.localId > 0) m.localId: m,
    };

    // تجميع الكميات الفعلية من جدول الدفعات الحقيقي cloud_batches
    final qtyByMedId = <int, int>{};
    final purchaseByMedId = <int, double>{};
    final sellingByMedId = <int, double>{};
    for (final row in results[1].rows) {
      final mid = (row['medicine_id'] as num?)?.toInt() ?? 0;
      final qty = (row['quantity'] as num?)?.toInt() ?? 0;
      if (mid <= 0 || qty <= 0) continue;
      qtyByMedId[mid] = (qtyByMedId[mid] ?? 0) + qty;
      final pPrice = (row['purchase_price'] as num?)?.toDouble() ?? 0.0;
      final sPrice = (row['selling_price'] as num?)?.toDouble() ?? 0.0;
      if (pPrice > 0) purchaseByMedId[mid] = pPrice;
      if (sPrice > 0) sellingByMedId[mid] = sPrice;
    }

    if (qtyByMedId.isEmpty) {
      // لا يوجد مخزون فعلي متوفر في الدفعات
      return <CloudMedicine>[];
    }

    final catalogMap = await CatalogDbService.getMedicinesByIds(qtyByMedId.keys.toList());
    final stocked = <CloudMedicine>[];

    for (final entry in qtyByMedId.entries) {
      final mid = entry.key;
      final totalQty = entry.value;
      final cm = cloudMedByLocalId[mid];
      final cat = catalogMap[mid];

      final nameAr = (cm?.nameAr.trim().isNotEmpty == true)
          ? cm!.nameAr
          : (cat?.nameAr.trim().isNotEmpty == true ? cat!.nameAr : 'دواء #$mid');
      final nameEn = (cm?.nameEn.trim().isNotEmpty == true)
          ? cm!.nameEn
          : (cat?.nameEn ?? '');
      final nameSci = (cm?.nameScientific.trim().isNotEmpty == true)
          ? cm!.nameScientific
          : (cat?.nameScientific ?? '');
      final barcode = (cm?.barcode.trim().isNotEmpty == true)
          ? cm!.barcode
          : (cat?.barcode ?? '');

      final unitSell = (cm != null && cm.sellingPrice > 0)
          ? cm.sellingPrice
          : (sellingByMedId[mid] ?? cat?.sellingPrice ?? 0.0);
      final unitPurch = (cm != null && cm.purchasePrice > 0)
          ? cm.purchasePrice
          : (purchaseByMedId[mid] ?? cat?.purchasePrice ?? 0.0);
      final qStrip = (cm != null && cm.qtyPerStrip > 0)
          ? cm.qtyPerStrip
          : (cat?.qtyPerStrip ?? 1);
      final qPack = (cm != null && cm.qtyPerPack > 0)
          ? cm.qtyPerPack
          : (cat?.qtyPerPack ?? 1);

      final rawStripSell = cm?.stripSellingPrice ?? cat?.stripSellingPrice ?? 0.0;
      final effectiveStripSell = rawStripSell > 0 ? rawStripSell : (unitSell * qStrip);

      final rawPackSell = cm?.packSellingPrice ?? cat?.packSellingPrice ?? 0.0;
      final effectivePackSell = rawPackSell > 0 ? rawPackSell : (effectiveStripSell * qPack);

      stocked.add(CloudMedicine(
        id: cm?.id ?? '$mid',
        localId: mid,
        barcode: barcode,
        nameAr: nameAr,
        nameEn: nameEn,
        nameScientific: nameSci,
        medicineType: cm?.medicineType ?? cat?.medicineType ?? 'أدوية أخرى',
        categoryName: cm?.categoryName ?? cat?.categoryName ?? '',
        companyName: cm?.companyName ?? cat?.companyName ?? '',
        supplierName: cm?.supplierName ?? cat?.supplierName ?? '',
        sellingPrice: unitSell,
        purchasePrice: unitPurch,
        qtyPerStrip: qStrip,
        stripSellingPrice: effectiveStripSell,
        stripPurchasePrice: cm?.stripPurchasePrice ?? (unitPurch * qStrip),
        qtyPerPack: qPack,
        packSellingPrice: effectivePackSell,
        packPurchasePrice: cm?.packPurchasePrice ?? (unitPurch * qStrip * qPack),
        qtyPerCarton: cm?.qtyPerCarton ?? 1,
        cartonSellingPrice: cm?.cartonSellingPrice ?? 0.0,
        cartonPurchasePrice: cm?.cartonPurchasePrice ?? 0.0,
        availableQuantity: totalQty,
        reorderLevel: cm?.reorderLevel ?? 10,
        unit: cm?.unit ?? 'حبة',
        reserveField1: cm?.reserveField1,
        reserveField2: cm?.reserveField2,
        reserveField3: cm?.reserveField3,
      ));
    }

    stocked.sort((a, b) => b.availableQuantity.compareTo(a.availableQuantity));
    return stocked;
  }

  static Future<List<CloudBatch>> fetchBatches(
    OwnerConfig cfg, {
    int limit = 400,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'batches_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_batches?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}&quantity=gt.0&order=expiry_date.asc&limit=$limit',
    );
    final rawBatches = res.rows.map(CloudBatch.fromJson).toList();
    if (rawBatches.isEmpty) return rawBatches;

    // ربط أرقام الأدوية بأسمائها الحقيقية من الدليل المدمج حتى لا يظهر "صنف" أبداً
    final missingIds = rawBatches
        .where((b) => b.medicineId > 0 && (b.medicineName.isEmpty || b.medicineName == 'صنف'))
        .map((b) => b.medicineId)
        .toSet()
        .toList();
    if (missingIds.isEmpty) return rawBatches;

    final catalogMap = await CatalogDbService.getMedicinesByIds(missingIds);
    return rawBatches.map((b) {
      final cat = catalogMap[b.medicineId];
      if (cat == null) return b;
      return CloudBatch(
        id: b.id,
        localId: b.localId,
        medicineId: b.medicineId,
        medicineName: (b.medicineName.isNotEmpty && b.medicineName != 'صنف')
            ? b.medicineName
            : (cat.nameAr.isNotEmpty ? cat.nameAr : cat.nameEn),
        barcode: b.barcode.isNotEmpty ? b.barcode : cat.barcode,
        batchNumber: b.batchNumber,
        expiryDate: b.expiryDate,
        quantity: b.quantity,
        purchasePrice: b.purchasePrice,
        sellingPrice: b.sellingPrice > 0 ? b.sellingPrice : cat.sellingPrice,
      );
    }).toList();
  }

  // =====================================================================
  // 4. المالية: موردين، عملاء، مصاريف، تقفيل اليوميات، الورديات، المحافظ
  // =====================================================================
  static Future<List<CloudSupplier>> fetchSuppliers(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'suppliers_${cfg.pharmacyId}',
      queryPath:
          'cloud_suppliers?pharmacy_id=eq.${cfg.pharmacyId}&order=balance.desc',
    );
    return res.rows.map(CloudSupplier.fromJson).toList();
  }

  static Future<List<CloudCustomer>> fetchCustomers(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'customers_${cfg.pharmacyId}',
      queryPath:
          'cloud_customers?pharmacy_id=eq.${cfg.pharmacyId}&order=current_balance.desc',
    );
    return res.rows.map(CloudCustomer.fromJson).toList();
  }

  static Future<List<CloudExpense>> fetchExpenses(
    OwnerConfig cfg, {
    int limit = 150,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'expenses_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_expenses?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}&order=created_at.desc&limit=$limit',
    );
    return res.rows.map(CloudExpense.fromJson).toList();
  }

  static Future<List<CloudDayClosing>> fetchDayClosings(
    OwnerConfig cfg, {
    int limit = 60,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'closings_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_day_closings?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}&order=closing_date.desc&limit=$limit',
    );
    return res.rows.map(CloudDayClosing.fromJson).toList();
  }

  static Future<CloudShift?> fetchActiveShift(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'shift_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_shifts?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}${_deviceFilter()}&order=updated_at.desc&limit=1',
    );
    if (res.rows.isEmpty) return null;
    return CloudShift.fromJson(res.rows.first);
  }

  static Future<List<CloudWallet>> fetchWallets(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'wallets_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_wallets?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}&order=local_id.asc',
    );
    return res.rows.map(CloudWallet.fromJson).toList();
  }

  // =====================================================================
  // 5. الوصفات، النواقص، الموظفين، الاستشارات، النسخ الاحتياطي
  // =====================================================================
  static Future<List<CloudPrescription>> fetchPrescriptions(
    OwnerConfig cfg, {
    int limit = 120,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'prescriptions_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_prescriptions?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}&order=created_at.desc&limit=$limit',
    );
    return res.rows.map(CloudPrescription.fromJson).toList();
  }

  static Future<List<CloudWantedItem>> fetchWantedItems(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'wanted_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_wanted_items?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}&order=created_at.desc&limit=200',
    );
    return res.rows.map(CloudWantedItem.fromJson).toList();
  }

  static Future<List<CloudWorker>> fetchWorkers(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'workers_${cfg.pharmacyId}_${_scopeCacheTag()}',
      queryPath:
          'cloud_workers?pharmacy_id=eq.${cfg.pharmacyId}${_branchFilter()}&order=local_id.asc',
    );
    return res.rows.map(CloudWorker.fromJson).toList();
  }

  static Future<List<TeleConsultation>> fetchConsultations(OwnerConfig cfg) async {
    final primary = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'tele_consults_cloud_${cfg.pharmacyId}',
      queryPath:
          'cloud_tele_consultations?pharmacy_id=eq.${cfg.pharmacyId}&order=created_at.desc&limit=60',
    );
    if (primary.rows.isNotEmpty) {
      return primary.rows.map((r) => TeleConsultation.fromJson({
            ...r,
            'sender_name': r['pharmacist_name'] ?? r['sender_name'] ?? 'الصيدلي المناوب',
            'owner_reply': r['manager_reply'] ?? r['owner_reply'],
            'replied_at': r['answered_at'] ?? r['replied_at'],
          })).toList();
    }
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'tele_consults_${cfg.pharmacyId}',
      queryPath:
          'tele_consultations?pharmacy_id=eq.${cfg.pharmacyId}&order=created_at.desc&limit=60',
    );
    return res.rows.map(TeleConsultation.fromJson).toList();
  }

  static Future<bool> replyToConsultation({
    required OwnerConfig cfg,
    required String consultationId,
    required String ownerReply,
    required List<String> suggestedMedicines,
  }) async {
    try {
      final isNumericId = int.tryParse(consultationId) != null;
      if (isNumericId) {
        final res = await http
            .patch(
              Uri.parse('${_baseUrl(cfg)}/rest/v1/cloud_tele_consultations?id=eq.$consultationId'),
              headers: _headers(cfg),
              body: jsonEncode({
                'manager_reply': ownerReply,
                'manager_name': 'المدير (${cfg.pharmacyName})',
                'suggested_medicines': suggestedMedicines.join(', '),
                'status': 'answered',
                'answered_at': DateTime.now().toIso8601String(),
              }),
            )
            .timeout(SupabaseConfig.requestTimeout);
        if (res.statusCode >= 200 && res.statusCode < 300) return true;
      }
      final res = await http
          .patch(
            Uri.parse('${_baseUrl(cfg)}/rest/v1/tele_consultations?id=eq.$consultationId'),
            headers: _headers(cfg),
            body: jsonEncode({
              'owner_reply': ownerReply,
              'suggested_medicines': suggestedMedicines,
              'status': 'replied',
              'replied_at': DateTime.now().toIso8601String(),
            }),
          )
          .timeout(SupabaseConfig.requestTimeout);
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  static Future<List<CloudBackupRecord>> fetchBackupsHistory(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'backups_${cfg.pharmacyId}',
      queryPath:
          'cloud_backups_history?pharmacy_id=eq.${cfg.pharmacyId}&order=created_at.desc&limit=40',
    );
    return res.rows.map(CloudBackupRecord.fromJson).toList();
  }

  // =====================================================================
  // 6. الدردشة الفورية مع الكاشير
  // =====================================================================
  static Future<List<OwnerChatMessage>> fetchChatMessages(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'chat_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'owner_chat_messages?pharmacy_id=eq.${cfg.pharmacyId}&order=created_at.asc&limit=100',
    );
    return res.rows.map(OwnerChatMessage.fromJson).toList();
  }

  static Future<bool> sendChatMessage({
    required OwnerConfig cfg,
    required String messageText,
    String? imageBase64,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('${_baseUrl(cfg)}/rest/v1/owner_chat_messages'),
            headers: _headers(cfg),
            body: jsonEncode({
              'pharmacy_id': cfg.pharmacyId,
              'branch_id': cfg.branchId,
              'sender': 'owner',
              'sender_type': 'owner',
              'sender_name': 'المدير (${cfg.pharmacyName})',
              'message': messageText,
              'message_text': messageText,
              if (imageBase64 != null) 'image_base64': imageBase64,
            }),
          )
          .timeout(SupabaseConfig.requestTimeout);
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  // =====================================================================
  // 7. الأوامر السحابية (متوافقة مع type/payload و command_type/command_payload)
  // =====================================================================
  static Future<bool> sendRemoteCommand({
    required OwnerConfig cfg,
    required String commandType,
    required Map<String, dynamic> payload,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('${_baseUrl(cfg)}/rest/v1/remote_commands'),
            headers: _headers(cfg),
            body: jsonEncode({
              'pharmacy_id': cfg.pharmacyId,
              'branch_id': effectiveBranchId(cfg),
              if (activeScope.value.deviceId != null)
                'device_id': activeScope.value.deviceId,
              'type': commandType,
              'command_type': commandType,
              'payload': payload,
              'command_payload': payload,
              'status': 'pending',
            }),
          )
          .timeout(SupabaseConfig.requestTimeout);
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  /// إرسال أمر عن بُعد إلى جهاز الصيدلية وانتظار رد التنفيذ الفعلي (لتصفير الدرج أو جلب ملخص ERP التنفيذي)
  static Future<({bool ok, String message})> sendRemoteCommandAndAwaitResult({
    required OwnerConfig cfg,
    required String commandType,
    required Map<String, dynamic> payload,
    Duration timeout = const Duration(seconds: 16),
  }) async {
    try {
      final hdrs = {
        ..._headers(cfg),
        'Prefer': 'return=representation',
      };
      final res = await http
          .post(
            Uri.parse('${_baseUrl(cfg)}/rest/v1/remote_commands'),
            headers: hdrs,
            body: jsonEncode({
              'pharmacy_id': cfg.pharmacyId,
              'branch_id': effectiveBranchId(cfg),
              if (activeScope.value.deviceId != null)
                'device_id': activeScope.value.deviceId,
              'type': commandType,
              'command_type': commandType,
              'payload': payload,
              'command_payload': payload,
              'status': 'pending',
            }),
          )
          .timeout(SupabaseConfig.requestTimeout);

      if (res.statusCode < 200 || res.statusCode >= 300) {
        return (ok: false, message: 'تعذر إرسال الأمر للسحابة (HTTP ${res.statusCode})');
      }

      String? cmdId;
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
          cmdId = (decoded.first as Map)['id']?.toString();
        } else if (decoded is Map) {
          cmdId = decoded['id']?.toString();
        }
      } catch (_) {}

      if (cmdId == null || cmdId.isEmpty) {
        return (ok: true, message: 'تم إرسال الأمر إلى جهاز الصيدلية بنجاح');
      }

      final deadline = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(deadline)) {
        await Future.delayed(const Duration(milliseconds: 1100));
        try {
          final checkRes = await http
              .get(
                Uri.parse(
                  '${_baseUrl(cfg)}/rest/v1/remote_commands?id=eq.$cmdId&select=status,result_message,error_message&limit=1',
                ),
                headers: _headers(cfg),
              )
              .timeout(const Duration(seconds: 6));
          if (checkRes.statusCode == 200) {
            final rows = jsonDecode(checkRes.body);
            if (rows is List && rows.isNotEmpty && rows.first is Map) {
              final row = rows.first as Map;
              final st = (row['status'] ?? '').toString().toLowerCase();
              if (st == 'executed' || st == 'completed') {
                final msg = (row['result_message'] ?? 'تم التنفيذ بنجاح').toString();
                return (ok: true, message: msg);
              }
              if (st == 'failed') {
                final err = (row['error_message'] ?? row['result_message'] ?? 'فشل التنفيذ').toString();
                return (ok: false, message: err);
              }
            }
          }
        } catch (_) {}
      }
      return (
        ok: false,
        message: 'تم إرسال الأمر لكن جهاز الصيدلية غير متصل حالياً — سيُنفّذ تلقائياً فور اتصال النظام.',
      );
    } catch (e) {
      return (ok: false, message: 'خطأ في الاتصال: $e');
    }
  }

  static Future<bool> updateMedicinePrice({
    required OwnerConfig cfg,
    required int localMedicineId,
    required String barcode,
    required String medicineName,
    required double newSellingPrice,
    double? newStripPrice,
    double? newPackPrice,
    double? newCartonPrice,
  }) async {
    return sendRemoteCommand(
      cfg: cfg,
      commandType: 'price_update',
      payload: {
        'local_medicine_id': localMedicineId,
        'barcode': barcode,
        'medicine_name': medicineName,
        'new_price': newSellingPrice,
        if (newStripPrice != null) 'new_strip_price': newStripPrice,
        if (newPackPrice != null) 'new_pack_price': newPackPrice,
        if (newCartonPrice != null) 'new_carton_price': newCartonPrice,
      },
    );
  }

  static Future<bool> triggerRemoteSyncNow(OwnerConfig cfg) {
    return sendRemoteCommand(
      cfg: cfg,
      commandType: 'force_sync',
      payload: {'requested_at': DateTime.now().toIso8601String()},
    );
  }

  // =====================================================================
  // 8. استقبال البث المباشر الفوري الحقيقي (WebSocket Phoenix + fallback HTTP)
  // =====================================================================
  static Future<CloudStreamFrame?> fetchLatestStreamFrame(
    OwnerConfig cfg,
    String channel,
  ) async {
    try {
      final res = await http
          .get(
            Uri.parse(
              '${_baseUrl(cfg)}/rest/v1/cloud_stream_frames?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&stream_type=eq.$channel&order=created_at.desc&limit=1',
            ),
            headers: _headers(cfg),
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is List && decoded.isNotEmpty) {
          return CloudStreamFrame.fromJson(decoded.first as Map<String, dynamic>);
        }
      }
    } catch (_) {}
    return null;
  }

  static StreamController<LiveStreamUpdate> connectLiveStream({
    required OwnerConfig cfg,
    String initialChannel = 'screen',
    String initialQuality = 'auto',
    bool initialWholeScreen = false,
    required void Function(String statusText, bool isConnected) onStatus,
    required void Function(String reason) onDesktopDataUpdated,
  }) {
    final controller = StreamController<LiveStreamUpdate>.broadcast();
    WebSocket? ws;
    Timer? heartbeatTimer;
    Timer? keepAliveTimer;
    Timer? fallbackPollTimer;
    Timer? reconnectTimer;
    bool disposed = false;
    int refCounter = 1;
    String currentChannel = initialChannel; // 'screen' | 'camera'
    String currentQuality = initialQuality; // 'auto' | 'low' | 'medium' | 'high'
    bool currentWholeScreen = initialWholeScreen;
    bool streamPaused = false;
    DateTime lastWsFrameAt = DateTime.fromMillisecondsSinceEpoch(0);

    final int targetBranchId = effectiveBranchId(cfg);
    final String topic = 'realtime:stream_${cfg.pharmacyId}_$targetBranchId';
    final Map<String, Map<String, dynamic>> chunkBuffers = {};

    void sendWsJson(Map<String, dynamic> data) {
      try {
        if (ws != null && ws!.readyState == WebSocket.open) {
          ws!.add(jsonEncode(data));
        }
      } catch (_) {}
    }

    void sendBroadcast(String event, Map<String, dynamic> payload) {
      sendWsJson({
        'topic': topic,
        'event': 'broadcast',
        'payload': {'type': 'broadcast', 'event': event, 'payload': payload},
        'ref': (refCounter++).toString(),
      });
    }

    void sendStreamControl({
      required String action,
      String? channel,
      String? quality,
      bool? wholeScreen,
    }) {
      if (channel != null) currentChannel = channel;
      if (quality != null) currentQuality = quality;
      if (wholeScreen != null) currentWholeScreen = wholeScreen;
      streamPaused = (action == 'stop');

      if (action == 'switch' && currentChannel == 'camera') {
        sendBroadcast('stream_control', {'action': 'stop', 'channel': 'screen'});
      } else if (action == 'switch' && currentChannel == 'screen') {
        sendBroadcast('stream_control', {'action': 'stop', 'channel': 'camera'});
      }

      final wsAction = action == 'switch' ? 'start' : action;
      sendBroadcast('stream_control', {
        'action': wsAction,
        'channel': action == 'stop' ? 'all' : currentChannel,
        'quality': currentQuality,
        'whole_screen': currentWholeScreen,
        'ts': DateTime.now().millisecondsSinceEpoch,
      });

      final String cmdType;
      if (wsAction == 'stop') {
        cmdType = currentChannel == 'camera' ? 'stop_camera_stream' : 'stop_screen_stream';
      } else {
        cmdType = currentChannel == 'camera' ? 'start_camera_stream' : 'start_screen_stream';
      }
      if (action != 'keepalive') {
        unawaited(
          sendRemoteCommand(
            cfg: cfg,
            commandType: cmdType,
            payload: {
              'quality': currentQuality,
              'whole_screen': currentWholeScreen,
            },
          ),
        );
      }
    }

    _activeControlDispatch = sendStreamControl;

    Future<void> connectSocket() async {
      if (disposed) return;
      onStatus('جاري الاتصال بقناة البث المباشر...', false);
      try {
        final base = _baseUrl(cfg);
        final wsUrl = base.replaceFirst('https://', 'wss://').replaceFirst('http://', 'ws://');
        final key = cfg.supabaseKey.isNotEmpty ? cfg.supabaseKey : SupabaseConfig.anonKey;
        final uri = '$wsUrl/realtime/v1/websocket?apikey=${Uri.encodeComponent(key)}&vsn=1.0.0';

        ws = await WebSocket.connect(uri).timeout(const Duration(seconds: 10));
        if (disposed) {
          await ws?.close();
          return;
        }

        sendWsJson({
          'topic': topic,
          'event': 'phx_join',
          'payload': {
            'config': {
              'broadcast': {'self': false, 'ack': false},
              'presence': {'key': 'owner_${cfg.pharmacyId}_${cfg.branchId}'},
            }
          },
          'ref': (refCounter++).toString(),
        });

        onStatus('متصل ببث الصيدلية الفوري (فيديو حي)', true);

        heartbeatTimer?.cancel();
        heartbeatTimer = Timer.periodic(const Duration(seconds: 18), (_) {
          sendWsJson({
            'topic': 'phoenix',
            'event': 'heartbeat',
            'payload': {},
            'ref': (refCounter++).toString(),
          });
        });

        keepAliveTimer?.cancel();
        keepAliveTimer = Timer.periodic(const Duration(seconds: 7), (_) {
          if (!streamPaused) {
            sendBroadcast('stream_control', {
              'action': 'keepalive',
              'channel': currentChannel,
              'quality': currentQuality,
              'whole_screen': currentWholeScreen,
            });
          }
        });

        // طلب بدء البث فوراً عند فتح القناة
        Future.delayed(const Duration(milliseconds: 250), () {
          if (!disposed && !streamPaused) {
            sendStreamControl(action: 'start', channel: currentChannel);
          }
        });

        // خط احتياط تلقائي للنت الضعيف جداً إذا توقف WebSocket لأكثر من 3 ثوانٍ
        fallbackPollTimer?.cancel();
        fallbackPollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
          if (disposed || streamPaused) return;
          if (DateTime.now().difference(lastWsFrameAt).inMilliseconds < 2800) return;
          final frame = await fetchLatestStreamFrame(cfg, currentChannel);
          if (frame != null && frame.decodedBytes != null && !controller.isClosed) {
            controller.add(LiveStreamUpdate(
              frameType: frame.frameType,
              bytes: frame.decodedBytes!,
              byteLength: frame.decodedBytes!.length,
              capturedAt: frame.capturedAt,
              profile: currentQuality,
            ));
          }
        });

        ws!.listen(
          (rawMsg) {
            if (disposed) return;
            try {
              final decoded = jsonDecode(rawMsg.toString());
              if (decoded is! Map<String, dynamic>) return;
              if (decoded['event'] == 'broadcast' && decoded['payload'] is Map) {
                final outer = decoded['payload'] as Map<String, dynamic>;
                final ev = outer['event']?.toString() ?? '';
                final payload = outer['payload'];
                if (ev == 'frame_chunk' && payload is Map) {
                  // الصيغة المباشرة المرسلة من سورس النظام (frame / channel)
                  final directFrame = payload['frame']?.toString();
                  final channelName =
                      (payload['channel'] ?? payload['stream_type'] ?? payload['mode'] ?? currentChannel)
                          .toString();
                  final prof = (payload['quality'] ?? payload['profile'] ?? currentQuality).toString();
                  if (directFrame != null && directFrame.isNotEmpty) {
                    final bytes = base64Decode(directFrame);
                    lastWsFrameAt = DateTime.now();
                    if (!controller.isClosed) {
                      controller.add(LiveStreamUpdate(
                        frameType: channelName,
                        bytes: bytes,
                        byteLength: bytes.length,
                        capturedAt: DateTime.now(),
                        profile: prof,
                      ));
                    }
                    return;
                  }

                  // دعم احتياطي في حال إرسال أجزاء مقسمة
                  final fid = payload['fid']?.toString() ?? '';
                  final idx = (payload['idx'] as num?)?.toInt() ?? 0;
                  final total = (payload['tot'] as num?)?.toInt() ?? 1;
                  final data = payload['d']?.toString() ?? '';
                  if (fid.isEmpty || data.isEmpty) return;

                  if (total == 1) {
                    final bytes = base64Decode(data);
                    lastWsFrameAt = DateTime.now();
                    if (!controller.isClosed) {
                      controller.add(LiveStreamUpdate(
                        frameType: channelName,
                        bytes: bytes,
                        byteLength: bytes.length,
                        capturedAt: DateTime.now(),
                        profile: prof,
                      ));
                    }
                  } else {
                    final entry = chunkBuffers.putIfAbsent(fid, () => {
                          'tot': total,
                          'mode': channelName,
                          'profile': prof,
                          'parts': <int, String>{},
                          'ts': DateTime.now().millisecondsSinceEpoch,
                        });
                    final parts = entry['parts'] as Map<int, String>;
                    parts[idx] = data;
                    if (parts.length >= total) {
                      final sb = StringBuffer();
                      bool complete = true;
                      for (var i = 0; i < total; i++) {
                        final chunk = parts[i];
                        if (chunk == null) {
                          complete = false;
                          break;
                        }
                        sb.write(chunk);
                      }
                      chunkBuffers.remove(fid);
                      if (complete) {
                        final bytes = base64Decode(sb.toString());
                        lastWsFrameAt = DateTime.now();
                        if (!controller.isClosed) {
                          controller.add(LiveStreamUpdate(
                            frameType: channelName,
                            bytes: bytes,
                            byteLength: bytes.length,
                            capturedAt: DateTime.now(),
                            profile: prof,
                          ));
                        }
                      }
                    }
                  }
                } else if (ev == 'stream_status' && payload is Map) {
                  if (payload['available'] == false) {
                    onStatus(
                      payload['message']?.toString() ?? 'الكاميرا غير متوفرة حالياً',
                      true,
                    );
                  }
                } else if (ev == 'sync_updated' && payload is Map) {
                  onDesktopDataUpdated(payload['reason']?.toString() ?? 'update');
                }
              }
            } catch (_) {}
          },
          onDone: () {
            if (!disposed) {
              onStatus('انقطع اتصال البث — جاري إعادة الاتصال...', false);
              reconnectTimer?.cancel();
              reconnectTimer = Timer(const Duration(seconds: 3), connectSocket);
            }
          },
          onError: (_) {
            if (!disposed) {
              onStatus('تعذر البث عبر الشبكة — إعادة المحاولة...', false);
              reconnectTimer?.cancel();
              reconnectTimer = Timer(const Duration(seconds: 4), connectSocket);
            }
          },
          cancelOnError: true,
        );
      } catch (e) {
        if (!disposed) {
          onStatus('وضع الاحتياط للشبكة الضعيفة: $e', false);
          fallbackPollTimer?.cancel();
          fallbackPollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
            if (disposed || streamPaused) return;
            final frame = await fetchLatestStreamFrame(cfg, currentChannel);
            if (frame != null && frame.decodedBytes != null && !controller.isClosed) {
              controller.add(LiveStreamUpdate(
                frameType: frame.frameType,
                bytes: frame.decodedBytes!,
                byteLength: frame.decodedBytes!.length,
                capturedAt: frame.capturedAt,
                profile: currentQuality,
              ));
            }
          });
          reconnectTimer?.cancel();
          reconnectTimer = Timer(const Duration(seconds: 5), connectSocket);
        }
      }
    }

    controller.onCancel = () {
      disposed = true;
      try {
        sendBroadcast('stream_control', {'action': 'stop', 'channel': 'all'});
        unawaited(
          sendRemoteCommand(
            cfg: cfg,
            commandType: 'stop_screen_stream',
            payload: {},
          ),
        );
        unawaited(
          sendRemoteCommand(
            cfg: cfg,
            commandType: 'stop_camera_stream',
            payload: {},
          ),
        );
      } catch (_) {}
      heartbeatTimer?.cancel();
      keepAliveTimer?.cancel();
      fallbackPollTimer?.cancel();
      reconnectTimer?.cancel();
      ws?.close();
      if (_activeControlDispatch == sendStreamControl) {
        _activeControlDispatch = null;
      }
    };

    unawaited(connectSocket());
    return controller;
  }

  static void Function({
    required String action,
    String? channel,
    String? quality,
    bool? wholeScreen,
  })? _activeControlDispatch;

  static void dispatchActiveStreamControl({
    required String action,
    String? channel,
    String? quality,
    bool? wholeScreen,
  }) {
    _activeControlDispatch?.call(
      action: action,
      channel: channel,
      quality: quality,
      wholeScreen: wholeScreen,
    );
  }
}
