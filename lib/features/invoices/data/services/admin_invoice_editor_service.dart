// خدمة تعديل جميع الفواتير — للمدير فقط (Admin-Only Invoice Editing Service) - PharmaOS
// تغطي:
// 1. فواتير المبيعات (sales + sale_items + عكس/تطبيق الدفعات بالمخزون + الصندوق + Z-Report)
// 2. فواتير المشتريات (purchases + purchase_items + عكس/تطبيق الدفعات + حساب المورد الموحّد)
// 3. مرتجعات المبيعات (returns + return_items + عكس/تطبيق الدفعات + حساب العميل/الصندوق)
// 4. مرتجعات الموردين (supplier_returns + supplier_return_items + عكس/تطبيق الدفعات + حساب المورد)
// 5. الديون والفواتير السابقة (legacy_balances — دون مساس بالمخزون أو الصندوق)
//
// قفل أمني صارم: يتحقق برمجياً من أن المستخدم المنفّذ يحمل دور owner/admin في قاعدة البيانات،
// ويوثّق كل تعديل إلزامياً في audit_logs (من عدّل، متى، القديم، الجديد، والسبب) مع إطلاق AppRefreshBus.

import 'dart:convert';
import 'package:drift/drift.dart' as drift;

import '../../../../core/database/app_database.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../fiscal_year/data/fiscal_year_closing_service.dart';

class AdminPermissionDeniedException implements Exception {
  final String message;
  const AdminPermissionDeniedException(this.message);

  @override
  String toString() => message;
}

class EditableInvoiceLineInput {
  final int lineId;
  final int medicineId;
  final String medicineName;
  final int batchId;
  final int quantity; // بالوحدة الأساسية
  final double unitPrice; // سعر الوحدة الأساسية (بيع أو تكلفة)

  const EditableInvoiceLineInput({
    required this.lineId,
    required this.medicineId,
    required this.medicineName,
    required this.batchId,
    required this.quantity,
    required this.unitPrice,
  });

  double get subtotal => double.parse((quantity * unitPrice).toStringAsFixed(2));
}

class AdminInvoiceEditorService {
  final AppDatabase _db;

  AdminInvoiceEditorService(this._db);

  /// قفل أمني إلزامي في طبقة الخدمة: يرفض أي مستخدم غير المدير (owner/admin)
  Future<UserRow> _assertAdminUser(int actingUserId, {AppRole? actingRole}) async {
    if (actingRole != null && !RoleGuard.isAdminRole(actingRole)) {
      throw const AdminPermissionDeniedException(
        'مرفوض أمنياً: تعديل الفواتير مسموح للمدير فقط (Admin/Owner Only).',
      );
    }
    final user = await (_db.select(_db.users)..where((u) => u.id.equals(actingUserId))).getSingleOrNull();
    if (user == null) {
      throw const AdminPermissionDeniedException('مرفوض أمنياً: المستخدم غير موجود في النظام.');
    }
    if (!user.isActive) {
      throw const AdminPermissionDeniedException('مرفوض أمنياً: حساب المستخدم معطّل.');
    }
    if (!RoleGuard.isAdminRoleName(user.role)) {
      throw AdminPermissionDeniedException(
        'مرفوض أمنياً: الحساب "${user.username}" (${user.role}) لا يملك صلاحية المدير لتعديل الفواتير.',
      );
    }
    return user;
  }

  void _assertReason(String editReason) {
    if (editReason.trim().isEmpty) {
      throw const FormatException('سبب التعديل إلزامي للتوثيق في سجل الرقابة (audit_log).');
    }
  }

  Future<void> _writeAudit({
    required UserRow admin,
    required String actionType,
    required String targetTable,
    required String recordId,
    required Map<String, dynamic> oldSnapshot,
    required Map<String, dynamic> newSnapshot,
    required String editReason,
  }) async {
    final nowIso = DateTime.now().toIso8601String();
    final newWithMeta = {
      ...newSnapshot,
      'reason': editReason.trim(),
      'editedByUserId': admin.id,
      'editedByUsername': admin.username,
      'editedAt': nowIso,
    };
    await _db.into(_db.auditLogs).insert(
      AuditLogsCompanion.insert(
        userId: drift.Value(admin.id),
        actionType: actionType,
        targetTable: targetTable,
        recordId: drift.Value(recordId),
        oldValue: drift.Value(jsonEncode(oldSnapshot)),
        newValue: drift.Value(jsonEncode(newWithMeta)),
      ),
    );
  }

  // ==================== 1. تعديل فاتورة مبيعات (Sales) ====================
  Future<void> editSaleInvoice({
    required int saleId,
    required List<EditableInvoiceLineInput> updatedLines,
    required double discount,
    required String paymentMethod,
    required String editReason,
    required int actingUserId,
    AppRole? actingRole,
  }) async {
    final admin = await _assertAdminUser(actingUserId, actingRole: actingRole);
    _assertReason(editReason);
    if (updatedLines.isEmpty) {
      throw const FormatException('لا يمكن حفظ فاتورة مبيعات فارغة بدون أصناف.');
    }
    if (discount < 0) {
      throw const FormatException('الخصم لا يمكن أن يكون سالباً.');
    }

    await _db.transaction(() async {
      final sale = await (_db.select(_db.sales)..where((s) => s.id.equals(saleId))).getSingleOrNull();
      if (sale == null) throw const FormatException('فاتورة المبيعات غير موجودة.');
      await FiscalYearClosingService.assertDateNotInClosedYear(_db, sale.createdAt);

      final oldItems = await (_db.select(_db.saleItems)..where((i) => i.saleId.equals(saleId))).get();
      final oldSnapshot = {
        'invoiceNumber': sale.invoiceNumber,
        'subTotal': sale.subTotal,
        'discount': sale.discount,
        'totalAmount': sale.totalAmount,
        'paymentMethod': sale.paymentMethod,
        'items': oldItems
            .map((it) => {'id': it.id, 'medicineId': it.medicineId, 'batchId': it.batchId, 'qty': it.quantity, 'unitPrice': it.unitPrice})
            .toList(),
      };

      // أ) عكس الأثر المخزني القديم بالكامل (إعادة الكميات المباعة سابقاً إلى دفعاتها)
      for (final oldIt in oldItems) {
        if (oldIt.batchId != null && oldIt.batchId! > 0) {
          await _db.customStatement(
            'UPDATE batches SET quantity = quantity + ? WHERE id = ?;',
            [oldIt.quantity, oldIt.batchId],
          );
        }
      }

      // ب) التحقق من توفر الكميات الجديدة وخصمها بدقة
      final Map<int, int> neededByBatch = {};
      for (final line in updatedLines) {
        if (line.quantity <= 0) {
          throw FormatException('كمية الصنف "${line.medicineName}" يجب أن تكون أكبر من صفر.');
        }
        if (line.unitPrice < 0) {
          throw FormatException('سعر الصنف "${line.medicineName}" لا يمكن أن يكون سالباً.');
        }
        neededByBatch[line.batchId] = (neededByBatch[line.batchId] ?? 0) + line.quantity;
      }

      for (final entry in neededByBatch.entries) {
        final b = await (_db.select(_db.batches)..where((x) => x.id.equals(entry.key))).getSingleOrNull();
        if (b == null || b.quantity < entry.value) {
          throw FormatException(
            'الكمية المتوفرة في الدفعة #${entry.key} (${b?.quantity ?? 0}) غير كافية لتطبيق التعديل (${entry.value}).',
          );
        }
      }

      // حذف السطور القديمة وإدراج السطور المعدّلة وخصم المخزون الجديد
      await (_db.delete(_db.saleItems)..where((i) => i.saleId.equals(saleId))).go();

      double newSubTotal = 0.0;
      for (final line in updatedLines) {
        final sub = line.subtotal;
        newSubTotal += sub;
        await _db.into(_db.saleItems).insert(
          SaleItemsCompanion.insert(
            saleId: saleId,
            medicineId: line.medicineId,
            batchId: drift.Value(line.batchId > 0 ? line.batchId : null),
            quantity: line.quantity,
            unitPrice: line.unitPrice,
            subtotal: sub,
            total: drift.Value(sub),
            selectedQuantity: drift.Value(line.quantity),
          ),
        );
        if (line.batchId > 0) {
          await _db.customStatement(
            'UPDATE batches SET quantity = quantity - ? WHERE id = ?;',
            [line.quantity, line.batchId],
          );
        }
      }

      final safeDiscount = discount > newSubTotal ? newSubTotal : discount;
      final newTotal = double.parse((newSubTotal - safeDiscount + sale.taxAmount).toStringAsFixed(2));
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;

      await (_db.update(_db.sales)..where((s) => s.id.equals(saleId))).write(
        SalesCompanion(
          subTotal: drift.Value(newSubTotal),
          discount: drift.Value(safeDiscount),
          totalAmount: drift.Value(newTotal),
          paymentMethod: drift.Value(paymentMethod),
        ),
      );
      await _db.customStatement(
        'UPDATE sales SET updated_at = ?, updated_by = ? WHERE id = ?;',
        [nowTs, admin.id, saleId],
      );

      await _writeAudit(
        admin: admin,
        actionType: 'SALE_INVOICE_EDITED',
        targetTable: 'sales',
        recordId: saleId.toString(),
        oldSnapshot: oldSnapshot,
        newSnapshot: {
          'invoiceNumber': sale.invoiceNumber,
          'subTotal': newSubTotal,
          'discount': safeDiscount,
          'totalAmount': newTotal,
          'paymentMethod': paymentMethod,
          'items': updatedLines
              .map((l) => {'medicineId': l.medicineId, 'batchId': l.batchId, 'qty': l.quantity, 'unitPrice': l.unitPrice})
              .toList(),
        },
        editReason: editReason,
      );
    });

    CloudSyncService.scheduleSync(reason: 'sale_edited_$saleId');
    AppRefreshBus.notify('sale_edited_$saleId');
  }

  // ==================== 2. تعديل فاتورة مشتريات (Purchases) ====================
  Future<void> editPurchaseInvoice({
    required int purchaseId,
    required List<EditableInvoiceLineInput> updatedLines,
    required double paidAmount,
    String? supplierInvoiceRef,
    required String paymentMethod,
    required String editReason,
    required int actingUserId,
    AppRole? actingRole,
  }) async {
    final admin = await _assertAdminUser(actingUserId, actingRole: actingRole);
    _assertReason(editReason);
    if (updatedLines.isEmpty) {
      throw const FormatException('لا يمكن حفظ فاتورة مشتريات فارغة بدون أصناف.');
    }
    if (paidAmount < 0) {
      throw const FormatException('المبلغ المدفوع لا يمكن أن يكون سالباً.');
    }

    await _db.transaction(() async {
      final purchase = await (_db.select(_db.purchases)..where((p) => p.id.equals(purchaseId))).getSingleOrNull();
      if (purchase == null) throw const FormatException('فاتورة المشتريات غير موجودة.');
      await FiscalYearClosingService.assertDateNotInClosedYear(_db, purchase.createdAt);

      final oldItems = await (_db.select(_db.purchaseItems)..where((i) => i.purchaseId.equals(purchaseId))).get();
      final oldSnapshot = {
        'purchaseNumber': purchase.purchaseNumber,
        'supplierInvoiceRef': purchase.supplierInvoiceRef,
        'totalAmount': purchase.totalAmount,
        'paidAmount': purchase.paidAmount,
        'paymentMethod': purchase.paymentMethod,
        'items': oldItems
            .map((it) => {'id': it.id, 'medicineId': it.medicineId, 'batchId': it.batchId, 'qty': it.quantity, 'unitCost': it.unitCost})
            .toList(),
      };

      // حساب فرق المخزون لكل دفعة (newQty - oldQty) لضمان عدم هبوط المخزون تحت الصفر
      final Map<int, int> oldByBatch = {};
      for (final it in oldItems) {
        oldByBatch[it.batchId] = (oldByBatch[it.batchId] ?? 0) + it.quantity;
      }
      final Map<int, int> newByBatch = {};
      final Map<int, double> newCostByBatch = {};
      for (final line in updatedLines) {
        if (line.quantity <= 0) {
          throw FormatException('كمية الصنف "${line.medicineName}" يجب أن تكون أكبر من صفر.');
        }
        if (line.unitPrice < 0) {
          throw FormatException('تكلفة الصنف "${line.medicineName}" لا يمكن أن تكون سالبة.');
        }
        newByBatch[line.batchId] = (newByBatch[line.batchId] ?? 0) + line.quantity;
        newCostByBatch[line.batchId] = line.unitPrice;
      }

      final allBatchIds = {...oldByBatch.keys, ...newByBatch.keys};
      for (final bId in allBatchIds) {
        final delta = (newByBatch[bId] ?? 0) - (oldByBatch[bId] ?? 0);
        final batch = await (_db.select(_db.batches)..where((x) => x.id.equals(bId))).getSingleOrNull();
        if (batch == null) {
          throw FormatException('الدفعة #$bId المرتبطة بالفاتورة غير موجودة.');
        }
        if (batch.quantity + delta < 0) {
          throw FormatException(
            'لا يمكن إنقاص كمية الدفعة #${batch.batchNumber ?? bId} بمقدار ${delta.abs()} لأن الرصيد المتبقي حالياً هو ${batch.quantity} فقط (تم بيع جزء منها).',
          );
        }
      }

      // تطبيق التعديل على الدفعات وبنود الشراء
      for (final bId in allBatchIds) {
        final delta = (newByBatch[bId] ?? 0) - (oldByBatch[bId] ?? 0);
        if (delta != 0) {
          await _db.customStatement(
            'UPDATE batches SET quantity = quantity + ? WHERE id = ?;',
            [delta, bId],
          );
        }
        if (newCostByBatch.containsKey(bId)) {
          await _db.customStatement(
            'UPDATE batches SET purchase_price = ? WHERE id = ?;',
            [newCostByBatch[bId], bId],
          );
        }
      }

      await (_db.delete(_db.purchaseItems)..where((i) => i.purchaseId.equals(purchaseId))).go();
      double newSubTotal = 0.0;
      for (final line in updatedLines) {
        final sub = line.subtotal;
        newSubTotal += sub;
        await _db.into(_db.purchaseItems).insert(
          PurchaseItemsCompanion.insert(
            purchaseId: purchaseId,
            medicineId: line.medicineId,
            batchId: line.batchId,
            quantity: line.quantity,
            unitCost: line.unitPrice,
            subtotal: sub,
            total: drift.Value(sub),
          ),
        );
      }

      final newTotal = double.parse((newSubTotal + purchase.taxAmount).toStringAsFixed(2));
      final safePaid = paidAmount > newTotal ? newTotal : paidAmount;
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;

      await (_db.update(_db.purchases)..where((p) => p.id.equals(purchaseId))).write(
        PurchasesCompanion(
          supplierInvoiceRef: drift.Value(supplierInvoiceRef?.trim()),
          subTotal: drift.Value(newSubTotal),
          totalAmount: drift.Value(newTotal),
          paidAmount: drift.Value(safePaid),
          paymentMethod: drift.Value(paymentMethod),
        ),
      );
      await _db.customStatement(
        'UPDATE purchases SET updated_at = ?, updated_by = ? WHERE id = ?;',
        [nowTs, admin.id, purchaseId],
      );

      await _writeAudit(
        admin: admin,
        actionType: 'PURCHASE_INVOICE_EDITED',
        targetTable: 'purchases',
        recordId: purchaseId.toString(),
        oldSnapshot: oldSnapshot,
        newSnapshot: {
          'purchaseNumber': purchase.purchaseNumber,
          'supplierInvoiceRef': supplierInvoiceRef?.trim(),
          'totalAmount': newTotal,
          'paidAmount': safePaid,
          'paymentMethod': paymentMethod,
          'items': updatedLines
              .map((l) => {'medicineId': l.medicineId, 'batchId': l.batchId, 'qty': l.quantity, 'unitCost': l.unitPrice})
              .toList(),
        },
        editReason: editReason,
      );
    });

    CloudSyncService.scheduleSync(reason: 'purchase_edited_$purchaseId');
    AppRefreshBus.notify('purchase_edited_$purchaseId');
  }

  // ==================== 3. تعديل مرتجع مبيعات (Customer Returns) ====================
  Future<void> editCustomerReturn({
    required int returnId,
    required List<EditableInvoiceLineInput> updatedLines,
    required String returnReason,
    required String paymentMethod,
    required String editReason,
    required int actingUserId,
    AppRole? actingRole,
  }) async {
    final admin = await _assertAdminUser(actingUserId, actingRole: actingRole);
    _assertReason(editReason);
    if (updatedLines.isEmpty) {
      throw const FormatException('لا يمكن حفظ فاتورة مرتجع مبيعات بدون أصناف.');
    }

    await _db.transaction(() async {
      final ret = await (_db.select(_db.returns)..where((r) => r.id.equals(returnId))).getSingleOrNull();
      if (ret == null) throw const FormatException('فاتورة المرتجع غير موجودة.');
      await FiscalYearClosingService.assertDateNotInClosedYear(_db, ret.createdAt);

      final oldItems = await (_db.select(_db.returnItems)..where((i) => i.returnId.equals(returnId))).get();
      final oldSnapshot = {
        'returnId': ret.id,
        'saleId': ret.saleId,
        'totalAmount': ret.totalAmount,
        'paymentMethod': ret.paymentMethod,
        'reason': ret.reason,
        'items': oldItems.map((it) => {'medicineId': it.medicineId, 'qty': it.quantity, 'unitPrice': it.unitPrice}).toList(),
      };

      // مرتجع العميل كان قد زاد المخزون بـ oldQty؛ نحدد الدفعة المرتبطة عبر originalSaleItemId أو أحدث دفعة للدواء
      Future<int?> resolveBatchForReturnItem(int medicineId, int? originalSaleItemId) async {
        if (originalSaleItemId != null) {
          final si = await (_db.select(_db.saleItems)..where((s) => s.id.equals(originalSaleItemId))).getSingleOrNull();
          if (si?.batchId != null) return si!.batchId;
        }
        final b = await (_db.select(_db.batches)
              ..where((x) => x.medicineId.equals(medicineId))
              ..orderBy([(x) => drift.OrderingTerm.desc(x.id)])
              ..limit(1))
            .getSingleOrNull();
        return b?.id;
      }

      final Map<int, int> oldByBatch = {};
      for (final it in oldItems) {
        final bId = await resolveBatchForReturnItem(it.medicineId, it.originalSaleItemId);
        if (bId != null) {
          oldByBatch[bId] = (oldByBatch[bId] ?? 0) + it.quantity;
        }
      }
      final Map<int, int> newByBatch = {};
      for (final line in updatedLines) {
        if (line.quantity <= 0) throw FormatException('الكمية يجب أن تكون أكبر من صفر للصنف "${line.medicineName}".');
        final bId = line.batchId > 0 ? line.batchId : await resolveBatchForReturnItem(line.medicineId, null);
        if (bId != null) {
          newByBatch[bId] = (newByBatch[bId] ?? 0) + line.quantity;
        }
      }

      for (final bId in {...oldByBatch.keys, ...newByBatch.keys}) {
        final delta = (newByBatch[bId] ?? 0) - (oldByBatch[bId] ?? 0);
        final batch = await (_db.select(_db.batches)..where((x) => x.id.equals(bId))).getSingleOrNull();
        if (batch == null || batch.quantity + delta < 0) {
          throw FormatException('الرصيد المتوفر في الدفعة #$bId لا يسمح بإنقاص المرتجع بهذا المقدار.');
        }
      }
      for (final bId in {...oldByBatch.keys, ...newByBatch.keys}) {
        final delta = (newByBatch[bId] ?? 0) - (oldByBatch[bId] ?? 0);
        if (delta != 0) {
          await _db.customStatement('UPDATE batches SET quantity = quantity + ? WHERE id = ?;', [delta, bId]);
        }
      }

      await (_db.delete(_db.returnItems)..where((i) => i.returnId.equals(returnId))).go();
      double newTotal = 0.0;
      for (final line in updatedLines) {
        final sub = line.subtotal;
        newTotal += sub;
        await _db.into(_db.returnItems).insert(
          ReturnItemsCompanion.insert(
            returnId: returnId,
            medicineId: line.medicineId,
            quantity: line.quantity,
            unitPrice: line.unitPrice,
            subtotal: sub,
          ),
        );
      }

      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await (_db.update(_db.returns)..where((r) => r.id.equals(returnId))).write(
        ReturnsCompanion(
          totalAmount: drift.Value(double.parse(newTotal.toStringAsFixed(2))),
          paymentMethod: drift.Value(paymentMethod),
          reason: drift.Value(returnReason.trim()),
        ),
      );
      await _db.customStatement(
        'UPDATE returns SET updated_at = ?, updated_by = ? WHERE id = ?;',
        [nowTs, admin.id, returnId],
      );

      await _writeAudit(
        admin: admin,
        actionType: 'CUSTOMER_RETURN_EDITED',
        targetTable: 'returns',
        recordId: returnId.toString(),
        oldSnapshot: oldSnapshot,
        newSnapshot: {
          'totalAmount': newTotal,
          'paymentMethod': paymentMethod,
          'reason': returnReason.trim(),
          'items': updatedLines.map((l) => {'batchId': l.batchId, 'qty': l.quantity, 'unitPrice': l.unitPrice}).toList(),
        },
        editReason: editReason,
      );
    });

    CloudSyncService.scheduleSync(reason: 'customer_return_edited_$returnId');
    AppRefreshBus.notify('customer_return_edited_$returnId');
  }

  // ==================== 4. تعديل مرتجع موردين (Supplier Returns) ====================
  Future<void> editSupplierReturn({
    required int supplierReturnId,
    required List<EditableInvoiceLineInput> updatedLines,
    required String returnReason,
    String? notes,
    required String settlementMethod,
    required String editReason,
    required int actingUserId,
    AppRole? actingRole,
  }) async {
    final admin = await _assertAdminUser(actingUserId, actingRole: actingRole);
    _assertReason(editReason);
    if (updatedLines.isEmpty) {
      throw const FormatException('لا يمكن حفظ مرتجع مورد فارغ بدون أصناف.');
    }

    await _db.transaction(() async {
      final header = await _db.customSelect(
        'SELECT * FROM supplier_returns WHERE id = ? LIMIT 1;',
        variables: [drift.Variable.withInt(supplierReturnId)],
      ).getSingleOrNull();
      if (header == null) throw const FormatException('مرتجع المورد غير موجود.');
      final srSec = (header.data['created_at'] as num?)?.toInt() ?? 0;
      if (srSec > 0) {
        await FiscalYearClosingService.assertDateNotInClosedYear(
          _db,
          DateTime.fromMillisecondsSinceEpoch(srSec * 1000),
        );
      }

      final oldItemRows = await _db.customSelect(
        'SELECT * FROM supplier_return_items WHERE supplier_return_id = ?;',
        variables: [drift.Variable.withInt(supplierReturnId)],
      ).get();

      final oldSnapshot = {
        'returnNumber': header.read<String>('return_number'),
        'totalAmount': (header.data['total_amount'] as num?)?.toDouble() ?? 0.0,
        'settlementMethod': header.readNullable<String>('settlement_method'),
        'reason': header.readNullable<String>('reason'),
        'notes': header.readNullable<String>('notes'),
        'items': oldItemRows
            .map((r) => {'batchId': r.read<int>('batch_id'), 'qty': r.read<int>('quantity'), 'unitCost': r.data['unit_cost']})
            .toList(),
      };

      // أ) عكس خصم المرتجع القديم (إرجاع الكميات القديمة إلى دفعاتها مؤقتاً داخل المعاملة)
      for (final r in oldItemRows) {
        await _db.customStatement(
          'UPDATE batches SET quantity = quantity + ? WHERE id = ?;',
          [r.read<int>('quantity'), r.read<int>('batch_id')],
        );
      }

      // ب) التحقق من كفاية المخزون للكميات المعدّلة الجديدة ثم الخصم
      final Map<int, int> reqByBatch = {};
      for (final line in updatedLines) {
        if (line.quantity <= 0) throw FormatException('الكمية يجب أن تكون أكبر من صفر للصنف "${line.medicineName}".');
        reqByBatch[line.batchId] = (reqByBatch[line.batchId] ?? 0) + line.quantity;
      }
      for (final entry in reqByBatch.entries) {
        final b = await (_db.select(_db.batches)..where((x) => x.id.equals(entry.key))).getSingleOrNull();
        if (b == null || b.quantity < entry.value) {
          throw FormatException('الكمية المتوفرة في الدفعة #${entry.key} (${b?.quantity ?? 0}) أقل من الكمية المرتجعة الجديدة (${entry.value}).');
        }
      }

      await _db.customStatement(
        'DELETE FROM supplier_return_items WHERE supplier_return_id = ?;',
        [supplierReturnId],
      );

      double newTotal = 0.0;
      for (final line in updatedLines) {
        final sub = line.subtotal;
        newTotal += sub;
        await _db.customStatement(
          'INSERT INTO supplier_return_items '
          '(supplier_return_id, medicine_id, batch_id, quantity, unit_type, unit_qty, unit_cost, line_total, reason) '
          "VALUES (?, ?, ?, ?, 'pill', ?, ?, ?, ?);",
          [supplierReturnId, line.medicineId, line.batchId, line.quantity, line.quantity, line.unitPrice, sub, returnReason.trim()],
        );
        await _db.customStatement(
          'UPDATE batches SET quantity = quantity - ? WHERE id = ?;',
          [line.quantity, line.batchId],
        );
      }

      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await _db.customStatement(
        'UPDATE supplier_returns SET total_amount = ?, settlement_method = ?, reason = ?, notes = ?, updated_at = ?, updated_by = ? WHERE id = ?;',
        [
          double.parse(newTotal.toStringAsFixed(2)),
          settlementMethod,
          returnReason.trim(),
          notes?.trim(),
          nowTs,
          admin.id,
          supplierReturnId,
        ],
      );

      await _writeAudit(
        admin: admin,
        actionType: 'SUPPLIER_RETURN_EDITED',
        targetTable: 'supplier_returns',
        recordId: supplierReturnId.toString(),
        oldSnapshot: oldSnapshot,
        newSnapshot: {
          'returnNumber': header.read<String>('return_number'),
          'totalAmount': newTotal,
          'settlementMethod': settlementMethod,
          'reason': returnReason.trim(),
          'notes': notes?.trim(),
          'items': updatedLines.map((l) => {'batchId': l.batchId, 'qty': l.quantity, 'unitCost': l.unitPrice}).toList(),
        },
        editReason: editReason,
      );
    });

    CloudSyncService.scheduleSync(reason: 'supplier_return_edited_$supplierReturnId');
    AppRefreshBus.notify('supplier_return_edited_$supplierReturnId');
  }

  // ==================== 5. تعديل دين قديم / فاتورة سابقة (Legacy Balances) ====================
  Future<void> editLegacyBalance({
    required int legacyId,
    String? invoiceNumber,
    required String direction,
    required double amount,
    required String currencyCode,
    required String docDate,
    String? notes,
    required String editReason,
    required int actingUserId,
    AppRole? actingRole,
  }) async {
    final admin = await _assertAdminUser(actingUserId, actingRole: actingRole);
    _assertReason(editReason);
    if (amount <= 0) {
      throw const FormatException('المبلغ يجب أن يكون أكبر من صفر.');
    }

    await _db.transaction(() async {
      final oldRow = await _db.customSelect(
        'SELECT * FROM legacy_balances WHERE id = ? LIMIT 1;',
        variables: [drift.Variable.withInt(legacyId)],
      ).getSingleOrNull();
      if (oldRow == null) throw const FormatException('سجل الدين القديم غير موجود.');
      await FiscalYearClosingService.assertIsoDateNotInClosedYear(
        _db,
        oldRow.readNullable<String>('doc_date') ?? '',
      );
      await FiscalYearClosingService.assertIsoDateNotInClosedYear(_db, docDate);

      final rateRow = await _db.customSelect(
        'SELECT rate_to_base FROM exchange_rates WHERE code = ? LIMIT 1;',
        variables: [drift.Variable.withString(currencyCode)],
      ).getSingleOrNull();
      final rate = (rateRow?.data['rate_to_base'] as num?)?.toDouble() ?? 1.0;
      final safeRate = rate <= 0 ? 1.0 : rate;
      final baseAmount = double.parse((amount * safeRate).toStringAsFixed(2));
      final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;

      final oldSnapshot = {
        'partyType': oldRow.read<String>('party_type'),
        'partyName': oldRow.read<String>('party_name'),
        'invoiceNumber': oldRow.readNullable<String>('invoice_number'),
        'direction': oldRow.read<String>('direction'),
        'amount': (oldRow.data['amount'] as num?)?.toDouble() ?? 0.0,
        'currencyCode': oldRow.read<String>('currency_code'),
        'baseAmount': (oldRow.data['base_amount'] as num?)?.toDouble() ?? 0.0,
        'docDate': oldRow.read<String>('doc_date'),
        'notes': oldRow.readNullable<String>('notes'),
      };

      final cleanInv = (invoiceNumber != null && invoiceNumber.trim().isNotEmpty) ? invoiceNumber.trim() : null;
      await _db.customStatement(
        'UPDATE legacy_balances SET invoice_number = ?, direction = ?, amount = ?, currency_code = ?, '
        'exchange_rate = ?, base_amount = ?, doc_date = ?, notes = ?, updated_at = ?, updated_by = ? WHERE id = ?;',
        [
          cleanInv,
          direction,
          amount,
          currencyCode,
          safeRate,
          baseAmount,
          docDate,
          notes?.trim(),
          nowTs,
          admin.id,
          legacyId,
        ],
      );

      await _writeAudit(
        admin: admin,
        actionType: 'LEGACY_BALANCE_EDITED',
        targetTable: 'legacy_balances',
        recordId: legacyId.toString(),
        oldSnapshot: oldSnapshot,
        newSnapshot: {
          'invoiceNumber': cleanInv,
          'direction': direction,
          'amount': amount,
          'currencyCode': currencyCode,
          'baseAmount': baseAmount,
          'docDate': docDate,
          'notes': notes?.trim(),
        },
        editReason: editReason,
      );
    });

    CloudSyncService.scheduleSync(reason: 'legacy_balance_edited_$legacyId');
    AppRefreshBus.notify('legacy_balance_edited_$legacyId');
  }
}
