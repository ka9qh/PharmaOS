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

  // حالة الاتصال والسحابة
  static final ValueNotifier<bool> isCloudOnline = ValueNotifier<bool>(true);
  static final ValueNotifier<String?> lastSyncError = ValueNotifier<String?>(null);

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
      lastSyncError.value = e.toString();
      return {'ok': false, 'error': e.toString()};
    }
  }

  // =====================================================================
  // مساعد طلبات HTTP مع كاش محلي تلقائي للنت الضعيف والانقطاع
  // =====================================================================
  static Future<({List<Map<String, dynamic>> rows, bool fromCache})> _getListWithCache({
    required OwnerConfig cfg,
    required String cacheKey,
    required String queryPath,
    Duration timeout = const Duration(seconds: 9),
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
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'sales_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_sales?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=created_at.desc&limit=$limit',
    );
    return (
      items: res.rows.map(CloudSale.fromJson).toList(),
      fromCache: res.fromCache,
    );
  }

  static Future<List<CloudSaleItem>> fetchSaleItems(
    OwnerConfig cfg,
    String invoiceNumber,
  ) async {
    final encoded = Uri.encodeComponent(invoiceNumber);
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'sale_items_${cfg.pharmacyId}_$invoiceNumber',
      queryPath:
          'cloud_sale_items?pharmacy_id=eq.${cfg.pharmacyId}&invoice_number=eq.$encoded&order=id.asc',
    );
    return res.rows.map(CloudSaleItem.fromJson).toList();
  }

  static Future<List<CloudPurchase>> fetchPurchases(
    OwnerConfig cfg, {
    int limit = 150,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'purchases_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_purchases?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=created_at.desc&limit=$limit',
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
      cacheKey: 'returns_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_returns?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=created_at.desc&limit=$limit',
    );
    return res.rows.map(CloudReturn.fromJson).toList();
  }

  // =====================================================================
  // 3. المخزون المتوفر والدفعات والأدوية
  // =====================================================================
  static Future<List<CloudMedicine>> fetchMedicinesLive(
    OwnerConfig cfg, {
    int limit = 800,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'medicines_live_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_medicines?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=available_quantity.desc,id.asc&limit=$limit',
    );
    return res.rows.map(CloudMedicine.fromJson).toList();
  }

  static Future<List<CloudBatch>> fetchBatches(
    OwnerConfig cfg, {
    int limit = 400,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'batches_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_batches?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&quantity=gt.0&order=expiry_date.asc&limit=$limit',
    );
    return res.rows.map(CloudBatch.fromJson).toList();
  }

  // =====================================================================
  // 4. المالية: موردين، عملاء، مصاريف، تقفيل اليوميات، الورديات، المحافظ
  // =====================================================================
  static Future<List<CloudSupplier>> fetchSuppliers(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'suppliers_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_suppliers?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=total_debt.desc',
    );
    return res.rows.map(CloudSupplier.fromJson).toList();
  }

  static Future<List<CloudCustomer>> fetchCustomers(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'customers_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_customers?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=total_debt.desc',
    );
    return res.rows.map(CloudCustomer.fromJson).toList();
  }

  static Future<List<CloudExpense>> fetchExpenses(
    OwnerConfig cfg, {
    int limit = 150,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'expenses_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_expenses?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=created_at.desc&limit=$limit',
    );
    return res.rows.map(CloudExpense.fromJson).toList();
  }

  static Future<List<CloudDayClosing>> fetchDayClosings(
    OwnerConfig cfg, {
    int limit = 60,
  }) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'closings_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_day_closings?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=closing_date.desc&limit=$limit',
    );
    return res.rows.map(CloudDayClosing.fromJson).toList();
  }

  static Future<CloudShift?> fetchActiveShift(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'shift_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_shifts?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=updated_at.desc&limit=1',
    );
    if (res.rows.isEmpty) return null;
    return CloudShift.fromJson(res.rows.first);
  }

  static Future<List<CloudWallet>> fetchWallets(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'wallets_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_wallets?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=local_id.asc',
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
      cacheKey: 'prescriptions_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_prescriptions?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=created_at.desc&limit=$limit',
    );
    return res.rows.map(CloudPrescription.fromJson).toList();
  }

  static Future<List<CloudWantedItem>> fetchWantedItems(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'wanted_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_wanted_items?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=created_at.desc&limit=200',
    );
    return res.rows.map(CloudWantedItem.fromJson).toList();
  }

  static Future<List<CloudWorker>> fetchWorkers(OwnerConfig cfg) async {
    final res = await _getListWithCache(
      cfg: cfg,
      cacheKey: 'workers_${cfg.pharmacyId}_${cfg.branchId}',
      queryPath:
          'cloud_workers?pharmacy_id=eq.${cfg.pharmacyId}&branch_id=eq.${cfg.branchId}&order=local_id.asc',
    );
    return res.rows.map(CloudWorker.fromJson).toList();
  }

  static Future<List<TeleConsultation>> fetchConsultations(OwnerConfig cfg) async {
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
              'branch_id': cfg.branchId,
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

    final String topic = 'realtime:stream_${cfg.pharmacyId}_${cfg.branchId}';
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
