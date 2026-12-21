import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../../core/services/device_branch_manager_service.dart';
import '../../../../core/services/license_service.dart';
import '../../../../core/services/owner_live_sync_service.dart';
import '../../../../core/services/supabase_cloud_backup_service.dart';
import '../../../../core/widgets/cloud_backup_restore_dialog.dart';
import '../../../../core/utils/app_colors.dart';
import '../../../settings/domain/repositories/settings_repository.dart';

class ActivationScreen extends StatefulWidget {
  const ActivationScreen({super.key});

  @override
  State<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<ActivationScreen> {
  final _licenseCtrl = TextEditingController();
  final _branchCtrl = TextEditingController();
  bool _isLoading = false;
  String _errorMsg = '';
  bool _isMultiBranch = false;
  bool _isPausedAccount = false;
  String? _deviceCode;

  @override
  void initState() {
    super.initState();
    _loadDeviceCode();
    _loadInitialLockState();
  }

  Future<void> _loadInitialLockState() async {
    try {
      final cfg = await LicenseService.getTenantConfig();
      if (!mounted) return;
      if (cfg.pausedByAdmin && cfg.licenseKey.isNotEmpty) {
        setState(() {
          _isPausedAccount = true;
          if (_licenseCtrl.text.trim().isEmpty) {
            _licenseCtrl.text = cfg.licenseKey;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _recheckStatus() async {
    setState(() {
      _isLoading = true;
      _errorMsg = '';
    });
    final ok = await LicenseService.verifyLicenseCloudNow(
      timeout: const Duration(seconds: 8),
      notifyOnFailure: false,
    );
    if (!mounted) return;
    if (ok) {
      OwnerLiveSyncService.start();
      CloudSyncService().initDesktopLiveSync();
      context.go('/login');
    } else {
      setState(() {
        _isLoading = false;
        _errorMsg = LicenseService.lockReasonNotifier.value ??
            'الترخيص ما يزال موقوفاً أو غير مفعّل. تواصل مع المطور.';
      });
    }
  }

  @override
  void dispose() {
    _licenseCtrl.dispose();
    _branchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDeviceCode() async {
    try {
      final code = await LicenseService.getDeviceCode();
      if (mounted) setState(() => _deviceCode = code);
    } catch (_) {
      if (mounted) setState(() => _deviceCode = 'تعذر قراءة رمز الجهاز');
    }
  }

  void _copyDeviceCode() {
    final code = _deviceCode;
    if (code == null || code.isEmpty) return;
    Clipboard.setData(ClipboardData(text: code));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('تم نسخ رمز الجهاز ✓ أرسله للمطور لاستلام رمز التفعيل'),
        backgroundColor: Colors.green,
      ),
    );
  }

  Future<void> _activate() async {
    final license = _licenseCtrl.text.trim();
    final branch = _branchCtrl.text.trim();

    if (license.isEmpty) {
      setState(() => _errorMsg = 'الرجاء إدخال رمز التفعيل الخاص بالصيدلية');
      return;
    }

    if (_isMultiBranch && branch.isEmpty) {
      setState(() => _errorMsg = 'الرجاء إدخال رمز تفعيل الفرع');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMsg = '';
    });

    final result = await LicenseService.activateLicense(
      licenseKey: license,
      branchActivationKey: _isMultiBranch ? branch : null,
    );

    if (!mounted) return;

    if (result.ok) {
      // بدء خدمات المزامنة السحابية والربط مع تطبيق المدير وتثبيت مهمة الرفع الخلفي فور نجاح التفعيل
      OwnerLiveSyncService.start();
      CloudSyncService().initDesktopLiveSync();
      SupabaseCloudBackupService.ensureWindowsBackgroundUploaderInstalled();

      String activatedPharmacyName = 'صيدليتي';
      // مزامنة اسم الصيدلية المفعل في إعدادات الفواتير المحلية
      try {
        final cfg = await LicenseService.getTenantConfig();
        activatedPharmacyName = cfg.pharmacyName.trim().isNotEmpty ? cfg.pharmacyName.trim() : activatedPharmacyName;
        final settingsRepo = sl<SettingsRepository>();
        final currentSettings = await settingsRepo.load();
        await settingsRepo.save(
          currentSettings.copyWith(pharmacyName: cfg.pharmacyName),
        );
      } catch (_) {}

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message), backgroundColor: Colors.green),
      );

      // فحص وجود نسخة احتياطية سحابية معزولة لهذه الصيدلية/الفرع في Supabase لعرض خيار الاستعادة الفورية
      try {
        final cloudBackups = await SupabaseCloudBackupService.listAvailableCloudBackups();
        if (cloudBackups.isNotEmpty && mounted) {
          final restored = await CloudBackupRestoreDialog.show(
            context,
            pharmacyName: activatedPharmacyName,
            backups: cloudBackups,
            isDuringActivation: true,
          );
          if (restored) return; // سيغلق البرنامج لتطبيق البيانات المستعادة
        }
      } catch (_) {}

      final isFirstRunDone = await DeviceBranchManagerService.isFirstRunCompleted();
      if (!mounted) return;
      if (!isFirstRunDone) {
        context.go('/onboarding');
      } else {
        context.go('/login');
      }
    } else {
      setState(() {
        _isLoading = false;
        _errorMsg = result.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Container(
              width: 520,
              padding: const EdgeInsets.all(36),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 20,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.security, size: 56, color: AppColors.primary),
                  const SizedBox(height: 16),
                  const Text(
                    'تفعيل النظام',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'أرسل رمز الجهاز للمطور، ثم أدخل رمز التفعيل الذي تستلمه',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                  ValueListenableBuilder<String?>(
                    valueListenable: LicenseService.lockReasonNotifier,
                    builder: (_, reason, __) {
                      if (reason == null || reason.trim().isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Container(
                        margin: const EdgeInsets.only(top: 16),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.red.shade300),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.lock_rounded, color: Colors.red.shade700),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                reason,
                                style: TextStyle(
                                  color: Colors.red.shade900,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  if (_isPausedAccount) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _isLoading ? null : _recheckStatus,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('إعادة التحقق بعد إلغاء الإيقاف من الإدارة'),
                    ),
                  ],
                  const SizedBox(height: 24),

                  // الخطوة 1: رمز الجهاز
                  const Text(
                    '1. رمز هذا الجهاز',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.blue.shade200),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.computer, color: AppColors.primary, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _deviceCode == null
                              ? const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 10),
                                  child: LinearProgressIndicator(),
                                )
                              : Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: SelectableText(
                                    _deviceCode!,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: Color(0xFF0D47A1),
                                    ),
                                  ),
                                ),
                        ),
                        TextButton.icon(
                          onPressed: _deviceCode == null ? null : _copyDeviceCode,
                          icon: const Icon(Icons.copy, size: 18),
                          label: const Text('نسخ'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),

                  // الخطوة 2: رمز التفعيل
                  const Text(
                    '2. رمز التفعيل المستلم من المطور',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _licenseCtrl,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(
                      labelText: 'رمز تفعيل الصيدلية',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.vpn_key),
                    ),
                    onSubmitted: (_) => _isLoading ? null : _activate(),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Checkbox(
                        value: _isMultiBranch,
                        onChanged: (val) => setState(() => _isMultiBranch = val ?? false),
                      ),
                      const Text('تفعيل كفرع تابع (Multi-Branch)'),
                    ],
                  ),
                  if (_isMultiBranch) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _branchCtrl,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'رمز تفعيل الفرع',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.store),
                      ),
                    ),
                  ],
                  if (_errorMsg.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      _errorMsg,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
                    ),
                  ],
                  const SizedBox(height: 24),
                  ElevatedButton(
                    onPressed: _isLoading ? null : _activate,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: _isLoading
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.4),
                          )
                        : const Text('تفعيل وتأكيد', style: TextStyle(fontSize: 16, color: Colors.white)),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'للدعم الفني والتفعيل: م/عباد السويدي • م/محمد الصلوي  +967776065503',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
