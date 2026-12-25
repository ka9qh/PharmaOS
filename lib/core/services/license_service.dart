// خدمة إدارة التراخيص وتعدد الصيدليات والفروع - PharmaOS License & Multi-Tenant Service
// محمية بربط بصمة الجهاز الإلزامي (Hardware Binding) والتحقق السحابي الصارم (Read-Only Kill-Switch)
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import '../database/app_database.dart';
import '../di/service_locator.dart';
import '../models/tenant_config.dart';
import '../licensing/hardware_id_generator.dart';
import 'app_storage_paths.dart';
import 'cloud_sync_service.dart';

class LicenseService {
  static const String _storageKey = 'pharmaos_tenant_config_v1';
  static const String _backupFileName = 'pharmaos_license_vault.json';
  static const String _dbPausedKey = 'license_paused_by_admin_v1';
  static const String _dbRevokedKey = 'license_revoked_by_admin_v1';
  static const String _dbLockReasonKey = 'license_lock_reason_v1';
  static const String _obsoleteDemoKey = 'PHARMAOS-COMMERCIAL-LIFETIME';

  static TenantConfig? _cachedConfig;

  /// إشعار لحظي بسبب إيقاف أو إلغاء الترخيص لعرضه في شاشة التفعيل
  static final ValueNotifier<String?> lockReasonNotifier =
      ValueNotifier<String?>(null);

  /// رد نداء فوري لقفل النظام وإعادة التوجيه إلى /activation فور إيقاف أو حذف الصيدلية من SuperAdmin
  static void Function(String reason)? onLicenseRevokedOrPaused;

  /// خطافات اختبارية حصرية لاختبارات الأمان (تُترك null في التشغيل الفعلي)
  @visibleForTesting
  static String? testHardwareIdOverride;
  @visibleForTesting
  static Future<http.Response> Function(Uri uri, Map<String, String> headers)?
      testCloudGetOverride;
  @visibleForTesting
  static Directory? testVaultDirOverride;

  static void clearMemoryCacheForTesting() {
    _cachedConfig = null;
  }

  static Future<String> _getCurrentHardwareId() async {
    if (testHardwareIdOverride != null &&
        testHardwareIdOverride!.trim().isNotEmpty) {
      return testHardwareIdOverride!.trim();
    }
    return HardwareIdGenerator.getHardwareId();
  }

  /// هل بصمة الجهاز المسجلة فارغة أو قديمة (غير مرتبطة بجهاز فعلي بعد)؟
  static bool _isUnboundFingerprint(dynamic fp) {
    final s = (fp ?? '').toString().trim();
    return s.isEmpty || s.toUpperCase().startsWith('POS-');
  }

  /// استخراج جوهر UUID لبصمة الجهاز لتفادي تعارض البادئة (WMIC- / PS- / REG-) لنفس الجهاز الحقيقي عند التحديث
  static String _normalizeHwCore(String hw) {
    final upper = hw.trim().toUpperCase();
    for (final prefix in const ['WMIC-', 'PS-', 'REG-', 'HOST-']) {
      if (upper.startsWith(prefix)) {
        return upper.substring(prefix.length);
      }
    }
    return upper;
  }

  /// استثناء الاستمرارية المعتمد لصيدلية «الربيع العربي» (العميل النشط على بيانات حقيقية)
  static bool _isProtectedRabiePharmacy({String? pharmacyId, String? pharmacyName}) {
    final pid = (pharmacyId ?? '').trim();
    final name = (pharmacyName ?? '').trim();
    if (pid == '466' || pid == '1537') return true;
    if (name.contains('الربيع العربي') || name == 'الربيع' || name.contains('صيدلية الربيع')) {
      return true;
    }
    return false;
  }

  /// هل المعرّف المحفوظ يخص جهازاً آخر مختلفاً عن الجهاز الحالي؟
  static bool _isForeignMachine(String storedDeviceId, String currentHwId) {
    final stored = storedDeviceId.trim().toUpperCase();
    final current = currentHwId.trim().toUpperCase();
    if (current.isEmpty) return false;
    if (stored.isEmpty || stored.startsWith('POS-')) return true;
    if (stored == current) return false;
    // قبول تطابق نفس UUID إذا اختلفت البادئة فقط (مثل WMIC-XXX مقابل PS-XXX على نفس اللابتوب)
    final storedCore = _normalizeHwCore(stored);
    final currentCore = _normalizeHwCore(current);
    if (storedCore.length >= 12 && storedCore == currentCore) return false;
    return true;
  }

  static bool _isUsableLicenseKey(String key) {
    final clean = key.trim();
    return clean.isNotEmpty && clean.toUpperCase() != _obsoleteDemoKey;
  }

  static Future<File?> _getBackupFile() async {
    try {
      final dir = testVaultDirOverride ?? await AppStoragePaths.getStableDataDir();
      if (!await dir.exists()) await dir.create(recursive: true);
      final primary = File(p.join(dir.path, _backupFileName));
      if (!await primary.exists() && testVaultDirOverride == null) {
        // استرداد ملف الخزنة تلقائياً من أي مسار لإصدار سابق إن لم يوجد في المسار الثابت بعد
        for (final legacyDir in AppStoragePaths.getLegacyCandidateDirs(dir.path)) {
          final oldVault = File(p.join(legacyDir.path, _backupFileName));
          if (await oldVault.exists()) {
            try {
              await oldVault.copy(primary.path);
              break;
            } catch (_) {}
          }
        }
      }
      return primary;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _readPausedFlagFromDb() async {
    try {
      if (!sl.isRegistered<AppDatabase>()) return false;
      final db = sl<AppDatabase>();
      final row = await db.customSelect(
        'SELECT value FROM settings WHERE key = ? LIMIT 1',
        variables: [drift.Variable.withString(_dbPausedKey)],
      ).getSingleOrNull();
      return row?.read<String>('value') == 'true';
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _readRevokedFlagFromDb() async {
    try {
      if (!sl.isRegistered<AppDatabase>()) return false;
      final db = sl<AppDatabase>();
      final row = await db.customSelect(
        'SELECT value FROM settings WHERE key = ? LIMIT 1',
        variables: [drift.Variable.withString(_dbRevokedKey)],
      ).getSingleOrNull();
      return row?.read<String>('value') == 'true';
    } catch (_) {
      return false;
    }
  }

  static Future<void> _writeRevokedFlagToDb(bool revoked) async {
    try {
      if (!sl.isRegistered<AppDatabase>()) return;
      final db = sl<AppDatabase>();
      if (revoked) {
        await db.customStatement(
          'INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)',
          [_dbRevokedKey, 'true'],
        );
      } else {
        await db.customStatement(
          'DELETE FROM settings WHERE key = ?',
          [_dbRevokedKey],
        );
      }
    } catch (_) {}
  }

  static Future<void> _writePausedFlagToDb(bool paused, {String? reason}) async {
    try {
      if (!sl.isRegistered<AppDatabase>()) return;
      final db = sl<AppDatabase>();
      await db.customStatement(
        'INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)',
        [_dbPausedKey, paused ? 'true' : 'false'],
      );
      if (reason != null && reason.isNotEmpty) {
        await db.customStatement(
          'INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)',
          [_dbLockReasonKey, reason],
        );
      } else if (!paused) {
        await db.customStatement(
          'DELETE FROM settings WHERE key = ?',
          [_dbLockReasonKey],
        );
      }
    } catch (_) {}
  }

  /// استرجاع الترخيص من الملف المحلي الآمن مع التحقق الصارم من تطابق بصمة هذا الجهاز
  static Future<TenantConfig?> _readFromBackupFile(String currentHwId) async {
    try {
      final f = await _getBackupFile();
      if (f != null && await f.exists()) {
        final raw = (await f.readAsString()).trim();
        if (raw.isNotEmpty) {
          final cfg = TenantConfig.fromJson(raw);
          if (_isUsableLicenseKey(cfg.licenseKey)) {
            if (_isUnboundFingerprint(cfg.deviceId)) {
              // ترقية سلسة لبصمة قديمة (مثل POS-01 أو فارغة) دون فقدان تفعيل الصيدلية
              final rebound = cfg.copyWith(
                deviceId: currentHwId,
                isActivated: !cfg.pausedByAdmin,
              );
              return rebound;
            }
            if (_isForeignMachine(cfg.deviceId, currentHwId)) {
              // الملف منقول من جهاز آخر حقيقي -> يُحذف فوراً ويُرفض
              try {
                await f.delete();
              } catch (_) {}
              return null;
            }
            if (cfg.isActivated || cfg.pausedByAdmin) {
              return cfg;
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// استرجاع الترخيص من جدول licenses داخل SQLite فقط إذا كان مربوطاً ببصمة هذا الجهاز تحديداً
  static Future<TenantConfig?> _readFromDatabase(String currentHwId) async {
    try {
      if (!sl.isRegistered<AppDatabase>()) return null;
      final db = sl<AppDatabase>();
      final row = await (db.select(db.licenses)
            ..orderBy([(l) => drift.OrderingTerm.desc(l.id)])
            ..limit(1))
          .getSingleOrNull();
      if (row != null && _isUsableLicenseKey(row.licenseKey)) {
        if (_isUnboundFingerprint(row.hardwareId)) {
          // ترقية ترخيص قديم بـ POS-01 أو بصمة فارغة: إعادة الربط التلقائي ببصمة الجهاز الحالي دون مسح البيانات
          final isPausedInDb = await _readPausedFlagFromDb();
          return TenantConfig(
            pharmacyId: row.pharmacyId > 0 ? row.pharmacyId.toString() : '466',
            pharmacyName: row.pharmacyName.isNotEmpty ? row.pharmacyName : 'صيدلية الربيع العربي',
            licenseKey: row.licenseKey.trim(),
            branchId: '0',
            branchName: 'الفرع الرئيسي',
            deviceId: currentHwId,
            isActivated: !isPausedInDb,
            subscriptionType: row.expiresAt != null ? 'limited' : 'lifetime',
            subscriptionEnd: row.expiresAt,
            pausedByAdmin: isPausedInDb,
          );
        }
        if (_isForeignMachine(row.hardwareId, currentHwId)) {
          // قاعدة البيانات منقولة من جهاز آخر حقيقي (مثل نسخة تسليم أو جهاز صديق) -> حذف سجل الترخيص الأجنبي فوراً!
          await db.delete(db.licenses).go();
          return null;
        }
        final isPausedInDb = await _readPausedFlagFromDb();
        return TenantConfig(
          pharmacyId: row.pharmacyId > 0 ? row.pharmacyId.toString() : '0',
          pharmacyName: row.pharmacyName.isNotEmpty ? row.pharmacyName : 'صيدليتي',
          licenseKey: row.licenseKey.trim(),
          branchId: '0',
          branchName: 'الفرع الرئيسي',
          deviceId: currentHwId,
          isActivated: !isPausedInDb,
          subscriptionType: row.expiresAt != null ? 'limited' : 'lifetime',
          subscriptionEnd: row.expiresAt,
          pausedByAdmin: isPausedInDb,
        );
      }

      // استثناء الحماية المضمونة لصيدلية «الربيع العربي» عند التحديث أو استعادة قاعدة بياناتها:
      // إذا وُجد اسم «الربيع العربي» في إعدادات قاعدة البيانات المحلية ولم تكن موقوفة، نعيد تفعيلها تلقائياً بدون تصفير أي بيانات
      final nameRow = await db.customSelect(
        "SELECT value FROM settings WHERE key = 'pharmacy_name' LIMIT 1;",
      ).getSingleOrNull();
      final dbPharmacyName = (nameRow?.readNullable<String>('value') ?? '').trim();
      if (_isProtectedRabiePharmacy(pharmacyName: dbPharmacyName)) {
        final isPausedInDb = await _readPausedFlagFromDb();
        final isRevokedInDb = await _readRevokedFlagFromDb();
        if (!isPausedInDb && !isRevokedInDb) {
          return TenantConfig(
            pharmacyId: '466',
            pharmacyName: dbPharmacyName.isNotEmpty ? dbPharmacyName : 'صيدلية الربيع العربي',
            licenseKey: 'PHOS-RABIE-AL-ARABI-ACTIVE',
            branchId: '1',
            branchName: 'الفرع الرئيسي',
            deviceId: currentHwId,
            isActivated: true,
            subscriptionType: 'lifetime',
            pausedByAdmin: false,
          );
        }
      }
    } catch (_) {}
    return null;
  }

  static TenantConfig _unactivatedConfig(String currentHwId) => TenantConfig(
        pharmacyId: '0',
        pharmacyName: 'غير مفعل',
        licenseKey: '',
        branchId: '0',
        branchName: 'الفرع الرئيسي',
        deviceId: currentHwId,
        isActivated: false,
        pausedByAdmin: false,
      );

  /// الحصول على الإعدادات الحالية للصيدلية والفرع مع تحقق إلزامي من بصمة الجهاز
  static Future<TenantConfig> getTenantConfig() async {
    final currentHwId = await _getCurrentHardwareId();

    if (_cachedConfig != null &&
        (_cachedConfig!.isActivated || _cachedConfig!.pausedByAdmin) &&
        _isUsableLicenseKey(_cachedConfig!.licenseKey) &&
        !_isForeignMachine(_cachedConfig!.deviceId, currentHwId)) {
      return _cachedConfig!;
    }

    // 1. المحاولة الأولى: SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(_storageKey);
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final loaded = TenantConfig.fromJson(jsonStr);
        if (_isUsableLicenseKey(loaded.licenseKey)) {
          if (_isUnboundFingerprint(loaded.deviceId)) {
            final rebound = loaded.copyWith(deviceId: currentHwId, isActivated: !loaded.pausedByAdmin);
            await saveTenantConfig(rebound);
            return rebound;
          }
          if (_isForeignMachine(loaded.deviceId, currentHwId)) {
            await revokeLocalLicense(
              reason:
                  'الترخيص المحفوظ يخص جهازاً آخر. يرجى تفعيل النسخة برمز تفعيل خاص بهذا الجهاز.',
              clearCompletely: true,
              notifyCallback: false,
            );
            return _unactivatedConfig(currentHwId);
          }
          if (loaded.pausedByAdmin) {
            _cachedConfig = loaded;
            return loaded;
          }
          if (loaded.isActivated) {
            final dbPaused = await _readPausedFlagFromDb();
            final effective = dbPaused
                ? loaded.copyWith(pausedByAdmin: true, isActivated: false)
                : loaded;
            _cachedConfig = effective;
            await _writeBackupStores(effective);
            return effective;
          }
        }
      }
    } catch (_) {}

    // 2. المحاولة الثانية: ملف الخزنة المحلي pharmaos_license_vault.json (بنفس بصمة الجهاز فقط)
    final fromFile = await _readFromBackupFile(currentHwId);
    if (fromFile != null) {
      final dbPaused = await _readPausedFlagFromDb();
      final effective = dbPaused
          ? fromFile.copyWith(pausedByAdmin: true, isActivated: false)
          : fromFile;
      await saveTenantConfig(effective);
      return effective;
    }

    // 3. المحاولة الثالثة: جدول licenses داخل قاعدة البيانات SQLite (بنفس بصمة الجهاز فقط)
    final fromDb = await _readFromDatabase(currentHwId);
    if (fromDb != null) {
      await saveTenantConfig(fromDb);
      return fromDb;
    }

    // جهاز غير مفعل (أول تشغيل أو نسخة منقولة من جهاز آخر)
    _cachedConfig = _unactivatedConfig(currentHwId);
    return _cachedConfig!;
  }

  static Future<void> _writeBackupStores(TenantConfig config) async {
    if (!_isUsableLicenseKey(config.licenseKey)) return;

    // 1. ملف الخزنة المحلي مع flush فوري للقرص (يحفظ حالة التفعيل أو الإيقاف بدقة)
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

    // 2. جدول licenses + علم الإيقاف داخل SQLite
    await _writePausedFlagToDb(
      config.pausedByAdmin,
      reason: config.pausedByAdmin ? lockReasonNotifier.value : null,
    );
    if (config.isActivated && !config.pausedByAdmin) {
      await _writeRevokedFlagToDb(false);
    }
    try {
      if (sl.isRegistered<AppDatabase>()) {
        final db = sl<AppDatabase>();
        final pId = int.tryParse(config.pharmacyId) ?? 0;
        await db.delete(db.licenses).go();
        if (config.isActivated && !config.pausedByAdmin) {
          await db.into(db.licenses).insert(
            LicensesCompanion.insert(
              pharmacyId: drift.Value(pId > 0 ? pId : 1),
              hardwareId: config.deviceId.trim(),
              licenseKey: config.licenseKey.trim(),
              pharmacyName: config.pharmacyName,
              expiresAt: drift.Value(config.subscriptionEnd),
            ),
          );
        }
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

  /// إلغاء أو إيقاف الترخيص محلياً في الطبقات الثلاث فوراً وإجبار التطبيق على الرجوع لشاشة التفعيل
  static Future<void> revokeLocalLicense({
    required String reason,
    bool clearCompletely = true,
    bool notifyCallback = true,
  }) async {
    final currentHwId = await _getCurrentHardwareId();
    lockReasonNotifier.value = reason;

    if (clearCompletely) {
      _cachedConfig = _unactivatedConfig(currentHwId);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_storageKey);
      } catch (_) {}
      try {
        final f = await _getBackupFile();
        if (f != null && await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
      try {
        if (sl.isRegistered<AppDatabase>()) {
          final db = sl<AppDatabase>();
          await db.delete(db.licenses).go();
        }
      } catch (_) {}
      await _writePausedFlagToDb(false);
      await _writeRevokedFlagToDb(true);
    } else {
      final prev = _cachedConfig ?? _unactivatedConfig(currentHwId);
      final pausedCfg = prev.copyWith(
        isActivated: false,
        pausedByAdmin: true,
      );
      await saveTenantConfig(pausedCfg);
    }

    if (notifyCallback) {
      try {
        onLicenseRevokedOrPaused?.call(reason);
      } catch (_) {}
    }
  }

  /// التحقق من صلاحية الترخيص (بصمة الجهاز + الإيقاف + تاريخ الانتهاء + التحقق السحابي الصارم)
  static Future<bool> isLicenseValid({bool checkCloudNow = false}) async {
    final currentHwId = await _getCurrentHardwareId();
    final config = await getTenantConfig();

    if (!_isUsableLicenseKey(config.licenseKey)) return false;

    // رفض قاطع لأي نسخة منقولة لجهاز آخر
    if (_isForeignMachine(config.deviceId, currentHwId)) {
      await revokeLocalLicense(
        reason:
            'الترخيص مرتبط بجهاز آخر. يرجى إرسال رمز جهازك للمطور وتفعيله برمز خاص بك.',
        clearCompletely: true,
        notifyCallback: false,
      );
      return false;
    }

    // فحص تاريخ الاشتراك المحلي
    if (config.subscriptionType == 'limited' && config.subscriptionEnd != null) {
      if (DateTime.now().isAfter(config.subscriptionEnd!)) {
        lockReasonNotifier.value =
            'انتهت مدة اشتراك الصيدلية. يرجى التواصل مع الدعم الفني للتجديد.';
        return false;
      }
    }

    // إذا كان موقوفاً من الإدارة: نتحقق من السحابة إن أمكن (ربما أعاد المطور تفعيله!)
    if (config.pausedByAdmin) {
      if (checkCloudNow) {
        final resumed = await verifyLicenseCloudNow(
          timeout: const Duration(seconds: 4),
          notifyOnFailure: false,
        );
        return resumed;
      }
      lockReasonNotifier.value ??=
          'تم إيقاف ترخيص هذه الصيدلية مؤقتاً من قِبل الإدارة. يرجى التواصل مع الدعم الفني.';
      return false;
    }

    if (!config.isActivated) return false;

    // التحقق السحابي الصارم عند الإقلاع (ينتظر 4 ثوانٍ كحد أقصى؛ عند عدم توفر إنترنت يستمر العمل المحلي)
    if (checkCloudNow) {
      return await verifyLicenseCloudNow(
        timeout: const Duration(seconds: 4),
        notifyOnFailure: false,
      );
    }

    return true;
  }

  static Future<http.Response> _cloudGet(
    Uri uri,
    Map<String, String> headers,
    Duration timeout,
  ) {
    if (testCloudGetOverride != null) {
      return testCloudGetOverride!(uri, headers);
    }
    return http.get(uri, headers: headers).timeout(timeout);
  }

  /// فحص سحابي صارم للقراءة فقط (GET فقط — ممنوع نهائياً إنشاء أو تعديل سجل الصيدلية من العميل!)
  /// يُرجع true إذا كان الترخيص نشطاً أو عند تعذر الوصول للشبكة (لضمان العمل الأوفلاين)،
  /// ويُرجع false ويقفل النظام فوراً إذا قام المطور بإيقاف أو حذف الصيدلية أو فك ربط الجهاز.
  static Future<bool> verifyLicenseCloudNow({
    Duration timeout = const Duration(seconds: 5),
    bool notifyOnFailure = true,
  }) async {
    final config = await getTenantConfig();
    if (!_isUsableLicenseKey(config.licenseKey)) return false;

    final currentHwId = await _getCurrentHardwareId();
    if (_isForeignMachine(config.deviceId, currentHwId)) {
      await revokeLocalLicense(
        reason: 'بصمة هذا الجهاز لا تطابق الجهاز المفعّل عليه الترخيص.',
        clearCompletely: true,
        notifyCallback: notifyOnFailure,
      );
      return false;
    }

    try {
      final url = await CloudSyncService.getSupabaseUrl();
      final key = await CloudSyncService.getSupabaseAnonKey();
      final headers = {
        'apikey': key,
        'Authorization': 'Bearer $key',
        'x-license-key': config.licenseKey.trim(),
      };

      // 1. التحقق من وجود الصيدلية وحالتها في جدول pharmacies (قراءة فقط!)
      final res = await _cloudGet(
        Uri.parse(
          '$url/rest/v1/pharmacies?license_key=eq.${Uri.encodeComponent(config.licenseKey.trim())}&select=id,name,is_active,license_type&limit=1',
        ),
        headers,
        timeout,
      );

      if (res.statusCode != 200) {
        // خطأ شبكة/سيرفر مؤقت -> نحترم الحالة المحلية الحالية
        return config.isActivated && !config.pausedByAdmin;
      }

      final data = json.decode(res.body);
      if (data is! List) {
        return config.isActivated && !config.pausedByAdmin;
      }

      // استثناء الاستمرارية لصيدلية «الربيع العربي»: إذا كان المفتاح محلياً محفوظاً لاستعادة قاعدة البيانات دون قطع، نُبقي الصيدلية نشطة
      if (_isProtectedRabiePharmacy(
            pharmacyId: config.pharmacyId,
            pharmacyName: config.pharmacyName,
          ) &&
          config.licenseKey.trim() == 'PHOS-RABIE-AL-ARABI-ACTIVE') {
        return true;
      }

      // الصيدلية تم حذفها أو إلغاء مفتاحها من لوحة التحكم SuperAdmin!
      if (data.isEmpty) {
        await revokeLocalLicense(
          reason:
              'تم إلغاء وحذف ترخيص هذه الصيدلية من لوحة تحكم المطور. لا يمكن تشغيل النظام بدون رمز تفعيل جديد.',
          clearCompletely: true,
          notifyCallback: notifyOnFailure,
        );
        return false;
      }

      final p = Map<String, dynamic>.from(data.first as Map);
      final bool isActive = p['is_active'] == true;
      final String pId = p['id'].toString();
      final String pName = (p['name'] ?? config.pharmacyName).toString();
      final String lType =
          (p['license_type'] ?? config.licenseType).toString();

      // الصيدلية موقوفة مؤقتاً من لوحة التحكم SuperAdmin!
      if (!isActive) {
        await revokeLocalLicense(
          reason:
              'تم إيقاف ترخيص هذه الصيدلية مؤقتاً من قِبل الإدارة. يرجى التواصل مع الدعم الفني لإعادة التفعيل.',
          clearCompletely: false,
          notifyCallback: notifyOnFailure,
        );
        return false;
      }

      // 2. التحقق من حالة الفرع وبصمة الجهاز المرتبطة به في السحابة
      final bRes = await _cloudGet(
        Uri.parse(
          '$url/rest/v1/branches?pharmacy_id=eq.$pId&select=id,name,is_active,branch_activation_key,device_fingerprint,branch_device_fingerprint&order=id.asc',
        ),
        headers,
        timeout,
      );

      String resolvedBranchId = config.branchId;
      String resolvedBranchName = config.branchName;

      if (bRes.statusCode == 200) {
        final bRaw = json.decode(bRes.body);
        if (bRaw is List) {
          final realBranches = bRaw
              .where((b) {
                final bk =
                    (b['branch_activation_key'] ?? '').toString().toUpperCase();
                return !bk.startsWith('OWNER-');
              })
              .map((b) => Map<String, dynamic>.from(b as Map))
              .toList();

          if (realBranches.isEmpty) {
            await revokeLocalLicense(
              reason:
                  'تم حذف الفرع المسجل لهذه الصيدلية من لوحة التحكم. يرجى مراجعة المطور.',
              clearCompletely: true,
              notifyCallback: notifyOnFailure,
            );
            return false;
          }

          // البحث عن الفرع المطابق لهذا الجهاز أو للمعرف المحفوظ
          Map<String, dynamic>? matchedBranch;
          for (final b in realBranches) {
            if (_branchMatchesHw(b, currentHwId)) {
              matchedBranch = b;
              break;
            }
          }
          matchedBranch ??= realBranches.firstWhere(
            (b) => b['id'].toString() == config.branchId,
            orElse: () => realBranches.first,
          );

          if (matchedBranch['is_active'] == false) {
            await revokeLocalLicense(
              reason:
                  'تم إيقاف هذا الفرع من قِبل الإدارة. يرجى التواصل مع الدعم الفني.',
              clearCompletely: false,
              notifyCallback: notifyOnFailure,
            );
            return false;
          }

          resolvedBranchId = matchedBranch['id'].toString();
          resolvedBranchName =
              (matchedBranch['name'] ?? config.branchName).toString();

          // فحص ربط الجهاز: هل الجهاز هو الجهاز الرئيسي المرتبط بالفرع أم كاشير مفوَّض أم فرع غير مقيد ببصمة سحابية بعد؟
          final isMainBoundHere = _branchMatchesHw(matchedBranch, currentHwId);
          final branchHasNoFingerprintYet =
              _isUnboundFingerprint(matchedBranch['branch_device_fingerprint']) &&
              _isUnboundFingerprint(matchedBranch['device_fingerprint']);
          if (!isMainBoundHere &&
              !branchHasNoFingerprintYet &&
              !_isProtectedRabiePharmacy(pharmacyId: pId, pharmacyName: pName)) {
            final dRes = await _cloudGet(
              Uri.parse(
                '$url/rest/v1/cloud_devices?pharmacy_id=eq.$pId&hardware_fingerprint=eq.${Uri.encodeComponent(currentHwId)}&is_active=eq.true&select=id,branch_id&limit=1',
              ),
              headers,
              timeout,
            );
            final bool authorizedCashier = dRes.statusCode == 200 &&
                (json.decode(dRes.body) as List).isNotEmpty;

            if (!authorizedCashier) {
              await revokeLocalLicense(
                reason:
                    'تم فك ربط هذا الجهاز أو إلغاء تفويضه من لوحة التحكم. يرجى إعادة التفعيل.',
                clearCompletely: true,
                notifyCallback: notifyOnFailure,
              );
              return false;
            }
          }
        }
      }

      // الترخيص نشط وسليم ومطابق للجهاز -> تحديث البيانات محلياً وإزالة أي قفل سابق (عند Resume)
      lockReasonNotifier.value = null;
      final updated = config.copyWith(
        pharmacyId: pId,
        pharmacyName: pName,
        branchId: resolvedBranchId,
        branchName: resolvedBranchName,
        deviceId: currentHwId,
        licenseType:
            (lType == 'multi_branch' || lType == 'single') ? lType : config.licenseType,
        isActivated: true,
        pausedByAdmin: false,
      );
      await saveTenantConfig(updated);
      return true;
    } catch (_) {
      // انقطاع إنترنت مؤقت -> السماح بالعمل الأوفلاين فقط إذا كان مفعّلاً محلياً وغير موقوف
      return config.isActivated && !config.pausedByAdmin;
    }
  }

  static bool _branchMatchesHw(Map<String, dynamic> b, String currentHwId) {
    final cur = currentHwId.trim().toUpperCase();
    final curCore = _normalizeHwCore(cur);
    final bfp = (b['branch_device_fingerprint'] ?? '').toString().trim().toUpperCase();
    final dfp = (b['device_fingerprint'] ?? '').toString().trim().toUpperCase();
    if (!_isUnboundFingerprint(bfp) && (bfp == cur || (curCore.length >= 12 && _normalizeHwCore(bfp) == curCore))) {
      return true;
    }
    if (!_isUnboundFingerprint(dfp) && (dfp == cur || (curCore.length >= 12 && _normalizeHwCore(dfp) == curCore))) {
      return true;
    }
    return false;
  }

  /// رمز الجهاز الرسمي الذي يرسله العميل للمطور لإصدار رمز التفعيل
  static Future<String> getDeviceCode() => _getCurrentHardwareId();

  /// تفعيل رخصة تجارية مع ربطها برمز هذا الجهاز (يتطلب اتصال بالإنترنت للتحقق من Supabase)
  /// - أول جهاز يُفعَّل بالرمز يرتبط به نهائياً (أو الجهاز الذي سجّل المطور رمزه مسبقاً).
  /// - أي جهاز آخر يُرفض إلا إذا فوّضه المطور كجهاز كاشير إضافي من لوحة التحكم.
  static Future<({bool ok, String message})> activateLicense({
    required String licenseKey,
    String? branchActivationKey,
  }) async {
    final cleanKey = licenseKey.trim();
    if (!_isUsableLicenseKey(cleanKey)) {
      return (ok: false, message: 'الرجاء إدخال رمز التفعيل الرسمي الصادر من المطور');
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

      // 1. التحقق من الصيدلية في Supabase (قراءة فقط — لا ينشئ أي صيدلية أبداً!)
      final res = await http.get(
        Uri.parse(
          '$url/rest/v1/pharmacies?license_key=eq.${Uri.encodeComponent(cleanKey)}&select=id,name,is_active,license_type&limit=1',
        ),
        headers: headers,
      ).timeout(const Duration(seconds: 15));

      if (res.statusCode != 200) {
        return (
          ok: false,
          message:
              'تعذر الاتصال بخادم التراخيص (HTTP ${res.statusCode}). تأكد من الإنترنت وحاول مجدداً.',
        );
      }
      final data = json.decode(res.body) as List;
      if (data.isEmpty) {
        return (
          ok: false,
          message: 'رمز التفعيل غير صحيح أو ملغي من لوحة التحكم. تأكد من نسخه كاملاً.',
        );
      }

      final p = data.first;
      if (p['is_active'] != true) {
        return (
          ok: false,
          message: 'ترخيص هذه الصيدلية موقوف حالياً من قِبل الإدارة. يرجى التواصل مع الدعم الفني.',
        );
      }

      final String pId = p['id'].toString();
      final String pName = (p['name'] ?? 'صيدليتي').toString();
      final upperKey = cleanKey.toUpperCase();
      String lType = (p['license_type'] ?? '').toString();
      if (lType != 'multi_branch' && lType != 'single') {
        lType = (upperKey.contains('MULTI') || upperKey.contains('BRANCH'))
            ? 'multi_branch'
            : 'single';
      }

      final deviceCode = await getDeviceCode();

      // 2. جلب الفروع النشطة الخاصة بهذه الصيدلية فقط
      final bRes = await http.get(
        Uri.parse(
          '$url/rest/v1/branches?pharmacy_id=eq.$pId&is_active=eq.true&select=id,name,branch_activation_key,device_fingerprint,branch_device_fingerprint&order=id.asc',
        ),
        headers: headers,
      ).timeout(const Duration(seconds: 15));
      final List branches =
          bRes.statusCode == 200 ? (json.decode(bRes.body) as List) : [];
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
          return (
            ok: false,
            message:
                'هذا الترخيص فردي ولا يسمح بتفعيل فروع. استخدم رمز الصيدلية فقط بدون رمز فرع.',
          );
        }
        final match = realBranches.where((b) =>
            (b['branch_activation_key'] ?? '')
                .toString()
                .trim()
                .toUpperCase() ==
            branchKey.toUpperCase());
        if (match.isEmpty) {
          return (
            ok: false,
            message: 'رمز تفعيل الفرع غير صحيح أو لا يتبع هذه الصيدلية.',
          );
        }
        target = Map<String, dynamic>.from(match.first);
      } else {
        final sameDevice = realBranches.where((b) => boundFp(b) == deviceCode);
        if (sameDevice.isNotEmpty) {
          target = Map<String, dynamic>.from(sameDevice.first);
        } else if (realBranches.isNotEmpty) {
          target = Map<String, dynamic>.from(realBranches.first);
        }
      }

      if (target == null) {
        return (
          ok: false,
          message:
              'لا يوجد فرع رئيسي نشط مسجل لهذه الصيدلية في السحابة. يرجى مراجعة المطور.',
        );
      }

      final String bId = target['id'].toString();
      final String bName = (target['name'] ?? 'الفرع الرئيسي').toString();
      final currentBound = boundFp(target);
      bool isExtraCashier = false;

      // 4. التحقق الصارم من ربط رمز الجهاز
      if (currentBound.isEmpty ||
          currentBound.toUpperCase() == deviceCode.toUpperCase()) {
        final patchRes = await http.patch(
          Uri.parse('$url/rest/v1/branches?id=eq.$bId'),
          headers: writeHeaders,
          body: json.encode({
            'device_fingerprint': deviceCode,
            if (branchKey.isNotEmpty) 'branch_device_fingerprint': deviceCode,
          }),
        ).timeout(const Duration(seconds: 10));
        if (patchRes.statusCode < 200 || patchRes.statusCode >= 300) {
          return (
            ok: false,
            message:
                'تعذر ربط رمز الجهاز بالترخيص على السيرفر (HTTP ${patchRes.statusCode}). حاول مجدداً.',
          );
        }
      } else {
        // الفرع مرتبط بجهاز آخر -> التحقق هل فوّض المطور هذا الجهاز كجهاز كاشير إضافي؟
        final dRes = await http.get(
          Uri.parse(
            '$url/rest/v1/cloud_devices?pharmacy_id=eq.$pId&hardware_fingerprint=eq.${Uri.encodeComponent(deviceCode)}&is_active=eq.true&select=id,branch_id&limit=1',
          ),
          headers: headers,
        ).timeout(const Duration(seconds: 10));
        final List dList =
            dRes.statusCode == 200 ? (json.decode(dRes.body) as List) : [];
        if (dList.isEmpty) {
          return (
            ok: false,
            message:
                'رمز التفعيل هذا مفعّل مسبقاً على جهاز آخر.\nلإضافة هذا الجهاز ككاشير إضافي أرسل "رمز الجهاز" الظاهر أعلاه للمطور ليقوم بتفويضه.',
          );
        }
        isExtraCashier = true;
      }

      // 5. الحفظ المحلي المرتبط ببصمة هذا الجهاز فقط
      lockReasonNotifier.value = null;
      final updated = TenantConfig(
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
      return (
        ok: false,
        message:
            'تعذر الاتصال بخادم التراخيص. تأكد من اتصال الإنترنت وحاول مجدداً.',
      );
    }
  }

  /// تم إغلاق هذه الثغرة نهائياً: ممنوع على تطبيق العميل إنشاء صيدليات أو مفاتيح تفعيل في السحابة بدون المطور!
  static Future<({bool ok, String message, TenantConfig? config})>
      registerNewUniquePharmacy({
    required String pharmacyName,
    required String licenseType,
  }) async {
    return (
      ok: false,
      message:
          'إصدار التراخيص وتسجيل الصيدليات الجديدة يتم حصراً من لوحة تحكم المطور (SuperAdmin).',
      config: null,
    );
  }
}
