// بطاقة حالة المزامنة السحابية المقفلة للأمان وفحص الاتصال الحقيقي - PharmaOS
// المزامنة السحابية مفعّلة إجبارياً ولا يمكن تعطيلها أو تعديل إعدادات السيرفر من قِبل المستخدم.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../../core/services/cloud_sync_service.dart';

class CloudSyncCard extends StatefulWidget {
  const CloudSyncCard({super.key});

  @override
  State<CloudSyncCard> createState() => _CloudSyncCardState();
}

class _CloudSyncCardState extends State<CloudSyncCard> {
  bool _isSyncing = false;
  bool _isTesting = false;
  bool? _isOnline;
  DateTime? _lastSyncTime;
  String _serverStatus = 'جاري فحص الاتصال بالسحابة...';

  @override
  void initState() {
    super.initState();
    _loadSyncStatus();
  }

  Future<void> _loadSyncStatus() async {
    final lastTime = await CloudSyncService.getLastSyncTime();
    if (mounted) {
      setState(() {
        _lastSyncTime = lastTime;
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
      _serverStatus = res.ok ? 'متصل بسحابة سوبا بيس بنجاح ✓' : 'غير متصل بالإنترنت حالياً (تُحفظ البيانات وتُزامن تلقائياً فور عودة النت)';
    });
  }

  Future<void> _performSync() async {
    setState(() {
      _isSyncing = true;
      _serverStatus = 'جاري المزامنة الشاملة مع سحابة سوبا بيس...';
    });

    final result = await CloudSyncService.triggerFullSync();
    await _testConnection(silent: true);

    if (mounted) {
      setState(() {
        _isSyncing = false;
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
                        style: TextStyle(fontSize: 12, color: online ? Colors.teal.shade700 : Colors.orange.shade800),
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
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'المزامنة السحابية مفعّلة إجبارياً ومؤمّنة لحماية بيانات الصيدلية وربط تطبيق المدير والفروع.',
                    style: TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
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
                  onPressed: _isSyncing ? null : _performSync,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
