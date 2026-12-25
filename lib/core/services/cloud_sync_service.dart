// خدمة المزامنة السحابية الشاملة اللحظية مع طابور العمل دون اتصال - PharmaOS Cloud Sync Engine
import 'dart:async';
import 'app_refresh_bus.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:drift/drift.dart' as drift;

import '../config/supabase_config.dart';
import '../di/service_locator.dart';
import '../database/app_database.dart';
import 'license_service.dart';
import 'connectivity_monitor_service.dart';
import 'device_branch_manager_service.dart';
import 'shift_manager_service.dart';
import 'wanted_medicines_service.dart';
import '../../features/settings/domain/repositories/settings_repository.dart';

class PharmacyProfileUpdateResult {
  final bool ok;
  final String message;
  final bool isOffline;
  final bool needsSqlMigration;
  final String? updatedName;
  final String? updatedPhone;

  const PharmacyProfileUpdateResult({
    required this.ok,
    required this.message,
    this.isOffline = false,
    this.needsSqlMigration = false,
    this.updatedName,
    this.updatedPhone,
  });
}

class CloudSyncResult {
  final bool isSuccess;
  final int syncedSales;
  final int syncedMedicines;
  final int syncedClosings;
  final String? message;

  const CloudSyncResult({
    required this.isSuccess,
    this.syncedSales = 0,
    this.syncedMedicines = 0,
    this.syncedClosings = 0,
    this.message,
  });
}

class CloudSyncService {
  static final CloudSyncService _instance = CloudSyncService._internal();
  factory CloudSyncService() => _instance;
  CloudSyncService._internal();

  static bool _isSyncing = false;
  static bool _syncRequestedWhileBusy = false;
  static Timer? _debounceTimer;
  static Timer? _periodicTimer;
  static void Function(int pharmacyId, int branchId, String reason)?
      onSyncCompleted;

  /// خطافات اختبارية حصرية للتحقق الآلي من تحديث بيانات الصيدلية أونلاين/أوفلاين
  @visibleForTesting
  static Future<bool> Function()? testOnlineCheckOverride;

  @visibleForTesting
  static Future<http.Response> Function(
    Uri uri,
    Map<String, String> headers,
    String body,
  )? testProfileRpcOverride;

  /// تحديث بيانات الصيدلية (الاسم / رقم التواصل / العنوان) عبر الإنترنت فقط مع مزامنة ذرية مؤكدة في Supabase
  /// - يرفض التعديل كلياً في وضع الأوفلاين لمنع أي تعارض أو تلف في بيانات الصيدلية.
  /// - يُرسل التعديل أولاً إلى دالة Supabase الآمنة (pharmaos_update_pharmacy_profile) المحمية بـ x-license-key.
  /// - لا يحفظ محلياً (SettingsRepository و TenantConfig) إلا بعد تأكيد السحابة (HTTP 200/204).
  /// - يحافظ بالكامل على pharmacyId و licenseKey و branchId و deviceId و isActivated دون أي مساس.
  static Future<PharmacyProfileUpdateResult> updatePharmacyProfileOnline({
    required String pharmacyName,
    String? pharmacyPhone,
    String? pharmacyAddress,
  }) async {
    final cleanName = pharmacyName.trim();
    if (cleanName.length < 2 || cleanName.length > 200) {
      return const PharmacyProfileUpdateResult(
        ok: false,
        message: 'يرجى إدخال اسم صيدلية صحيح (من حرفين إلى 200 حرف).',
      );
    }

    final cleanPhone = pharmacyPhone?.trim();
    final cleanAddress = pharmacyAddress?.trim();

    // 1. إلزام الاتصال الفعلي بالإنترنت — ممنوع تعديل البيانات السحابية أوفلاين
    final online = testOnlineCheckOverride != null
        ? await testOnlineCheckOverride!()
        : await ConnectivityMonitorService.checkOnlineNow();
    if (!online) {
      return const PharmacyProfileUpdateResult(
        ok: false,
        isOffline: true,
        message:
            'تعديل بيانات الصيدلية مرتبط مباشرة بقاعدة البيانات السحابية ويتطلب اتصالاً بالإنترنت — يرجى الاتصال بالإنترنت أولاً ثم إعادة المحاولة.',
      );
    }

    // 2. التحقق من وجود ترخيص نشط وسليم
    final tenant = await LicenseService.getTenantConfig();
    final pharmacyIntId = _resolveIntId(tenant.pharmacyId, 0);
    if (!tenant.isActivated ||
        tenant.pausedByAdmin ||
        tenant.licenseKey.trim().isEmpty ||
        pharmacyIntId <= 0) {
      return const PharmacyProfileUpdateResult(
        ok: false,
        message:
            'لا يمكن تعديل بيانات الصيدلية لأن الترخيص غير مفعّل أو موقوف حالياً.',
      );
    }

    // 3. إرسال التعديل المؤمّن إلى دالة Supabase RPC المحمية بـ x-license-key
    final supabaseUrl = await getSupabaseUrl();
    final apiKey = await getSupabaseAnonKey();
    final uri = Uri.parse(
      '$supabaseUrl/rest/v1/rpc/pharmaos_update_pharmacy_profile',
    );
    final headers = {
      ..._getHeaders(apiKey, licenseKey: tenant.licenseKey),
      'Prefer': 'return=representation',
    };
    final payload = <String, dynamic>{
      'p_name': cleanName,
      if (cleanPhone != null) 'p_phone': cleanPhone,
      if (cleanAddress != null) 'p_address': cleanAddress,
    };
    final encodedBody = jsonEncode(payload);

    http.Response res;
    try {
      if (testProfileRpcOverride != null) {
        res = await testProfileRpcOverride!(uri, headers, encodedBody);
      } else {
        res = await http
            .post(uri, headers: headers, body: encodedBody)
            .timeout(const Duration(seconds: 12));
      }
    } catch (e) {
      return PharmacyProfileUpdateResult(
        ok: false,
        isOffline: true,
        message:
            'تعذر الوصول إلى قاعدة البيانات السحابية لتأكيد التعديل (تحقق من اتصال الإنترنت) — لم يتم تعديل البيانات محلياً لمنع التعارض.',
      );
    }

    // 4. معالجة رد السحابة بصرامة (لا حفظ محلي قبل التأكيد!)
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final bodyLower = res.body.toLowerCase();
      if (res.statusCode == 404 || bodyLower.contains('pgrst202')) {
        return const PharmacyProfileUpdateResult(
          ok: false,
          needsSqlMigration: true,
          message:
              'دالة تحديث بيانات الصيدلية الآمنة (pharmaos_update_pharmacy_profile) غير مفعّلة بعد في Supabase — يرجى تنفيذ ملف الترقية SQL أولاً ثم إعادة المحاولة.',
        );
      }
      if (res.statusCode == 401 ||
          res.statusCode == 403 ||
          bodyLower.contains('42501') ||
          bodyLower.contains('unauthorized')) {
        return const PharmacyProfileUpdateResult(
          ok: false,
          message:
              'رفضت قاعدة البيانات السحابية التعديل: تأكد من أن ترخيص الصيدلية نشط ومصرح له.',
        );
      }
      return PharmacyProfileUpdateResult(
        ok: false,
        message:
            'فشل حفظ التعديل في سوبا بيس (HTTP ${res.statusCode}) — لم يتم تعديل البيانات محلياً لمنع أي خلل أو تعارض.',
      );
    }

    // 5. استخلاص القيم المؤكدة من رد Supabase ثم الحفظ المحلي المتزامن
    String confirmedName = cleanName;
    String? confirmedPhone = cleanPhone;
    try {
      if (res.body.trim().isNotEmpty) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map) {
          final n = decoded['name']?.toString().trim();
          if (n != null && n.isNotEmpty) confirmedName = n;
          if (decoded.containsKey('phone') && decoded['phone'] != null) {
            confirmedPhone = decoded['phone'].toString().trim();
          }
        }
      }
    } catch (_) {}

    // حفظ الاسم الجديد في خزنة الترخيص مع الحفاظ التام على بقية الحقول الحساسة
    final updatedTenant = tenant.copyWith(pharmacyName: confirmedName);
    await LicenseService.saveTenantConfig(updatedTenant);

    // حفظ الاسم ورقم التواصل في قاعدة الإعدادات المحلية
    if (sl.isRegistered<SettingsRepository>()) {
      final repo = sl<SettingsRepository>();
      final currentSettings = await repo.load();
      await repo.save(
        currentSettings.copyWith(
          pharmacyName: confirmedName,
          pharmacyPhone: confirmedPhone ?? currentSettings.pharmacyPhone,
        ),
      );
    }

    AppRefreshBus.notify('pharmacy_profile_updated');
    if (testProfileRpcOverride == null) {
      scheduleSync(reason: 'pharmacy_profile_updated');
    }

    return PharmacyProfileUpdateResult(
      ok: true,
      updatedName: confirmedName,
      updatedPhone: confirmedPhone,
      message: 'تم تعديل ومزامنة بيانات الصيدلية في سوبا بيس والنظام بنجاح ✓',
    );
  }

  bool get isSyncing => _isSyncing;

  static const String defaultSupabaseUrl = SupabaseConfig.url;
  static const String defaultSupabaseAnonKey = SupabaseConfig.anonKey;

  static const String _prefCloudSyncEnabled = 'cloud_sync_enabled_v1';
  static const String _prefCustomSupabaseUrl = 'custom_supabase_url_v1';
  static const String _prefCustomSupabaseKey = 'custom_supabase_key_v1';
  static const String _prefLastSyncTime = 'cloud_sync_last_time_v1';
  static const String _prefPendingDirty = 'cloud_sync_pending_dirty_v1';

  /// تهيئة المزامنة الحية لسطح المكتب بنمط غير حظري (Non-blocking Resilient Pattern)
  void initDesktopLiveSync() {
    _startPeriodicBackgroundSync();
    syncPendingInvoices();
  }

  /// تشغيل مؤقت دوري هادئ (كل 60 ثانية) لتفريغ العمليات المعلقة فقط بدون استنزاف المعالج أو الرام على الأجهزة القديمة
  static void _startPeriodicBackgroundSync() {
    _periodicTimer?.cancel();
    _periodicTimer = Timer.periodic(const Duration(seconds: 60), (_) async {
      if (_isSyncing) return;
      final dirty = await _hasPendingDirty();
      final last = await getLastSyncTime();
      final stale = last == null || DateTime.now().difference(last).inMinutes >= 5;
      if (dirty || stale) {
        unawaited(triggerFullSync());
      }
    });
  }

  /// جدولة مزامنة تلقائية غير معيقة بعد أي عملية (بيع، شراء، مرتجع، مصروف، وصفة، وردية، مخزون)
  static void scheduleSync({
    String reason = 'data_change',
    Duration delay = const Duration(milliseconds: 400),
  }) {
    AppRefreshBus.notify(reason);
    if (!sl.isRegistered<AppDatabase>()) return;
    unawaited(_markPendingDirty(true));
    _debounceTimer?.cancel();
    _debounceTimer = Timer(delay, () {
      if (!sl.isRegistered<AppDatabase>()) return;
      if (_isSyncing) {
        _syncRequestedWhileBusy = true;
        return;
      }
      unawaited(triggerFullSync(reason: reason));
    });
  }

  static Future<void> _markPendingDirty(bool dirty) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefPendingDirty, dirty);
    } catch (_) {}
  }

  static Future<bool> _hasPendingDirty() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_prefPendingDirty) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// مزامنة الفواتير المعلقة بدون تعليق الواجهة
  Future<void> syncPendingInvoices() async {
    if (_isSyncing) return;
    try {
      await triggerFullSync();
    } catch (e) {
      debugPrint('Non-blocking pending sync note: $e');
    }
  }

  /// المزامنة السحابية مفعّلة إجبارياً ودائماً ولا يمكن إيقافها من قِبل المستخدم لحماية البيانات وتطبيق المدير
  static Future<bool> isCloudSyncEnabled() async {
    return true;
  }

  static Future<void> setCloudSyncEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefCloudSyncEnabled, true);
  }

  static Future<String> getSupabaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefCustomSupabaseUrl);
    if (saved != null && saved.trim().startsWith('http')) return saved.trim();
    return defaultSupabaseUrl;
  }

  static Future<String> getSupabaseAnonKey() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefCustomSupabaseKey);
    if (saved != null && saved.trim().length > 20) {
      return saved.trim();
    }
    return defaultSupabaseAnonKey;
  }

  static Future<void> setCustomSupabaseConfig(String url, String anonKey) async {
    final prefs = await SharedPreferences.getInstance();
    final cleanUrl = url.trim().endsWith('/')
        ? url.trim().substring(0, url.trim().length - 1)
        : url.trim();
    if (cleanUrl.startsWith('http')) {
      await prefs.setString(_prefCustomSupabaseUrl, cleanUrl);
    }
    if (anonKey.trim().length > 20) {
      await prefs.setString(_prefCustomSupabaseKey, anonKey.trim());
    }
  }

  static Future<({bool ok, String message, bool isDnsError})> testCloudConnection() async {
    final url = await getSupabaseUrl();
    final key = await getSupabaseAnonKey();
    final tenant = await LicenseService.getTenantConfig();
    try {
      final res = await http
          .get(
            Uri.parse('$url/rest/v1/pharmacies?select=id&limit=1'),
            headers: _getHeaders(key, licenseKey: tenant.licenseKey),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return (
          ok: true,
          message: 'متصل بسيرفر Supabase بنجاح',
          isDnsError: false,
        );
      }
      return (
        ok: false,
        message: 'رد السيرفر بحالة HTTP ${res.statusCode}',
        isDnsError: false,
      );
    } catch (e) {
      final err = e.toString();
      final dns = err.contains('Failed host lookup') ||
          err.contains('No such host') ||
          err.contains('errno = 7') ||
          err.contains('errno = 11001');
      return (
        ok: false,
        message: dns
            ? 'تعذر الوصول لعنوان السيرفر (مشروع Supabase متوقف/Paused أو الرابط تغير)'
            : 'تعذر الاتصال بالسيرفر: $err',
        isDnsError: dns,
      );
    }
  }

  static Future<DateTime?> getLastSyncTime() async {
    final prefs = await SharedPreferences.getInstance();
    final str = prefs.getString(_prefLastSyncTime);
    if (str != null) return DateTime.tryParse(str);
    return null;
  }

  static int _resolveIntId(String? val, int fallback) {
    if (val != null) {
      final parsed = int.tryParse(val.trim());
      if (parsed != null && parsed > 0) return parsed;
    }
    return fallback;
  }

  static Map<String, String> _getHeaders(String apiKey, {String? licenseKey}) {
    final key = apiKey.trim().isNotEmpty ? apiKey.trim() : SupabaseConfig.anonKey;
    return {
      'apikey': key,
      'Authorization': 'Bearer $key',
      if (licenseKey != null && licenseKey.trim().isNotEmpty)
        'x-license-key': licenseKey.trim(),
      'Content-Type': 'application/json',
      'Prefer': 'return=minimal',
    };
  }

  static Future<http.Response?> _safePost(
    String url,
    Map<String, String> headers,
    Object body, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    try {
      return await http
          .post(Uri.parse(url), headers: headers, body: jsonEncode(body))
          .timeout(timeout);
    } catch (e) {
      debugPrint('[CloudSync] POST $url exception: $e');
      return null;
    }
  }

  static Future<http.Response?> _safeDelete(
    String url,
    Map<String, String> headers, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    try {
      return await http
          .delete(Uri.parse(url), headers: headers)
          .timeout(timeout);
    } catch (e) {
      debugPrint('[CloudSync] DELETE $url exception: $e');
      return null;
    }
  }

  /// تشغيل المزامنة السحابية الشاملة لبيانات الصيدلية مع التوافق التام للنت الضعيف
  static Future<CloudSyncResult> triggerFullSync({String reason = 'full'}) async {
    final isEnabled = await isCloudSyncEnabled();
    if (!isEnabled) {
      return const CloudSyncResult(
          isSuccess: true, message: 'المزامنة السحابية معطلة في الإعدادات');
    }

    if (_isSyncing) {
      _syncRequestedWhileBusy = true;
      return const CloudSyncResult(
          isSuccess: true, message: 'مزامنة جارية بالفعل في الخلفية');
    }
    _isSyncing = true;

    try {
      _startPeriodicBackgroundSync();
      var tenantConfig = await LicenseService.getTenantConfig();
      if (!tenantConfig.isActivated || tenantConfig.licenseKey.trim().isEmpty) {
        return const CloudSyncResult(isSuccess: true, message: 'بانتظار تفعيل النظام');
      }
      final supabaseUrl = await getSupabaseUrl();
      final apiKey = await getSupabaseAnonKey();
      final headers = _getHeaders(apiKey, licenseKey: tenantConfig.licenseKey);

      final db = sl<AppDatabase>();
      int syncedSalesCount = 0;
      int syncedMedsCount = 0;
      int syncedClosingsCount = 0;

      // 1. التحقق السحابي الصارم (قراءة فقط — ممنوع نهائياً إنشاء أو تعديل جدول pharmacies من تطبيق العميل!)
      final cloudValid = await LicenseService.verifyLicenseCloudNow(
        timeout: const Duration(seconds: 8),
        notifyOnFailure: true,
      );
      if (!cloudValid) {
        return CloudSyncResult(
          isSuccess: false,
          message: LicenseService.lockReasonNotifier.value ??
              'ترخيص هذه الصيدلية موقوف أو ملغي من لوحة التحكم.',
        );
      }

      // إعادة تحميل بيانات الصيدلية الموثقة بعد التحقق السحابي
      tenantConfig = await LicenseService.getTenantConfig();
      if (!tenantConfig.isActivated || tenantConfig.pausedByAdmin) {
        return const CloudSyncResult(
          isSuccess: false,
          message: 'ترخيص هذه الصيدلية موقوف حالياً.',
        );
      }

      final pharmacyIntId = _resolveIntId(tenantConfig.pharmacyId, 0);
      final branchIntId = _resolveIntId(tenantConfig.branchId, 0);
      if (pharmacyIntId <= 0) {
        return const CloudSyncResult(
          isSuccess: false,
          message: 'معرّف الصيدلية غير موثق بعد — أعد التفعيل عند توفر الإنترنت.',
        );
      }

      // مزامنة بيانات الصيدلية الرسمية والأجهزة المرتبطة بها
      await DeviceBranchManagerService.syncTopologyToCloud(
        supabaseUrl: supabaseUrl,
        apiKey: apiKey,
        pharmacyIntId: pharmacyIntId,
        branchIntId: branchIntId,
        pharmacyName: tenantConfig.pharmacyName,
        branchName: tenantConfig.branchName,
        licenseType: tenantConfig.licenseType,
        currentDeviceId: tenantConfig.deviceId,
        licenseKey: tenantConfig.licenseKey,
      );

      // خرائط مرجعية سريعة
      final allCats = await db.select(db.categories).get();
      final catMap = {for (final c in allCats) c.id: c.nameAr ?? c.name};
      final allComps = await db.select(db.companies).get();
      final compMap = {for (final c in allComps) c.id: c.nameAr ?? c.name};
      final allSupps = await db.select(db.suppliers).get();
      final suppMap = {for (final s in allSupps) s.id: s.name};
      final allCusts = await db.select(db.customers).get();
      final custMap = {for (final c in allCusts) c.id: c.name};
      final allWorkers = await db.select(db.workers).get();
      final allUsers = await db.select(db.users).get();
      final userMap = {for (final u in allUsers) u.id: u.fullName};
      final allWallets = await db.select(db.wallets).get();
      final walletMap = {for (final w in allWallets) w.id: w.name};
      final allDoctors = await db.select(db.doctors).get();
      final docMap = {for (final d in allDoctors) d.id: d};

      // ============================================================
      // 2. مزامنة فواتير المبيعات الحقيقية فقط (cloud_sales + cloud_sale_items)
      // ============================================================
      final recentSales = await (db.select(db.sales)
            ..orderBy([(s) => drift.OrderingTerm.desc(s.createdAt)])
            ..limit(150))
          .get();

      if (recentSales.isNotEmpty) {
        final fullSalesPayload = recentSales.map((s) {
          final net = s.totalAmount;
          final gross = s.subTotal > 0 ? s.subTotal : (s.totalAmount + s.discount);
          return {
            'pharmacy_id': pharmacyIntId,
            'branch_id': branchIntId,
            'local_sale_id': s.id,
            'invoice_number': s.invoiceNumber,
            'total_amount': gross,
            'discount_amount': s.discount,
            'tax_amount': s.taxAmount,
            'net_amount': net,
            'paid_amount': s.paymentMethod == 'آجل' ? 0.0 : net,
            'payment_method': s.paymentMethod,
            'wallet_name': s.walletId != null ? walletMap[s.walletId] : null,
            'status': s.status,
            'cashier_name': userMap[s.cashierId] ?? 'كاشير #${s.cashierId ?? 1}',
            'customer_name': s.customerId != null ? custMap[s.customerId] : null,
            'created_at': s.createdAt.toIso8601String(),
          };
        }).toList();

        var res = await _safePost(
          '$supabaseUrl/rest/v1/cloud_sales',
          {
            ...headers,
            'Prefer': 'resolution=merge-duplicates,return=representation',
          },
          fullSalesPayload,
        );

        // التراجع التلقائي للأعمدة الأساسية إذا لم تُنفّذ ترقية SQL بعد
        if (res != null && res.statusCode >= 400) {
          final basicSalesPayload = recentSales.map((s) {
            final gross = s.subTotal > 0 ? s.subTotal : (s.totalAmount + s.discount);
            return {
              'pharmacy_id': pharmacyIntId,
              'branch_id': branchIntId,
              'local_sale_id': s.id,
              'invoice_number': s.invoiceNumber,
              'total_amount': gross,
              'discount_amount': s.discount,
              'net_amount': s.totalAmount,
              'paid_amount': s.paymentMethod == 'آجل' ? 0.0 : s.totalAmount,
              'payment_method': s.paymentMethod,
              'cashier_name': userMap[s.cashierId] ?? 'كاشير #${s.cashierId ?? 1}',
              'customer_name': s.customerId != null ? custMap[s.customerId] : null,
              'created_at': s.createdAt.toIso8601String(),
            };
          }).toList();
          res = await _safePost(
            '$supabaseUrl/rest/v1/cloud_sales',
            {
              ...headers,
              'Prefer': 'resolution=merge-duplicates,return=representation',
            },
            basicSalesPayload,
          );
        }

        if (res != null && res.statusCode >= 200 && res.statusCode < 300) {
          syncedSalesCount = recentSales.length;
          // حذف أي فواتير قديمة أو وهمية من السحابة لم تعد موجودة في قاعدة النظام المحلية
          final realLocalIdsCsv = recentSales.map((s) => s.id).join(',');
          await _safeDelete(
            '$supabaseUrl/rest/v1/cloud_sales?pharmacy_id=eq.$pharmacyIntId&branch_id=eq.$branchIntId&local_sale_id=not.in.($realLocalIdsCsv)',
            headers,
          );
          try {
            final salesList = jsonDecode(res.body);
            if (salesList is List && salesList.isNotEmpty) {
              final cloudIds = <int>[];
              final List<Map<String, dynamic>> allSaleItems = [];
              final neededMedIds = <int>{};

              for (final sRow in salesList) {
                final cloudSaleId = sRow['id'];
                final localSaleId = sRow['local_sale_id'];
                if (cloudSaleId is int && localSaleId is int) {
                  cloudIds.add(cloudSaleId);
                  final items = await (db.select(db.saleItems)
                        ..where((i) => i.saleId.equals(localSaleId)))
                      .get();
                  for (final i in items) {
                    neededMedIds.add(i.medicineId);
                  }
                }
              }

              final medsLookup = neededMedIds.isEmpty
                  ? <int, MedicineRow>{}
                  : {
                      for (final m in await (db.select(db.medicines)
                            ..where((m) => m.id.isIn(neededMedIds.toList())))
                          .get())
                        m.id: m
                    };

              for (final sRow in salesList) {
                final cloudSaleId = sRow['id'];
                final localSaleId = sRow['local_sale_id'];
                if (cloudSaleId is int && localSaleId is int) {
                  final items = await (db.select(db.saleItems)
                        ..where((i) => i.saleId.equals(localSaleId)))
                      .get();
                  for (final item in items) {
                    final med = medsLookup[item.medicineId];
                    final lineQty = item.selectedQuantity ?? item.quantity;
                    final lineTotal = item.total > 0
                        ? item.total
                        : (lineQty * item.unitPrice);
                    allSaleItems.add({
                      'pharmacy_id': pharmacyIntId,
                      'sale_id': cloudSaleId,
                      'medicine_name': med?.nameAr ?? 'دواء #${item.medicineId}',
                      'quantity': lineQty,
                      'unit_price': item.unitPrice,
                      'total_price': lineTotal,
                      'unit_name': item.unitName ?? 'حبة',
                    });
                  }
                }
              }

              // حذف البنود القديمة للفواتير المزامنة قبل إدراجها لمنع التكرار تماماً
              if (cloudIds.isNotEmpty) {
                final idsCsv = cloudIds.join(',');
                await _safeDelete(
                  '$supabaseUrl/rest/v1/cloud_sale_items?pharmacy_id=eq.$pharmacyIntId&sale_id=in.($idsCsv)',
                  headers,
                );
              }
              if (allSaleItems.isNotEmpty) {
                await _safePost(
                  '$supabaseUrl/rest/v1/cloud_sale_items',
                  headers,
                  allSaleItems,
                );
              }
            }
          } catch (e) {
            debugPrint('[CloudSync] sale items sync note: $e');
          }
        }
      }

      // ============================================================
      // 3. مزامنة فواتير المشتريات وبنودها بدقة (cloud_purchases + cloud_purchase_items)
      // ============================================================
      try {
        final recentPurchases = await (db.select(db.purchases)
              ..orderBy([(p) => drift.OrderingTerm.desc(p.createdAt)])
              ..limit(150))
            .get();

        // تنظيف فواتير المشتريات وبنودها لهذا الفرع لمنع أي بيانات قديمة أو وهمية
        await _safeDelete(
          '$supabaseUrl/rest/v1/cloud_purchases?pharmacy_id=eq.$pharmacyIntId&branch_id=eq.$branchIntId',
          headers,
        );

        if (recentPurchases.isNotEmpty) {
          final purIds = recentPurchases.map((p) => p.id).toList();
          final allLocalPurItems = await (db.select(db.purchaseItems)
                ..where((i) => i.purchaseId.isIn(purIds)))
              .get();

          final itemsByPurId = <int, List<PurchaseItemRow>>{};
          final purMedIds = <int>{};
          for (final pi in allLocalPurItems) {
            itemsByPurId.putIfAbsent(pi.purchaseId, () => []).add(pi);
            purMedIds.add(pi.medicineId);
          }

          final purMedsLookup = purMedIds.isEmpty
              ? <int, MedicineRow>{}
              : {
                  for (final m in await (db.select(db.medicines)
                        ..where((m) => m.id.isIn(purMedIds.toList())))
                      .get())
                    m.id: m
                };

          final purPayload = recentPurchases.map((p) {
            final rem = (p.totalAmount - p.paidAmount) < 0
                ? 0.0
                : (p.totalAmount - p.paidAmount);
            return {
              'pharmacy_id': pharmacyIntId,
              'branch_id': branchIntId,
              'purchase_number': p.purchaseNumber,
              'supplier_id': p.supplierId,
              'supplier_name': suppMap[p.supplierId] ?? 'مورد #${p.supplierId}',
              'supplier_invoice_ref': p.supplierInvoiceRef ?? '-',
              'total_amount': p.totalAmount,
              'paid_amount': p.paidAmount,
              'remaining_amount': rem,
              'items_count': (itemsByPurId[p.id] ?? const []).length,
              'status': rem <= 0.01 ? 'paid' : 'partial',
              'notes': p.paymentMethod,
              'created_at': p.createdAt.toIso8601String(),
            };
          }).toList();

          final purRes = await _safePost(
            '$supabaseUrl/rest/v1/cloud_purchases',
            headers,
            purPayload,
          );

          if (purRes != null && purRes.statusCode >= 200 && purRes.statusCode < 300) {
            final purNumById = {for (final p in recentPurchases) p.id: p.purchaseNumber};
            final allPurItems = <Map<String, dynamic>>[];

            for (final pi in allLocalPurItems) {
              final med = purMedsLookup[pi.medicineId];
              final purNum = purNumById[pi.purchaseId] ?? 'PUR-${pi.purchaseId}';
              allPurItems.add({
                'pharmacy_id': pharmacyIntId,
                'purchase_number': purNum,
                'medicine_id': pi.medicineId,
                'medicine_name': med?.nameAr ?? 'صنف #${pi.medicineId}',
                'batch_number': 'B-${pi.batchId}',
                'expiry_date': '-',
                'quantity': pi.selectedQuantity ?? pi.quantity,
                'unit_cost': pi.unitCost,
                'selling_price': med?.sellingPrice ?? 0.0,
                'total_cost': pi.total > 0 ? pi.total : pi.subtotal,
              });
            }

            await _safeDelete(
              '$supabaseUrl/rest/v1/cloud_purchase_items?pharmacy_id=eq.$pharmacyIntId',
              headers,
            );
            if (allPurItems.isNotEmpty) {
              await _safePost(
                '$supabaseUrl/rest/v1/cloud_purchase_items',
                headers,
                allPurItems,
              );
            }
          }
        }
      } catch (e) {
        debugPrint('[CloudSync] cloud_purchases note: $e');
      }

      // ============================================================
      // 4. مزامنة المرتجعات الحقيقية بدقة (cloud_returns)
      // ============================================================
      try {
        final recentReturns = await (db.select(db.returns)
              ..orderBy([(r) => drift.OrderingTerm.desc(r.createdAt)])
              ..limit(150))
            .get();

        await _safeDelete(
          '$supabaseUrl/rest/v1/cloud_returns?pharmacy_id=eq.$pharmacyIntId&branch_id=eq.$branchIntId',
          headers,
        );

        if (recentReturns.isNotEmpty) {
          final retIds = recentReturns.map((r) => r.id).toList();
          final allRetItems = await (db.select(db.returnItems)
                ..where((i) => i.returnId.isIn(retIds)))
              .get();
          final retItemsByRetId = <int, List<ReturnItemRow>>{};
          final retMedIds = <int>{};
          for (final ri in allRetItems) {
            retItemsByRetId.putIfAbsent(ri.returnId, () => []).add(ri);
            retMedIds.add(ri.medicineId);
          }

          final retMedsLookup = retMedIds.isEmpty
              ? <int, MedicineRow>{}
              : {
                  for (final m in await (db.select(db.medicines)
                        ..where((m) => m.id.isIn(retMedIds.toList())))
                      .get())
                    m.id: m
                };

          final retPayload = recentReturns.map((r) {
            final items = retItemsByRetId[r.id] ?? const [];
            final firstMedName = items.isNotEmpty
                ? (retMedsLookup[items.first.medicineId]?.nameAr ?? 'صنف #${items.first.medicineId}')
                : 'مرتجع';
            final medSummary = items.length > 1
                ? '$firstMedName (+${items.length - 1})'
                : firstMedName;
            final totalQty = items.fold<int>(0, (s, x) => s + x.quantity);
            return {
              'pharmacy_id': pharmacyIntId,
              'branch_id': branchIntId,
              'local_id': r.id,
              'reference_number': 'RET-${r.id.toString().padLeft(4, '0')}',
              'return_type': r.saleId != null ? 'مرتجع عميل' : 'مرتجع مورد',
              'customer_or_supplier': r.saleId != null ? 'عميل' : 'مورد',
              'medicine_name': medSummary,
              'quantity': totalQty > 0 ? totalQty : 1,
              'total_amount': r.totalAmount,
              'settlement_method': r.settlementMethod,
              'payment_method': r.paymentMethod,
              'reason': r.reason ?? '',
              'created_at': r.createdAt.toIso8601String(),
            };
          }).toList();

          await _safePost(
            '$supabaseUrl/rest/v1/cloud_returns',
            headers,
            retPayload,
          );
        }
      } catch (e) {
        debugPrint('[CloudSync] cloud_returns note: $e');
      }

      // ============================================================
      // 5. مزامنة المخزون والأدوية النشطة والدفعات (cloud_medicines & cloud_batches)
      // ============================================================
      final allBatches = await db.select(db.batches).get();
      final qtyByMed = <int, int>{};
      final stockedMedIds = <int>{};
      for (final b in allBatches) {
        qtyByMed[b.medicineId] = (qtyByMed[b.medicineId] ?? 0) + b.quantity;
        if (b.quantity > 0) stockedMedIds.add(b.medicineId);
      }

      final activeStockMeds = stockedMedIds.isEmpty
          ? <MedicineRow>[]
          : await (db.select(db.medicines)
                ..where((m) => m.id.isIn(stockedMedIds.toList())))
              .get();

      final medsToSync = activeStockMeds;

      if (medsToSync.isNotEmpty) {
        // حذف الأصناف القديمة غير المتوفرة في المخزون من cloud_medicines لضمان عرض المخزون الحقيقي فقط
        final activeIdsCsv = medsToSync.map((m) => m.id).join(',');
        await _safeDelete(
          '$supabaseUrl/rest/v1/cloud_medicines?pharmacy_id=eq.$pharmacyIntId&local_id=not.in.($activeIdsCsv)',
          headers,
        );

        const chunkSize = 150;
        for (var i = 0; i < medsToSync.length; i += chunkSize) {
          final chunk = medsToSync.sublist(
            i,
            i + chunkSize > medsToSync.length ? medsToSync.length : i + chunkSize,
          );
          final richPayload = chunk.map((m) {
            return {
              'pharmacy_id': pharmacyIntId,
              'local_id': m.id,
              'name_ar': m.nameAr,
              'name_en': m.nameEn,
              'name_scientific': m.nameScientific,
              'barcode': m.barcode,
              'sku': m.sku,
              'unit': m.unit,
              'medicine_type': m.medicineType,
              'purchase_price': m.purchasePrice,
              'selling_price': m.sellingPrice,
              'qty_per_strip': m.qtyPerStrip,
              'strip_purchase_price': m.stripPurchasePrice,
              'strip_selling_price': m.stripSellingPrice,
              'qty_per_pack': m.qtyPerPack,
              'pack_purchase_price': m.packPurchasePrice,
              'pack_selling_price': m.packSellingPrice,
              'qty_per_carton': m.qtyPerCarton,
              'carton_purchase_price': m.cartonPurchasePrice,
              'carton_selling_price': m.cartonSellingPrice,
              'company_name': m.companyId != null ? compMap[m.companyId] : null,
              'supplier_name': m.supplierId != null ? suppMap[m.supplierId] : null,
              'category_name': m.categoryId != null ? catMap[m.categoryId] : null,
              'reorder_level': m.reorderLevel,
              'updated_at': m.updatedAt.toIso8601String(),
            };
          }).toList();

          var mRes = await _safePost(
            '$supabaseUrl/rest/v1/cloud_medicines',
            {
              ...headers,
              'Prefer': 'resolution=merge-duplicates',
            },
            richPayload,
          );

          if (mRes != null && mRes.statusCode >= 400) {
            final basicPayload = chunk.map((m) {
              return {
                'pharmacy_id': pharmacyIntId,
                'local_id': m.id,
                'name_ar': m.nameAr,
                'name_en': m.nameEn,
                'name_scientific': m.nameScientific,
                'barcode': m.barcode,
                'sku': m.sku,
                'unit': m.unit,
                'selling_price': m.sellingPrice,
                'purchase_price': m.purchasePrice,
                'reorder_level': m.reorderLevel,
                'updated_at': m.updatedAt.toIso8601String(),
              };
            }).toList();
            mRes = await _safePost(
              '$supabaseUrl/rest/v1/cloud_medicines',
              {
                ...headers,
                'Prefer': 'resolution=merge-duplicates',
              },
              basicPayload,
            );
          }

          if (mRes != null && mRes.statusCode >= 200 && mRes.statusCode < 300) {
            syncedMedsCount += chunk.length;
          }
        }
      }

      // مزامنة الدفعات وتواريخ الصلاحية (cloud_batches)
      if (allBatches.isNotEmpty) {
        final batchMedIds = allBatches.map((b) => b.medicineId).toSet().toList();
        final batchMeds = batchMedIds.isEmpty
            ? <int, MedicineRow>{}
            : {
                for (final m in await (db.select(db.medicines)
                      ..where((m) => m.id.isIn(batchMedIds)))
                    .get())
                  m.id: m
              };

        // تنظيف دفعات الفرع وإعادة إدراجها لضمان عدم بقاء كميات منتهية أو مكررة
        await _safeDelete(
          '$supabaseUrl/rest/v1/cloud_batches?pharmacy_id=eq.$pharmacyIntId&branch_id=eq.$branchIntId',
          headers,
        );

        final batchesPayload = allBatches
            .where((b) => b.quantity > 0)
            .map((b) => {
                  'pharmacy_id': pharmacyIntId,
                  'branch_id': branchIntId,
                  'medicine_id': b.medicineId,
                  'batch_number': (b.batchNumber ?? '').isNotEmpty
                      ? b.batchNumber!
                      : 'B-${b.id}',
                  'expiry_date':
                      (b.expiryDate ?? DateTime.now().add(const Duration(days: 365)))
                          .toIso8601String()
                          .substring(0, 10),
                  'quantity': b.quantity,
                  'purchase_price': b.purchasePrice,
                  'selling_price': batchMeds[b.medicineId]?.sellingPrice ?? 0.0,
                })
            .toList();

        if (batchesPayload.isNotEmpty) {
          await _safePost(
            '$supabaseUrl/rest/v1/cloud_batches',
            headers,
            batchesPayload,
          );
        }
      }

      // ============================================================
      // 6. مزامنة المصاريف والعملاء والموردين والديون
      // ============================================================
      final recentExpenses = await (db.select(db.expenses)
            ..orderBy([(e) => drift.OrderingTerm.desc(e.createdAt)])
            ..limit(100))
          .get();
      if (recentExpenses.isNotEmpty) {
        final expPayload = recentExpenses.map((e) {
          return {
            'pharmacy_id': pharmacyIntId,
            'branch_id': branchIntId,
            'local_id': e.id,
            'title': e.notes?.isNotEmpty == true ? e.notes! : e.category,
            'amount': e.amount,
            'category': e.category,
            'payment_method': e.paymentMethod,
            'notes': e.customWorkerName ?? e.notes,
            'created_at': e.createdAt.toIso8601String(),
          };
        }).toList();
        await _safePost(
          '$supabaseUrl/rest/v1/cloud_expenses',
          {...headers, 'Prefer': 'resolution=merge-duplicates'},
          expPayload,
        );
      }

      // العملاء مع صافي الدين الفعلي
      if (allCusts.isNotEmpty) {
        final creditRows = await db.customSelect(
          "SELECT s.customer_id AS cid, SUM(s.total_amount) AS gross FROM sales s WHERE s.payment_method = 'آجل' AND s.status NOT IN ('cancelled','void') AND s.customer_id IS NOT NULL GROUP BY s.customer_id",
        ).get();
        final retCreditRows = await db.customSelect(
          "SELECT rs.customer_id AS cid, SUM(r.total_amount) AS ret FROM returns r JOIN sales rs ON rs.id = r.sale_id WHERE rs.payment_method = 'آجل' AND rs.customer_id IS NOT NULL GROUP BY rs.customer_id",
        ).get();
        final payCustRows = await db.customSelect(
          'SELECT customer_id AS cid, SUM(amount) AS paid FROM customer_payments GROUP BY customer_id',
        ).get();

        final grossMap = {for (final r in creditRows) r.read<int>('cid'): r.read<double>('gross')};
        final retMap = {for (final r in retCreditRows) r.read<int>('cid'): r.read<double>('ret')};
        final paidMap = {for (final r in payCustRows) r.read<int>('cid'): r.read<double>('paid')};

        final custPayload = allCusts.map((c) {
          final bal = (grossMap[c.id] ?? 0.0) - (retMap[c.id] ?? 0.0) - (paidMap[c.id] ?? 0.0);
          return {
            'pharmacy_id': pharmacyIntId,
            'local_id': c.id,
            'name': c.name,
            'phone': c.phone,
            'current_balance': bal > 0 ? bal : 0.0,
            'notes': c.notes,
            'updated_at': DateTime.now().toIso8601String(),
          };
        }).toList();
        await _safePost(
          '$supabaseUrl/rest/v1/cloud_customers',
          {...headers, 'Prefer': 'resolution=merge-duplicates'},
          custPayload,
        );
      }

      // الموردون المتعامل معهم أو من لهم حركات شراء/رصيد
      final allPurchases = await db.select(db.purchases).get();
      final allVendorPays = await db.select(db.vendorPayments).get();
      final activeSupIds = <int>{
        for (final p in allPurchases) p.supplierId,
        for (final v in allVendorPays) v.supplierId,
      };
      final activeSuppliers = allSupps.where((s) => activeSupIds.contains(s.id)).toList();
      final supListToSync = activeSuppliers.isNotEmpty
          ? activeSuppliers
          : allSupps.take(40).toList();

      if (supListToSync.isNotEmpty) {
        final supPayload = supListToSync.map((s) {
          final supPurchases = allPurchases.where((p) => p.supplierId == s.id);
          final totalBilled = supPurchases.fold<double>(0.0, (sum, p) => sum + p.totalAmount);
          final paidInvoices = supPurchases.fold<double>(0.0, (sum, p) => sum + p.paidAmount);
          final paidLater = allVendorPays
              .where((v) => v.supplierId == s.id)
              .fold<double>(0.0, (sum, v) => sum + v.amount);
          final totalPaid = paidInvoices >= paidLater ? paidInvoices : paidLater;
          final balance = (totalBilled - totalPaid) > 0 ? (totalBilled - totalPaid) : 0.0;
          return {
            'pharmacy_id': pharmacyIntId,
            'local_id': s.id,
            'name': s.name,
            'phone': s.contactInfo,
            'company_name': s.representedCompanies ?? s.shortName,
            'balance': balance,
            'updated_at': DateTime.now().toIso8601String(),
          };
        }).toList();
        await _safePost(
          '$supabaseUrl/rest/v1/cloud_suppliers',
          {...headers, 'Prefer': 'resolution=merge-duplicates'},
          supPayload,
        );
      }

      // ============================================================
      // 7. مزامنة تقارير الإغلاقات اليومية بدون أي تكرار (cloud_day_closings)
      // ============================================================
      final closings = await (db.select(db.dayClosings)
            ..orderBy([(c) => drift.OrderingTerm.desc(c.createdAt)])
            ..limit(50))
          .get();

      await _safeDelete(
        '$supabaseUrl/rest/v1/cloud_day_closings?pharmacy_id=eq.$pharmacyIntId&branch_id=eq.$branchIntId',
        headers,
      );

      if (closings.isNotEmpty) {
        final closingsPayload = closings.map((c) {
          return {
            'pharmacy_id': pharmacyIntId,
            'branch_id': branchIntId,
            'date': c.date.toIso8601String().substring(0, 10),
            'period_start': c.periodStart.toIso8601String(),
            'total_sales': c.totalSales,
            'total_returns': c.totalReturns,
            'total_expenses': c.totalExpenses,
            'cost_of_goods_sold': c.costOfGoodsSold,
            'net_profit': c.netProfit,
            'cash_in_drawer': c.cashInDrawer,
          };
        }).toList();

        final cRes = await _safePost(
          '$supabaseUrl/rest/v1/cloud_day_closings',
          headers,
          closingsPayload,
        );
        if (cRes != null && cRes.statusCode >= 200 && cRes.statusCode < 300) {
          syncedClosingsCount = closings.length;
        }
      }

      // ============================================================
      // 8. مزامنة الوردية النشطة، الوصفات الطبية، الأطباء، المحافظ، والنواقص
      // ============================================================
      try {
        final activeShift = await ShiftManagerService.getActiveShift();
        final liveStats = await ShiftManagerService.getLiveStats();
        final drawerBal = liveStats.expectedCashInDrawer;

        await _safePost(
          '$supabaseUrl/rest/v1/cloud_shifts',
          {...headers, 'Prefer': 'resolution=merge-duplicates'},
          {
            'pharmacy_id': pharmacyIntId,
            'branch_id': branchIntId,
            'shift_id': activeShift?.id ?? 'drawer-live',
            'shift_number': activeShift?.shiftNumber ?? 0,
            'cashier_name': activeShift?.cashierName ?? 'الصندوق الرئيسي',
            'is_closed': activeShift == null || activeShift.isClosed,
            'opening_cash': activeShift?.countedOpeningCash ?? 0.0,
            'expected_cash_in_drawer': drawerBal,
            'total_sales': liveStats.totalSalesAmount,
            'cash_sales': liveStats.totalCashSales,
            'wallet_sales': liveStats.cardWalletSalesAmount,
            'credit_sales': liveStats.creditSalesAmount,
            'total_returns': liveStats.totalReturnsAmount,
            'total_expenses': liveStats.totalExpensesAmount,
            'started_at': (activeShift?.startTime ?? DateTime.now()).toIso8601String(),
            'updated_at': DateTime.now().toIso8601String(),
          },
        );
      } catch (e) {
        debugPrint('[CloudSync] cloud_shifts note: $e');
      }

      try {
        final prescriptions = await (db.select(db.prescriptions)
              ..orderBy([(p) => drift.OrderingTerm.desc(p.createdAt)])
              ..limit(100))
            .get();
        if (prescriptions.isNotEmpty) {
          final pPayload = prescriptions.map((pr) {
            final doc = pr.doctorId != null ? docMap[pr.doctorId] : null;
            return {
              'pharmacy_id': pharmacyIntId,
              'branch_id': branchIntId,
              'local_id': pr.id,
              'prescription_number': pr.prescriptionNumber ?? 'RX-${pr.id}',
              'customer_name': pr.customerId != null ? custMap[pr.customerId] : 'مريض',
              'doctor_name': doc?.name,
              'doctor_specialty': doc?.specialty,
              'diagnosis': pr.diagnosis,
              'notes': pr.notes,
              'issue_date': (pr.issueDate ?? pr.createdAt).toIso8601String(),
              'created_at': pr.createdAt.toIso8601String(),
            };
          }).toList();
          await _safePost(
            '$supabaseUrl/rest/v1/cloud_prescriptions',
            {...headers, 'Prefer': 'resolution=merge-duplicates'},
            pPayload,
          );
        }
      } catch (e) {
        debugPrint('[CloudSync] cloud_prescriptions note: $e');
      }

      try {
        if (allWallets.isNotEmpty) {
          final wPayload = allWallets
              .map((w) => {
                    'pharmacy_id': pharmacyIntId,
                    'branch_id': branchIntId,
                    'local_id': w.id,
                    'name': w.name,
                    'is_active': true,
                  })
              .toList();
          await _safePost(
            '$supabaseUrl/rest/v1/cloud_wallets',
            {...headers, 'Prefer': 'resolution=merge-duplicates'},
            wPayload,
          );
        }
      } catch (_) {}

      try {
        final wanted = await WantedMedicinesService.getWantedItems();
        if (wanted.isNotEmpty) {
          final wnPayload = wanted
              .map((w) => {
                    'pharmacy_id': pharmacyIntId,
                    'branch_id': branchIntId,
                    'local_id': int.tryParse(w.id) ?? w.id.hashCode.abs(),
                    'medicine_name': w.medicineName,
                    'scientific_name': w.companyName ?? '',
                    'requested_qty': w.demandCount,
                    'customer_name': w.requestingCustomerNames.join(', '),
                    'customer_phone': w.requestingCustomerPhones.join(', '),
                    'notes': w.notes,
                    'is_fulfilled': w.status == 'fulfilled',
                    'created_at': w.createdAt.toIso8601String(),
                  })
              .toList();
          await _safePost(
            '$supabaseUrl/rest/v1/cloud_wanted_items',
            {...headers, 'Prefer': 'resolution=merge-duplicates'},
            wnPayload,
          );
        }
      } catch (_) {}

      try {
        if (allWorkers.isNotEmpty) {
          final wkPayload = allWorkers
              .map((w) => {
                    'pharmacy_id': pharmacyIntId,
                    'branch_id': branchIntId,
                    'local_id': w.id,
                    'name': w.name,
                    'role': w.jobTitle ?? 'صيدلي',
                    'phone': w.phone,
                    'base_salary': w.salary,
                    'is_active': w.isActive,
                  })
              .toList();
          await _safePost(
            '$supabaseUrl/rest/v1/cloud_workers',
            {...headers, 'Prefer': 'resolution=merge-duplicates'},
            wkPayload,
          );
        }
      } catch (_) {}

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefLastSyncTime, DateTime.now().toIso8601String());
      await _markPendingDirty(false);

      // إشعار فوري لتطبيق المدير عبر قناة WebSocket
      onSyncCompleted?.call(pharmacyIntId, branchIntId, reason);

      return CloudSyncResult(
        isSuccess: true,
        syncedSales: syncedSalesCount,
        syncedMedicines: syncedMedsCount,
        syncedClosings: syncedClosingsCount,
        message: 'تمت المزامنة السحابية الشاملة بنجاح مع سيرفر Supabase',
      );
    } catch (e) {
      debugPrint('CloudSyncService error: $e');
      await _markPendingDirty(true);
      return CloudSyncResult(
        isSuccess: false,
        message: 'تعذر الاتصال بالسيرفر السحابي: $e',
      );
    } finally {
      _isSyncing = false;
      if (_syncRequestedWhileBusy) {
        _syncRequestedWhileBusy = false;
        Future.delayed(const Duration(milliseconds: 500), () {
          unawaited(triggerFullSync(reason: 'queued'));
        });
      }
    }
  }
}
