// نموذج بيانات التحديثات التلقائية (مع مدة صلاحية وتحديث تلقائي) - PharmaOS OTA Update Model
import 'dart:convert';

class AppUpdateInfo {
  final String version; // مثال: "1.0.5"
  final int buildNumber; // مثال: 5
  final String releaseDate; // مثال: "2026-12-11"
  final String downloadUrl; // رابط حزمة التحديث المباشر (Supabase Storage أو GitHub)
  final String changelogArabic; // تفاصيل ومميزات الإصدار بالعربية
  final String? changelogEnglish;
  final String? sha256; // للتأكد من سلامة التنزيل
  final bool isMandatory; // هل التحديث إجباري؟
  final bool autoUpdate; // هل يُفعّل التحديث التلقائي عند توفر الإنترنت؟
  final int packageSizeBytes; // حجم ملف التحديث بالبايت
  final DateTime? expiresAt; // تاريخ انتهاء وحذف حزمة التحديث من السحابة تلقائياً

  const AppUpdateInfo({
    required this.version,
    required this.buildNumber,
    required this.releaseDate,
    required this.downloadUrl,
    required this.changelogArabic,
    this.changelogEnglish,
    this.sha256,
    this.isMandatory = false,
    this.autoUpdate = false,
    this.packageSizeBytes = 0,
    this.expiresAt,
  });

  bool get isExpired =>
      expiresAt != null && DateTime.now().isAfter(expiresAt!);

  String get remainingWindowLabel {
    if (expiresAt == null) return '';
    final diff = expiresAt!.difference(DateTime.now());
    if (diff.isNegative) return 'منتهي الصلاحية';
    if (diff.inDays >= 1) return 'متاح لمدة ${diff.inDays} يوم';
    if (diff.inHours >= 1) return 'متاح لمدة ${diff.inHours} ساعة';
    return 'متاح لأقل من ساعة';
  }

  factory AppUpdateInfo.fromMap(Map<String, dynamic> map) {
    final rawChangelog = map['changelog_ar'] ?? map['changelog'];
    String changelog = 'تحسينات عامة وإضافة ميزات جديدة.';
    if (rawChangelog is List) {
      changelog = rawChangelog.map((e) => '• $e').join('\n');
    } else if (rawChangelog != null && rawChangelog.toString().trim().isNotEmpty) {
      changelog = rawChangelog.toString();
    }

    return AppUpdateInfo(
      version: (map['version'] ?? map['latest_version'] ?? '1.0.0').toString(),
      buildNumber: int.tryParse((map['build_number'] ?? map['buildNumber'] ?? 1).toString()) ?? 1,
      releaseDate: (map['release_date'] ?? map['releaseDate'] ?? '').toString(),
      downloadUrl: (map['download_url'] ?? map['downloadUrl'] ?? '').toString(),
      changelogArabic: changelog,
      changelogEnglish: map['changelog_en']?.toString(),
      sha256: map['sha256']?.toString(),
      isMandatory: map['is_mandatory'] == true,
      autoUpdate: map['auto_update'] == true,
      packageSizeBytes:
          int.tryParse((map['package_size_bytes'] ?? map['packageSizeBytes'] ?? 0).toString()) ?? 0,
      expiresAt: map['expires_at'] != null
          ? DateTime.tryParse(map['expires_at'].toString())?.toLocal()
          : null,
    );
  }

  factory AppUpdateInfo.fromJson(String source) =>
      AppUpdateInfo.fromMap(json.decode(source) as Map<String, dynamic>);

  Map<String, dynamic> toMap() {
    return {
      'version': version,
      'build_number': buildNumber,
      'release_date': releaseDate,
      'download_url': downloadUrl,
      'changelog_ar': changelogArabic,
      'changelog_en': changelogEnglish,
      'sha256': sha256,
      'is_mandatory': isMandatory,
      'auto_update': autoUpdate,
      'package_size_bytes': packageSizeBytes,
      if (expiresAt != null) 'expires_at': expiresAt!.toUtc().toIso8601String(),
    };
  }

  String toJson() => json.encode(toMap());
}
