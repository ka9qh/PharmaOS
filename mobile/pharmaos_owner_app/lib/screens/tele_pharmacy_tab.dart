// شاشة الروشتات والاستشارات الطبية الفورية (تصميم فاتح بسيط)
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';
import 'prescription_viewer_screen.dart';

class TelePharmacyTab extends StatefulWidget {
  final OwnerConfig config;

  const TelePharmacyTab({super.key, required this.config});

  @override
  State<TelePharmacyTab> createState() => _TelePharmacyTabState();
}

class _TelePharmacyTabState extends State<TelePharmacyTab> {
  List<TeleConsultation> _list = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final data = await OwnerApiService.fetchConsultations(widget.config);
    if (mounted) {
      setState(() {
        _list = data;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(
          title: Text('استشارات الروشتات الفورية (${_list.length})'),
          actions: [
            IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _list.isEmpty
                ? const Center(child: Text('لا توجد استشارات أو روشتات مرسلة حالياً'))
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: _list.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        final c = _list[i];
                        final isReplied = c.status == 'replied' || c.status == 'resolved';
                        return InkWell(
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => PrescriptionViewerScreen(
                                  config: widget.config,
                                  consultation: c,
                                ),
                              ),
                            );
                            _load();
                          },
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: OwnerTheme.cardDecoration(),
                            child: Row(
                              children: [
                                if (c.imageBytes != null)
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.memory(
                                      c.imageBytes!,
                                      width: 58,
                                      height: 58,
                                      fit: BoxFit.cover,
                                    ),
                                  )
                                else
                                  Container(
                                    width: 58,
                                    height: 58,
                                    decoration: BoxDecoration(
                                      color: OwnerTheme.primaryTealSoft,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(Icons.medical_information_outlined, color: OwnerTheme.primaryTeal),
                                  ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(c.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                                      const SizedBox(height: 2),
                                      Text(
                                        'المرسل: ${c.senderName}${c.patientName.isNotEmpty ? ' • المريض: ${c.patientName}' : ''}',
                                        style: const TextStyle(fontSize: 11.5, color: OwnerTheme.textSecondary),
                                      ),
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: (isReplied ? OwnerTheme.successGreen : OwnerTheme.accentAmber).withOpacity(0.12),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              isReplied ? 'تم الرد' : 'قيد الانتظار',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: isReplied ? OwnerTheme.successGreen : OwnerTheme.accentAmber,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            DateFormat('MM/dd HH:mm').format(c.createdAt),
                                            style: const TextStyle(fontSize: 11, color: OwnerTheme.textMuted),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.chevron_left),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
      ),
    );
  }
}
