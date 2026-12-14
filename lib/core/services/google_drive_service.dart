// خدمة الربط والرفع المباشر إلى Google Drive السحابي عبر OAuth2 الرسمي - PharmaOS
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'cloud_backup_service.dart';

class GoogleDriveService {
  static const String _prefDriveEmail = 'gdrive_connected_email_v1';
  static const String _prefDriveName = 'gdrive_connected_name_v1';
  static const String _prefDriveIsConnected = 'gdrive_is_connected_v1';
  static const String _prefDriveLastUpload = 'gdrive_last_upload_time_v1';
  static const String _prefDriveLastUploadTimestamp = 'gdrive_last_upload_timestamp_v1';
  static const String _prefDriveLastFileUrl = 'gdrive_last_file_url_v1';
  static const String _prefDriveToken = 'gdrive_auth_token_v1';
  static const String _prefOAuthClientId = 'gdrive_oauth_client_id_v1';
  static const String _prefOAuthClientSecret = 'gdrive_oauth_client_secret_v1';

  // مفاتيح OAuth2 الافتراضية (يمكن تعيينها هنا أو إدخالها من واجهة النظام وحفظها)
  static const String _builtInClientId = '';
  static const String _builtInClientSecret = '';

  static const _scopes = [drive.DriveApi.driveFileScope];

  static Future<ClientId?> _resolveClientId() async {
    final prefs = await SharedPreferences.getInstance();
    final savedId = (prefs.getString(_prefOAuthClientId) ?? '').trim();
    final savedSecret = (prefs.getString(_prefOAuthClientSecret) ?? '').trim();

    final cid = savedId.isNotEmpty ? savedId : _builtInClientId.trim();
    final csec = savedSecret.isNotEmpty ? savedSecret : _builtInClientSecret.trim();

    if (cid.isEmpty || csec.isEmpty || cid.startsWith('YOUR_')) {
      return null;
    }
    return ClientId(cid, csec);
  }

  static Future<bool> hasValidOAuthCredentials() async {
    return (await _resolveClientId()) != null;
  }

  static Future<({String clientId, String clientSecret})> getSavedOAuthCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      clientId: (prefs.getString(_prefOAuthClientId) ?? _builtInClientId).trim(),
      clientSecret: (prefs.getString(_prefOAuthClientSecret) ?? _builtInClientSecret).trim(),
    );
  }

  static Future<void> saveOAuthCredentials({
    required String clientId,
    required String clientSecret,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefOAuthClientId, clientId.trim());
    await prefs.setString(_prefOAuthClientSecret, clientSecret.trim());
  }

  // التحقق الحقيقي من وجود توكن OAuth2 رسمي محفوظ من Google
  static Future<bool> isConnected() async {
    final prefs = await SharedPreferences.getInstance();
    final isConn = prefs.getBool(_prefDriveIsConnected) ?? false;
    final token = prefs.getString(_prefDriveToken);
    return isConn && token != null && token.isNotEmpty;
  }

  static Future<Map<String, dynamic>> getDriveInfo() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_prefDriveToken) ?? '';
    final isRealConnected = (prefs.getBool(_prefDriveIsConnected) ?? false) && token.isNotEmpty;
    return {
      'isConnected': isRealConnected,
      'email': isRealConnected ? (prefs.getString(_prefDriveEmail) ?? '') : '',
      'displayName': isRealConnected ? (prefs.getString(_prefDriveName) ?? '') : '',
      'lastUpload': isRealConnected ? (prefs.getString(_prefDriveLastUpload) ?? 'لم يتم بعد') : 'لم يتم بعد',
      'lastFileUrl': isRealConnected ? (prefs.getString(_prefDriveLastFileUrl) ?? '') : '',
      'hasOAuthConfig': await hasValidOAuthCredentials(),
    };
  }

  static Future<AccessCredentials?> _getSavedCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    final tokenJson = prefs.getString(_prefDriveToken);
    if (tokenJson == null || tokenJson.isEmpty) return null;
    try {
      final map = jsonDecode(tokenJson) as Map<String, dynamic>;
      return AccessCredentials.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  static Future<AuthClient?> _getAuthenticatedClient() async {
    final clientId = await _resolveClientId();
    final creds = await _getSavedCredentials();
    if (clientId == null || creds == null) return null;
    try {
      return autoRefreshingClient(clientId, creds, http.Client());
    } catch (_) {
      return null;
    }
  }

  /// ربط وتسجيل الدخول الرسمي بحساب Google Drive عبر شاشة تسجيل دخول Google في المتصفح (OAuth2)
  static Future<CloudBackupResult> connectGoogleAccount({
    String email = '',
  }) async {
    final clientId = await _resolveClientId();
    if (clientId == null) {
      return CloudBackupResult(
        success: false,
        message: 'لم يتم إدخال مفاتيح Google Cloud OAuth (Client ID و Client Secret) بعد.\n'
            'اضغط زر "إعداد مفاتيح Google OAuth" لإدخالهما مرة واحدة، وبعدها ستفتح شاشة تسجيل دخول Google الرسمية في المتصفح تلقائياً.',
      );
    }

    AuthClient? client;
    try {
      // يفتح شاشة تسجيل الدخول الرسمية من Google في المتصفح وينتظر موافقة المستخدم
      client = await clientViaUserConsent(clientId, _scopes, (url) async {
        final uri = Uri.parse(url);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } else {
          debugPrint('يرجى فتح الرابط التالي لتسجيل الدخول بـ Google: $url');
        }
      });

      final driveApi = drive.DriveApi(client);

      // جلب البريد الإلكتروني والاسم الحقيقي المؤكّد مباشرة من خوادم Google
      String verifiedEmail = email.trim();
      String verifiedName = '';
      try {
        final about = await driveApi.about.get($fields: 'user(emailAddress,displayName)');
        if ((about.user?.emailAddress ?? '').isNotEmpty) {
          verifiedEmail = about.user!.emailAddress!;
        }
        if ((about.user?.displayName ?? '').isNotEmpty) {
          verifiedName = about.user!.displayName!;
        }
      } catch (e) {
        debugPrint('Google Drive about.get note: $e');
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefDriveToken, jsonEncode(client.credentials.toJson()));
      await prefs.setBool(_prefDriveIsConnected, true);
      await prefs.setString(_prefDriveEmail, verifiedEmail.isNotEmpty ? verifiedEmail : 'حساب Google موثّق');
      await prefs.setString(_prefDriveName, verifiedName);

      // إنشاء ورفع أول نسخة احتياطية حقيقية للتحقق الفوري
      final backupFile = await CloudBackupService.createPharmacyBackupFile();
      final uploadRes = await uploadToGoogleDrive(backupFile: backupFile);

      if (!uploadRes.success) {
        return CloudBackupResult(
          success: true,
          message: 'تم تسجيل الدخول وتوثيق حساب Google بنجاح ($verifiedEmail) ✓\nلكن تعذر رفع النسخة الأولية: ${uploadRes.message}',
          backupFile: backupFile,
        );
      }

      final accountLabel = verifiedName.isNotEmpty ? '$verifiedName ($verifiedEmail)' : verifiedEmail;
      return CloudBackupResult(
        success: true,
        message: 'تم تسجيل الدخول وربط Google Drive فعلياً بنجاح ✓\nالحساب الموثّق من Google: $accountLabel\nوتم رفع أول نسخة احتياطية مضغوطة داخل مجلد PharmaOS_Backups.',
        backupFile: backupFile,
      );
    } catch (e) {
      return CloudBackupResult(
        success: false,
        message: 'تعذر إتمام تسجيل الدخول عبر Google OAuth2:\n$e',
      );
    } finally {
      client?.close();
    }
  }

  /// إلغاء ربط حساب Google Drive وحذف التوكن
  static Future<void> disconnectGoogleAccount() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefDriveIsConnected, false);
    await prefs.setString(_prefDriveEmail, '');
    await prefs.setString(_prefDriveName, '');
    await prefs.setString(_prefDriveToken, '');
    await prefs.setString(_prefDriveLastFileUrl, '');
  }

  /// إيجاد أو إنشاء مجلد مخصص PharmaOS_Backups داخل Google Drive
  static Future<String?> _ensureBackupFolderId(drive.DriveApi driveApi) async {
    try {
      final list = await driveApi.files.list(
        q: "mimeType = 'application/vnd.google-apps.folder' and name = 'PharmaOS_Backups' and trashed = false",
        $fields: 'files(id, name)',
      );
      if (list.files != null && list.files!.isNotEmpty) {
        return list.files!.first.id;
      }
      final folder = drive.File()
        ..name = 'PharmaOS_Backups'
        ..mimeType = 'application/vnd.google-apps.folder';
      final created = await driveApi.files.create(folder, $fields: 'id');
      return created.id;
    } catch (_) {
      return null;
    }
  }

  /// رفع النسخة الاحتياطية فعلياً إلى Google Drive وحذف النسخ القديمة تلقائياً
  static Future<CloudBackupResult> uploadToGoogleDrive({required File backupFile}) async {
    AuthClient? client;
    try {
      client = await _getAuthenticatedClient();
      if (client == null) {
        return CloudBackupResult(
          success: false,
          message: 'حساب Google Drive غير مرتبط بعد. اضغط "تسجيل الدخول بحساب Google Drive" أولاً.',
        );
      }

      final driveApi = drive.DriveApi(client);
      final folderId = await _ensureBackupFolderId(driveApi);

      final now = DateTime.now();
      final dateFormatted =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

      final fileToUpload = drive.File()
        ..name = p.basename(backupFile.path)
        ..parents = folderId != null ? [folderId] : null;

      final media = drive.Media(backupFile.openRead(), backupFile.lengthSync());
      final created = await driveApi.files.create(
        fileToUpload,
        uploadMedia: media,
        $fields: 'id, name, webViewLink',
      );

      // حذف النسخ الاحتياطية القديمة من Google Drive بعد نجاح الرفع لتفادي امتلاء المساحة
      try {
        final oldFiles = await driveApi.files.list(
          q: "(name contains '.pharmaos_backup' or name contains 'نسخة_أمان_') and trashed = false",
          $fields: 'files(id, name)',
        );
        for (final f in oldFiles.files ?? const <drive.File>[]) {
          if (f.id != null && f.id != created.id) {
            try {
              await driveApi.files.delete(f.id!);
            } catch (_) {}
          }
        }
      } catch (e) {
        debugPrint('Google Drive old backup cleanup note: $e');
      }

      final fileUrl = created.webViewLink ??
          (created.id != null ? 'https://drive.google.com/file/d/${created.id}/view' : 'https://drive.google.com');

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefDriveToken, jsonEncode(client.credentials.toJson()));
      await prefs.setString(_prefDriveLastUpload, dateFormatted);
      await prefs.setInt(_prefDriveLastUploadTimestamp, now.millisecondsSinceEpoch);
      await prefs.setString(_prefDriveLastFileUrl, fileUrl);

      return CloudBackupResult(
        success: true,
        message: 'تم رفع النسخة فعلياً إلى Google Drive (${created.name}) وحذف النسخ القديمة ✓',
        backupFile: backupFile,
      );
    } catch (e) {
      return CloudBackupResult(
        success: false,
        message: 'تعذر الرفع إلى Google Drive: $e',
      );
    } finally {
      client?.close();
    }
  }

  static Future<void> openGoogleDriveInBrowser() async {
    final prefs = await SharedPreferences.getInstance();
    final savedUrl = (prefs.getString(_prefDriveLastFileUrl) ?? '').trim();
    final driveUri = Uri.parse(savedUrl.isNotEmpty ? savedUrl : 'https://drive.google.com');
    if (await canLaunchUrl(driveUri)) {
      await launchUrl(driveUri, mode: LaunchMode.externalApplication);
    }
  }

  static Future<void> openGoogleCloudConsole() async {
    final uri = Uri.parse('https://console.cloud.google.com/apis/credentials');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  static Future<void> triggerAutoSyncIfDue({bool forceClosing = false}) async {
    try {
      final isConn = await isConnected();
      if (!isConn) return;

      final prefs = await SharedPreferences.getInstance();
      final lastSyncMillis = prefs.getInt(_prefDriveLastUploadTimestamp) ?? 0;
      final nowMillis = DateTime.now().millisecondsSinceEpoch;
      final hoursPassed = (nowMillis - lastSyncMillis) / (1000 * 60 * 60);

      if (!forceClosing && hoursPassed < 24) return;

      final file = await CloudBackupService.createPharmacyBackupFile();
      await uploadToGoogleDrive(backupFile: file);
    } catch (_) {}
  }
}
