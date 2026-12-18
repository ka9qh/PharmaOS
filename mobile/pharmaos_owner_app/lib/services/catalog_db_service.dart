// خدمة كتالوج الأدوية المدمج (33,558 دواء، 856 شركة، 275 مورد، 58 تصنيف) + الكاش المحلي
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

class CatalogStats {
  final int medicinesCount;
  final int companiesCount;
  final int suppliersCount;
  final int categoriesCount;
  final String version;

  const CatalogStats({
    required this.medicinesCount,
    required this.companiesCount,
    required this.suppliersCount,
    required this.categoriesCount,
    required this.version,
  });
}

class CatalogMedicineRow {
  final int id;
  final String nameAr;
  final String nameEn;
  final String nameScientific;
  final int? categoryId;
  final String? categoryName;
  final int? companyId;
  final String? companyName;
  final int? supplierId;
  final String? supplierName;
  final String? sku;
  final String barcode;
  final String unit;
  final String medicineType;
  final double purchasePrice;
  final double sellingPrice;
  final int qtyPerStrip;
  final double stripPurchasePrice;
  final double stripSellingPrice;
  final int qtyPerPack;
  final double packPurchasePrice;
  final double packSellingPrice;
  final int qtyPerCarton;
  final double cartonPurchasePrice;
  final double cartonSellingPrice;
  final String? reserveField1;
  final String? reserveField2;
  final String? reserveField3;
  final int reorderLevel;

  const CatalogMedicineRow({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.nameScientific,
    this.categoryId,
    this.categoryName,
    this.companyId,
    this.companyName,
    this.supplierId,
    this.supplierName,
    this.sku,
    required this.barcode,
    required this.unit,
    required this.medicineType,
    required this.purchasePrice,
    required this.sellingPrice,
    required this.qtyPerStrip,
    required this.stripPurchasePrice,
    required this.stripSellingPrice,
    required this.qtyPerPack,
    required this.packPurchasePrice,
    required this.packSellingPrice,
    required this.qtyPerCarton,
    required this.cartonPurchasePrice,
    required this.cartonSellingPrice,
    this.reserveField1,
    this.reserveField2,
    this.reserveField3,
    required this.reorderLevel,
  });

  factory CatalogMedicineRow.fromMap(Map<String, Object?> m) {
    return CatalogMedicineRow(
      id: (m['id'] as num?)?.toInt() ?? 0,
      nameAr: m['name_ar']?.toString() ?? '',
      nameEn: m['name_en']?.toString() ?? '',
      nameScientific: m['name_scientific']?.toString() ?? '',
      categoryId: (m['category_id'] as num?)?.toInt(),
      categoryName: m['category_name']?.toString(),
      companyId: (m['company_id'] as num?)?.toInt(),
      companyName: m['company_name']?.toString(),
      supplierId: (m['supplier_id'] as num?)?.toInt(),
      supplierName: m['supplier_name']?.toString(),
      sku: m['sku']?.toString(),
      barcode: m['barcode']?.toString() ?? '',
      unit: m['unit']?.toString() ?? 'علبة',
      medicineType: m['medicine_type']?.toString() ?? 'أدوية أخرى',
      purchasePrice: (m['purchase_price'] as num?)?.toDouble() ?? 0.0,
      sellingPrice: (m['selling_price'] as num?)?.toDouble() ?? 0.0,
      qtyPerStrip: (m['qty_per_strip'] as num?)?.toInt() ?? 1,
      stripPurchasePrice: (m['strip_purchase_price'] as num?)?.toDouble() ?? 0.0,
      stripSellingPrice: (m['strip_selling_price'] as num?)?.toDouble() ?? 0.0,
      qtyPerPack: (m['qty_per_pack'] as num?)?.toInt() ?? 1,
      packPurchasePrice: (m['pack_purchase_price'] as num?)?.toDouble() ?? 0.0,
      packSellingPrice: (m['pack_selling_price'] as num?)?.toDouble() ?? 0.0,
      qtyPerCarton: (m['qty_per_carton'] as num?)?.toInt() ?? 1,
      cartonPurchasePrice: (m['carton_purchase_price'] as num?)?.toDouble() ?? 0.0,
      cartonSellingPrice: (m['carton_selling_price'] as num?)?.toDouble() ?? 0.0,
      reserveField1: m['reserve_field1']?.toString(),
      reserveField2: m['reserve_field2']?.toString(),
      reserveField3: m['reserve_field3']?.toString(),
      reorderLevel: (m['reorder_level'] as num?)?.toInt() ?? 10,
    );
  }
}

class CatalogCompanyRow {
  final int id;
  final String name;
  final String? nameEn;
  final String? nameAr;
  final String? countryAr;
  final String? countryEn;
  final int medicinesCount;

  const CatalogCompanyRow({
    required this.id,
    required this.name,
    this.nameEn,
    this.nameAr,
    this.countryAr,
    this.countryEn,
    this.medicinesCount = 0,
  });

  factory CatalogCompanyRow.fromMap(Map<String, Object?> m) {
    return CatalogCompanyRow(
      id: (m['id'] as num?)?.toInt() ?? 0,
      name: m['name']?.toString() ?? '',
      nameEn: m['name_en']?.toString(),
      nameAr: m['name_ar']?.toString(),
      countryAr: m['country_ar']?.toString(),
      countryEn: m['country_en']?.toString(),
      medicinesCount: (m['med_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class CatalogSupplierRow {
  final int id;
  final String name;
  final String? nameEn;
  final String? nameAr;
  final String? shortName;
  final String? representedCompanies;
  final String? contactInfo;
  final String? notes;

  const CatalogSupplierRow({
    required this.id,
    required this.name,
    this.nameEn,
    this.nameAr,
    this.shortName,
    this.representedCompanies,
    this.contactInfo,
    this.notes,
  });

  factory CatalogSupplierRow.fromMap(Map<String, Object?> m) {
    return CatalogSupplierRow(
      id: (m['id'] as num?)?.toInt() ?? 0,
      name: m['name']?.toString() ?? '',
      nameEn: m['name_en']?.toString(),
      nameAr: m['name_ar']?.toString(),
      shortName: m['short_name']?.toString(),
      representedCompanies: m['represented_companies']?.toString(),
      contactInfo: m['contact_info']?.toString(),
      notes: m['notes']?.toString(),
    );
  }
}

class CatalogCategoryRow {
  final int id;
  final String name;
  final String? nameEn;
  final String? nameAr;

  const CatalogCategoryRow({
    required this.id,
    required this.name,
    this.nameEn,
    this.nameAr,
  });

  factory CatalogCategoryRow.fromMap(Map<String, Object?> m) {
    return CatalogCategoryRow(
      id: (m['id'] as num?)?.toInt() ?? 0,
      name: m['name']?.toString() ?? '',
      nameEn: m['name_en']?.toString(),
      nameAr: m['name_ar']?.toString(),
    );
  }
}

class CatalogDbService {
  CatalogDbService._();
  static const String _catalogVersion = '20261201';
  static Database? _catalogDb;
  static Database? _cacheDb;
  static Future<void>? _initFuture;

  static Future<void> ensureInitialized() async {
    if (_catalogDb != null && _cacheDb != null) return;
    _initFuture ??= _initInternal();
    await _initFuture;
  }

  static Future<void> _initInternal() async {
    final docsDir = await getApplicationDocumentsDirectory();
    final catalogPath = p.join(docsDir.path, 'pharmaos_catalog_$_catalogVersion.db');
    final cachePath = p.join(docsDir.path, 'pharmaos_owner_cache.db');

    if (!File(catalogPath).existsSync()) {
      try {
        final data = await rootBundle.load('assets/data/pharmaos_catalog.db.gz');
        final compressed = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        final rawBytes = await compute(_decodeGzip, compressed);
        final tmpFile = File('$catalogPath.tmp');
        await tmpFile.writeAsBytes(rawBytes, flush: true);
        if (File(catalogPath).existsSync()) {
          await File(catalogPath).delete();
        }
        await tmpFile.rename(catalogPath);
      } catch (e) {
        debugPrint('[CatalogDbService] Failed extracting catalog asset: $e');
      }
    }

    if (File(catalogPath).existsSync()) {
      _catalogDb = await openDatabase(catalogPath, readOnly: true);
    }

    _cacheDb = await openDatabase(
      cachePath,
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS cached_live_data (
            cache_key TEXT PRIMARY KEY,
            payload TEXT NOT NULL,
            updated_at TEXT NOT NULL
          )
        ''');
      },
    );
  }

  static List<int> _decodeGzip(Uint8List bytes) => gzip.decode(bytes);

  // ===================================================================
  // إحصائيات الكتالوج
  // ===================================================================
  static Future<CatalogStats> getStats() async {
    await ensureInitialized();
    final db = _catalogDb;
    if (db == null) {
      return const CatalogStats(
        medicinesCount: 0,
        companiesCount: 0,
        suppliersCount: 0,
        categoriesCount: 0,
        version: 'none',
      );
    }
    final metaRows = await db.query('catalog_meta');
    final meta = {for (final r in metaRows) r['k'].toString(): r['v'].toString()};
    return CatalogStats(
      medicinesCount: int.tryParse(meta['medicines_count'] ?? '') ?? 0,
      companiesCount: int.tryParse(meta['companies_count'] ?? '') ?? 0,
      suppliersCount: int.tryParse(meta['suppliers_count'] ?? '') ?? 0,
      categoriesCount: int.tryParse(meta['categories_count'] ?? '') ?? 0,
      version: meta['version'] ?? _catalogVersion,
    );
  }

  static const String _cosmeticsSqlClause = '''(
    medicine_type LIKE '%تجميل%' OR medicine_type LIKE '%حفاض%' OR medicine_type LIKE '%عطر%' OR medicine_type LIKE '%أطفال%'
    OR name_ar LIKE '%حفاض%' OR name_ar LIKE '%بامبرز%' OR name_ar LIKE '%فاين بيبي%'
    OR name_ar LIKE '%حليب%' OR name_ar LIKE '%رضاع%' OR name_ar LIKE '%سيريلاك%' OR name_ar LIKE '%ريري%' OR name_ar LIKE '%بيسكي%'
    OR name_ar LIKE '%فازلين%' OR name_ar LIKE '%شامبو%' OR name_ar LIKE '%معجون%' OR name_ar LIKE '%فرشاة%'
    OR name_ar LIKE '%عطر%' OR name_ar LIKE '%كريم%' OR name_ar LIKE '%لوشن%' OR name_ar LIKE '%صابون%'
    OR name_en LIKE '%pampers%' OR name_en LIKE '%diaper%' OR name_en LIKE '%shampoo%'
    OR name_en LIKE '%vaseline%' OR name_en LIKE '%perfume%' OR name_en LIKE '%milk%' OR name_en LIKE '%cerelac%'
  )''';

  // ===================================================================
  // البحث السريع في 33,558+ دواء مع تقسيم الصفحات
  // ===================================================================
  static Future<List<CatalogMedicineRow>> searchMedicines({
    String query = '',
    String? medicineType,
    int? companyId,
    int? supplierId,
    int limit = 80,
    int offset = 0,
  }) async {
    await ensureInitialized();
    final db = _catalogDb;
    if (db == null) return [];

    final where = <String>['is_active = 1'];
    final args = <Object?>[];

    final q = query.trim();
    if (q.isNotEmpty) {
      where.add('(name_ar LIKE ? OR name_en LIKE ? OR name_scientific LIKE ? OR barcode LIKE ?)');
      final pat = '%$q%';
      args.addAll([pat, pat, pat, pat]);
    }
    if (medicineType != null && medicineType.isNotEmpty && medicineType != 'الكل') {
      if (medicineType == 'تجميل وأطفال وحفاضات') {
        where.add(_cosmeticsSqlClause);
      } else {
        where.add('medicine_type = ?');
        args.add(medicineType);
      }
    }
    if (companyId != null) {
      where.add('company_id = ?');
      args.add(companyId);
    }
    if (supplierId != null) {
      where.add('supplier_id = ?');
      args.add(supplierId);
    }

    final rows = await db.query(
      'catalog_medicines',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: 'id ASC',
      limit: limit,
      offset: offset,
    );
    return rows.map(CatalogMedicineRow.fromMap).toList();
  }

  static Future<int> countMedicines({
    String query = '',
    String? medicineType,
    int? companyId,
    int? supplierId,
  }) async {
    await ensureInitialized();
    final db = _catalogDb;
    if (db == null) return 0;

    final where = <String>['is_active = 1'];
    final args = <Object?>[];

    final q = query.trim();
    if (q.isNotEmpty) {
      where.add('(name_ar LIKE ? OR name_en LIKE ? OR name_scientific LIKE ? OR barcode LIKE ?)');
      final pat = '%$q%';
      args.addAll([pat, pat, pat, pat]);
    }
    if (medicineType != null && medicineType.isNotEmpty && medicineType != 'الكل') {
      if (medicineType == 'تجميل وأطفال وحفاضات') {
        where.add(_cosmeticsSqlClause);
      } else {
        where.add('medicine_type = ?');
        args.add(medicineType);
      }
    }
    if (companyId != null) {
      where.add('company_id = ?');
      args.add(companyId);
    }
    if (supplierId != null) {
      where.add('supplier_id = ?');
      args.add(supplierId);
    }

    final res = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM catalog_medicines WHERE ${where.join(' AND ')}',
      args,
    );
    return (res.first['cnt'] as num?)?.toInt() ?? 0;
  }

  static Future<List<CatalogMedicineRow>> getAlternatives(int medicineId, String scientificName) async {
    await ensureInitialized();
    final db = _catalogDb;
    if (db == null) return [];
    final s = scientificName.trim();
    if (s.isEmpty || s == 'غير محدد' || s == 'غير مسجل') return [];
    final rows = await db.query(
      'catalog_medicines',
      where: 'name_scientific LIKE ? AND id != ? AND is_active = 1',
      whereArgs: ['%$s%', medicineId],
      limit: 30,
    );
    return rows.map(CatalogMedicineRow.fromMap).toList();
  }

  // ===================================================================
  // الشركات (856+) والموردين (275+) والتصنيفات (58+)
  // ===================================================================
  static Future<List<CatalogCompanyRow>> getCompanies({
    String query = '',
    int limit = 120,
    int offset = 0,
  }) async {
    await ensureInitialized();
    final db = _catalogDb;
    if (db == null) return [];
    final q = query.trim();
    final sql = '''
      SELECT c.id, c.name, c.name_en, c.name_ar, c.country_ar, c.country_en,
             (SELECT COUNT(*) FROM catalog_medicines m WHERE m.company_id = c.id) AS med_count
      FROM catalog_companies c
      ${q.isNotEmpty ? 'WHERE c.name LIKE ? OR c.name_ar LIKE ? OR c.name_en LIKE ? OR c.country_ar LIKE ?' : ''}
      ORDER BY c.name ASC
      LIMIT ? OFFSET ?
    ''';
    final args = q.isNotEmpty
        ? ['%$q%', '%$q%', '%$q%', '%$q%', limit, offset]
        : [limit, offset];
    final rows = await db.rawQuery(sql, args);
    return rows.map(CatalogCompanyRow.fromMap).toList();
  }

  static Future<List<CatalogSupplierRow>> getSuppliers({
    String query = '',
    int limit = 120,
    int offset = 0,
  }) async {
    await ensureInitialized();
    final db = _catalogDb;
    if (db == null) return [];
    final q = query.trim();
    final rows = await db.query(
      'catalog_suppliers',
      where: q.isNotEmpty
          ? 'name LIKE ? OR name_ar LIKE ? OR represented_companies LIKE ? OR contact_info LIKE ?'
          : null,
      whereArgs: q.isNotEmpty ? ['%$q%', '%$q%', '%$q%', '%$q%'] : null,
      orderBy: 'name ASC',
      limit: limit,
      offset: offset,
    );
    return rows.map(CatalogSupplierRow.fromMap).toList();
  }

  static Future<List<CatalogCategoryRow>> getCategories() async {
    await ensureInitialized();
    final db = _catalogDb;
    if (db == null) return [];
    final rows = await db.query('catalog_categories', orderBy: 'id ASC');
    return rows.map(CatalogCategoryRow.fromMap).toList();
  }

  /// جلب بيانات الأدوية من الدليل المدمج باستخدام قائمة أرقام المعرفات (medicine_id)
  static Future<Map<int, CatalogMedicineRow>> getMedicinesByIds(List<int> ids) async {
    final cleanIds = ids.where((id) => id > 0).toSet().toList();
    if (cleanIds.isEmpty) return {};
    await ensureInitialized();
    final db = _catalogDb;
    if (db == null) return {};
    final map = <int, CatalogMedicineRow>{};
    const chunkSize = 200;
    for (var i = 0; i < cleanIds.length; i += chunkSize) {
      final chunk = cleanIds.sublist(
        i,
        i + chunkSize > cleanIds.length ? cleanIds.length : i + chunkSize,
      );
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await db.query(
        'catalog_medicines',
        where: 'id IN ($placeholders)',
        whereArgs: chunk,
      );
      for (final r in rows) {
        final med = CatalogMedicineRow.fromMap(r);
        map[med.id] = med;
      }
    }
    return map;
  }

  // ===================================================================
  // الكاش المحلي للبيانات السحابية عند ضعف أو انقطاع الإنترنت
  // ===================================================================
  static Future<void> writeCache(String key, Object jsonValue) async {
    await ensureInitialized();
    final db = _cacheDb;
    if (db == null) return;
    await db.insert(
      'cached_live_data',
      {
        'cache_key': key,
        'payload': jsonEncode(jsonValue),
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<dynamic> readCache(String key) async {
    await ensureInitialized();
    final db = _cacheDb;
    if (db == null) return null;
    final rows = await db.query(
      'cached_live_data',
      where: 'cache_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    try {
      return jsonDecode(rows.first['payload'].toString());
    } catch (_) {
      return null;
    }
  }
}

