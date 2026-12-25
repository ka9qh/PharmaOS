import 'dart:convert';
import 'package:drift/drift.dart' show Value;

import '../../domain/entities/medicines_entity.dart';
import '../../domain/repositories/medicines_repository.dart';
import '../datasources/medicines_datasource.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/utils/barcode_generator.dart';
import '../../../../core/security/audit_logger.dart';
import '../../../../core/security/role_guard.dart';
import '../../../categories/domain/repositories/categories_repository.dart';
import '../../../companies/domain/repositories/companies_repository.dart';
import '../../../suppliers/domain/repositories/suppliers_repository.dart';

class MedicinesRepositoryImpl implements MedicinesRepository {
  final MedicinesDataSource dataSource;
  final CategoriesRepository categoriesRepository;
  final CompaniesRepository companiesRepository;
  final SuppliersRepository suppliersRepository;
  final AuditLogger auditLogger;

  MedicinesRepositoryImpl({
    required this.dataSource,
    required this.categoriesRepository,
    required this.companiesRepository,
    required this.suppliersRepository,
    required this.auditLogger,
  });

  MedicineEntity _mapRow(
    MedicineRow row,
    Map<int, String> categoryNames,
    Map<int, String> companyNames,
    Map<int, String> supplierNames,
  ) {
    return MedicineEntity(
      id: row.id,
      nameAr: row.nameAr,
      nameEn: row.nameEn,
      nameScientific: row.nameScientific,
      categoryId: row.categoryId,
      categoryName: row.categoryId != null ? categoryNames[row.categoryId] : null,
      companyId: row.companyId,
      companyName: row.companyId != null ? companyNames[row.companyId] : null,
      supplierId: row.supplierId,
      supplierName: row.supplierId != null ? supplierNames[row.supplierId] : null,
      sku: row.sku,
      barcode: row.barcode,
      unit: row.unit,
      purchasePrice: row.purchasePrice,
      sellingPrice: row.sellingPrice,
      qtyPerPack: row.qtyPerPack,
      qtyPerStrip: row.qtyPerStrip,
      qtyPerCarton: row.qtyPerCarton,
      packPurchasePrice: row.packPurchasePrice,
      packSellingPrice: row.packSellingPrice,
      stripPurchasePrice: row.stripPurchasePrice,
      stripSellingPrice: row.stripSellingPrice,
      cartonPurchasePrice: row.cartonPurchasePrice,
      cartonSellingPrice: row.cartonSellingPrice,
      reorderLevel: row.reorderLevel,
      isActive: row.isActive,
      reserveField1: row.reserveField1,
      reserveField2: row.reserveField2,
      reserveField3: row.reserveField3,
      medicineType: row.medicineType,
    );
  }

  Map<int, String>? _cachedCategoryNames;
  Map<int, String>? _cachedCompanyNames;
  Map<int, String>? _cachedSupplierNames;
  DateTime? _lookupCacheAt;

  bool get _isLookupCacheFresh =>
      _lookupCacheAt != null &&
      DateTime.now().difference(_lookupCacheAt!).inSeconds < 30;

  void _invalidateLookupCache() {
    _lookupCacheAt = null;
  }

  Future<Map<int, String>> _categoryNameMap() async {
    if (_isLookupCacheFresh && _cachedCategoryNames != null) {
      return _cachedCategoryNames!;
    }
    final categories = await categoriesRepository.getAll();
    _cachedCategoryNames = {for (final c in categories) c.id: c.name};
    _lookupCacheAt = DateTime.now();
    return _cachedCategoryNames!;
  }

  Future<Map<int, String>> _companyNameMap() async {
    if (_isLookupCacheFresh && _cachedCompanyNames != null) {
      return _cachedCompanyNames!;
    }
    final companies = await companiesRepository.getAll();
    _cachedCompanyNames = {for (final c in companies) c.id: c.name};
    _lookupCacheAt = DateTime.now();
    return _cachedCompanyNames!;
  }

  Future<Map<int, String>> _supplierNameMap() async {
    if (_isLookupCacheFresh && _cachedSupplierNames != null) {
      return _cachedSupplierNames!;
    }
    final suppliers = await suppliersRepository.getAll();
    _cachedSupplierNames = {for (final s in suppliers) s.id: s.name};
    _lookupCacheAt = DateTime.now();
    return _cachedSupplierNames!;
  }

  @override
  Future<List<MedicineEntity>> getAll({String? searchQuery, int? limit}) async {
    // البحث المباشر داخل قاعدة البيانات (SQL المفهرس + تطبيع العربية) على كامل الـ 33,558+ دواء من أول حرف
    final rows = await dataSource.getAll(searchQuery: searchQuery, limit: limit);
    final categoryNames = await _categoryNameMap();
    final companyNames = await _companyNameMap();
    final supplierNames = await _supplierNameMap();

    final validEntities = <MedicineEntity>[];
    for (final r in rows) {
      try {
        validEntities.add(_mapRow(r, categoryNames, companyNames, supplierNames));
      } catch (e) {
        // Log locally and continue to prevent the whole screen from crashing
        print('Error mapping medicine ID ${r.id}: $e');
      }
    }
    return validEntities;
  }

  @override
  Future<MedicineEntity?> getByBarcode(String barcode) async {
    final row = await dataSource.getByBarcode(barcode);
    if (row == null) return null;
    final categoryNames = await _categoryNameMap();
    final companyNames = await _companyNameMap();
    final supplierNames = await _supplierNameMap();
    return _mapRow(row, categoryNames, companyNames, supplierNames);
  }

  @override
  Future<MedicineEntity?> getById(int id) async {
    final row = await dataSource.getById(id);
    if (row == null) return null;
    final categoryNames = await _categoryNameMap();
    final companyNames = await _companyNameMap();
    final supplierNames = await _supplierNameMap();
    return _mapRow(row, categoryNames, companyNames, supplierNames);
  }

  @override
  Future<MedicineEntity> create({
    required String nameAr,
    String? nameEn,
    String? nameScientific,
    int? categoryId,
    int? companyId,
    int? supplierId,
    required String unit,
    required double purchasePrice,
    required double sellingPrice,
    int? qtyPerPack,
    int? qtyPerStrip,
    int? qtyPerCarton,
    required int reorderLevel,
    double? stripPurchasePrice,
    double? stripSellingPrice,
    double? packPurchasePrice,
    double? packSellingPrice,
    double? cartonPurchasePrice,
    double? cartonSellingPrice,
    String? barcode,
    String? reserveField1,
    String? reserveField2,
    String? reserveField3,
    int? medicineType,
  }) async {
    final barcodeValue = (barcode != null && barcode.trim().isNotEmpty)
        ? barcode.trim()
        : BarcodeGenerator.generate(companyId: companyId, categoryId: categoryId);

    final row = await dataSource.create(
      MedicinesCompanion.insert(
        nameAr: nameAr.trim(),
        nameEn: Value(nameEn?.trim()),
        nameScientific: Value(nameScientific?.trim()),
        categoryId: Value(categoryId),
        companyId: Value(companyId),
        supplierId: Value(supplierId),
        sku: barcodeValue,
        barcode: barcodeValue,
        unit: Value(unit),
        purchasePrice: purchasePrice,
        sellingPrice: sellingPrice,
        qtyPerPack: Value(qtyPerPack),
        qtyPerStrip: Value(qtyPerStrip),
        qtyPerCarton: Value(qtyPerCarton),
        packPurchasePrice: Value(packPurchasePrice),
        packSellingPrice: Value(packSellingPrice),
        stripPurchasePrice: Value(stripPurchasePrice),
        stripSellingPrice: Value(stripSellingPrice),
        cartonPurchasePrice: Value(cartonPurchasePrice),
        cartonSellingPrice: Value(cartonSellingPrice),
        reorderLevel: Value(reorderLevel),
        reserveField1: Value(reserveField1),
        reserveField2: Value(reserveField2),
        reserveField3: Value(reserveField3),
        medicineType: Value(medicineType ?? 0),
      ),
    );
    _invalidateLookupCache();

    final categoryNames = await _categoryNameMap();
    final companyNames = await _companyNameMap();
    final supplierNames = await _supplierNameMap();
    return _mapRow(row, categoryNames, companyNames, supplierNames);
  }

  @override
  Future<void> update(MedicineEntity medicine, {int? changedByUserId}) async {
    // نجلب السعر القديم قبل الكتابة فوقه - لازم لسجل تدقيق تغييرات الأسعار.
    final oldRow = await dataSource.getById(medicine.id);

    await dataSource.update(
      medicine.id,
      MedicinesCompanion(
        nameAr: Value(medicine.nameAr),
        nameEn: Value(medicine.nameEn),
        nameScientific: Value(medicine.nameScientific),
        categoryId: Value(medicine.categoryId),
        companyId: Value(medicine.companyId),
        supplierId: Value(medicine.supplierId),
        unit: Value(medicine.unit),
        purchasePrice: Value(medicine.purchasePrice),
        sellingPrice: Value(medicine.sellingPrice),
        qtyPerPack: Value(medicine.qtyPerPack),
        qtyPerStrip: Value(medicine.qtyPerStrip),
        qtyPerCarton: Value(medicine.qtyPerCarton),
        packPurchasePrice: Value(medicine.packPurchasePrice),
        packSellingPrice: Value(medicine.packSellingPrice),
        stripPurchasePrice: Value(medicine.stripPurchasePrice),
        stripSellingPrice: Value(medicine.stripSellingPrice),
        cartonPurchasePrice: Value(medicine.cartonPurchasePrice),
        cartonSellingPrice: Value(medicine.cartonSellingPrice),
        reorderLevel: Value(medicine.reorderLevel),
        barcode: Value(medicine.barcode),
        reserveField1: Value(medicine.reserveField1),
        reserveField2: Value(medicine.reserveField2),
        reserveField3: Value(medicine.reserveField3),
        medicineType: Value(medicine.medicineType),
        updatedAt: Value(DateTime.now()),
      ),
    );

    if (oldRow != null && oldRow.sellingPrice != medicine.sellingPrice) {
      await auditLogger.log(
        actionType: 'MEDICINE_PRICE_CHANGED',
        tableName: 'medicines',
        recordId: medicine.id.toString(),
        oldValue: oldRow.sellingPrice.toString(),
        newValue: medicine.sellingPrice.toString(),
        userId: changedByUserId,
      );
    }
  }

  @override
  Future<bool> updateBarcode(int medicineId, String newBarcode, {bool forceOverride = false}) async {
    try {
      final oldRow = await dataSource.getById(medicineId);
      await dataSource.updateBarcode(medicineId, newBarcode, forceOverride: forceOverride);
      await auditLogger.log(
        actionType: 'MEDICINE_BARCODE_CHANGED',
        tableName: 'medicines',
        recordId: medicineId.toString(),
        oldValue: oldRow?.barcode ?? '',
        newValue: newBarcode.trim(),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> archive(
    int id, {
    int? changedByUserId,
    AppRole? actingRole,
    String? reason,
  }) async {
    if (actingRole != null && !RoleGuard.isAdminRole(actingRole)) {
      throw const AppException(
        'مرفوض أمنياً: حذف أو أرشفة الأصناف من المخزون محصور بالمدير العام فقط (Owner/Admin Only).',
      );
    }
    String adminName = 'المدير';
    if (changedByUserId == null || changedByUserId <= 0) {
      throw const AppException(
        'مرفوض أمنياً: يجب التحقق من هوية المدير العام لحذف أو أرشفة أي دواء.',
      );
    }
    if (sl.isRegistered<AppDatabase>()) {
      final db = sl<AppDatabase>();
      final user = await (db.select(db.users)..where((u) => u.id.equals(changedByUserId))).getSingleOrNull();
      if (user == null || !user.isActive || !RoleGuard.isAdminRoleName(user.role)) {
        throw const AppException(
          'مرفوض أمنياً: الحساب الحالي لا يملك صلاحية المدير العام لحذف أو أرشفة الأدوية.',
        );
      }
      adminName = user.fullName;
    }
    final oldRow = await dataSource.getById(id);
    await dataSource.archive(id);
    await auditLogger.log(
      actionType: 'MEDICINE_DELETED',
      tableName: 'medicines',
      recordId: id.toString(),
      userId: changedByUserId,
      oldValue: oldRow != null ? jsonEncode({'id': oldRow.id, 'nameAr': oldRow.nameAr, 'barcode': oldRow.barcode}) : null,
      newValue: jsonEncode({
        'isActive': false,
        'reason': (reason ?? '').trim().isEmpty ? 'حذف/أرشفة الصنف بواسطة المدير' : reason!.trim(),
        'deletedByAdminName': adminName,
        'timestamp': DateTime.now().toIso8601String(),
      }),
    );
  }

  @override
  Future<void> writeOff(int id, double quantity, String reason, String? notes) async {}

  @override
  Future<List<MedicineEntity>> getAlternatives(int medicineId, String scientificName) async {
    final rows = await dataSource.getAlternatives(medicineId, scientificName);
    final categoryNames = await _categoryNameMap();
    final companyNames = await _companyNameMap();
    final supplierNames = await _supplierNameMap();
    return rows.map((r) => _mapRow(r, categoryNames, companyNames, supplierNames)).toList();
  }

  @override
  Future<int> autoCleanDuplicates() async {
    return dataSource.autoCleanDuplicates();
  }
}
