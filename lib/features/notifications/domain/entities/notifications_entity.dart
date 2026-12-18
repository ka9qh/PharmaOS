enum AppNotificationType { lowStock, expiringSoon, expired }

class AppNotification {
  final AppNotificationType type;
  final String title;
  final String subtitle;
  final int? batchId;
  final int? medicineId;
  final int? supplierId;
  final DateTime? expiryDate;

  const AppNotification({
    required this.type,
    required this.title,
    required this.subtitle,
    this.batchId,
    this.medicineId,
    this.supplierId,
    this.expiryDate,
  });
}
