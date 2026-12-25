import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/di/service_locator.dart';
import 'package:pharmaos/core/models/tenant_config.dart';
import 'package:pharmaos/core/security/audit_logger.dart';
import 'package:pharmaos/core/services/cloud_sync_service.dart';
import 'package:pharmaos/core/services/device_branch_manager_service.dart';
import 'package:pharmaos/core/services/license_service.dart';
import 'package:pharmaos/features/settings/data/datasources/settings_datasource.dart';
import 'package:pharmaos/features/settings/data/repositories/settings_repository_impl.dart';
import 'package:pharmaos/features/settings/domain/entities/settings_entity.dart';
import 'package:pharmaos/features/settings/domain/repositories/settings_repository.dart';

void main() {
  late AppDatabase db;
  late Directory tempVaultDir;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    tempVaultDir = await Directory.systemTemp.createTemp('pharmaos_profile_test_');

    await sl.reset();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sl.registerSingleton<AppDatabase>(db);
    final auditLogger = AuditLogger(db);
    sl.registerSingleton<AuditLogger>(auditLogger);
    sl.registerSingleton<SettingsRepository>(
      SettingsRepositoryImpl(
        dataSource: SettingsDataSource(db),
        auditLogger: auditLogger,
      ),
    );

    LicenseService.clearMemoryCacheForTesting();
    LicenseService.testVaultDirOverride = tempVaultDir;
    LicenseService.testHardwareIdOverride = 'TEST-HW-ONLINE-PROFILE-001';

    await LicenseService.saveTenantConfig(
      const TenantConfig(
        pharmacyId: '466',
        pharmacyName: 'صيدلية الربيع العربي',
        licenseKey: 'PHOS-TEST-KEY-466',
        branchId: '16',
        branchName: 'الفرع الرئيسي',
        deviceId: 'TEST-HW-ONLINE-PROFILE-001',
        isCloudSyncEnabled: true,
        isActivated: true,
        licenseType: 'multi_branch',
      ),
    );
    await sl<SettingsRepository>().save(
      const PharmacySettings(
        pharmacyName: 'صيدلية الربيع العربي',
        pharmacyPhone: '777111222',
      ),
    );
  });

  tearDown(() async {
    CloudSyncService.testOnlineCheckOverride = null;
    CloudSyncService.testProfileRpcOverride = null;
    DeviceBranchManagerService.testOnlineCheckOverride = null;
    DeviceBranchManagerService.testCloudPostOverride = null;
    LicenseService.testVaultDirOverride = null;
    LicenseService.testHardwareIdOverride = null;
    LicenseService.clearMemoryCacheForTesting();
    await db.close();
    await sl.reset();
    if (await tempVaultDir.exists()) {
      await tempVaultDir.delete(recursive: true);
    }
  });

  test('1. Offline pharmacy profile edit is strictly blocked with zero local mutation', () async {
    bool rpcCalled = false;
    CloudSyncService.testOnlineCheckOverride = () async => false;
    CloudSyncService.testProfileRpcOverride = (uri, headers, body) async {
      rpcCalled = true;
      return http.Response('{}', 200);
    };

    final res = await CloudSyncService.updatePharmacyProfileOnline(
      pharmacyName: 'اسم جديد أوفلاين',
      pharmacyPhone: '777999888',
    );

    expect(res.ok, isFalse);
    expect(res.isOffline, isTrue);
    expect(rpcCalled, isFalse);

    final settings = await sl<SettingsRepository>().load();
    final tenant = await LicenseService.getTenantConfig();
    expect(settings.pharmacyName, equals('صيدلية الربيع العربي'));
    expect(settings.pharmacyPhone, equals('777111222'));
    expect(tenant.pharmacyName, equals('صيدلية الربيع العربي'));
  });

  test('2. Online pharmacy profile edit syncs to Supabase RPC first and preserves license integrity', () async {
    Uri? capturedUri;
    Map<String, String>? capturedHeaders;
    Map<String, dynamic>? capturedBody;

    CloudSyncService.testOnlineCheckOverride = () async => true;
    CloudSyncService.testProfileRpcOverride = (uri, headers, body) async {
      capturedUri = uri;
      capturedHeaders = headers;
      capturedBody = Map<String, dynamic>.from(jsonDecode(body) as Map);
      return http.Response(
        jsonEncode({
          'ok': true,
          'pharmacy_id': 466,
          'name': 'صيدلية الربيع العربي الحديثة',
          'phone': '777555444',
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    };

    final res = await CloudSyncService.updatePharmacyProfileOnline(
      pharmacyName: 'صيدلية الربيع العربي الحديثة',
      pharmacyPhone: '777555444',
    );

    expect(res.ok, isTrue);
    expect(capturedUri?.path, endsWith('/rest/v1/rpc/pharmaos_update_pharmacy_profile'));
    expect(capturedHeaders?['x-license-key'], equals('PHOS-TEST-KEY-466'));
    expect(capturedBody?['p_name'], equals('صيدلية الربيع العربي الحديثة'));
    expect(capturedBody?['p_phone'], equals('777555444'));

    final settings = await sl<SettingsRepository>().load();
    final tenant = await LicenseService.getTenantConfig();
    expect(settings.pharmacyName, equals('صيدلية الربيع العربي الحديثة'));
    expect(settings.pharmacyPhone, equals('777555444'));
    expect(tenant.pharmacyName, equals('صيدلية الربيع العربي الحديثة'));
    // ضمان عدم المساس ببيانات الترخيص الحساسة
    expect(tenant.pharmacyId, equals('466'));
    expect(tenant.branchId, equals('16'));
    expect(tenant.licenseKey, equals('PHOS-TEST-KEY-466'));
    expect(tenant.deviceId, equals('TEST-HW-ONLINE-PROFILE-001'));
    expect(tenant.isActivated, isTrue);
  });

  test('3. Cloud rejection (401/404) prevents any local desync or partial save', () async {
    CloudSyncService.testOnlineCheckOverride = () async => true;
    CloudSyncService.testProfileRpcOverride = (uri, headers, body) async {
      return http.Response('{"code":"PGRST202"}', 404);
    };

    final res = await CloudSyncService.updatePharmacyProfileOnline(
      pharmacyName: 'اسم مرفوض سحابياً',
      pharmacyPhone: '777000000',
    );

    expect(res.ok, isFalse);
    expect(res.needsSqlMigration, isTrue);

    final settings = await sl<SettingsRepository>().load();
    final tenant = await LicenseService.getTenantConfig();
    expect(settings.pharmacyName, equals('صيدلية الربيع العربي'));
    expect(settings.pharmacyPhone, equals('777111222'));
    expect(tenant.pharmacyName, equals('صيدلية الربيع العربي'));
  });

  test('4. Cloud Sync remains permanently locked ON (cannot be disabled)', () async {
    await CloudSyncService.setCloudSyncEnabled(false);
    expect(await CloudSyncService.isCloudSyncEnabled(), isTrue);
  });

  test('5. Cloud-linked branch & device creation require internet and block offline writes', () async {
    final initialBranches = (await DeviceBranchManagerService.getBranches()).length;
    final initialDevices = (await DeviceBranchManagerService.getDevices()).length;

    DeviceBranchManagerService.testOnlineCheckOverride = () async => false;

    await expectLater(
      DeviceBranchManagerService.addBranch(name: 'فرع ثاني', code: 'BR2'),
      throwsException,
    );
    await expectLater(
      DeviceBranchManagerService.addDevice(branchId: '16', name: 'كاشير 2'),
      throwsException,
    );

    expect((await DeviceBranchManagerService.getBranches()).length, equals(initialBranches));
    expect((await DeviceBranchManagerService.getDevices()).length, equals(initialDevices));

    // عند توفر الإنترنت وتأكيد Supabase -> ينجح الحفظ
    DeviceBranchManagerService.testOnlineCheckOverride = () async => true;
    DeviceBranchManagerService.testCloudPostOverride = (uri, headers, body) async {
      return http.Response('', 201);
    };

    final createdBranch = await DeviceBranchManagerService.addBranch(
      name: 'فرع التحرير',
      code: 'BR2',
    );
    expect(createdBranch.name, equals('فرع التحرير'));
    expect((await DeviceBranchManagerService.getBranches()).length, equals(initialBranches + 1));
  });
}
