// خدمة إدارة التراخيص وتعدد الصيدليات والفروع - PharmaOS License & Multi-Tenant Service
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' as drift;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import '../database/app_database.dart';
import '../di/service_locator.dart';
import '../models/tenant_config.dart';
import '../licensing/hardware_id_generator.dart';
import 'cloud_sync_service.dart';

class LicenseService {
  static const String _storageKey = 'pharmaos_tenant_config_v1';
  static const String _backupFileName = 'pharmaos_license_vault.json';
  static TenantConfig? _cachedConfig;

  static void clearMemoryCacheForTesting() => _cachedConfig = null;

  static Future<File?> _getBackupFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      if (!await dir.exists()) await dir.create(recursive: true);
      return File(p.join(dir.path, _backupFileName));
    } catch (_) {
      return null;
    }
  }

  /// استرجاع الترخيص من الملف المحلي الآمن إذا تعطل أو تفرغ SharedPreferences (شائع على الأجهزة القديمة)
  static Future<TenantConfig?> _readFromBackupFile() async {
    try {
      final f = await _getBackupFile();
      if (f != null && await f.exists()) {
        final raw = (await f.readAsString()).trim();
        if (raw.isNotEmpty) {
          final cfg = TenantConfig.fromJson(raw);
          if (cfg.isActivated && cfg.licenseKey.trim().isNotEmpty) {
            return cfg;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// استرجاع الترخيص من جدول licenses داخل SQLite كطبقة حماية ثالثة
  static Future<TenantConfig?> _readFromDatabase() async {
    try {
      if (!sl.isRegistered<AppDatabase>()) return null;
      final db = sl<AppDatabase>();
      final row = await (db.select(db.licenses)
            ..orderBy([(l) => drift.OrderingTerm.desc(l.id)])
            ..limit(1))
          .getSingleOrNull();
      if (row != null && row.licenseKey.trim().isNotEmpty) {
        return TenantConfig(
          pharmacyId: row.pharmacyId > 0 ? row.pharmacyId.toString() : '2',
          pharmacyName: row.pharmacyName.isNotEmpty ? row.pharmacyName : 'صيدليتي',
          licenseKey: row.licenseKey.trim(),
          branchId: '2',
          branchName: 'الفرع الرئيسي',
          deviceId: row.hardwareId.isNotEmpty ? row.hardwareId : _generateDeviceId(),
          isActivated: true,
          subscriptionType: row.expiresAt != null ? 'limited' : 'lifetime',
          subscriptionEnd: row.expiresAt,
          pausedByAdmin: false,
        );
      }
    } catch (_) {}
    return null;
  }

  static TenantConfig _normalizeActivatedIds(TenantConfig cfg) {
    final pId = int.tryParse(cfg.pharmacyId);
    final bId = int.tryParse(cfg.branchId);
    if (cfg.isActivated && (pId == null || pId <= 0 || bId == null || bId <= 0)) {
      return cfg.copyWith(
        pharmacyId: (pId != null && pId > 0) ? pId.toString() : '2',
        branchId: (bId != null && bId > 0) ? bId.toString() : '2',
      );
    }
    return cfg;
  }

  /// الحصول على الإعدادات الحالية للصيدلية والفرع (مع استرداد تلقائي ثلاثي الطبقات يمنع إعادة طلب التفعيل)
  static Future<TenantConfig> getTenantConfig() async {
    if (_cachedConfig != null && _cachedConfig!.isActivated) return _cachedConfig!;

    // 1. المحاولة الأولى: SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_storageKey);
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final loaded = _normalizeActivatedIds(TenantConfig.fromJson(jsonStr));
        if (loaded.isActivated && loaded.licenseKey.trim().isNotEmpty) {
          _cachedConfig = loaded;
          await _writeBackupStores(loaded);
          return loaded;
        }
      }
    } catch (_) {}

    // 2. المحاولة الثانية: ملف الخزنة المحلي pharmaos_license_vault.json
    final fromFile = await _readFromBackupFile();
    if (fromFile != null) {
      final normalized = _normalizeActivatedIds(fromFile);
      await saveTenantConfig(normalized);
      return normalized;
    }

    // 3. المحاولة الثالثة: جدول licenses داخل قاعدة البيانات SQLite
    final fromDb = await _readFromDatabase();
    if (fromDb != null) {
      final normalized = _normalizeActivatedIds(fromDb);
      await saveTenantConfig(normalized);
      return normalized;
    }

    // الإعدادات الافتراضية لأول تشغيل فقط (غير مفعل — لا نكتبها فوق ملف الخزنة أبداً)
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
    return _cachedConfig!;
  }

  static Future<void> _writeBackupStores(TenantConfig config) async {
    if (!config.isActivated || config.licenseKey.trim().isEmpty) return;

    // 1. ملف الخزنة المحلي مع flush فوري للقرص
    try {
      final f = await _getBackupFile();
      if (f != null) {
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(config.toJson(), flush: true);
        if (await f.exists()) {
          await f.delete();
        }
        await tmp.rename(f.path);
      }
    } catch (_) {
      try {
        final f = await _getBackupFile();
        if (f != null) await f.writeAsString(config.toJson(), flush: true);
      } catch (_) {}
    }

    // 2. جدول licenses داخل SQLite
    try {
      if (sl.isRegistered<AppDatabase>()) {
        final db = sl<AppDatabase>();
        final pId = int.tryParse(config.pharmacyId) ?? 1;
        await db.delete(db.licenses).go();
        await db.into(db.licenses).insert(
          LicensesCompanion.insert(
            pharmacyId: drift.Value(pId > 0 ? pId : 1),
            hardwareId: config.deviceId,
            licenseKey: config.licenseKey.trim(),
            pharmacyName: config.pharmacyName,
            expiresAt: drift.Value(config.subscriptionEnd),
          ),
        );
      }
    } catch (_) {}
  }

  /// حفظ وتحديث بيانات الصيدلية أو الفرع في الطبقات الثلاث معاً
  static Future<void> saveTenantConfig(TenantConfig config) async {
    _cachedConfig = config;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, config.toJson());
    } catch (_) {}
    await _writeBackupStores(config);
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

  /// هل بصمة الجهاز المسجلة فارغة أو قديمة (غير مرتبطة بجهاز فعلي بعد)؟
  static bool _isUnboundFingerprint(dynamic fp) {
    final s = (fp ?? '').toString().trim();
    return s.isEmpty || s.toUpperCase().startsWith('POS-');
  }

  /// رمز الجهاز الرسمي الذي يرسله العميل للمطور لإصدار رمز التفعيل
  static Future<String> getDeviceCode() => HardwareIdGenerator.getHardwareId();

  /// تفعيل رخصة تجارية مع ربطها برمز هذا الجهاز (يتطلب اتصال بالانترنت للتحقق من Supabase)
  /// - أول جهاز يُفعَّل بالرمز يرتبط به نهائياً (أو الجهاز الذي سجّل المطور رمزه مسبقاً).
  /// - أي جهاز آخر يُرفض إلا إذا فوّضه المطور كجهاز كاشير إضافي من لوحة التحكم.
  static Future<({bool ok, String message})> activateLicense({
    required String licenseKey,
    String? branchActivationKey,
  }) async {
    final cleanKey = licenseKey.trim();
    if (cleanKey.isEmpty) {
      return (ok: false, message: 'الرجاء إدخال رمز التفعيل الخاص بالصيدلية');
    }

    try {
      final url = await CloudSyncService.getSupabaseUrl();
      final key = await CloudSyncService.getSupabaseAnonKey();
      final headers = {
        'apikey': key,
        'Authorization': 'Bearer $key',
        'x-license-key': cleanKey,
      };
      final writeHeaders = {...headers, 'Content-Type': 'application/json'};

      // 1. التحقق من الصيدلية في Supabase
      final res = await http.get(
        Uri.parse('$url/rest/v1/pharmacies?license_key=eq.${Uri.encodeComponent(cleanKey)}&select=id,name,is_active,license_type&limit=1'),
        headers: headers,
      ).timeout(const Duration(seconds: 15));

      if (res.statusCode != 200) {
        return (ok: false, message: 'تعذر الاتصال بخادم التراخيص (HTTP ${res.statusCode}). تأكد من الإنترنت وحاول مجدداً.');
      }
      final data = json.decode(res.body) as List;
      if (data.isEmpty) {
        return (ok: false, message: 'رمز التفعيل غير صحيح أو غير مسجل. تأكد من نسخه كاملاً.');
      }

      final p = data.first;
      if (p['is_active'] == false) {
        return (ok: false, message: 'ترخيص هذه الصيدلية موقوف حالياً. يرجى التواصل مع الدعم الفني.');
      }

      final String pId = p['id'].toString();
      final String pName = (p['name'] ?? 'صيدليتي').toString();
      final upperKey = cleanKey.toUpperCase();
      String lType = (p['license_type'] ?? '').toString();
      if (lType != 'multi_branch' && lType != 'single') {
        lType = (upperKey.contains('MULTI') || upperKey.contains('BRANCH')) ? 'multi_branch' : 'single';
      }

      final deviceCode = await getDeviceCode();

      // 2. جلب الفروع الخاصة بهذه الصيدلية فقط
      final bRes = await http.get(
        Uri.parse('$url/rest/v1/branches?pharmacy_id=eq.$pId&is_active=eq.true&select=id,name,branch_activation_key,device_fingerprint,branch_device_fingerprint&order=id.asc'),
        headers: headers,
      ).timeout(const Duration(seconds: 15));
      final List branches = bRes.statusCode == 200 ? (json.decode(bRes.body) as List) : [];
      final realBranches = branches.where((b) {
        final k = (b['branch_activation_key'] ?? '').toString().toUpperCase();
        return !k.startsWith('OWNER-');
      }).toList();

      String boundFp(dynamic b) {
        final bfp = b['branch_device_fingerprint'];
        if (!_isUnboundFingerprint(bfp)) return bfp.toString().trim();
        final dfp = b['device_fingerprint'];
        if (!_isUnboundFingerprint(dfp)) return dfp.toString().trim();
        return '';
      }

      // 3. تحديد الفرع المستهدف
      Map<String, dynamic>? target;
      final branchKey = branchActivationKey?.trim() ?? '';
      if (branchKey.isNotEmpty) {
        if (lType != 'multi_branch') {
          return (ok: false, message: 'هذا الترخيص فردي ولا يسمح بتفعيل فروع. استخدم رمز الصيدلية فقط بدون رمز فرع.');
        }
        final match = realBranches.where((b) =>
            (b['branch_activation_key'] ?? '').toString().trim().toUpperCase() == branchKey.toUpperCase());
        if (match.isEmpty) {
          return (ok: false, message: 'رمز تفعيل الفرع غير صحيح أو لا يتبع هذه الصيدلية.');
        }
        target = Map<String, dynamic>.from(match.first);
      } else {
        // إعادة التفعيل على نفس الجهاز (مثلاً بعد فرمتة الويندوز) ← نفس الفرع المرتبط به سابقاً
        final sameDevice = realBranches.where((b) => boundFp(b) == deviceCode);
        if (sameDevice.isNotEmpty) {
          target = Map<String, dynamic>.from(sameDevice.first);
        } else if (realBranches.isNotEmpty) {
          target = Map<String, dynamic>.from(realBranches.first);
        }
      }

      if (target == null) {
        return (ok: false, message: 'لا يوجد فرع رئيسي مسجل لهذه الصيدلية في السحابة. يرجى مراجعة المطور.');
      }

      final String bId = target['id'].toString();
      final String bName = (target['name'] ?? 'الفرع الرئيسي').toString();
      final currentBound = boundFp(target);
      bool isExtraCashier = false;

      // 4. التحقق من ربط رمز الجهاز
      if (currentBound.isEmpty || currentBound == deviceCode) {
        try {
          await http.patch(
            Uri.parse('$url/rest/v1/branches?id=eq.$bId'),
            headers: writeHeaders,
            body: json.encode({
              'device_fingerprint': deviceCode,
              if (branchKey.isNotEmpty) 'branch_device_fingerprint': deviceCode,
            }),
          ).timeout(const Duration(seconds: 8));
        } catch (_) {}
      } else {
        // الفرع مرتبط بجهاز آخر ← هل فوّض المطور هذا الجهاز كجهاز كاشير إضافي؟
        final dRes = await http.get(
          Uri.parse('$url/rest/v1/cloud_devices?pharmacy_id=eq.$pId&hardware_fingerprint=eq.${Uri.encodeComponent(deviceCode)}&is_active=eq.true&select=id,branch_id&limit=1'),
          headers: headers,
        ).timeout(const Duration(seconds: 10));
        final List dList = dRes.statusCode == 200 ? (json.decode(dRes.body) as List) : [];
        if (dList.isEmpty) {
          return (
            ok: false,
            message: 'رمز التفعيل هذا مفعّل مسبقاً على جهاز آخر.\nلإضافة هذا الجهاز ككاشير إضافي أرسل "رمز الجهاز" الظاهر أعلاه للمطور ليقوم بتفويضه.',
          );
        }
        isExtraCashier = true;
      }

      // 5. الحفظ محلياً
      final current = await getTenantConfig();
      final updated = current.copyWith(
        pharmacyId: pId,
        pharmacyName: pName,
        licenseKey: cleanKey,
        branchId: bId,
        branchName: bName,
        isActivated: true,
        deviceId: deviceCode,
        licenseType: lType,
        subscriptionType: 'lifetime',
        pausedByAdmin: false,
      );

      await saveTenantConfig(updated);
      CloudSyncService.scheduleSync(reason: 'license_activated');
      return (
        ok: true,
        message: isExtraCashier
            ? 'تم تفعيل الجهاز ككاشير إضافي في $pName بنجاح ✓'
            : 'تم تفعيل $pName وربط الترخيص بهذا الجهاز بنجاح ✓',
      );
    } catch (e) {
      return (ok: false, message: 'تعذر الاتصال بخادم التراخيص. تأكد من اتصال الإنترنت وحاول مجدداً.');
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
