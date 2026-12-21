// مصدر بيانات الأدوية - Drift
//
// تحديث أداء (دعم 100,000+ دواء وبحث سريع جدًا):
// الفلترة تتم داخل SQL نفسه (فهرس + FTS5 عند توفره)
// مع حد أقصى (limit) لحماية الواجهة من عرض عشرات الآلاف من الصفوف دفعة واحدة.

import 'package:drift/drift.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/services/cloud_sync_service.dart';

abstract class MedicinesDataSource {
  Future<List<MedicineRow>> getAll({String? searchQuery, int? limit});
  Future<MedicineRow?> getByBarcode(String barcode);
  Future<MedicineRow?> getById(int id);
  Future<MedicineRow> create(MedicinesCompanion companion);
  Future<void> update(int id, MedicinesCompanion companion);
  Future<void> updateBarcode(int medicineId, String newBarcode, {bool forceOverride = false});
  Future<void> archive(int id);
  Future<List<MedicineRow>> getAlternatives(int medicineId, String scientificName);
  Future<int> autoCleanDuplicates();
}

class MedicinesDataSourceImpl implements MedicinesDataSource {
  final AppDatabase _db;
  MedicinesDataSourceImpl(this._db);

  // حد افتراضي ذكي (200 صنف) يمنع التهام الرام على الأجهزة القديمة (2GB RAM) بينما يظل البحث شاملاً لجميع الـ 33,558 دواء عبر FTS5/SQL
  static const int _defaultLimit = 200;

  /// تطبيع الحروف العربية (أ/إ/آ -> ا، ة -> ه، ى -> ي، إزالة التشكيل) لتطابق فوري دقيق من أول حرف
  static String _normalizeArabic(String input) {
    return input
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670]'), '')
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ٱ', 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي');
  }

  static String _sqlNorm(String col) =>
      "REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(LOWER(COALESCE($col, '')), 'أ','ا'), 'إ','ا'), 'آ','ا'), 'ٱ','ا'), 'ة','ه'), 'ى','ي')";

  @override
  Future<List<MedicineRow>> getAll({String? searchQuery, int? limit}) async {
    final q = searchQuery?.trim();
    final effectiveLimit = limit ?? _defaultLimit;

    if (q == null || q.isEmpty) {
      final query = _db.select(_db.medicines)
        ..where((m) => m.isActive.equals(true))
        ..orderBy([(m) => OrderingTerm.asc(m.id)])
        ..limit(effectiveLimit);
      return query.get();
    }

    final collectedIds = <int>[];
    final seenIds = <int>{};
    void addIds(Iterable<int> ids) {
      for (final id in ids) {
        if (seenIds.add(id)) {
          collectedIds.add(id);
          if (collectedIds.length >= effectiveLimit) break;
        }
      }
    }

    // 1) مطابقة فورية للباركود / SKU أو بداية الاسم (تستفيد مباشرة من فهارس B-Tree في < 2ms)
    final prefix = '$q%';
    final fastRows = await _db.customSelect(
      '''
      SELECT id FROM medicines
      WHERE is_active = 1 AND (
        barcode = ? OR sku = ? OR name_ar LIKE ? OR name_en LIKE ?
      )
      ORDER BY
        CASE
          WHEN barcode = ? OR sku = ? THEN 0
          WHEN name_ar LIKE ? THEN 1
          ELSE 2
        END,
        LENGTH(name_ar) ASC,
        name_ar ASC
      LIMIT ?
      ''',
      variables: [
        Variable.withString(q),
        Variable.withString(q),
        Variable.withString(prefix),
        Variable.withString(prefix),
        Variable.withString(q),
        Variable.withString(q),
        Variable.withString(prefix),
        Variable.withInt(effectiveLimit),
      ],
    ).get();
    addIds(fastRows.map((r) => r.read<int>('id')));

    // 2) إن لم يكتمل العدد: بحث FTS5 السريع على كامل الدليل (للكلمات الكاملة وبادئاتها)
    if (collectedIds.length < effectiveLimit && q.length >= 2) {
      final ftsIds = await _db.searchMedicineIdsFast(q, limit: effectiveLimit);
      addIds(ftsIds);
    }

    // 3) إن لم يكتمل العدد: بحث شامل مع تطبيع العربية وتعدد الكلمات (مثل "كنزار 50" أو "امول" أو "لوسارتان")
    if (collectedIds.length < effectiveLimit) {
      final normQ = _normalizeArabic(q);
      final tokens = normQ
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .take(5)
          .toList();

      if (tokens.isNotEmpty) {
        final normAr = _sqlNorm('name_ar');
        final normSci = _sqlNorm('name_scientific');
        final tokenClauses = <String>[];
        final vars = <Variable<Object>>[];

        for (final tok in tokens) {
          final likeTok = '%$tok%';
          tokenClauses.add(
            '($normAr LIKE ? OR LOWER(COALESCE(name_en, \'\')) LIKE ? OR $normSci LIKE ? OR LOWER(COALESCE(barcode, \'\')) LIKE ? OR LOWER(COALESCE(sku, \'\')) LIKE ?)',
          );
          vars.addAll([
            Variable.withString(likeTok),
            Variable.withString(likeTok),
            Variable.withString(likeTok),
            Variable.withString(likeTok),
            Variable.withString(likeTok),
          ]);
        }

        final firstPrefix = '${tokens.first}%';
        vars.addAll([
          Variable.withString(firstPrefix),
          Variable.withString(firstPrefix),
          Variable.withInt(effectiveLimit),
        ]);

        final broadRows = await _db.customSelect(
          '''
          SELECT id FROM medicines
          WHERE is_active = 1 AND ${tokenClauses.join(' AND ')}
          ORDER BY
            CASE
              WHEN $normAr LIKE ? OR LOWER(COALESCE(name_en, '')) LIKE ? THEN 0
              ELSE 1
            END,
            LENGTH(name_ar) ASC,
            name_ar ASC
          LIMIT ?
          ''',
          variables: vars,
        ).get();
        addIds(broadRows.map((r) => r.read<int>('id')));
      }
    }

    if (collectedIds.isEmpty) return const [];

    final rows = await (_db.select(_db.medicines)
          ..where((m) => m.id.isIn(collectedIds) & m.isActive.equals(true)))
        .get();
    final order = {for (var i = 0; i < collectedIds.length; i++) collectedIds[i]: i};
    rows.sort((a, b) => (order[a.id] ?? 0).compareTo(order[b.id] ?? 0));
    return rows;
  }

  @override
  Future<MedicineRow?> getByBarcode(String barcode) {
    final trimmed = barcode.trim();
    return (_db.select(_db.medicines)
          ..where((m) => m.barcode.equals(trimmed) & m.isActive.equals(true))
          ..limit(1))
        .getSingleOrNull();
  }

  @override
  Future<MedicineRow?> getById(int id) {
    return (_db.select(_db.medicines)..where((m) => m.id.equals(id))).getSingleOrNull();
  }

  /// إعادة بناء فهرس البحث FTS5 تلقائياً في حال حدوث عدم تزامن (SQLITE_CORRUPT_VTAB)
  Future<void> _rebuildFtsIndexSafely() async {
    try {
      await _db.customStatement("INSERT INTO medicines_fts(medicines_fts) VALUES('rebuild')");
    } catch (_) {
      // تجاهل إذا لم يكن جدول FTS5 موجوداً
    }
  }

  bool _isFtsCorruptionError(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('malformed') ||
        msg.contains('medicines_fts') ||
        msg.contains('corrupt') ||
        msg.contains('vtab');
  }

  @override
  Future<MedicineRow> create(MedicinesCompanion companion) async {
    int id;
    try {
      id = await _db.into(_db.medicines).insert(companion);
    } catch (e) {
      if (_isFtsCorruptionError(e)) {
        await _rebuildFtsIndexSafely();
        id = await _db.into(_db.medicines).insert(companion);
      } else {
        rethrow;
      }
    }
    CloudSyncService.scheduleSync(reason: 'medicine_create_$id');
    return (_db.select(_db.medicines)..where((m) => m.id.equals(id)))
        .getSingle();
  }

  @override
  Future<void> update(int id, MedicinesCompanion companion) async {
    try {
      await (_db.update(_db.medicines)..where((m) => m.id.equals(id)))
          .write(companion);
    } catch (e) {
      if (_isFtsCorruptionError(e)) {
        await _rebuildFtsIndexSafely();
        await (_db.update(_db.medicines)..where((m) => m.id.equals(id)))
            .write(companion);
      } else {
        rethrow;
      }
    }
    CloudSyncService.scheduleSync(reason: 'medicine_update_$id');
  }

  @override
  Future<void> updateBarcode(int medicineId, String newBarcode, {bool forceOverride = false}) async {
    Future<void> doUpdate() async {
      final trimmed = newBarcode.trim();
      await _db.transaction(() async {
        if (trimmed.isEmpty) {
          final cleared = 'CLR-$medicineId-${DateTime.now().microsecondsSinceEpoch}';
          await (_db.update(_db.medicines)..where((m) => m.id.equals(medicineId)))
              .write(MedicinesCompanion(
                barcode: Value(cleared),
                updatedAt: Value(DateTime.now()),
              ));
          return;
        }

        // التحقق من وجود الباركود في أي صنف آخر (بما في ذلك المؤرشف لتفادي خطأ UNIQUE)
        final conflicts = await (_db.select(_db.medicines)
              ..where((m) => m.barcode.equals(trimmed) & m.id.equals(medicineId).not()))
            .get();

        if (conflicts.isNotEmpty) {
          final activeConflicts = conflicts.where((c) => c.isActive).toList();
          if (!forceOverride && activeConflicts.isNotEmpty) {
            throw Exception('الباركود مربوط بالفعل بصنف آخر');
          }
          // تفريغ الباركود بقيم فريدة آمنة لا تتعارض مع قيد UNIQUE
          for (final other in conflicts) {
            final fallbackCode = 'CLR-${other.id}-${DateTime.now().microsecondsSinceEpoch}';
            await (_db.update(_db.medicines)..where((m) => m.id.equals(other.id)))
                .write(MedicinesCompanion(
                  barcode: Value(fallbackCode),
                  updatedAt: Value(DateTime.now()),
                ));
          }
        }

        await (_db.update(_db.medicines)..where((m) => m.id.equals(medicineId)))
            .write(MedicinesCompanion(
              barcode: Value(trimmed),
              updatedAt: Value(DateTime.now()),
            ));
      });
    }

    try {
      await doUpdate();
    } catch (e) {
      if (_isFtsCorruptionError(e)) {
        await _rebuildFtsIndexSafely();
        await doUpdate();
      } else {
        rethrow;
      }
    }
    CloudSyncService.scheduleSync(reason: 'medicine_barcode_$medicineId');
  }

  @override
  Future<void> archive(int id) async {
    try {
      await (_db.update(_db.medicines)..where((m) => m.id.equals(id)))
          .write(const MedicinesCompanion(isActive: Value(false)));
    } catch (e) {
      if (_isFtsCorruptionError(e)) {
        await _rebuildFtsIndexSafely();
        await (_db.update(_db.medicines)..where((m) => m.id.equals(id)))
            .write(const MedicinesCompanion(isActive: Value(false)));
      } else {
        rethrow;
      }
    }
    CloudSyncService.scheduleSync(reason: 'medicine_archive_$id');
  }

  @override
  Future<List<MedicineRow>> getAlternatives(int medicineId, String scientificName) async {
    final s = scientificName.trim();
    if (s.isEmpty) return [];
    final pattern = '%$s%';
    final query = _db.select(_db.medicines)
      ..where((m) =>
          m.isActive.equals(true) &
          m.id.equals(medicineId).not() &
          (m.nameScientific.like(pattern) | m.nameScientific.equals(s)))
      ..orderBy([(m) => OrderingTerm.asc(m.nameAr)])
      ..limit(50);
    return query.get();
  }

  @override
  Future<int> autoCleanDuplicates() async {
    int mergedCount = 0;
    await _db.transaction(() async {
      final rows = await _db.customSelect(
        '''
        SELECT LOWER(TRIM(name_ar)) as name, GROUP_CONCAT(id) as ids 
        FROM medicines 
        WHERE is_active = 1 
        GROUP BY LOWER(TRIM(name_ar)) 
        HAVING COUNT(id) > 1
        '''
      ).get();

      for (final row in rows) {
        final idsStr = row.read<String>('ids');
        final idsList = idsStr.split(',').map(int.parse).toList();
        
        final primaryId = idsList.first;
        for (var i = 1; i < idsList.length; i++) {
          final dupId = idsList[i];
          
          await (_db.update(_db.saleItems)..where((t) => t.medicineId.equals(dupId))).write(SaleItemsCompanion(medicineId: Value(primaryId)));
          await (_db.update(_db.purchaseItems)..where((t) => t.medicineId.equals(dupId))).write(PurchaseItemsCompanion(medicineId: Value(primaryId)));
          await (_db.update(_db.returnItems)..where((t) => t.medicineId.equals(dupId))).write(ReturnItemsCompanion(medicineId: Value(primaryId)));
          await (_db.update(_db.batches)..where((t) => t.medicineId.equals(dupId))).write(BatchesCompanion(medicineId: Value(primaryId)));
          await (_db.update(_db.inventoryWriteOffs)..where((t) => t.medicineId.equals(dupId))).write(InventoryWriteOffsCompanion(medicineId: Value(primaryId)));
          
          await archive(dupId);
          mergedCount++;
        }
      }
    });
    return mergedCount;
  }
}
