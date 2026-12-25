// بطاقة حالة المزامنة السحابية المقفلة للأمان + تعديل بيانات الصيدلية أونلاين - PharmaOS
// المزامنة السحابية مفعّلة إجبارياً ولا يمكن تعطيلها أو تعديل إعدادات السيرفر من قِبل المستخدم.
// تعديل بيانات الصيدلية (الاسم ورقم التواصل) متاح عند الاتصال بالإنترنت فقط ويُزامن مباشرة مع سوبا بيس.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/cloud_sync_service.dart';
import '../../../../core/services/license_service.dart';
import '../../domain/repositories/settings_repository.dart';
import '../providers/settings_provider.dart';

class CloudSyncCard extends ConsumerStatefulWidget {
  const CloudSyncCard({super.key});

  @override
  ConsumerState<CloudSyncCard> createState() => _CloudSyncCardState();
}

class _CloudSyncCardState extends ConsumerState<CloudSyncCard> {
  bool _isSyncing = false;
  bool _isTesting = false;
  bool? _isOnline;
  DateTime? _lastSyncTime;
  String _pharmacyName = '';
  String _serverStatus = 'جاري فحص الاتصال بالسحابة...';

  @override
  void initState() {
    super.initState();
    _loadSyncStatus();
  }

  Future<void> _loadSyncStatus() async {
    final lastTime = await CloudSyncService.getLastSyncTime();
    final tenant = await LicenseService.getTenantConfig();
    if (mounted) {
      setState(() {
        _lastSyncTime = lastTime;
        _pharmacyName = tenant.pharmacyName;
      });
    }
    await _testConnection(silent: true);
  }

  Future<void> _testConnection({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _isTesting = true;
        _serverStatus = 'جاري فحص الاتصال بالسحابة (Supabase)...';
      });
    }
    final res = await CloudSyncService.testCloudConnection();
    if (!mounted) return;
    setState(() {
      _isTesting = false;
      _isOnline = res.ok;
      _serverStatus = res.ok
          ? 'متصل بسحابة سوبا بيس بنجاح ✓'
          : 'غير متصل بالإنترنت حالياً (تُحفظ البيانات وتُزامن تلقائياً فور عودة النت)';
    });
  }

  Future<void> _performSync() async {
    setState(() {
      _isSyncing = true;
      _serverStatus = 'جاري المزامنة الشاملة مع سحابة سوبا بيس...';
    });

    final result = await CloudSyncService.triggerFullSync();
    final tenant = await LicenseService.getTenantConfig();
    await _testConnection(silent: true);

    if (mounted) {
      setState(() {
        _isSyncing = false;
        _pharmacyName = tenant.pharmacyName;
        _serverStatus = result.isSuccess
            ? 'تمت المزامنة الشاملة بنجاح ✓'
            : (result.message ?? 'تعذر الاتصال بالسحابة حالياً');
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

  Future<void> _showEditPharmacyProfileDialog() async {
    final tenant = await LicenseService.getTenantConfig();
    String currentName = tenant.pharmacyName;
    String currentPhone = '';
    if (sl.isRegistered<SettingsRepository>()) {
      final settings = await sl<SettingsRepository>().load();
      if (settings.pharmacyName.trim().isNotEmpty) {
        currentName = settings.pharmacyName.trim();
      }
      currentPhone = settings.pharmacyPhone.trim();
    }

    if (!mounted) return;
    final nameCtrl = TextEditingController(text: currentName);
    final phoneCtrl = TextEditingController(text: currentPhone);
    bool saving = false;
    String? errorMsg;

    await showDialog<void>(
      context: context,
      barrierDismissible: !saving,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Row(
            children: [
              Icon(Icons.storefront_rounded, color: Colors.teal),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'تعديل بيانات الصيدلية (متزامن مع سوبا بيس)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF86EFAC)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.wifi_protected_setup_rounded, color: Color(0xFF15803D), size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'هذا التعديل مرتبط بقاعدة البيانات السحابية (Supabase) ويتطلب اتصالاً بالإنترنت؛ يُحفظ الاسم والرقم مباشرة في السحابة وتطبيق المدير والنظام معاً بدون أي تعارض.',
                          style: TextStyle(fontSize: 11.5, color: Color(0xFF166534), height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtrl,
                  enabled: !saving,
                  decoration: const InputDecoration(
                    labelText: 'اسم الصيدلية الرسمي *',
                    prefixIcon: Icon(Icons.local_pharmacy_outlined),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: phoneCtrl,
                  enabled: !saving,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'رقم التواصل / الهاتف',
                    prefixIcon: Icon(Icons.phone_outlined),
                    border: OutlineInputBorder(),
                  ),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.error_outline, color: Color(0xFFDC2626), size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            errorMsg!,
                            style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.teal.shade700),
              icon: saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.cloud_upload_rounded, size: 18),
              label: Text(saving ? 'جاري المزامنة...' : 'حفظ ومزامنة أونلاين'),
              onPressed: saving
                  ? null
                  : () async {
                      setDialogState(() {
                        saving = true;
                        errorMsg = null;
                      });
                      final result = await CloudSyncService.updatePharmacyProfileOnline(
                        pharmacyName: nameCtrl.text,
                        pharmacyPhone: phoneCtrl.text,
                      );
                      if (!ctx.mounted) return;
                      if (result.ok) {
                        await ref.read(settingsNotifierProvider.notifier).load();
                        if (mounted) {
                          setState(() {
                            _pharmacyName = result.updatedName ?? nameCtrl.text.trim();
                            _isOnline = true;
                            _lastSyncTime = DateTime.now();
                            _serverStatus = 'تمت مزامنة بيانات الصيدلية بنجاح ✓';
                          });
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(result.message),
                              backgroundColor: Colors.teal.shade700,
                            ),
                          );
                        }
                      } else {
                        setDialogState(() {
                          saving = false;
                          errorMsg = result.message;
                        });
                        if (result.isOffline && mounted) {
                          setState(() => _isOnline = false);
                        }
                      }
                    },
            ),
          ],
        ),
      ),
    );

    nameCtrl.dispose();
    phoneCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final online = _isOnline == true;
    final statusColor = _isOnline == null
        ? Colors.blueGrey
        : (online ? Colors.teal : Colors.orange.shade700);
    final statusLabel = _isOnline == null
        ? 'جاري الفحص...'
        : (online ? 'متصل بالسيرفر' : 'أوفلاين — مزامنة تلقائية');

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
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          Chip(
                            label: Text(
                              statusLabel,
                              style: const TextStyle(fontSize: 10.5, color: Colors.white),
                            ),
                            backgroundColor: statusColor,
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _pharmacyName.isNotEmpty
                            ? '$_pharmacyName • $_serverStatus'
                            : _serverStatus,
                        style: TextStyle(
                          fontSize: 12,
                          color: online ? Colors.teal.shade700 : Colors.orange.shade800,
                        ),
                      ),
                      if (_lastSyncTime != null)
                        Text(
                          'آخر مزامنة ناجحة: ${DateFormat("yyyy-MM-dd HH:mm").format(_lastSyncTime!)}',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                        ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF6EE7B7)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_rounded, size: 14, color: Color(0xFF047857)),
                      SizedBox(width: 5),
                      Text(
                        'مفعّلة تلقائياً (محمية)',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF047857),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'المزامنة السحابية مفعّلة إجبارياً لحماية البيانات وربط تطبيق المدير والفروع.',
                  style: TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: _showEditPharmacyProfileDialog,
                      icon: const Icon(Icons.edit_note_rounded, size: 18, color: Colors.teal),
                      label: const Text(
                        'تعديل اسم الصيدلية والرقم',
                        style: TextStyle(fontWeight: FontWeight.w700, color: Colors.teal),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isTesting ? null : () => _testConnection(),
                      icon: const Icon(Icons.network_check, size: 17),
                      label: const Text('فحص الاتصال'),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.indigo.shade700,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: _isSyncing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : const Icon(Icons.sync_rounded, size: 18),
                      label: const Text('مزامنة سحابية الآن'),
                      onPressed: _isSyncing ? null : _performSync,
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
