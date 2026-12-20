// شاشة التنقل الرئيسية البسيطة والفاتحة لتطبيق المدير - PharmaOS Owner App
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/app_updater_service.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';
import 'comprehensive_invoices_screen.dart';
import 'dashboard_tab.dart';
import 'live_screen_cctv_screen.dart';
import 'login_screen.dart';
import 'remote_inventory_screen.dart';
import 'system_modules_screen.dart';

class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  int _currentIndex = 0;
  OwnerConfig? _config;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    var cfg = await OwnerApiService.getConfig();
    if (mounted) {
      setState(() => _config = cfg);
    }
    if (cfg != null) {
      final hydrated = await OwnerApiService.fetchPharmacyProfile(cfg);
      final blocked = OwnerApiService.licenseBlockedReason.value;
      if (blocked != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(blocked),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 6),
          ),
        );
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (_) => false,
        );
        return;
      }
      await Future.wait([
        OwnerApiService.fetchBranches(hydrated),
        OwnerApiService.fetchDevices(hydrated),
        OwnerApiService.registerOwnerDevice(hydrated),
      ]);
      if (mounted) {
        setState(() => _config = hydrated);
      }
    }
    Future.delayed(const Duration(seconds: 2), () async {
      final update = await AppUpdaterService.checkForUpdates();
      if (update != null && mounted) {
        AppUpdaterService.showUpdateDialog(context, update);
      }
    });
  }

  void _navigateToTab(int index) {
    setState(() => _currentIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    final cfg = _config;
    if (cfg == null) {
      return const Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final pages = <Widget>[
      DashboardTab(config: cfg, onSwitchTab: _navigateToTab),
      RemoteInventoryScreen(config: cfg),
      ComprehensiveInvoicesScreen(config: cfg),
      LiveScreenCctvScreen(config: cfg),
      SystemModulesScreen(config: cfg),
    ];

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        body: Column(
          children: [
            ValueListenableBuilder<OwnerAppUpdateInfo?>(
              valueListenable: AppUpdaterService.availableUpdateNotifier,
              builder: (context, update, _) {
                if (update == null) return const SizedBox.shrink();
                return SafeArea(
                  bottom: false,
                  child: Material(
                    color: const Color(0xFF059669),
                    child: InkWell(
                      onTap: () => AppUpdaterService.showUpdateDialog(context, update),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(
                          children: [
                            const Icon(Icons.system_update_alt_rounded, color: Colors.white, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'يتوفر تحديث جديد لتطبيق المدير v${update.version} — اضغط للتحديث الآن',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white, size: 14),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            Expanded(
              child: IndexedStack(
                index: _currentIndex,
                children: pages,
              ),
            ),
          ],
        ),
        bottomNavigationBar: Container(
          decoration: const BoxDecoration(
            color: OwnerTheme.cardBg,
            border: Border(top: BorderSide(color: OwnerTheme.borderColor)),
          ),
          child: NavigationBar(
            selectedIndex: _currentIndex,
            backgroundColor: OwnerTheme.cardBg,
            surfaceTintColor: Colors.transparent,
            indicatorColor: OwnerTheme.primaryTealSoft,
            height: 66,
            onDestinationSelected: _navigateToTab,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.dashboard_outlined),
                selectedIcon: Icon(Icons.dashboard_rounded, color: OwnerTheme.primaryTeal),
                label: 'الرئيسية',
              ),
              NavigationDestination(
                icon: Icon(Icons.inventory_2_outlined),
                selectedIcon: Icon(Icons.inventory_2_rounded, color: OwnerTheme.primaryTeal),
                label: 'المخزون',
              ),
              NavigationDestination(
                icon: Icon(Icons.receipt_long_outlined),
                selectedIcon: Icon(Icons.receipt_long_rounded, color: OwnerTheme.primaryTeal),
                label: 'الفواتير',
              ),
              NavigationDestination(
                icon: Icon(Icons.videocam_outlined),
                selectedIcon: Icon(Icons.videocam_rounded, color: OwnerTheme.primaryTeal),
                label: 'البث الحي',
              ),
              NavigationDestination(
                icon: Icon(Icons.grid_view_outlined),
                selectedIcon: Icon(Icons.grid_view_rounded, color: OwnerTheme.primaryTeal),
                label: 'الأقسام',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
