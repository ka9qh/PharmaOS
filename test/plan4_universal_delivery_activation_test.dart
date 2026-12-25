import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/di/service_locator.dart';
import 'package:pharmaos/core/models/tenant_config.dart';
import 'package:pharmaos/core/services/license_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Plan 4 — Universal Delivery & One-Time Offline Activation Continuity', () {
    late AppDatabase db;
    late Directory tempVaultDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await sl.reset();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      sl.registerSingleton<AppDatabase>(db);
      tempVaultDir = await Directory.systemTemp.createTemp('pharmaos_plan4_lic_');
      LicenseService.testVaultDirOverride = tempVaultDir;
      LicenseService.testHardwareIdOverride = 'HW-CLIENT-DEVICE-001';
      LicenseService.testCloudGetOverride = null;
    });

    tearDown(() async {
      LicenseService.testVaultDirOverride = null;
      LicenseService.testHardwareIdOverride = null;
      LicenseService.testCloudGetOverride = null;
      await db.close();
      await sl.reset();
      try {
        if (await tempVaultDir.exists()) await tempVaultDir.delete(recursive: true);
      } catch (_) {}
    });

    test('Already-activated client opens directly OFFLINE across updates without activation screen; foreign device is rejected', () async {
      final activated = TenantConfig(
        pharmacyId: '466',
        pharmacyName: 'صيدلية الربيع العربي',
        licenseKey: 'PHARMA-RABIE-466-VALID',
        branchId: '16',
        branchName: 'الفرع الرئيسي',
        deviceId: 'HW-CLIENT-DEVICE-001',
        isActivated: true,
        subscriptionType: 'lifetime',
      );
      await LicenseService.saveTenantConfig(activated);

      // 1. محاكاة تحديث البرنامج وفقدان SharedPreferences (الاعتماد على ملف الخزنة الدائم في AppData) + انقطاع الإنترنت بالكامل
      SharedPreferences.setMockInitialValues({});
      LicenseService.testCloudGetOverride = (_, __) async =>
          throw const SocketException('Offline — no internet connection');

      expect(await LicenseService.isLicenseValid(checkCloudNow: false), isTrue);
      expect(await LicenseService.verifyLicenseCloudNow(), isTrue);

      // 2. نقل نفس الملف لجهاز آخر مختلف -> يُرفض فوراً وتظهر شاشة التفعيل للجهاز الجديد
      LicenseService.testHardwareIdOverride = 'HW-DIFFERENT-PC-999';
      expect(await LicenseService.isLicenseValid(checkCloudNow: false), isFalse);
    });
  });
}
