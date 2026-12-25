// خدمة النسخ الاحتياطي السحابي المعزول على Supabase + الاستعادة برمز التفعيل + المزامنة الخلفية في ويندوز - PharmaOS
//
// الضمانات الأساسية:
// 1. عزل 100% لكل صيدلية وفرع:
//      backups/pharmacy_<pharmacyId>/branch_<branchId>/latest_backup.pharmaos_backup
//    مع إرسال x-license-key في كل طلب (مفروض بـ RLS في Supabase).
// 2. نسخة واحدة شاملة فقط في Supabase لكل صيدلية/فرع (x-upsert: true) لمنع امتلاء المساحة أبداً.
// 3. عند انقطاع الإنترنت: الاحتفاظ بأحدث نسخة أوفلاين واحدة فقط وحذف الأقدم + كتابة pending_cloud_backup.json
//    وتسجيل مهمة خلفية صامتة في Windows Task Scheduler لرفعها تلقائياً فور عودة الإنترنت حتى والنظام مغلق.
// 4. الاستعادة السحابية عند تفعيل جهاز جديد بنفس رمز التفعيل (بدون أي خلط بين الصيدليات أو الفروع).

import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../constants/db_constants.dart';
import '../database/app_database.dart';
import '../di/service_locator.dart';
import '../models/tenant_config.dart';
import 'cloud_sync_service.dart';
import 'compact_backup_builder.dart';
import 'license_service.dart';

class CloudBackupMetadata {
  final String id;
  final int pharmacyId;
  final int branchId;
  final String branchName;
  final String fileName;
  final String fileSize;
  final int fileSizeBytes;
  final String storageObjectPath;
  final String? fileHash;
  final String? deviceCode;
  final String? notes;
  final DateTime updatedAt;

  const CloudBackupMetadata({
    required this.id,
    required this.pharmacyId,
    required this.branchId,
    required this.branchName,
    required this.fileName,
    required this.fileSize,
    required this.fileSizeBytes,
    required this.storageObjectPath,
    this.fileHash,
    this.deviceCode,
    this.notes,
    required this.updatedAt,
  });

  factory CloudBackupMetadata.fromJson(Map<String, dynamic> j) {
    final pId = (j['pharmacy_id'] as num?)?.toInt() ?? 0;
    final bId = (j['branch_id'] as num?)?.toInt() ?? 0;
    final rawPath = (j['storage_object_path'] as String?)?.trim();
    final effectivePath = (rawPath != null && rawPath.isNotEmpty)
        ? rawPath
        : SupabaseCloudBackupService.buildIsolatedObjectPath(
            pharmacyId: pId,
            branchId: bId,
          );
    final rawDate = (j['updated_at'] ?? j['created_at'])?.toString() ?? '';
    return CloudBackupMetadata(
      id: (j['id'] ?? '').toString(),
      pharmacyId: pId,
      branchId: bId,
      branchName: (j['branch_name'] as String?)?.trim().isNotEmpty == true
          ? (j['branch_name'] as String).trim()
          : (bId > 0 ? 'فرع #$bId' : 'الفرع الرئيسي'),
      fileName: (j['file_name'] ?? 'latest_backup.pharmaos_backup').toString(),
      fileSize: (j['file_size'] ?? '').toString(),
      fileSizeBytes: (j['file_size_bytes'] as num?)?.toInt() ?? 0,
      storageObjectPath: effectivePath,
      fileHash: j['file_hash']?.toString(),
      deviceCode: j['device_code']?.toString(),
      notes: j['notes']?.toString(),
      updatedAt: DateTime.tryParse(rawDate)?.toLocal() ?? DateTime.now(),
    );
  }
}

class CloudBackupUploadResult {
  final bool success;
  final String message;
  final String? storageObjectPath;
  final int statusCode;

  const CloudBackupUploadResult({
    required this.success,
    required this.message,
    this.storageObjectPath,
    this.statusCode = 0,
  });
}

class CloudBackupRestoreResult {
  final bool success;
  final String message;
  final int preservedCatalogCount;

  const CloudBackupRestoreResult({
    required this.success,
    required this.message,
    this.preservedCatalogCount = 0,
  });
}

class SupabaseCloudBackupService {
  static const String bucketName = 'backups';
  static const String pendingManifestFileName = 'pending_cloud_backup.json';
  static const String bgScriptFileName = 'pharmaos_bg_backup_sync.ps1';
  static const String bgVbsLauncherFileName = 'pharmaos_bg_backup_sync.vbs';
  static const String windowsTaskName = 'PharmaOS_CloudBackup_AutoSync';

  /// عدد النسخ الدوّارة المحفوظة في Supabase Storage لكل فرع معزول (آخر 3 أيام)
  static const int rollingCloudKeepCount = 3;

  /// مسار معزول 100% لكل صيدلية ولكل فرع داخل حاوية `backups` (النسخة الأخيرة)
  static String buildIsolatedObjectPath({
    required int pharmacyId,
    required int branchId,
  }) {
    if (pharmacyId <= 0) {
      throw ArgumentError('pharmacyId must be > 0 to guarantee tenant isolation');
    }
    final safeBranch = branchId > 0 ? branchId : 0;
    return 'pharmacy_$pharmacyId/branch_$safeBranch/latest_backup.pharmaos_backup';
  }

  /// مسار النسخ الدوّارة (آخر 14 نسخة بتاريخ ووقت) لكل فرع معزول
  static String buildRollingObjectPath({
    required int pharmacyId,
    required int branchId,
    DateTime? timestamp,
  }) {
    if (pharmacyId <= 0) {
      throw ArgumentError('pharmacyId must be > 0 to guarantee tenant isolation');
    }
    final safeBranch = branchId > 0 ? branchId : 0;
    final dt = timestamp ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp = '${dt.year}-${two(dt.month)}-${two(dt.day)}_${two(dt.hour)}${two(dt.minute)}';
    return 'pharmacy_$pharmacyId/branch_$safeBranch/backup_$stamp.pharmaos_backup';
  }

  /// التحقق من أن أي مسار ملف سحابي ينتمي فعلاً لهذه الصيدلية فقط (حماية مزدوجة من العميل + RLS)
  static bool doesObjectPathBelongToPharmacy(String objectPath, int pharmacyId) {
    if (pharmacyId <= 0) return false;
    final clean = objectPath.trim().replaceAll('\\', '/');
    if (clean.contains('..')) return false;
    return clean.startsWith('pharmacy_$pharmacyId/') || clean.startsWith('$pharmacyId/');
  }

  static Future<Directory> _supportDir() async {
    return getApplicationSupportDirectory();
  }

  /// رفع أحدث نسخة احتياطية إلى Supabase مع الاستبدال الفوري للسابقة (نسخة واحدة فقط لكل صيدلية/فرع)
  static Future<CloudBackupUploadResult> uploadLatestBackup({
    required File backupFile,
    required String triggerReason,
    TenantConfig? tenantOverride,
    String? supabaseUrlOverride,
    String? supabaseKeyOverride,
    http.Client? httpClient,
  }) async {
    if (!await backupFile.exists()) {
      return const CloudBackupUploadResult(
        success: false,
        message: 'ملف النسخة الاحتياطية غير موجود على القرص.',
      );
    }

    final config = tenantOverride ?? await LicenseService.getTenantConfig();
    final pharmacyId = int.tryParse(config.pharmacyId.trim()) ?? 0;
    final branchId = int.tryParse(config.branchId.trim()) ?? 0;
    final licenseKey = config.licenseKey.trim();

    if (pharmacyId <= 0 || licenseKey.isEmpty) {
      return const CloudBackupUploadResult(
        success: false,
        message: 'النظام غير مفعّل برمز تفعيل صالح — تم رفض الرفع السحابي لحماية عزل الصيدليات.',
      );
    }

    final url = (supabaseUrlOverride ?? await CloudSyncService.getSupabaseUrl()).trim();
    final key = (supabaseKeyOverride ?? await CloudSyncService.getSupabaseAnonKey()).trim();
    if (url.isEmpty || key.isEmpty) {
      return const CloudBackupUploadResult(
        success: false,
        message: 'إعدادات الاتصال السحابي غير مكتملة.',
      );
    }

    final objectPath = buildIsolatedObjectPath(pharmacyId: pharmacyId, branchId: branchId);
    final rollingObjectPath = buildRollingObjectPath(pharmacyId: pharmacyId, branchId: branchId);
    final metrics = await CompactBackupBuilder.inspectBackupFile(backupFile);
    if (!metrics.integrityOk) {
      return const CloudBackupUploadResult(
        success: false,
        message: 'فشل فحص سلامة ملف النسخة (PRAGMA integrity_check) — تم إلغاء الرفع السحابي.',
      );
    }

    final bytes = await backupFile.readAsBytes();
    final fileSize = bytes.length;
    final fileHash = md5.convert(bytes).toString();
    final sizeStr = fileSize >= 1024 * 1024
        ? '${(fileSize / (1024 * 1024)).toStringAsFixed(2)} MB'
        : '${(fileSize / 1024).toStringAsFixed(1)} KB';

    final authHeaders = {
      'apikey': key,
      'Authorization': 'Bearer $key',
      'x-license-key': licenseKey,
    };

    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;
    try {
      // 0. حارس الأمان السحابي: منع استبدال نسخة سحابية غنية بالبيانات بنسخة فارغة (0 فواتير و0 جرد و0 ديون)
      if (metrics.isMeaningfullyEmpty) {
        try {
          final existingHistRes = await client
              .get(
                Uri.parse(
                  '$url/rest/v1/cloud_backups_history?pharmacy_id=eq.$pharmacyId&select=file_size_bytes,notes&order=updated_at.desc&limit=1',
                ),
                headers: authHeaders,
              )
              .timeout(const Duration(seconds: 6));
          if (existingHistRes.statusCode == 200) {
            final list = jsonDecode(existingHistRes.body);
            if (list is List && list.isNotEmpty) {
              final prev = list.first as Map<String, dynamic>;
              final prevNotes = (prev['notes'] ?? '').toString();
              final prevBytes = (prev['file_size_bytes'] as num?)?.toInt() ?? 0;
              final prevHadData = prevBytes > 110000 ||
                  (prevNotes.contains('مشتريات:') && !prevNotes.contains('مشتريات: 0')) ||
                  (prevNotes.contains('مبيعات:') && !prevNotes.contains('مبيعات: 0')) ||
                  (prevNotes.contains('جرد:') && !prevNotes.contains('جرد: 0'));
              if (prevHadData) {
                return CloudBackupUploadResult(
                  success: false,
                  storageObjectPath: objectPath,
                  message:
                      '🛡️ حارس الأمان السحابي: تم رفض رفع نسخة فارغة فوق نسخة سحابية سابقة تحتوي بيانات حقيقية.',
                );
              }
            }
          }
        } catch (_) {}
      }

      // 1. رفع النسخة الدوّارة المؤرّخة (آخر 3 أيام دوّارة لكل فرع معزول)
      final rollingUri = Uri.parse('$url/storage/v1/object/$bucketName/$rollingObjectPath');
      await client
          .post(
            rollingUri,
            headers: {
              ...authHeaders,
              'x-upsert': 'true',
              'Content-Type': 'application/octet-stream',
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 45));

      // 1.5 تحديث مؤشر latest_backup.pharmaos_backup للتوافق العكسي مع الاستعادة السريعة
      final storageUri = Uri.parse('$url/storage/v1/object/$bucketName/$objectPath');
      final storageRes = await client
          .post(
            storageUri,
            headers: {
              ...authHeaders,
              'x-upsert': 'true',
              'Content-Type': 'application/octet-stream',
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 45));

      // 1.6 الاحتفاظ بآخر 3 نسخ (3 أيام) دوّارة فقط داخل مجلد الفرع في Supabase Storage وحذف الأقدم تلقائياً
      try {
        final safeBranch = branchId > 0 ? branchId : 0;
        final folderPrefix = 'pharmacy_$pharmacyId/branch_$safeBranch';
        final listRes = await client
            .post(
              Uri.parse('$url/storage/v1/object/list/$bucketName'),
              headers: {...authHeaders, 'Content-Type': 'application/json'},
              body: jsonEncode({'prefix': folderPrefix, 'limit': 100, 'offset': 0}),
            )
            .timeout(const Duration(seconds: 8));
        if (listRes.statusCode == 200) {
          final objs = (jsonDecode(listRes.body) as List)
              .whereType<Map<String, dynamic>>()
              .where((o) => (o['name'] ?? '').toString().startsWith('backup_'))
              .toList()
            ..sort((a, b) => (b['name'] ?? '').toString().compareTo((a['name'] ?? '').toString()));
          if (objs.length > rollingCloudKeepCount) {
            for (final oldObj in objs.sublist(rollingCloudKeepCount)) {
              final oldName = oldObj['name'].toString();
              await client
                  .delete(
                    Uri.parse('$url/storage/v1/object/$bucketName/$folderPrefix/$oldName'),
                    headers: authHeaders,
                  )
                  .timeout(const Duration(seconds: 6));
            }
          }
        }
      } catch (_) {}

      if (storageRes.statusCode < 200 || storageRes.statusCode >= 300) {
        debugPrint(
          '⚠️ Supabase backup storage upload failed (${storageRes.statusCode}): ${storageRes.body}',
        );
        return CloudBackupUploadResult(
          success: false,
          statusCode: storageRes.statusCode,
          storageObjectPath: objectPath,
          message: 'تعذر رفع ملف النسخة إلى Supabase Storage (HTTP ${storageRes.statusCode}).',
        );
      }

      // 2. حذف السجل القديم لهذا الفرع فقط واستبداله بأحدث سجل واحد في cloud_backups_history
      try {
        final deleteQuery = branchId > 0
            ? 'pharmacy_id=eq.$pharmacyId&branch_id=eq.$branchId'
            : 'pharmacy_id=eq.$pharmacyId&branch_id=is.null';
        await client
            .delete(
              Uri.parse('$url/rest/v1/cloud_backups_history?$deleteQuery'),
              headers: authHeaders,
            )
            .timeout(const Duration(seconds: 8));

        final deviceCode = await LicenseService.getDeviceCode();
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final payload = <String, dynamic>{
          'pharmacy_id': pharmacyId,
          'branch_id': branchId > 0 ? branchId : null,
          'branch_name': config.branchName.trim().isNotEmpty
              ? config.branchName.trim()
              : (branchId > 0 ? 'فرع #$branchId' : 'الفرع الرئيسي'),
          'file_name': p.basename(backupFile.path),
          'file_size': sizeStr,
          'file_size_bytes': fileSize,
          'file_hash': fileHash,
          'storage_object_path': objectPath,
          'device_code': deviceCode,
          'backup_type': 'compact_gzip',
          'status': 'completed',
          'notes': '$triggerReason | ${metrics.toSummaryLine()}',
          'updated_at': nowIso,
        };

        final histRes = await client
            .post(
              Uri.parse('$url/rest/v1/cloud_backups_history'),
              headers: {
                ...authHeaders,
                'Content-Type': 'application/json',
                'Prefer': 'return=minimal',
              },
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 8));

        // توافق عكسي إذا لم تُضاف الأعمدة الجديدة في قاعدة بيانات قديمة
        if (histRes.statusCode == 400) {
          await client
              .post(
                Uri.parse('$url/rest/v1/cloud_backups_history'),
                headers: {
                  ...authHeaders,
                  'Content-Type': 'application/json',
                  'Prefer': 'return=minimal',
                },
                body: jsonEncode({
                  'pharmacy_id': pharmacyId,
                  'branch_id': branchId > 0 ? branchId : null,
                  'file_name': p.basename(backupFile.path),
                  'file_size': sizeStr,
                  'backup_type': 'compact_gzip',
                  'status': 'completed',
                  'notes': triggerReason,
                }),
              )
              .timeout(const Duration(seconds: 8));
        }
      } catch (e) {
        debugPrint('⚠️ cloud_backups_history metadata update note: $e');
      }

      // مسح قائمة الانتظار بعد الرفع الناجح
      await clearPendingBackupManifest();

      return CloudBackupUploadResult(
        success: true,
        statusCode: storageRes.statusCode,
        storageObjectPath: objectPath,
        message: 'تم رفع أحدث نسخة احتياطية ($sizeStr) واستبدال السابقة في Supabase بنجاح ✓',
      );
    } catch (e) {
      return CloudBackupUploadResult(
        success: false,
        storageObjectPath: objectPath,
        message: 'تعذر الاتصال بـ Supabase حالياً: $e',
      );
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// جلب النسخ السحابية المتاحة لهذه الصيدلية حصراً (معزولة 100% برمز التفعيل)
  static Future<List<CloudBackupMetadata>> listAvailableCloudBackups({
    TenantConfig? tenantOverride,
    String? supabaseUrlOverride,
    String? supabaseKeyOverride,
    http.Client? httpClient,
  }) async {
    final config = tenantOverride ?? await LicenseService.getTenantConfig();
    final pharmacyId = int.tryParse(config.pharmacyId.trim()) ?? 0;
    final licenseKey = config.licenseKey.trim();
    if (pharmacyId <= 0 || licenseKey.isEmpty) return const [];

    final url = (supabaseUrlOverride ?? await CloudSyncService.getSupabaseUrl()).trim();
    final key = (supabaseKeyOverride ?? await CloudSyncService.getSupabaseAnonKey()).trim();
    if (url.isEmpty || key.isEmpty) return const [];

    final authHeaders = {
      'apikey': key,
      'Authorization': 'Bearer $key',
      'x-license-key': licenseKey,
    };

    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;
    try {
      final res = await client
          .get(
            Uri.parse(
              '$url/rest/v1/cloud_backups_history?pharmacy_id=eq.$pharmacyId&order=created_at.desc',
            ),
            headers: authHeaders,
          )
          .timeout(const Duration(seconds: 10));

      final results = <CloudBackupMetadata>[];
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              final meta = CloudBackupMetadata.fromJson(item);
              if (meta.pharmacyId == pharmacyId &&
                  doesObjectPathBelongToPharmacy(meta.storageObjectPath, pharmacyId)) {
                results.add(meta);
              }
            }
          }
        }
      }

      // تحقق فعلي من وجود ملف النسخة في Storage قبل عرضه للمستخدم للاستعادة
      final verified = <CloudBackupMetadata>[];
      for (final meta in results) {
        try {
          final head = await client
              .head(
                Uri.parse('$url/storage/v1/object/$bucketName/${meta.storageObjectPath}'),
                headers: authHeaders,
              )
              .timeout(const Duration(seconds: 6));
          if (head.statusCode == 200) {
            verified.add(meta);
          }
        } catch (_) {}
      }

      // اكتشاف جميع النسخ الدوّارة (آخر 14 نسخة) والمسار القديم (<id>/...) في Supabase Storage لهذا الفرع
      final branchId = int.tryParse(config.branchId.trim()) ?? 0;
      final safeBranch = branchId > 0 ? branchId : 0;
      final seenObjPaths = verified.map((m) => m.storageObjectPath).toSet();
      for (final folderPrefix in ['pharmacy_$pharmacyId/branch_$safeBranch', '$pharmacyId']) {
        try {
          final listRes = await client
              .post(
                Uri.parse('$url/storage/v1/object/list/$bucketName'),
                headers: {...authHeaders, 'Content-Type': 'application/json'},
                body: jsonEncode({'prefix': folderPrefix, 'limit': 30, 'offset': 0}),
              )
              .timeout(const Duration(seconds: 8));
          if (listRes.statusCode == 200) {
            final objs = (jsonDecode(listRes.body) as List).whereType<Map<String, dynamic>>();
            for (final o in objs) {
              final nm = (o['name'] ?? '').toString();
              if (nm.isEmpty || o['id'] == null) continue;
              final fullPath = '$folderPrefix/$nm';
              if (!doesObjectPathBelongToPharmacy(fullPath, pharmacyId)) continue;
              if (!seenObjPaths.add(fullPath)) continue;
              final metaMap = (o['metadata'] is Map) ? Map<String, dynamic>.from(o['metadata']) : const <String, dynamic>{};
              final len = (metaMap['size'] as num?)?.toInt() ?? 0;
              final sizeStr = len >= 1024 * 1024
                  ? '${(len / (1024 * 1024)).toStringAsFixed(2)} MB'
                  : '${(len / 1024).toStringAsFixed(1)} KB';
              final upd = DateTime.tryParse((o['updated_at'] ?? o['created_at'] ?? '').toString())?.toLocal() ??
                  DateTime.now();
              verified.add(
                CloudBackupMetadata(
                  id: 'storage-$fullPath',
                  pharmacyId: pharmacyId,
                  branchId: safeBranch,
                  branchName: config.branchName.trim().isNotEmpty ? config.branchName.trim() : 'الفرع الرئيسي',
                  fileName: nm,
                  fileSize: sizeStr,
                  fileSizeBytes: len,
                  storageObjectPath: fullPath,
                  notes: 'نسخة سحابية دوّارة (Supabase Storage)',
                  updatedAt: upd,
                ),
              );
            }
          }
        } catch (_) {}
      }

      verified.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return verified;
    } catch (e) {
      debugPrint('⚠️ listAvailableCloudBackups error: $e');
      return const [];
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// تحميل واستعادة النسخة الاحتياطية السحابية الخاصة بهذه الصيدلية/الفرع بأمان تام
  static Future<CloudBackupRestoreResult> downloadAndRestoreCloudBackup({
    required CloudBackupMetadata meta,
    TenantConfig? tenantOverride,
    String? supabaseUrlOverride,
    String? supabaseKeyOverride,
    File? targetDbOverride,
    bool closeActiveDriftDb = true,
    http.Client? httpClient,
  }) async {
    final config = tenantOverride ?? await LicenseService.getTenantConfig();
    final pharmacyId = int.tryParse(config.pharmacyId.trim()) ?? 0;
    final licenseKey = config.licenseKey.trim();

    if (pharmacyId <= 0 || licenseKey.isEmpty) {
      return const CloudBackupRestoreResult(
        success: false,
        message: 'لا يمكن الاستعادة السحابية قبل تفعيل الصيدلية برمز صالح.',
      );
    }
    if (meta.pharmacyId != pharmacyId ||
        !doesObjectPathBelongToPharmacy(meta.storageObjectPath, pharmacyId)) {
      return const CloudBackupRestoreResult(
        success: false,
        message: 'مرفوض أمنياً: هذه النسخة لا تنتمي لصيدليتك المفعّلة!',
      );
    }

    final url = (supabaseUrlOverride ?? await CloudSyncService.getSupabaseUrl()).trim();
    final key = (supabaseKeyOverride ?? await CloudSyncService.getSupabaseAnonKey()).trim();
    final authHeaders = {
      'apikey': key,
      'Authorization': 'Bearer $key',
      'x-license-key': licenseKey,
    };

    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;
    File? tmpDownloaded;
    try {
      final res = await client
          .get(
            Uri.parse('$url/storage/v1/object/$bucketName/${meta.storageObjectPath}'),
            headers: authHeaders,
          )
          .timeout(const Duration(seconds: 60));

      if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
        return CloudBackupRestoreResult(
          success: false,
          message: 'تعذر تحميل ملف النسخة من Supabase (HTTP ${res.statusCode}).',
        );
      }

      if (meta.fileHash != null && meta.fileHash!.trim().isNotEmpty) {
        final actualHash = md5.convert(res.bodyBytes).toString();
        if (actualHash != meta.fileHash!.trim()) {
          return const CloudBackupRestoreResult(
            success: false,
            message: 'تالف أثناء التحميل: بصمة الملف لا تطابق السجل السحابي. يرجى المحاولة مرة أخرى.',
          );
        }
      }

      tmpDownloaded = File(
        p.join(
          Directory.systemTemp.path,
          'pharmaos_cloud_restore_${DateTime.now().microsecondsSinceEpoch}.pharmaos_backup',
        ),
      );
      await tmpDownloaded.writeAsBytes(res.bodyBytes, flush: true);

      final File targetDbFile;
      if (targetDbOverride != null) {
        targetDbFile = targetDbOverride;
      } else {
        final supportDir = await _supportDir();
        targetDbFile = File(p.join(supportDir.path, DbConstants.databaseFileName));
      }

      if (closeActiveDriftDb && sl.isRegistered<AppDatabase>()) {
        await sl<AppDatabase>().close();
      }

      final restoreInfo = await CompactBackupBuilder.restoreBackupFileSafely(
        backupFile: tmpDownloaded,
        targetDbFile: targetDbFile,
        preserveMasterCatalog: true,
      );

      if (!restoreInfo.success) {
        return CloudBackupRestoreResult(
          success: false,
          message: restoreInfo.message,
        );
      }

      return CloudBackupRestoreResult(
        success: true,
        preservedCatalogCount: restoreInfo.preservedCatalogCount,
        message: 'تمت استعادة النسخة السحابية (${meta.branchName}) بنجاح 100% ✓',
      );
    } catch (e) {
      return CloudBackupRestoreResult(
        success: false,
        message: 'خطأ أثناء الاستعادة السحابية: $e',
      );
    } finally {
      if (ownsClient) client.close();
      try {
        if (tmpDownloaded != null && await tmpDownloaded.exists()) {
          await tmpDownloaded.delete();
        }
      } catch (_) {}
    }
  }

  /// حفظ بيانات أحدث نسخة أوفلاين بانتظار الرفع السحابي التلقائي فور عودة الإنترنت (حتى والنظام مغلق)
  static Future<void> writePendingBackupManifest({
    required File backupFile,
    required String triggerReason,
    bool needSupabase = true,
    bool needTelegram = true,
    TenantConfig? tenantOverride,
    Directory? supportDirOverride,
  }) async {
    try {
      final config = tenantOverride ?? await LicenseService.getTenantConfig();
      final pharmacyId = int.tryParse(config.pharmacyId.trim()) ?? 0;
      final branchId = int.tryParse(config.branchId.trim()) ?? 0;
      if (pharmacyId <= 0 || config.licenseKey.trim().isEmpty) return;

      final supportDir = supportDirOverride ?? await _supportDir();
      if (!await supportDir.exists()) {
        await supportDir.create(recursive: true);
      }

      // سياسة النسخ الدوّارة المحلية (آخر 14 نسخة بتاريخ ووقت — عدم حذف النسخ التاريخية!)
      await CompactBackupBuilder.pruneRollingBackupsInDirectory(
        backupFile.parent,
        keepFile: backupFile,
        maxKeep: CompactBackupBuilder.defaultRollingKeepCount,
      );

      final bytes = await backupFile.readAsBytes();
      final fileHash = md5.convert(bytes).toString();
      final url = await CloudSyncService.getSupabaseUrl();
      final key = await CloudSyncService.getSupabaseAnonKey();
      final deviceCode = await LicenseService.getDeviceCode();
      final objectPath = buildIsolatedObjectPath(pharmacyId: pharmacyId, branchId: branchId);

      final manifest = <String, dynamic>{
        'pharmacy_id': pharmacyId,
        'branch_id': branchId,
        'branch_name': config.branchName.trim().isNotEmpty ? config.branchName.trim() : 'الفرع الرئيسي',
        'license_key': config.licenseKey.trim(),
        'supabase_url': url.trim(),
        'supabase_key': key.trim(),
        'bucket': bucketName,
        'storage_object_path': objectPath,
        'backup_file_path': backupFile.path,
        'backup_dir_path': backupFile.parent.path,
        'file_name': p.basename(backupFile.path),
        'file_hash': fileHash,
        'file_size_bytes': bytes.length,
        'device_code': deviceCode,
        'trigger_reason': triggerReason,
        'need_supabase': needSupabase,
        'need_telegram': needTelegram,
        'queued_at': DateTime.now().toUtc().toIso8601String(),
      };

      final manifestFile = File(p.join(supportDir.path, pendingManifestFileName));
      await manifestFile.writeAsString(jsonEncode(manifest), flush: true);

      // ضمان تثبيت مهمة الرفع الخلفية في ويندوز حتى تُرفع النسخة تلقائياً بمجرد عودة النت ولو أغلق المستخدم النظام
      if (Platform.isWindows && supportDirOverride == null) {
        await ensureWindowsBackgroundUploaderInstalled();
      }
    } catch (e) {
      debugPrint('⚠️ writePendingBackupManifest note: $e');
    }
  }

  /// مسح ملف الانتظار بعد اكتمال الرفع إلى Supabase
  static Future<void> clearPendingBackupManifest({Directory? supportDirOverride}) async {
    try {
      final supportDir = supportDirOverride ?? await _supportDir();
      final manifestFile = File(p.join(supportDir.path, pendingManifestFileName));
      if (await manifestFile.exists()) {
        await manifestFile.delete();
      }
    } catch (_) {}
  }

  /// التحقق هل هناك نسخة أوفلاين بانتظار الرفع السحابي
  static Future<Map<String, dynamic>?> readPendingBackupManifest({Directory? supportDirOverride}) async {
    try {
      final supportDir = supportDirOverride ?? await _supportDir();
      final manifestFile = File(p.join(supportDir.path, pendingManifestFileName));
      if (!await manifestFile.exists()) return null;
      final decoded = jsonDecode(await manifestFile.readAsString());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// تثبيت/تحديث مهمة خلفية خفيفة وصامتة في Windows Task Scheduler لرفع آخر نسخة أوفلاين فور عودة الإنترنت حتى والنظام مغلق
  static Future<bool> ensureWindowsBackgroundUploaderInstalled() async {
    if (!Platform.isWindows) return false;
    try {
      final supportDir = await _supportDir();
      if (!await supportDir.exists()) {
        await supportDir.create(recursive: true);
      }

      final ps1Path = p.join(supportDir.path, bgScriptFileName);
      final vbsPath = p.join(supportDir.path, bgVbsLauncherFileName);
      final manifestPath = p.join(supportDir.path, pendingManifestFileName);

      // سكريبت PowerShell فائق الخفة: يخرج في <10ms إذا لم توجد نسخة معلّقة
      final psScript = '''
\$ErrorActionPreference = 'SilentlyContinue'
\$manifestPath = '${manifestPath.replaceAll("'", "''")}'
if (-not (Test-Path \$manifestPath)) { exit 0 }

try {
  \$m = Get-Content -Path \$manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
} catch { exit 0 }

if (-not \$m -or -not \$m.supabase_url -or -not \$m.license_key) { exit 0 }

# البحث عن أحدث ملف أوفلاين واحد فقط (والاحتفاظ بآخر 14 نسخة محلية دوّارة بدون حذف النسخ التاريخية)
\$targetFile = \$null
if (\$m.backup_dir_path -and (Test-Path \$m.backup_dir_path)) {
  \$allBackups = Get-ChildItem -Path \$m.backup_dir_path -Filter '*.pharmaos_backup' -File | Sort-Object LastWriteTime -Descending
  if (\$allBackups.Count -gt 0) {
    \$targetFile = \$allBackups[0]
    for (\$i = 14; \$i -lt \$allBackups.Count; \$i++) {
      Remove-Item -Path \$allBackups[\$i].FullName -Force -ErrorAction SilentlyContinue
    }
  }
}
if (-not \$targetFile -and \$m.backup_file_path -and (Test-Path \$m.backup_file_path)) {
  \$targetFile = Get-Item -Path \$m.backup_file_path
}
if (-not \$targetFile) {
  Remove-Item -Path \$manifestPath -Force -ErrorAction SilentlyContinue
  exit 0
}

# فحص سريع للإنترنت قبل الرفع
try {
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  \$bytes = [System.IO.File]::ReadAllBytes(\$targetFile.FullName)
  \$uploadUrl = "\$(\$m.supabase_url)/storage/v1/object/\$(\$m.bucket)/\$(\$m.storage_object_path)"
  \$headers = @{
    'apikey' = \$m.supabase_key
    'Authorization' = "Bearer \$(\$m.supabase_key)"
    'x-license-key' = \$m.license_key
    'x-upsert' = 'true'
  }
  \$resp = Invoke-WebRequest -Uri \$uploadUrl -Method Post -Headers \$headers -Body \$bytes -ContentType 'application/octet-stream' -TimeoutSec 35 -UseBasicParsing
  if (\$resp.StatusCode -ge 200 -and \$resp.StatusCode -lt 300) {
    # استبدال سجل cloud_backups_history لهذا الفرع فقط
    \$pId = [int]\$m.pharmacy_id
    \$bId = [int]\$m.branch_id
    \$delQ = if (\$bId -gt 0) { "pharmacy_id=eq.\$pId&branch_id=eq.\$bId" } else { "pharmacy_id=eq.\$pId&branch_id=is.null" }
    \$restHeaders = @{
      'apikey' = \$m.supabase_key
      'Authorization' = "Bearer \$(\$m.supabase_key)"
      'x-license-key' = \$m.license_key
      'Content-Type' = 'application/json'
      'Prefer' = 'return=minimal'
    }
    Invoke-WebRequest -Uri "\$(\$m.supabase_url)/rest/v1/cloud_backups_history?\$delQ" -Method Delete -Headers \$restHeaders -TimeoutSec 10 -UseBasicParsing | Out-Null

    \$len = \$bytes.Length
    \$sizeStr = if (\$len -ge 1048576) { ("{0:N2} MB" -f (\$len / 1048576)) } else { ("{0:N1} KB" -f (\$len / 1024)) }
    \$md5 = [System.Security.Cryptography.MD5]::Create()
    \$hashBytes = \$md5.ComputeHash(\$bytes)
    \$hashHex = ([System.BitConverter]::ToString(\$hashBytes) -replace '-', '').ToLower()
    \$bodyObj = @{
      pharmacy_id = \$pId
      branch_id = if (\$bId -gt 0) { \$bId } else { \$null }
      branch_name = \$m.branch_name
      file_name = \$targetFile.Name
      file_size = \$sizeStr
      file_size_bytes = \$len
      file_hash = \$hashHex
      storage_object_path = \$m.storage_object_path
      device_code = \$m.device_code
      backup_type = 'compact_gzip'
      status = 'completed'
      notes = "\$(\$m.trigger_reason) (رفع خلفي تلقائي فور عودة الإنترنت)"
      updated_at = (Get-Date).ToUniversalTime().ToString('o')
    } | ConvertTo-Json -Compress
    Invoke-WebRequest -Uri "\$(\$m.supabase_url)/rest/v1/cloud_backups_history" -Method Post -Headers \$restHeaders -Body ([System.Text.Encoding]::UTF8.GetBytes(\$bodyObj)) -TimeoutSec 10 -UseBasicParsing | Out-Null

    Remove-Item -Path \$manifestPath -Force -ErrorAction SilentlyContinue
  }
} catch {
  # الإنترنت ما يزال مقطوعاً — ستعيد المهمة المحاولة تلقائياً بعد دقائق
  exit 0
}
''';

      await File(ps1Path).writeAsString(psScript, flush: true);

      // مشغّل VBS صامت تماماً يمنع ظهور أي نافذة سوداء على شاشة المستخدم
      final vbsContent =
          'CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File ""$ps1Path""", 0, False\r\n';
      await File(vbsPath).writeAsString(vbsContent, flush: true);

      // تسجيل المهمة بصلاحية المستخدم العادي (بدون الحاجة لصلاحيات Administrator) كل 5 دقائق
      final res = await Process.run(
        'schtasks',
        [
          '/Create',
          '/TN',
          windowsTaskName,
          '/TR',
          'wscript.exe "$vbsPath"',
          '/SC',
          'MINUTE',
          '/MO',
          '5',
          '/F',
        ],
        runInShell: false,
      );
      return res.exitCode == 0;
    } catch (e) {
      debugPrint('⚠️ Windows background uploader setup note: $e');
      return false;
    }
  }
}
