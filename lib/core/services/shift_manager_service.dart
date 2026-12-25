// خدمة إدارة الورديات واليوميات وبداية ونهاية اليوم المحاسبي - PharmaOS
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:drift/drift.dart' as drift;

import '../di/service_locator.dart';
import '../database/app_database.dart';
import '../errors/app_exceptions.dart';
import '../security/password_hasher.dart';
import '../security/role_guard.dart';
import 'cloud_sync_service.dart';
import 'app_refresh_bus.dart';
import 'multi_destination_backup_service.dart';

class ShiftEmployeeAttendance {
  final int workerId;
  final String workerName;
  final String role;
  final bool isPresent;
  final String? note;

  const ShiftEmployeeAttendance({
    required this.workerId,
    required this.workerName,
    this.role = 'صيدلي',
    this.isPresent = true,
    this.note,
  });

  Map<String, dynamic> toJson() => {
        'worker_id': workerId,
        'worker_name': workerName,
        'role': role,
        'is_present': isPresent,
        'note': note,
      };

  factory ShiftEmployeeAttendance.fromJson(Map<String, dynamic> j) => ShiftEmployeeAttendance(
        workerId: j['worker_id'] as int? ?? 0,
        workerName: j['worker_name'] as String? ?? '',
        role: j['role'] as String? ?? 'صيدلي',
        isPresent: j['is_present'] as bool? ?? true,
        note: j['note'] as String?,
      );
}

class ActiveShiftModel {
  final String id;
  final int shiftNumber;
  final DateTime startTime;
  final String cashierName;
  final double expectedOpeningCash;
  final double countedOpeningCash;
  final double openingVariance;
  final String openingVarianceReason;
  final List<ShiftEmployeeAttendance> attendees;
  final String? notes;
  final bool isClosed;
  final DateTime? closedAt;

  const ActiveShiftModel({
    required this.id,
    required this.shiftNumber,
    required this.startTime,
    required this.cashierName,
    required this.expectedOpeningCash,
    required this.countedOpeningCash,
    required this.openingVariance,
    this.openingVarianceReason = '',
    required this.attendees,
    this.notes,
    this.isClosed = false,
    this.closedAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'shift_number': shiftNumber,
        'start_time': startTime.toIso8601String(),
        'cashier_name': cashierName,
        'expected_opening_cash': expectedOpeningCash,
        'counted_opening_cash': countedOpeningCash,
        'opening_variance': openingVariance,
        'opening_variance_reason': openingVarianceReason,
        'attendees': attendees.map((a) => a.toJson()).toList(),
        'notes': notes,
        'is_closed': isClosed,
        'closed_at': closedAt?.toIso8601String(),
      };

  factory ActiveShiftModel.fromJson(Map<String, dynamic> j) => ActiveShiftModel(
        id: j['id'] as String? ?? 'shift-1',
        shiftNumber: j['shift_number'] as int? ?? 1,
        startTime: DateTime.tryParse(j['start_time']?.toString() ?? '') ?? DateTime.now(),
        cashierName: j['cashier_name'] as String? ?? 'الكاشير المناوب',
        expectedOpeningCash: (j['expected_opening_cash'] as num?)?.toDouble() ?? 0.0,
        countedOpeningCash: (j['counted_opening_cash'] as num?)?.toDouble() ?? 0.0,
        openingVariance: (j['opening_variance'] as num?)?.toDouble() ?? 0.0,
        openingVarianceReason: j['opening_variance_reason'] as String? ?? '',
        attendees: (j['attendees'] as List?)
                ?.map((e) => ShiftEmployeeAttendance.fromJson(e as Map<String, dynamic>))
                .toList() ??
            [],
        notes: j['notes'] as String?,
        isClosed: j['is_closed'] as bool? ?? false,
        closedAt: j['closed_at'] != null ? DateTime.tryParse(j['closed_at'].toString()) : null,
      );
}

class TopSellingItemInfo {
  final int medicineId;
  final String name;
  final int quantity;
  final double totalRevenue;

  const TopSellingItemInfo({
    required this.medicineId,
    required this.name,
    required this.quantity,
    required this.totalRevenue,
  });

  String get medicineName => name;
  int get quantitySold => quantity;
}

class LiveShiftStats {
  final DateTime shiftStart;
  final DateTime now;
  final int totalSalesCount;
  final double totalSalesAmount;
  final double totalCashSales;
  final double cardWalletSalesAmount;
  final double creditSalesAmount;
  final double totalReturnsAmount;
  final double cashReturnsAmount;
  final double cashCustomerPayments;
  final double cashVendorReturns;
  final double cashPurchasesAmount;
  final double totalExpensesAmount;
  final double totalVendorPaymentsAmount;
  final double openingCash;
  final double expectedCashInDrawer;
  final List<TopSellingItemInfo> topSellingItems;

  const LiveShiftStats({
    required this.shiftStart,
    required this.now,
    required this.totalSalesCount,
    required this.totalSalesAmount,
    required this.totalCashSales,
    required this.cardWalletSalesAmount,
    required this.creditSalesAmount,
    required this.totalReturnsAmount,
    this.cashReturnsAmount = 0.0,
    this.cashCustomerPayments = 0.0,
    this.cashVendorReturns = 0.0,
    this.cashPurchasesAmount = 0.0,
    required this.totalExpensesAmount,
    required this.totalVendorPaymentsAmount,
    required this.openingCash,
    required this.expectedCashInDrawer,
    required this.topSellingItems,
  });

  int get salesCount => totalSalesCount;
  double get cashSalesAmount => totalCashSales;
}

class ShiftOpeningPreview {
  final double previousClosingCash;
  final DateTime? previousClosingTime;
  final double previousClosingSales;
  final double previousClosingProfit;
  final double cashSalesSinceClosing;
  final double cashInOtherSinceClosing;
  final double cashOutSinceClosing;
  final double ownerInjections;
  final double expectedCashInDrawer;
  final String defaultCashierName;

  const ShiftOpeningPreview({
    required this.previousClosingCash,
    this.previousClosingTime,
    required this.previousClosingSales,
    required this.previousClosingProfit,
    required this.cashSalesSinceClosing,
    required this.cashInOtherSinceClosing,
    required this.cashOutSinceClosing,
    required this.ownerInjections,
    required this.expectedCashInDrawer,
    required this.defaultCashierName,
  });
}

class ShiftClosingResult {
  final double actualCountedCash;
  final double expectedCash;
  final double variance;
  final double shortageAmount;
  final double surplusAmount;
  final String? varianceReason;
  final bool expenseVoucherCreated;

  const ShiftClosingResult({
    required this.actualCountedCash,
    required this.expectedCash,
    required this.variance,
    required this.shortageAmount,
    required this.surplusAmount,
    this.varianceReason,
    this.expenseVoucherCreated = false,
  });
}

class ShiftManagerService {
  static const String _prefActiveShiftKey = 'pharmaos_active_shift_v1';
  static const String _prefUnclosedShiftsKey = 'pharmaos_unclosed_shifts_v1';
  static const String _prefShiftSequence = 'pharmaos_shift_sequence_v1';

  static final ValueNotifier<ActiveShiftModel?> activeShiftNotifier = ValueNotifier<ActiveShiftModel?>(null);

  /// هل التاريخان يقعان في نفس اليوم الميلادي؟
  static bool isSameCalendarDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// هل سجل الإغلاق فارغ تماماً (إغلاق عرضي بدون مبيعات ولا مصروفات ولا نقد مرحّل)؟
  static bool isEmptyZeroClosing(DayClosingRow d) =>
      d.cashInDrawer.abs() < 0.01 &&
      d.totalSales.abs() < 0.01 &&
      d.totalReturns.abs() < 0.01 &&
      d.totalExpenses.abs() < 0.01 &&
      d.totalVendorPayments.abs() < 0.01;

  /// جلب آخر إغلاق فعلي ذي معنى (يتجاوز الإغلاقات الصفرية العرضية الناتجة عن إغلاق وإعادة فتح البرنامج)
  static Future<DayClosingRow?> getLastMeaningfulClosing(AppDatabase db) async {
    final recent = await (db.select(db.dayClosings)
          ..orderBy([(d) => drift.OrderingTerm.desc(d.id)])
          ..limit(25))
        .get();
    if (recent.isEmpty) return null;
    return recent.where((d) => !isEmptyZeroClosing(d)).firstOrNull ?? recent.first;
  }

  /// استرجاع الوردية النشطة من الذاكرة أو التخزين
  static Future<ActiveShiftModel?> getActiveShift() async {
    if (activeShiftNotifier.value != null && !activeShiftNotifier.value!.isClosed) {
      return activeShiftNotifier.value;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefActiveShiftKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final shift = ActiveShiftModel.fromJson(jsonDecode(raw));
        if (!shift.isClosed) {
          activeShiftNotifier.value = shift;
          return shift;
        }
      } catch (e) {
        debugPrint('Error decoding active shift: $e');
      }
    }
    return null;
  }

  /// معالجة تلقائية ذكية للوردية المفتوحة في نفس اليوم:
  /// - إن وُجدت وردية مفتوحة من نفس اليوم: تُستأنف فوراً بدون إزعاج المستخدم بنافذة «بدء يوم جديد»
  /// - إن كانت الوردية المفتوحة بـ 0 ر.ي بسبب إغلاق عرضي سابق بينما يوجد نقد فعلي بالدرج قبلها، يتم إصلاح عهدتها تلقائياً
  /// - إن وُجدت وردية غير مغلقة من نفس اليوم ضمن قائمة المعلقة، تُستأنف تلقائياً
  static Future<ActiveShiftModel?> getOrAutoResumeTodayShift() async {
    final now = DateTime.now();
    final active = await getActiveShift();
    if (active != null && isSameCalendarDay(active.startTime, now)) {
      return await _autoHealZeroOpeningCashIfNeeded(active);
    }

    if (active == null) {
      final unclosed = await getUnclosedShifts();
      final todayUnclosed = unclosed.where((s) => isSameCalendarDay(s.startTime, now)).firstOrNull;
      if (todayUnclosed != null) {
        final resumed = await resumeShift(todayUnclosed.id);
        if (resumed != null) {
          return await _autoHealZeroOpeningCashIfNeeded(resumed);
        }
      }
    }

    return null;
  }

  /// إصلاح تلقائي لعهدة الافتتاح إن كانت مسجلة بصفر دون فارق مبرر بينما يوجد نقد فعلي مرحّل بالدرج قبل بدء الوردية
  static Future<ActiveShiftModel> _autoHealZeroOpeningCashIfNeeded(ActiveShiftModel shift) async {
    if (shift.countedOpeningCash.abs() >= 0.01 || shift.openingVariance.abs() >= 0.01) {
      return shift;
    }
    try {
      final db = sl<AppDatabase>();
      final carriedBefore = await computeNetLedgerCash(
        db,
        until: shift.startTime,
        exclusiveUntil: true,
      );
      if (carriedBefore <= 0.01) return shift;

      final rounded = double.parse(carriedBefore.toStringAsFixed(2));
      final healed = ActiveShiftModel(
        id: shift.id,
        shiftNumber: shift.shiftNumber,
        startTime: shift.startTime,
        cashierName: shift.cashierName,
        expectedOpeningCash: rounded,
        countedOpeningCash: rounded,
        openingVariance: 0.0,
        openingVarianceReason: shift.openingVarianceReason,
        attendees: shift.attendees,
        notes: shift.notes,
        isClosed: shift.isClosed,
        closedAt: shift.closedAt,
      );

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefActiveShiftKey, jsonEncode(healed.toJson()));
      final unclosed = await getUnclosedShifts();
      final idx = unclosed.indexWhere((s) => s.id == healed.id);
      if (idx >= 0) {
        unclosed[idx] = healed;
        await prefs.setStringList(
          _prefUnclosedShiftsKey,
          unclosed.map((s) => jsonEncode(s.toJson())).toList(),
        );
      }
      activeShiftNotifier.value = healed;
      return healed;
    } catch (_) {
      return shift;
    }
  }

  /// جلب قائمة الورديات غير المكتملة السابقة لاستئنافها
  static Future<List<ActiveShiftModel>> getUnclosedShifts() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_prefUnclosedShiftsKey) ?? [];
    final List<ActiveShiftModel> list = [];
    for (final str in rawList) {
      try {
        final s = ActiveShiftModel.fromJson(jsonDecode(str));
        if (!s.isClosed) {
          list.add(s);
        }
      } catch (_) {}
    }
    return list;
  }

  static bool _isCashMethod(String? method) {
    if (method == null) return true;
    final m = method.trim().toLowerCase();
    return m.isEmpty || m == 'نقدي' || m == 'نقد' || m == 'cash';
  }

  /// حساب إجمالي تغذيات الصندوق النقدية المقدمة من المدير (OwnerCapitalInjection) ضمن الفترة
  static Future<double> _sumOwnerCapitalInjections(
    AppDatabase db, {
    DateTime? since,
    DateTime? until,
  }) async {
    try {
      final entries = await (db.select(db.journalEntries)
            ..where((j) =>
                j.source.equals('OwnerCapitalInjection') |
                j.source.equals('OwnerCapitalReconciliation') |
                j.source.equals('OpeningBalance')))
          .get();
      if (entries.isEmpty) return 0.0;

      final cashAcc = await (db.select(db.accounts)
            ..where((a) => a.code.equals('1101')))
          .getSingleOrNull();
      if (cashAcc == null) return 0.0;

      final validIds = entries
          .where((e) =>
              (since == null || !e.date.isBefore(since)) &&
              (until == null || !e.date.isAfter(until)))
          .map((e) => e.id)
          .toList();
      if (validIds.isEmpty) return 0.0;

      final lines = await (db.select(db.journalEntryLines)
            ..where((l) =>
                l.journalEntryId.isIn(validIds) &
                l.accountId.equals(cashAcc.id)))
          .get();
      return lines.fold<double>(0.0, (acc, l) => acc + l.debit - l.credit);
    } catch (_) {
      return 0.0;
    }
  }

  /// حساب صافي النقد الحقيقي المتراكم من كافة القيود والحركات الفعلية (Single Source of Truth)
  static Future<double> computeNetLedgerCash(
    AppDatabase db, {
    DateTime? since,
    DateTime? until,
    bool exclusiveSince = false,
    bool exclusiveUntil = false,
    bool includeOpeningVarianceExpenses = true,
  }) async {
    bool inRange(DateTime dt) {
      if (since != null) {
        if (exclusiveSince ? !dt.isAfter(since) : dt.isBefore(since)) return false;
      }
      if (until != null) {
        if (exclusiveUntil ? !dt.isBefore(until) : dt.isAfter(until)) return false;
      }
      return true;
    }

    final sales = await db.select(db.sales).get();
    final cashSales = sales
        .where((s) =>
            s.status != 'cancelled' &&
            s.status != 'void' &&
            inRange(s.createdAt) &&
            _isCashMethod(s.paymentMethod))
        .fold<double>(0.0, (acc, s) => acc + s.totalAmount);

    final custPayments = await db.select(db.customerPayments).get();
    final cashCustPayments = custPayments
        .where((c) => inRange(c.createdAt) && _isCashMethod(c.paymentMethod))
        .fold<double>(0.0, (acc, c) => acc + c.amount);

    final expenses = await db.select(db.expenses).get();
    final totalExpenses = expenses
        .where((e) =>
            inRange(e.createdAt) &&
            _isCashMethod(e.paymentMethod) &&
            (includeOpeningVarianceExpenses || e.category != 'فوارق وتسويات افتتاحية'))
        .fold<double>(0.0, (acc, e) => acc + e.amount);

    final vendorPayments = await db.select(db.vendorPayments).get();
    final cashVendorList = vendorPayments
        .where((v) =>
            inRange(v.createdAt) &&
            v.paymentMethod != 'مرتجع أدوية' &&
            _isCashMethod(v.paymentMethod))
        .toList();
    final totalVendorPayments = cashVendorList.fold<double>(0.0, (acc, v) => acc + v.amount);

    final purchases = await db.select(db.purchases).get();
    final directCashPurchases = purchases
        .where((p) =>
            inRange(p.createdAt) &&
            !(p.supplierInvoiceRef ?? '').trim().startsWith('توريد ') &&
            p.paidAmount > 0 &&
            _isCashMethod(p.paymentMethod))
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    double totalDirectPurchases = 0.0;
    final remainingVpBySupplier = <int, double>{};
    for (final p in directCashPurchases) {
      remainingVpBySupplier.putIfAbsent(
        p.supplierId,
        () => cashVendorList
            .where((v) => v.supplierId == p.supplierId && !v.createdAt.isBefore(p.createdAt))
            .fold<double>(0.0, (s, v) => s + v.amount),
      );
      final remVp = remainingVpBySupplier[p.supplierId] ?? 0.0;
      final absorbed = remVp < p.paidAmount ? remVp : p.paidAmount;
      remainingVpBySupplier[p.supplierId] = remVp - absorbed;
      totalDirectPurchases += (p.paidAmount - absorbed);
    }

    final returns = await db.select(db.returns).get();
    final totalCashSaleReturns = returns
        .where((r) =>
            r.saleId != null &&
            inRange(r.createdAt) &&
            (r.settlementMethod == 'refund' || r.settlementMethod == 'نقدي') &&
            _isCashMethod(r.paymentMethod))
        .fold<double>(0.0, (acc, r) => acc + r.totalAmount);

    final totalCashVendorReturns = returns
        .where((r) =>
            r.purchaseId != null &&
            inRange(r.createdAt) &&
            r.settlementMethod == 'refund' &&
            _isCashMethod(r.paymentMethod))
        .fold<double>(0.0, (acc, r) => acc + r.totalAmount);

    final prRows = await db.select(db.purchaseReturns).get();
    final totalCashLegacyVendorReturns = prRows
        .where((pr) => inRange(pr.createdAt) && _isCashMethod(pr.paymentMethod))
        .fold<double>(0.0, (acc, pr) => acc + pr.totalAmount);

    final ownerInjections = await _sumOwnerCapitalInjections(
      db,
      since: since,
      until: until,
    );

    final net = ownerInjections +
        cashSales +
        cashCustPayments +
        totalCashVendorReturns +
        totalCashLegacyVendorReturns -
        totalExpenses -
        totalVendorPayments -
        totalDirectPurchases -
        totalCashSaleReturns;
    return net > 0 ? double.parse(net.toStringAsFixed(2)) : 0.0;
  }

  /// جلب ملخص تفصيلي حقيقي لافتتاح اليومية (آخر إغلاق فعلي + نقد الدرج المرحّل + الحركات النقدية اللاحقة + اسم الكاشير الحقيقي)
  static Future<ShiftOpeningPreview> getOpeningPreview({String? loggedInUserName}) async {
    try {
      final db = sl<AppDatabase>();
      // الترتيب بـ id DESC وتجاوز الإغلاقات الصفرية العرضية يضمن عدم ضياع نقد الدرج الفعلي أبداً
      final lastClosing = await getLastMeaningfulClosing(db);

      final now = DateTime.now();
      DateTime? since = lastClosing?.createdAt;
      if (since != null && since.isAfter(now.add(const Duration(minutes: 2)))) {
        since = DateTime(now.year, now.month, now.day);
      }
      double baseCash = lastClosing?.cashInDrawer ?? 0.0;

      // الحركات التي حدثت بعد وقت آخر إغلاق فقط (strictly after) لمنع تكرار حساب حركات أُغلقت بالفعل ضمن baseCash
      bool inWindow(DateTime dt) => since == null || dt.isAfter(since);

      final sales = await db.select(db.sales).get();
      final cashSales = sales
          .where((s) =>
              s.status != 'cancelled' &&
              s.status != 'void' &&
              inWindow(s.createdAt) &&
              _isCashMethod(s.paymentMethod))
          .fold<double>(0.0, (acc, s) => acc + s.totalAmount);

      final custPayments = await db.select(db.customerPayments).get();
      final cashCustPayments = custPayments
          .where((c) => inWindow(c.createdAt) && _isCashMethod(c.paymentMethod))
          .fold<double>(0.0, (acc, c) => acc + c.amount);

      final expenses = await db.select(db.expenses).get();
      final totalExpenses = expenses
          .where((e) =>
              inWindow(e.createdAt) &&
              _isCashMethod(e.paymentMethod) &&
              e.category != 'فوارق وتسويات افتتاحية')
          .fold<double>(0.0, (acc, e) => acc + e.amount);

      final vendorPayments = await db.select(db.vendorPayments).get();
      final cashVendorList = vendorPayments
          .where((v) =>
              inWindow(v.createdAt) &&
              v.paymentMethod != 'مرتجع أدوية' &&
              _isCashMethod(v.paymentMethod))
          .toList();
      final totalVendorPayments = cashVendorList.fold<double>(0.0, (acc, v) => acc + v.amount);

      final purchases = await db.select(db.purchases).get();
      final directCashPurchases = purchases
          .where((p) =>
              inWindow(p.createdAt) &&
              !(p.supplierInvoiceRef ?? '').trim().startsWith('توريد ') &&
              p.paidAmount > 0 &&
              _isCashMethod(p.paymentMethod))
          .toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

      double totalDirectPurchases = 0.0;
      final remainingVpBySupplier = <int, double>{};
      for (final p in directCashPurchases) {
        remainingVpBySupplier.putIfAbsent(
          p.supplierId,
          () => cashVendorList
              .where((v) => v.supplierId == p.supplierId && !v.createdAt.isBefore(p.createdAt))
              .fold<double>(0.0, (s, v) => s + v.amount),
        );
        final remVp = remainingVpBySupplier[p.supplierId] ?? 0.0;
        final absorbed = remVp < p.paidAmount ? remVp : p.paidAmount;
        remainingVpBySupplier[p.supplierId] = remVp - absorbed;
        totalDirectPurchases += (p.paidAmount - absorbed);
      }

      final returns = await db.select(db.returns).get();
      final totalCashSaleReturns = returns
          .where((r) =>
              r.saleId != null &&
              inWindow(r.createdAt) &&
              (r.settlementMethod == 'refund' || r.settlementMethod == 'نقدي') &&
              _isCashMethod(r.paymentMethod))
          .fold<double>(0.0, (acc, r) => acc + r.totalAmount);

      final totalCashVendorReturns = returns
          .where((r) =>
              r.purchaseId != null &&
              inWindow(r.createdAt) &&
              r.settlementMethod == 'refund' &&
              _isCashMethod(r.paymentMethod))
          .fold<double>(0.0, (acc, r) => acc + r.totalAmount);

      final prRows = await db.select(db.purchaseReturns).get();
      final totalCashLegacyVendorReturns = prRows
          .where((pr) => inWindow(pr.createdAt) && _isCashMethod(pr.paymentMethod))
          .fold<double>(0.0, (acc, pr) => acc + pr.totalAmount);

      final ownerInjections = await _sumOwnerCapitalInjections(db, since: since);

      final otherCashIn = cashCustPayments + totalCashVendorReturns + totalCashLegacyVendorReturns;
      final totalCashOut = totalExpenses + totalVendorPayments + totalDirectPurchases + totalCashSaleReturns;
      double netDrawer = baseCash + ownerInjections + cashSales + otherCashIn - totalCashOut;

      // حماية محاسبية إضافية: إن كان آخر إغلاق صفرياً بينما يوجد نقد حقيقي في دفتر الصندوق لم يُسحب، نعرض النقد الفعلي
      if (netDrawer < 0.01) {
        final cumulativeCash = await computeNetLedgerCash(db);
        if (cumulativeCash > 0.01) {
          netDrawer = cumulativeCash;
          if (baseCash < 0.01) {
            baseCash = cumulativeCash;
          }
        }
      }

      String cashierName = (loggedInUserName ?? '').trim();
      if (cashierName.isEmpty) {
        final users = await (db.select(db.users)..where((u) => u.isActive.equals(true))..limit(1)).get();
        cashierName = users.isNotEmpty ? users.first.fullName : 'مدير الصيدلية';
      }

      return ShiftOpeningPreview(
        previousClosingCash: baseCash,
        previousClosingTime: lastClosing?.createdAt,
        previousClosingSales: lastClosing?.totalSales ?? 0.0,
        previousClosingProfit: lastClosing?.netProfit ?? 0.0,
        cashSalesSinceClosing: cashSales,
        cashInOtherSinceClosing: otherCashIn,
        cashOutSinceClosing: totalCashOut,
        ownerInjections: ownerInjections,
        expectedCashInDrawer: netDrawer > 0 ? double.parse(netDrawer.toStringAsFixed(2)) : 0.0,
        defaultCashierName: cashierName,
      );
    } catch (e) {
      debugPrint('Error building shift opening preview: $e');
      return ShiftOpeningPreview(
        previousClosingCash: 0.0,
        previousClosingSales: 0.0,
        previousClosingProfit: 0.0,
        cashSalesSinceClosing: 0.0,
        cashInOtherSinceClosing: 0.0,
        cashOutSinceClosing: 0.0,
        ownerInjections: 0.0,
        expectedCashInDrawer: 0.0,
        defaultCashierName: loggedInUserName?.trim().isNotEmpty == true ? loggedInUserName!.trim() : 'مدير الصيدلية',
      );
    }
  }

  /// حساب الرصيد المتوقع حالياً في الصندوق/الدرج (استناداً لآخر إغلاق مسجل بـ id DESC + الحركات النقدية الفعلية بعده)
  static Future<double> calculateSystemDrawerBalance() async {
    final preview = await getOpeningPreview();
    return preview.expectedCashInDrawer;
  }

  /// جلب قائمة الموظفين النشطين لتحديد الحضور
  static Future<List<ShiftEmployeeAttendance>> getAvailableWorkers() async {
    try {
      final db = sl<AppDatabase>();
      final workers = await (db.select(db.workers)..where((w) => w.isActive.equals(true))).get();
      if (workers.isEmpty) {
        final users = await (db.select(db.users)..where((u) => u.isActive.equals(true))).get();
        if (users.isNotEmpty) {
          return users
              .map((u) => ShiftEmployeeAttendance(
                    workerId: u.id,
                    workerName: u.fullName,
                    role: u.role == 'owner' ? 'مدير الصيدلية' : (u.role == 'pharmacist' ? 'صيدلي' : 'كاشير'),
                    isPresent: true,
                  ))
              .toList();
        }
        return [
          const ShiftEmployeeAttendance(workerId: 1, workerName: 'مدير الصيدلية', role: 'صيدلي مسؤول', isPresent: true),
        ];
      }
      return workers
          .map((w) => ShiftEmployeeAttendance(
                workerId: w.id,
                workerName: w.name,
                role: w.jobTitle ?? 'صيدلي',
                isPresent: true,
              ))
          .toList();
    } catch (_) {
      return [
        const ShiftEmployeeAttendance(workerId: 1, workerName: 'الصيدلي العام', role: 'صيدلي مسؤول', isPresent: true),
      ];
    }
  }

  /// بدء يوم ووردية جديدة وتوثيق رصيد الافتتاح وحضور الموظفين
  static Future<ActiveShiftModel> startNewShift({
    required double expectedOpeningCash,
    required double countedOpeningCash,
    required String cashierName,
    List<ShiftEmployeeAttendance> attendees = const [],
    String? openingVarianceReason,
    String? notes,
    DateTime? customStartTime,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final seq = (prefs.getInt(_prefShiftSequence) ?? 0) + 1;
    await prefs.setInt(_prefShiftSequence, seq);

    final startTime = customStartTime ?? DateTime.now();
    final variance = countedOpeningCash - expectedOpeningCash;

    final shift = ActiveShiftModel(
      id: 'shift-${DateTime.now().millisecondsSinceEpoch}',
      shiftNumber: seq,
      startTime: startTime,
      cashierName: cashierName.trim().isNotEmpty ? cashierName.trim() : 'الكاشير المناوب',
      expectedOpeningCash: expectedOpeningCash,
      countedOpeningCash: countedOpeningCash,
      openingVariance: variance,
      openingVarianceReason: openingVarianceReason ?? '',
      attendees: attendees,
      notes: notes,
      isClosed: false,
    );

    // 1. حفظ الوردية النشطة
    await prefs.setString(_prefActiveShiftKey, jsonEncode(shift.toJson()));

    // 2. إضافتها لقائمة الورديات غير المغلقة للحماية من فقدان البيانات عند الإغلاق المفاجئ
    final unclosedList = await getUnclosedShifts();
    unclosedList.removeWhere((s) => s.id == shift.id);
    unclosedList.insert(0, shift);
    await prefs.setStringList(
      _prefUnclosedShiftsKey,
      unclosedList.map((s) => jsonEncode(s.toJson())).toList(),
    );

    activeShiftNotifier.value = shift;

    // 3. توثيق حضور الموظفين في جدول worker_attendance
    if (attendees.isNotEmpty) {
      await _recordStaffAttendance(attendees, startTime);
    }

    // 4. إذا كان هناك عجز أو زيادة افتتاحية وتم تبريرها، توثيقها في القيود أو المصروفات
    if (variance.abs() >= 1.0 && openingVarianceReason != null && openingVarianceReason.isNotEmpty) {
      await _recordOpeningVarianceAdjustment(shift);
    }

    CloudSyncService.scheduleSync(reason: 'shift_start_${shift.id}');
    return shift;
  }

  /// تسجيل الحضور لطاقم العمل
  static Future<void> recordStaffAttendance(List<ShiftEmployeeAttendance> workers, {DateTime? date}) async {
    await _recordStaffAttendance(workers, date ?? DateTime.now());
  }

  /// استئناف يومية/وردية غير مكتملة
  static Future<ActiveShiftModel?> resumeShift(String shiftId) async {
    final unclosed = await getUnclosedShifts();
    final match = unclosed.where((s) => s.id == shiftId).firstOrNull;
    if (match != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefActiveShiftKey, jsonEncode(match.toJson()));
      activeShiftNotifier.value = match;
      return match;
    }
    return null;
  }

  /// حساب الإحصاءات الحية اللحظية للوردية الحالية
  static Future<LiveShiftStats> getLiveStats({DateTime? shiftStartOverride}) =>
      calculateLiveShiftStats(shiftStartOverride: shiftStartOverride);

  static Future<LiveShiftStats> calculateLiveShiftStats({
    DateTime? shiftStartOverride,
    double? openingCashOverride,
  }) async {
    ActiveShiftModel? active = activeShiftNotifier.value ?? await getActiveShift();
    if (active != null && shiftStartOverride == null && openingCashOverride == null) {
      active = await _autoHealZeroOpeningCashIfNeeded(active);
    }
    final db = sl<AppDatabase>();

    DayClosingRow? lastClosing;
    if (shiftStartOverride == null && active == null) {
      lastClosing = await getLastMeaningfulClosing(db);
    }

    final start = shiftStartOverride ??
        active?.startTime ??
        lastClosing?.createdAt ??
        DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day, 0, 0);
    final now = DateTime.now().add(const Duration(seconds: 2));

    // 1. المبيعات (تشمل المكتملة والمسترجعة جزئياً/كلياً لأن المرتجع يُحسب منفصلاً، وتستثني الملغاة)
    final sales = await (db.select(db.sales)
          ..where((s) =>
              s.createdAt.isBiggerOrEqualValue(start) &
              s.createdAt.isSmallerOrEqualValue(now) &
              s.status.equals('cancelled').not() &
              s.status.equals('void').not()))
        .get();

    int salesCount = sales.length;
    double totalSales = 0.0;
    double cashSales = 0.0;
    double cardWalletSales = 0.0;
    double creditSales = 0.0;

    for (final s in sales) {
      totalSales += s.totalAmount;
      final method = s.paymentMethod.toLowerCase();
      if (_isCashMethod(method)) {
        cashSales += s.totalAmount;
      } else if (method == 'debt' || method == 'آجل' || method == 'credit') {
        creditSales += s.totalAmount;
      } else {
        cardWalletSales += s.totalAmount;
      }
    }

    // 2. المرتجعات (نُميّز بين إجمالي مرتجعات المبيعات والمسترد نقداً فعلياً من الدرج)
    final allReturns = await (db.select(db.returns)
          ..where((r) => r.createdAt.isBiggerOrEqualValue(start) & r.createdAt.isSmallerOrEqualValue(now)))
        .get();
    final totalReturns = allReturns
        .where((r) => r.saleId != null)
        .fold<double>(0.0, (acc, r) => acc + r.totalAmount);
    final cashSaleReturns = allReturns
        .where((r) =>
            r.saleId != null &&
            (r.settlementMethod == 'refund' || r.settlementMethod == 'نقدي') &&
            _isCashMethod(r.paymentMethod))
        .fold<double>(0.0, (acc, r) => acc + r.totalAmount);
    final cashVendorReturns = allReturns
        .where((r) =>
            r.purchaseId != null &&
            r.settlementMethod == 'refund' &&
            _isCashMethod(r.paymentMethod))
        .fold<double>(0.0, (acc, r) => acc + r.totalAmount);

    final prRows = await (db.select(db.purchaseReturns)
          ..where((pr) => pr.createdAt.isBiggerOrEqualValue(start) & pr.createdAt.isSmallerOrEqualValue(now)))
        .get();
    final cashLegacyVendorReturns = prRows
        .where((pr) => _isCashMethod(pr.paymentMethod))
        .fold<double>(0.0, (acc, pr) => acc + pr.totalAmount);
    final totalCashVendorReturns = cashVendorReturns + cashLegacyVendorReturns;

    // 3. تحصيلات ديون العملاء النقدية في هذه الوردية
    final custPayments = await (db.select(db.customerPayments)
          ..where((c) => c.createdAt.isBiggerOrEqualValue(start) & c.createdAt.isSmallerOrEqualValue(now)))
        .get();
    final cashCustPayments = custPayments
        .where((c) => _isCashMethod(c.paymentMethod))
        .fold<double>(0.0, (acc, c) => acc + c.amount);

    // 4. المصروفات النقدية التشغيلية (باستثناء تسوية عجز الافتتاح التي حُسمت بالفعل من الرصيد المعدود)
    final expenses = await (db.select(db.expenses)
          ..where((e) => e.createdAt.isBiggerOrEqualValue(start) & e.createdAt.isSmallerOrEqualValue(now)))
        .get();
    final totalExpenses = expenses
        .where((e) => e.category != 'فوارق وتسويات افتتاحية' && _isCashMethod(e.paymentMethod))
        .fold<double>(0.0, (acc, e) => acc + e.amount);

    // 5. دفعات الموردين النقدية ومشتريات الفواتير النقدية المباشرة (بدون تكرار)
    final vendorPayments = await (db.select(db.vendorPayments)
          ..where((v) => v.createdAt.isBiggerOrEqualValue(start) & v.createdAt.isSmallerOrEqualValue(now)))
        .get();
    final cashVendorList = vendorPayments
        .where((v) => v.paymentMethod != 'مرتجع أدوية' && _isCashMethod(v.paymentMethod))
        .toList();
    final totalVendorPayments = cashVendorList.fold<double>(0.0, (acc, v) => acc + v.amount);

    final purchases = await (db.select(db.purchases)
          ..where((p) => p.createdAt.isBiggerOrEqualValue(start) & p.createdAt.isSmallerOrEqualValue(now)))
        .get();
    final directCashPurchases = purchases
        .where((p) =>
            !(p.supplierInvoiceRef ?? '').trim().startsWith('توريد ') &&
            p.paidAmount > 0 &&
            _isCashMethod(p.paymentMethod))
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    double totalDirectCashPurchases = 0.0;
    final remainingVpBySupplier = <int, double>{};
    for (final p in directCashPurchases) {
      remainingVpBySupplier.putIfAbsent(
        p.supplierId,
        () => cashVendorList
            .where((v) => v.supplierId == p.supplierId && !v.createdAt.isBefore(p.createdAt))
            .fold<double>(0.0, (s, v) => s + v.amount),
      );
      final remVp = remainingVpBySupplier[p.supplierId] ?? 0.0;
      final absorbed = remVp < p.paidAmount ? remVp : p.paidAmount;
      remainingVpBySupplier[p.supplierId] = remVp - absorbed;
      totalDirectCashPurchases += (p.paidAmount - absorbed);
    }

    // 6. النقد المتوقع في الدرج (شاملاً أي تغذيات صندوق من المدير / جاري المالك)
    final ownerInjections = await _sumOwnerCapitalInjections(db, since: start, until: now);
    final openingCash = openingCashOverride ?? active?.countedOpeningCash ?? lastClosing?.cashInDrawer ?? 0.0;
    final expectedCashInDrawer = openingCash +
        ownerInjections +
        cashSales +
        cashCustPayments +
        totalCashVendorReturns -
        totalExpenses -
        totalVendorPayments -
        totalDirectCashPurchases -
        cashSaleReturns;

    // 7. أكثر الأدوية مبيعاً في هذه الوردية
    final saleIds = sales.map((s) => s.id).toList();
    final List<SaleItemRow> saleItems;
    if (saleIds.isNotEmpty) {
      saleItems = await (db.select(db.saleItems)..where((si) => si.saleId.isIn(saleIds))).get();
    } else {
      saleItems = [];
    }

    final Map<int, _ItemSalesAccumulator> medMap = {};
    for (final item in saleItems) {
      final acc = medMap.putIfAbsent(
        item.medicineId,
        () => _ItemSalesAccumulator(medicineId: item.medicineId, name: '', quantity: 0, revenue: 0.0),
      );
      acc.quantity += item.quantity;
      acc.revenue += item.total;
    }

    // تعبئة أسماء الأدوية
    final List<TopSellingItemInfo> topItems = [];
    final sortedAccs = medMap.values.toList()..sort((a, b) => b.quantity.compareTo(a.quantity));
    final topSublist = sortedAccs.take(6);

    for (final acc in topSublist) {
      final med = await (db.select(db.medicines)..where((m) => m.id.equals(acc.medicineId))).getSingleOrNull();
      topItems.add(TopSellingItemInfo(
        medicineId: acc.medicineId,
        name: med?.nameAr ?? 'دواء #${acc.medicineId}',
        quantity: acc.quantity,
        totalRevenue: acc.revenue,
      ));
    }

    return LiveShiftStats(
      shiftStart: start,
      now: now,
      totalSalesCount: salesCount,
      totalSalesAmount: totalSales,
      totalCashSales: cashSales,
      cardWalletSalesAmount: cardWalletSales,
      creditSalesAmount: creditSales,
      totalReturnsAmount: totalReturns,
      cashReturnsAmount: cashSaleReturns,
      cashCustomerPayments: cashCustPayments,
      cashVendorReturns: totalCashVendorReturns,
      cashPurchasesAmount: totalDirectCashPurchases,
      totalExpensesAmount: totalExpenses,
      totalVendorPaymentsAmount: totalVendorPayments,
      openingCash: openingCash,
      expectedCashInDrawer: expectedCashInDrawer > 0 ? expectedCashInDrawer : 0.0,
      topSellingItems: topItems,
    );
  }

  /// إحصاءات اليوم بالكامل (من 00:00 اليوم حتى الآن + النقد المرحّل من الأيام السابقة)
  /// تضمن تطابق 100% بين «مبيعات اليوم» و«درج الصيدلية» دون أي تضارب عند فتح أكثر من وردية بنفس اليوم
  static Future<LiveShiftStats> calculateTodayFullStats() async {
    final db = sl<AppDatabase>();
    final now = DateTime.now();
    final startOfToday = DateTime(now.year, now.month, now.day);

    // النقد المرحّل من قبل بداية اليوم (قبل الساعة 00:00 اليوم)
    double carriedBeforeToday = await computeNetLedgerCash(
      db,
      until: startOfToday,
      exclusiveUntil: true,
    );

    // إذا كان هناك إغلاق حقيقي من قبل اليوم برصيد أعلى/محدد أو عهدة افتتاحية أضيفت يدوياً عند بداية اليوم
    final prevDayClosings = await (db.select(db.dayClosings)
          ..where((d) => d.createdAt.isSmallerThanValue(startOfToday))
          ..orderBy([(d) => drift.OrderingTerm.desc(d.id)])
          ..limit(10))
        .get();
    final prevMeaningful = prevDayClosings.where((d) => !isEmptyZeroClosing(d)).firstOrNull;
    if (prevMeaningful != null && prevMeaningful.cashInDrawer > carriedBeforeToday) {
      carriedBeforeToday = prevMeaningful.cashInDrawer;
    }

    return calculateLiveShiftStats(
      shiftStartOverride: startOfToday,
      openingCashOverride: carriedBeforeToday,
    );
  }

  /// إتمام إغلاق الوردية واليومية وحفظ التقرير
  static Future<ShiftClosingResult> closeActiveShift({
    required double countedClosingCash,
    required double expectedClosingCash,
    String? varianceReason,
    bool createExpenseVoucherForDeficit = false,
  }) async {
    final actualCountedCash = countedClosingCash;
    final expectedCash = expectedClosingCash;
    final active = activeShiftNotifier.value ?? await getActiveShift();
    final variance = actualCountedCash - expectedCash;
    final shortageAmount = variance < -0.01 ? variance.abs() : 0.0;
    final surplusAmount = variance > 0.01 ? variance : 0.0;
    bool voucherCreated = false;

    final db = sl<AppDatabase>();

    // 1. إذا كان هناك عجز مالي ناتج عن مسحوبات منسية وتم اختيار تسجيلها، ننشئ سند صرف مصروف فوري
    if (shortageAmount > 0.5 && createExpenseVoucherForDeficit) {
      await db.into(db.expenses).insert(
        ExpensesCompanion.insert(
          category: 'تسوية عجز وردية',
          amount: shortageAmount,
          notes: drift.Value('تسوية عجز إغلاق وردية #${active?.shiftNumber ?? 1} - ${varianceReason ?? "مسحوبات غير مقيدة"}'),
        ),
      );
      voucherCreated = true;
    }

    // 2. حفظ سجل الإغلاق في جدول DayClosings بتكلفة حقيقية من الدفعات وصافي ربح حقيقي
    final stats = await calculateLiveShiftStats();
    final soldCogsRow = await db.customSelect(
      'SELECT IFNULL(SUM(si.quantity * IFNULL(b.purchase_price, IFNULL(m.purchase_price, 0))), 0) AS cogs '
      'FROM sale_items si '
      'JOIN sales s ON s.id = si.sale_id '
      'LEFT JOIN batches b ON b.id = si.batch_id '
      'LEFT JOIN medicines m ON m.id = si.medicine_id '
      'WHERE s.status NOT IN (\'cancelled\', \'void\') AND s.created_at BETWEEN ? AND ?',
      variables: [drift.Variable.withDateTime(stats.shiftStart), drift.Variable.withDateTime(stats.now)],
      readsFrom: {db.saleItems, db.sales, db.batches, db.medicines},
    ).getSingle();
    final retCogsRow = await db.customSelect(
      'SELECT IFNULL(SUM(ri.quantity * IFNULL(b.purchase_price, IFNULL(m.purchase_price, 0))), 0) AS ret_cogs '
      'FROM return_items ri '
      'JOIN returns r ON r.id = ri.return_id '
      'LEFT JOIN sale_items si ON si.id = ri.original_sale_item_id '
      'LEFT JOIN batches b ON b.id = si.batch_id '
      'LEFT JOIN medicines m ON m.id = ri.medicine_id '
      'WHERE r.sale_id IS NOT NULL AND r.created_at BETWEEN ? AND ?',
      variables: [drift.Variable.withDateTime(stats.shiftStart), drift.Variable.withDateTime(stats.now)],
      readsFrom: {db.returnItems, db.returns, db.saleItems, db.batches, db.medicines},
    ).getSingle();
    final realCogs = (soldCogsRow.read<double>('cogs') - retCogsRow.read<double>('ret_cogs')).clamp(0.0, double.infinity);
    final realNetSales = stats.totalSalesAmount - stats.totalReturnsAmount;
    final realNetProfit = realNetSales - realCogs - stats.totalExpensesAmount;

    await db.into(db.dayClosings).insert(
      DayClosingsCompanion.insert(
        date: DateTime.now(),
        periodStart: stats.shiftStart,
        totalSales: stats.totalSalesAmount,
        totalReturns: stats.totalReturnsAmount,
        totalExpenses: stats.totalExpensesAmount,
        totalVendorPayments: stats.totalVendorPaymentsAmount,
        costOfGoodsSold: realCogs,
        netProfit: realNetProfit,
        cashInDrawer: actualCountedCash,
        createdAt: drift.Value(DateTime.now()),
      ),
    );
    AppRefreshBus.notify('shift_close');

    // 3. إزالة الوردية من الورديات المفتوحة
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefActiveShiftKey);

    if (active != null) {
      final unclosed = await getUnclosedShifts();
      unclosed.removeWhere((s) => s.id == active.id);
      await prefs.setStringList(
        _prefUnclosedShiftsKey,
        unclosed.map((s) => jsonEncode(s.toJson())).toList(),
      );
    }

    activeShiftNotifier.value = null;
    CloudSyncService.scheduleSync(reason: 'shift_close');

    // رفع نسخة احتياطية شاملة ومضغوطة تلقائياً إلى Supabase عند إغلاق الوردية/اليومية
    // (أو حفظها أوفلاين لرفعها تلقائياً فور عودة الإنترنت حتى والنظام مغلق)
    Future.microtask(() async {
      try {
        await MultiDestinationBackupService.performFullBackup(
          triggerReason: 'إغلاق اليومية والوردية التلقائي',
          isSilent: true,
        );
      } catch (_) {}
    });

    return ShiftClosingResult(
      actualCountedCash: actualCountedCash,
      expectedCash: expectedCash,
      variance: variance,
      shortageAmount: shortageAmount,
      surplusAmount: surplusAmount,
      varianceReason: varianceReason,
      expenseVoucherCreated: voucherCreated,
    );
  }

  static Future<void> _recordStaffAttendance(List<ShiftEmployeeAttendance> attendees, DateTime date) async {
    try {
      final db = sl<AppDatabase>();
      for (final att in attendees) {
        await db.into(db.workerAttendance).insert(
          WorkerAttendanceCompanion.insert(
            workerId: att.workerId,
            attendanceDate: date,
            isAttended: drift.Value(att.isPresent),
          ),
        );
      }
    } catch (e) {
      debugPrint('Error recording attendance: $e');
    }
  }

  /// تصفير درج الصيدلية وتوريد النقدية للخزنة الرئيسية (للمدير شخصياً فقط — بدون مساس بالمبيعات أو صافي الأرباح!)
  /// - قفل برمجي صارم: يرفض أي مستخدم غير المدير (owner/admin) ما لم يتم التحقق الصارم من كلمة مرور مدير فعّال في قاعدة البيانات.
  /// - توثيق إلزامي في audit_logs (اسم المدير الموافق، المبلغ، الوقت، والوردية).
  static Future<({
    double previousBalance,
    double withdrawnAmount,
    double newBalance,
    String approvedByAdminName,
    int approvedByAdminId,
    String? shiftId,
  })> zeroCashDrawer({
    required int actingUserId,
    required String actingUserName,
    AppRole? actingRole,
    String? approvingAdminPassword,
    bool verifiedRemoteOwner = false,
    String reason = 'توريد النقدية للخزنة الرئيسية (تصفير الدرج)',
  }) async {
    final db = sl<AppDatabase>();

    // 1) القفل البرمجي الصارم في طبقة الخدمة (RoleGuard + التحقق من قاعدة البيانات)
    int approvedByAdminId = actingUserId;
    String approvedByAdminName = actingUserName;
    bool viaAdminPasswordOverride = false;

    if (verifiedRemoteOwner) {
      final owners = await (db.select(db.users)..where((u) => u.isActive.equals(true))).get();
      final activeAdmin = owners.where((u) => RoleGuard.isAdminRoleName(u.role)).firstOrNull;
      if (activeAdmin != null) {
        approvedByAdminId = activeAdmin.id;
        approvedByAdminName = '${activeAdmin.fullName} (تطبيق المدير)';
      }
    } else {
      final actingUser = actingUserId > 0
          ? await (db.select(db.users)..where((u) => u.id.equals(actingUserId))).getSingleOrNull()
          : null;
      final isDirectAuthorizedAdmin =
          (actingRole == null || RoleGuard.isAdminRole(actingRole)) &&
          actingUser != null &&
          actingUser.isActive &&
          RoleGuard.isAdminRoleName(actingUser.role);

      if (isDirectAuthorizedAdmin) {
        approvedByAdminId = actingUser.id;
        approvedByAdminName = actingUser.fullName;
      } else {
        // غير مدير -> يشترط إدخال كلمة مرور مدير فعّال شخصياً
        final rawPwd = (approvingAdminPassword ?? '').trim();
        if (rawPwd.isEmpty) {
          throw const AppException(
            'مرفوض أمنياً: تصفير درج الصيدلية وتوريد النقدية محصور بالمدير شخصياً فقط (Owner/Admin). '
            'يرجى تأكيد كلمة مرور المدير لإتمام العملية.',
          );
        }
        final activeUsers = await (db.select(db.users)..where((u) => u.isActive.equals(true))).get();
        final admins = activeUsers.where((u) => RoleGuard.isAdminRoleName(u.role)).toList();
        UserRow? matchedAdmin;
        for (final adm in admins) {
          if (PasswordHasher.verify(rawPwd, adm.passwordHash)) {
            matchedAdmin = adm;
            break;
          }
        }
        if (matchedAdmin == null) {
          throw const AppException(
            'مرفوض أمنياً: كلمة مرور المدير غير صحيحة! لا يمكن تصفير درج الصيدلية بدون موافقة المدير شخصياً.',
          );
        }
        approvedByAdminId = matchedAdmin.id;
        approvedByAdminName = matchedAdmin.fullName;
        viaAdminPasswordOverride = true;
      }
    }

    final todayStats = await calculateTodayFullStats();
    final active = activeShiftNotifier.value ?? await getActiveShift();
    final todayBal = double.parse(todayStats.expectedCashInDrawer.toStringAsFixed(2));
    final shiftBal = active != null
        ? double.parse((await getLiveStats()).expectedCashInDrawer.toStringAsFixed(2))
        : todayBal;
    final hasAnyPositive = todayBal > 0.01 || (active != null && shiftBal > 0.01);

    if (!hasAnyPositive && todayBal.abs() < 0.01) {
      return (
        previousBalance: 0.0,
        withdrawnAmount: 0.0,
        newBalance: 0.0,
        approvedByAdminName: approvedByAdminName,
        approvedByAdminId: approvedByAdminId,
        shiftId: active?.id,
      );
    }

    final validAuditUserId = await db.resolveValidUserId(approvedByAdminId);
    final now = DateTime.now();
    // المبلغ المسحوب من الدفتر الفعلي لليوم هو todayBal (مطابق 100% لدفتر اليومية بدون أي مضاعفة مع العهدة)
    final withdrawnForLedger = todayBal > 0.01 ? todayBal : 0.0;
    final reportedBal = todayBal > 0.01 ? todayBal : (active != null ? shiftBal : todayBal);

    await db.transaction(() async {
      if (withdrawnForLedger > 0.01) {
        await db.into(db.expenses).insert(
          ExpensesCompanion.insert(
            category: 'تصفير الدرج وتوريد للخزنة',
            amount: withdrawnForLedger,
            paymentMethod: const drift.Value('نقدي'),
            notes: drift.Value(
              '$reason — بموافقة المدير: $approvedByAdminName'
              '${viaAdminPasswordOverride ? ' (من شاشة: $actingUserName)' : ''}',
            ),
            createdAt: drift.Value(now),
          ),
        );
      }

      // توثيق إلزامي في سجل الرقابة (audit_logs) داخل نفس المعاملة الذرية مع التحقق الآمن من المفتاح الخارجي
      await db.into(db.auditLogs).insert(
        AuditLogsCompanion.insert(
          userId: drift.Value(validAuditUserId),
          actionType: 'CASH_DRAWER_ZEROED',
          targetTable: 'cash_drawer',
          recordId: drift.Value(active != null ? 'shift_${active.id}' : 'drawer_daily'),
          oldValue: drift.Value(jsonEncode({
            'drawerBalance': reportedBal,
            'todayDrawerBalance': todayBal,
            'shiftDrawerBalance': shiftBal,
          })),
          newValue: drift.Value(
            jsonEncode({
              'drawerBalance': 0.0,
              'withdrawnAmount': reportedBal > 0 ? reportedBal : 0.0,
              'approvedByAdminId': approvedByAdminId,
              'approvedByAdminName': approvedByAdminName,
              'requestedByUserId': actingUserId,
              'requestedByUserName': actingUserName,
              'viaAdminPasswordOverride': viaAdminPasswordOverride,
              'shiftId': active?.id,
              'shiftNumber': active?.shiftNumber,
              'timestamp': now.toIso8601String(),
              'reason': reason,
            }),
          ),
        ),
      );
    });

    // مزامنة الوردية النشطة بعد التصفير: إذا كان للوردية عهدة افتتاحية يدوية أعلى من رصيد الدفتر السابق
    // نضبط العهدة الافتتاحية للوردية حتى يصبح رصيد الوردية واليوم معاً = 0.00 بلا أي فرق متبقٍ!
    if (active != null) {
      final postShiftStats = await getLiveStats();
      final residualShiftBal = double.parse(postShiftStats.expectedCashInDrawer.toStringAsFixed(2));
      if (residualShiftBal > 0.01) {
        final newOpening = (active.countedOpeningCash - residualShiftBal).clamp(0.0, double.infinity);
        final adjustedShift = ActiveShiftModel(
          id: active.id,
          shiftNumber: active.shiftNumber,
          startTime: active.startTime,
          expectedOpeningCash: active.expectedOpeningCash,
          countedOpeningCash: double.parse(newOpening.toStringAsFixed(2)),
          openingVariance: active.openingVariance,
          openingVarianceReason: active.openingVarianceReason,
          cashierName: active.cashierName,
          notes: active.notes,
          attendees: active.attendees,
        );
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefActiveShiftKey, jsonEncode(adjustedShift.toJson()));
        activeShiftNotifier.value = adjustedShift;
      } else if (todayBal < 0) {
        final adjustedShift = ActiveShiftModel(
          id: active.id,
          shiftNumber: active.shiftNumber,
          startTime: active.startTime,
          expectedOpeningCash: active.expectedOpeningCash,
          countedOpeningCash: active.countedOpeningCash + todayBal.abs(),
          openingVariance: active.openingVariance,
          openingVarianceReason: active.openingVarianceReason,
          cashierName: active.cashierName,
          notes: active.notes,
          attendees: active.attendees,
        );
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefActiveShiftKey, jsonEncode(adjustedShift.toJson()));
        activeShiftNotifier.value = adjustedShift;
      }
    }

    AppRefreshBus.notify('cash_drawer_zeroed');
    return (
      previousBalance: reportedBal,
      withdrawnAmount: reportedBal > 0 ? reportedBal : 0.0,
      newBalance: 0.0,
      approvedByAdminName: approvedByAdminName,
      approvedByAdminId: approvedByAdminId,
      shiftId: active?.id,
    );
  }

  static Future<void> _recordOpeningVarianceAdjustment(ActiveShiftModel shift) async {
    try {
      final db = sl<AppDatabase>();
      if (shift.openingVariance < -0.5) {
        await db.into(db.expenses).insert(
          ExpensesCompanion.insert(
            category: 'فوارق وتسويات افتتاحية',
            amount: shift.openingVariance.abs(),
            notes: drift.Value('تسوية عجز رصيد افتتاح: ${shift.openingVarianceReason}'),
            createdAt: drift.Value(shift.startTime.subtract(const Duration(seconds: 1))),
          ),
        );
      }
    } catch (_) {}
  }
}

class _ItemSalesAccumulator {
  final int medicineId;
  String name;
  int quantity;
  double revenue;

  _ItemSalesAccumulator({
    required this.medicineId,
    required this.name,
    required this.quantity,
    required this.revenue,
  });
}
