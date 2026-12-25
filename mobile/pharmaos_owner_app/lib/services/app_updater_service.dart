// خدمة التحديثات التلقائية لتطبيق المدير عبر Supabase Storage (بمدة صلاحية وحذف تلقائي)
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config/supabase_config.dart';
import 'owner_api_service.dart';

class OwnerAppUpdateInfo {
  final String version;
  final int buildNumber;
  final String releaseDate;
  final String downloadUrl;
  final List<String> changelogAr;
  final bool isCritical;
  final bool autoUpdate;
  final int packageSizeBytes;
  final DateTime? expiresAt;

  const OwnerAppUpdateInfo({
    required this.version,
    required this.buildNumber,
    required this.releaseDate,
    required this.downloadUrl,
    required this.changelogAr,
    this.isCritical = false,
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

  factory OwnerAppUpdateInfo.fromJson(Map<String, dynamic> json) {
    final rawChangelog = json['changelog_ar'] ?? json['changelog'] ?? [];
    List<String> logs = [];
    if (rawChangelog is List) {
      logs = rawChangelog
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } else if (rawChangelog is String) {
      logs = rawChangelog
          .split('\n')
          .map((e) => e.replaceFirst(RegExp(r'^[•\-\*]\s*'), '').trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }

    return OwnerAppUpdateInfo(
      version: json['version']?.toString() ?? json['latest_version']?.toString() ?? '1.0.0',
      buildNumber: int.tryParse(json['build_number']?.toString() ?? '1') ?? 1,
      releaseDate: json['release_date']?.toString() ?? '',
      downloadUrl: json['download_url']?.toString() ?? '',
      changelogAr: logs.isNotEmpty
          ? logs
          : [
              'تحسينات عامة في الأداء والسرعة',
              'تحديثات وميزات إدارية جديدة',
            ],
      isCritical: json['is_critical'] == true || json['is_mandatory'] == true,
      autoUpdate: json['auto_update'] == true,
      packageSizeBytes: int.tryParse(json['package_size_bytes']?.toString() ?? '0') ?? 0,
      expiresAt: json['expires_at'] != null
          ? DateTime.tryParse(json['expires_at'].toString())?.toLocal()
          : null,
    );
  }
}

class AppUpdaterService {
  // الإصدار الحالي لتطبيق المدير
  static const String currentVersion = '1.0.8';
  static const int currentBuildNumber = 8;

  // رابط احتياطي من GitHub
  static const String manifestUrl =
      'https://raw.githubusercontent.com/ka9qh/PharmaOS/main/releases/owner_app_version.json';

  static const MethodChannel _installerChannel = MethodChannel('pharmaos/apk_installer');

  /// إشعار حي لوجود تحديث متاح (لعرض شريط الإشعار أعلى الشاشة)
  static final ValueNotifier<OwnerAppUpdateInfo?> availableUpdateNotifier =
      ValueNotifier<OwnerAppUpdateInfo?>(null);

  /// فحص وجود تحديث جديد عبر Supabase (المصدر الأساسي المؤقت) ثم GitHub كاحتياط
  static Future<OwnerAppUpdateInfo?> checkForUpdates() async {
    // 1. الفحص الرئيسي من جدول app_releases على Supabase
    final supaUpdate = await _checkSupabaseReleases();
    if (supaUpdate != null) {
      availableUpdateNotifier.value = supaUpdate;
      return supaUpdate;
    }

    // 2. الاحتياط من GitHub
    try {
      final url = '$manifestUrl?t=${DateTime.now().millisecondsSinceEpoch}';
      final response = await http
          .get(Uri.parse(url), headers: {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 12));

      if (response.statusCode == 200) {
        final Map<String, dynamic> data = json.decode(utf8.decode(response.bodyBytes));
        final updateInfo = OwnerAppUpdateInfo.fromJson(data);

        if (!updateInfo.isExpired &&
            updateInfo.downloadUrl.isNotEmpty &&
            _isNewer(updateInfo.version, updateInfo.buildNumber)) {
          availableUpdateNotifier.value = updateInfo;
          return updateInfo;
        }
      }
    } catch (e) {
      debugPrint('GitHub fallback owner update note: $e');
    }
    availableUpdateNotifier.value = null;
    return null;
  }

  /// قراءة أحدث إصدار نشط لتطبيق المدير من Supabase app_releases
  static Future<OwnerAppUpdateInfo?> _checkSupabaseReleases() async {
    try {
      final cfg = await OwnerApiService.getConfig();
      final baseUrl = (cfg != null && cfg.supabaseUrl.trim().startsWith('http'))
          ? cfg.supabaseUrl.trim().replaceAll(RegExp(r'/$'), '')
          : SupabaseConfig.url;
      final apiKey = (cfg != null && cfg.supabaseKey.trim().length > 20)
          ? cfg.supabaseKey.trim()
          : SupabaseConfig.anonKey;

      final headers = {
        'apikey': apiKey,
        'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
      };

      // تنظيف صامت لأي حزم تحديث منتهية المهلة
      unawaited(
        http
            .post(
              Uri.parse('$baseUrl/rest/v1/rpc/cleanup_expired_app_releases'),
              headers: headers,
              body: '{}',
            )
            .timeout(const Duration(seconds: 6))
            .catchError((_) => http.Response('', 200)),
      );

      final res = await http
          .get(
            Uri.parse(
              '$baseUrl/rest/v1/app_releases?platform=eq.mobile&is_active=eq.true&select=*&limit=1',
            ),
            headers: headers,
          )
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
          final info = OwnerAppUpdateInfo.fromJson(
            Map<String, dynamic>.from(decoded.first as Map),
          );
          if (!info.isExpired &&
              info.downloadUrl.trim().isNotEmpty &&
              _isNewer(info.version, info.buildNumber)) {
            return info;
          }
        }
      }
    } catch (e) {
      debugPrint('Supabase mobile OTA check note: $e');
    }
    return null;
  }

  /// التحقق مما إذا كان الإصدار القادم أحدث من الإصدار الحالي
  static bool _isNewer(String serverVersion, int serverBuild) {
    if (serverBuild > currentBuildNumber) return true;

    final currentParts = currentVersion.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final serverParts = serverVersion.split('.').map((e) => int.tryParse(e) ?? 0).toList();

    for (int i = 0; i < 3; i++) {
      final cur = i < currentParts.length ? currentParts[i] : 0;
      final srv = i < serverParts.length ? serverParts[i] : 0;
      if (srv > cur) return true;
      if (srv < cur) return false;
    }
    return false;
  }

  /// إنشاء نسخة احتياطية لإعدادات الربط والبيانات المحفوظة قبل التحديث
  static Future<void> _backupOwnerSettingsBeforeUpdate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final backupMap = <String, dynamic>{};
      for (final key in prefs.getKeys()) {
        backupMap[key] = prefs.get(key);
      }
      final docsDir = await getApplicationDocumentsDirectory();
      final backupFile = File(p.join(docsDir.path, 'pre_update_owner_backup.json'));
      await backupFile.writeAsString(
        jsonEncode({
          'backed_up_at': DateTime.now().toIso8601String(),
          'from_version': currentVersion,
          'prefs': backupMap,
        }),
      );
    } catch (e) {
      debugPrint('Pre-update settings backup warning: $e');
    }
  }

  /// تنزيل ملف APK مباشرة داخل التطبيق مع استئناف تلقائي (HTTP Range Resume) للنت الضعيف
  static Future<File?> downloadApkPackage(
    OwnerAppUpdateInfo update, {
    Function(double progress, int downloaded, int total)? onProgress,
    Function(String stage)? onStage,
  }) async {
    try {
      onStage?.call('جاري حفظ نسخة احتياطية آمنة للإعدادات قبل التحديث...');
      await _backupOwnerSettingsBeforeUpdate();

      onStage?.call('جاري تنزيل التحديث...');
      final cacheDir = await getTemporaryDirectory();
      final partFile = File(p.join(cacheDir.path, 'pharmaos_owner_v${update.version}.apk.part'));
      final apkFile = File(p.join(cacheDir.path, 'pharmaos_owner_v${update.version}.apk'));

      int expectedTotal = update.packageSizeBytes;
      const maxAttempts = 15;

      for (int attempt = 1; attempt <= maxAttempts; attempt++) {
        final client = HttpClient();
        client.connectionTimeout = const Duration(seconds: 25);
        client.idleTimeout = const Duration(seconds: 30);

        int existingBytes = await partFile.exists() ? await partFile.length() : 0;
        if (expectedTotal > 0 && existingBytes > expectedTotal) {
          await partFile.delete();
          existingBytes = 0;
        }
        if (expectedTotal > 0 && existingBytes == expectedTotal) {
          break;
        }

        IOSink? sink;
        try {
          final request = await client.getUrl(Uri.parse(update.downloadUrl));
          request.followRedirects = true;
          request.maxRedirects = 8;
          if (existingBytes > 0) {
            request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingBytes-');
          }

          final response = await request.close().timeout(const Duration(seconds: 35));
          if (response.statusCode == 416 && expectedTotal > 0 && existingBytes >= expectedTotal) {
            break;
          }
          if (response.statusCode != 200 && response.statusCode != 206) {
            if (attempt == maxAttempts) return null;
            await Future.delayed(const Duration(seconds: 2));
            continue;
          }

          final isResumed = response.statusCode == 206 && existingBytes > 0;
          if (!isResumed) existingBytes = 0;

          if (response.contentLength > 0) {
            final computedTotal = isResumed
                ? existingBytes + response.contentLength
                : response.contentLength;
            if (computedTotal > 0) expectedTotal = computedTotal;
          }

          int downloaded = existingBytes;
          if (onProgress != null && expectedTotal > 0 && downloaded > 0) {
            onProgress((downloaded / expectedTotal).clamp(0.0, 1.0), downloaded, expectedTotal);
          }

          sink = partFile.openWrite(mode: isResumed ? FileMode.append : FileMode.write);
          final chunkStream = response.timeout(const Duration(seconds: 30));
          await for (final chunk in chunkStream) {
            sink.add(chunk);
            downloaded += chunk.length;
            if (onProgress != null) {
              final progress = expectedTotal > 0
                  ? (downloaded / expectedTotal).clamp(0.0, 1.0)
                  : 0.0;
              onProgress(progress, downloaded, expectedTotal);
            }
          }
          await sink.flush();
          await sink.close();
          sink = null;

          if (expectedTotal <= 0 || downloaded >= expectedTotal) {
            break;
          }
        } catch (e) {
          debugPrint('⚠️ APK download interrupted (attempt $attempt/$maxAttempts): $e');
          try {
            await sink?.flush();
            await sink?.close();
          } catch (_) {}
          if (attempt == maxAttempts) return null;
          final curLen = await partFile.exists() ? await partFile.length() : 0;
          final pct = expectedTotal > 0
              ? ((curLen / expectedTotal) * 100).clamp(0, 100).toStringAsFixed(0)
              : '0';
          onStage?.call('تذبذب الإنترنت — جاري استكمال التنزيل تلقائياً من $pct%...');
          await Future.delayed(const Duration(seconds: 2));
        } finally {
          client.close(force: true);
        }
      }

      if (!await partFile.exists() || await partFile.length() == 0) return null;
      if (await apkFile.exists()) await apkFile.delete();
      await partFile.rename(apkFile.path);
      return apkFile;
    } catch (e) {
      debugPrint('Error downloading APK: $e');
      return null;
    }
  }

  /// تشغيل مثبت أندرويد مباشرة لتثبيت التحديث واستبدال التطبيق وإعادة تشغيله
  static Future<String> installDownloadedApk(File apkFile) async {
    try {
      if (Platform.isAndroid) {
        final res = await _installerChannel.invokeMethod<String>(
          'installApk',
          {'path': apkFile.path},
        );
        return res ?? 'LAUNCHED';
      }
    } catch (e) {
      debugPrint('Native APK install error: $e');
    }
    return 'ERROR';
  }

  /// إظهار نافذة التحديث مع شريط التقدم المباشر + عداد التحديث التلقائي + التثبيت المباشر
  static void showUpdateDialog(
    BuildContext context,
    OwnerAppUpdateInfo update, {
    bool autoStart = false,
  }) {
    bool isDownloading = false;
    double progress = 0.0;
    String stageText = '';
    String sizeText = '';
    String? infoOrErrorText;
    File? downloadedApk;
    int autoCountdown = (autoStart || update.autoUpdate) ? 5 : 0;
    Timer? countdownTimer;
    bool timerInitialized = false;

    String formatMb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

    showDialog(
      context: context,
      barrierDismissible: !update.isCritical,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> startDownloadAndInstall() async {
            countdownTimer?.cancel();
            if (downloadedApk != null) {
              final status = await installDownloadedApk(downloadedApk!);
              if (status == 'PERMISSION_REQUIRED' && ctx.mounted) {
                setDialogState(() {
                  infoOrErrorText =
                      'يرجى السماح بالتثبيت من هذا التطبيق ثم الضغط على "تثبيت التحديث الآن" مرة أخرى.';
                });
              }
              return;
            }

            setDialogState(() {
              autoCountdown = 0;
              isDownloading = true;
              progress = 0.0;
              stageText = 'جاري تجهيز التحديث...';
              sizeText = '';
              infoOrErrorText = null;
            });

            final apk = await downloadApkPackage(
              update,
              onStage: (s) {
                if (ctx.mounted) setDialogState(() => stageText = s);
              },
              onProgress: (pVal, dl, tot) {
                if (ctx.mounted) {
                  setDialogState(() {
                    progress = pVal;
                    stageText = 'جاري تنزيل التحديث...';
                    sizeText = tot > 0 ? '${formatMb(dl)} / ${formatMb(tot)}' : formatMb(dl);
                  });
                }
              },
            );

            if (apk != null) {
              downloadedApk = apk;
              if (ctx.mounted) {
                setDialogState(() {
                  progress = 1.0;
                  stageText = 'اكتمل التنزيل! جاري فتح المثبّت لتحديث التطبيق...';
                });
              }
              final status = await installDownloadedApk(apk);
              if (status == 'PERMISSION_REQUIRED' && ctx.mounted) {
                setDialogState(() {
                  isDownloading = false;
                  infoOrErrorText =
                      'تم فتح إعدادات الصلاحية — فعّل "السماح من هذا المصدر" ثم اضغط "تثبيت التحديث الآن".';
                });
              } else if (status == 'ERROR') {
                final uri = Uri.parse(update.downloadUrl);
                if (await canLaunchUrl(uri)) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
                if (ctx.mounted) setDialogState(() => isDownloading = false);
              } else if (ctx.mounted) {
                setDialogState(() => isDownloading = false);
              }
            } else if (ctx.mounted) {
              setDialogState(() {
                isDownloading = false;
                infoOrErrorText = 'تعذر التنزيل حالياً. تأكد من الإنترنت وحاول مجدداً.';
              });
            }
          }

          if (autoCountdown > 0 && !timerInitialized) {
            timerInitialized = true;
            countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
              if (!ctx.mounted || isDownloading) {
                t.cancel();
                return;
              }
              if (autoCountdown <= 1) {
                t.cancel();
                startDownloadAndInstall();
              } else {
                setDialogState(() => autoCountdown -= 1);
              }
            });
          }

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
              backgroundColor: Colors.white,
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF10B981), Color(0xFF059669)],
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.system_update_alt_rounded, color: Colors.white, size: 26),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'تحديث جديد متوفر',
                          style: TextStyle(
                            color: Color(0xFF0F172A),
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'الإصدار v${update.version} • ${update.remainingWindowLabel.isNotEmpty ? update.remainingWindowLabel : update.releaseDate}',
                          style: const TextStyle(
                            color: Color(0xFF059669),
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'إصدارك الحالي: v$currentVersion',
                            style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981).withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'الجديد: v${update.version}',
                              style: const TextStyle(
                                color: Color(0xFF059669),
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'أبرز الإضافات والميزات:',
                      style: TextStyle(
                        color: Color(0xFF0F172A),
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...update.changelogAr.map(
                      (log) => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 3),
                              child: Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 16),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                log,
                                style: const TextStyle(
                                  color: Color(0xFF334155),
                                  fontSize: 12,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFBFDBFE)),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.shield_outlined, color: Color(0xFF1D4ED8), size: 18),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'سيتم حفظ نسخة احتياطية لإعداداتك وتنزيل التحديث وتثبيته مباشرة بدون فقدان أي بيانات.',
                              style: TextStyle(
                                color: Color(0xFF1E3A8A),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (autoCountdown > 0 && !isDownloading) ...[
                      const SizedBox(height: 10),
                      Text(
                        'سيبدأ التنزيل التلقائي خلال $autoCountdown ثوانٍ...',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF059669),
                        ),
                      ),
                    ],
                    if (isDownloading) ...[
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              stageText.isNotEmpty ? stageText : 'جاري التنزيل...',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          if (progress > 0)
                            Text(
                              '${(progress * 100).toStringAsFixed(0)}%',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF059669),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: progress > 0 ? progress : null,
                          minHeight: 10,
                          backgroundColor: const Color(0xFFE2E8F0),
                          valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF059669)),
                        ),
                      ),
                      if (sizeText.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          sizeText,
                          style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                        ),
                      ],
                    ],
                    if (infoOrErrorText != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        infoOrErrorText!,
                        style: const TextStyle(
                          color: Color(0xFFB45309),
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                if (!isDownloading && !update.isCritical)
                  TextButton(
                    onPressed: () {
                      countdownTimer?.cancel();
                      Navigator.pop(ctx);
                    },
                    child: const Text('لاحقاً', style: TextStyle(color: Color(0xFF64748B))),
                  ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.download_for_offline_rounded, size: 20),
                  label: Text(
                    isDownloading
                        ? 'جاري التحديث...'
                        : (downloadedApk != null ? 'تثبيت التحديث الآن' : 'تحديث الآن'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed: isDownloading ? null : startDownloadAndInstall,
                ),
              ],
            ),
          );
        },
      ),
    ).then((_) => countdownTimer?.cancel());
  }

  /// إظهار رسالة تفيد بأن التطبيق محدث بالكامل
  static void showNoUpdateDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          backgroundColor: Colors.white,
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.verified_rounded, color: Color(0xFF059669), size: 26),
              ),
              const SizedBox(width: 10),
              const Text(
                'التطبيق محدّث بالكامل',
                style: TextStyle(color: Color(0xFF0F172A), fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          content: const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'أنت تستخدم أحدث إصدار من تطبيق المدير (v$currentVersion).',
                style: TextStyle(color: Color(0xFF334155), fontSize: 13, fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 8),
              Text(
                'جميع ميزات المراقبة اللحظية، والفواتير، والمخزون، والبث المباشر متزامنة وسليمة.',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
              ),
            ],
          ),
          actions: [
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('حسناً'),
            ),
          ],
        ),
      ),
    );
  }
}
