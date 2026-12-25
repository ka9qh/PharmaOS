import '../entities/inventory_entity.dart';
import '../repositories/inventory_repository.dart';
import '../../../../core/security/role_guard.dart';

class GetStockOverviewUseCase {
  final InventoryRepository _repo;
  const GetStockOverviewUseCase(this._repo);
  Future<List<StockSummary>> call() => _repo.getStockOverview();
}

class GetAvailableQuantityUseCase {
  final InventoryRepository _repo;
  const GetAvailableQuantityUseCase(this._repo);
  Future<int> call(int medicineId) => _repo.getAvailableQuantity(medicineId);
}

class ReceiveStockUseCase {
  final InventoryRepository _repo;
  const ReceiveStockUseCase(this._repo);

  Future<void> call({
    required int medicineId,
    String? batchNumber,
    DateTime? expiryDate,
    required int quantity,
    required double purchasePrice,
    String fundingSource = 'owner_capital',
    double? paidAmount,
  }) {
    return _repo.receiveStock(
      medicineId: medicineId,
      batchNumber: batchNumber,
      expiryDate: expiryDate,
      quantity: quantity,
      purchasePrice: purchasePrice,
      fundingSource: fundingSource,
      paidAmount: paidAmount,
    );
  }
}

class WriteOffStockUseCase {
  final InventoryRepository _repo;
  const WriteOffStockUseCase(this._repo);

  Future<void> call({
    required int medicineId,
    int? batchId,
    required int quantity,
    required String reason,
    String? notes,
    int? recordedBy,
  }) {
    return _repo.writeOffStock(
      medicineId: medicineId,
      batchId: batchId,
      quantity: quantity,
      reason: reason,
      notes: notes,
      recordedBy: recordedBy,
    );
  }
}

class DeleteStockRecordsUseCase {
  final InventoryRepository _repo;
  const DeleteStockRecordsUseCase(this._repo);
  Future<void> call(
    int medicineId, {
    int? actingUserId,
    AppRole? actingRole,
    String? reason,
  }) =>
      _repo.deleteStockRecords(
        medicineId,
        actingUserId: actingUserId,
        actingRole: actingRole,
        reason: reason,
      );
}
