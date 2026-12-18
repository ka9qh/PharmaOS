import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/app_route_registry.dart';
import '../../../../app/app_router.dart';
import '../../../../core/di/service_locator.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../pos/presentation/providers/pos_provider.dart';
import '../../../needed_items/presentation/screens/needed_items_screen.dart';

import '../providers/ai_chat_provider.dart';

class ChatBubble extends ConsumerWidget {
  final AiChatMessage message;
  const ChatBubble({super.key, required this.message});

  Future<void> _handleAction(BuildContext context, WidgetRef ref, AiAction action, int index) async {
    // السماح بإعادة الضغط على أزرار التنقل، ومنع تكرار الإضافة للسلة فقط
    if (action.isExecuted && action.type == AiActionType.addToCart) return;

    try {
      if (action.type == AiActionType.addToCart && action.medicineId != null) {
        final medRepo = sl<MedicinesRepository>();
        final med = await medRepo.getById(action.medicineId!);
        if (med != null) {
          final unitPrice = action.price ?? med.sellingPrice;
          await ref.read(posNotifierProvider.notifier).addMedicineWithQuantity(
                med,
                action.quantity,
                med.unit,
                1,
                unitPrice,
              );

          await ref.read(aiChatNotifierProvider.notifier).markActionExecuted(message.id, index);

          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  '✅ تمت إضافة "${action.medicineName ?? med.nameAr}" (${action.quantity} ${med.unit}) لسلة المبيعات بنجاح!',
                  textDirection: TextDirection.rtl,
                ),
                backgroundColor: const Color(0xFF059669),
                duration: const Duration(seconds: 3),
              ),
            );
          }
        } else {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('⚠️ لم يتم العثور على سجل الدواء في قاعدة البيانات'),
                backgroundColor: Colors.orange,
              ),
            );
          }
        }
      } else if (action.type == AiActionType.navigate && action.targetScreen != null) {
        final routeEntry = AppRouteRegistry.resolve(action.targetScreen!);
        if (!context.mounted) return;

        // إغلاق نافذة المستشار العائم أولاً قبل الانتقال للشاشة
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }

        final targetPath = routeEntry?.routePath ?? '/dashboard';
        final rootCtx = AppRouter.rootNavigatorKey.currentContext;
        if (rootCtx != null && rootCtx.mounted) {
          if (routeEntry?.useGoInsteadOfPush == true) {
            rootCtx.go(targetPath);
          } else {
            rootCtx.push(targetPath);
          }
        }
      } else if (action.type == AiActionType.createPurchaseOrder) {
        await ref.read(aiChatNotifierProvider.notifier).markActionExecuted(message.id, index);
        if (context.mounted) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NeededItemsScreen()));
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('حدث خطأ أثناء تنفيذ الأمر: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isUser = message.isUser;
    final timeStr =
        '${message.timestamp.hour.toString().padLeft(2, '0')}:${message.timestamp.minute.toString().padLeft(2, '0')}';

    return Align(
      alignment: isUser ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
        margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isUser ? const Color(0xFF2563EB) : Colors.white,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isUser ? 2 : 16),
            bottomRight: Radius.circular(isUser ? 16 : 2),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
          border: isUser ? null : Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // ترويسة الرسالة مع الشعار والوقت
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isUser ? Icons.person : Icons.medical_services_rounded,
                  size: 14,
                  color: isUser ? Colors.white70 : const Color(0xFF0D9488),
                ),
                const SizedBox(width: 6),
                Text(
                  isUser ? 'الصيدلي' : 'المستشار الطبي والدوائي (Gemini AI)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isUser ? Colors.white70 : const Color(0xFF0F766E),
                  ),
                ),
                const Spacer(),
                Text(
                  timeStr,
                  style: TextStyle(
                    fontSize: 10,
                    color: isUser ? Colors.white60 : Colors.grey.shade500,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // نص الرسالة المنسّق (يدعم الجداول الكاملة والخط العريض بدون إظهار رموز ** أو `)
            _RichArabicMarkdownBody(
              text: message.cleanDisplayText,
              isUser: isUser,
            ),

            // الأوامر والإجراءات التفاعلية (Action Cards)
            if (message.actions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.bolt, size: 14, color: Color(0xFFF59E0B)),
                        SizedBox(width: 4),
                        Text(
                          'أوامر وإجراءات سريعة مقترحة:',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF475569)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: message.actions.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final action = entry.value;

                        final isExecuted = action.isExecuted && action.type != AiActionType.navigate;
                        final color = isExecuted
                            ? const Color(0xFF10B981)
                            : (action.type == AiActionType.addToCart
                                ? const Color(0xFF0D9488)
                                : const Color(0xFF2563EB));

                        return ActionChip(
                          avatar: Icon(
                            isExecuted
                                ? Icons.check_circle
                                : (action.type == AiActionType.addToCart
                                    ? Icons.add_shopping_cart
                                    : Icons.open_in_new_rounded),
                            size: 16,
                            color: isExecuted ? Colors.white : color,
                          ),
                          label: Text(
                            isExecuted ? '${action.title} (تم التنفيذ ✅)' : action.title,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: isExecuted ? Colors.white : color,
                            ),
                          ),
                          backgroundColor: isExecuted ? const Color(0xFF059669) : color.withValues(alpha: 0.1),
                          side: BorderSide(color: color.withValues(alpha: 0.45)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          onPressed: isExecuted ? null : () => _handleAction(context, ref, action, idx),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class ChatSuggestionChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const ChatSuggestionChip({super.key, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
      backgroundColor: const Color(0xFFF1F5F9),
      side: const BorderSide(color: Color(0xFFCBD5E1)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onPressed: onTap,
    );
  }
}

/// عارض Markdown عربي احترافي شبيه بـ Google Gemini:
/// يحوّل الجداول (`| ... |`) إلى جداول Flutter تفاعلية قابلة للتمرير، ويزيل رموز `**` و `` ` `` مع تنسيقها بخط عريض وشارات أنيقة.
class _RichArabicMarkdownBody extends StatelessWidget {
  final String text;
  final bool isUser;

  const _RichArabicMarkdownBody({
    required this.text,
    required this.isUser,
  });

  @override
  Widget build(BuildContext context) {
    final baseColor = isUser ? Colors.white : const Color(0xFF1E293B);
    final lines = text.split('\n');
    final widgets = <Widget>[];
    final textBuffer = <String>[];

    void flushTextBuffer() {
      if (textBuffer.isEmpty) return;
      final chunk = textBuffer.join('\n').trimRight();
      textBuffer.clear();
      if (chunk.isEmpty) return;
      widgets.add(_buildFormattedParagraphs(chunk, baseColor));
    }

    int i = 0;
    while (i < lines.length) {
      final line = lines[i].trim();
      final isTableStart = line.startsWith('|') &&
          line.endsWith('|') &&
          i + 1 < lines.length &&
          RegExp(r'^\|[\s:\-\|]+\|$').hasMatch(lines[i + 1].trim());

      if (isTableStart) {
        flushTextBuffer();
        final tableLines = <String>[lines[i].trim()];
        i += 2; // skip separator |---|---|
        while (i < lines.length && lines[i].trim().startsWith('|') && lines[i].trim().endsWith('|')) {
          tableLines.add(lines[i].trim());
          i++;
        }
        widgets.add(_buildMarkdownTable(tableLines));
      } else {
        textBuffer.add(lines[i]);
        i++;
      }
    }
    flushTextBuffer();

    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: widgets,
      ),
    );
  }

  Widget _buildFormattedParagraphs(String chunk, Color baseColor) {
    final lines = chunk.split('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: lines.map((rawLine) {
        var line = rawLine;
        double fontSize = 13.5;
        FontWeight defaultWeight = FontWeight.normal;

        final trimmed = line.trimLeft();
        if (trimmed.startsWith('### ')) {
          line = trimmed.substring(4);
          fontSize = 14.2;
          defaultWeight = FontWeight.bold;
        } else if (trimmed.startsWith('## ')) {
          line = trimmed.substring(3);
          fontSize = 15.0;
          defaultWeight = FontWeight.bold;
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Text.rich(
            TextSpan(
              children: _parseInlineSpans(
                line,
                baseColor: baseColor,
                fontSize: fontSize,
                defaultWeight: defaultWeight,
              ),
            ),
            textDirection: TextDirection.rtl,
          ),
        );
      }).toList(),
    );
  }

  List<InlineSpan> _parseInlineSpans(
    String input, {
    required Color baseColor,
    required double fontSize,
    required FontWeight defaultWeight,
  }) {
    final spans = <InlineSpan>[];
    final pattern = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`|\*(.+?)\*');
    int lastEnd = 0;

    for (final match in pattern.allMatches(input)) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(
          text: input.substring(lastEnd, match.start),
          style: TextStyle(fontSize: fontSize, height: 1.55, color: baseColor, fontWeight: defaultWeight),
        ));
      }
      final boldText = match.group(1);
      final codeText = match.group(2);
      final italicText = match.group(3);

      if (boldText != null) {
        spans.add(TextSpan(
          text: boldText,
          style: TextStyle(
            fontSize: fontSize,
            height: 1.55,
            color: isUser ? Colors.white : const Color(0xFF0F172A),
            fontWeight: FontWeight.w800,
          ),
        ));
      } else if (codeText != null) {
        spans.add(TextSpan(
          text: ' $codeText ',
          style: TextStyle(
            fontSize: fontSize - 0.8,
            height: 1.5,
            fontWeight: FontWeight.w700,
            color: isUser ? Colors.white : const Color(0xFF0F766E),
            backgroundColor: isUser
                ? Colors.white.withValues(alpha: 0.16)
                : const Color(0xFFCCFBF1).withValues(alpha: 0.55),
          ),
        ));
      } else if (italicText != null) {
        spans.add(TextSpan(
          text: italicText,
          style: TextStyle(
            fontSize: fontSize,
            height: 1.55,
            color: baseColor,
            fontStyle: FontStyle.italic,
          ),
        ));
      }
      lastEnd = match.end;
    }

    if (lastEnd < input.length) {
      spans.add(TextSpan(
        text: input.substring(lastEnd),
        style: TextStyle(fontSize: fontSize, height: 1.55, color: baseColor, fontWeight: defaultWeight),
      ));
    }
    return spans;
  }

  List<String> _splitTableRow(String line) {
    final trimmed = line.trim();
    final inner = trimmed.substring(1, trimmed.length - 1);
    return inner.split('|').map((c) => c.trim().replaceAll('**', '')).toList();
  }

  Widget _buildMarkdownTable(List<String> tableLines) {
    if (tableLines.isEmpty) return const SizedBox.shrink();
    final headers = _splitTableRow(tableLines.first);
    final rows = tableLines.skip(1).map(_splitTableRow).toList();

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFCBD5E1)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 34,
          dataRowMinHeight: 30,
          dataRowMaxHeight: 44,
          columnSpacing: 14,
          horizontalMargin: 10,
          headingRowColor: WidgetStateProperty.all(const Color(0xFF0F766E)),
          columns: headers
              .map(
                (h) => DataColumn(
                  label: Text(
                    h,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              )
              .toList(),
          rows: rows.asMap().entries.map((entry) {
            final rIdx = entry.key;
            final cells = entry.value;
            final isSummaryRow = rIdx == rows.length - 1 &&
                cells.any((c) => c.contains('المجموع') || c.contains('الإجمالي') || c.contains('صافي'));
            final padded = List<String>.generate(
              headers.length,
              (c) => c < cells.length ? cells[c] : '-',
            );
            return DataRow(
              color: WidgetStateProperty.all(
                isSummaryRow
                    ? const Color(0xFFF0FDFA)
                    : (rIdx.isOdd ? const Color(0xFFF8FAFC) : Colors.white),
              ),
              cells: padded
                  .map(
                    (val) => DataCell(
                      Text(
                        val,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: isSummaryRow ? FontWeight.w800 : FontWeight.w500,
                          color: isSummaryRow ? const Color(0xFF0F766E) : const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            );
          }).toList(),
        ),
      ),
    );
  }
}
