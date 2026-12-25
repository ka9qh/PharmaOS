// خدمة التحديثات التلقائية عن بعد عبر Supabase Storage (بمدة صلاحية محدودة وحذف تلقائي) - PharmaOS OTA
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/supabase_config.dart';
import '../models/app_update_info.dart';
import 'app_storage_paths.dart';
import 'cloud_sync_service.dart';
import 'compact_backup_builder.dart';
import 'multi_destination_backup_service.dart';

class UpdateService {
  // الإصدار الحالي للنظام المكتبي
  static const String currentVersion = '1.0.10';
  static const int currentBuildNumber = 10;

  // رابط احتياطي من GitHub
  static const String defaultUpdateManifestUrl =
      'https://raw.githubusercontent.com/ka9qh/PharmaOS/main/releases/version.json';

  static const String _prefLastPreUpdateBackup = 'pharmaos_last_pre_update_backup_path';

  /// إشعار حي لوجود تحديث متوفر (يُعرض في لوحة التحكم والإعدادات)
  static final ValueNotifier<AppUpdateInfo?> availableUpdateNotifier =
      ValueNotifier<AppUpdateInfo?>(null);

  static bool _autoCheckTriggered = false;

  /// فحص تلقائي عند فتح النظام مع إشعار فوري أو تحديث تلقائي إذا كان الإنترنت متصلاً
  static Future<void> checkForUpdatesOnStartup(BuildContext context) async {
    if (_autoCheckTriggered) return;
    _autoCheckTriggered = true;

    await Future.delayed(const Duration(seconds: 3));
    final update = await checkForUpdates();
    if (update != null && context.mounted) {
      showUpdateDialog(
        context,
        update,
        autoStart: update.autoUpdate,
      );
    }
  }

  /// فحص وجود تحديثات جديدة من Supabase (المصدر الرئيسي المؤقت) ثم GitHub كاحتياط
  static Future<AppUpdateInfo?> checkForUpdates({String? customManifestUrl}) async {
    // 1. الفحص الأساسي من جدول app_releases على Supabase
    final supaUpdate = await _checkSupabaseReleases();
    if (supaUpdate != null) {
      availableUpdateNotifier.value = supaUpdate;
      return supaUpdate;
    }

    // 2. الاحتياط عبر GitHub JSON إذا لم يوجد تحديث نشط على Supabase
    final baseUrl = customManifestUrl ?? defaultUpdateManifestUrl;
    final separator = baseUrl.contains('?') ? '&' : '?';
    final url = '$baseUrl${separator}t=${DateTime.now().millisecondsSinceEpoch}';

    final client = HttpClient();
    try {
      client.connectionTimeout = const Duration(seconds: 10);
      final uri = Uri.parse(url);
      final request = await client.getUrl(uri);
      request.headers.set('Cache-Control', 'no-cache');
      final response = await request.close().timeout(const Duration(seconds: 12));

      if (response.statusCode == 200) {
        final responseBody = await response.transform(utf8.decoder).join();
        final updateInfo = AppUpdateInfo.fromJson(responseBody);

        if (!updateInfo.isExpired &&
            updateInfo.downloadUrl.isNotEmpty &&
            _isNewerVersion(updateInfo.version, updateInfo.buildNumber)) {
          availableUpdateNotifier.value = updateInfo;
          return updateInfo;
        }
      }
      availableUpdateNotifier.value = null;
      return null;
    } catch (e) {
      debugPrint('GitHub fallback update check note: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// قراءة أحدث إصدار نشط وغير منتهي الصلاحية من Supabase app_releases
  static Future<AppUpdateInfo?> _checkSupabaseReleases() async {
    try {
      final baseUrl = await CloudSyncService.getSupabaseUrl();
      final apiKey = await CloudSyncService.getSupabaseAnonKey();
      final cleanBase = baseUrl.isNotEmpty ? baseUrl : SupabaseConfig.url;
      final cleanKey = apiKey.isNotEmpty ? apiKey : SupabaseConfig.anonKey;
      final headers = {
        'apikey': cleanKey,
        'Authorization': 'Bearer $cleanKey',
        'Content-Type': 'application/json',
      };

      // تنظيف صامت للتحديثات منتهية الصلاحية في الخلفية لتوفير مساحة السيرفر
      unawaited(
        http
            .post(
              Uri.parse('$cleanBase/rest/v1/rpc/cleanup_expired_app_releases'),
              headers: headers,
              body: '{}',
            )
            .timeout(const Duration(seconds: 6))
            .catchError((_) => http.Response('', 200)),
      );

      final res = await http
          .get(
            Uri.parse(
              '$cleanBase/rest/v1/app_releases?platform=eq.desktop&is_active=eq.true&select=*&limit=1',
            ),
            headers: headers,
          )
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
          final info = AppUpdateInfo.fromMap(
            Map<String, dynamic>.from(decoded.first as Map),
          );
          if (!info.isExpired &&
              info.downloadUrl.trim().isNotEmpty &&
              _isNewerVersion(info.version, info.buildNumber)) {
            return info;
          }
        }
      }
    } catch (e) {
      debugPrint('Supabase OTA check note: $e');
    }
    return null;
  }

  /// مقارنة أرقام الإصدارات لتحديد ما إذا كان الإصدار القادم أحدث
  static bool _isNewerVersion(String serverVersion, int serverBuild) {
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

  /// إيجاد مسار قاعدة البيانات الفعلي ديناميكياً على أي جهاز
  static Future<File?> _resolveDatabaseFile() async {
    try {
      final supportDir = await getApplicationSupportDirectory();
      final candidate = File(p.join(supportDir.path, 'pharmaos_secure.db'));
      if (await candidate.exists()) return candidate;
    } catch (_) {}

    final appData = Platform.environment['APPDATA'];
    if (appData != null && appData.isNotEmpty) {
      final fallback = File(p.join(appData, 'com.example', 'pharmaos', 'pharmaos_secure.db'));
      if (await fallback.exists()) return fallback;
    }
    return null;
  }

  /// إنشاء نسخة احتياطية شاملة قبل التحديث (محلية خام للاستعادة الفورية + مضغوطة + سحابية)
  static Future<String?> createSafetyBackupBeforeUpdate({
    Function(String stage)? onStage,
  }) async {
    try {
      onStage?.call('جاري إنشاء نسخة احتياطية شاملة لقاعدة البيانات قبل التحديث...');
      final dbFile = await _resolveDatabaseFile();
      if (dbFile == null || !await dbFile.exists()) {
        debugPrint('⚠️ Safety backup skipped: database file not found');
        return null;
      }

      final docsDir = await getApplicationDocumentsDirectory();
      final preUpdateDir = Directory(p.join(docsDir.path, 'PharmaOS_Backups', 'pre_update'));
      if (!await preUpdateDir.exists()) {
        await preUpdateDir.create(recursive: true);
      }

      // 1. نسخة خام كاملة من قاعدة البيانات للاستعادة الفورية 100% عند أي خلل
      final rawSnapshot = File(p.join(preUpdateDir.path, 'latest_pre_update.db'));
      await dbFile.copy(rawSnapshot.path);

      final walFile = File('${dbFile.path}-wal');
      if (await walFile.exists()) {
        await walFile.copy('${rawSnapshot.path}-wal');
      }
      final shmFile = File('${dbFile.path}-shm');
      if (await shmFile.exists()) {
        await shmFile.copy('${rawSnapshot.path}-shm');
      }

      // 2. نسخة مضغوطة خفيفة جداً (GZIP-9) وحذف النسخ المضغوطة القديمة
      final compactTarget = File(
        p.join(
          preUpdateDir.path,
          'pre_update_v${currentVersion}_${DateTime.now().millisecondsSinceEpoch}.pharmaos_backup',
        ),
      );
      await CompactBackupBuilder.buildCompactBackup(
        sourceDbFile: dbFile,
        targetFile: compactTarget,
      );
      await CompactBackupBuilder.pruneRollingBackupsInDirectory(
        preUpdateDir,
        keepFile: compactTarget,
        maxKeep: CompactBackupBuilder.defaultRollingKeepCount,
        extensions: const ['.pharmaos_backup'],
      );

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefLastPreUpdateBackup, rawSnapshot.path);

      // 3. إرسال نسخة سحابية خفيفة (Google Drive + Supabase + Telegram) بشكل غير معطّل
      try {
        await MultiDestinationBackupService.performFullBackup()
            .timeout(const Duration(seconds: 12));
      } catch (_) {}

      debugPrint('✅ Pre-update safety backup ready: ${rawSnapshot.path}');
      return rawSnapshot.path;
    } catch (e) {
      debugPrint('Safety backup error: $e');
      return null;
    }
  }

  /// التحقق من وجود نسخة احتياطية لما قبل آخر تحديث
  static Future<File?> getLatestPreUpdateBackup() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedPath = prefs.getString(_prefLastPreUpdateBackup);
      if (savedPath != null && savedPath.isNotEmpty) {
        final f = File(savedPath);
        if (await f.exists()) return f;
      }
      final docsDir = await getApplicationDocumentsDirectory();
      final fallback = File(
        p.join(docsDir.path, 'PharmaOS_Backups', 'pre_update', 'latest_pre_update.db'),
      );
      if (await fallback.exists()) return fallback;
    } catch (_) {}
    return null;
  }

  /// استعادة النسخة الاحتياطية الشاملة لما قبل التحديث عبر PowerShell UTF-8 BOM ثم إعادة تشغيل النظام
  static Future<bool> restoreLatestPreUpdateBackup() async {
    try {
      final backupFile = await getLatestPreUpdateBackup();
      final targetDb = await _resolveDatabaseFile();
      if (backupFile == null || targetDb == null) return false;

      final tempDir = await getTemporaryDirectory();
      final restoreScript = File(p.join(tempDir.path, 'pharmaos_restore_db.ps1'));
      final exePath = Platform.resolvedExecutable;
      final appDir = File(exePath).parent.path;

      final qBackup = _psSingleQuote(backupFile.path);
      final qTarget = _psSingleQuote(targetDb.path);
      final qExe = _psSingleQuote(exePath);
      final qApp = _psSingleQuote(appDir);

      final script = '''
\$targetPid = $pid
for (\$i = 0; \$i -lt 16; \$i++) {
  if (-not (Get-Process -Id \$targetPid -ErrorAction SilentlyContinue)) { break }
  Start-Sleep -Milliseconds 500
}
Stop-Process -Id \$targetPid -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 800
Copy-Item -LiteralPath '$qBackup' -Destination '$qTarget' -Force
if (Test-Path -LiteralPath '$qBackup-wal') { Copy-Item -LiteralPath '$qBackup-wal' -Destination '$qTarget-wal' -Force -ErrorAction SilentlyContinue }
if (Test-Path -LiteralPath '$qBackup-shm') { Copy-Item -LiteralPath '$qBackup-shm' -Destination '$qTarget-shm' -Force -ErrorAction SilentlyContinue }
if (Test-Path -LiteralPath '$qExe') { Start-Process -FilePath '$qExe' -WorkingDirectory '$qApp' }
Start-Sleep -Milliseconds 400
Remove-Item -LiteralPath \$MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue
''';

      await restoreScript.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(script)], flush: true);
      await Process.start(
        'powershell.exe',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', restoreScript.path],
        mode: ProcessStartMode.detached,
      );
      exit(0);
    } catch (e) {
      debugPrint('Restore pre-update backup error: $e');
      return false;
    }
  }

  /// التحقق من وجود تنزيل جزئي سابق محفوظ لهذا الإصدار (لاستئناف التنزيل من حيث توقف حتى بعد إغلاق النافذة/الجهاز)
  static Future<int> getExistingPartialBytes(AppUpdateInfo update, {Directory? updatesDirOverride}) async {
    try {
      final updateDir = updatesDirOverride ?? await AppStoragePaths.getPendingUpdatesDir();
      final partFile = File(p.join(updateDir.path, 'pharmaos_update_${update.version}.zip.part'));
      if (await partFile.exists()) {
        return await partFile.length();
      }
      final doneZip = File(p.join(updateDir.path, 'pharmaos_update_${update.version}.zip'));
      if (await doneZip.exists()) {
        return await doneZip.length();
      }
    } catch (_) {}
    return 0;
  }

  /// التحقق الفعلي من سلامة ملف ZIP واحتوائه على pharmaos.exe قبل إغلاق النظام للتثبيت
  static Future<bool> verifyUpdateZipPackage(File zipFile) async {
    try {
      if (!await zipFile.exists() || await zipFile.length() < 64) {
        return false;
      }
      final bytes = await zipFile.readAsBytes();
      if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
        return false;
      }
      final archive = ZipDecoder().decodeBytes(bytes, verify: true);
      if (archive.isEmpty) return false;
      final hasExe = archive.any((f) => f.isFile && f.name.toLowerCase().endsWith('pharmaos.exe'));
      return hasExe;
    } catch (e) {
      debugPrint('❌ verifyUpdateZipPackage failed: $e');
      return false;
    }
  }

  /// تنزيل حزمة التحديث مع حفظ تقدّم دائم في AppData واستئناف فوري (HTTP Range Resume) من حيث توقف
  static Future<File?> downloadUpdatePackage(
    AppUpdateInfo update, {
    Function(double progress, int downloadedBytes, int totalBytes)? onProgress,
    Function(String stage)? onStage,
    Directory? updatesDirOverride,
    bool skipSafetyBackup = false,
  }) async {
    try {
      // 1. أخذ نسخة احتياطية شاملة للأمان التام قبل لمس أي ملف
      if (!skipSafetyBackup) {
        await createSafetyBackupBeforeUpdate(onStage: onStage);
      }

      // مجلد ثابت داخل AppData (لا يُحذف عند إعادة التشغيل، ليحفظ التقدم ويستكمل من حيث توقف!)
      final updateDir = updatesDirOverride ?? await AppStoragePaths.getPendingUpdatesDir();
      if (!await updateDir.exists()) {
        await updateDir.create(recursive: true);
      }

      // تنظيف أي ملفات إصدارات أقدم مختلفة عن الإصدار الحالي المطلوب
      await for (final entity in updateDir.list()) {
        if (entity is File && !p.basename(entity.path).contains(update.version)) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }

      final partFile = File(p.join(updateDir.path, 'pharmaos_update_${update.version}.zip.part'));
      final zipFile = File(p.join(updateDir.path, 'pharmaos_update_${update.version}.zip'));

      // إذا كان الملف قد اكتمل تنزيله مسبقاً وسليماً 100% -> لا نعيد التنزيل أبداً!
      if (await zipFile.exists() && await verifyUpdateZipPackage(zipFile)) {
        final len = await zipFile.length();
        onStage?.call('حزمة التحديث جاهزة ومُتحقق منها بالفعل (100%) — جاري التثبيت...');
        onProgress?.call(1.0, len, len);
        return zipFile;
      } else if (await zipFile.exists()) {
        try {
          await zipFile.delete();
        } catch (_) {}
      }

      int expectedTotal = update.packageSizeBytes;
      final initialExisting = await partFile.exists() ? await partFile.length() : 0;
      if (initialExisting > 0) {
        final pctStr = expectedTotal > 0
            ? ' (${((initialExisting / expectedTotal) * 100).clamp(0, 99).toStringAsFixed(0)}%)'
            : '';
        onStage?.call('جاري استئناف تنزيل التحديث من حيث توقف$pctStr...');
      } else {
        onStage?.call('جاري الاتصال بسيرفر التحديثات وتنزيل الحزمة...');
      }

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
          final uri = Uri.parse(update.downloadUrl);
          final request = await client.getUrl(uri);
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
            debugPrint('❌ Update download HTTP ${response.statusCode} (attempt $attempt)');
            if (attempt == maxAttempts) return null;
            await Future.delayed(const Duration(seconds: 2));
            continue;
          }

          final isResumed = response.statusCode == 206 && existingBytes > 0;
          if (!isResumed) {
            existingBytes = 0;
          }

          if (response.contentLength > 0) {
            final computedTotal = isResumed
                ? existingBytes + response.contentLength
                : response.contentLength;
            if (computedTotal > 0) expectedTotal = computedTotal;
          }

          int downloadedBytes = existingBytes;
          if (onProgress != null && expectedTotal > 0 && downloadedBytes > 0) {
            onProgress(
              (downloadedBytes / expectedTotal).clamp(0.0, 1.0),
              downloadedBytes,
              expectedTotal,
            );
          }

          sink = partFile.openWrite(mode: isResumed ? FileMode.append : FileMode.write);
          final chunkStream = response.timeout(const Duration(seconds: 30));
          await for (final chunk in chunkStream) {
            sink.add(chunk);
            downloadedBytes += chunk.length;
            if (onProgress != null) {
              final progress = expectedTotal > 0
                  ? (downloadedBytes / expectedTotal).clamp(0.0, 1.0)
                  : 0.0;
              onProgress(progress, downloadedBytes, expectedTotal);
            }
          }
          await sink.flush();
          await sink.close();
          sink = null;

          if (expectedTotal <= 0 || downloadedBytes >= expectedTotal) {
            break;
          }
        } catch (e) {
          debugPrint('⚠️ Download interrupted (attempt $attempt/$maxAttempts): $e');
          try {
            await sink?.flush();
            await sink?.close();
          } catch (_) {}
          if (attempt == maxAttempts) return null;
          final currentLen = await partFile.exists() ? await partFile.length() : 0;
          final pct = expectedTotal > 0
              ? ((currentLen / expectedTotal) * 100).clamp(0, 100).toStringAsFixed(0)
              : '0';
          onStage?.call('تذبذب الإنترنت — تم حفظ التقدم عند $pct% وجاري الاستكمال تلقائياً...');
          await Future.delayed(const Duration(seconds: 2));
        } finally {
          client.close(force: true);
        }
      }

      if (!await partFile.exists() || await partFile.length() == 0) {
        return null;
      }

      // التحقق من بصمة SHA-256 إن توفرت
      if (update.sha256 != null && update.sha256!.trim().isNotEmpty) {
        onStage?.call('جاري التحقق من سلامة ملف التحديث (SHA-256)...');
        final digest = await sha256.bind(partFile.openRead()).first;
        if (digest.toString().toLowerCase() != update.sha256!.trim().toLowerCase()) {
          debugPrint('❌ SHA-256 mismatch! Expected ${update.sha256}, got $digest');
          await partFile.delete();
          return null;
        }
      }

      // التحقق الفعلي من سلامة الأرشيف ووجود pharmaos.exe قبل إغلاق النظام
      onStage?.call('جاري فحص سلامة ملفات التحديث قبل التثبيت...');
      if (!await verifyUpdateZipPackage(partFile)) {
        debugPrint('❌ Downloaded update package is invalid or missing pharmaos.exe');
        await partFile.delete();
        return null;
      }

      if (await zipFile.exists()) await zipFile.delete();
      await partFile.rename(zipFile.path);
      return zipFile;
    } catch (e) {
      debugPrint('Error downloading update package: $e');
      return null;
    }
  }

  /// هل يعمل النظام حالياً من داخل مجلد مؤقت لبرنامج فك ضغط (مثل تشغيله من داخل WinRAR دون فك الضغط)؟
  static bool isRunningInsideArchiveTemp() {
    final lower = Platform.resolvedExecutable.toLowerCase();
    return lower.contains(r'\temp\rar$') ||
        lower.contains(r'\temp\7z') ||
        lower.contains(r'\temp\wzse');
  }

  static String _psSingleQuote(String value) => value.replaceAll("'", "''");

  /// بناء سكريبت PowerShell الاحترافي للتحديث:
  /// - يستخدم robocopy لاستبدال كل الملفات والمجلدات المتداخلة (بما فيها data\flutter_assets و data\app.so و DLLs)
  ///   بدقة 100% دون خطأ PowerShell 5.1 Copy-Item (data\data) ومع إعادة محاولة فورية للملفات المقفلة
  /// - يحفظ قاعدة البيانات pharmaos_secure.db ومجلدات النسخ بالكامل
  /// - يعيد فتح pharmaos.exe تلقائياً ومؤكداً بعد التحديث مع بديل explorer/cmd start
  static String buildPowerShellUpdaterScript({
    required int targetPid,
    required String exePath,
    required String appDir,
    required String zipPath,
    required String stagingDir,
    required String rollbackDir,
    required String logPath,
  }) {
    final qExe = _psSingleQuote(exePath);
    final qApp = _psSingleQuote(appDir);
    final qZip = _psSingleQuote(zipPath);
    final qStage = _psSingleQuote(stagingDir);
    final qRoll = _psSingleQuote(rollbackDir);
    final qLog = _psSingleQuote(logPath);

    return '''
\$ErrorActionPreference = 'Stop'
\$Host.UI.RawUI.WindowTitle = 'PharmaOS Auto Updater'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

\$targetPid = $targetPid
\$exePath   = '$qExe'
\$appDir    = '$qApp'
\$zipPath   = '$qZip'
\$stage     = '$qStage'
\$rollback  = '$qRoll'
\$logPath   = '$qLog'
\$updateApplied = \$false

function Write-Log([string]\$msg) {
  \$line = "[\$(Get-Date -Format 'HH:mm:ss')] \$msg"
  Write-Host \$line
  Add-Content -Path \$logPath -Value \$line -Encoding UTF8 -ErrorAction SilentlyContinue
}

function Sync-DirectoryFiles([string]\$src, [string]\$dst) {
  # robocopy يضمن استبدال كل المجلدات المتداخلة مثل data\\app.so و data\\flutter_assets بدون إنشاء data\\data!
  \$rcArgs = @(
    \$src, \$dst,
    '/E', '/IS', '/IT',
    '/XF', '*.db', '*.db-wal', '*.db-shm', '*.sqlite', '*.pharmaos_backup',
    '/XD', 'backups', 'backups_local', 'build_backups', 'pending_updates',
    '/R:6', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP'
  )
  & robocopy.exe @rcArgs | Out-Null
  \$rc = \$LASTEXITCODE
  Write-Log "robocopy exit code: \$rc"
  if (\$rc -ge 8) {
    throw "robocopy failed with exit code \$rc"
  }
}

Write-Log '=== PharmaOS Auto Updater Started ==='
Write-Log "AppDir=\$appDir | Exe=\$exePath | PID=\$targetPid"

# 1. انتظار إغلاق البرنامج بحد أقصى 10 ثوانٍ ثم إغلاقه إجبارياً لتحرير أقفال DLLs
for (\$i = 0; \$i -lt 20; \$i++) {
  \$p = Get-Process -Id \$targetPid -ErrorAction SilentlyContinue
  if (-not \$p) { break }
  Start-Sleep -Milliseconds 500
}
\$stillRunning = Get-Process -Id \$targetPid -ErrorAction SilentlyContinue
if (\$stillRunning) {
  Write-Log 'Force stopping remaining PharmaOS process...'
  Stop-Process -Id \$targetPid -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 1200
}
Get-Process -Name 'pharmaos' -ErrorAction SilentlyContinue | Where-Object {
  try { \$_.Path -eq \$exePath } catch { \$true }
} | ForEach-Object {
  Stop-Process -Id \$_.Id -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Milliseconds 1000

try {
  if (Test-Path -LiteralPath \$stage) { Remove-Item -LiteralPath \$stage -Recurse -Force -ErrorAction SilentlyContinue }
  if (Test-Path -LiteralPath \$rollback) { Remove-Item -LiteralPath \$rollback -Recurse -Force -ErrorAction SilentlyContinue }
  New-Item -ItemType Directory -Path \$stage -Force | Out-Null
  New-Item -ItemType Directory -Path \$rollback -Force | Out-Null

  # 2. حفظ نسخة رجوع سريعة للملفات التنفيذية عبر robocopy (دون لمس قاعدة البيانات)
  Write-Log 'Creating binary rollback snapshot...'
  Sync-DirectoryFiles \$appDir \$rollback

  # 3. فك ضغط حزمة التحديث بأمان
  Write-Log "Extracting update archive: \$zipPath"
  try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    [System.IO.Compression.ZipFile]::ExtractToDirectory(\$zipPath, \$stage)
  } catch {
    Expand-Archive -LiteralPath \$zipPath -DestinationPath \$stage -Force
  }

  \$sourceDir = \$stage
  \$exeCheck = Get-ChildItem -LiteralPath \$stage -Filter 'pharmaos.exe' -Recurse -File | Select-Object -First 1
  if (\$exeCheck) { \$sourceDir = \$exeCheck.DirectoryName }
  Write-Log "Resolved extracted sourceDir: \$sourceDir"

  # 4. استبدال جميع ملفات النظام (بما فيها data\\app.so و flutter_assets و DLLs) مع حماية قاعدة البيانات 100%
  Write-Log "Applying updated files into: \$appDir"
  Sync-DirectoryFiles \$sourceDir \$appDir
  \$updateApplied = \$true
  Write-Log 'Update applied successfully!'
} catch {
  Write-Log "ERROR during update: \$(\$_.Exception.Message)"
  Write-Log 'Restoring previous binaries from rollback...'
  if (Test-Path -LiteralPath \$rollback) {
    try { Sync-DirectoryFiles \$rollback \$appDir } catch { Write-Log "Rollback note: \$(\$_.Exception.Message)" }
  }
} finally {
  if (Test-Path -LiteralPath \$stage) { Remove-Item -LiteralPath \$stage -Recurse -Force -ErrorAction SilentlyContinue }
  # لا نحذف حزمة الـ ZIP إلا إذا تم التثبيت بنجاح 100% حتى لا يضطر المستخدم لإعادة التنزيل!
  if (\$updateApplied -and (Test-Path -LiteralPath \$zipPath)) {
    Remove-Item -LiteralPath \$zipPath -Force -ErrorAction SilentlyContinue
  }
  if (Test-Path -LiteralPath \$rollback) { Remove-Item -LiteralPath \$rollback -Recurse -Force -ErrorAction SilentlyContinue }
}

# 5. إعادة تشغيل pharmaos.exe بشكل مؤكد ومضمون (مع التحقق من التشغيل وبديل explorer/cmd)
if (Test-Path -LiteralPath \$exePath) {
  Write-Log "Relaunching PharmaOS from: \$exePath"
  \$launched = \$false
  try {
    \$proc = Start-Process -FilePath \$exePath -WorkingDirectory \$appDir -PassThru
    Start-Sleep -Milliseconds 1200
    if (\$proc -and (Get-Process -Id \$proc.Id -ErrorAction SilentlyContinue)) {
      \$launched = \$true
      Write-Log "PharmaOS relaunched successfully (PID=\$(\$proc.Id))"
    }
  } catch {
    Write-Log "Start-Process note: \$(\$_.Exception.Message)"
  }
  if (-not \$launched) {
    Write-Log 'Fallback relaunch via cmd start...'
    try {
      Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', 'start', '""', '/D', "\$appDir", "\$exePath") -WindowStyle Hidden
      Start-Sleep -Milliseconds 1200
    } catch {
      Write-Log "Fallback cmd start note: \$(\$_.Exception.Message)"
    }
  }
} else {
  Write-Log 'CRITICAL: pharmaos.exe not found after update!'
}

Start-Sleep -Milliseconds 600
Remove-Item -LiteralPath \$MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue
''';
  }

  /// إغلاق النظام وتثبيت التحديث تلقائياً عبر مشغّل VBS منفصل تماماً عن عملية التطبيق (يمنع قتل المحدّث عند exit(0)!)
  static Future<bool> applyUpdateAndRestart(File zipFile) async {
    try {
      if (isRunningInsideArchiveTemp()) {
        debugPrint('⚠️ Cannot self-update while running inside WinRAR/7-Zip temp folder.');
        return false;
      }

      if (!await verifyUpdateZipPackage(zipFile)) {
        debugPrint('❌ Refusing to apply invalid update archive.');
        return false;
      }

      final exePath = Platform.resolvedExecutable;
      final appDir = File(exePath).parent.path;
      final tempDir = await getTemporaryDirectory();
      final stagingDir = p.join(tempDir.path, 'pharmaos_update_stage');
      final rollbackDir = p.join(tempDir.path, 'pharmaos_update_rollback');
      final logPath = p.join(tempDir.path, 'pharmaos_update_log.txt');
      final scriptFile = File(p.join(tempDir.path, 'pharmaos_apply_update.ps1'));
      final vbsLauncher = File(p.join(tempDir.path, 'pharmaos_launch_updater.vbs'));
      final zipPath = zipFile.path;

      final scriptContent = buildPowerShellUpdaterScript(
        targetPid: pid,
        exePath: exePath,
        appDir: appDir,
        zipPath: zipPath,
        stagingDir: stagingDir,
        rollbackDir: rollbackDir,
        logPath: logPath,
      );

      // كتابة السكريبت بـ UTF-8 BOM لضمان قراءة المسارات العربية 100% في Windows PowerShell 5.1
      final utf8WithBom = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(scriptContent)];
      await scriptFile.writeAsBytes(utf8WithBom, flush: true);

      // مشغّل VBS بترميز UTF-16 LE مع BOM لدعم أسماء مستخدمي ويندوز العربية 100% ومنع قتل المحدّث عند exit(0)
      final escapedPs1 = scriptFile.path.replaceAll('"', '""');
      final vbsContent =
          'Set sh = CreateObject("WScript.Shell")\r\n'
          'sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -File ""$escapedPs1""", 1, False\r\n';
      final utf16LeBom = <int>[0xFF, 0xFE];
      for (final unit in vbsContent.codeUnits) {
        utf16LeBom.add(unit & 0xFF);
        utf16LeBom.add((unit >> 8) & 0xFF);
      }
      await vbsLauncher.writeAsBytes(utf16LeBom, flush: true);

      await Process.start(
        'wscript.exe',
        [vbsLauncher.path],
        mode: ProcessStartMode.detached,
      );

      // مهلة قصيرة لضمان انفصال عملية المحدّث تماماً قبل إغلاق التطبيق الحالي
      await Future.delayed(const Duration(milliseconds: 500));
      exit(0);
    } catch (e) {
      debugPrint('Error applying update: $e');
      return false;
    }
  }

  /// نافذة التحديث التفاعلية مع شريط التقدم + عداد التحديث التلقائي + مهلة الانتهاء
  static void showUpdateDialog(
    BuildContext context,
    AppUpdateInfo update, {
    bool autoStart = false,
  }) {
    bool isDownloading = false;
    double progress = 0.0;
    String stageText = '';
    String sizeText = '';
    String? errorText;
    int savedPartialBytes = 0;
    bool partialChecked = false;
    int autoCountdown = autoStart ? 6 : 0;
    Timer? countdownTimer;
    bool timerInitialized = false;

    String formatMb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

    showDialog(
      context: context,
      barrierDismissible: !update.isMandatory,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (!partialChecked) {
            partialChecked = true;
            getExistingPartialBytes(update).then((existing) {
              if (existing > 0 && ctx.mounted) {
                setDialogState(() {
                  savedPartialBytes = existing;
                  if (update.packageSizeBytes > 0) {
                    progress = (existing / update.packageSizeBytes).clamp(0.0, 1.0);
                    sizeText = '${formatMb(existing)} / ${formatMb(update.packageSizeBytes)}';
                  }
                });
              }
            });
          }

          Future<void> startUpdateFlow() async {
            countdownTimer?.cancel();
            if (isRunningInsideArchiveTemp()) {
              setDialogState(() {
                autoCountdown = 0;
                isDownloading = false;
                errorText =
                    '⚠️ يبدو أن النظام يعمل حالياً من داخل ملف مضغوط (WinRAR) دون فك الضغط!\nيرجى فك ضغط الملف أولاً إلى مجلد دائم على القرص D أو سطح المكتب ثم فتح النظام والتحديث.';
              });
              return;
            }
            setDialogState(() {
              autoCountdown = 0;
              isDownloading = true;
              if (savedPartialBytes == 0) progress = 0.0;
              errorText = null;
              stageText = savedPartialBytes > 0
                  ? 'جاري استئناف تنزيل التحديث من حيث توقف (${formatMb(savedPartialBytes)})...'
                  : 'جاري أخذ نسخة احتياطية شاملة قبل التحديث...';
            });

            final zip = await downloadUpdatePackage(
              update,
              onStage: (s) {
                if (ctx.mounted) setDialogState(() => stageText = s);
              },
              onProgress: (pVal, dl, tot) {
                if (ctx.mounted) {
                  setDialogState(() {
                    progress = pVal;
                    savedPartialBytes = dl;
                    stageText = 'جاري تنزيل التحديث...';
                    sizeText = tot > 0 ? '${formatMb(dl)} / ${formatMb(tot)}' : formatMb(dl);
                  });
                }
              },
            );

            if (zip != null) {
              if (ctx.mounted) {
                setDialogState(() {
                  progress = 1.0;
                  stageText = 'اكتمل التنزيل وفحص السلامة! جاري تثبيت التحديث وإعادة فتح النظام تلقائياً...';
                });
              }
              await Future.delayed(const Duration(milliseconds: 500));
              final applied = await applyUpdateAndRestart(zip);
              if (!applied && ctx.mounted) {
                setDialogState(() {
                  isDownloading = false;
                  errorText =
                      'تم تنزيل حزمة التحديث وحفظها بالكامل، لكن تعذر تشغيل المثبّت التلقائي. تأكد أن النظام ليس داخل ملف مضغوط وأعد المحاولة.';
                });
              }
            } else if (ctx.mounted) {
              setDialogState(() {
                isDownloading = false;
                errorText = savedPartialBytes > 0
                    ? 'انقطع الإنترنت — تم حفظ التقدم (${formatMb(savedPartialBytes)}) وسيستكمل تلقائياً من حيث توقف عند الضغط مجدداً.'
                    : 'تعذر تنزيل التحديث حالياً. تأكد من الإنترنت وحاول مجدداً.';
              });
            }
          }

          if (autoStart && !timerInitialized) {
            timerInitialized = true;
            countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
              if (!ctx.mounted || isDownloading) {
                t.cancel();
                return;
              }
              if (autoCountdown <= 1) {
                t.cancel();
                startUpdateFlow();
              } else {
                setDialogState(() => autoCountdown -= 1);
              }
            });
          }

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.system_update_alt_rounded, color: Colors.green.shade800),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'تحديث جديد متاح للنظام v${update.version}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        Text(
                          'إصدارك الحالي: v$currentVersion • ${update.remainingWindowLabel.isNotEmpty ? update.remainingWindowLabel : update.releaseDate}',
                          style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 490,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (update.expiresAt != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.timer_outlined, size: 16, color: Colors.amber.shade900),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${update.remainingWindowLabel} (يُحذف تلقائياً من السحابة بعد المهلة لتوفير المساحة)',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.amber.shade900,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const Text(
                      'الميزات والتحسينات الجديدة:',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(maxHeight: 150),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.grey.shade300),
                      ),
                      child: SingleChildScrollView(
                        child: Text(
                          update.changelogArabic,
                          style: const TextStyle(fontSize: 13, height: 1.5),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.blue.shade200),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.shield_outlined, size: 20, color: Colors.blue.shade800),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'أمان 100%: سيتم أخذ نسخة احتياطية شاملة قبل التحديث، وبعد التنزيل سيُغلق النظام ويُثبّت التحديث ويُفتح تلقائياً.',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Colors.blue.shade900,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (autoCountdown > 0 && !isDownloading) ...[
                      const SizedBox(height: 12),
                      Text(
                        'سيبدأ التحديث التلقائي خلال $autoCountdown ثوانٍ... (اضغط "لاحقاً" للتأجيل)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.green.shade800,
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
                              stageText.isNotEmpty ? stageText : 'جاري التحديث...',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ),
                          if (progress > 0)
                            Text(
                              '${(progress * 100).toStringAsFixed(0)}%',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.green.shade800,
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
                          backgroundColor: Colors.grey.shade200,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.green.shade700),
                        ),
                      ),
                      if (sizeText.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          sizeText,
                          style: const TextStyle(fontSize: 11, color: Colors.blueGrey),
                        ),
                      ],
                    ],
                    if (errorText != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        errorText!,
                        style: const TextStyle(
                          color: Colors.red,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                if (!isDownloading && !update.isMandatory)
                  TextButton(
                    onPressed: () {
                      countdownTimer?.cancel();
                      Navigator.pop(ctx);
                    },
                    child: const Text('لاحقاً'),
                  ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.green.shade800),
                  icon: const Icon(Icons.download_rounded),
                  label: Text(isDownloading ? 'جاري التحديث...' : 'تحديث الآن'),
                  onPressed: isDownloading ? null : startUpdateFlow,
                ),
              ],
            ),
          );
        },
      ),
    ).then((_) => countdownTimer?.cancel());
  }
}
