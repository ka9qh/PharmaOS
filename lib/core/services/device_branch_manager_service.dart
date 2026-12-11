// خدمة إدارة الأجهزة والفروع ورموز الاقتران والتفعيل - PharmaOS
// تدعم الصيدليات الفردية والشبكات المحلية ومتعددة الفروع مع عزل تام وتوليد رموز فريدة

import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_sync_service.dart';
import 'license_service.dart';
import 'package:http/http.dart' as http;

enum TopologyMode {
  singleDevice,       // جهاز فردي مستقل
  multiDeviceNetwork, // عدة أجهزة كاشير في نفس الصيدلية
  multiBranch,        // صيدلية رئيسية ولها عدة فروع
}

class BranchConfig {
  final String id;
  final String name;
  final String code;
  final String token;
  final DateTime createdAt;

  BranchConfig({
    required this.id,
    required this.name,
    required this.code,
    required this.token,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'code': code,
        'token': token,
        'createdAt': createdAt.toIso8601String(),
      };

  factory BranchConfig.fromJson(Map<String, dynamic> json) => BranchConfig(
        id: json['id'] ?? '',
        name: json['name'] ?? '',
        code: json['code'] ?? '',
        token: json['token'] ?? '',
        createdAt: DateTime.tryParse(json['createdAt'] ?? '') ?? DateTime.now(),
      );
}

class DeviceConfig {
  final String id;
  final String branchId;
  final String name;
  final String token;
  final bool isMainServer;
  final DateTime createdAt;

  DeviceConfig({
    required this.id,
    required this.branchId,
    required this.name,
    required this.token,
    this.isMainServer = false,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'branchId': branchId,
        'name': name,
        'token': token,
        'isMainServer': isMainServer,
        'createdAt': createdAt.toIso8601String(),
      };

  factory DeviceConfig.fromJson(Map<String, dynamic> json) => DeviceConfig(
        id: json['id'] ?? '',
        branchId: json['branchId'] ?? 'main',
        name: json['name'] ?? '',
        token: json['token'] ?? '',
        isMainServer: json['isMainServer'] ?? false,
        createdAt: DateTime.tryParse(json['createdAt'] ?? '') ?? DateTime.now(),
      );
}

class DeviceBranchManagerService {
  static const String _prefTopologyMode = 'pharmacy_topology_mode_v1';
  static const String _prefBranchesList = 'pharmacy_branches_list_v1';
  static const String _prefDevicesList = 'pharmacy_devices_list_v1';
  static const String _prefFirstRunCompleted = 'first_run_onboarding_completed_v1';

  static Future<bool> isFirstRunCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefFirstRunCompleted) ?? false;
  }

  static Future<void> markFirstRunCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefFirstRunCompleted, true);
  }

  static Future<TopologyMode> getTopologyMode() async {
    final prefs = await SharedPreferences.getInstance();
    final str = prefs.getString(_prefTopologyMode) ?? 'singleDevice';
    switch (str) {
      case 'multiDeviceNetwork':
        return TopologyMode.multiDeviceNetwork;
      case 'multiBranch':
        return TopologyMode.multiBranch;
      default:
        return TopologyMode.singleDevice;
    }
  }

  static Future<void> setTopologyMode(TopologyMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefTopologyMode, mode.name);
  }

  static Future<List<BranchConfig>> getBranches() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefBranchesList);
    if (raw == null || raw.isEmpty) {
      // فرع رئيسي افتراضي
      final defaultMain = BranchConfig(
        id: 'main',
        name: 'الفرع الرئيسي',
        code: 'BR-01',
        token: _generateSecureToken('MAIN-BRANCH'),
        createdAt: DateTime.now(),
      );
      return [defaultMain];
    }
    try {
      final List list = jsonDecode(raw);
      return list.map((e) => BranchConfig.fromJson(e)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveBranches(List<BranchConfig> branches) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(branches.map((e) => e.toJson()).toList());
    await prefs.setString(_prefBranchesList, raw);
  }

  static Future<List<DeviceConfig>> getDevices() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefDevicesList);
    if (raw == null || raw.isEmpty) {
      final defaultDev = DeviceConfig(
        id: 'dev-1',
        branchId: 'main',
        name: 'جهاز الإدارة الرئيسي (Server)',
        token: _generateSecureToken('DEV-01'),
        isMainServer: true,
        createdAt: DateTime.now(),
      );
      return [defaultDev];
    }
    try {
      final List list = jsonDecode(raw);
      return list.map((e) => DeviceConfig.fromJson(e)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveDevices(List<DeviceConfig> devices) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(devices.map((e) => e.toJson()).toList());
    await prefs.setString(_prefDevicesList, raw);
  }

  /// إنشاء فرع جديد وتوليد رمز تفعيل واقتران قصير فريد له ورفعه للسحابة
  static Future<BranchConfig> addBranch({required String name, required String code}) async {
    final tenantConfig = await LicenseService.getTenantConfig();
    
    // التحقق الصارم: حظر إنشاء الفروع للتراخيص الفردية
    if (tenantConfig.licenseType != 'multi_branch') {
      throw Exception('عذراً، هذا الترخيص مخصص لصيدلية فردية فقط (جهاز مستقل).\nلا يسمح بإنشاء فروع إضافية إلا بعد الترقية لباقة الفروع المتعددة.');
    }

    final branches = await getBranches();
    final pId = int.tryParse(tenantConfig.pharmacyId) ?? 2;
    
    // توليد رمز تفعيل فرع فريد وقصير وسهل الحفظ
    final shortToken = _generateShortBranchToken(code, pId);

    final newBranch = BranchConfig(
      id: 'br-${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      code: code,
      token: shortToken,
      createdAt: DateTime.now(),
    );
    branches.add(newBranch);
    await saveBranches(branches);

    // مزامنة الفرع الجديد ورمزه فورياً مع Supabase
    try {
      final url = await CloudSyncService.getSupabaseUrl();
      final key = await CloudSyncService.getSupabaseAnonKey();
      await http.post(
        Uri.parse('$url/rest/v1/branches'),
        headers: {
          'apikey': key,
          'Authorization': 'Bearer $key',
          'x-license-key': tenantConfig.licenseKey,
          'Content-Type': 'application/json',
          'Prefer': 'return=minimal',
        },
        body: jsonEncode({
          'pharmacy_id': pId,
          'name': name,
          'branch_activation_key': shortToken,
          'is_active': true,
        }),
      ).timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('Failed to sync branch to cloud: $e');
    }

    return newBranch;
  }

  /// إضافة جهاز جديد وتوليد رمز تفعيل له ومزامنته مع السحابة
  /// الصيدلية الفردية (single) تسمح بعدة أجهزة كاشير داخل نفس الصيدلية/الفرع،
  /// بينما متعددة الفروع (multi_branch) تسمح بعدة فروع وعدة أجهزة لكل فرع.
  static Future<DeviceConfig> addDevice({
    required String branchId,
    required String name,
    bool isMainServer = false,
  }) async {
    final devices = await getDevices();
    final branches = await getBranches();

    String pharmacyId = '2';
    String effectiveBranchId = branchId;
    String effectiveBranchName = 'الفرع الرئيسي';
    try {
      final tenantConfig = await LicenseService.getTenantConfig();
      pharmacyId = tenantConfig.pharmacyId;
      if (tenantConfig.licenseType != 'multi_branch') {
        effectiveBranchId = tenantConfig.branchId.isNotEmpty ? tenantConfig.branchId : '2';
        effectiveBranchName = tenantConfig.branchName;
      } else {
        final matched = branches.where((b) => b.id == branchId).toList();
        if (matched.isNotEmpty) {
          effectiveBranchName = matched.first.name;
        }
      }
    } catch (_) {}

    final newDev = DeviceConfig(
      id: 'dev-${DateTime.now().millisecondsSinceEpoch}',
      branchId: effectiveBranchId,
      name: name,
      token: _generateSecureToken('DEV-${devices.length + 1}', pharmacyId: pharmacyId),
      isMainServer: isMainServer,
      createdAt: DateTime.now(),
    );
    devices.add(newDev);
    await saveDevices(devices);

    // مزامنة الجهاز الجديد فورياً إلى جدول cloud_devices في Supabase
    try {
      final url = await CloudSyncService.getSupabaseUrl();
      final key = await CloudSyncService.getSupabaseAnonKey();
      final tenant = await LicenseService.getTenantConfig();
      final pInt = int.tryParse(pharmacyId) ?? 2;
      final bInt = int.tryParse(effectiveBranchId) ?? 2;
      await http.post(
        Uri.parse('$url/rest/v1/cloud_devices'),
        headers: {
          'apikey': key,
          'Authorization': 'Bearer $key',
          'x-license-key': tenant.licenseKey,
          'Content-Type': 'application/json',
          'Prefer': 'resolution=merge-duplicates,return=minimal',
        },
        body: jsonEncode({
          'pharmacy_id': pInt,
          'branch_id': bInt,
          'branch_name': effectiveBranchName,
          'device_id': newDev.id,
          'device_name': newDev.name,
          'device_role': isMainServer ? 'server' : 'cashier',
          'device_token': newDev.token,
          'is_main_server': isMainServer,
          'is_active': true,
          'last_seen_at': DateTime.now().toIso8601String(),
        }),
      ).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('Device cloud sync note: $e');
    }

    CloudSyncService.scheduleSync(reason: 'device_added');
    return newDev;
  }

  /// مزامنة بيانات الصيدلية الرسمية والفروع وكافة الأجهزة المسجلة مع السحابة
  static Future<void> syncTopologyToCloud({
    required String supabaseUrl,
    required String apiKey,
    required int pharmacyIntId,
    required int branchIntId,
    required String pharmacyName,
    required String branchName,
    required String licenseType,
    required String currentDeviceId,
    String licenseKey = 'PHARMAOS-COMMERCIAL-LIFETIME',
  }) async {
    final headers = {
      'apikey': apiKey,
      'Authorization': 'Bearer $apiKey',
      'x-license-key': licenseKey,
      'Content-Type': 'application/json',
      'Prefer': 'resolution=merge-duplicates,return=minimal',
    };

    try {
      // 1) تحديث اسم الصيدلية ونوع الترخيص في جدول pharmacies
      await http
          .patch(
            Uri.parse('$supabaseUrl/rest/v1/pharmacies?id=eq.$pharmacyIntId'),
            headers: headers,
            body: jsonEncode({
              'name': pharmacyName,
              'license_type': licenseType,
            }),
          )
          .timeout(const Duration(seconds: 8));
    } catch (_) {}

    try {
      // 2) مزامنة الجهاز الحالي وكافة الأجهزة المحلية في جدول cloud_devices
      final devices = await getDevices();
      final branches = await getBranches();
      final branchNameById = {for (final b in branches) b.id: b.name};

      final payload = <Map<String, dynamic>>[
        {
          'pharmacy_id': pharmacyIntId,
          'branch_id': branchIntId,
          'branch_name': branchName,
          'device_id': currentDeviceId,
          'device_name': 'الجهاز الرئيسي ($branchName)',
          'device_role': 'server',
          'is_main_server': true,
          'is_active': true,
          'last_seen_at': DateTime.now().toIso8601String(),
        },
        for (final d in devices)
          if (d.id != currentDeviceId)
            {
              'pharmacy_id': pharmacyIntId,
              'branch_id': int.tryParse(d.branchId) ?? branchIntId,
              'branch_name': branchNameById[d.branchId] ?? branchName,
              'device_id': d.id,
              'device_name': d.name,
              'device_role': d.isMainServer ? 'server' : 'cashier',
              'device_token': d.token,
              'is_main_server': d.isMainServer,
              'is_active': true,
              'last_seen_at': DateTime.now().toIso8601String(),
            },
      ];

      await http
          .post(
            Uri.parse('$supabaseUrl/rest/v1/cloud_devices'),
            headers: headers,
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  /// حذف جهاز
  static Future<void> removeDevice(String deviceId) async {
    final devices = await getDevices();
    devices.removeWhere((d) => d.id == deviceId);
    await saveDevices(devices);
  }

  /// حذف فرع
  static Future<void> removeBranch(String branchId) async {
    final branches = await getBranches();
    branches.removeWhere((b) => b.id == branchId);
    await saveBranches(branches);
  }

  /// توليد رمز تفعيل وقصير ومميز لكل فرع (مثال: BR02-7K4M)
  static String _generateShortBranchToken(String code, int pharmacyId) {
    final cleanCode = code.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toUpperCase();
    final cPrefix = cleanCode.isNotEmpty ? cleanCode : 'BR';
    final random = Random.secure();
    const chars = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
    final part = List.generate(4, (_) => chars[random.nextInt(chars.length)]).join();
    return '$cPrefix-$part';
  }

  /// توليد رمز تفعيل واقتران فريد ومحمي
  static String _generateSecureToken(String prefix, {String? pharmacyId}) {
    final random = Random.secure();
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final part1 = List.generate(4, (_) => chars[random.nextInt(chars.length)]).join();
    final part2 = List.generate(4, (_) => chars[random.nextInt(chars.length)]).join();
    final part3 = List.generate(4, (_) => chars[random.nextInt(chars.length)]).join();
    
    if (pharmacyId != null && pharmacyId.isNotEmpty) {
       String phPrefix = pharmacyId.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toUpperCase();
       if (phPrefix.length > 4) phPrefix = phPrefix.substring(0, 4);
       if (phPrefix.isEmpty) phPrefix = 'PHAR';
       return 'PHOS-$phPrefix-$prefix-$part1-$part2-$part3';
    }
    
    return 'PHOS-$prefix-$part1-$part2-$part3';
  }

  /// توليد كود طلب التفعيل الذكي الذي يحتوي على اسم الصيدلية
  static Future<String> generatePharmacyActivationRequestCode(String pharmacyName, String hardwareId) async {
    final cleanName = pharmacyName.trim().replaceAll(' ', '_');
    return '$cleanName#$hardwareId';
  }
}
