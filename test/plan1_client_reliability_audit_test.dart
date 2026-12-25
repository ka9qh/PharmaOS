import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/di/service_locator.dart';
import 'package:pharmaos/core/models/app_update_info.dart';
import 'package:pharmaos/core/security/password_hasher.dart';
import 'package:pharmaos/core/security/role_guard.dart';
import 'package:pharmaos/core/services/app_storage_paths.dart';
import 'package:pharmaos/core/services/backup_offline_queue_service.dart';
import 'package:pharmaos/core/services/hidden_backup_vault_service.dart';
import 'package:pharmaos/core/services/shift_manager_service.dart';
import 'package:pharmaos/core/services/supabase_cloud_backup_service.dart';
import 'package:pharmaos/core/services/update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Plan 1 — Client Reliability, Drawer Zeroing, Rolling Backups & Resumable OTA', () {
    late AppDatabase db;
    late Directory tempRoot;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await sl.reset();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      sl.registerSingleton<AppDatabase>(db);
      tempRoot = await Directory.systemTemp.createTemp('pharmaos_plan1_test_');
    });

    tearDown(() async {
      await db.close();
      await sl.reset();
      try {
        if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
      } catch (_) {}
    });

    test('1. zeroCashDrawer zeroes BOTH today stats and active shift with manual opening cash under FK ON', () async {
      final adminId = await db.into(db.users).insert(
        UsersCompanion.insert(
          fullName: 'مدير الصيدلية',
          username: 'owner_test',
          passwordHash: PasswordHasher.hash('123456'),
          role: 'owner',
        ),
      );

      // فتح وردية اليوم بعهدة افتتاحية يدوية 25,000 + مبيعات نقدية 15,000
      final shift = await ShiftManagerService.startNewShift(
        expectedOpeningCash: 0.0,
        countedOpeningCash: 25000.0,
        openingVarianceReason: 'عهدة افتتاحية',
        cashierName: 'مدير الصيدلية',
      );
      expect(shift.countedOpeningCash, 25000.0);

      await db.into(db.sales).insert(
        SalesCompanion.insert(
          invoiceNumber: 'INV-P1-001',
          totalAmount: 15000.0,
          paymentMethod: const drift.Value('نقدي'),
          status: const drift.Value('completed'),
          cashierId: drift.Value(adminId),
          createdAt: drift.Value(DateTime.now()),
        ),
      );

      final beforeToday = await ShiftManagerService.calculateTodayFullStats();
      final beforeShift = await ShiftManagerService.getLiveStats();
      expect(beforeToday.expectedCashInDrawer, 15000.0);
      expect(beforeShift.expectedCashInDrawer, 40000.0);

      final res = await ShiftManagerService.zeroCashDrawer(
        actingUserId: adminId,
        actingUserName: 'مدير الصيدلية',
        actingRole: AppRole.owner,
      );
      expect(res.newBalance, 0.0);
      expect(res.withdrawnAmount, 15000.0);

      final afterToday = await ShiftManagerService.calculateTodayFullStats();
      final afterShift = await ShiftManagerService.getLiveStats();
      expect(afterToday.expectedCashInDrawer, 0.0);
      expect(afterShift.expectedCashInDrawer, 0.0);

      final logs = await (db.select(db.auditLogs)
            ..where((l) => l.actionType.equals('CASH_DRAWER_ZEROED')))
          .get();
      expect(logs.length, 1);
      expect(logs.first.userId, adminId);
    });

    test('2. Hidden backups path + 14 local rolling backups + 3 cloud rolling days + latest-only pending queue', () async {
      expect(SupabaseCloudBackupService.rollingCloudKeepCount, 3);

      final hiddenDir = await AppStoragePaths.getHiddenBackupsDir(baseDirOverride: tempRoot);
      expect(await hiddenDir.exists(), isTrue);
      expect(p.basename(hiddenDir.path), 'backups');

      // إنشاء 17 ملف نسخة محلية بتواريخ مختلفة والتأكد من اختيار الأحدث فقط وحذف ما زاد عن 14
      for (int i = 1; i <= 17; i++) {
        final f = File(p.join(hiddenDir.path, 'backup_$i.pharmaos_backup'));
        await f.writeAsBytes(utf8.encode('dummy_$i'));
        await f.setLastModified(DateTime(2026, 12, i, 10, 0));
      }

      final newest = await BackupOfflineQueueService.selectNewestAndPruneDir(hiddenDir);
      expect(newest, isNotNull);
      expect(p.basename(newest!.path), 'backup_17.pharmaos_backup');

      final remaining = await hiddenDir
          .list()
          .where((e) => e is File && e.path.endsWith('.pharmaos_backup'))
          .toList();
      expect(remaining.length, 14);

      // التحقق أن طابور الانتظار يحتفظ بأحدث نسخة واحدة فقط مع حفظ حالة الاستئناف (Supabase vs Telegram)
      await BackupOfflineQueueService.enqueueBackup(PendingBackup(
        filePath: p.join(hiddenDir.path, 'backup_16.pharmaos_backup'),
        fileHash: 'h16',
        fileName: 'backup_16.pharmaos_backup',
        fileSizeBytes: 100,
        triggerReason: 'old',
        needSupabase: true,
        needTelegram: true,
      ));
      await BackupOfflineQueueService.enqueueBackup(PendingBackup(
        filePath: newest.path,
        fileHash: 'h17',
        fileName: 'backup_17.pharmaos_backup',
        fileSizeBytes: 200,
        triggerReason: 'latest',
        needSupabase: false,
        needTelegram: true,
      ));

      final queued = await BackupOfflineQueueService.getPendingBackups();
      expect(queued.length, 1);
      expect(queued.first.fileName, 'backup_17.pharmaos_backup');
      expect(queued.first.needSupabase, isFalse);
      expect(queued.first.needTelegram, isTrue);
    });

    test('3. Windows OTA resumable download (HTTP 206 Range Resume) + ZIP verification + robocopy relaunch script', () async {
      // السماح بالاتصال بخادم اختبار محلي (127.0.0.1) داخل TestWidgetsFlutterBinding
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      // إنشاء حزمة ZIP صالحة تحتوي على pharmaos.exe وملف داخل data/
      final archive = Archive()
        ..addFile(ArchiveFile('pharmaos.exe', 2048, List<int>.filled(2048, 0x4D)))
        ..addFile(ArchiveFile('data/app.so', 4096, List<int>.filled(4096, 0x41)));
      final zipBytes = ZipEncoder().encode(archive)!;

      // إنشاء مجلد التحديثات وحفظ النصف الأول في ملف .zip.part (محاكاة انقطاع سابق محفوظ على القرص)
      final updatesDir = Directory(p.join(tempRoot.path, 'pending_updates'));
      await updatesDir.create(recursive: true);
      final half = zipBytes.length ~/ 2;
      final existingPart = File(p.join(updatesDir.path, 'pharmaos_update_1.0.99.zip.part'));
      await existingPart.writeAsBytes(zipBytes.sublist(0, half), flush: true);

      // خادم محلي يتحقق من وصول ترويسة Range الصحيحة ويستكمل النصف المتبقي بـ HTTP 206 Partial Content
      int requestCount = 0;
      bool sawRangeHeader = false;
      int requestedStartByte = -1;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        requestCount++;
        final range = req.headers.value(HttpHeaders.rangeHeader);
        if (range != null && range.startsWith('bytes=')) {
          sawRangeHeader = true;
          requestedStartByte = int.parse(range.substring(6).split('-').first);
          final slice = zipBytes.sublist(requestedStartByte);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.contentLength = slice.length;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $requestedStartByte-${zipBytes.length - 1}/${zipBytes.length}',
          );
          req.response.add(slice);
          await req.response.close();
        } else {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentLength = zipBytes.length;
          req.response.add(zipBytes);
          await req.response.close();
        }
      });

      try {
        final updateInfo = AppUpdateInfo(
          version: '1.0.99',
          buildNumber: 99,
          downloadUrl: 'http://127.0.0.1:${server.port}/update.zip',
          releaseDate: '2026-12-25',
          changelogArabic: 'اختبار الاستئناف',
          packageSizeBytes: zipBytes.length,
        );

        expect(
          await UpdateService.getExistingPartialBytes(updateInfo, updatesDirOverride: updatesDir),
          half,
        );

        final downloaded = await UpdateService.downloadUpdatePackage(
          updateInfo,
          updatesDirOverride: updatesDir,
          skipSafetyBackup: true,
        );

        expect(downloaded, isNotNull);
        expect(requestCount, 1);
        expect(sawRangeHeader, isTrue);
        expect(requestedStartByte, half);
        expect(await downloaded!.length(), zipBytes.length);
        expect(await UpdateService.verifyUpdateZipPackage(downloaded), isTrue);

        // ملف غير صالح (HTML / تالف) يجب رفضه قبل الإغلاق
        final badZip = File(p.join(tempRoot.path, 'bad.zip'));
        await badZip.writeAsString('<html>502 Bad Gateway</html>');
        expect(await UpdateService.verifyUpdateZipPackage(badZip), isFalse);

        // التحقق من سكريبت التحديث PowerShell (robocopy + حماية قواعد البيانات + إعادة التشغيل المؤكدة)
        final psScript = UpdateService.buildPowerShellUpdaterScript(
          targetPid: 12345,
          exePath: r'C:\PharmaOS\pharmaos.exe',
          appDir: r'C:\PharmaOS',
          zipPath: downloaded.path,
          stagingDir: p.join(tempRoot.path, 'stage'),
          rollbackDir: p.join(tempRoot.path, 'rollback'),
          logPath: p.join(tempRoot.path, 'update.log'),
        );
        expect(psScript.contains('robocopy.exe'), isTrue);
        expect(psScript.contains('*.db'), isTrue);
        expect(psScript.contains('Start-Process -FilePath \$exePath'), isTrue);
        expect(psScript.contains("'cmd.exe'"), isTrue);
      } finally {
        HttpOverrides.global = prevOverrides;
        await server.close(force: true);
      }
    });

    test('4. Hidden compressed permanent vault stores 20+ backups without pruning, deduplicates MD5 & restores after Desktop delete', () async {
      final desktopSim = Directory(p.join(tempRoot.path, 'Desktop_PharmaOS_Backups'));
      await desktopSim.create(recursive: true);

      // أرشفة 20 نسخة مختلفة + 2 نسخة مكررة بنفس المحتوى
      File? lastVaultZip;
      for (int i = 1; i <= 20; i++) {
        final f = File(p.join(desktopSim.path, 'backup_day_$i.pharmaos_backup'));
        await f.writeAsBytes(utf8.encode('PHARMAOS_SNAPSHOT_PAYLOAD_DAY_$i' * 20));
        lastVaultZip = await HiddenBackupVaultService.archiveBackupToHiddenVault(
          f,
          baseDirOverride: tempRoot,
        );
      }
      // محاولة أرشفة نسخة مطابقة لليوم 20 (يجب منع التكرار بـ MD5!)
      final dup = File(p.join(desktopSim.path, 'backup_day_20_dup.pharmaos_backup'));
      await dup.writeAsBytes(utf8.encode('PHARMAOS_SNAPSHOT_PAYLOAD_DAY_20' * 20));
      await HiddenBackupVaultService.archiveBackupToHiddenVault(dup, baseDirOverride: tempRoot);

      expect(lastVaultZip, isNotNull);
      expect(await lastVaultZip!.exists(), isTrue);

      // حذف جميع الملفات من مجلد سطح المكتب الظاهر للعميل
      await desktopSim.delete(recursive: true);

      // التحقق أن جميع الـ 20 نسخة ما زالت محفوظة في الأرشيف المخفي المضغوط (بدون تكرار للنسخة 21) وقابلة للاستخراج!
      final vaultEntries = await HiddenBackupVaultService.listVaultEntries(baseDirOverride: tempRoot);
      expect(vaultEntries.length, 20);
      final day1 = vaultEntries.firstWhere((e) => e.entryName == 'backup_day_1.pharmaos_backup');
      final extracted = await HiddenBackupVaultService.extractEntryToTempFile(day1.virtualPath);
      expect(extracted, isNotNull);
      expect(await extracted!.readAsString(), 'PHARMAOS_SNAPSHOT_PAYLOAD_DAY_1' * 20);
      await extracted.delete();
    });
  });
}
