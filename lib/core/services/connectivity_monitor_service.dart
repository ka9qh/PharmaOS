// خدمة مراقبة الاتصال بالإنترنت والمزامنة التلقائية الذكية لآخر نسخة احتياطية - PharmaOS
// مصممة لتكون فائقة الخفة على الأجهزة القديمة (رام 2 جيجا):
// - فحص شبكة خفيف بدون استهلاك ذاكرة أو معالج
// - عند عودة الإنترنت: ترفع أحدث نسخة احتياطية صالحة فقط (بدون حلقة تكرار وبدون رفع النسخ الأقدم)
// - تصدر إشعاراً واضحاً داخل النظام عند اكتمال الرفع، أو عند انقطاع الإنترنت قبل اكتمال الرفع
// - تستكمل تلقائياً من حيث توقفت (Supabase و/أو Telegram) فور عودة الإنترنت

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import '../widgets/owner_floating_notification.dart';

enum BackupSyncBannerKind {
  uploading,
  success,
  needsInternet,
}

class BackupSyncBannerState {
  final BackupSyncBannerKind kind;
  final String title;
  final String subtitle;
  final DateTime timestamp;

  const BackupSyncBannerState({
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.timestamp,
  });
}

class ConnectivityMonitorService {
  ConnectivityMonitorService._();

  /// حالة اتصال الإنترنت الحية (يُعرض بها الزر الصغير في الشريط العلوي)
  static final ValueNotifier<bool> isOnlineNotifier = ValueNotifier<bool>(false);

  /// هل يجري حالياً رفع أحدث نسخة احتياطية معلّقة؟
  static final ValueNotifier<bool> isSyncingBackupNotifier = ValueNotifier<bool>(false);

  /// إشعار حي داخل النظام لحالة رفع النسخة الاحتياطية (اكتمال الرفع / انقطاع النت وطلب إعادة الاتصال)
  static final ValueNotifier<BackupSyncBannerState?> syncBannerNotifier =
      ValueNotifier<BackupSyncBannerState?>(null);

  static Timer? _pollTimer;
  static Timer? _bannerDismissTimer;
  static bool _started = false;
  static bool _checking = false;
  static Future<void> Function()? _onReconnectSyncCallback;

  /// فحص فوري خفيف وسريع لتوفر الإنترنت الفعلي (DNS/Socket بمهلة 3 ثوانٍ)
  static Future<bool> checkOnlineNow({Duration timeout = const Duration(seconds: 3)}) async {
    for (final host in const ['api.telegram.org', 'supabase.co', 'dns.google']) {
      try {
        final lookup = await InternetAddress.lookup(host).timeout(timeout);
        if (lookup.isNotEmpty && lookup.first.rawAddress.isNotEmpty) {
          isOnlineNotifier.value = true;
          return true;
        }
      } catch (_) {}
    }
    isOnlineNotifier.value = false;
    return false;
  }

  /// بدء المراقبة الدورية الخفيفة (كل 25 ثانية — مناسبة لرام 2GB)
  static void start({
    required Future<void> Function() onReconnectSync,
    Duration interval = const Duration(seconds: 25),
  }) {
    _onReconnectSyncCallback = onReconnectSync;
    if (_started) return;
    _started = true;

    // فحص مبدئي فوري
    unawaited(_tick(forceTriggerIfOnline: true));

    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(interval, (_) {
      unawaited(_tick(forceTriggerIfOnline: false));
    });
  }

  static void stop() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _bannerDismissTimer?.cancel();
    _bannerDismissTimer = null;
    _started = false;
  }

  /// فحص يدوي فوري عند ضغط المستخدم على مؤشر الإنترنت أو زر "إكمال الرفع"
  static Future<bool> refreshAndSyncIfOnline() async {
    final online = await checkOnlineNow();
    if (online && _onReconnectSyncCallback != null) {
      unawaited(_onReconnectSyncCallback!());
    }
    return online;
  }

  static Future<void> _tick({required bool forceTriggerIfOnline}) async {
    if (_checking) return;
    _checking = true;
    try {
      final wasOnline = isOnlineNotifier.value;
      final nowOnline = await checkOnlineNow();

      // إذا عاد الإنترنت بعد انقطاع، أو عند الإقلاع مع وجود إنترنت، نُشغّل مزامنة آخر نسخة معلّقة فقط
      if (nowOnline && (!wasOnline || forceTriggerIfOnline)) {
        if (_onReconnectSyncCallback != null) {
          unawaited(_onReconnectSyncCallback!());
        }
      }
    } finally {
      _checking = false;
    }
  }

  static void showUploadingBanner(String fileName) {
    _bannerDismissTimer?.cancel();
    isSyncingBackupNotifier.value = true;
    syncBannerNotifier.value = BackupSyncBannerState(
      kind: BackupSyncBannerKind.uploading,
      title: 'جاري إكمال رفع آخر نسخة احتياطية للأمان...',
      subtitle: 'يتم رفع أحدث نسخة فقط ($fileName) إلى السحابة وبوت تليجرام.',
      timestamp: DateTime.now(),
    );
  }

  static void showUploadSuccessBanner({
    required String fileName,
    bool supabaseOk = true,
    bool telegramOk = true,
  }) {
    _bannerDismissTimer?.cancel();
    isSyncingBackupNotifier.value = false;
    final targets = <String>[
      if (supabaseOk) 'سوبا بيس (آخر 3 أيام)',
      if (telegramOk) 'بوت تليجرام',
    ].join(' و');
    syncBannerNotifier.value = BackupSyncBannerState(
      kind: BackupSyncBannerKind.success,
      title: 'تم رفع آخر نسخة احتياطية بنجاح للأمان ✅',
      subtitle: 'تم تأمين النسخة ($fileName) على $targets.',
      timestamp: DateTime.now(),
    );
    try {
      OwnerFloatingNotification.show(
        title: 'تم رفع آخر نسخة احتياطية للأمان ✅',
        message: 'تم تأمين النسخة ($fileName) على $targets بنجاح.',
        icon: Icons.cloud_done_rounded,
        color: const Color(0xFF059669),
      );
    } catch (_) {}
    // إخفاء إشعار النجاح تلقائياً بعد 14 ثانية
    _bannerDismissTimer = Timer(const Duration(seconds: 14), () {
      if (syncBannerNotifier.value?.kind == BackupSyncBannerKind.success) {
        syncBannerNotifier.value = null;
      }
    });
  }

  static void showNeedsInternetBanner({
    required String fileName,
    required bool pendingSupabase,
    required bool pendingTelegram,
  }) {
    _bannerDismissTimer?.cancel();
    isSyncingBackupNotifier.value = false;
    final missing = <String>[
      if (pendingSupabase) 'السحابة (Supabase)',
      if (pendingTelegram) 'بوت تليجرام',
    ].join(' و');
    syncBannerNotifier.value = BackupSyncBannerState(
      kind: BackupSyncBannerKind.needsInternet,
      title: 'اتصل بالإنترنت لإكمال رفع آخر نسخة احتياطية ⚠️',
      subtitle:
          'تم حفظ النسخة محلياً بأمان ($fileName)، وتبقّى إكمال الرفع إلى $missing — سيستكمل النظام تلقائياً فور عودة الإنترنت من حيث توقف.',
      timestamp: DateTime.now(),
    );
    try {
      OwnerFloatingNotification.show(
        title: 'اتصل بالإنترنت لإكمال رفع النسخة ⚠️',
        message: 'تم حفظ النسخة محلياً بأمان — اتصل بالنت لاستكمال الرفع إلى $missing من حيث توقف.',
        icon: Icons.wifi_off_rounded,
        color: const Color(0xFFD97706),
      );
    } catch (_) {}
  }

  static void dismissBanner() {
    _bannerDismissTimer?.cancel();
    syncBannerNotifier.value = null;
  }
}
