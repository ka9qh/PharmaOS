import '../../../../core/utils/unit_converter.dart';

class ExpiryAlertEntity {
  final int batchId;
  final int medicineId;
  final String medicineName;
  final String batchNumber;
  final int quantity;
  final DateTime expiryDate;
  final int medicineType;
  final String unit;
  final int qtyPerCarton;
  final int qtyPerPack;
  final int qtyPerStrip;
  final double purchasePrice;
  final int? supplierId;
  final String? supplierName;

  const ExpiryAlertEntity({
    required this.batchId,
    required this.medicineId,
    required this.medicineName,
    required this.batchNumber,
    required this.quantity,
    required this.expiryDate,
    this.medicineType = 1,
    this.unit = 'حبة',
    this.qtyPerCarton = 0,
    this.qtyPerPack = 1,
    this.qtyPerStrip = 1,
    this.purchasePrice = 0.0,
    this.supplierId,
    this.supplierName,
  });

  int get daysUntilExpiry {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expDay = DateTime(expiryDate.year, expiryDate.month, expiryDate.day);
    return expDay.difference(today).inDays;
  }

  bool get isExpired => daysUntilExpiry <= 0;

  /// 0 = منتهي الصلاحية الآن (أحمر)
  /// 1 = حرج جداً خلال 30 يوم (برتقالي داكن)
  /// 2 = قريب الانتهاء خلال 90 يوم (برتقالي)
  /// 3 = تنبيه مبكر خلال 180 يوم (أصفر)
  int get expiryStatus {
    final d = daysUntilExpiry;
    if (d <= 0) return 0;
    if (d <= 30) return 1;
    if (d <= 90) return 2;
    return 3;
  }

  String get formattedStock => UnitConverter.formatQuantity(
        totalPills: quantity,
        qtyPerCarton: qtyPerCarton > 0 ? qtyPerCarton : null,
        qtyPerPack: qtyPerPack > 0 ? qtyPerPack : null,
        qtyPerStrip: qtyPerStrip > 0 ? qtyPerStrip : null,
        medicineType: medicineType,
        unitName: unit,
      );

  double get totalCostValue => double.parse((quantity * purchasePrice).toStringAsFixed(2));
}
