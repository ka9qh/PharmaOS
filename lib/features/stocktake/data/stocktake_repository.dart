// مستودع الجرد المستقل (الجرد الافتتاحي والجرد السنوي) مع الحفظ التلقائي Auto-Save - PharmaOS
import 'dart:convert';
import 'package:drift/drift.dart' as drift;
import '../../../core/database/app_database.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../../core/security/role_guard.dart';
import '../../../core/services/app_refresh_bus.dart';
import '../../../core/services/cloud_sync_service.dart';
import '../../../core/utils/unit_converter.dart';

class StocktakeSessionEntity {
  final int id;
  final String type; // 'opening' | 'annual'
  final String status; // 'draft' | 'approved'
  final double totalCostValue;
  final String? notes;
  final DateTime createdAt;
  final DateTime? approvedAt;
  final int? createdBy;
  final int itemsCount;

  const StocktakeSessionEntity({
    required this.id,
    required this.type,
    required this.status,
    required this.totalCostValue,
    this.notes,
    required this.createdAt,
    this.approvedAt,
    this.createdBy,
    this.itemsCount = 0,
  });
}

class StocktakeItemEntity {
  final int id;
  final int sessionId;
  final int medicineId;
  final String medicineName;
  final String barcode;
  final int medicineType;
  final int? qtyPerPack;
  final int? qtyPerStrip;
  final int systemQty;
  final int actualQty;
  final double unitCost;
  final double sellingPrice;
  final double profitMarginPct;
  final String? expiryDate;
  final String? batchNo;
  final String? categorySection;
  final int diffQty;
  final double lineTotal;

  const StocktakeItemEntity({
    required this.id,
    required this.sessionId,
    required this.medicineId,
    required this.medicineName,
    required this.barcode,
    this.medicineType = 1,
    this.qtyPerPack,
    this.qtyPerStrip,
    required this.systemQty,
    required this.actualQty,
    required this.unitCost,
    this.sellingPrice = 0.0,
    this.profitMarginPct = 20.0,
    this.expiryDate,
    this.batchNo,
    this.categorySection,
    required this.diffQty,
    required this.lineTotal,
  });
}

class StocktakeRepository {
  final AppDatabase _db;
  StocktakeRepository(this._db);

  Future<int> createDraftSession({
    required String type,
    String? notes,
    int? createdBy,
  }) async {
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _db.customStatement(
      'INSERT INTO stocktake_sessions (type, status, total_cost_value, notes, created_at, created_by) '
      'VALUES (?, ?, 0.0, ?, ?, ?);',
      [type, 'draft', notes ?? '', nowTs, createdBy ?? 1],
    );
    final row = await _db.customSelect('SELECT last_insert_rowid() AS id;').getSingle();
    return row.read<int>('id');
  }

  Future<List<StocktakeSessionEntity>> getSessions() async {
    final rows = await _db.customSelect(
      'SELECT s.*, (SELECT COUNT(*) FROM stocktake_items i WHERE i.session_id = s.id) AS items_count '
      'FROM stocktake_sessions s ORDER BY s.created_at DESC, s.id DESC;',
    ).get();

    return rows.map((r) {
      final createdTs = r.read<int>('created_at');
      final approvedTs = r.readNullable<int>('approved_at');
      return StocktakeSessionEntity(
        id: r.read<int>('id'),
        type: r.read<String>('type'),
        status: r.read<String>('status'),
        totalCostValue: (r.data['total_cost_value'] as num?)?.toDouble() ?? 0.0,
        notes: r.readNullable<String>('notes'),
        createdAt: DateTime.fromMillisecondsSinceEpoch(createdTs * 1000),
        approvedAt: approvedTs != null ? DateTime.fromMillisecondsSinceEpoch(approvedTs * 1000) : null,
        createdBy: r.readNullable<int>('created_by'),
        itemsCount: r.read<int>('items_count'),
      );
    }).toList();
  }

  Future<StocktakeSessionEntity?> getLatestDraftSession() async {
    final all = await getSessions();
    return all.where((s) => s.status == 'draft').firstOrNull;
  }

  Future<StocktakeSessionEntity?> getLatestApprovedSession() async {
    final all = await getSessions();
    return all.where((s) => s.status == 'approved').firstOrNull;
  }

  Future<List<StocktakeItemEntity>> getSessionItems(int sessionId) async {
    final rows = await _db.customSelect(
      'SELECT i.*, m.name_ar AS medicine_name, m.barcode AS barcode, '
      'm.medicine_type AS medicine_type, m.qty_per_pack AS qty_per_pack, m.qty_per_strip AS qty_per_strip '
      'FROM stocktake_items i '
      'LEFT JOIN medicines m ON m.id = i.medicine_id '
      'WHERE i.session_id = ? '
      'ORDER BY i.id DESC;',
      variables: [drift.Variable.withInt(sessionId)],
    ).get();

    return rows.map((r) {
      return StocktakeItemEntity(
        id: r.read<int>('id'),
        sessionId: r.read<int>('session_id'),
        medicineId: r.read<int>('medicine_id'),
        medicineName: r.readNullable<String>('medicine_name') ?? 'صنف #${r.read<int>('medicine_id')}',
        barcode: r.readNullable<String>('barcode') ?? '',
        medicineType: r.readNullable<int>('medicine_type') ?? 1,
        qtyPerPack: r.readNullable<int>('qty_per_pack'),
        qtyPerStrip: r.readNullable<int>('qty_per_strip'),
        systemQty: r.read<int>('system_qty'),
        actualQty: r.read<int>('actual_qty'),
        unitCost: (r.data['unit_cost'] as num?)?.toDouble() ?? 0.0,
        sellingPrice: (r.data['selling_price'] as num?)?.toDouble() ?? 0.0,
        profitMarginPct: (r.data['profit_margin_pct'] as num?)?.toDouble() ?? 20.0,
        expiryDate: r.readNullable<String>('expiry_date'),
        batchNo: r.readNullable<String>('batch_no'),
        categorySection: r.readNullable<String>('category_section'),
        diffQty: r.read<int>('diff_qty'),
        lineTotal: (r.data['line_total'] as num?)?.toDouble() ?? 0.0,
      );
    }).toList();
  }

  /// حفظ تلقائي فوري (Auto-Save) لأي صنف يُدخل في جلسة الجرد مع تحديث إجمالي قيمة الجرد بالتكلفة
  Future<void> upsertStocktakeItem({
    required int sessionId,
    required int medicineId,
    required int actualQtyPills,
    required double unitCostPerPill,
    double sellingPricePerPill = 0.0,
    double profitMarginPct = 20.0,
    String? expiryDate,
    String? batchNo,
    String? categorySection,
  }) async {
    final sysRow = await _db.customSelect(
      'SELECT COALESCE(SUM(quantity), 0) AS qty FROM batches WHERE medicine_id = ? AND quantity > 0;',
      variables: [drift.Variable.withInt(medicineId)],
    ).getSingle();
    final systemQty = (sysRow.data['qty'] as num?)?.toInt() ?? 0;

    final diffQty = actualQtyPills - systemQty;
    final lineTotal = double.parse((actualQtyPills * unitCostPerPill).toStringAsFixed(2));

    // التحقق إن كان الصنف موجوداً في نفس الجلسة مع نفس تاريخ الصلاحية ونفس رقم التشغيلة
    // (يسمح بإدخال أكثر من كمية لنفس الصنف في نفس الجلسة إذا اختلف تاريخ الصلاحية أو التشغيلة!)
    final existing = await _db.customSelect(
      'SELECT id FROM stocktake_items WHERE session_id = ? AND medicine_id = ? '
      'AND COALESCE(expiry_date, \'\') = ? AND COALESCE(batch_no, \'\') = ? LIMIT 1;',
      variables: [
        drift.Variable.withInt(sessionId),
        drift.Variable.withInt(medicineId),
        drift.Variable.withString(expiryDate ?? ''),
        drift.Variable.withString(batchNo ?? ''),
      ],
    ).getSingleOrNull();

    if (existing != null) {
      await _db.customStatement(
        'UPDATE stocktake_items SET system_qty = ?, actual_qty = ?, unit_cost = ?, selling_price = ?, '
        'profit_margin_pct = ?, expiry_date = ?, category_section = ?, diff_qty = ?, line_total = ? '
        'WHERE id = ?;',
        [
          systemQty,
          actualQtyPills,
          unitCostPerPill,
          sellingPricePerPill,
          profitMarginPct,
          expiryDate,
          categorySection,
          diffQty,
          lineTotal,
          existing.read<int>('id'),
        ],
      );
    } else {
      await _db.customStatement(
        'INSERT INTO stocktake_items '
        '(session_id, medicine_id, system_qty, actual_qty, unit_cost, selling_price, profit_margin_pct, '
        'expiry_date, batch_no, category_section, diff_qty, line_total) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
        [
          sessionId,
          medicineId,
          systemQty,
          actualQtyPills,
          unitCostPerPill,
          sellingPricePerPill,
          profitMarginPct,
          expiryDate,
          batchNo ?? '',
          categorySection ?? 'أدوية',
          diffQty,
          lineTotal,
        ],
      );
    }

    await _recomputeSessionTotal(sessionId);
  }

  /// تعديل سطر صنف مجرود بالمعرّف مباشرة (الكمية، الصلاحية، التشغيلة، القسم، التكلفة، والبيع)
  Future<void> updateStocktakeItemById({
    required int itemId,
    required int sessionId,
    required int medicineId,
    required int actualQtyPills,
    required double unitCostPerPill,
    double sellingPricePerPill = 0.0,
    double profitMarginPct = 20.0,
    String? expiryDate,
    String? batchNo,
    String? categorySection,
  }) async {
    final sysRow = await _db.customSelect(
      'SELECT COALESCE(SUM(quantity), 0) AS qty FROM batches WHERE medicine_id = ? AND quantity > 0;',
      variables: [drift.Variable.withInt(medicineId)],
    ).getSingle();
    final systemQty = (sysRow.data['qty'] as num?)?.toInt() ?? 0;
    final diffQty = actualQtyPills - systemQty;
    final lineTotal = double.parse((actualQtyPills * unitCostPerPill).toStringAsFixed(2));

    await _db.customStatement(
      'UPDATE stocktake_items SET system_qty = ?, actual_qty = ?, unit_cost = ?, selling_price = ?, '
      'profit_margin_pct = ?, expiry_date = ?, batch_no = ?, category_section = ?, diff_qty = ?, line_total = ? '
      'WHERE id = ?;',
      [
        systemQty,
        actualQtyPills,
        unitCostPerPill,
        sellingPricePerPill,
        profitMarginPct,
        expiryDate,
        batchNo ?? '',
        categorySection ?? 'أدوية',
        diffQty,
        lineTotal,
        itemId,
      ],
    );
    await _recomputeSessionTotal(sessionId);
  }

  /// تعديل تعبئة وشكل الدواء (بما فيها اختصار الفوارات/الظروف) مباشرة من شاشة الجرد وحفظها فوراً
  Future<void> updateMedicinePackaging({
    required int medicineId,
    required int qtyPerPack,
    required int qtyPerStrip,
    int? medicineType,
    String? unit,
  }) async {
    final safePack = qtyPerPack > 0 ? qtyPerPack : 1;
    final safeStrip = qtyPerStrip > 0 ? qtyPerStrip : 1;
    if (medicineType != null && unit != null && unit.trim().isNotEmpty) {
      await _db.customStatement(
        'UPDATE medicines SET qty_per_pack = ?, qty_per_strip = ?, medicine_type = ?, unit = ? WHERE id = ?;',
        [safePack, safeStrip, medicineType, unit.trim(), medicineId],
      );
    } else if (medicineType != null) {
      await _db.customStatement(
        'UPDATE medicines SET qty_per_pack = ?, qty_per_strip = ?, medicine_type = ? WHERE id = ?;',
        [safePack, safeStrip, medicineType, medicineId],
      );
    } else {
      await _db.customStatement(
        'UPDATE medicines SET qty_per_pack = ?, qty_per_strip = ? WHERE id = ?;',
        [safePack, safeStrip, medicineId],
      );
    }
    CloudSyncService.scheduleSync(reason: 'medicine_packaging_$medicineId');
    AppRefreshBus.notify('medicine_packaging_$medicineId');
  }

  /// حذف سطر من مسودة الجرد — محصور بالمدير عند تمرير الدور/المستخدم مع توثيق في audit_logs
  Future<void> deleteStocktakeItem(
    int itemId,
    int sessionId, {
    int? actingUserId,
    AppRole? actingRole,
    String? reason,
  }) async {
    if (actingRole != null && !RoleGuard.isAdminRole(actingRole)) {
      throw const AppException(
        'مرفوض أمنياً: حذف أصناف من المخزون أو الجرد محصور بالمدير فقط (Admin/Owner Only).',
      );
    }
    UserRow? admin;
    if (actingUserId != null && actingUserId > 0) {
      admin = await (_db.select(_db.users)..where((u) => u.id.equals(actingUserId))).getSingleOrNull();
      if (admin == null || !admin.isActive || !RoleGuard.isAdminRoleName(admin.role)) {
        throw const AppException(
          'مرفوض أمنياً: الحساب الحالي لا يملك صلاحية المدير لحذف سطر الجرد.',
        );
      }
    }
    final oldRow = await _db.customSelect(
      'SELECT * FROM stocktake_items WHERE id = ? LIMIT 1;',
      variables: [drift.Variable.withInt(itemId)],
    ).getSingleOrNull();
    await _db.customStatement('DELETE FROM stocktake_items WHERE id = ?;', [itemId]);
    await _recomputeSessionTotal(sessionId);
    if (admin != null) {
      await _db.into(_db.auditLogs).insert(
        AuditLogsCompanion.insert(
          userId: drift.Value(admin.id),
          actionType: 'STOCKTAKE_ITEM_DELETED',
          targetTable: 'stocktake_items',
          recordId: drift.Value(itemId.toString()),
          oldValue: drift.Value(jsonEncode(oldRow?.data ?? {})),
          newValue: drift.Value(jsonEncode({
            'sessionId': sessionId,
            'reason': (reason ?? '').trim().isEmpty ? 'حذف سطر جرد بواسطة المدير' : reason!.trim(),
            'deletedByAdminName': admin.fullName,
            'timestamp': DateTime.now().toIso8601String(),
          })),
        ),
      );
    }
  }

  Future<void> _recomputeSessionTotal(int sessionId) async {
    final row = await _db.customSelect(
      'SELECT COALESCE(SUM(line_total), 0.0) AS total FROM stocktake_items WHERE session_id = ?;',
      variables: [drift.Variable.withInt(sessionId)],
    ).getSingle();
    final total = (row.data['total'] as num?)?.toDouble() ?? 0.0;
    await _db.customStatement(
      'UPDATE stocktake_sessions SET total_cost_value = ? WHERE id = ?;',
      [total, sessionId],
    );
  }

  /// اعتماد جلسة الجرد: تحديث الكميات الفعلية في المخزون + تحديث أسعار البيع المقترحة + حفظ لقطة الجرد
  Future<double> approveSession(int sessionId, {int? userId}) async {
    final items = await getSessionItems(sessionId);
    if (items.isEmpty) {
      throw Exception('لا يمكن اعتماد جلسة جرد فارغة');
    }

    await _db.transaction(() async {
      // تجميع الأصناف حسب medicineId لتحديث الدفعات بدقة
      final grouped = <int, List<StocktakeItemEntity>>{};
      for (final item in items) {
        grouped.putIfAbsent(item.medicineId, () => []).add(item);
      }

      for (final entry in grouped.entries) {
        final medId = entry.key;
        final medItems = entry.value;

        // تصفير الدفعات القديمة لهذا الصنف ثم إدراج الدفعات المجرودة فعلياً (بدون حذف سجلات تاريخية مرتبطة بفواتير)
        await _db.customStatement(
          'UPDATE batches SET quantity = 0 WHERE medicine_id = ?;',
          [medId],
        );

        for (final itm in medItems) {
          if (itm.actualQty <= 0) continue;
          final expDt = itm.expiryDate != null && itm.expiryDate!.isNotEmpty
              ? DateTime.tryParse(itm.expiryDate!)
              : DateTime.now().add(const Duration(days: 365));
          final expTs = (expDt ?? DateTime.now().add(const Duration(days: 365))).millisecondsSinceEpoch ~/ 1000;
          final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;

          await _db.customStatement(
            'INSERT INTO batches (medicine_id, batch_number, expiry_date, quantity, purchase_price, received_at) '
            'VALUES (?, ?, ?, ?, ?, ?);',
            [
              medId,
              (itm.batchNo != null && itm.batchNo!.isNotEmpty) ? itm.batchNo : 'STK-$sessionId-$medId',
              expTs,
              itm.actualQty,
              itm.unitCost,
              nowTs,
            ],
          );

          // تحديث سعر الشراء وسعر البيع المعتمد (باكت / شريط / حبة) إذا أُدخلت أسعار في الجرد
          if (itm.unitCost > 0 || itm.sellingPrice > 0) {
            final pillsPerPack = UnitConverter.toTotalPills(
              packs: 1,
              qtyPerPack: itm.qtyPerPack,
              qtyPerStrip: itm.qtyPerStrip,
              medicineType: itm.medicineType,
            ).clamp(1, 999999);
            final qStrip = (itm.qtyPerStrip != null && itm.qtyPerStrip! > 0) ? itm.qtyPerStrip! : 1;

            final packCost = itm.unitCost * pillsPerPack;
            final packSell = itm.sellingPrice * pillsPerPack;
            final stripCost = itm.medicineType == 1 ? itm.unitCost * qStrip : null;
            final stripSell = itm.medicineType == 1 ? itm.sellingPrice * qStrip : null;

            await _db.customStatement(
              'UPDATE medicines SET '
              'purchase_price = CASE WHEN ? > 0 THEN ? ELSE purchase_price END, '
              'selling_price = CASE WHEN ? > 0 THEN ? ELSE selling_price END, '
              'pack_purchase_price = CASE WHEN ? > 0 THEN ? ELSE pack_purchase_price END, '
              'pack_selling_price = CASE WHEN ? > 0 THEN ? ELSE pack_selling_price END, '
              'strip_purchase_price = CASE WHEN ? IS NOT NULL AND ? > 0 THEN ? ELSE strip_purchase_price END, '
              'strip_selling_price = CASE WHEN ? IS NOT NULL AND ? > 0 THEN ? ELSE strip_selling_price END '
              'WHERE id = ?;',
              [
                itm.unitCost, itm.unitCost,
                itm.sellingPrice, itm.sellingPrice,
                packCost, packCost,
                packSell, packSell,
                stripCost, stripCost ?? 0, stripCost ?? 0,
                stripSell, stripSell ?? 0, stripSell ?? 0,
                medId,
              ],
            );
          }
        }
      }

      await _recomputeSessionTotal(sessionId);
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await _db.customStatement(
        'UPDATE stocktake_sessions SET status = \'approved\', approved_at = ? WHERE id = ?;',
        [nowTs, sessionId],
      );
    });

    final totalRow = await _db.customSelect(
      'SELECT total_cost_value FROM stocktake_sessions WHERE id = ?;',
      variables: [drift.Variable.withInt(sessionId)],
    ).getSingle();
    final totalCost = (totalRow.data['total_cost_value'] as num?)?.toDouble() ?? 0.0;

    CloudSyncService.scheduleSync(reason: 'stocktake_approved_$sessionId');
    AppRefreshBus.notify('stocktake_approved_$sessionId');
    return totalCost;
  }
}
