import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaos/core/database/app_database.dart';
import 'package:pharmaos/core/utils/unit_converter.dart';
import 'package:pharmaos/features/accounting/data/repositories/general_ledger_repository_impl.dart';
import 'package:pharmaos/features/inventory/data/datasources/inventory_datasource.dart';
import 'package:pharmaos/features/medicines/data/datasources/medicines_datasource.dart';

class _NoopGLRepo extends GeneralLedgerRepositoryImpl {
  _NoopGLRepo(super.db);
}

void main() {
  late AppDatabase db;
  late InventoryDataSourceImpl inventoryDs;
  late MedicinesDataSourceImpl medicinesDs;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    inventoryDs = InventoryDataSourceImpl(db, _NoopGLRepo(db));
    medicinesDs = MedicinesDataSourceImpl(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('Multi-unit decomposition & batch-specific expiry write-off', () async {
    final medId = await db.into(db.medicines).insert(
          MedicinesCompanion.insert(
            sku: 'PAN-EXT-1',
            barcode: '6281112223331',
            nameAr: 'بانادول اكسترا اقراص',
            unit: const drift.Value('باكت'),
            purchasePrice: 150,
            sellingPrice: 200,
            reorderLevel: const drift.Value(5),
            isActive: const drift.Value(true),
            medicineType: const drift.Value(1),
            qtyPerPack: const drift.Value(2),
            qtyPerStrip: const drift.Value(10),
          ),
        );

    final batch1Id = await db.into(db.batches).insert(
          BatchesCompanion.insert(
            medicineId: medId,
            purchasePrice: 150,
            batchNumber: const drift.Value('B-AUG29'),
            expiryDate: drift.Value(DateTime(2027, 8, 29)),
            quantity: 95,
          ),
        );

    final batch2Id = await db.into(db.batches).insert(
          BatchesCompanion.insert(
            medicineId: medId,
            purchasePrice: 150,
            batchNumber: const drift.Value('B-AUG31'),
            expiryDate: drift.Value(DateTime(2027, 8, 31)),
            quantity: 203,
          ),
        );

    // 1 باكت (20) + 2 شريط (20) + 3 حبة = 43 حبة
    final totalWriteOff = UnitConverter.toTotalPills(
      packs: 1,
      strips: 2,
      pills: 3,
      qtyPerPack: 2,
      qtyPerStrip: 10,
      medicineType: 1,
    );
    expect(totalWriteOff, 43);

    await inventoryDs.writeOffStock(
      medicineId: medId,
      batchId: batch2Id,
      quantity: totalWriteOff,
      reason: 'تالف / سوء تخزين',
      notes: 'انتهاء الكمية: 2027-08-31 (B-AUG31)',
      recordedBy: 1,
    );

    final b1 = await (db.select(db.batches)..where((b) => b.id.equals(batch1Id))).getSingle();
    final b2 = await (db.select(db.batches)..where((b) => b.id.equals(batch2Id))).getSingle();

    expect(b1.quantity, 95, reason: 'الدفعة الأولى يجب ألا تتأثر عند تحديد دفعة ثانية');
    expect(b2.quantity, 160, reason: 'الدفعة المحددة يجب أن ينقص منها 43 حبة بالضبط');

    final remainingDecomposed = UnitConverter.decomposeQuantity(
      totalPills: b2.quantity,
      qtyPerPack: 2,
      qtyPerStrip: 10,
      medicineType: 1,
    );
    expect(remainingDecomposed, (cartons: 0, packs: 8, strips: 0, pills: 0));

    // التحقق من منع تجاوز كمية الدفعة المحددة
    expect(
      () => inventoryDs.writeOffStock(
        medicineId: medId,
        batchId: batch2Id,
        quantity: 161,
        reason: 'منتهي الصلاحية',
      ),
      throwsException,
    );
  });

  test('Company barcode binding, override safety, clear uniqueness & POS lookup', () async {
    final med1 = await db.into(db.medicines).insert(
          MedicinesCompanion.insert(
            sku: 'M-1',
            barcode: 'TEMP-001',
            nameAr: 'أموكسيسيلين 500',
            purchasePrice: 100,
            sellingPrice: 150,
            isActive: const drift.Value(true),
          ),
        );

    final med2 = await db.into(db.medicines).insert(
          MedicinesCompanion.insert(
            sku: 'M-2',
            barcode: 'TEMP-002',
            nameAr: 'باراسيتامول 500',
            purchasePrice: 50,
            sellingPrice: 80,
            isActive: const drift.Value(true),
          ),
        );

    const factoryBarcode = '6281000123456';

    // ربط باركود الشركة بالصنف الأول
    await medicinesDs.updateBarcode(med1, factoryBarcode);
    final found1 = await medicinesDs.getByBarcode(factoryBarcode);
    expect(found1?.id, med1);

    // محاولة ربط نفس الباركود بالصنف الثاني بدون تجاوز يجب أن تفشل
    await expectLater(
      () => medicinesDs.updateBarcode(med2, factoryBarcode, forceOverride: false),
      throwsException,
    );

    // مع تفعيل فك الربط (forceOverride: true) ينتقل الباركود للصنف الثاني بأمان
    await medicinesDs.updateBarcode(med2, factoryBarcode, forceOverride: true);
    final found2 = await medicinesDs.getByBarcode(factoryBarcode);
    expect(found2?.id, med2);

    final oldMed1 = await medicinesDs.getById(med1);
    expect(oldMed1!.barcode.startsWith('CLR-'), isTrue);

    // مسح الباركود عن أكثر من صنف يجب ألا يصطدم بقيد UNIQUE(barcode)
    await medicinesDs.updateBarcode(med1, '');
    await medicinesDs.updateBarcode(med2, '');

    final cleared2 = await medicinesDs.getById(med2);
    expect(cleared2!.barcode.startsWith('CLR-'), isTrue);
    expect(await medicinesDs.getByBarcode(factoryBarcode), isNull);
  });
}

