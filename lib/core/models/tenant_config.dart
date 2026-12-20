// نموذج تهيئة وتراخيص الصيدلية وتعدد الفروع - PharmaOS Multi-Tenant
import 'dart:convert';

class TenantConfig {
  final String pharmacyId; // كود الصيدلية الفريد (مثال: PHARM-1001)
  final String pharmacyName; // اسم الصيدلية
  final String licenseKey; // مفتاح الترخيص المشفر
  final String branchId; // كود الفرع (الافتراضي: 'main' أو '1')
  final String branchName; // اسم الفرع (مثال: الفرع الرئيسي)
  final String deviceId; // معرف نقطة البيع / اللابتوب (مثال: POS-01)
  final bool isCloudSyncEnabled; // هل تم تفعيل المزامنة السحابية للفروع؟
  final String cloudServerUrl; // رابط الخادم السحابي المشفر
  final DateTime? licenseExpiry; // تاريخ انتهاء الترخيص (null للرخصة الدائمة)
  final bool isActivated; // هل تم تفعيل النظام برخصة رسمية؟
  
  // حقول SaaS الجديدة
  final String licenseType; // 'single' أو 'multi_branch'
  final String subscriptionType; // 'lifetime' أو 'limited'
  final DateTime? subscriptionEnd; // تاريخ انتهاء الاشتراك
  final bool pausedByAdmin; // هل تم إيقاف الصيدلية من قبل الإدارة؟

  bool get canCreateBranches => licenseType == 'multi_branch';
  bool get isSinglePharmacy => licenseType == 'single';

  const TenantConfig({
    this.pharmacyId = '0',
    this.pharmacyName = 'غير مفعل',
    this.licenseKey = '',
    this.branchId = '0',
    this.branchName = 'الفرع الرئيسي',
    this.deviceId = '',
    this.isCloudSyncEnabled = true,
    this.cloudServerUrl = '',
    this.licenseExpiry,
    this.isActivated = false,
    this.licenseType = 'single',
    this.subscriptionType = 'lifetime',
    this.subscriptionEnd,
    this.pausedByAdmin = false,
  });

  TenantConfig copyWith({
    String? pharmacyId,
    String? pharmacyName,
    String? licenseKey,
    String? branchId,
    String? branchName,
    String? deviceId,
    bool? isCloudSyncEnabled,
    String? cloudServerUrl,
    DateTime? licenseExpiry,
    bool? isActivated,
    String? licenseType,
    String? subscriptionType,
    DateTime? subscriptionEnd,
    bool? pausedByAdmin,
  }) {
    return TenantConfig(
      pharmacyId: pharmacyId ?? this.pharmacyId,
      pharmacyName: pharmacyName ?? this.pharmacyName,
      licenseKey: licenseKey ?? this.licenseKey,
      branchId: branchId ?? this.branchId,
      branchName: branchName ?? this.branchName,
      deviceId: deviceId ?? this.deviceId,
      isCloudSyncEnabled: isCloudSyncEnabled ?? this.isCloudSyncEnabled,
      cloudServerUrl: cloudServerUrl ?? this.cloudServerUrl,
      licenseExpiry: licenseExpiry ?? this.licenseExpiry,
      isActivated: isActivated ?? this.isActivated,
      licenseType: licenseType ?? this.licenseType,
      subscriptionType: subscriptionType ?? this.subscriptionType,
      subscriptionEnd: subscriptionEnd ?? this.subscriptionEnd,
      pausedByAdmin: pausedByAdmin ?? this.pausedByAdmin,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'pharmacyId': pharmacyId,
      'pharmacyName': pharmacyName,
      'licenseKey': licenseKey,
      'branchId': branchId,
      'branchName': branchName,
      'deviceId': deviceId,
      'isCloudSyncEnabled': isCloudSyncEnabled,
      'cloudServerUrl': cloudServerUrl,
      'licenseExpiry': licenseExpiry?.toIso8601String(),
      'isActivated': isActivated,
      'licenseType': licenseType,
      'subscriptionType': subscriptionType,
      'subscriptionEnd': subscriptionEnd?.toIso8601String(),
      'pausedByAdmin': pausedByAdmin,
    };
  }

  factory TenantConfig.fromMap(Map<String, dynamic> map) {
    final rawKey = (map['licenseKey'] ?? '').toString().trim();
    return TenantConfig(
      pharmacyId: (map['pharmacyId'] != null && map['pharmacyId'].toString().trim().isNotEmpty && map['pharmacyId'] != 'PHARM-LOCAL-01')
          ? map['pharmacyId'].toString()
          : '0',
      pharmacyName: (map['pharmacyName'] ?? 'غير مفعل').toString(),
      licenseKey: rawKey,
      branchId: (map['branchId'] != null && map['branchId'].toString().trim().isNotEmpty && map['branchId'] != 'main')
          ? map['branchId'].toString()
          : '0',
      branchName: (map['branchName'] ?? 'الفرع الرئيسي').toString(),
      deviceId: (map['deviceId'] ?? '').toString(),
      isCloudSyncEnabled: map['isCloudSyncEnabled'] ?? true,
      cloudServerUrl: (map['cloudServerUrl'] ?? '').toString(),
      licenseExpiry: map['licenseExpiry'] != null ? DateTime.tryParse(map['licenseExpiry'].toString()) : null,
      isActivated: map['isActivated'] == true && rawKey.isNotEmpty,
      licenseType: (map['licenseType'] ?? 'single').toString(),
      subscriptionType: (map['subscriptionType'] ?? 'lifetime').toString(),
      subscriptionEnd: map['subscriptionEnd'] != null ? DateTime.tryParse(map['subscriptionEnd'].toString()) : null,
      pausedByAdmin: map['pausedByAdmin'] == true,
    );
  }

  String toJson() => json.encode(toMap());

  factory TenantConfig.fromJson(String source) => TenantConfig.fromMap(json.decode(source));
}
