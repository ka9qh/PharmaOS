// خدمة إقفال وترحيل السنة المالية الذرّية (Year-End Fiscal Rollover) - PharmaOS
// مقفلة برمجياً للمدير فقط (Owner/Admin) مع نسخة احتياطية إلزامية قبل الإقفال.
// داخل معاملة ذرّية (Transaction) واحدة:
// 1. قيد إقفال آلي متوازن لإقفال الإيرادات والمصروفات وصافي الربح في الأرباح المحتجزة / ضمار المحل (3201).
// 2. تثبيت لقطة أرصدة افتتاحية كاملة للسنة الجديدة (المخزون بالدفعات، العملاء، الموردين، الصندوق والمحافظ، وضمار المحل) بدون أي مضاعفة أو ضياع.
// 3. قفل السنة المنتهية برمجياً ضد أي تعديل أو حذف مع بقاء تقاريرها متاحة للعرض والأرشيف.

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;

import '../../../core/database/app_database.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../../core/security/password_hasher.dart';
import '../../../core/security/role_guard.dart';
import '../../../core/services/app_refresh_bus.dart';
import '../../../core/services/backup_service.dart';
import '../../../core/services/cloud_sync_service.dart';
import '../../accounting/data/repositories/general_ledger_repository_impl.dart';
import '../../accounting/domain/entities/accounting_entities.dart';
import '../../opening_balances/data/opening_balances_repository.dart';
import '../../reports/data/erp_reports_service.dart';

class FiscalYearLockedException implements Exception {
  final String message;
  const FiscalYearLockedException(this.message);

  @override
  String toString() => message;
}

class FiscalYearEntity {
  final int id;
  final String yearCode;
  final String label;
  final String startDate; // YYYY-MM-DD
  final String endDate; // YYYY-MM-DD
  final String status; // 'open' | 'closed'
  final bool isLocked;
  final double netProfit;
  final double retainedEarningsPosted;
  final String? backupFilePath;
  final int? closingJournalEntryId;
  final int? closedBy;
  final String? closedByName;
  final DateTime? closedAt;
  final DateTime createdAt;

  const FiscalYearEntity({
    required this.id,
    required this.yearCode,
    required this.label,
    required this.startDate,
    required this.endDate,
    required this.status,
    required this.isLocked,
    required this.netProfit,
    required this.retainedEarningsPosted,
    this.backupFilePath,
    this.closingJournalEntryId,
    this.closedBy,
    this.closedByName,
    this.closedAt,
    required this.createdAt,
  });

  bool get isClosed => status == 'closed' || isLocked;
}

class FiscalYearSnapshotEntity {
  final int id;
  final int fiscalYearId;
  final String yearCode;
  final String nextYearCode;
  final double inventoryCostValue;
  final int inventoryBatchesCount;
  final int inventoryTotalQty;
  final double customerReceivables;
  final double customerCredits;
  final double supplierPayables;
  final double cashInDrawer;
  final double walletsTotal;
  final double fixedAssetsValue;
  final double ownerCapitalBefore;
  final double netProfitClosed;
  final double ownerCapitalAfter;
  final Map<String, dynamic> details;
  final DateTime createdAt;

  const FiscalYearSnapshotEntity({
    required this.id,
    required this.fiscalYearId,
    required this.yearCode,
    required this.nextYearCode,
    required this.inventoryCostValue,
    required this.inventoryBatchesCount,
    required this.inventoryTotalQty,
    required this.customerReceivables,
    required this.customerCredits,
    required this.supplierPayables,
    required this.cashInDrawer,
    required this.walletsTotal,
    required this.fixedAssetsValue,
    required this.ownerCapitalBefore,
    required this.netProfitClosed,
    required this.ownerCapitalAfter,
    required this.details,
    required this.createdAt,
  });
}

class FiscalYearClosingPreview {
  final String yearCode;
  final String nextYearCode;
  final String startDate;
  final String endDate;
  final bool isAlreadyClosed;
  final IncomeStatementSnapshot incomeStatement;
  final BalanceSheetSnapshot balanceSheet;
  final int activeBatchesCount;
  final int totalInventoryQty;
  final double ownerCapitalBefore;
  final double ownerCapitalAfter;
  final int openCustomersCount;
  final int openSuppliersCount;

  const FiscalYearClosingPreview({
    required this.yearCode,
    required this.nextYearCode,
    required this.startDate,
    required this.endDate,
    required this.isAlreadyClosed,
    required this.incomeStatement,
    required this.balanceSheet,
    required this.activeBatchesCount,
    required this.totalInventoryQty,
    required this.ownerCapitalBefore,
    required this.ownerCapitalAfter,
    required this.openCustomersCount,
    required this.openSuppliersCount,
  });
}

class FiscalYearClosingResult {
  final FiscalYearEntity closedYear;
  final FiscalYearEntity newOpenYear;
  final FiscalYearSnapshotEntity snapshot;
  final int closingJournalEntryId;
  final String backupFilePath;

  const FiscalYearClosingResult({
    required this.closedYear,
    required this.newOpenYear,
    required this.snapshot,
    required this.closingJournalEntryId,
    required this.backupFilePath,
  });
}

class FiscalYearClosingService {
  final AppDatabase _db;
  final GeneralLedgerRepositoryImpl _glRepo;
  final OpeningBalancesRepository _openingRepo;
  final ErpReportsService _reportsSvc;

  FiscalYearClosingService(this._db, this._glRepo)
      : _openingRepo = OpeningBalancesRepository(_db, _glRepo),
        _reportsSvc = ErpReportsService(_db, OpeningBalancesRepository(_db, _glRepo));

  static String _formatDateIso(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  static DateTime _parseStartOfDay(String isoDate) {
    final parts = isoDate.split('-');
    if (parts.length == 3) {
      return DateTime(
        int.tryParse(parts[0]) ?? DateTime.now().year,
        int.tryParse(parts[1]) ?? 1,
        int.tryParse(parts[2]) ?? 1,
        0,
        0,
        0,
      );
    }
    return DateTime(DateTime.now().year, 1, 1);
  }

  static DateTime _parseEndOfDay(String isoDate) {
    final parts = isoDate.split('-');
    if (parts.length == 3) {
      return DateTime(
        int.tryParse(parts[0]) ?? DateTime.now().year,
        int.tryParse(parts[1]) ?? 12,
        int.tryParse(parts[2]) ?? 31,
        23,
        59,
        59,
      );
    }
    return DateTime(DateTime.now().year, 12, 31, 23, 59, 59);
  }

  /// قفل برمجي صارم: يمنع تعديل أو حذف أو إدراج أي عملية مؤرخة ضمن سنة مالية مقفلة!
  static Future<void> assertDateNotInClosedYear(AppDatabase db, DateTime date) async {
    await assertIsoDateNotInClosedYear(db, _formatDateIso(date));
  }

  /// قفل برمجي صارم بصيغة ISO (YYYY-MM-DD)
  static Future<void> assertIsoDateNotInClosedYear(AppDatabase db, String isoDate) async {
    final cleanDate = isoDate.trim().length >= 10 ? isoDate.trim().substring(0, 10) : isoDate.trim();
    if (cleanDate.isEmpty) return;

    List<drift.QueryRow> lockedYears;
    try {
      lockedYears = await db.customSelect(
        'SELECT year_code, start_date, end_date FROM fiscal_years '
        "WHERE (is_locked = 1 OR status = 'closed') AND ? >= start_date AND ? <= end_date LIMIT 1;",
        variables: [
          drift.Variable.withString(cleanDate),
          drift.Variable.withString(cleanDate),
        ],
      ).get();
    } catch (_) {
      // جدول fiscal_years قد لا يكون مُنشأً بعد في قواعد أقدم قبل الترقية
      return;
    }

    if (lockedYears.isNotEmpty) {
      final row = lockedYears.first;
      final code = row.read<String>('year_code');
      final sDate = row.read<String>('start_date');
      final eDate = row.read<String>('end_date');
      throw FiscalYearLockedException(
        'مرفوض محاسبياً: السنة المالية ($code) مقفلة ومُرحَّلة نهائياً ولا يمكن تعديل أو حذف أي فاتورة أو قيد ضمن فترتها ($sDate إلى $eDate). '
        'تقاريرها محفوظة للعرض والأرشيف فقط.',
      );
    }
  }

  Future<UserRow> _assertAdminUser({
    required int actingUserId,
    AppRole? actingRole,
    String? adminPassword,
    bool requireAdminPassword = false,
  }) async {
    if (actingRole != null && !RoleGuard.isAdminRole(actingRole)) {
      throw const AppException(
        'مرفوض أمنياً: إقفال وترحيل السنة المالية محصور بالمدير العام فقط (Owner/Admin Only).',
      );
    }
    final user = await (_db.select(_db.users)..where((u) => u.id.equals(actingUserId))).getSingleOrNull();
    if (user == null || !user.isActive || !RoleGuard.isAdminRoleName(user.role)) {
      throw const AppException(
        'مرفوض أمنياً: الحساب الحالي لا يملك صلاحية المدير العام لإقفال وترحيل السنة المالية.',
      );
    }
    if (requireAdminPassword) {
      final pwd = (adminPassword ?? '').trim();
      if (pwd.isEmpty || !PasswordHasher.verify(pwd, user.passwordHash)) {
        throw const AppException('كلمة مرور المدير غير صحيحة! تم إيقاف عملية الإقفال السنوي لحماية البيانات.');
      }
    }
    return user;
  }

  FiscalYearEntity _mapYearRow(drift.QueryRow r) {
    final closedAtSec = (r.data['closed_at'] as num?)?.toInt();
    final createdAtSec = (r.data['created_at'] as num?)?.toInt() ?? 0;
    return FiscalYearEntity(
      id: r.read<int>('id'),
      yearCode: r.read<String>('year_code'),
      label: r.read<String>('label'),
      startDate: r.read<String>('start_date'),
      endDate: r.read<String>('end_date'),
      status: r.read<String>('status'),
      isLocked: ((r.data['is_locked'] as num?)?.toInt() ?? 0) == 1,
      netProfit: (r.data['net_profit'] as num?)?.toDouble() ?? 0.0,
      retainedEarningsPosted: (r.data['retained_earnings_posted'] as num?)?.toDouble() ?? 0.0,
      backupFilePath: r.readNullable<String>('backup_file_path'),
      closingJournalEntryId: (r.data['closing_journal_entry_id'] as num?)?.toInt(),
      closedBy: (r.data['closed_by'] as num?)?.toInt(),
      closedByName: r.readNullable<String>('closed_by_name'),
      closedAt: closedAtSec != null && closedAtSec > 0
          ? DateTime.fromMillisecondsSinceEpoch(closedAtSec * 1000)
          : null,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdAtSec * 1000),
    );
  }

  FiscalYearSnapshotEntity _mapSnapshotRow(drift.QueryRow r) {
    final rawJson = r.readNullable<String>('details_json');
    Map<String, dynamic> decoded = {};
    if (rawJson != null && rawJson.isNotEmpty) {
      try {
        final obj = jsonDecode(rawJson);
        if (obj is Map<String, dynamic>) decoded = obj;
      } catch (_) {}
    }
    final createdAtSec = (r.data['created_at'] as num?)?.toInt() ?? 0;
    return FiscalYearSnapshotEntity(
      id: r.read<int>('id'),
      fiscalYearId: r.read<int>('fiscal_year_id'),
      yearCode: r.read<String>('year_code'),
      nextYearCode: r.read<String>('next_year_code'),
      inventoryCostValue: (r.data['inventory_cost_value'] as num?)?.toDouble() ?? 0.0,
      inventoryBatchesCount: (r.data['inventory_batches_count'] as num?)?.toInt() ?? 0,
      inventoryTotalQty: (r.data['inventory_total_qty'] as num?)?.toInt() ?? 0,
      customerReceivables: (r.data['customer_receivables'] as num?)?.toDouble() ?? 0.0,
      customerCredits: (r.data['customer_credits'] as num?)?.toDouble() ?? 0.0,
      supplierPayables: (r.data['supplier_payables'] as num?)?.toDouble() ?? 0.0,
      cashInDrawer: (r.data['cash_in_drawer'] as num?)?.toDouble() ?? 0.0,
      walletsTotal: (r.data['wallets_total'] as num?)?.toDouble() ?? 0.0,
      fixedAssetsValue: (r.data['fixed_assets_value'] as num?)?.toDouble() ?? 0.0,
      ownerCapitalBefore: (r.data['owner_capital_before'] as num?)?.toDouble() ?? 0.0,
      netProfitClosed: (r.data['net_profit_closed'] as num?)?.toDouble() ?? 0.0,
      ownerCapitalAfter: (r.data['owner_capital_after'] as num?)?.toDouble() ?? 0.0,
      details: decoded,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdAtSec * 1000),
    );
  }

  /// ضمان وجود سنة مالية مفتوحة حالية في الجدول عند فتح الشاشة لأول مرة
  Future<FiscalYearEntity> ensureCurrentOpenYear({String? preferredYearCode}) async {
    final existing = await listFiscalYears();
    final openYear = existing.where((y) => !y.isClosed).firstOrNull;
    if (openYear != null) return openYear;

    final yearNum = int.tryParse(preferredYearCode ?? '') ?? DateTime.now().year;
    final code = '$yearNum';
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _db.customStatement(
      'INSERT OR IGNORE INTO fiscal_years (year_code, label, start_date, end_date, status, is_locked, created_at) '
      "VALUES (?, ?, ?, ?, 'open', 0, ?);",
      [code, 'السنة المالية $code', '$code-01-01', '$code-12-31', nowSec],
    );
    final row = await _db.customSelect(
      'SELECT * FROM fiscal_years WHERE year_code = ? LIMIT 1;',
      variables: [drift.Variable.withString(code)],
    ).getSingle();
    return _mapYearRow(row);
  }

  /// عرض جميع السنوات المالية (المفتوحة والمقفلة للأرشيف)
  Future<List<FiscalYearEntity>> listFiscalYears() async {
    final rows = await _db.customSelect(
      'SELECT * FROM fiscal_years ORDER BY year_code DESC;',
    ).get();
    return rows.map(_mapYearRow).toList();
  }

  /// جلب لقطة الأرصدة الافتتاحية والختامية المحفوظة لسنة مالية مقفلة
  Future<FiscalYearSnapshotEntity?> getSnapshotForYear(String yearCode) async {
    final rows = await _db.customSelect(
      'SELECT * FROM fiscal_year_snapshots WHERE year_code = ? ORDER BY id DESC LIMIT 1;',
      variables: [drift.Variable.withString(yearCode)],
    ).get();
    if (rows.isEmpty) return null;
    return _mapSnapshotRow(rows.first);
  }

  /// جلب آخر لقطة أرصدة افتتاحية مرحّلة
  Future<List<FiscalYearSnapshotEntity>> listSnapshots() async {
    final rows = await _db.customSelect(
      'SELECT * FROM fiscal_year_snapshots ORDER BY id DESC;',
    ).get();
    return rows.map(_mapSnapshotRow).toList();
  }

  Future<double> _getLatestOwnerCapital() async {
    return _openingRepo.getCurrentNetOwnerCapital();
  }

  /// معاينة دقيقة وفورية لأرقام الإقفال والترحيل قبل تنفيذ الاعتماد
  Future<FiscalYearClosingPreview> previewClosing({
    required String yearCode,
    String? customStartDate,
    String? customEndDate,
  }) async {
    final yearInt = int.tryParse(yearCode.trim()) ?? DateTime.now().year;
    final cleanCode = '$yearInt';
    final nextCode = '${yearInt + 1}';

    final existingRow = await _db.customSelect(
      'SELECT * FROM fiscal_years WHERE year_code = ? LIMIT 1;',
      variables: [drift.Variable.withString(cleanCode)],
    ).getSingleOrNull();

    final startDate = customStartDate ?? existingRow?.read<String>('start_date') ?? '$cleanCode-01-01';
    final endDate = customEndDate ?? existingRow?.read<String>('end_date') ?? '$cleanCode-12-31';
    final isAlreadyClosed = existingRow != null &&
        (existingRow.read<String>('status') == 'closed' ||
            ((existingRow.data['is_locked'] as num?)?.toInt() ?? 0) == 1);

    final startDt = _parseStartOfDay(startDate);
    final endDt = _parseEndOfDay(endDate);

    final income = await _reportsSvc.buildIncomeStatement(from: startDt, to: endDt);
    final bs = await _reportsSvc.buildBalanceSheet();

    final batchStats = await _db.customSelect(
      'SELECT COUNT(*) AS cnt, COALESCE(SUM(quantity), 0) AS qty FROM batches WHERE quantity > 0;',
    ).getSingle();
    final activeBatchesCount = (batchStats.data['cnt'] as num?)?.toInt() ?? 0;
    final totalInventoryQty = (batchStats.data['qty'] as num?)?.toInt() ?? 0;

    final custSummaries = await _openingRepo.getPartyDebtSummaries(partyType: 'customer');
    final supSummaries = await _openingRepo.getPartyDebtSummaries(partyType: 'supplier');
    final openCustomersCount = custSummaries.where((c) => c.remainingBalance.abs() > 0.01).length;
    final openSuppliersCount = supSummaries.where((s) => s.remainingBalance.abs() > 0.01).length;

    final ownerCapBefore = await _getLatestOwnerCapital();
    final ownerCapAfter = double.parse((ownerCapBefore + income.netProfit).toStringAsFixed(2));

    return FiscalYearClosingPreview(
      yearCode: cleanCode,
      nextYearCode: nextCode,
      startDate: startDate,
      endDate: endDate,
      isAlreadyClosed: isAlreadyClosed,
      incomeStatement: income,
      balanceSheet: bs,
      activeBatchesCount: activeBatchesCount,
      totalInventoryQty: totalInventoryQty,
      ownerCapitalBefore: ownerCapBefore,
      ownerCapitalAfter: ownerCapAfter,
      openCustomersCount: openCustomersCount,
      openSuppliersCount: openSuppliersCount,
    );
  }

  /// تنفيذ إقفال وترحيل السنة المالية داخل معاملة ذرّية (Transaction) واحدة:
  /// - مقفل للمدير فقط (Owner/Admin)
  /// - نسخة احتياطية إلزامية مُتحقَّق منها قبل الإقفال
  /// - قيد إقفال متوازن في الأستاذ العام (4101/5101/5201 -> 3999 -> 3201)
  /// - تثبيت لقطة أرصدة افتتاحية كاملة للسنة الجديدة بدون أي مضاعفة أو ضياع
  /// - قفل السنة المنتهية نهائياً وتوثيق الإقفال في audit_logs
  Future<FiscalYearClosingResult> closeAndRolloverFiscalYear({
    required String yearCode,
    required int actingUserId,
    AppRole? actingRole,
    String? adminPassword,
    bool requireAdminPassword = false,
    Future<String?> Function()? backupProvider,
    String? customStartDate,
    String? customEndDate,
    String? notes,
  }) async {
    // 1) التحقق الصارم من صلاحية المدير العام
    final admin = await _assertAdminUser(
      actingUserId: actingUserId,
      actingRole: actingRole,
      adminPassword: adminPassword,
      requireAdminPassword: requireAdminPassword,
    );

    final yearInt = int.tryParse(yearCode.trim());
    if (yearInt == null || yearInt < 2000 || yearInt > 2100) {
      throw const FormatException('رمز السنة المالية غير صالح (مثال: 2026).');
    }
    final cleanCode = '$yearInt';
    final nextCode = '${yearInt + 1}';

    // 2) منع إقفال سنة مقفلة مسبقاً (قبل أخذ النسخة)
    final existingBefore = await _db.customSelect(
      'SELECT * FROM fiscal_years WHERE year_code = ? LIMIT 1;',
      variables: [drift.Variable.withString(cleanCode)],
    ).getSingleOrNull();
    if (existingBefore != null &&
        (existingBefore.read<String>('status') == 'closed' ||
            ((existingBefore.data['is_locked'] as num?)?.toInt() ?? 0) == 1)) {
      throw AppException('السنة المالية ($cleanCode) مقفلة ومُرحَّلة بالفعل ولا يمكن إقفالها مرة أخرى.');
    }

    // 3) أخذ نسخة احتياطية إلزامية والتحقق من سلامتها قبل بدء معاملة الإقفال
    final backupPath = backupProvider != null
        ? await backupProvider()
        : await BackupService().createBackup();
    if (backupPath == null || backupPath.trim().isEmpty) {
      throw const AppException(
        'تعذر إتمام الإقفال السنوي: فشل إنشاء النسخة الاحتياطية الإلزامية قبل الإقفال. لم يتم تعديل أي بيانات.',
      );
    }
    final backupFile = File(backupPath);
    if (!await backupFile.exists() || await backupFile.length() <= 0) {
      throw const AppException(
        'تعذر إتمام الإقفال السنوي: ملف النسخة الاحتياطية الإلزامية غير موجود أو فارغ. تم إلغاء الإقفال حفاظاً على بياناتك.',
      );
    }

    // 4) تنفيذ الإقفال والترحيل الكامل داخل معاملة ذرّية (Transaction) واحدة
    late FiscalYearEntity closedYearEntity;
    late FiscalYearEntity newOpenYearEntity;
    late FiscalYearSnapshotEntity snapshotEntity;
    late int closingJournalId;

    await _db.transaction(() async {
      // ضمان شجرة الحسابات (شامل 3101، 3201 الأرباح المحتجزة، 3999 ملخص الدخل)
      await _glRepo.seedDefaultAccountsIfEmpty();

      final startDate = customStartDate ?? existingBefore?.read<String>('start_date') ?? '$cleanCode-01-01';
      final endDate = customEndDate ?? existingBefore?.read<String>('end_date') ?? '$cleanCode-12-31';
      final startDt = _parseStartOfDay(startDate);
      final endDt = _parseEndOfDay(endDate);
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;

      // ضمان سجل السنة الحالية في fiscal_years
      await _db.customStatement(
        'INSERT OR IGNORE INTO fiscal_years (year_code, label, start_date, end_date, status, is_locked, created_at) '
        "VALUES (?, ?, ?, ?, 'open', 0, ?);",
        [cleanCode, 'السنة المالية $cleanCode', startDate, endDate, nowSec],
      );
      final yearRow = await _db.customSelect(
        'SELECT * FROM fiscal_years WHERE year_code = ? LIMIT 1;',
        variables: [drift.Variable.withString(cleanCode)],
      ).getSingle();
      final fiscalYearId = yearRow.read<int>('id');

      // التحقق المزدوج داخل المعاملة لمنع أي سباق تزامن (Race Condition)
      if (yearRow.read<String>('status') == 'closed' ||
          ((yearRow.data['is_locked'] as num?)?.toInt() ?? 0) == 1) {
        throw AppException('السنة المالية ($cleanCode) مقفلة بالفعل.');
      }

      // حساب الأرقام الفعلية بدقة صفر فروقات من مصدر الحقيقة الواحد
      final income = await _reportsSvc.buildIncomeStatement(from: startDt, to: endDt);
      final bs = await _reportsSvc.buildBalanceSheet();
      final ownerCapBefore = await _getLatestOwnerCapital();
      final netProfit = double.parse(income.netProfit.toStringAsFixed(2));
      final ownerCapAfter = double.parse((ownerCapBefore + netProfit).toStringAsFixed(2));

      // جمع اللقطة التفصيلية الكاملة (الدفعات النشطة، أرصدة العملاء، أرصدة الموردين، المحافظ)
      final activeBatches = await _db.customSelect(
        'SELECT b.id AS batch_id, b.medicine_id, m.name_ar, b.batch_number, b.expiry_date, b.quantity, b.purchase_price '
        'FROM batches b LEFT JOIN medicines m ON m.id = b.medicine_id WHERE b.quantity > 0 ORDER BY b.id ASC;',
      ).get();
      int totalInventoryQty = 0;
      final batchesJson = <Map<String, dynamic>>[];
      for (final b in activeBatches) {
        final q = (b.data['quantity'] as num?)?.toInt() ?? 0;
        totalInventoryQty += q;
        batchesJson.add({
          'batch_id': b.read<int>('batch_id'),
          'medicine_id': b.read<int>('medicine_id'),
          'name_ar': b.readNullable<String>('name_ar') ?? '',
          'batch_number': b.readNullable<String>('batch_number'),
          'expiry_date': b.data['expiry_date'],
          'quantity': q,
          'purchase_price': (b.data['purchase_price'] as num?)?.toDouble() ?? 0.0,
        });
      }

      final custSummaries = await _openingRepo.getPartyDebtSummaries(partyType: 'customer');
      final supSummaries = await _openingRepo.getPartyDebtSummaries(partyType: 'supplier');
      final openCustomersJson = custSummaries
          .where((c) => c.remainingBalance.abs() > 0.01)
          .map((c) => {
                'customer_id': c.partyId,
                'name': c.partyName,
                'balance': double.parse(c.remainingBalance.toStringAsFixed(2)),
              })
          .toList();
      final openSuppliersJson = supSummaries
          .where((s) => s.remainingBalance.abs() > 0.01)
          .map((s) => {
                'supplier_id': s.partyId,
                'name': s.partyName,
                'balance': double.parse(s.remainingBalance.toStringAsFixed(2)),
              })
          .toList();
      final walletsJson = bs.walletBreakdown
          .map((w) => {'wallet_id': w.id, 'name': w.name, 'balance': w.balance})
          .toList();

      // 4.1 قيد الإقفال الآلي المتوازن في الأستاذ العام (3999 ملخص الدخل -> 3201 الأرباح المحتجزة/ضمار المحل)
      final revAccId = await _glRepo.getAccountIdByCode('4101');
      final cogsAccId = await _glRepo.getAccountIdByCode('5101');
      final expAccId = await _glRepo.getAccountIdByCode('5201');
      final summaryAccId = await _glRepo.getAccountIdByCode('3999');
      final retainedAccId = await _glRepo.getAccountIdByCode('3201');
      final ownerCapAccId = await _glRepo.getAccountIdByCode('3101');

      if (revAccId == null ||
          cogsAccId == null ||
          expAccId == null ||
          summaryAccId == null ||
          (retainedAccId == null && ownerCapAccId == null)) {
        throw const AppException('تعذر العثور على الحسابات المحاسبية الأساسية لإقفال السنة المالية (4101/5101/5201/3999/3201).');
      }
      final equityTargetAccId = retainedAccId ?? ownerCapAccId!;

      final closingLines = <JournalEntryLineEntity>[];
      JournalEntryLineEntity makeLine(int accId, String name, double debit, double credit) =>
          JournalEntryLineEntity(
            id: 0,
            journalEntryId: 0,
            accountId: accId,
            accountName: name,
            debit: debit,
            credit: credit,
            description: 'إقفال السنة المالية $cleanCode',
          );

      final netSales = double.parse(income.netSales.toStringAsFixed(2));
      final netCogs = double.parse(income.netCogs.toStringAsFixed(2));
      final opExp = double.parse(income.operatingExpenses.toStringAsFixed(2));

      // إقفال صافي الإيرادات في ملخص الدخل (3999)
      if (netSales > 0.009) {
        closingLines.add(makeLine(revAccId, 'إيرادات المبيعات', netSales, 0.0));
        closingLines.add(makeLine(summaryAccId, 'ملخص الدخل', 0.0, netSales));
      } else if (netSales < -0.009) {
        closingLines.add(makeLine(summaryAccId, 'ملخص الدخل', netSales.abs(), 0.0));
        closingLines.add(makeLine(revAccId, 'إيرادات المبيعات', 0.0, netSales.abs()));
      }

      // إقفال تكلفة البضاعة المباعة والمصروفات التشغيلية في ملخص الدخل (3999)
      final totalCostsAndExp = double.parse((netCogs + opExp).toStringAsFixed(2));
      if (totalCostsAndExp > 0.009) {
        closingLines.add(makeLine(summaryAccId, 'ملخص الدخل', totalCostsAndExp, 0.0));
        if (netCogs > 0.009) {
          closingLines.add(makeLine(cogsAccId, 'تكلفة البضاعة المباعة', 0.0, netCogs));
        }
        if (opExp > 0.009) {
          closingLines.add(makeLine(expAccId, 'مصروفات تشغيلية عامة', 0.0, opExp));
        }
      }

      // إقفال صافي الربح / الخسارة من ملخص الدخل (3999) إلى الأرباح المحتجزة / ضمار المحل (3201)
      if (netProfit > 0.009) {
        closingLines.add(makeLine(summaryAccId, 'ملخص الدخل', netProfit, 0.0));
        closingLines.add(makeLine(equityTargetAccId, 'الأرباح المحتجزة / ضمار المحل', 0.0, netProfit));
      } else if (netProfit < -0.009) {
        closingLines.add(makeLine(equityTargetAccId, 'الأرباح المحتجزة / ضمار المحل', netProfit.abs(), 0.0));
        closingLines.add(makeLine(summaryAccId, 'ملخص الدخل', 0.0, netProfit.abs()));
      }

      // في حال كانت السنة فارغة (صافي مبيعات 0 ومصروفات 0)، ننشئ قيد إقفال توثيقي متوازن بقيمة 0
      if (closingLines.isEmpty) {
        closingLines.add(makeLine(summaryAccId, 'ملخص الدخل', 0.0, 0.0));
        closingLines.add(makeLine(equityTargetAccId, 'الأرباح المحتجزة / ضمار المحل', 0.0, 0.0));
      }

      // التحقق الرياضي الصارم من توازن قيد الإقفال (Debit == Credit)
      final sumDebit = closingLines.fold<double>(0.0, (s, l) => s + l.debit);
      final sumCredit = closingLines.fold<double>(0.0, (s, l) => s + l.credit);
      if ((sumDebit - sumCredit).abs() > 0.01) {
        throw AppException(
          'فشل التحقق المحاسبي لقيد الإقفال السنوي: مجموع المدين ($sumDebit) لا يساوي الدائن ($sumCredit).',
        );
      }

      closingJournalId = await _glRepo.postJournalEntry(
        referenceNumber: 'FY-CLOSE-$cleanCode',
        date: endDt,
        description: 'قيد إقفال السنة المالية $cleanCode وترحيل صافي الربح (${netProfit.toStringAsFixed(2)} ر.ي) إلى الأرباح المحتجزة / ضمار المحل (3201)',
        source: 'FISCAL_YEAR_CLOSING',
        sourceId: fiscalYearId,
        createdBy: admin.id,
        lines: closingLines,
      );

      // 4.2 ترحيل صافي الربح/الخسارة إلى حقوق الملكية (ضمار المحل) كحركة ترحيل صافية (بدون مضاعفة الرصيد السابق!)
      // ملاحظة محاسبية: جدول owner_capital_entries يُجمع تراكمياً عبر SUM(net_capital)، لذا ندرج صافي الربح المرحّل فقط!
      await _db.customStatement(
        'INSERT INTO owner_capital_entries '
        '(entry_type, inventory_total, receivables_total, payables_total, opening_cash, net_capital, currency_code, notes, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);',
        [
          netProfit >= 0 ? 'year_end_closing_profit' : 'year_end_closing_deficit',
          bs.inventoryCostValue,
          bs.customerReceivables,
          bs.supplierPayables,
          double.parse((bs.cashInDrawer + bs.walletsTotal).toStringAsFixed(2)),
          netProfit,
          'YER_OLD',
          'ترحيل وإقفال السنة المالية $cleanCode -> $nextCode | صافي الربح المرحّل: ${netProfit.toStringAsFixed(2)} ر.ي | إجمالي ضمار المحل بعد الإقفال: ${ownerCapAfter.toStringAsFixed(2)} ر.ي${notes != null && notes.trim().isNotEmpty ? ' | ${notes.trim()}' : ''}',
          nowSec,
        ],
      );

      // 4.3 تثبيت لقطة الأرصدة الافتتاحية الكاملة للسنة الجديدة (بدون مضاعفة أي صفوف في batches أو legacy_balances)
      final detailsPayload = jsonEncode({
        'income_statement': {
          'sales_total': income.salesTotal,
          'returns_total': income.returnsTotal,
          'net_sales': income.netSales,
          'gross_cogs': income.grossCogs,
          'returned_cogs': income.returnedCogs,
          'net_cogs': income.netCogs,
          'gross_profit': income.grossProfit,
          'operating_expenses': income.operatingExpenses,
          'net_profit': income.netProfit,
        },
        'batches': batchesJson,
        'customers': openCustomersJson,
        'suppliers': openSuppliersJson,
        'wallets': walletsJson,
        'backup_file_path': backupPath,
        'closing_journal_entry_id': closingJournalId,
      });

      await _db.customStatement(
        'INSERT INTO fiscal_year_snapshots '
        '(fiscal_year_id, year_code, next_year_code, inventory_cost_value, inventory_batches_count, inventory_total_qty, '
        'customer_receivables, customer_credits, supplier_payables, cash_in_drawer, wallets_total, fixed_assets_value, '
        'owner_capital_before, net_profit_closed, owner_capital_after, details_json, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
        [
          fiscalYearId,
          cleanCode,
          nextCode,
          bs.inventoryCostValue,
          activeBatches.length,
          totalInventoryQty,
          bs.customerReceivables,
          bs.customerCredits,
          bs.supplierPayables,
          bs.cashInDrawer,
          bs.walletsTotal,
          bs.fixedAssetsValue,
          ownerCapBefore,
          netProfit,
          ownerCapAfter,
          detailsPayload,
          nowSec,
        ],
      );

      // 4.4 قفل السنة المنتهية نهائياً
      await _db.customStatement(
        "UPDATE fiscal_years SET status = 'closed', is_locked = 1, net_profit = ?, retained_earnings_posted = ?, "
        'backup_file_path = ?, closing_journal_entry_id = ?, closed_by = ?, closed_by_name = ?, closed_at = ? '
        'WHERE id = ?;',
        [
          netProfit,
          netProfit,
          backupPath,
          closingJournalId,
          admin.id,
          admin.fullName,
          nowSec,
          fiscalYearId,
        ],
      );

      // 4.5 فتح السنة المالية الجديدة تلقائياً (دون مضاعفة أي أرصدة تشغيلية)
      await _db.customStatement(
        'INSERT OR IGNORE INTO fiscal_years (year_code, label, start_date, end_date, status, is_locked, created_at) '
        "VALUES (?, ?, ?, ?, 'open', 0, ?);",
        [nextCode, 'السنة المالية $nextCode', '$nextCode-01-01', '$nextCode-12-31', nowSec],
      );

      // 4.6 التوثيق الإلزامي في سجل الرقابة audit_logs
      await _db.into(_db.auditLogs).insert(
        AuditLogsCompanion.insert(
          userId: drift.Value(admin.id),
          actionType: 'FISCAL_YEAR_CLOSED',
          targetTable: 'fiscal_years',
          recordId: drift.Value(cleanCode),
          oldValue: drift.Value(
            jsonEncode({
              'yearCode': cleanCode,
              'status': 'open',
              'ownerCapitalBefore': ownerCapBefore,
            }),
          ),
          newValue: drift.Value(
            jsonEncode({
              'yearCode': cleanCode,
              'nextYearCode': nextCode,
              'status': 'closed',
              'isLocked': true,
              'netProfit': netProfit,
              'ownerCapitalAfter': ownerCapAfter,
              'closingJournalEntryId': closingJournalId,
              'backupFilePath': backupPath,
              'closedByAdminId': admin.id,
              'closedByAdminName': admin.fullName,
              'closedAt': DateTime.now().toIso8601String(),
            }),
          ),
        ),
      );

      final closedRow = await _db.customSelect(
        'SELECT * FROM fiscal_years WHERE id = ? LIMIT 1;',
        variables: [drift.Variable.withInt(fiscalYearId)],
      ).getSingle();
      final nextRow = await _db.customSelect(
        'SELECT * FROM fiscal_years WHERE year_code = ? LIMIT 1;',
        variables: [drift.Variable.withString(nextCode)],
      ).getSingle();
      final snapRow = await _db.customSelect(
        'SELECT * FROM fiscal_year_snapshots WHERE fiscal_year_id = ? ORDER BY id DESC LIMIT 1;',
        variables: [drift.Variable.withInt(fiscalYearId)],
      ).getSingle();

      closedYearEntity = _mapYearRow(closedRow);
      newOpenYearEntity = _mapYearRow(nextRow);
      snapshotEntity = _mapSnapshotRow(snapRow);
    });

    AppRefreshBus.notify('fiscal_year_closed');
    CloudSyncService.scheduleSync(reason: 'fiscal_year_closed');

    return FiscalYearClosingResult(
      closedYear: closedYearEntity,
      newOpenYear: newOpenYearEntity,
      snapshot: snapshotEntity,
      closingJournalEntryId: closingJournalId,
      backupFilePath: backupPath,
    );
  }
}
