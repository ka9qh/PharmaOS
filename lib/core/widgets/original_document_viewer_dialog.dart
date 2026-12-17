// عارض الصور الأصلية للفواتير والكشوفات (مع التكبير والطباعة) - PharmaOS
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class OriginalDocumentViewerDialog {
  static Future<void> show(
    BuildContext context, {
    required String imagePath,
    String title = 'الصورة الأصلية للمستند',
    String? subtitle,
  }) async {
    final file = File(imagePath);
    if (!await file.exists()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تعذر العثور على ملف الصورة في المسار: $imagePath'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return;
    }

    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: Dialog(
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          child: SizedBox(
            width: 860,
            height: 680,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFF0F172A),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.image_search_rounded, color: Colors.tealAccent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                            ),
                            if (subtitle != null && subtitle.isNotEmpty)
                              Text(subtitle, style: const TextStyle(color: Colors.white70, fontSize: 11)),
                          ],
                        ),
                      ),
                      FilledButton.icon(
                        icon: const Icon(Icons.print_rounded, size: 17),
                        label: const Text('طباعة الصورة الأصلية'),
                        style: FilledButton.styleFrom(backgroundColor: Colors.teal),
                        onPressed: () async {
                          try {
                            final bytes = await file.readAsBytes();
                            final doc = pw.Document();
                            final img = pw.MemoryImage(bytes);
                            doc.addPage(
                              pw.Page(
                                pageFormat: PdfPageFormat.a4,
                                margin: const pw.EdgeInsets.all(16),
                                build: (_) => pw.Center(
                                  child: pw.Image(img, fit: pw.BoxFit.contain),
                                ),
                              ),
                            );
                            await Printing.layoutPdf(onLayout: (_) async => doc.save());
                          } catch (e) {
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(content: Text('تعذرت الطباعة: $e'), backgroundColor: Colors.red),
                              );
                            }
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'إغلاق',
                        icon: const Icon(Icons.close, color: Colors.white),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Container(
                    color: const Color(0xFF1E293B),
                    child: InteractiveViewer(
                      minScale: 0.5,
                      maxScale: 5.0,
                      child: Center(
                        child: Image.file(
                          file,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => const Text(
                            'تعذر عرض الصورة',
                            style: TextStyle(color: Colors.white70),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  color: const Color(0xFFF8FAFC),
                  child: Row(
                    children: [
                      const Icon(Icons.zoom_in_rounded, size: 16, color: Colors.blueGrey),
                      const SizedBox(width: 6),
                      const Text('يمكنك التكبير والتصغير بعجلة الفأرة والسحب للمعاينة الدقيقة', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
                      const Spacer(),
                      Text(
                        imagePath.split(Platform.pathSeparator).last,
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// معاينة مصغّرة + زر «عرض الصورة الأصلية» قابلة للاستخدام داخل أي فاتورة أو كشف حساب
class OriginalDocumentThumbnailBadge extends StatelessWidget {
  final String? imagePath;
  final String title;
  final String? subtitle;
  final bool compact;

  const OriginalDocumentThumbnailBadge({
    super.key,
    required this.imagePath,
    this.title = 'الصورة الأصلية للفاتورة',
    this.subtitle,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final path = imagePath?.trim();
    if (path == null || path.isEmpty) return const SizedBox.shrink();
    final exists = File(path).existsSync();
    if (!exists) return const SizedBox.shrink();

    if (compact) {
      return Tooltip(
        message: 'عرض الصورة الأصلية (تكبير/طباعة)',
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => OriginalDocumentViewerDialog.show(
            context,
            imagePath: path,
            title: title,
            subtitle: subtitle,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.teal.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.teal.shade200),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Image.file(File(path), width: 22, height: 22, fit: BoxFit.cover),
                ),
                const SizedBox(width: 5),
                Text('صورة الفاتورة', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.teal.shade800)),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.teal.shade50.withOpacity(0.6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.teal.shade200),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(File(path), width: 58, height: 58, fit: BoxFit.cover),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Text(subtitle!, style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
                const Text('الصورة الأصلية محفوظة ومرتبطة بهذا السجل والأرشيف الإلكتروني', style: TextStyle(fontSize: 11, color: Colors.teal)),
              ],
            ),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.zoom_in_rounded, size: 17),
            label: const Text('عرض الصورة الأصلية'),
            style: FilledButton.styleFrom(backgroundColor: Colors.teal),
            onPressed: () => OriginalDocumentViewerDialog.show(
              context,
              imagePath: path,
              title: title,
              subtitle: subtitle,
            ),
          ),
        ],
      ),
    );
  }
}
