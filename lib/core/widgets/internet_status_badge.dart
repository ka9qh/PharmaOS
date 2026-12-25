// مؤشر حالة الإنترنت الحي في الشريط العلوي + شريط إشعارات رفع النسخ الاحتياطية - PharmaOS

import 'package:flutter/material.dart';
import '../services/connectivity_monitor_service.dart';

/// زر/شارة صغيرة في الشريط العلوي توضح فوراً هل النظام متصل بالإنترنت أم أوفلاين
class InternetStatusBadge extends StatelessWidget {
  final bool compact;

  const InternetStatusBadge({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ConnectivityMonitorService.isSyncingBackupNotifier,
      builder: (context, isSyncing, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: ConnectivityMonitorService.isOnlineNotifier,
          builder: (context, isOnline, _) {
            final Color bgColor;
            final Color borderColor;
            final Color fgColor;
            final String label;
            final IconData icon;

            if (isSyncing) {
              bgColor = const Color(0xFFEFF6FF);
              borderColor = const Color(0xFF93C5FD);
              fgColor = const Color(0xFF1D4ED8);
              label = compact ? 'رفع...' : 'جاري رفع النسخة...';
              icon = Icons.cloud_upload_rounded;
            } else if (isOnline) {
              bgColor = const Color(0xFFECFDF5);
              borderColor = const Color(0xFF6EE7B7);
              fgColor = const Color(0xFF047857);
              label = compact ? 'متصل' : 'متصل بالإنترنت';
              icon = Icons.wifi_rounded;
            } else {
              bgColor = const Color(0xFFFFF7ED);
              borderColor = const Color(0xFFFDBA74);
              fgColor = const Color(0xFFC2410C);
              label = compact ? 'أوفلاين' : 'غير متصل (أوفلاين)';
              icon = Icons.wifi_off_rounded;
            }

            return Tooltip(
              message: isSyncing
                  ? 'جاري رفع أحدث نسخة احتياطية معلّقة للأمان...'
                  : (isOnline
                      ? 'النظام متصل بالإنترنت حالياً — اضغط لإعادة الفحص ومزامنة آخر نسخة معلّقة'
                      : 'لا يوجد اتصال بالإنترنت حالياً — اضغط لإعادة الفحص فور تشغيل النت'),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => ConnectivityMonitorService.refreshAndSyncIfOnline(),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 8 : 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: borderColor, width: 1.1),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isSyncing)
                        SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: fgColor,
                          ),
                        )
                      else
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: isOnline ? const Color(0xFF10B981) : const Color(0xFFF97316),
                            shape: BoxShape.circle,
                          ),
                        ),
                      const SizedBox(width: 5),
                      Icon(icon, size: 14, color: fgColor),
                      const SizedBox(width: 4),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: fgColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// شريط إشعارات واضح يظهر عند اكتمال رفع آخر نسخة أو عند انقطاع الإنترنت قبل الإكمال
class BackupSyncStatusBanner extends StatelessWidget {
  const BackupSyncStatusBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BackupSyncBannerState?>(
      valueListenable: ConnectivityMonitorService.syncBannerNotifier,
      builder: (context, banner, _) {
        if (banner == null) return const SizedBox.shrink();

        final bool isSuccess = banner.kind == BackupSyncBannerKind.success;
        final bool isUploading = banner.kind == BackupSyncBannerKind.uploading;

        final bgColor = isSuccess
            ? const Color(0xFFECFDF5)
            : (isUploading ? const Color(0xFFEFF6FF) : const Color(0xFFFFFBEB));
        final borderColor = isSuccess
            ? const Color(0xFF6EE7B7)
            : (isUploading ? const Color(0xFF93C5FD) : const Color(0xFFFCD34D));
        final accentColor = isSuccess
            ? const Color(0xFF047857)
            : (isUploading ? const Color(0xFF1D4ED8) : const Color(0xFFB45309));

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            children: [
              if (isUploading)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: accentColor),
                )
              else
                Icon(
                  isSuccess ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                  color: accentColor,
                  size: 22,
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      banner.title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: accentColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      banner.subtitle,
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF334155)),
                    ),
                  ],
                ),
              ),
              if (banner.kind == BackupSyncBannerKind.needsInternet) ...[
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFFEF3C7),
                    foregroundColor: const Color(0xFF92400E),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.sync_rounded, size: 16),
                  label: const Text('إكمال الرفع الآن'),
                  onPressed: () => ConnectivityMonitorService.refreshAndSyncIfOnline(),
                ),
              ],
              if (!isUploading)
                IconButton(
                  tooltip: 'إخفاء الإشعار',
                  icon: Icon(Icons.close_rounded, size: 18, color: accentColor),
                  onPressed: ConnectivityMonitorService.dismissBanner,
                ),
            ],
          ),
        );
      },
    );
  }
}
