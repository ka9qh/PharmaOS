// سكريبت نشر التحديثات المؤقتة على Supabase Storage (يستبدل القديم ويحذف تلقائياً بعد المهلة)
// التشغيل:
//   dart tools/publish_supabase_update.dart --version=1.0.5 --build=5 --ttl-days=7 --auto-update=true --changelog="تحسينات جديدة"
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

const String _supabaseUrl = 'https://bwgilcmzffcwdcxhfyfk.supabase.co';
const String _supabaseKey = 'sb_publishable_fS45ChjUqSx9LV3IBjny_A_kv048V16';
const String _publishSecretHeader = 'PHARMAOS-OTA-PUBLISH-2026';

Future<void> main(List<String> args) async {
  final desktopVer = _readPubspecVersion('pubspec.yaml');
  final mobileVer = _readPubspecVersion('mobile/pharmaos_owner_app/pubspec.yaml');
  String version = desktopVer.$1;
  int buildNumber = desktopVer.$2;
  int ttlDays = 7;
  bool autoUpdate = true;
  bool mandatory = false;
  bool publishDesktop = true;
  bool publishMobile = true;
  String changelog =
      '• تحديث شامل للمزامنة اللحظية والمخزون والفواتير الحقيقية\n• نسخ احتياطي فائق الخفة مع حذف النسخ القديمة تلقائياً\n• تحسينات في الاستقرار وسرعة الأداء';

  for (final arg in args) {
    if (arg.startsWith('--version=')) version = arg.substring(10).trim();
    if (arg.startsWith('--build=')) buildNumber = int.tryParse(arg.substring(8)) ?? buildNumber;
    if (arg.startsWith('--ttl-days=')) ttlDays = int.tryParse(arg.substring(11)) ?? ttlDays;
    if (arg.startsWith('--auto-update=')) autoUpdate = arg.substring(14).toLowerCase() == 'true';
    if (arg.startsWith('--mandatory=')) mandatory = arg.substring(12).toLowerCase() == 'true';
    if (arg == '--desktop-only') publishMobile = false;
    if (arg == '--mobile-only') publishDesktop = false;
    if (arg.startsWith('--changelog=')) changelog = arg.substring(12);
  }

  // التحقق من تطابق الإصدار المنشور مع الإصدار الفعلي المبني داخل الكود (منع تكرار إشعار التحديث)
  if (publishDesktop && (version != desktopVer.$1 || buildNumber != desktopVer.$2)) {
    stderr.writeln('⚠️ Desktop pubspec.yaml is v${desktopVer.$1}+${desktopVer.$2}, using actual built version to prevent update loops.');
    version = desktopVer.$1;
    buildNumber = desktopVer.$2;
  }
  final mobileVersion = mobileVer.$1;
  final mobileBuild = mobileVer.$2;

  final nowUtc = DateTime.now().toUtc();
  final expiresUtc = nowUtc.add(Duration(days: ttlDays));
  final releaseDate = nowUtc.toIso8601String().substring(0, 10);

  stdout.writeln('==========================================================');
  stdout.writeln('🚀 PharmaOS Expiring OTA Publisher -> Supabase Storage');
  stdout.writeln('   Version: v$version (Build $buildNumber)');
  stdout.writeln('   TTL: $ttlDays days (auto-deleted at ${expiresUtc.toIso8601String()})');
  stdout.writeln('   Auto-Update: $autoUpdate | Mandatory: $mandatory');
  stdout.writeln('==========================================================');

  if (publishDesktop) {
    final releaseDir = Directory('build/windows/x64/runner/Release');
    if (!await releaseDir.exists()) {
      stderr.writeln('❌ Desktop build folder not found: ${releaseDir.path}');
      exitCode = 1;
      return;
    }

    final zipFile = File('releases/pharmaos_desktop_latest.zip');
    if (await zipFile.exists()) await zipFile.delete();
    await zipFile.parent.create(recursive: true);

    stdout.writeln('📦 Zipping Desktop release folder...');
    final ps = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "Compress-Archive -Path '${p.join(releaseDir.path, '*')}' -DestinationPath '${zipFile.path}' -CompressionLevel Optimal -Force",
    ]);
    if (ps.exitCode != 0) {
      stderr.writeln('❌ Zip failed: ${ps.stderr}');
      exitCode = 1;
      return;
    }

    final sizeBytes = await zipFile.length();
    final digest = await sha256.bind(zipFile.openRead()).first;
    stdout.writeln('   Desktop ZIP: ${(sizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB | SHA256=${digest.toString().substring(0, 12)}...');

    final storagePath = 'desktop/latest.zip';
    final ok = await _uploadToStorage(zipFile, storagePath, 'application/zip');
    if (!ok) {
      exitCode = 1;
      return;
    }

    final publicUrl = '$_supabaseUrl/storage/v1/object/public/updates/$storagePath?v=$buildNumber';
    await _upsertReleaseRow(
      platform: 'desktop',
      version: version,
      buildNumber: buildNumber,
      releaseDate: releaseDate,
      downloadUrl: publicUrl,
      storageObjectPath: storagePath,
      changelogAr: changelog,
      sha256Hash: digest.toString(),
      sizeBytes: sizeBytes,
      isMandatory: mandatory,
      autoUpdate: autoUpdate,
      ttlDays: ttlDays,
      publishedAt: nowUtc,
      expiresAt: expiresUtc,
    );
    stdout.writeln('✅ Desktop OTA v$version published -> $publicUrl');
  }

  if (publishMobile) {
    final apkFile = File('releases/PharmaOS_Owner.apk');
    if (!await apkFile.exists()) {
      stderr.writeln('❌ Mobile APK not found: ${apkFile.path}');
      exitCode = 1;
      return;
    }
    final sizeBytes = await apkFile.length();
    final digest = await sha256.bind(apkFile.openRead()).first;
    stdout.writeln('📱 Uploading Mobile APK (${(sizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB)...');

    final storagePath = 'mobile/latest.apk';
    final ok = await _uploadToStorage(
      apkFile,
      storagePath,
      'application/vnd.android.package-archive',
    );
    if (!ok) {
      exitCode = 1;
      return;
    }

    final publicUrl = '$_supabaseUrl/storage/v1/object/public/updates/$storagePath?v=$mobileBuild';
    await _upsertReleaseRow(
      platform: 'mobile',
      version: mobileVersion,
      buildNumber: mobileBuild,
      releaseDate: releaseDate,
      downloadUrl: publicUrl,
      storageObjectPath: storagePath,
      changelogAr: changelog,
      sha256Hash: digest.toString(),
      sizeBytes: sizeBytes,
      isMandatory: mandatory,
      autoUpdate: autoUpdate,
      ttlDays: ttlDays,
      publishedAt: nowUtc,
      expiresAt: expiresUtc,
    );
    stdout.writeln('✅ Mobile OTA v$mobileVersion+$mobileBuild published -> $publicUrl');
  }

  stdout.writeln('\n🎯 Done! Both apps will detect the update accurately, and Supabase will auto-delete the files after $ttlDays days.');
}

(String, int) _readPubspecVersion(String path) {
  final file = File(path);
  if (!file.existsSync()) return ('1.0.5', 5);
  final match = RegExp(r'^version:\s*([0-9.]+)\+([0-9]+)', multiLine: true)
      .firstMatch(file.readAsStringSync());
  if (match == null) return ('1.0.5', 5);
  return (match.group(1)!, int.tryParse(match.group(2)!) ?? 5);
}

Future<bool> _uploadToStorage(File file, String objectPath, String contentType) async {
  final bytes = await file.readAsBytes();
  final uri = Uri.parse('$_supabaseUrl/storage/v1/object/updates/$objectPath');
  final res = await http
      .post(
        uri,
        headers: {
          'apikey': _supabaseKey,
          'Authorization': 'Bearer $_supabaseKey',
          'x-ota-publish-key': _publishSecretHeader,
          'x-upsert': 'true',
          'Content-Type': contentType,
        },
        body: bytes,
      )
      .timeout(const Duration(minutes: 4));

  if (res.statusCode >= 200 && res.statusCode < 300) {
    return true;
  }
  stderr.writeln('❌ Storage upload failed ($objectPath): HTTP ${res.statusCode} ${res.body}');
  return false;
}

Future<void> _upsertReleaseRow({
  required String platform,
  required String version,
  required int buildNumber,
  required String releaseDate,
  required String downloadUrl,
  required String storageObjectPath,
  required String changelogAr,
  required String sha256Hash,
  required int sizeBytes,
  required bool isMandatory,
  required bool autoUpdate,
  required int ttlDays,
  required DateTime publishedAt,
  required DateTime expiresAt,
}) async {
  final res = await http.post(
    Uri.parse('$_supabaseUrl/rest/v1/app_releases'),
    headers: {
      'apikey': _supabaseKey,
      'Authorization': 'Bearer $_supabaseKey',
      'x-ota-publish-key': _publishSecretHeader,
      'Content-Type': 'application/json',
      'Prefer': 'resolution=merge-duplicates,return=minimal',
    },
    body: jsonEncode({
      'platform': platform,
      'version': version,
      'build_number': buildNumber,
      'release_date': releaseDate,
      'download_url': downloadUrl,
      'storage_object_path': storageObjectPath,
      'changelog_ar': changelogAr,
      'sha256': sha256Hash,
      'package_size_bytes': sizeBytes,
      'is_mandatory': isMandatory,
      'auto_update': autoUpdate,
      'is_active': true,
      'ttl_days': ttlDays,
      'published_at': publishedAt.toIso8601String(),
      'expires_at': expiresAt.toIso8601String(),
      'updated_at': publishedAt.toIso8601String(),
    }),
  );
  if (res.statusCode < 200 || res.statusCode >= 300) {
    throw Exception('app_releases upsert failed ($platform): HTTP ${res.statusCode} ${res.body}');
  }
}

