// شاشة النسخ الاحتياطي والتقارير السحابية (تصميم فاتح بسيط + جدول كامل)
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';

class RemoteBackupReportsScreen extends StatefulWidget {
  final OwnerConfig config;

  const RemoteBackupReportsScreen({super.key, required this.config});

  @override
  State<RemoteBackupReportsScreen> createState() =>
      _RemoteBackupReportsScreenState();
}

class _RemoteBackupReportsScreenState extends State<RemoteBackupReportsScreen> {
  List<CloudBackupRecord> _records = [];
  bool _loading = true;
  bool _triggering = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final rows = await OwnerApiService.fetchBackupsHistory(widget.config);
    if (mounted) {
      setState(() {
        _records = rows;
        _loading = false;
      });
    }
  }

  Future<void> _triggerRemoteBackup() async {
    setState(() => _triggering = true);
    final ok = await OwnerApiService.sendRemoteCommand(
      cfg: widget.config,
      commandType: 'backup',
      payload: {'requested_at': DateTime.now().toIso8601String()},
    );
    if (!mounted) return;
    setState(() => _triggering = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'تم إرسال أمر النسخ الاحتياطي الفوري للنظام بنجاح'
              : 'تعذر إرسال الأمر — تحقق من الاتصال بالسحابة',
        ),
        backgroundColor: ok ? OwnerTheme.successGreen : OwnerTheme.dangerRed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(
          title: const Text('النسخ الاحتياطي السحابي'),
          actions: [
            ValueListenableBuilder<bool>(
              valueListenable: OwnerApiService.isCloudOnline,
              builder: (_, online, __) => Container(
                margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: online ? const Color(0xFFECFDF5) : const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                      size: 14,
                      color: online ? OwnerTheme.successGreen : OwnerTheme.accentAmber,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      online ? 'متصل' : 'أوفلاين',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: online ? OwnerTheme.successGreen : OwnerTheme.accentAmber,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: OwnerTheme.cardDecoration(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'نسخة احتياطية فورية لقاعدة بيانات الصيدلية',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'سياسة الأمان المفعّلة: آخر 14 نسخة محلية مضغوطة في مسار مخفي باللابتوب + آخر 3 أيام دوّارة على Supabase + تسليم إلزامي لبوت تليجرام عند إغلاق اليومية.',
                      style: TextStyle(fontSize: 12, color: OwnerTheme.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _triggering ? null : _triggerRemoteBackup,
                        icon: _triggering
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.cloud_upload_outlined),
                        label: Text(_triggering ? 'جاري الإرسال...' : 'تنفيذ نسخ احتياطي الآن'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'سجل النسخ الاحتياطية المسجلة:',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _records.isEmpty
                        ? const Center(child: Text('لا توجد نسخ احتياطية متزامنة بعد'))
                        : Container(
                            decoration: OwnerTheme.cardDecoration(),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.vertical,
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: DataTable(
                                  columns: const [
                                    DataColumn(label: Text('الملف')),
                                    DataColumn(label: Text('الحجم')),
                                    DataColumn(label: Text('النوع')),
                                    DataColumn(label: Text('الحالة')),
                                    DataColumn(label: Text('التاريخ')),
                                  ],
                                  rows: _records
                                      .map((r) => DataRow(cells: [
                                            DataCell(Text(r.fileName, style: const TextStyle(fontWeight: FontWeight.w600))),
                                            DataCell(Text(r.fileSize)),
                                            DataCell(Text(r.backupType)),
                                            DataCell(Text(
                                              r.status,
                                              style: TextStyle(
                                                color: r.status == 'completed'
                                                    ? OwnerTheme.successGreen
                                                    : OwnerTheme.accentAmber,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            )),
                                            DataCell(Text(DateFormat('yyyy/MM/dd HH:mm').format(r.createdAt))),
                                          ]))
                                      .toList(),
                                ),
                              ),
                            ),
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
