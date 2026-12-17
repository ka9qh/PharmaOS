import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../domain/repositories/suppliers_repository.dart';
import '../../domain/usecases/suppliers_usecase.dart';

class PharmacyDebtsState {
  final bool isLoading;
  final List<SupplierDebt> debts;
  final String? errorMessage;

  const PharmacyDebtsState({
    this.isLoading = false,
    this.debts = const [],
    this.errorMessage,
  });

  List<SupplierDebt> get items => debts;
  double get totalDebts => debts.fold(0.0, (sum, d) => sum + d.remainingDebt);
  int get suppliersWithDebtCount => debts.where((d) => d.remainingDebt > 0).length;

  PharmacyDebtsState copyWith({
    bool? isLoading,
    List<SupplierDebt>? debts,
    String? errorMessage,
    bool clearError = false,
  }) {
    return PharmacyDebtsState(
      isLoading: isLoading ?? this.isLoading,
      debts: debts ?? this.debts,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class SupplierDebt {
  final int supplierId;
  final String supplierName;
  final double totalPurchases;
  final double totalPaid;
  final double remainingDebt;

  SupplierDebt({
    required this.supplierId,
    required this.supplierName,
    required this.totalPurchases,
    required this.totalPaid,
    required this.remainingDebt,
  });
}

class PharmacyDebtsNotifier extends StateNotifier<PharmacyDebtsState> {
  final ListSuppliersUseCase useCase;

  PharmacyDebtsNotifier(this.useCase) : super(const PharmacyDebtsState()) {
    AppRefreshBus.version.addListener(_onBusRefresh);
    loadDebts();
  }

  void _onBusRefresh() {
    if (mounted) loadDebts();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    super.dispose();
  }

  Future<void> loadDebts() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      // استخدام مصدر الحقيقة الموحد (فواتير مشتريات + ديون سابقة/كشوفات + مرتجعات - سندات تسديد)
      final summaries = await sl<OpeningBalancesRepository>().getPartyDebtSummaries(partyType: 'supplier');
      final debtsList = summaries
          .where((s) => s.totalCharges > 0 || s.remainingBalance > 0.01)
          .map((s) => SupplierDebt(
                supplierId: s.partyId,
                supplierName: s.partyName,
                totalPurchases: s.totalCharges,
                totalPaid: s.totalCreditsAndPayments,
                remainingDebt: s.remainingBalance > 0 ? s.remainingBalance : 0.0,
              ))
          .toList();

      state = state.copyWith(isLoading: false, debts: debtsList);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }
}

final pharmacyDebtsNotifierProvider = StateNotifierProvider<PharmacyDebtsNotifier, PharmacyDebtsState>((ref) {
  final useCase = ListSuppliersUseCase(sl<SuppliersRepository>());
  return PharmacyDebtsNotifier(useCase);
});
