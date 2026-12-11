// بطاقة إدارة المزامنة السحابية وقاعدة بيانات Supabase وفحص الاتصال الحقيقي - PharmaOS
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../../core/services/license_service.dart';
import '../../domain/repositories/settings_repository.dart';

class CloudSyncCard extends StatefulWidget {
  const CloudSyncCard({super.key});

  @override
  State<CloudSyncCard> createState() => _CloudSyncCardState();
}

class _CloudSyncCardState extends State<CloudSyncCard> {
  final _pharmacyNameCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _keyCtrl = TextEditingController();

  bool _isSyncEnabled = true;
  bool _isSyncing = false;
  bool _isTesting = false;
  bool _isGeneratingTenant = false;
  bool? _isOnline;
  bool _isDnsError = false;
  bool _showServerFields = false;
  String _activeLicenseKey = 'PHARMAOS-COMMERCIAL-LIFETIME';
  String _activeLicenseType = 'single';
  String _activePharmacyId = '2';
  DateTime? _lastSyncTime;
  String _serverStatus = 'جاري فحص الاتصال بالسيرفر...';

  @override
  void initState() {
    super.initState();
    _loadSyncStatus();
  }

  @override
  void dispose() {
    _pharmacyNameCtrl.dispose();
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSyncStatus() async {
    final enabled = await CloudSyncService.isCloudSyncEnabled();
    final lastTime = await CloudSyncService.getLastSyncTime();
    final url = await CloudSyncService.getSupabaseUrl();
    final key = await CloudSyncService.getSupabaseAnonKey();
    final tenant = await LicenseService.getTenantConfig();

    String pharmacyName = tenant.pharmacyName;
    try {
      if (sl.isRegistered<SettingsRepository>()) {
        final s = await sl<SettingsRepository>().load();
        if (s.pharmacyName.trim().isNotEmpty) {
          pharmacyName = s.pharmacyName.trim();
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _isSyncEnabled = enabled;
        _lastSyncTime = lastTime;
        _urlCtrl.text = url;
        _keyCtrl.text = key;
        _pharmacyNameCtrl.text = pharmacyName;
        _activeLicenseKey = tenant.licenseKey;
        _activeLicenseType = tenant.licenseType;
        _activePharmacyId = tenant.pharmacyId;
      });
    }
    await _testConnection(silent: true);
  }

  Future<void> _testConnection({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _isTesting = true;
        _serverStatus = 'جاري فحص الاتصال بسيرفر Supabase...';
      });
    }
    final res = await CloudSyncService.testCloudConnection();
    if (!mounted) return;
    setState(() {
      _isTesting = false;
      _isOnline = res.ok;
      _isDnsError = res.isDnsError;
      _serverStatus = res.message;
    });
  }

  Future<void> _saveSettingsAndTest() async {
    final newName = _pharmacyNameCtrl.text.trim();
    final newUrl = _urlCtrl.text.trim();
    final newKey = _keyCtrl.text.trim();

    if (newUrl.startsWith('http')) {
      await CloudSyncService.setCustomSupabaseConfig(newUrl, newKey);
    }

    if (newName.isNotEmpty) {
      final tenant = await LicenseService.getTenantConfig();
      await LicenseService.saveTenantConfig(tenant.copyWith(pharmacyName: newName));
      try {
        if (sl.isRegistered<SettingsRepository>()) {
          final repo = sl<SettingsRepository>();
          final current = await repo.load();
          await repo.save(current.copyWith(pharmacyName: newName));
        }
      } catch (_) {}
    }

    await _testConnection();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isOnline == true
              ? 'تم حفظ الإعدادات وتأكيد الاتصال السحابي بنجاح'
              : _serverStatus),
          backgroundColor: _isOnline == true ? Colors.teal : Colors.orange.shade800,
        ),
      );
    }
  }

  Future<void> _showCreateUniquePharmacyDialog() async {
    final nameCtrl = TextEditingController(text: _pharmacyNameCtrl.text.trim());
    String selectedType = _activeLicenseType == 'multi_branch' ? 'multi_branch' : 'single';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('توليد ترخيص وهوية معزولة لهذه الصيدلية'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'سيتم إنشاء سجل صيدلية مستقل برقم pharmacy_id ومفتاح ترخيص فريد في Supabase لعزل بياناتها تماماً عن أي صيدلية أخرى.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'الاسم الرسمي للصيدلية',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: selectedType,
                decoration: const InputDecoration(
                  labelText: 'نوع الترخيص',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'single',
                    child: Text('صيدلية فردية (عدة أجهزة كاشير بدون فروع)'),
                  ),
                  DropdownMenuItem(
                    value: 'multi_branch',
                    child: Text('صيدلية متعددة الفروع (فروع وأجهزة متعددة)'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setS(() => selectedType = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('إنشاء وتفعيل الآن'),
            ),
          ],
        ),
      ),
    );

    final chosenName = nameCtrl.text.trim();
    nameCtrl.dispose();
    if (confirmed != true || chosenName.isEmpty) return;

    setState(() => _isGeneratingTenant = true);
    final res = await LicenseService.registerNewUniquePharmacy(
      pharmacyName: chosenName,
      licenseType: selectedType,
    );
    if (!mounted) return;
    setState(() => _isGeneratingTenant = false);

    if (res.ok && res.config != null) {
      await _loadSyncStatus();
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: res.ok ? Colors.teal : Colors.red.shade700,
        ),
      );
    }
  }

  Future<void> _performSync() async {
    setState(() {
      _isSyncing = true;
      _serverStatus = 'جاري المزامنة الشاملة مع سيرفر Supabase...';
    });

    final result = await CloudSyncService.triggerFullSync();
    await _testConnection(silent: true);

    if (mounted) {
      setState(() {
        _isSyncing = false;
        _serverStatus = result.isSuccess
            ? 'تمت المزامنة الشاملة بنجاح'
            : (result.message ?? 'تعذر الاتصال بالسيرفر');
        if (result.isSuccess) _lastSyncTime = DateTime.now();
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message ?? 'اكتملت المزامنة'),
          backgroundColor: result.isSuccess ? Colors.teal : Colors.orange.shade800,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final online = _isOnline == true;
    final statusColor = _isOnline == null
        ? Colors.blueGrey
        : (online ? Colors.teal : Colors.red.shade700);
    final statusLabel = _isOnline == null
        ? 'جاري الفحص...'
        : (online ? 'متصل بالسيرفر' : 'غير متصل / السيرفر متوقف');

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.blueGrey.shade200),
      ),
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                    color: statusColor,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'المزامنة السحابية وتعدد الفروع (Supabase Cloud Sync)',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                          ),
                          Chip(
                            label: Text(statusLabel, style: const TextStyle(fontSize: 10.5, color: Colors.white)),
                            backgroundColor: statusColor,
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _serverStatus,
                        style: TextStyle(fontSize: 12, color: online ? Colors.teal.shade700 : Colors.red.shade700),
                      ),
                      if (_lastSyncTime != null)
                        Text(
                          'آخر مزامنة ناجحة: ${DateFormat("yyyy-MM-dd HH:mm").format(_lastSyncTime!)}',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                        ),
                    ],
                  ),
                ),
                Switch(
                  value: _isSyncEnabled,
                  activeColor: Colors.teal,
                  onChanged: (val) async {
                    setState(() => _isSyncEnabled = val);
                    await CloudSyncService.setCloudSyncEnabled(val);
                  },
                ),
              ],
            ),
            if (_activeLicenseKey == 'PHARMAOS-COMMERCIAL-LIFETIME') ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.blue.shade200),
                ),
                child: Row(
                  children: [
                    Icon(Icons.verified_user_outlined, color: Colors.blue.shade800, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'الصيدلية تعمل حالياً بالرمز التجريبي الافتراضي (#$_activePharmacyId). لتسليم النظام لأكثر من صيدلية بعزل تام، أنشئ لها ترخيصاً فريداً الآن.',
                        style: TextStyle(fontSize: 12, color: Colors.blue.shade900),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: _isGeneratingTenant ? null : _showCreateUniquePharmacyDialog,
                      child: Text(_isGeneratingTenant ? 'جاري الإنشاء...' : 'توليد ترخيص فريد'),
                    ),
                  ],
                ),
              ),
            ],
            if (_isDnsError) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.amber.shade300),
                ),
                child: const Text(
                  'تنبيه: عنوان السيرفر السحابي لا يستجيب (Failed host lookup). يعني ذلك أن مشروع Supabase متوقف مؤقتاً (Paused) أو تغير رابطه. افتح لوحة Supabase واضغط Restore Project، أو عدّل رابط المشروع أدناه ثم اضغط حفظ وفحص.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF92400E)),
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'الرابط السحابي النشط: ${_urlCtrl.text}',
                    style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton.icon(
                  onPressed: () => setState(() => _showServerFields = !_showServerFields),
                  icon: Icon(_showServerFields ? Icons.expand_less : Icons.tune, size: 17),
                  label: const Text('تعديل اسم الصيدلية / السيرفر'),
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  onPressed: _isTesting ? null : () => _testConnection(),
                  icon: const Icon(Icons.network_check, size: 17),
                  label: const Text('فحص الاتصال'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.indigo.shade700,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: _isSyncing
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.sync_rounded, size: 18),
                  label: const Text('مزامنة سحابية الآن'),
                  onPressed: (_isSyncing || !_isSyncEnabled) ? null : _performSync,
                ),
              ],
            ),
            if (_showServerFields) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _pharmacyNameCtrl,
                decoration: const InputDecoration(
                  labelText: 'الاسم الرسمي للصيدلية (يظهر في تطبيق المدير والباركود)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'رابط مشروع Supabase URL',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _keyCtrl,
                decoration: const InputDecoration(
                  labelText: 'مفتاح Supabase Anon Key',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: _isTesting ? null : _saveSettingsAndTest,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('حفظ الاسم وإعدادات السيرفر وفحص الاتصال'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
