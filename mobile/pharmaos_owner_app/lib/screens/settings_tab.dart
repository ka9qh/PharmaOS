// شاشة إعدادات الاتصال والحساب لتطبيق المدير (بسيطة فاتحة بدون صور شعار)
import 'package:flutter/material.dart';
import '../config/supabase_config.dart';
import '../models/models.dart';
import '../services/app_updater_service.dart';
import '../services/catalog_db_service.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';
import 'login_screen.dart';

class SettingsTab extends StatefulWidget {
  final OwnerConfig config;

  const SettingsTab({super.key, required this.config});

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _keyCtrl;
  late final TextEditingController _pharmacyIdCtrl;
  late final TextEditingController _branchIdCtrl;
  CatalogStats? _stats;
  bool _testing = false;
  bool _checkingUpdate = false;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(
      text: widget.config.supabaseUrl.isNotEmpty
          ? widget.config.supabaseUrl
          : SupabaseConfig.url,
    );
    _keyCtrl = TextEditingController(
      text: widget.config.supabaseKey.isNotEmpty
          ? widget.config.supabaseKey
          : SupabaseConfig.anonKey,
    );
    _pharmacyIdCtrl = TextEditingController(text: '${widget.config.pharmacyId}');
    _branchIdCtrl = TextEditingController(text: '${widget.config.branchId}');
    CatalogDbService.getStats().then((s) {
      if (mounted) setState(() => _stats = s);
    });
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    _pharmacyIdCtrl.dispose();
    _branchIdCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAndTest() async {
    setState(() => _testing = true);
    final updated = OwnerConfig(
      pharmacyId: int.tryParse(_pharmacyIdCtrl.text.trim()) ?? widget.config.pharmacyId,
      branchId: int.tryParse(_branchIdCtrl.text.trim()) ?? widget.config.branchId,
      pharmacyName: widget.config.pharmacyName,
      licenseKey: widget.config.licenseKey,
      licenseType: widget.config.licenseType,
      supabaseUrl: _urlCtrl.text.trim(),
      supabaseKey: _keyCtrl.text.trim(),
    );
    await OwnerApiService.saveConfig(updated);
    final res = await OwnerApiService.testConnection(updated);
    if (!mounted) return;
    setState(() => _testing = false);

    final ok = res != null && res['ok'] == true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'تم الحفظ والاتصال بالسيرفر السحابي بنجاح'
              : 'تم حفظ الإعدادات، ولكن تعذر الوصول للسيرفر: ${res?['error'] ?? ''}',
        ),
        backgroundColor: ok ? OwnerTheme.successGreen : OwnerTheme.accentAmber,
      ),
    );
  }

  Future<void> _checkUpdates() async {
    setState(() => _checkingUpdate = true);
    final update = await AppUpdaterService.checkForUpdates();
    if (!mounted) return;
    setState(() => _checkingUpdate = false);
    if (update != null) {
      AppUpdaterService.showUpdateDialog(context, update);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أنت تستخدم أحدث إصدار من تطبيق المدير')),
      );
    }
  }

  Future<void> _logout() async {
    await OwnerApiService.clearConfig();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _stats;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(title: const Text('الإعدادات وحالة الاتصال')),
        body: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: OwnerTheme.cardDecoration(),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: OwnerTheme.primaryTealSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.admin_panel_settings_outlined, color: OwnerTheme.primaryTeal, size: 28),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.config.pharmacyName, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                        Text(
                          'مفتاح الترخيص: ${widget.config.licenseKey}',
                          style: const TextStyle(fontSize: 12, color: OwnerTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (s != null)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: OwnerTheme.cardDecoration(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('قاعدة البيانات المدمجة داخل التطبيق', style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text(
                      'الأدوية: ${s.medicinesCount} • الشركات: ${s.companiesCount} • الموردين: ${s.suppliersCount} • التصنيفات: ${s.categoriesCount}',
                      style: const TextStyle(fontSize: 12.5, color: OwnerTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: OwnerTheme.cardDecoration(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('إعدادات الربط السحابي (Supabase)', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _pharmacyIdCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'رقم الصيدلية'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _branchIdCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'رقم الفرع'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _urlCtrl,
                    decoration: const InputDecoration(labelText: 'رابط Supabase URL'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _keyCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'مفتاح Anon Key'),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _testing ? null : _saveAndTest,
                      icon: const Icon(Icons.network_check),
                      label: Text(_testing ? 'جاري الفحص...' : 'حفظ وفحص الاتصال الآن'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _checkingUpdate ? null : _checkUpdates,
              icon: const Icon(Icons.system_update_outlined),
              label: Text(_checkingUpdate ? 'جاري الفحص...' : 'فحص توفر تحديث جديد للتطبيق'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: OwnerTheme.dangerRed,
                side: BorderSide(color: OwnerTheme.dangerRed.withOpacity(0.4)),
              ),
              onPressed: _logout,
              icon: const Icon(Icons.logout_rounded),
              label: const Text('تسجيل الخروج وتبديل الصيدلية'),
            ),
          ],
        ),
      ),
    );
  }
}
