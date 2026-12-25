// لوحة التحكم الرئيسية الاحترافية - PharmaOS
// تصميم متميز مع زر نقطة البيع البارز بالأعلى، استبدال التقارير بإغلاق اليومية،
// بطاقات الإحصائيات في الأسفل، المساعد الذكي العائم، والربط الشامل.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/notifications/presentation/widgets/notifications_widget.dart';
import '../features/dashboard/presentation/widgets/dashboard_widget.dart';
import '../features/auth/presentation/providers/auth_provider.dart';
import '../features/reports/presentation/providers/reports_provider.dart';
import '../features/analytics/presentation/providers/analytics_provider.dart';
import '../features/stock_alerts/presentation/providers/stock_alerts_provider.dart';
import '../features/notifications/presentation/providers/notifications_provider.dart';
import '../features/audit_logs/presentation/providers/audit_logs_provider.dart';
import '../core/widgets/owner_floating_notification.dart';
import '../core/widgets/internet_status_badge.dart';
import '../core/widgets/section_help_button.dart';
import '../core/models/app_update_info.dart';
import '../core/services/update_service.dart';
import '../features/chat/presentation/screens/desktop_live_chat_screen.dart';

import '../features/medicines/presentation/screens/medicines_screen.dart';
import '../features/categories/presentation/screens/categories_screen.dart';
import '../features/companies/presentation/screens/companies_screen.dart';
import '../features/inventory/presentation/screens/inventory_screen.dart';
import '../features/suppliers/presentation/screens/suppliers_screen.dart';
import '../features/purchases/presentation/screens/purchases_screen.dart';
import '../features/purchases/presentation/screens/vendor_payments_screen.dart';
import '../features/invoices/presentation/screens/invoices_screen.dart';
import '../features/expenses/presentation/screens/expenses_screen.dart';
import '../features/closing/presentation/screens/daily_closing_screen.dart';
import '../features/analytics/presentation/screens/analytics_screen.dart';
import '../features/stock_alerts/presentation/screens/stock_alerts_screen.dart';
import '../features/notifications/presentation/screens/notifications_screen.dart';
import '../features/audit_logs/presentation/screens/audit_logs_screen.dart';
import '../features/users/presentation/screens/users_screen.dart';
import '../features/permissions/presentation/screens/permissions_screen.dart';
import '../features/customers/presentation/screens/customers_screen.dart';
import '../features/backup/presentation/screens/backup_screen.dart';
import '../features/settings/presentation/screens/settings_screen.dart';
import '../features/suppliers/presentation/screens/pharmacy_debts_screen.dart';
import '../features/workers/presentation/screens/workers_screen.dart';
import '../features/suppliers/presentation/screens/active_suppliers_screen.dart';
import '../features/companies/presentation/screens/active_companies_screen.dart';
import '../features/suppliers/presentation/screens/medicine_supplier_finder_screen.dart';
import '../features/medicines/presentation/screens/wanted_medicines_screen.dart';
import '../core/widgets/floating_ai_assistant.dart';
import '../features/settings/presentation/screens/dashboard_layout_manager_screen.dart';
import '../features/reports/presentation/screens/reports_screen.dart';
import '../features/hardware/presentation/screens/hardware_management_screen.dart';
import '../features/doctors/presentation/screens/doctors_screen.dart';
import '../features/prescriptions/presentation/screens/prescriptions_screen.dart';
import '../features/prescriptions/presentation/screens/tele_consultation_dialog.dart';
import '../features/owner_app/presentation/screens/owner_portal_screen.dart';
import '../features/inventory/presentation/screens/inventory_reconciliation_screen.dart';
import '../core/di/service_locator.dart';
import '../core/services/shift_manager_service.dart';
import '../core/services/app_refresh_bus.dart';
import '../features/opening_balances/data/opening_balances_repository.dart';
import '../features/stocktake/presentation/screens/stocktake_screen.dart';
import '../features/opening_balances/presentation/screens/legacy_balances_screen.dart';
import '../features/opening_balances/presentation/screens/capital_reconciliation_screen.dart';
import '../features/fiscal_year/presentation/screens/fiscal_year_closing_screen.dart';
import '../features/opening_balances/presentation/screens/exchange_rates_screen.dart';
import '../features/ai_scanner/presentation/screens/ai_document_review_screen.dart';
import '../features/messaging/presentation/screens/messaging_center_screen.dart';
import '../features/reports/presentation/screens/erp_reports_hub_screen.dart';
import '../features/erp_modules/presentation/screens/erp_advanced_modules_screen.dart';
import '../features/returns/presentation/screens/returns_screen.dart';
import '../features/supplier_returns/presentation/screens/supplier_returns_screen.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  void _navigate(BuildContext context, Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) {
        UpdateService.checkForUpdatesOnStartup(context);
      }
    });
    final authState = ref.watch(authNotifierProvider);
    final reportsState = ref.watch(reportsNotifierProvider);
    final notificationsState = ref.watch(notificationsNotifierProvider);
    final preview = reportsState.preview;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Image.asset('assets/app_icon.png', width: 24, height: 24),
              ),
              const SizedBox(width: 10),
              const Text('لوحة التحكم - PharmaOS'),
            ],
          ),
          actions: [
            const InternetStatusBadge(),
            const SectionHelpButton(sectionKey: SectionHelpKey.dashboard),
            ValueListenableBuilder<AppUpdateInfo?>(
              valueListenable: UpdateService.availableUpdateNotifier,
              builder: (context, update, _) {
                if (update == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF059669),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                    icon: const Icon(Icons.system_update_alt_rounded, size: 17),
                    label: Text(
                      'تحديث متاح v${update.version}',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    onPressed: () => UpdateService.showUpdateDialog(context, update),
                  ),
                );
              },
            ),
            ValueListenableBuilder<int>(
              valueListenable: OwnerFloatingNotification.unreadMessagesCount,
              builder: (context, unread, _) {
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    IconButton(
                      tooltip: 'الدردشة الحية مع المدير العام',
                      icon: const Icon(Icons.forum_rounded, color: Color(0xFF0D9488)),
                      onPressed: () => _navigate(context, const DesktopLiveChatScreen()),
                    ),
                    if (unread > 0)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.redAccent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$unread',
                            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            NotificationBellIcon(
              count: notificationsState.count,
              onTap: () => _navigate(context, const NotificationsScreen()),
            ),
            IconButton(
              tooltip: 'تسجيل الخروج',
              icon: const Icon(Icons.logout),
              onPressed: () {
                ref.read(authNotifierProvider.notifier).logout();
                context.go('/login');
              },
            ),
          ],
        ),
        body: RefreshIndicator(
            onRefresh: () async {
              await ref.read(reportsNotifierProvider.notifier).loadInitial();
              await ref.read(analyticsNotifierProvider.notifier).loadAll();
              await ref.read(stockAlertsNotifierProvider.notifier).loadAll();
              await ref.read(notificationsNotifierProvider.notifier).loadAll();
              await ref.read(auditLogsNotifierProvider.notifier).loadRecent();
            },
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const BackupSyncStatusBanner(),
                // ---------------- ترحيب وزر نقطة البيع البارز بالأعلى ----------------
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
                      begin: Alignment.topRight,
                      end: Alignment.bottomLeft,
                    ),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 16, offset: const Offset(0, 6)),
                    ],
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              authState.user != null ? 'مرحبًا بك، د. ${authState.user!.fullName} 👋' : 'مرحبًا بك في PharmaOS',
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'نظام الصيدلية المتطور - نقطة البيع والمخزون والمحاسب الذكي والـ AI',
                              style: TextStyle(fontSize: 12, color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.icon(
                        icon: const Icon(Icons.point_of_sale, size: 22),
                        label: const Text('فتح نقطة البيع السريعة (POS)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.teal,
                          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        onPressed: () => context.go('/pos'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // ---------------- شريط تنبيه عاجل للأصناف المنتهية وقريبة الانتهاء ----------------
                if (notificationsState.expiredCount > 0 || notificationsState.expiringSoonCount > 0) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: notificationsState.expiredCount > 0
                          ? const Color(0xFFFEF2F2)
                          : const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: notificationsState.expiredCount > 0
                            ? const Color(0xFFFCA5A5)
                            : const Color(0xFFFCD34D),
                        width: 1.4,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          notificationsState.expiredCount > 0
                              ? Icons.dangerous_rounded
                              : Icons.event_busy_rounded,
                          color: notificationsState.expiredCount > 0
                              ? const Color(0xFFDC2626)
                              : const Color(0xFFD97706),
                          size: 26,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                notificationsState.expiredCount > 0
                                    ? '🚨 تنبيه صلاحية عاجل: يوجد ${notificationsState.expiredCount} دفعة منتهية الصلاحية و ${notificationsState.expiringSoonCount} دفعة قريبة الانتهاء!'
                                    : '⚠️ تنبيه صلاحية مبكر: يوجد ${notificationsState.expiringSoonCount} دفعة تقترب من انتهاء صلاحيتها خلال 90 يوماً.',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13.5,
                                  color: notificationsState.expiredCount > 0
                                      ? const Color(0xFF991B1B)
                                      : const Color(0xFF92400E),
                                ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'يمكنك استعراض الدفعات المنتهية وقريبة الانتهاء وعمل إرجاع أو استبدال فوري للمورد بضغطة زر.',
                                style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: notificationsState.expiredCount > 0
                                ? const Color(0xFFDC2626)
                                : const Color(0xFFD97706),
                          ),
                          icon: const Icon(Icons.assignment_return_rounded, size: 18),
                          label: const Text('مراجعة والارتجاع للموردين'),
                          onPressed: () => _navigate(context, const StockAlertsScreen(initialTabIndex: 0)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],

                // ---------------- بطاقات الإحصائيات السريعة ----------------
                Row(
                  children: [
                    Expanded(
                      child: SummaryStatCard(
                        label: 'مبيعات الفترة الحالية',
                        value: preview != null ? '${preview.totalSales.toStringAsFixed(0)} ر.ي' : '0 ر.ي',
                        color: Colors.green,
                        icon: Icons.point_of_sale,
                        onTap: () => _navigate(context, const DailyClosingScreen()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SummaryStatCard(
                        label: 'صافي الأرباح',
                        value: preview != null ? '${preview.netProfit.toStringAsFixed(0)} ر.ي' : '0 ر.ي',
                        color: Colors.teal,
                        icon: Icons.trending_up,
                        onTap: () => _navigate(context, const DailyClosingScreen()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SummaryStatCard(
                        label: 'مدفوعات الموردين',
                        value: preview != null ? '${preview.totalVendorPayments.toStringAsFixed(0)} ر.ي' : '0 ر.ي',
                        color: Colors.blue,
                        icon: Icons.shopping_bag_outlined,
                        onTap: () => _navigate(context, const PurchasesScreen()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SummaryStatCard(
                        label: 'المصاريف',
                        value: preview != null ? '${preview.totalExpenses.toStringAsFixed(0)} ر.ي' : '0 ر.ي',
                        color: Colors.orange,
                        icon: Icons.money_off,
                        onTap: () => _navigate(context, const ExpensesScreen()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // ---------------- فصل الصندوق النقدي عن ضمار المحل (رأس المال) ----------------
                _CashAndOwnerCapitalRow(
                  onOpenCash: () => _navigate(context, const DailyClosingScreen()),
                  onOpenCapital: () => _navigate(context, const CapitalReconciliationScreen()),
                ),
                const SizedBox(height: 24),

                // =========================================================================
                // إعادة الهيكلة الاحترافية: 7 أقسام رئيسية مرتبة ومفصولة تماماً
                // =========================================================================

                // ---------------- 1. المبيعات ونقطة البيع ----------------
                const _StructuredSectionCard(
                  number: '1',
                  title: 'المبيعات ونقطة البيع',
                  subtitle: 'الكاشير السريع، عروض الأسعار، تقفيل الوردية (Z-Report)، والوصفات الطبية',
                  accentColor: Color(0xFF0D9488),
                  icon: Icons.point_of_sale_rounded,
                  children: [],
                ),
                Wrap(children: [
                  DashboardNavButton(
                    icon: Icons.point_of_sale_rounded,
                    label: 'نقطة البيع السريعة (POS)',
                    onTap: () => context.go('/pos'),
                  ),
                  DashboardNavButton(
                    icon: Icons.request_quote_outlined,
                    label: 'عروض الأسعار',
                    onTap: () => _navigate(context, const ErpAdvancedModulesScreen(initialTabIndex: 3)),
                  ),
                  DashboardNavButton(
                    icon: Icons.lock_clock_outlined,
                    label: 'تقفيل الوردية (Z-Report)',
                    onTap: () => _navigate(context, const DailyClosingScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.receipt_long,
                    label: 'الوصفات الطبية',
                    onTap: () => _navigate(context, const PrescriptionsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.medical_services_outlined,
                    label: 'أطباء وعيادات',
                    onTap: () => _navigate(context, const DoctorsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.wifi_channel_rounded,
                    label: 'غرفة الروشتات والاستشارات',
                    onTap: () => TeleConsultationDialog.show(context),
                  ),
                ]),
                const SizedBox(height: 16),

                // ---------------- 2. قسم الفواتير الشامل ----------------
                const _StructuredSectionCard(
                  number: '2',
                  title: 'قسم الفواتير الشامل',
                  subtitle: 'المبيعات، المشتريات، مرتجعات المبيعات والموردين، الاستيراد بالـ AI، والأرشفة الإلكترونية',
                  accentColor: Color(0xFF2563EB),
                  icon: Icons.receipt_long_rounded,
                  children: [],
                ),
                Wrap(children: [
                  DashboardNavButton(
                    icon: Icons.receipt_long_outlined,
                    label: 'جميع الفواتير الشاملة',
                    onTap: () => _navigate(context, const InvoicesScreen(initialTabIndex: 0)),
                  ),
                  DashboardNavButton(
                    icon: Icons.sell_outlined,
                    label: 'فواتير المبيعات',
                    onTap: () => _navigate(context, const InvoicesScreen(initialTabIndex: 1)),
                  ),
                  DashboardNavButton(
                    icon: Icons.shopping_cart_checkout,
                    label: 'فواتير المشتريات والتوريد',
                    onTap: () => _navigate(context, const PurchasesScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.assignment_return_outlined,
                    label: 'مرتجعات المبيعات',
                    onTap: () => _navigate(context, const ReturnsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.keyboard_return_rounded,
                    label: 'مرتجعات الموردين',
                    onTap: () => _navigate(context, const SupplierReturnsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.document_scanner_rounded,
                    label: 'الاستيراد الذكي للفواتير (AI)',
                    onTap: () => _navigate(context, const AiDocumentReviewScreen(initialTabIndex: 0)),
                  ),
                  DashboardNavButton(
                    icon: Icons.folder_copy_outlined,
                    label: 'الأرشفة الإلكترونية للوثائق',
                    onTap: () => _navigate(context, const AiDocumentReviewScreen(initialTabIndex: 1)),
                  ),
                ]),
                const SizedBox(height: 16),

                // ---------------- 3. قسم الموردين والشركات (مستقل 100%) ----------------
                const _StructuredSectionCard(
                  number: '3',
                  title: 'قسم الموردين والشركات',
                  subtitle: 'دليل الموردين بصفحة حساب موحّدة لكل مورد (ديون قديمة + مشتريات + مرتجعات + سداد)',
                  accentColor: Color(0xFF7C3AED),
                  icon: Icons.local_shipping_rounded,
                  children: [],
                ),
                Wrap(children: [
                  DashboardNavButton(
                    icon: Icons.local_shipping_outlined,
                    label: 'دليل الموردين والحسابات الموحّدة',
                    onTap: () => _navigate(context, const SuppliersScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.handshake_outlined,
                    label: 'الموردون المتعامل معهم',
                    onTap: () => _navigate(context, const ActiveSuppliersScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.history_rounded,
                    label: 'ديون الموردين القديمة والأرصدة',
                    onTap: () => _navigate(context, const LegacyBalancesScreen(initialTabIndex: 1)),
                  ),
                  DashboardNavButton(
                    icon: Icons.money_off_csred_outlined,
                    label: 'ديون الصيدلية للموردين',
                    onTap: () => _navigate(context, const PharmacyDebtsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.payment_outlined,
                    label: 'سندات سداد الموردين',
                    onTap: () => _navigate(context, const VendorPaymentsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.person_search_outlined,
                    label: 'البحث عن مورد الدواء',
                    onTap: () => _navigate(context, const MedicineSupplierFinderScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.business_center_outlined,
                    label: 'الشركات المتعامل معها',
                    onTap: () => _navigate(context, const ActiveCompaniesScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.factory_outlined,
                    label: 'دليل الشركات المصنّعة',
                    onTap: () => _navigate(context, const CompaniesScreen()),
                  ),
                ]),
                const SizedBox(height: 16),

                // ---------------- 4. قسم العملاء (مستقل 100%) ----------------
                const _StructuredSectionCard(
                  number: '4',
                  title: 'قسم العملاء والتحصيل',
                  subtitle: 'دليل العملاء بصفحة حساب موحّدة لكل عميل + الديون القديمة + تذكير التحصيل التلقائي',
                  accentColor: Color(0xFF059669),
                  icon: Icons.people_alt_rounded,
                  children: [],
                ),
                Wrap(children: [
                  DashboardNavButton(
                    icon: Icons.people_outline,
                    label: 'دليل العملاء والحسابات الموحّدة',
                    onTap: () => _navigate(context, const CustomersScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.history_toggle_off_rounded,
                    label: 'ديون العملاء القديمة والأرصدة',
                    onTap: () => _navigate(context, const LegacyBalancesScreen(initialTabIndex: 0)),
                  ),
                  DashboardNavButton(
                    icon: Icons.chat_rounded,
                    label: 'مركز الرسائل وتذكير التحصيل',
                    onTap: () => _navigate(context, const MessagingCenterScreen()),
                  ),
                ]),
                const SizedBox(height: 16),

                // ---------------- 5. المخزون والجرد والمستودعات ----------------
                const _StructuredSectionCard(
                  number: '5',
                  title: 'المخزون والجرد والمستودعات',
                  subtitle: 'دليل الأدوية والتعبئة، الجرد السريع/السنوي، التسوية المخزنية المستقلة، المستودعات، والنواقص',
                  accentColor: Color(0xFFD97706),
                  icon: Icons.inventory_2_rounded,
                  children: [],
                ),
                Wrap(children: [
                  DashboardNavButton(
                    icon: Icons.medication_outlined,
                    label: 'دليل الأدوية والتعبئة الشامل',
                    onTap: () => _navigate(context, const MedicinesScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.inventory_2_outlined,
                    label: 'مخزون الصيدلية المتوفر',
                    onTap: () => _navigate(context, const InventoryScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.inventory_rounded,
                    label: 'الجرد الافتتاحي والسنوي السريع',
                    onTap: () => _navigate(context, const StocktakeScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.fact_check_outlined,
                    label: 'التسوية المخزنية (مستقلة)',
                    onTap: () => _navigate(context, const InventoryReconciliationScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.warehouse_rounded,
                    label: 'المستودعات والتحويلات المخزنية',
                    onTap: () => _navigate(context, const ErpAdvancedModulesScreen(initialTabIndex: 0)),
                  ),
                  DashboardNavButton(
                    icon: Icons.notifications_active_outlined,
                    label: 'النواقص وقريب الانتهاء',
                    onTap: () => _navigate(context, const StockAlertsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.warning_amber_rounded,
                    label: 'أصناف ناقصة البيانات',
                    onTap: () => _navigate(context, const MedicinesScreen(filter: MedicinesFilter.incomplete)),
                  ),
                  DashboardNavButton(
                    icon: Icons.add_alert_outlined,
                    label: 'النواقص وطلبات العملاء',
                    onTap: () => _navigate(context, const WantedMedicinesScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.face_retouching_natural,
                    label: 'تجميل وحفاضات',
                    onTap: () => _navigate(context, const MedicinesScreen(filter: MedicinesFilter.cosmeticsAndDiapers)),
                  ),
                  DashboardNavButton(
                    icon: Icons.category_outlined,
                    label: 'التصنيفات الدوائية',
                    onTap: () => _navigate(context, const CategoriesScreen()),
                  ),
                ]),
                const SizedBox(height: 16),

                // ---------------- 6. المالية والتقارير ----------------
                const _StructuredSectionCard(
                  number: '6',
                  title: 'المالية والتقارير الشاملة',
                  subtitle: 'الصندوق والمصاريف، مطابقة ضمار المحل، الأصول والشيكات، أسعار الصرف، ومركز التقارير',
                  accentColor: Color(0xFF0284C7),
                  icon: Icons.account_balance_rounded,
                  children: [],
                ),
                Wrap(children: [
                  DashboardNavButton(
                    icon: Icons.money_off_outlined,
                    label: 'الصندوق ومصاريف الصيدلية',
                    onTap: () => _navigate(context, const ExpensesScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.account_balance_rounded,
                    label: 'مطابقة الجرد وضمار المحل',
                    onTap: () => _navigate(context, const CapitalReconciliationScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.event_repeat_rounded,
                    label: 'إقفال وترحيل السنة المالية',
                    onTap: () => _navigate(context, const FiscalYearClosingScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.domain_rounded,
                    label: 'الأصول الثابتة',
                    onTap: () => _navigate(context, const ErpAdvancedModulesScreen(initialTabIndex: 1)),
                  ),
                  DashboardNavButton(
                    icon: Icons.payments_outlined,
                    label: 'الشيكات وتقارير الشيكات',
                    onTap: () => _navigate(context, const ErpAdvancedModulesScreen(initialTabIndex: 2)),
                  ),
                  DashboardNavButton(
                    icon: Icons.currency_exchange_rounded,
                    label: 'أسعار الصرف وتعدد العملات',
                    onTap: () => _navigate(context, const ExchangeRatesScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.assessment_rounded,
                    label: 'مركز التقارير الشامل (ERP)',
                    onTap: () => _navigate(context, const ErpReportsHubScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.analytics_outlined,
                    label: 'التقارير والأرباح السريعة',
                    onTap: () => _navigate(context, const ReportsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.query_stats_outlined,
                    label: 'تحليلات الأداء والرسوم',
                    onTap: () => _navigate(context, const AnalyticsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.badge_outlined,
                    label: 'كادر العمل والرواتب',
                    onTap: () => _navigate(context, const WorkersScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.account_tree_outlined,
                    label: 'شجرة الحسابات (GL)',
                    onTap: () => context.push('/accounting/chart'),
                  ),
                  DashboardNavButton(
                    icon: Icons.menu_book_outlined,
                    label: 'دفتر القيود اليومية',
                    onTap: () => context.push('/accounting/journals'),
                  ),
                ]),
                const SizedBox(height: 16),

                // ---------------- 7. الإدارة والإعدادات ----------------
                const _StructuredSectionCard(
                  number: '7',
                  title: 'الإدارة والإعدادات والأمان',
                  subtitle: 'المستخدمين والصلاحيات، بيانات دخول المدير، النسخ الاحتياطي، تطبيق المدير، وGemini API',
                  accentColor: Color(0xFF475569),
                  icon: Icons.admin_panel_settings_rounded,
                  children: [],
                ),
                Wrap(children: [
                  DashboardNavButton(
                    icon: Icons.manage_accounts_outlined,
                    label: 'المستخدمون والصلاحيات',
                    onTap: () => _navigate(context, const UsersScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.security_outlined,
                    label: 'مصفوفة الصلاحيات',
                    onTap: () => _navigate(context, const PermissionsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.settings_outlined,
                    label: 'إعدادات النظام وبيانات المدير وAI',
                    onTap: () => _navigate(context, const SettingsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.cloud_sync_outlined,
                    label: 'النسخ الاحتياطي والاستعادة',
                    onTap: () => _navigate(context, const BackupScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.phone_android_rounded,
                    label: 'بوابة وتطبيق المدير السحابي',
                    onTap: () => _navigate(context, const OwnerPortalScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.print_outlined,
                    label: 'الطابعات والأجهزة والباركود',
                    onTap: () => _navigate(context, const HardwareManagementScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.history_edu_outlined,
                    label: 'سجل العمليات والرقابة',
                    onTap: () => _navigate(context, const AuditLogsScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.dashboard_customize_outlined,
                    label: 'تخصيص لوحة التحكم',
                    onTap: () => _navigate(context, const DashboardLayoutManagerScreen()),
                  ),
                  DashboardNavButton(
                    icon: Icons.auto_awesome,
                    label: 'المستشار الصيدلاني الذكي (AI)',
                    onTap: () => FloatingAiDialog.show(context),
                  ),
                ]),
                const SizedBox(height: 24),

                Container(
                  padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withOpacity(0.02), blurRadius: 8, offset: const Offset(0, 2)),
                    ],
                  ),
                  child: const Center(
                    child: Column(
                      children: [
                        Text(
                          'PharmaOS - نظام إدارة الصيدليات الشامل والمتكامل',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.blueGrey),
                        ),
                        SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              'تطوير وهندسة برمجية: ',
                              style: TextStyle(fontSize: 12, color: Colors.grey),
                            ),
                            Text(
                              'م/عباد السويدي • م/محمد الصلوي',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF0F172A)),
                            ),
                            SizedBox(width: 14),
                            Icon(Icons.phone_android, size: 14, color: Colors.teal),
                            SizedBox(width: 4),
                            SelectableText(
                              '+967776065503',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.teal),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      );
  }
}
class _StructuredSectionCard extends StatelessWidget {
  final String number;
  final String title;
  final String subtitle;
  final Color accentColor;
  final IconData icon;
  final List<Widget> children;

  const _StructuredSectionCard({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.accentColor,
    required this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border(
          right: BorderSide(color: accentColor, width: 4),
          top: const BorderSide(color: Color(0xFFE2E8F0)),
          left: const BorderSide(color: Color(0xFFE2E8F0)),
          bottom: const BorderSide(color: Color(0xFFE2E8F0)),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: accentColor.withOpacity(0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: accentColor, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: accentColor,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'القسم $number',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      title,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CashAndOwnerCapitalRow extends StatelessWidget {
  final VoidCallback onOpenCash;
  final VoidCallback onOpenCapital;

  const _CashAndOwnerCapitalRow({
    required this.onOpenCash,
    required this.onOpenCapital,
  });

  Future<List<double>> _loadBalances() async {
    double cash = 0.0;
    double ownerCapital = 0.0;
    try {
      cash = await ShiftManagerService.calculateSystemDrawerBalance();
    } catch (_) {}
    try {
      ownerCapital = await sl<OpeningBalancesRepository>().getCurrentNetOwnerCapital();
    } catch (_) {}
    return [cash, ownerCapital];
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AppRefreshBus.version,
      builder: (context, _, __) => FutureBuilder<List<double>>(
      future: _loadBalances(),
      builder: (context, snapshot) {
        final cash = (snapshot.data != null && snapshot.data!.isNotEmpty) ? snapshot.data![0] : 0.0;
        final ownerCapital = (snapshot.data != null && snapshot.data!.length > 1) ? snapshot.data![1] : 0.0;
        return Row(
          children: [
            Expanded(
              child: SummaryStatCard(
                label: 'رصيد الصندوق النقدي (الدرج - منفصل)',
                value: '${cash.toStringAsFixed(0)} ر.ي',
                color: const Color(0xFF0284C7),
                icon: Icons.point_of_sale_rounded,
                onTap: onOpenCash,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SummaryStatCard(
                label: 'ضمار المحل (رأس المال المعتمد)',
                value: '${ownerCapital.toStringAsFixed(0)} ر.ي',
                color: const Color(0xFF7C3AED),
                icon: Icons.account_balance_rounded,
                onTap: onOpenCapital,
              ),
            ),
          ],
        );
      },
      ),
    );
  }
}
