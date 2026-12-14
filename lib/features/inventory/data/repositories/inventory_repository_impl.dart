import '../../domain/entities/inventory_entity.dart';
import '../../domain/repositories/inventory_repository.dart';
import '../datasources/inventory_datasource.dart';

import '../../../../core/security/audit_logger.dart';

class InventoryRepositoryImpl implements InventoryRepository {
  final InventoryDataSource dataSource;
  final AuditLogger auditLogger;
  
  InventoryRepositoryImpl(this.dataSource, this.auditLogger);

  @override
  Future<List<StockSummary>> getStockOverview() async {
    final rows = await dataSource.getStockOverview();
    return rows
        .map((r) => StockSummary(
              medicineId: r.medicineId,
              medicineName: r.medicineName,
              nameEn: r.nameEn,
              nameScientific: r.nameScientific,
              categoryId: r.categoryId,
              categoryName: r.categoryName,
              companyId: r.companyId,
              companyName: r.companyName,
              supplierId: r.supplierId,
              supplierName: r.supplierName,
              unit: r.unit,
              totalQuantity: r.totalQuantity,
              reorderLevel: r.reorderLevel,
              barcode: r.barcode,
              sellingPrice: r.sellingPrice,
              purchasePrice: r.purchasePrice,
              batchId: r.batchId,
              batchNumber: r.batchNumber,
              expiryDate: r.expiryDate,
              batchPurchasePrice: r.batchPurchasePrice,
              qtyPerPack: r.qtyPerPack,
              qtyPerStrip: r.qtyPerStrip,
              qtyPerCarton: r.qtyPerCarton,
              packSellingPrice: r.packSellingPrice,
              packPurchasePrice: r.packPurchasePrice,
              stripSellingPrice: r.stripSellingPrice,
              stripPurchasePrice: r.stripPurchasePrice,
              cartonSellingPrice: r.cartonSellingPrice,
              cartonPurchasePrice: r.cartonPurchasePrice,
              medicineType: r.medicineType,
            ))
        .toList();
  }

  @override
  Future<int> getAvailableQuantity(int medicineId) {
    return dataSource.getAvailableQuantity(medicineId);
  }

  @override
  Future<List<BatchEntity>> getBatchesForMedicine(int medicineId) async {
    final batches = await dataSource.getBatchesForMedicine(medicineId);
    return batches.map((b) => BatchEntity(
      id: b.id,
      batchNumber: b.batchNumber,
      expiryDate: b.expiryDate,
      quantity: b.quantity,
    )).toList();
  }

  @override
  Future<void> receiveStock({
    required int medicineId,
    String? batchNumber,
    DateTime? expiryDate,
    required int quantity,
    required double purchasePrice,
    String fundingSource = 'owner_capital',
    double? paidAmount,
  }) {
    return dataSource.receiveStock(
      medicineId: medicineId,
      batchNumber: batchNumber,
      expiryDate: expiryDate,
      quantity: quantity,
      purchasePrice: purchasePrice,
      fundingSource: fundingSource,
      paidAmount: paidAmount,
    );
  }

  @override
  Future<void> writeOffStock({
    required int medicineId,
    int? batchId,
    required int quantity,
    required String reason,
    String? notes,
    int? recordedBy,
  }) {
    return dataSource.writeOffStock(
      medicineId: medicineId,
      batchId: batchId,
      quantity: quantity,
      reason: reason,
      notes: notes,
      recordedBy: recordedBy,
    ).then((_) {
      auditLogger.log(
        actionType: 'WRITE_OFF',
        tableName: 'inventory_write_offs',
        recordId: medicineId.toString(),
        userId: recordedBy,
        newValue: 'batchId=$batchId, quantity=$quantity, reason=$reason, notes=$notes',
      );
    });
  }

  @override
  Future<void> reconcileStock({
    required int medicineId,
    required double actualQuantity,
    required double systemQuantity,
    String? note,
    int? userId,
  }) {
    return dataSource.reconcileStock(
      medicineId: medicineId,
      actualQuantity: actualQuantity,
      systemQuantity: systemQuantity,
      note: note,
      userId: userId,
    ).then((_) {
      if (userId != null) {
        auditLogger.log(
          actionType: 'RECONCILIATION',
          tableName: 'inventory_reconciliations',
          recordId: medicineId.toString(),
          userId: userId,
          newValue: 'actual=$actualQuantity, system=$systemQuantity, note=$note',
        );
      }
    });
  }

  @override
  Future<void> updateBatchDetails({
    required int batchId,
    required int medicineId,
    int? newQuantity,
    DateTime? expiryDate,
    String? batchNumber,
    double? purchasePrice,
    int? userId,
  }) {
    return dataSource.updateBatchDetails(
      batchId: batchId,
      medicineId: medicineId,
      newQuantity: newQuantity,
      expiryDate: expiryDate,
      batchNumber: batchNumber,
      purchasePrice: purchasePrice,
      userId: userId,
    ).then((_) {
      auditLogger.log(
        actionType: 'UPDATE_BATCH',
        tableName: 'batches',
        recordId: batchId.toString(),
        userId: userId,
        newValue: 'med=$medicineId, qty=$newQuantity, expiry=$expiryDate, cost=$purchasePrice',
      );
    });
  }

  @override
  Future<void> deleteStockRecords(int medicineId) {
    return dataSource.deleteStockRecords(medicineId).then((_) {
      auditLogger.log(
        actionType: 'DELETE_STOCK',
        tableName: 'batches',
        recordId: medicineId.toString(),
        userId: null,
        newValue: 'Deleted all batches for medicine $medicineId',
      );
    });
  }

  @override
  Future<void> deleteSingleBatch(int batchId) {
    return dataSource.deleteSingleBatch(batchId).then((_) {
      auditLogger.log(
        actionType: 'DELETE_BATCH',
        tableName: 'batches',
        recordId: batchId.toString(),
        userId: null,
        newValue: 'Zeroed/Deleted batch $batchId',
      );
    });
  }
}
