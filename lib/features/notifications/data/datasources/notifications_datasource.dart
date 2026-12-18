import 'package:intl/intl.dart';

import '../../../../core/di/service_locator.dart';
import '../../../../core/services/stock_alert_service.dart';
import '../../../../core/services/local_analytics_service.dart';
import '../../../stock_alerts/domain/repositories/stock_alerts_repository.dart';
import '../../../stock_alerts/domain/usecases/get_expiring_batches_usecase.dart';
import '../../domain/entities/notifications_entity.dart';

class NotificationsDataSource {
  final StockAlertService _stockAlertService;
  final LocalAnalyticsService _analyticsService;

  NotificationsDataSource(this._stockAlertService, this._analyticsService);

  Future<List<AppNotification>> getAll() async {
    final notifications = <AppNotification>[];
    final dateFmt = DateFormat('yyyy-MM-dd');

    // 1. أولوية قصوى: الأصناف المنتهية وقريبة الانتهاء خلال 90 يوماً (مع المورد والكمية متعددة الوحدات)
    if (sl.isRegistered<StockAlertsRepository>()) {
      final expiring = await GetExpiringBatchesUseCase(sl<StockAlertsRepository>()).call(withinDays: 90);
      for (final batch in expiring) {
        final expStr = dateFmt.format(batch.expiryDate);
        final supSuffix = (batch.supplierName != null && batch.supplierName!.isNotEmpty)
            ? ' • المورد: ${batch.supplierName}'
            : '';
        if (batch.isExpired) {
          final daysAgo = batch.daysUntilExpiry.abs();
          notifications.add(AppNotification(
            type: AppNotificationType.expired,
            title: 'منتهي الصلاحية: ${batch.medicineName}',
            subtitle: 'انتهى في $expStr (منذ $daysAgo يوم) • الرصيد: ${batch.formattedStock}$supSuffix',
            batchId: batch.batchId,
            medicineId: batch.medicineId,
            supplierId: batch.supplierId,
            expiryDate: batch.expiryDate,
          ));
        } else {
          notifications.add(AppNotification(
            type: AppNotificationType.expiringSoon,
            title: 'قريب الانتهاء: ${batch.medicineName}',
            subtitle: 'ينتهي في $expStr (متبقي ${batch.daysUntilExpiry} يوم) • الرصيد: ${batch.formattedStock}$supSuffix',
            batchId: batch.batchId,
            medicineId: batch.medicineId,
            supplierId: batch.supplierId,
            expiryDate: batch.expiryDate,
          ));
        }
      }
    } else {
      final expiring = await _analyticsService.getExpiringSoonBatches(daysThreshold: 90);
      for (final batch in expiring) {
        if (batch.isAlreadyExpired) {
          notifications.add(AppNotification(
            type: AppNotificationType.expired,
            title: 'منتهي الصلاحية: ${batch.medicineName}',
            subtitle: 'الكمية: ${batch.quantity}',
            batchId: batch.batchId,
            medicineId: batch.medicineId,
            expiryDate: batch.expiryDate,
          ));
        } else {
          notifications.add(AppNotification(
            type: AppNotificationType.expiringSoon,
            title: 'قريب الانتهاء: ${batch.medicineName}',
            subtitle: 'خلال ${batch.daysUntilExpiry} يومًا (الكمية: ${batch.quantity})',
            batchId: batch.batchId,
            medicineId: batch.medicineId,
            expiryDate: batch.expiryDate,
          ));
        }
      }
    }

    // 2. تنبيهات نقص المخزون تحت حد الطلب
    final lowStock = await _stockAlertService.getLowStockItems();
    for (final item in lowStock) {
      notifications.add(AppNotification(
        type: AppNotificationType.lowStock,
        title: 'نقص مخزون: ${item.medicineName}',
        subtitle: 'المتبقي ${item.totalQuantity} (حد التنبيه ${item.reorderLevel})',
        medicineId: item.medicineId,
      ));
    }

    return notifications;
  }

  Future<int> getTotalCount() async => (await getAll()).length;
}
