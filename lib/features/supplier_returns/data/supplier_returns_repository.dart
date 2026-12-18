// مستودع وحدة مرتجعات الموردين الكاملة (Supplier Returns) - PharmaOS
// داخل معاملة ذرّية (Transaction) واحدة:
// 1. التحقق الصارم من عدم إرجاع كمية أكبر من المتوفر في الدفعة المحددة.
// 2. خصم الكمية من الدفعة في batches + تسجيل المرتجع وبنوده في supplier_returns / supplier_return_items.
// 3. تسجيل قيد محاسبي متوازن في الأستاذ العام (تخفيض ذمة المورد 2101 أو إيداع نقدي 1101 مقابل تخفيض المخزون 1102).
// 4. توثيق في audit_logs + تحديث فوري عبر AppRefreshBus ومزامنة سحابية.

import 'package:drift/drift.dart' as drift;
import '../../../core/database/app_database.dart';
import '../../../core/services/app_refresh_bus.dart';
import '../../../core/services/cloud_sync_service.dart';
import '../../../core/utils/unit_converter.dart';
import '../../accounting/domain/entities/accounting_entities.dart';
import '../../accounting/domain/repositories/general_ledger_repository.dart';

class ReturnableBatchEntity {
  final int batchId;
  final int medicineId;
  final String medicineNameAr;
  final String? medicineNameEn;
  final String barcode;
  final String? batchNumber;
  final DateTime? expiryDate;
  final int availableQty; // بالوحدة الأساسية (حبة/قطعة)
  final double purchasePrice; // تكلفة الوحدة الأساسية
  final int qtyPerPack;
  final int qtyPerStrip;
  final int medicineType;
  final double? packPurchasePrice;
  final double? stripPurchasePrice;
  final String unit;
  final int? purchaseId;
  final String? purchaseNumber;

  const ReturnableBatchEntity({
    required this.batchId,
    required this.medicineId,
    required this.medicineNameAr,
    this.medicineNameEn,
    required this.barcode,
    this.batchNumber,
    this.expiryDate,
    required this.availableQty,
    required this.purchasePrice,
    this.qtyPerPack = 1,
    this.qtyPerStrip = 1,
    this.medicineType = 1,
    this.packPurchasePrice,
    this.stripPurchasePrice,
    this.unit = 'حبة',
    this.purchaseId,
    this.purchaseNumber,
  });

  int get safeStripsPerPack => qtyPerPack > 0 ? qtyPerPack : 1;
  int get pillsPerStrip => qtyPerStrip > 0 ? qtyPerStrip : 1;
  int get pillsPerPack => safeStripsPerPack * pillsPerStrip;

  /// وصف تعبئة واضح ومفصّل (مثلاً: الباكت = 2 شريط × 10 حبات = 20 حبة)
  String get packagingDescription {
    if (pillsPerPack <= 1) {
      return 'التعبئة: وحدة مفردة ($unit)';
    }
    if (safeStripsPerPack > 1 && pillsPerStrip > 1) {
      return 'التعبئة: الباكت = $safeStripsPerPack شريط • الشريط = $pillsPerStrip حبة (إجمالي $pillsPerPack حبة/باكت)';
    }
    if (safeStripsPerPack > 1) {
      return 'التعبئة: الباكت = $safeStripsPerPack شريط';
    }
    return 'التعبئة: الباكت = $pillsPerPack حبة';
  }

  /// عرض الرصيد الفعلي بالباكت والشريط والحبة بشكل واضح يمنع أي التباس
  String formatStockQuantity(int baseQty) {
    if (baseQty <= 0) return '0';
    if (pillsPerPack <= 1) {
      return '$baseQty $unit';
    }
    final formatted = UnitConverter.formatQuantity(
      totalPills: baseQty,
      qtyPerCarton: null,
      qtyPerPack: safeStripsPerPack,
      qtyPerStrip: pillsPerStrip,
      medicineType: medicineType,
    );
    return '$formatted (إجمالي $baseQty حبة)';
  }

  /// نص واضح لخيار الوحدة داخل القائمة المنسدلة (يميز تماماً بين سعة الباكت وعدد البواكت بالمخزون)
  String unitOptionLabel(String unitType) {
    if (unitType == 'pack') {
      if (safeStripsPerPack > 1 && pillsPerStrip > 1) {
        return 'باكت (الباكت فيه $safeStripsPerPack شريط × $pillsPerStrip حبة = $pillsPerPack حبة)';
      }
      return 'باكت (سعة الباكت: $pillsPerPack حبة)';
    }
    if (unitType == 'strip') {
      return 'شريط (الشريط فيه $pillsPerStrip حبة)';
    }
    return 'حبة / قطعة مفردة (1)';
  }

  double costForUnit(String unitType) {
    if (unitType == 'pack') {
      if (packPurchasePrice != null && packPurchasePrice! > 0) return packPurchasePrice!;
      return purchasePrice * pillsPerPack;
    }
    if (unitType == 'strip') {
      if (stripPurchasePrice != null && stripPurchasePrice! > 0) return stripPurchasePrice!;
      return purchasePrice * pillsPerStrip;
    }
    return purchasePrice;
  }

  int multiplierForUnit(String unitType) {
    if (unitType == 'pack') return pillsPerPack;
    if (unitType == 'strip') return pillsPerStrip;
    return 1;
  }
}

class SupplierReturnDraftItem {
  final int medicineId;
  final String medicineName;
  final int batchId;
  final String? batchNo;
  final String? expiryDate;
  final int availableQtyAtSelection;
  final int quantity; // بالوحدة الأساسية (التي ستُخصم من batches.quantity)
  final String unitType; // 'pack' | 'strip' | 'pill'
  final int unitQty; // الكمية بالوحدة المختارة
  final double unitCost; // تكلفة الوحدة الأساسية
  final double lineTotal;
  final String? reason;

  const SupplierReturnDraftItem({
    required this.medicineId,
    required this.medicineName,
    required this.batchId,
    this.batchNo,
    this.expiryDate,
    required this.availableQtyAtSelection,
    required this.quantity,
    required this.unitType,
    required this.unitQty,
    required this.unitCost,
    required this.lineTotal,
    this.reason,
  });
}

class SupplierReturnItemEntity {
  final int id;
  final int supplierReturnId;
  final int medicineId;
  final String medicineName;
  final int batchId;
  final int quantity;
  final String unitType;
  final int unitQty;
  final double unitCost;
  final double lineTotal;
  final String? expiryDate;
  final String? batchNo;
  final String? reason;

  const SupplierReturnItemEntity({
    required this.id,
    required this.supplierReturnId,
    required this.medicineId,
    required this.medicineName,
    required this.batchId,
    required this.quantity,
    required this.unitType,
    required this.unitQty,
    required this.unitCost,
    required this.lineTotal,
    this.expiryDate,
    this.batchNo,
    this.reason,
  });

  String get unitLabelAr {
    switch (unitType) {
      case 'pack':
        return 'باكت';
      case 'strip':
        return 'شريط';
      default:
        return 'حبة/قطعة';
    }
  }
}

class SupplierReturnReplacementDraft {
  final int medicineId;
  final String medicineName;
  final int quantity; // بالوحدة الأساسية (حبة/علبة/مل)
  final String unitType; // 'pack' | 'strip' | 'pill'
  final int unitQty;
  final double unitCost; // تكلفة الوحدة المختارة
  final String batchNumber;
  final DateTime expiryDate;

  const SupplierReturnReplacementDraft({
    required this.medicineId,
    required this.medicineName,
    required this.quantity,
    required this.unitType,
    required this.unitQty,
    required this.unitCost,
    required this.batchNumber,
    required this.expiryDate,
  });

  double get lineTotal => double.parse((unitQty * unitCost).toStringAsFixed(2));
  double get baseUnitCost => quantity > 0 ? double.parse((lineTotal / quantity).toStringAsFixed(4)) : unitCost;
}

class SupplierReturnReplacementEntity {
  final int id;
  final int supplierReturnId;
  final int medicineId;
  final String medicineName;
  final int? batchId;
  final String? batchNumber;
  final String? expiryDate;
  final int quantity;
  final String unitType;
  final int unitQty;
  final double unitCost;
  final double lineTotal;

  const SupplierReturnReplacementEntity({
    required this.id,
    required this.supplierReturnId,
    required this.medicineId,
    required this.medicineName,
    this.batchId,
    this.batchNumber,
    this.expiryDate,
    required this.quantity,
    required this.unitType,
    required this.unitQty,
    required this.unitCost,
    required this.lineTotal,
  });
}

class SupplierReturnEntity {
  final int id;
  final String returnNumber;
  final int supplierId;
  final String supplierName;
  final int? purchaseInvoiceId;
  final String? purchaseInvoiceRef;
  final String currencyCode;
  final double exchangeRate;
  final double totalAmount;
  final double replacementTotal;
  final double netDifference; // replacementTotal - totalAmount
  final String settlementMethod; // 'deduct_balance' | 'cash_refund' | 'replace_same_item' | 'replace_other_item'
  final String? reason;
  final String? notes;
  final String? attachmentImagePath;
  final int createdBy;
  final DateTime createdAt;
  final List<SupplierReturnItemEntity> items;
  final List<SupplierReturnReplacementEntity> replacements;

  const SupplierReturnEntity({
    required this.id,
    required this.returnNumber,
    required this.supplierId,
    required this.supplierName,
    this.purchaseInvoiceId,
    this.purchaseInvoiceRef,
    this.currencyCode = 'YER_OLD',
    this.exchangeRate = 1.0,
    required this.totalAmount,
    this.replacementTotal = 0.0,
    this.netDifference = 0.0,
    this.settlementMethod = 'deduct_balance',
    this.reason,
    this.notes,
    this.attachmentImagePath,
    this.createdBy = 1,
    required this.createdAt,
    this.items = const [],
    this.replacements = const [],
  });

  double get baseTotalAmount =>
      currencyCode == 'YER_OLD' ? totalAmount : double.parse((totalAmount * (exchangeRate <= 0 ? 1.0 : exchangeRate)).toStringAsFixed(2));

  bool get isReplacementMode =>
      settlementMethod == 'replace_same_item' ||
      settlementMethod == 'replace_other_item' ||
      settlementMethod == 'replacement';

  String get settlementLabelAr {
    switch (settlementMethod) {
      case 'cash_refund':
        return 'استرداد نقدي للصندوق';
      case 'replace_same_item':
        return 'استبدال بدفعة جديدة من نفس الصنف';
      case 'replace_other_item':
        return 'استبدال بصنف آخر من نفس المورد';
      case 'replacement':
        return 'تعويض ببضاعة بديلة';
      default:
        return 'خصم من حساب المورد الموحّد';
    }
  }
}

class SupplierReturnsRepository {
  final AppDatabase _db;
  final GeneralLedgerRepository _glRepo;

  SupplierReturnsRepository(this._db, this._glRepo);

  Future<String> _generateReturnNumber() async {
    final now = DateTime.now();
    final startOfDayTs = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch ~/ 1000;
    final row = await _db.customSelect(
      'SELECT COUNT(*) AS cnt FROM supplier_returns WHERE created_at >= ?;',
      variables: [drift.Variable.withInt(startOfDayTs)],
    ).getSingle();
    final seq = ((row.data['cnt'] as num?)?.toInt() ?? 0) + 1;
    final datePart =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    return 'SRET-$datePart-${seq.toString().padLeft(4, '0')}';
  }

  /// جلب الدفعات المتوفرة فعلياً بالمخزون (quantity > 0) لاختيار الدفعة الدقيقة المطلوب إرجاعها
  Future<List<ReturnableBatchEntity>> listAvailableBatchesForReturn({
    int? supplierId,
    int? purchaseInvoiceId,
    String? searchQuery,
    int limit = 120,
  }) async {
    final q = (searchQuery ?? '').trim().toLowerCase();
    final hasSearch = q.isNotEmpty;

    final String sql;
    final List<drift.Variable<Object>> vars = [];

    if (purchaseInvoiceId != null) {
      sql = '''
        SELECT b.id AS batch_id, b.medicine_id, b.batch_number, b.expiry_date, b.quantity, b.purchase_price,
               m.name_ar, m.name_en, m.barcode, m.unit,
               COALESCE(m.qty_per_pack, 1) AS qty_per_pack,
               COALESCE(m.qty_per_strip, 1) AS qty_per_strip,
               COALESCE(m.medicine_type, 1) AS medicine_type,
               m.pack_purchase_price, m.strip_purchase_price,
               p.id AS purchase_id, p.purchase_number
        FROM batches b
        INNER JOIN medicines m ON m.id = b.medicine_id
        INNER JOIN purchase_items pi ON pi.batch_id = b.id AND pi.purchase_id = ?
        INNER JOIN purchases p ON p.id = pi.purchase_id
        WHERE b.quantity > 0
        ${hasSearch ? "AND (LOWER(m.name_ar) LIKE ? OR LOWER(COALESCE(m.name_en, '')) LIKE ? OR LOWER(COALESCE(m.barcode, '')) LIKE ? OR LOWER(COALESCE(b.batch_number, '')) LIKE ?)" : ''}
        ORDER BY b.expiry_date ASC, m.name_ar ASC
        LIMIT ?;
      ''';
      vars.add(drift.Variable.withInt(purchaseInvoiceId));
      if (hasSearch) {
        final like = '%$q%';
        vars.addAll([
          drift.Variable.withString(like),
          drift.Variable.withString(like),
          drift.Variable.withString(like),
          drift.Variable.withString(like),
        ]);
      }
      vars.add(drift.Variable.withInt(limit));
    } else {
      sql = '''
        SELECT b.id AS batch_id, b.medicine_id, b.batch_number, b.expiry_date, b.quantity, b.purchase_price,
               m.name_ar, m.name_en, m.barcode, m.unit,
               COALESCE(m.qty_per_pack, 1) AS qty_per_pack,
               COALESCE(m.qty_per_strip, 1) AS qty_per_strip,
               COALESCE(m.medicine_type, 1) AS medicine_type,
               m.pack_purchase_price, m.strip_purchase_price,
               (SELECT pi.purchase_id FROM purchase_items pi WHERE pi.batch_id = b.id LIMIT 1) AS purchase_id,
               (SELECT p.purchase_number FROM purchase_items pi INNER JOIN purchases p ON p.id = pi.purchase_id WHERE pi.batch_id = b.id LIMIT 1) AS purchase_number
        FROM batches b
        INNER JOIN medicines m ON m.id = b.medicine_id
        WHERE b.quantity > 0
        ${hasSearch ? "AND (LOWER(m.name_ar) LIKE ? OR LOWER(COALESCE(m.name_en, '')) LIKE ? OR LOWER(COALESCE(m.barcode, '')) LIKE ? OR LOWER(COALESCE(b.batch_number, '')) LIKE ?)" : ''}
        ORDER BY ${supplierId != null ? 'CASE WHEN m.supplier_id = ? THEN 0 ELSE 1 END, ' : ''} b.expiry_date ASC, m.name_ar ASC
        LIMIT ?;
      ''';
      if (hasSearch) {
        final like = '%$q%';
        vars.addAll([
          drift.Variable.withString(like),
          drift.Variable.withString(like),
          drift.Variable.withString(like),
          drift.Variable.withString(like),
        ]);
      }
      if (supplierId != null) {
        vars.add(drift.Variable.withInt(supplierId));
      }
      vars.add(drift.Variable.withInt(limit));
    }

    final rows = await _db.customSelect(sql, variables: vars).get();
    return rows.map((r) {
      final expRaw = r.data['expiry_date'];
      DateTime? exp;
      if (expRaw is int && expRaw > 0) {
        exp = DateTime.fromMillisecondsSinceEpoch(expRaw * 1000);
      } else if (expRaw is String && expRaw.isNotEmpty) {
        exp = DateTime.tryParse(expRaw);
      }
      return ReturnableBatchEntity(
        batchId: r.read<int>('batch_id'),
        medicineId: r.read<int>('medicine_id'),
        medicineNameAr: r.read<String>('name_ar'),
        medicineNameEn: r.readNullable<String>('name_en'),
        barcode: r.readNullable<String>('barcode') ?? '',
        batchNumber: r.readNullable<String>('batch_number'),
        expiryDate: exp,
        availableQty: r.read<int>('quantity'),
        purchasePrice: (r.data['purchase_price'] as num?)?.toDouble() ?? 0.0,
        qtyPerPack: (r.data['qty_per_pack'] as num?)?.toInt() ?? 1,
        qtyPerStrip: (r.data['qty_per_strip'] as num?)?.toInt() ?? 1,
        medicineType: (r.data['medicine_type'] as num?)?.toInt() ?? 1,
        packPurchasePrice: (r.data['pack_purchase_price'] as num?)?.toDouble(),
        stripPurchasePrice: (r.data['strip_purchase_price'] as num?)?.toDouble(),
        unit: r.readNullable<String>('unit') ?? 'حبة',
        purchaseId: (r.data['purchase_id'] as num?)?.toInt(),
        purchaseNumber: r.readNullable<String>('purchase_number'),
      );
    }).toList();
  }

  /// جلب فواتير المشتريات الخاصة بمورد لربطها اختيارياً بالمرتجع
  Future<List<PurchaseRow>> listSupplierPurchases(int supplierId) {
    return (_db.select(_db.purchases)
          ..where((p) => p.supplierId.equals(supplierId))
          ..orderBy([(p) => drift.OrderingTerm.desc(p.createdAt)])
          ..limit(80))
        .get();
  }

  /// إنشاء مرتجع موردين داخل معاملة ذرّية (Transaction) واحدة:
  /// - منع إرجاع كمية أكبر من المتوفر في الدفعة.
  /// - خصم الكمية من الدفعة المحددة في batches.
  /// - تسجيل سجل المرتجع والبنود (وينعكس تلقائياً على حساب المورد الموحّد وكشف حسابه).
  /// - ترحيل قيد يومية متوازن وإطلاق AppRefreshBus.
  Future<SupplierReturnEntity> createSupplierReturnTransactional({
    required int supplierId,
    int? purchaseInvoiceId,
    String? purchaseInvoiceRef,
    required List<SupplierReturnDraftItem> items,
    List<SupplierReturnReplacementDraft> replacementItems = const [],
    String currencyCode = 'YER_OLD',
    double? exchangeRate,
    String settlementMethod = 'deduct_balance', // 'deduct_balance' | 'cash_refund' | 'replace_same_item' | 'replace_other_item'
    String? reason,
    String? notes,
    String? attachmentImagePath,
    int createdBy = 1,
  }) async {
    if (supplierId <= 0) {
      throw const FormatException('يرجى اختيار المورد أولاً.');
    }
    if (items.isEmpty) {
      throw const FormatException('لا يمكن اعتماد مرتجع مورد فارغ بدون أصناف.');
    }
    final isReplacement = settlementMethod == 'replace_same_item' ||
        settlementMethod == 'replace_other_item' ||
        settlementMethod == 'replacement';
    if (isReplacement && replacementItems.isEmpty) {
      throw const FormatException('في وضع الاستبدال يرجى تحديد الدفعة أو الأصناف البديلة المستلمة بتاريخ صلاحيتها.');
    }

    // جلب سعر الصرف إن لم يُمرّر
    double rate = exchangeRate ?? 1.0;
    if (exchangeRate == null && currencyCode != 'YER_OLD') {
      final rateRow = await _db.customSelect(
        'SELECT rate_to_base FROM exchange_rates WHERE code = ? LIMIT 1;',
        variables: [drift.Variable.withString(currencyCode)],
      ).getSingleOrNull();
      rate = (rateRow?.data['rate_to_base'] as num?)?.toDouble() ?? 1.0;
    }
    if (rate <= 0) rate = 1.0;

    late final int returnId;
    late final String returnNumber;
    late final double totalAmount;
    late final int nowTs;
    String resolvedPurchaseRef = purchaseInvoiceRef ?? '';

    await _db.transaction(() async {
      // 1. فحص تجميعي للكميات لكل دفعة (لو تكررت نفس الدفعة في أكثر من سطر) لمنع تجاوز المتوفر
      final Map<int, int> requestedByBatch = {};
      for (final item in items) {
        if (item.quantity <= 0) {
          throw FormatException('الكمية المرتجعة للصنف "${item.medicineName}" يجب أن تكون أكبر من صفر.');
        }
        if (item.lineTotal < 0 || item.unitCost < 0) {
          throw FormatException('تكلفة الصنف "${item.medicineName}" لا يمكن أن تكون سالبة.');
        }
        requestedByBatch[item.batchId] = (requestedByBatch[item.batchId] ?? 0) + item.quantity;
      }

      for (final entry in requestedByBatch.entries) {
        final batch = await (_db.select(_db.batches)..where((b) => b.id.equals(entry.key))).getSingleOrNull();
        if (batch == null) {
          throw FormatException('الدفعة المحددة (#${entry.key}) غير موجودة في المخزون.');
        }
        if (entry.value > batch.quantity) {
          final medName = items.firstWhere((i) => i.batchId == entry.key).medicineName;
          throw FormatException(
            'ممنوع إرجاع كمية أكبر من المتوفر! الصنف "$medName" (دفعة #${batch.batchNumber ?? batch.id}): '
            'المطلوب إرجاعه (${entry.value}) أكبر من الرصيد المتوفر حالياً (${batch.quantity}).',
          );
        }
      }

      if (purchaseInvoiceId != null && resolvedPurchaseRef.isEmpty) {
        final pRow = await (_db.select(_db.purchases)..where((p) => p.id.equals(purchaseInvoiceId))).getSingleOrNull();
        if (pRow != null) {
          resolvedPurchaseRef = pRow.purchaseNumber;
        }
      }

      returnNumber = await _generateReturnNumber();
      totalAmount = double.parse(items.fold<double>(0.0, (s, i) => s + i.lineTotal).toStringAsFixed(2));
      final replacementTotal = isReplacement
          ? double.parse(replacementItems.fold<double>(0.0, (s, r) => s + r.lineTotal).toStringAsFixed(2))
          : 0.0;
      final netDifference = isReplacement
          ? double.parse((replacementTotal - totalAmount).toStringAsFixed(2))
          : 0.0;
      nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;

      // 2. إدراج رأس مرتجع المورد
      await _db.customStatement(
        'INSERT INTO supplier_returns '
        '(return_number, supplier_id, purchase_invoice_id, purchase_invoice_ref, currency_code, exchange_rate, '
        'total_amount, replacement_total, net_difference, settlement_method, reason, notes, attachment_image_path, created_by, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
        [
          returnNumber,
          supplierId,
          purchaseInvoiceId,
          resolvedPurchaseRef.isEmpty ? null : resolvedPurchaseRef,
          currencyCode,
          rate,
          totalAmount,
          replacementTotal,
          netDifference,
          settlementMethod,
          reason,
          notes,
          attachmentImagePath,
          createdBy,
          nowTs,
        ],
      );
      final idRow = await _db.customSelect('SELECT last_insert_rowid() AS id;').getSingle();
      returnId = idRow.read<int>('id');

      // 3. إدراج بنود المرتجع + خصم الكمية من كل دفعة محددة في batches
      for (final item in items) {
        await _db.customStatement(
          'INSERT INTO supplier_return_items '
          '(supplier_return_id, medicine_id, batch_id, quantity, unit_type, unit_qty, unit_cost, line_total, expiry_date, batch_no, reason) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
          [
            returnId,
            item.medicineId,
            item.batchId,
            item.quantity,
            item.unitType,
            item.unitQty,
            item.unitCost,
            double.parse(item.lineTotal.toStringAsFixed(2)),
            item.expiryDate,
            item.batchNo,
            item.reason ?? reason,
          ],
        );

        await _db.customStatement(
          'UPDATE batches SET quantity = quantity - ? WHERE id = ?;',
          [item.quantity, item.batchId],
        );
      }

      // 3.ب في حالة الاستبدال (بدفعة جديدة من نفس الصنف أو بصنف آخر): إضافة الدفعات البديلة للمخزون داخل نفس المعاملة الذرّية
      if (isReplacement && replacementItems.isNotEmpty) {
        for (final rep in replacementItems) {
          if (rep.quantity <= 0) continue;
          final repBatchId = await _db.into(_db.batches).insert(
            BatchesCompanion.insert(
              medicineId: rep.medicineId,
              batchNumber: drift.Value(rep.batchNumber.trim().isNotEmpty ? rep.batchNumber.trim() : 'REP-$returnNumber'),
              expiryDate: drift.Value(rep.expiryDate),
              quantity: rep.quantity,
              purchasePrice: rep.baseUnitCost,
            ),
          );
          final expStr = '${rep.expiryDate.year}-${rep.expiryDate.month.toString().padLeft(2, '0')}-${rep.expiryDate.day.toString().padLeft(2, '0')}';
          await _db.customStatement(
            'INSERT INTO supplier_return_replacements '
            '(supplier_return_id, medicine_id, medicine_name, batch_id, batch_number, expiry_date, quantity, unit_type, unit_qty, unit_cost, line_total, created_at) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
            [
              returnId,
              rep.medicineId,
              rep.medicineName,
              repBatchId,
              rep.batchNumber.trim().isNotEmpty ? rep.batchNumber.trim() : 'REP-$returnNumber',
              expStr,
              rep.quantity,
              rep.unitType,
              rep.unitQty,
              rep.unitCost,
              rep.lineTotal,
              nowTs,
            ],
          );
        }
      }

      // 4. توثيق في سجل الرقابة audit_logs
      try {
        await _db.into(_db.auditLogs).insert(
          AuditLogsCompanion.insert(
            userId: drift.Value(createdBy),
            actionType: 'SUPPLIER_RETURN_CREATED',
            targetTable: 'supplier_returns',
            recordId: drift.Value(returnId.toString()),
            newValue: drift.Value(
              '{"returnNumber":"$returnNumber","supplierId":$supplierId,"totalAmount":$totalAmount,"currency":"$currencyCode","itemsCount":${items.length}}',
            ),
          ),
        );
      } catch (_) {}
    });

    // 5. قيد الأستاذ العام المتوازن (تخفيض ذمة المورد 2101 أو إيداع نقدي 1101 مقابل تخفيض المخزون 1102)
    try {
      await _glRepo.seedDefaultAccountsIfEmpty();
      final invAccId = await _glRepo.getAccountIdByCode('1102');
      final apAccId = await _glRepo.getAccountIdByCode('2101-$supplierId') ??
          await _glRepo.getAccountIdByCode('2101');
      final cashAccId = await _glRepo.getAccountIdByCode('1101');
      final debitAccId = settlementMethod == 'cash_refund' ? (cashAccId ?? apAccId) : apAccId;
      final baseAmount = currencyCode == 'YER_OLD' ? totalAmount : totalAmount * rate;

      if (invAccId != null && debitAccId != null && baseAmount > 0) {
        await _glRepo.postJournalEntry(
          referenceNumber: 'JE-$returnNumber',
          date: DateTime.now(),
          description: 'مردود مشتريات للمورد #$supplierId ($returnNumber)',
          source: 'SupplierReturn',
          sourceId: returnId,
          createdBy: createdBy,
          lines: [
            JournalEntryLineEntity(
              id: 0,
              journalEntryId: 0,
              accountId: debitAccId,
              accountName: settlementMethod == 'cash_refund' ? 'الصندوق' : 'ذمم الموردين',
              debit: baseAmount,
              credit: 0,
              description: 'مردود مشتريات $returnNumber',
            ),
            JournalEntryLineEntity(
              id: 0,
              journalEntryId: 0,
              accountId: invAccId,
              accountName: 'المخزون',
              debit: 0,
              credit: baseAmount,
              description: 'إخراج بضاعة مرتجعة للمورد $returnNumber',
            ),
          ],
        );
      }
    } catch (_) {}

    CloudSyncService.scheduleSync(reason: 'supplier_return_$returnNumber');
    AppRefreshBus.notify('supplier_return_$returnNumber');

    final created = await getSupplierReturnById(returnId);
    return created!;
  }

  Future<SupplierReturnEntity?> getSupplierReturnById(int id) async {
    final list = await listSupplierReturns(onlyId: id);
    return list.firstOrNull;
  }

  Future<List<SupplierReturnEntity>> listSupplierReturns({
    int? supplierId,
    int? onlyId,
    String? searchQuery,
  }) async {
    final whereParts = <String>[];
    final vars = <drift.Variable<Object>>[];
    if (supplierId != null) {
      whereParts.add('sr.supplier_id = ?');
      vars.add(drift.Variable.withInt(supplierId));
    }
    if (onlyId != null) {
      whereParts.add('sr.id = ?');
      vars.add(drift.Variable.withInt(onlyId));
    }
    final whereClause = whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')}';

    final rows = await _db.customSelect(
      '''
      SELECT sr.*, COALESCE(s.name, 'مورد #' || sr.supplier_id) AS supplier_name
      FROM supplier_returns sr
      LEFT JOIN suppliers s ON s.id = sr.supplier_id
      $whereClause
      ORDER BY sr.created_at DESC, sr.id DESC;
      ''',
      variables: vars,
    ).get();

    final q = (searchQuery ?? '').trim().toLowerCase();
    final result = <SupplierReturnEntity>[];

    for (final r in rows) {
      final srId = r.read<int>('id');
      final itemRows = await _db.customSelect(
        '''
        SELECT sri.*, COALESCE(m.name_ar, 'صنف #' || sri.medicine_id) AS medicine_name
        FROM supplier_return_items sri
        LEFT JOIN medicines m ON m.id = sri.medicine_id
        WHERE sri.supplier_return_id = ?
        ORDER BY sri.id ASC;
        ''',
        variables: [drift.Variable.withInt(srId)],
      ).get();

      final items = itemRows.map((ir) {
        return SupplierReturnItemEntity(
          id: ir.read<int>('id'),
          supplierReturnId: srId,
          medicineId: ir.read<int>('medicine_id'),
          medicineName: ir.read<String>('medicine_name'),
          batchId: ir.read<int>('batch_id'),
          quantity: ir.read<int>('quantity'),
          unitType: ir.readNullable<String>('unit_type') ?? 'pill',
          unitQty: (ir.data['unit_qty'] as num?)?.toInt() ?? ir.read<int>('quantity'),
          unitCost: (ir.data['unit_cost'] as num?)?.toDouble() ?? 0.0,
          lineTotal: (ir.data['line_total'] as num?)?.toDouble() ?? 0.0,
          expiryDate: ir.readNullable<String>('expiry_date'),
          batchNo: ir.readNullable<String>('batch_no'),
          reason: ir.readNullable<String>('reason'),
        );
      }).toList();

      final repRows = await _db.customSelect(
        'SELECT * FROM supplier_return_replacements WHERE supplier_return_id = ? ORDER BY id ASC;',
        variables: [drift.Variable.withInt(srId)],
      ).get();
      final replacements = repRows.map((rr) {
        return SupplierReturnReplacementEntity(
          id: rr.read<int>('id'),
          supplierReturnId: srId,
          medicineId: rr.read<int>('medicine_id'),
          medicineName: rr.read<String>('medicine_name'),
          batchId: (rr.data['batch_id'] as num?)?.toInt(),
          batchNumber: rr.readNullable<String>('batch_number'),
          expiryDate: rr.readNullable<String>('expiry_date'),
          quantity: rr.read<int>('quantity'),
          unitType: rr.readNullable<String>('unit_type') ?? 'pack',
          unitQty: (rr.data['unit_qty'] as num?)?.toInt() ?? 1,
          unitCost: (rr.data['unit_cost'] as num?)?.toDouble() ?? 0.0,
          lineTotal: (rr.data['line_total'] as num?)?.toDouble() ?? 0.0,
        );
      }).toList();

      final entity = SupplierReturnEntity(
        id: srId,
        returnNumber: r.read<String>('return_number'),
        supplierId: r.read<int>('supplier_id'),
        supplierName: r.read<String>('supplier_name'),
        purchaseInvoiceId: (r.data['purchase_invoice_id'] as num?)?.toInt(),
        purchaseInvoiceRef: r.readNullable<String>('purchase_invoice_ref'),
        currencyCode: r.readNullable<String>('currency_code') ?? 'YER_OLD',
        exchangeRate: (r.data['exchange_rate'] as num?)?.toDouble() ?? 1.0,
        totalAmount: (r.data['total_amount'] as num?)?.toDouble() ?? 0.0,
        replacementTotal: (r.data['replacement_total'] as num?)?.toDouble() ?? 0.0,
        netDifference: (r.data['net_difference'] as num?)?.toDouble() ?? 0.0,
        settlementMethod: r.readNullable<String>('settlement_method') ?? 'deduct_balance',
        reason: r.readNullable<String>('reason'),
        notes: r.readNullable<String>('notes'),
        attachmentImagePath: r.readNullable<String>('attachment_image_path'),
        createdBy: (r.data['created_by'] as num?)?.toInt() ?? 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(((r.data['created_at'] as num?)?.toInt() ?? 0) * 1000),
        items: items,
        replacements: replacements,
      );

      if (q.isNotEmpty) {
        final match = entity.returnNumber.toLowerCase().contains(q) ||
            entity.supplierName.toLowerCase().contains(q) ||
            (entity.purchaseInvoiceRef?.toLowerCase().contains(q) ?? false) ||
            (entity.reason?.toLowerCase().contains(q) ?? false) ||
            entity.items.any((it) => it.medicineName.toLowerCase().contains(q));
        if (!match) continue;
      }

      result.add(entity);
    }

    return result;
  }
}
