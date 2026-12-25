// محرك التقارير المحاسبية والمالية الموحد (مصدر الحقيقة الواحد - Zero Discrepancy) - PharmaOS
import 'package:drift/drift.dart' as drift;
import 'package:intl/intl.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/onyx_treasury_guard.dart';
import '../../../core/services/shift_manager_service.dart';
import '../../opening_balances/data/opening_balances_repository.dart';

class AgingRowEntity {
  final String partyType;
  final int partyId;
  final String partyName;
  final double bucket0To30;
  final double bucket31To60;
  final double bucket61To90;
  final double bucketOver90;

  const AgingRowEntity({
    required this.partyType,
    required this.partyId,
    required this.partyName,
    required this.bucket0To30,
    required this.bucket31To60,
    required this.bucket61To90,
    required this.bucketOver90,
  });

  double get total => double.parse(
        (bucket0To30 + bucket31To60 + bucket61To90 + bucketOver90).toStringAsFixed(2),
      );
}

class IncomeStatementSnapshot {
  final double grossSalesBeforeDiscount;
  final double totalDiscounts;
  final double salesTotal;
  final double returnsTotal;
  final double netSales;
  final double grossCogs;
  final double returnedCogs;
  final double netCogs;
  final double grossProfit;
  final double operatingExpenses;
  final double netProfit;

  const IncomeStatementSnapshot({
    required this.grossSalesBeforeDiscount,
    required this.totalDiscounts,
    required this.salesTotal,
    required this.returnsTotal,
    required this.netSales,
    required this.grossCogs,
    required this.returnedCogs,
    required this.netCogs,
    required this.grossProfit,
    required this.operatingExpenses,
    required this.netProfit,
  });
}

class BalanceSheetSnapshot {
  final double cashInDrawer;
  final double walletsTotal;
  final List<WalletBalanceInfo> walletBreakdown;
  final double inventoryCostValue;
  final double customerReceivables;
  final double fixedAssetsValue;
  final double totalAssets;
  final double supplierPayables;
  final double customerCredits;
  final double totalLiabilities;
  final double ownerCapital;
  final double currentNetProfit;
  final double totalEquity;

  const BalanceSheetSnapshot({
    required this.cashInDrawer,
    required this.walletsTotal,
    required this.walletBreakdown,
    required this.inventoryCostValue,
    required this.customerReceivables,
    required this.fixedAssetsValue,
    required this.totalAssets,
    required this.supplierPayables,
    required this.customerCredits,
    required this.totalLiabilities,
    required this.ownerCapital,
    required this.currentNetProfit,
    required this.totalEquity,
  });
}

class ErpReportsService {
  final AppDatabase _db;
  final OpeningBalancesRepository _openingRepo;

  ErpReportsService(this._db, this._openingRepo);

  /// 1. كشف الحساب التفصيلي الموحّد (مطابق 100% لصفحة المورد والعميل الموحّدة — صفر فروقات)
  Future<UnifiedPartyAccountEntity> buildUnifiedPartyStatement({
    required String partyType,
    required int partyId,
  }) {
    return _openingRepo.getUnifiedPartyAccount(
      partyType: partyType,
      partyId: partyId,
    );
  }

  /// 2. أعمار الديون الحقيقية (0-30 / 31-60 / 61-90 / +90 يوم) على الفواتير المفتوحة فقط
  /// تستبعد تلقائياً أي حساب مسدّد بالكامل، وتوزّع الرصيد المفتوح بدقة FIFO على مستندات الدين غير المسددة.
  Future<List<AgingRowEntity>> buildRealAgingReport({DateTime? asOf}) async {
    final now = asOf ?? DateTime.now();
    final rows = <AgingRowEntity>[];

    for (final partyType in const ['supplier', 'customer']) {
      final summaries = await _openingRepo.getPartyDebtSummaries(partyType: partyType);
      for (final s in summaries) {
        if (s.remainingBalance <= 0.01) continue; // لا تُعرض الديون المسدّدة إطلاقاً!

        final unified = await _openingRepo.getUnifiedPartyAccount(
          partyType: partyType,
          partyId: s.partyId,
        );
        if (unified.netBaseBalance <= 0.01) continue;

        // استخراج مستندات الدين (الشحنات/الفواتير التي أنشأت المديونية) مرتّبة من الأقدم للأحدث
        final charges = <({DateTime date, double amount})>[];
        double totalCredits = 0.0;

        for (final line in unified.lines) {
          final chargeAmt = partyType == 'supplier' ? line.credit : line.debit;
          final creditAmt = partyType == 'supplier' ? line.debit : line.credit;
          if (chargeAmt > 0.01) {
            charges.add((date: _parseDocDate(line.docDate, now), amount: chargeAmt));
          }
          if (creditAmt > 0.01) {
            totalCredits += creditAmt;
          }
        }
        charges.sort((a, b) => a.date.compareTo(b.date));

        // تطبيق FIFO: كل التسديدات والمرتجعات تسدّد أقدم الفواتير أولاً، وما يتبقى يُعمَّر حسب تاريخه الحقيقي
        double creditPool = totalCredits;
        double b0 = 0, b31 = 0, b61 = 0, b90 = 0;

        for (final ch in charges) {
          double openAmt = ch.amount;
          if (creditPool > 0.01) {
            final absorbed = creditPool >= openAmt ? openAmt : creditPool;
            openAmt -= absorbed;
            creditPool -= absorbed;
          }
          if (openAmt <= 0.01) continue;

          final days = now.difference(ch.date).inDays;
          if (days <= 30) {
            b0 += openAmt;
          } else if (days <= 60) {
            b31 += openAmt;
          } else if (days <= 90) {
            b61 += openAmt;
          } else {
            b90 += openAmt;
          }
        }

        final bucketSum = double.parse((b0 + b31 + b61 + b90).toStringAsFixed(2));
        if (bucketSum <= 0.01) continue;

        rows.add(
          AgingRowEntity(
            partyType: partyType,
            partyId: s.partyId,
            partyName: s.partyName,
            bucket0To30: double.parse(b0.toStringAsFixed(2)),
            bucket31To60: double.parse(b31.toStringAsFixed(2)),
            bucket61To90: double.parse(b61.toStringAsFixed(2)),
            bucketOver90: double.parse(b90.toStringAsFixed(2)),
          ),
        );
      }
    }

    rows.sort((a, b) => b.total.compareTo(a.total));
    return rows;
  }

  /// 3. قائمة الدخل والأرباح والخسائر الدقيقة (تدعم التصفية بفترة زمنية للسنة المالية أو الإجمالي التراكمي):
  /// - تستثني الفواتير الملغاة/المبطلة من المبيعات وCOGS
  /// - تطرح تكلفة البضاعة المرتجعة (COGS المرتجعات)
  /// - تستبعد سندات «تصفير الدرج وتوريد للخزنة» من المصروفات التشغيلية
  Future<IncomeStatementSnapshot> buildIncomeStatement({
    DateTime? from,
    DateTime? to,
  }) async {
    final hasRange = from != null && to != null;
    final fromSec = hasRange ? (from.millisecondsSinceEpoch ~/ 1000) : 0;
    final toSec = hasRange ? (to.millisecondsSinceEpoch ~/ 1000) : 0;
    final rangeVars = hasRange
        ? [drift.Variable.withInt(fromSec), drift.Variable.withInt(toSec)]
        : const <drift.Variable<Object>>[];

    final salesRow = await _db.customSelect(
      'SELECT '
      'COALESCE(SUM(CASE WHEN sub_total > 0 THEN sub_total ELSE total_amount + discount END), 0.0) AS gross_s, '
      'COALESCE(SUM(discount), 0.0) AS disc_s, '
      'COALESCE(SUM(total_amount), 0.0) AS tot_s '
      "FROM sales WHERE status NOT IN ('cancelled', 'void')"
      "${hasRange ? ' AND created_at >= ? AND created_at <= ?' : ''};",
      variables: rangeVars,
    ).getSingle();

    final grossSales = (salesRow.data['gross_s'] as num?)?.toDouble() ?? 0.0;
    final totalDiscounts = (salesRow.data['disc_s'] as num?)?.toDouble() ?? 0.0;
    final salesTotal = (salesRow.data['tot_s'] as num?)?.toDouble() ?? 0.0;

    final returnsRow = await _db.customSelect(
      'SELECT COALESCE(SUM(total_amount), 0.0) AS v FROM returns WHERE sale_id IS NOT NULL'
      "${hasRange ? ' AND created_at >= ? AND created_at <= ?' : ''};",
      variables: rangeVars,
    ).getSingle();
    final returnsTotal = (returnsRow.data['v'] as num?)?.toDouble() ?? 0.0;

    final grossCogsRow = await _db.customSelect(
      'SELECT COALESCE(SUM(si.quantity * COALESCE(b.purchase_price, m.purchase_price, 0.0)), 0.0) AS v '
      'FROM sale_items si '
      'JOIN sales s ON s.id = si.sale_id '
      'LEFT JOIN batches b ON b.id = si.batch_id '
      'LEFT JOIN medicines m ON m.id = si.medicine_id '
      "WHERE s.status NOT IN ('cancelled', 'void')"
      "${hasRange ? ' AND s.created_at >= ? AND s.created_at <= ?' : ''};",
      variables: rangeVars,
    ).getSingle();
    final grossCogs = (grossCogsRow.data['v'] as num?)?.toDouble() ?? 0.0;

    final retCogsRow = await _db.customSelect(
      'SELECT COALESCE(SUM(ri.quantity * COALESCE(b.purchase_price, m.purchase_price, 0.0)), 0.0) AS v '
      'FROM return_items ri '
      'JOIN returns r ON r.id = ri.return_id '
      'LEFT JOIN sale_items si ON si.id = ri.original_sale_item_id '
      'LEFT JOIN batches b ON b.id = si.batch_id '
      'LEFT JOIN medicines m ON m.id = ri.medicine_id '
      'WHERE r.sale_id IS NOT NULL'
      "${hasRange ? ' AND r.created_at >= ? AND r.created_at <= ?' : ''};",
      variables: rangeVars,
    ).getSingle();
    final returnedCogs = (retCogsRow.data['v'] as num?)?.toDouble() ?? 0.0;
    final netCogs = (grossCogs - returnedCogs) > 0 ? (grossCogs - returnedCogs) : 0.0;

    // استبعاد سندات تصفير الدرج وتوريد النقدية للخزنة (تحويل أصل نقدي وليس مصروفاً تشغيلياً)
    final expRow = await _db.customSelect(
      'SELECT COALESCE(SUM(amount), 0.0) AS v FROM expenses '
      "WHERE COALESCE(category, '') != 'تصفير الدرج وتوريد للخزنة'"
      "${hasRange ? ' AND created_at >= ? AND created_at <= ?' : ''};",
      variables: rangeVars,
    ).getSingle();
    final operatingExpenses = (expRow.data['v'] as num?)?.toDouble() ?? 0.0;

    final netSales = double.parse((salesTotal - returnsTotal).toStringAsFixed(2));
    final grossProfit = double.parse((netSales - netCogs).toStringAsFixed(2));
    final netProfit = double.parse((grossProfit - operatingExpenses).toStringAsFixed(2));

    return IncomeStatementSnapshot(
      grossSalesBeforeDiscount: double.parse(grossSales.toStringAsFixed(2)),
      totalDiscounts: double.parse(totalDiscounts.toStringAsFixed(2)),
      salesTotal: double.parse(salesTotal.toStringAsFixed(2)),
      returnsTotal: double.parse(returnsTotal.toStringAsFixed(2)),
      netSales: netSales,
      grossCogs: double.parse(grossCogs.toStringAsFixed(2)),
      returnedCogs: double.parse(returnedCogs.toStringAsFixed(2)),
      netCogs: double.parse(netCogs.toStringAsFixed(2)),
      grossProfit: grossProfit,
      operatingExpenses: double.parse(operatingExpenses.toStringAsFixed(2)),
      netProfit: netProfit,
    );
  }

  /// 4. قائمة المركز المالي الكاملة (شامل الدرج + المحافظ الإلكترونية + المخزون + الذمم + الأصول الثابتة + ضمار المحل)
  Future<BalanceSheetSnapshot> buildBalanceSheet() async {
    final cash = await ShiftManagerService.calculateSystemDrawerBalance();
    final wallets = await OnyxTreasuryGuard.getWalletBalances();
    final walletsTotal = double.parse(
      wallets.fold<double>(0.0, (s, w) => s + w.balance).toStringAsFixed(2),
    );

    final invVal = ((await _db.customSelect(
          'SELECT COALESCE(SUM(quantity * purchase_price), 0.0) AS v FROM batches WHERE quantity > 0;',
        ).getSingle())
            .data['v'] as num?)
        ?.toDouble() ??
        0.0;

    double assetsVal = 0.0;
    try {
      assetsVal = ((await _db.customSelect(
            'SELECT COALESCE(SUM(current_value), 0.0) AS v FROM fixed_assets WHERE is_active = 1;',
          ).getSingle())
              .data['v'] as num?)
          ?.toDouble() ??
          0.0;
    } catch (_) {}

    final customerSummaries = await _openingRepo.getPartyDebtSummaries(partyType: 'customer');
    final supplierSummaries = await _openingRepo.getPartyDebtSummaries(partyType: 'supplier');

    double customerReceivables = 0.0;
    double customerCredits = 0.0;
    for (final c in customerSummaries) {
      if (c.remainingBalance > 0.01) {
        customerReceivables += c.remainingBalance;
      } else if (c.remainingBalance < -0.01) {
        customerCredits += c.remainingBalance.abs();
      }
    }

    double supplierPayables = 0.0;
    for (final s in supplierSummaries) {
      if (s.remainingBalance > 0.01) {
        supplierPayables += s.remainingBalance;
      }
    }

    final ownerCap = await _openingRepo.getCurrentNetOwnerCapital();

    // احتساب صافي ربح الفترة المفتوحة فقط (بعد آخر سنة مالية مقفلة) لمنع مضاعفة الأرباح المرحّلة في حقوق الملكية!
    DateTime? unclosedFrom;
    try {
      final lastClosed = await _db.customSelect(
        "SELECT end_date FROM fiscal_years WHERE is_locked = 1 OR status = 'closed' ORDER BY end_date DESC LIMIT 1;",
      ).getSingleOrNull();
      final endIso = lastClosed?.readNullable<String>('end_date');
      if (endIso != null && endIso.length >= 10) {
        final parts = endIso.substring(0, 10).split('-');
        if (parts.length == 3) {
          unclosedFrom = DateTime(
            int.parse(parts[0]),
            int.parse(parts[1]),
            int.parse(parts[2]),
            23,
            59,
            59,
          ).add(const Duration(seconds: 1));
        }
      }
    } catch (_) {}

    final income = unclosedFrom != null
        ? await buildIncomeStatement(from: unclosedFrom, to: DateTime(2100, 12, 31, 23, 59, 59))
        : await buildIncomeStatement();

    final totalAssets = double.parse(
      (cash + walletsTotal + invVal + customerReceivables + assetsVal).toStringAsFixed(2),
    );
    final totalLiab = double.parse((supplierPayables + customerCredits).toStringAsFixed(2));
    final totalEquity = double.parse((ownerCap + income.netProfit).toStringAsFixed(2));

    return BalanceSheetSnapshot(
      cashInDrawer: double.parse(cash.toStringAsFixed(2)),
      walletsTotal: walletsTotal,
      walletBreakdown: wallets,
      inventoryCostValue: double.parse(invVal.toStringAsFixed(2)),
      customerReceivables: double.parse(customerReceivables.toStringAsFixed(2)),
      fixedAssetsValue: double.parse(assetsVal.toStringAsFixed(2)),
      totalAssets: totalAssets,
      supplierPayables: double.parse(supplierPayables.toStringAsFixed(2)),
      customerCredits: double.parse(customerCredits.toStringAsFixed(2)),
      totalLiabilities: totalLiab,
      ownerCapital: double.parse(ownerCap.toStringAsFixed(2)),
      currentNetProfit: income.netProfit,
      totalEquity: totalEquity,
    );
  }

  DateTime _parseDocDate(String raw, DateTime fallback) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return fallback;
    final parsed = DateTime.tryParse(cleaned);
    if (parsed != null) return parsed;
    try {
      return DateFormat('yyyy-MM-dd').parse(cleaned.substring(0, 10));
    } catch (_) {
      return fallback;
    }
  }
}
