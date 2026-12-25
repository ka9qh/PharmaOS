// نقطة الدخول الرئيسية لتطبيق PharmaOS
// تفتح شاشة تسجيل الدخول مباشرة وبأقصى سرعة مع التهيئة في الخلفية
// ودعم التقاط الشاشة عبر F9 والزر الصغير

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'app/app.dart';
import 'app/app_router.dart';
import 'core/di/service_locator.dart';
import 'core/services/database_seeder_service.dart';
import 'core/widgets/app_screenshot_wrapper.dart';
import 'core/services/official_date_time_service.dart';
import 'core/services/multi_destination_backup_service.dart';
import 'core/services/cloud_sync_service.dart';
import 'core/widgets/pre_exit_backup_dialog.dart';
import 'core/services/owner_live_sync_service.dart';
import 'core/widgets/owner_floating_notification.dart';
import 'core/services/license_service.dart';
import 'core/services/backup_offline_queue_service.dart';
import 'core/services/connectivity_monitor_service.dart';
import 'core/services/supabase_cloud_backup_service.dart';
import 'core/services/rabie_auto_recovery_service.dart';
import 'features/closing/presentation/widgets/pre_exit_shift_closing_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // ضبط سقف كاش الصور والذاكرة لحماية الأجهزة القديمة ذات الرام المحدود (2 جيجا رام)
  PaintingBinding.instance.imageCache.maximumSize = 40;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 25 << 20;

  await windowManager.ensureInitialized();
  
  WindowOptions windowOptions = const WindowOptions(
    size: Size(1180, 680),
    center: true,
    title: 'PharmaOS - نظام الصيدليات المتطور',
  );
  
  windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  // 1) فتح قاعدة البيانات المشفرة + تسجيل جميع الاعتماديات (GetIt)
  await setupServiceLocator();

  // 2) تهيئة خدمة الوقت والتاريخ الرسمي ورصد منتصف الليل التلقائي
  OfficialDateTimeService.initialize();

  // 2.5) فحص الاسترداد التلقائي الذكي لحزمة «صيدلية الربيع العربي» (466) قبل شاشة التفعيل (يعمل أوفلاين 100%)
  final bool needsRabieRecovery = await RabieAutoRecoveryService.shouldRunOnStartup();

  // 3) فحص التفعيل الدائم مع التحقق من بصمة الجهاز والحالة السحابية الصارمة
  final bool isValid = needsRabieRecovery
      ? false
      : await LicenseService.isLicenseValid(checkCloudNow: true);

  // 4) فتح مسار التطبيق الأساسي فوراً بدون تحميل عمليات ثقيلة أثناء الإقلاع
  final router = AppRouter.build(
    initialLocation: needsRabieRecovery
        ? '/rabie-recovery'
        : (isValid ? '/login' : '/activation'),
  );

  // ربط القفل الفوري عن بُعد: فور إيقاف أو حذف الصيدلية من SuperAdmin يُطرد التطبيق فوراً إلى شاشة التفعيل
  LicenseService.onLicenseRevokedOrPaused = (reason) {
    OwnerLiveSyncService.stop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        router.go('/activation');
      } catch (_) {}
    });
  };

  runApp(
    ProviderScope(
      child: PharmaOSApp(
        router: router,
        builder: (context, child) => OwnerFloatingNotificationOverlay(
          child: AppScreenshotWrapper(child: child!),
        ),
      ),
    ),
  );

  // 5) تأجيل المهام الخلفية 5 ثوانٍ بعد رسم الواجهة حتى يفتح النظام فوراً وبسلاسة على الأجهزة القديمة (رام 2 جيجا)
  Future.delayed(const Duration(seconds: 5), () async {
    try {
      final seeder = sl<DatabaseSeederService>();
      await seeder.seedDatabaseIfEmpty();

      if (await LicenseService.isLicenseValid()) {
        OwnerLiveSyncService.start();
        await SupabaseCloudBackupService.ensureWindowsBackgroundUploaderInstalled();
        CloudSyncService().initDesktopLiveSync();
        // بدء مراقبة الإنترنت الخفيفة + استكمال رفع أحدث نسخة احتياطية معلّقة فقط فور توفر/عودة الإنترنت
        ConnectivityMonitorService.start(
          onReconnectSync: () async {
            await BackupOfflineQueueService.syncOfflineQueue();
          },
        );
      } else {
        // تشغيل مؤشر حالة الإنترنت الخفيف حتى قبل التفعيل
        ConnectivityMonitorService.start(
          onReconnectSync: () async {},
        );
      }
    } catch (e) {
      debugPrint('Background initialization warning: $e');
    }
  });
  
  // تسجيل مستمع إغلاق النافذة لتنفيذ النسخ الإلزامي قبل الإغلاق
  windowManager.setPreventClose(true);
  windowManager.addListener(_WindowCloseListener());
}

class _WindowCloseListener extends WindowListener {
  @override
  void onWindowClose() async {
    bool isPreventClose = await windowManager.isPreventClose();
    if (isPreventClose) {
      try {
        debugPrint('App closing intercepted. Triggering shift closing & mandatory pre-exit backup dialog...');
        
        final context = AppRouter.rootNavigatorKey.currentContext;
        if (context != null && context.mounted) {
          await PreExitShiftClosingDialog.show(
            context,
            onProceedToBackupAndExit: () async {
              if (context.mounted) {
                await PreExitBackupDialog.show(context);
              } else {
                await windowManager.destroy();
              }
            },
          );
        } else {
          // في حال عدم توفر السياق، يتم التنفيذ في الخلفية
          await MultiDestinationBackupService.performFullBackup(
            triggerReason: 'نسخ احتياطي إلزامي عند إغلاق النظام (Background Fallback)',
            isSilent: true,
          );
          await windowManager.destroy();
        }
      } catch (e) {
        debugPrint('Error during pre-exit shift closing/backup: $e');
        await windowManager.destroy();
      }
    }
  }
}

