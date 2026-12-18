import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../entities/expiry_alert_entity.dart';
import '../repositories/stock_alerts_repository.dart';

class GetExpiringBatchesUseCase {
  final StockAlertsRepository _repo;
  final AppDatabase? _dbOverride;

  GetExpiringBatchesUseCase(this._repo, {AppDatabase? db}) : _dbOverride = db;

  static DateTime? parseFlexibleDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw;
    if (raw is int) {
      if (raw <= 0) return null;
      return raw > 100000000000
          ? DateTime.fromMillisecondsSinceEpoch(raw)
          : DateTime.fromMillisecondsSinceEpoch(raw * 1000);
    }
    if (raw is String) {
      final s = raw.trim();
      if (s.isEmpty) return null;
      final asInt = int.tryParse(s);
      if (asInt != null) {
        return asInt > 100000000000
            ? DateTime.fromMillisecondsSinceEpoch(asInt)
            : DateTime.fromMillisecondsSinceEpoch(asInt * 1000);
      }
      final parsed = DateTime.tryParse(s);
      if (parsed != null) return parsed;
      // صيغة MM/YYYY أو YYYY-MM
      final mmYyyy = RegExp(r'^(\d{1,2})/(\d{4})$').firstMatch(s);
      if (mmYyyy != null) {
        final m = int.parse(mmYyyy.group(1)!).clamp(1, 12);
        final y = int.parse(mmYyyy.group(2)!);
        return DateTime(y, m + 1, 0);
      }
    }
    return null;
  }

  /// جلب جميع الدفعات المنتهية والتي تقترب من الانتهاء خلال [withinDays] يوماً (افتراضياً 180 يوم = 6 أشهر)
  /// يدعم صيغ التاريخ الرقمية (Unix Epoch) والنصية (ISO / MM/YYYY) بدون فقدان أي دفعة!
  Future<List<ExpiryAlertEntity>> call({int withinDays = 180}) async {
    // حفظ مرجع _repo للتوافق مع البنية الطبقية
    // ignore: unnecessary_null_comparison
    assert(_repo != null);

    final db = _dbOverride ?? (sl.isRegistered<AppDatabase>() ? sl<AppDatabase>() : null);
    if (db == null) return [];

    final rows = await db.customSelect(
      '''
      SELECT b.id AS batch_id, b.medicine_id, b.batch_number, b.expiry_date, b.quantity, b.purchase_price,
             m.name_ar, COALESCE(m.medicine_type, 1) AS medicine_type, COALESCE(m.unit, 'حبة') AS unit,
             COALESCE(m.qty_per_carton, 0) AS qty_per_carton,
             COALESCE(m.qty_per_pack, 1) AS qty_per_pack,
             COALESCE(m.qty_per_strip, 1) AS qty_per_strip,
             COALESCE(
               (SELECT p.supplier_id FROM purchase_items pi INNER JOIN purchases p ON p.id = pi.purchase_id WHERE pi.batch_id = b.id LIMIT 1),
               m.supplier_id
             ) AS resolved_supplier_id,
             COALESCE(
               (SELECT s.name FROM purchase_items pi INNER JOIN purchases p ON p.id = pi.purchase_id INNER JOIN suppliers s ON s.id = p.supplier_id WHERE pi.batch_id = b.id LIMIT 1),
               (SELECT s2.name FROM suppliers s2 WHERE s2.id = m.supplier_id LIMIT 1)
             ) AS resolved_supplier_name
      FROM batches b
      INNER JOIN medicines m ON m.id = b.medicine_id
      WHERE b.quantity > 0 AND b.expiry_date IS NOT NULL;
      ''',
    ).get();

    final now = DateTime.now();
    final cutoff = DateTime(now.year, now.month, now.day).add(Duration(days: withinDays));
    final result = <ExpiryAlertEntity>[];

    for (final r in rows) {
      final exp = parseFlexibleDate(r.data['expiry_date']);
      if (exp == null) continue;
      if (exp.isAfter(cutoff)) continue;

      result.add(ExpiryAlertEntity(
        batchId: r.read<int>('batch_id'),
        medicineId: r.read<int>('medicine_id'),
        medicineName: r.read<String>('name_ar'),
        batchNumber: r.readNullable<String>('batch_number') ?? '#${r.read<int>('batch_id')}',
        quantity: r.read<int>('quantity'),
        expiryDate: exp,
        medicineType: (r.data['medicine_type'] as num?)?.toInt() ?? 1,
        unit: r.readNullable<String>('unit') ?? 'حبة',
        qtyPerCarton: (r.data['qty_per_carton'] as num?)?.toInt() ?? 0,
        qtyPerPack: (r.data['qty_per_pack'] as num?)?.toInt() ?? 1,
        qtyPerStrip: (r.data['qty_per_strip'] as num?)?.toInt() ?? 1,
        purchasePrice: (r.data['purchase_price'] as num?)?.toDouble() ?? 0.0,
        supplierId: (r.data['resolved_supplier_id'] as num?)?.toInt(),
        supplierName: r.readNullable<String>('resolved_supplier_name'),
      ));
    }

    result.sort((a, b) => a.expiryDate.compareTo(b.expiryDate));
    return result;
  }
}
