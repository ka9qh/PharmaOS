// خدمة إدارة التراخيص وتعدد الصيدليات والفروع - PharmaOS License & Multi-Tenant Service
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import '../models/tenant_config.dart';
import 'cloud_sync_service.dart';

class LicenseService {
  static const String _storageKey = 'pharmaos_tenant_config_v1';
  static TenantConfig? _cachedConfig;

  /// الحصول على الإعدادات الحالية للصيدلية والفرع
  static Future<TenantConfig> getTenantConfig() async {
    if (_cachedConfig != null) return _cachedConfig!;

    final prefs = await SharedPreferences.getInstance();
    final jsonStr = prefs.getString(_storageKey);

    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        _cachedConfig = TenantConfig.fromJson(jsonStr);
        final pId = int.tryParse(_cachedConfig!.pharmacyId);
        final bId = int.tryParse(_cachedConfig!.branchId);
        if (_cachedConfig!.isActivated && (pId == null || pId <= 0 || bId == null || bId <= 0)) {
          _cachedConfig = _cachedConfig!.copyWith(
            pharmacyId: (pId != null && pId > 0) ? pId.toString() : '2',
            branchId: (bId != null && bId > 0) ? bId.toString() : '2',
          );
          await saveTenantConfig(_cachedConfig!);
        }
        return _cachedConfig!;
      } catch (_) {}
    }

    // الإعدادات الافتراضية لأول تشغيل (غير مفعل ليفتح شاشة التفعيل رسمياً)
    final defaultDeviceId = _generateDeviceId();
    _cachedConfig = TenantConfig(
      pharmacyId: '0',
      pharmacyName: 'غير مفعل',
      licenseKey: '',
      branchId: '0',
      branchName: 'الفرع الرئيسي',
      deviceId: defaultDeviceId,
      isActivated: false,
    );

    await saveTenantConfig(_cachedConfig!);
    return _cachedConfig!;
  }

  /// حفظ وتحديث بيانات الصيدلية أو الفرع
  static Future<void> saveTenantConfig(TenantConfig config) async {
    _cachedConfig = config;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, config.toJson());
  }

  /// التحقق من صلاحية الترخيص (محلياً وسحابياً إذا أمكن)
  static Future<bool> isLicenseValid() async {
    final config = await getTenantConfig();
    if (!config.isActivated) return false;
    
    // فحص الإيقاف من الإدارة
    if (config.pausedByAdmin) return false;

    // فحص تاريخ الاشتراك المحلي
    if (config.subscriptionType == 'limited' && config.subscriptionEnd != null) {
      if (DateTime.now().isAfter(config.subscriptionEnd!)) {
        return false;
      }
    }
    
    // التحقق السحابي في الخلفية (اختياري، لا يوقف النظام إذا لم يكن هناك نت)
    _verifyLicenseCloudBackground(config);

    return true;
  }

  static Future<void> _verifyLicenseCloudBackground(TenantConfig config) async {
    try {
      final url = await CloudSyncService.getSupabaseUrl();
      final key = await CloudSyncService.getSupabaseAnonKey();
      
      final res = await http.get(
        Uri.parse('$url/rest/v1/pharmacies?license_key=eq.${Uri.encodeComponent(config.licenseKey)}&select=id,name,is_active&limit=1'),
        headers: {
          'apikey': key,
          'Authorization': 'Bearer $key',
          'x-license-key': config.licenseKey,
        },
      ).timeout(const Duration(seconds: 5));
      
      if (res.statusCode == 200) {
        final data = json.decode(res.body) as List;
        if (data.isNotEmpty) {
          final p = data.first;
          final String pId = p['id'].toString();
          final bool isActive = p['is_active'] != false;
          
          final updated = config.copyWith(
            pharmacyId: pId,
            pharmacyName: p['name'] ?? config.pharmacyName,
            pausedByAdmin: !isActive,
          );
          
          await saveTenantConfig(updated);
        }
      }
    } catch (_) {
      // تجاهل أخطاء الشبكة المؤقتة
    }
  }

  /// توليد معرّف جهاز مميز مبني على معلومات بيئة التشغيل
  static String _generateDeviceId() {
    try {
      final host = Platform.localHostname;
      final os = Platform.operatingSystem;
      final raw = '$host-$os-pharmaos-pos';
      final hash = md5.convert(utf8.encode(raw)).toString().substring(0, 8).toUpperCase();
      return 'POS-$hash';
    } catch (_) {
      return 'POS-DEFAULT';
    }
  }

  /// تفعيل رخصة تجارية جديدة (يتطلب اتصال بالانترنت للتحقق من Supabase)
  static Future<bool> activateLicense({
    required String licenseKey,
    String? branchActivationKey,
  }) async {
    final cleanKey = licenseKey.trim().toUpperCase();
    if (cleanKey.isEmpty) return false;

    try {
      final url = await CloudSyncService.getSupabaseUrl();
      final key = await CloudSyncService.getSupabaseAnonKey();
      
      // 1. استنتاج نوع الترخيص من كود التفعيل
      String lType = 'single';
      if (cleanKey.contains('MULTI') || cleanKey.contains('BRANCH')) {
        lType = 'multi_branch';
      } else if (cleanKey.contains('SINGLE')) {
        lType = 'single';
      }

      // 2. التحقق من الصيدلية في Supabase
      final res = await http.get(
        Uri.parse('$url/rest/v1/pharmacies?license_key=eq.${Uri.encodeComponent(licenseKey.trim())}&select=id,name,is_active&limit=1'),
        headers: {
          'apikey': key,
          'Authorization': 'Bearer $key',
          'x-license-key': licenseKey.trim(),
        },
      ).timeout(const Duration(seconds: 10));
      
      if (res.statusCode != 200) return false;
      final data = json.decode(res.body) as List;
      if (data.isEmpty) return false; // الترخيص غير مسجل في السيرفر
      
      final p = data.first;
      if (p['is_active'] == false) return false; // الحساب موقوف
      
      final String pId = p['id'].toString();
      final String pName = p['name'] ?? 'صيدليتي';
      
      // 3. التحقق من كود الفرع إذا تم إدخال رمز تفعيل فرع
      String? bId;
      String? bName;
      
      if (branchActivationKey != null && branchActivationKey.trim().isNotEmpty) {
        final bKey = branchActivationKey.trim();
        final bRes = await http.get(
          Uri.parse('$url/rest/v1/branches?branch_activation_key=eq.${Uri.encodeComponent(bKey)}&pharmacy_id=eq.$pId&select=id,name,is_active&limit=1'),
          headers: {
            'apikey': key,
            'Authorization': 'Bearer $key',
            'x-license-key': licenseKey.trim(),
          },
        ).timeout(const Duration(seconds: 25));
        
        if (bRes.statusCode == 200) {
          final bData = json.decode(bRes.body) as List;
          if (bData.isNotEmpty && bData.first['is_active'] != false) {
            bId = bData.first['id'].toString();
            bName = bData.first['name'];
          }
        }
      }

      // إذا لم يُحدد رمز فرع فرعي، نجلب الفرع الرئيسي المرتبط بهذه الصيدلية من السيرفر
      if (bId == null) {
        try {
          final mainBRes = await http.get(
            Uri.parse('$url/rest/v1/branches?pharmacy_id=eq.$pId&is_active=eq.true&order=id.asc&limit=1'),
            headers: {
              'apikey': key,
              'Authorization': 'Bearer $key',
              'x-license-key': licenseKey.trim(),
            },
          ).timeout(const Duration(seconds: 8));
          if (mainBRes.statusCode == 200) {
            final mainBList = json.decode(mainBRes.body) as List;
            if (mainBList.isNotEmpty) {
              bId = mainBList.first['id'].toString();
              bName = mainBList.first['name']?.toString() ?? 'الفرع الرئيسي';
            }
          }
        } catch (_) {}
      }

      // 4. تحديث بصمة الجهاز في Supabase
      final deviceId = _generateDeviceId();
      try {
        if (bId != null) {
          await http.patch(
            Uri.parse('$url/rest/v1/branches?id=eq.$bId'),
            headers: {
              'apikey': key,
              'Authorization': 'Bearer $key',
              'x-license-key': licenseKey.trim(),
              'Content-Type': 'application/json',
            },
            body: json.encode({
              if (branchActivationKey != null && branchActivationKey.trim().isNotEmpty)
                'branch_device_fingerprint': deviceId
              else
                'device_fingerprint': deviceId,
            }),
          ).timeout(const Duration(seconds: 5));
        }
      } catch (_) {}

      // 5. الحفظ محلياً
      final current = await getTenantConfig();
      final updated = current.copyWith(
        pharmacyId: pId,
        pharmacyName: pName,
        licenseKey: licenseKey.trim(),
        branchId: bId ?? '1',
        branchName: bName ?? 'الفرع الرئيسي',
        isActivated: true,
        deviceId: deviceId,
        licenseType: lType,
        subscriptionType: 'lifetime',
        pausedByAdmin: false,
      );

      await saveTenantConfig(updated);
      CloudSyncService.scheduleSync(reason: 'license_activated');
      return true;
      
    } catch (e) {
      return false;
    }
  }

  /// إنشاء وتوثيق صيدلية جديدة برقم وترخيص فريدين معزولين تماماً في قاعدة البيانات
  static Future<({bool ok, String message, TenantConfig? config})> registerNewUniquePharmacy({
    required String pharmacyName,
    required String licenseType, // 'single' أو 'multi_branch'
  }) async {
    final cleanName = pharmacyName.trim().isEmpty ? 'صيدلية PharmaOS' : pharmacyName.trim();
    final safeType = licenseType == 'multi_branch' ? 'multi_branch' : 'single';
    final prefix = safeType == 'multi_branch' ? 'PHARMAOS-MULTI' : 'PHARMAOS-SINGLE';
    final rng = Random.secure();
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    String seg(int n) => List.generate(n, (_) => chars[rng.nextInt(chars.length)]).join();
    final newLicenseKey = '$prefix-${seg(4)}-${seg(4)}-${seg(4)}';

    try {
      final url = await CloudSyncService.getSupabaseUrl();
      final key = await CloudSyncService.getSupabaseAnonKey();
      final headers = {
        'apikey': key,
        'Authorization': 'Bearer $key',
        'x-license-key': newLicenseKey,
        'Content-Type': 'application/json',
        'Prefer': 'return=representation',
      };

      final pRes = await http
          .post(
            Uri.parse('$url/rest/v1/pharmacies'),
            headers: headers,
            body: jsonEncode({
              'name': cleanName,
              'license_key': newLicenseKey,
              'license_type': safeType,
              'is_active': true,
            }),
          )
          .timeout(const Duration(seconds: 10));

      if (pRes.statusCode < 200 || pRes.statusCode >= 300) {
        return (
          ok: false,
          message: 'تعذر تسجيل الصيدلية في السحابة (HTTP ${pRes.statusCode}): ${pRes.body}',
          config: null,
        );
      }

      final pList = jsonDecode(pRes.body);
      final pId = (pList is List && pList.isNotEmpty)
          ? pList.first['id'].toString()
          : DateTime.now().millisecondsSinceEpoch.toString().substring(7);

      // إنشاء الفرع الرئيسي الخاص بهذه الصيدلية فقط
      String bId = '1';
      try {
        final bRes = await http
            .post(
              Uri.parse('$url/rest/v1/branches'),
              headers: headers,
              body: jsonEncode({
                'pharmacy_id': int.tryParse(pId) ?? 2,
                'name': 'الفرع الرئيسي',
                'branch_activation_key': 'MAIN-${seg(4)}',
                'is_active': true,
              }),
            )
            .timeout(const Duration(seconds: 8));
        if (bRes.statusCode >= 200 && bRes.statusCode < 300) {
          final bList = jsonDecode(bRes.body);
          if (bList is List && bList.isNotEmpty) {
            bId = bList.first['id'].toString();
          }
        }
      } catch (_) {}

      final current = await getTenantConfig();
      final updated = current.copyWith(
        pharmacyId: pId,
        pharmacyName: cleanName,
        licenseKey: newLicenseKey,
        branchId: bId,
        branchName: 'الفرع الرئيسي',
        licenseType: safeType,
        isActivated: true,
        pausedByAdmin: false,
      );
      await saveTenantConfig(updated);
      CloudSyncService.scheduleSync(reason: 'new_unique_pharmacy');
      return (
        ok: true,
        message: 'تم إنشاء هوية وترخيص معزول بنجاح (#$pId • $newLicenseKey)',
        config: updated,
      );
    } catch (e) {
      return (ok: false, message: 'تعذر الاتصال بالسيرفر: $e', config: null);
    }
  }
}
