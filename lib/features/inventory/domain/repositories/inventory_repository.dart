import '../entities/inventory_entity.dart';
import '../../../../core/security/role_guard.dart';

abstract class InventoryRepository {
  Future<List<StockSummary>> getStockOverview();
  Future<int> getAvailableQuantity(int medicineId);
  Future<List<BatchEntity>> getBatchesForMedicine(int medicineId);

  Future<void> receiveStock({
    required int medicineId,
    String? batchNumber,
    DateTime? expiryDate,
    required int quantity,
    required double purchasePrice,
    String fundingSource = 'owner_capital',
    double? paidAmount,
  });

  Future<void> writeOffStock({
    required int medicineId,
    int? batchId,
    required int quantity,
    required String reason,
    String? notes,
    int? recordedBy,
  });

  Future<void> reconcileStock({
    required int medicineId,
    required double actualQuantity,
    required double systemQuantity,
    String? note,
    int? userId,
  });

  Future<void> updateBatchDetails({
    required int batchId,
    required int medicineId,
    int? newQuantity,
    DateTime? expiryDate,
    String? batchNumber,
    double? purchasePrice,
    int? userId,
  });

  Future<void> deleteStockRecords(
    int medicineId, {
    int? actingUserId,
    AppRole? actingRole,
    String? reason,
  });
  Future<void> deleteSingleBatch(
    int batchId, {
    int? actingUserId,
    AppRole? actingRole,
    String? reason,
  });
}
