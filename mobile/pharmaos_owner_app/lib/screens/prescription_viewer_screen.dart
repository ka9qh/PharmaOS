// شاشة معاينة الروشتة والرد الطبي واختيار الأدوية من دليل الـ 33,558 دواء
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/catalog_db_service.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';

class PrescriptionViewerScreen extends StatefulWidget {
  final OwnerConfig config;
  final TeleConsultation consultation;

  const PrescriptionViewerScreen({
    super.key,
    required this.config,
    required this.consultation,
  });

  @override
  State<PrescriptionViewerScreen> createState() =>
      _PrescriptionViewerScreenState();
}

class _PrescriptionViewerScreenState extends State<PrescriptionViewerScreen> {
  late final TextEditingController _replyCtrl;
  final List<String> _suggested = [];
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _replyCtrl = TextEditingController(text: widget.consultation.ownerReply ?? '');
    _suggested.addAll(widget.consultation.suggestedMedicines);
  }

  @override
  void dispose() {
    _replyCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickMedicineFromCatalog() async {
    final searchCtrl = TextEditingController();
    var results = await CatalogDbService.searchMedicines(limit: 30);
    if (!mounted) return;
    final picked = await showDialog<CatalogMedicineRow>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('اقتراح دواء من الدليل (33,558)', style: TextStyle(fontSize: 15)),
            content: SizedBox(
              width: 340,
              height: 360,
              child: Column(
                children: [
                  TextField(
                    controller: searchCtrl,
                    decoration: const InputDecoration(
                      hintText: 'ابحث باسم الدواء أو المادة العلمية...',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (v) async {
                      final r = await CatalogDbService.searchMedicines(query: v, limit: 30);
                      setS(() => results = r);
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.separated(
                      itemCount: results.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final m = results[i];
                        return ListTile(
                          dense: true,
                          title: Text(m.nameAr, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text('${m.nameEn} • ${m.sellingPrice} ر.ي'),
                          onTap: () => Navigator.pop(ctx, m),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    searchCtrl.dispose();
    if (picked != null && mounted && !_suggested.contains(picked.nameAr)) {
      setState(() => _suggested.add(picked.nameAr));
    }
  }

  Future<void> _sendReply() async {
    if (_replyCtrl.text.trim().isEmpty && _suggested.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى كتابة الرد أو اختيار الأدوية المقترحة')),
      );
      return;
    }
    setState(() => _sending = true);
    final ok = await OwnerApiService.replyToConsultation(
      cfg: widget.config,
      consultationId: widget.consultation.id,
      ownerReply: _replyCtrl.text.trim(),
      suggestedMedicines: _suggested,
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم إرسال قراءة الروشتة والأدوية للكاشير بنجاح'),
          backgroundColor: OwnerTheme.successGreen,
        ),
      );
      Navigator.pop(context);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر إرسال الرد — تحقق من الاتصال'),
          backgroundColor: OwnerTheme.dangerRed,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.consultation;
    final bytes = c.imageBytes;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(title: Text(c.title)),
        body: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            Container(
              height: 300,
              decoration: OwnerTheme.cardDecoration(),
              clipBehavior: Clip.antiAlias,
              child: bytes != null
                  ? InteractiveViewer(
                      maxScale: 5.0,
                      child: Image.memory(bytes, fit: BoxFit.contain),
                    )
                  : const Center(
                      child: Text('لا توجد صورة مرفقة لهذه الاستشارة'),
                    ),
            ),
            const SizedBox(height: 12),
            if (c.notes.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: OwnerTheme.cardDecoration(),
                child: Text('ملاحظات الصيدلي: ${c.notes}'),
              ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: OwnerTheme.cardDecoration(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('الأدوية المقترحة للروشتة:', style: TextStyle(fontWeight: FontWeight.w800)),
                      OutlinedButton.icon(
                        onPressed: _pickMedicineFromCatalog,
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('إضافة دواء'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_suggested.isEmpty)
                    const Text('لم يتم إضافة أدوية بعد', style: TextStyle(color: OwnerTheme.textMuted, fontSize: 12))
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _suggested
                          .map((m) => Chip(
                                label: Text(m),
                                onDeleted: () => setState(() => _suggested.remove(m)),
                              ))
                          .toList(),
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _replyCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'توجيهات المدير والجرعات للصيدلي',
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _sending ? null : _sendReply,
                      icon: const Icon(Icons.send_rounded),
                      label: Text(_sending ? 'جاري الإرسال...' : 'اعتماد وإرسال الرد للكاشير'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
