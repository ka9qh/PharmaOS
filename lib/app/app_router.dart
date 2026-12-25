// تعريف مسارات التطبيق عبر GoRouter
// نقطة البداية الفورية هي شاشة تسجيل الدخول (/login)

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'splash_loading_screen.dart';
import '../features/auth/presentation/screens/auth_screen.dart';
import '../features/auth/presentation/screens/activation_screen.dart';
import '../features/dashboard/presentation/screens/dashboard_screen.dart';
import '../features/pos/presentation/screens/pos_screen.dart';
import '../features/accounting/presentation/screens/chart_of_accounts_screen.dart';
import '../features/accounting/presentation/screens/journal_entries_screen.dart';
import '../features/supplier_returns/presentation/screens/supplier_returns_screen.dart';
import '../features/doctors/presentation/screens/doctors_screen.dart';
import '../features/prescriptions/presentation/screens/prescriptions_screen.dart';
import '../features/inventory/presentation/screens/inventory_reconciliation_screen.dart';
import '../features/onboarding/presentation/screens/onboarding_wizard_screen.dart';
import '../features/settings/presentation/screens/devices_branches_management_screen.dart';
import '../features/chat/presentation/screens/desktop_live_chat_screen.dart';
import '../features/stocktake/presentation/screens/stocktake_screen.dart';
import '../features/opening_balances/presentation/screens/legacy_balances_screen.dart';
import '../features/opening_balances/presentation/screens/capital_reconciliation_screen.dart';
import '../features/fiscal_year/presentation/screens/fiscal_year_closing_screen.dart';
import '../features/opening_balances/presentation/screens/exchange_rates_screen.dart';
import '../features/ai_scanner/presentation/screens/ai_document_review_screen.dart';
import '../features/messaging/presentation/screens/messaging_center_screen.dart';
import '../features/reports/presentation/screens/erp_reports_hub_screen.dart';
import '../features/erp_modules/presentation/screens/erp_advanced_modules_screen.dart';
import '../features/invoices/presentation/screens/invoices_screen.dart';
import '../features/purchases/presentation/screens/purchases_screen.dart';
import '../features/purchases/presentation/screens/vendor_payments_screen.dart';
import '../features/returns/presentation/screens/returns_screen.dart';
import '../features/suppliers/presentation/screens/suppliers_screen.dart';
import '../features/suppliers/presentation/screens/active_suppliers_screen.dart';
import '../features/suppliers/presentation/screens/pharmacy_debts_screen.dart';
import '../features/customers/presentation/screens/customers_screen.dart';
import '../features/medicines/presentation/screens/medicines_screen.dart';
import '../features/inventory/presentation/screens/inventory_screen.dart';
import '../features/stock_alerts/presentation/screens/stock_alerts_screen.dart';
import '../features/expenses/presentation/screens/expenses_screen.dart';
import '../features/closing/presentation/screens/daily_closing_screen.dart';
import '../features/reports/presentation/screens/reports_screen.dart';
import '../features/users/presentation/screens/users_screen.dart';
import '../features/permissions/presentation/screens/permissions_screen.dart';
import '../features/backup/presentation/screens/backup_screen.dart';
import '../features/settings/presentation/screens/settings_screen.dart';
import '../features/audit_logs/presentation/screens/audit_logs_screen.dart';
import '../features/owner_app/presentation/screens/owner_portal_screen.dart';
import '../features/recovery/presentation/screens/rabie_auto_recovery_screen.dart';

class AppRouter {
  AppRouter._();

  static final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

  static GoRouter build({String initialLocation = '/login'}) {
    return GoRouter(
      navigatorKey: rootNavigatorKey,
      initialLocation: initialLocation,
      routes: [
        GoRoute(
          path: '/login',
          builder: (context, state) => const AuthScreen(),
        ),
        GoRoute(
          path: '/pos',
          builder: (context, state) => const PosScreen(),
        ),
        GoRoute(
          path: '/dashboard',
          builder: (context, state) => const DashboardScreen(),
        ),
        GoRoute(
          path: '/activation',
          builder: (context, state) => const ActivationScreen(),
        ),
        GoRoute(
          path: '/rabie-recovery',
          builder: (context, state) => const RabieAutoRecoveryScreen(),
        ),
        GoRoute(
          path: '/splash',
          builder: (context, state) => const SplashLoadingScreen(),
        ),
        GoRoute(
          path: '/accounting/chart',
          builder: (context, state) => const ChartOfAccountsScreen(),
        ),
        GoRoute(
          path: '/accounting/journals',
          builder: (context, state) => const JournalEntriesScreen(),
        ),
        GoRoute(
          path: '/returns/purchase',
          builder: (context, state) => const SupplierReturnsScreen(),
        ),
        GoRoute(
          path: '/supplier-returns',
          builder: (context, state) => const SupplierReturnsScreen(),
        ),
        GoRoute(
          path: '/doctors',
          builder: (context, state) => const DoctorsScreen(),
        ),
        GoRoute(
          path: '/prescriptions',
          builder: (context, state) => const PrescriptionsScreen(),
        ),
        GoRoute(
          path: '/inventory-reconciliation',
          builder: (context, state) => const InventoryReconciliationScreen(),
        ),
        GoRoute(
          path: '/onboarding',
          builder: (context, state) => const OnboardingWizardScreen(),
        ),
        GoRoute(
          path: '/settings/devices-branches',
          builder: (context, state) => const DevicesBranchesManagementScreen(),
        ),
        GoRoute(
          path: '/chat',
          builder: (context, state) => const DesktopLiveChatScreen(),
        ),
        GoRoute(
          path: '/stocktake',
          builder: (context, state) => const StocktakeScreen(),
        ),
        GoRoute(
          path: '/opening-balances',
          builder: (context, state) => const LegacyBalancesScreen(),
        ),
        GoRoute(
          path: '/capital-reconciliation',
          builder: (context, state) => const CapitalReconciliationScreen(),
        ),
        GoRoute(
          path: '/fiscal-year-closing',
          builder: (context, state) => const FiscalYearClosingScreen(),
        ),
        GoRoute(
          path: '/exchange-rates',
          builder: (context, state) => const ExchangeRatesScreen(),
        ),
        GoRoute(
          path: '/ai-scanner',
          builder: (context, state) => const AiDocumentReviewScreen(),
        ),
        GoRoute(
          path: '/messaging',
          builder: (context, state) => const MessagingCenterScreen(),
        ),
        GoRoute(
          path: '/erp-reports',
          builder: (context, state) => const ErpReportsHubScreen(),
        ),
        GoRoute(
          path: '/erp-modules',
          builder: (context, state) => const ErpAdvancedModulesScreen(),
        ),
        // ==================== مسارات الأقسام الـ 7 الموحّدة ====================
        GoRoute(
          path: '/quotations',
          builder: (context, state) => const ErpAdvancedModulesScreen(initialTabIndex: 3),
        ),
        GoRoute(
          path: '/closing',
          builder: (context, state) => const DailyClosingScreen(),
        ),
        GoRoute(
          path: '/invoices',
          builder: (context, state) => const InvoicesScreen(),
        ),
        GoRoute(
          path: '/invoices/sales',
          builder: (context, state) => const InvoicesScreen(initialTabIndex: 1),
        ),
        GoRoute(
          path: '/purchases',
          builder: (context, state) => const PurchasesScreen(),
        ),
        GoRoute(
          path: '/returns/sales',
          builder: (context, state) => const ReturnsScreen(),
        ),
        GoRoute(
          path: '/archive',
          builder: (context, state) => const AiDocumentReviewScreen(initialTabIndex: 1),
        ),
        GoRoute(
          path: '/suppliers',
          builder: (context, state) => const SuppliersScreen(),
        ),
        GoRoute(
          path: '/suppliers/active',
          builder: (context, state) => const ActiveSuppliersScreen(),
        ),
        GoRoute(
          path: '/suppliers/debts',
          builder: (context, state) => const PharmacyDebtsScreen(),
        ),
        GoRoute(
          path: '/suppliers/payments',
          builder: (context, state) => const VendorPaymentsScreen(),
        ),
        GoRoute(
          path: '/suppliers/legacy',
          builder: (context, state) => const LegacyBalancesScreen(initialTabIndex: 1),
        ),
        GoRoute(
          path: '/customers',
          builder: (context, state) => const CustomersScreen(),
        ),
        GoRoute(
          path: '/customers/legacy',
          builder: (context, state) => const LegacyBalancesScreen(initialTabIndex: 0),
        ),
        GoRoute(
          path: '/medicines',
          builder: (context, state) => const MedicinesScreen(),
        ),
        GoRoute(
          path: '/inventory',
          builder: (context, state) => const InventoryScreen(),
        ),
        GoRoute(
          path: '/warehouses',
          builder: (context, state) => const ErpAdvancedModulesScreen(initialTabIndex: 0),
        ),
        GoRoute(
          path: '/stock-alerts',
          builder: (context, state) => const StockAlertsScreen(),
        ),
        GoRoute(
          path: '/expenses',
          builder: (context, state) => const ExpensesScreen(),
        ),
        GoRoute(
          path: '/assets',
          builder: (context, state) => const ErpAdvancedModulesScreen(initialTabIndex: 1),
        ),
        GoRoute(
          path: '/cheques',
          builder: (context, state) => const ErpAdvancedModulesScreen(initialTabIndex: 2),
        ),
        GoRoute(
          path: '/reports',
          builder: (context, state) => const ReportsScreen(),
        ),
        GoRoute(
          path: '/users',
          builder: (context, state) => const UsersScreen(),
        ),
        GoRoute(
          path: '/permissions',
          builder: (context, state) => const PermissionsScreen(),
        ),
        GoRoute(
          path: '/backup',
          builder: (context, state) => const BackupScreen(),
        ),
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsScreen(),
        ),
        GoRoute(
          path: '/audit-logs',
          builder: (context, state) => const AuditLogsScreen(),
        ),
        GoRoute(
          path: '/owner-portal',
          builder: (context, state) => const OwnerPortalScreen(),
        ),
      ],
    );
  }
}
