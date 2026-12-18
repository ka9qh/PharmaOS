// لوحة الدردشة التفاعلية المدمجة بجانب الفاتورة (AI Invoice Co-Pilot) - PharmaOS
import 'dart:io';
import 'package:flutter/material.dart';

import '../../../../core/di/service_locator.dart';
import '../../data/ai_document_scanner_service.dart';

class _CoPilotMessage {
  final String text;
  final bool isUser;
  final int changesCount;
  final String? modelUsed;

  const _CoPilotMessage({
    required this.text,
    required this.isUser,
    this.changesCount = 0,
    this.modelUsed,
  });
}

class AiInvoiceCoPilotPanel extends StatefulWidget {
  final List<AiExtractedPurchaseItem> items;
  final double reportedInvoiceTotal;
  final String currencyCode;
  final List<File> invoiceImages;
  final ValueChanged<List<AiExtractedPurchaseItem>> onItemsUpdated;
  final VoidCallback onClose;

  const AiInvoiceCoPilotPanel({
    super.key,
    required this.items,
    required this.reportedInvoiceTotal,
    required this.currencyCode,
    required this.invoiceImages,
    required this.onItemsUpdated,
    required this.onClose,
  });

  @override
  State<AiInvoiceCoPilotPanel> createState() => _AiInvoiceCoPilotPanelState();
}

class _AiInvoiceCoPilotPanelState extends State<AiInvoiceCoPilotPanel> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  bool _busy = false;

  final List<_CoPilotMessage> _messages = [
    const _CoPilotMessage(
      isUser: false,
      text: 'مرحباً بك في مساعد الفواتير الذكي (AI Invoice Co-Pilot) ✨\n'
          'اطلب مني أي تعديل على الجدول وسأنفّذه فوراً أمامك قبل الاعتماد، مثل:\n'
          '• «سعّر الكل على 20% ما عدا الصنف الأول 30%»\n'
          '• «قرّب الأسعار لأقرب 50 ريال»\n'
          '• «تحقق من تطابق المجموع مع الصورة»',
    ),
  ];

  static const _quickPrompts = [
    'سعّر الكل 20% ما عدا الصنف الأول 30%',
    'قرّب الأسعار لأقرب 50 ريال',
    'تحقق من تطابق المجموع مع الصورة',
    'سعّر الكل على 25%',
  ];

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _inputCtrl.text).trim();
    if (text.isEmpty || _busy) return;
    _inputCtrl.clear();

    setState(() {
      _messages.add(_CoPilotMessage(text: text, isUser: true));
      _busy = true;
    });
    _scrollToBottom();

    try {
      final res = await sl<AiDocumentScannerService>().runInvoiceCoPilotCommand(
        command: text,
        items: widget.items,
        reportedInvoiceTotal: widget.reportedInvoiceTotal,
        currencyCode: widget.currencyCode,
        invoiceImages: widget.invoiceImages,
      );
      if (!mounted) return;
      if (res.appliedChangesCount > 0) {
        widget.onItemsUpdated(res.updatedItems);
      }
      setState(() {
        _messages.add(
          _CoPilotMessage(
            text: res.replyText,
            isUser: false,
            changesCount: res.appliedChangesCount,
            modelUsed: res.modelUsed,
          ),
        );
        _busy = false;
      });
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages.add(_CoPilotMessage(text: '⚠️ حدث خطأ أثناء التنفيذ: $e', isUser: false));
        _busy = false;
      });
    }
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 100), () {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 340,
      margin: const EdgeInsets.fromLTRB(12, 12, 0, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFBFDBFE)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          // ترويسة اللوحة
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF0F172A), Color(0xFF1E3A8A)],
              ),
              borderRadius: BorderRadius.vertical(top: Radius.circular(13)),
            ),
            child: Row(
              children: [
                const Icon(Icons.auto_awesome, color: Color(0xFF38BDF8), size: 19),
                const SizedBox(width: 8),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'AI Invoice Co-Pilot',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      Text(
                        'دردشة تعديل وتسعير الفاتورة فورياً',
                        style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 10.5),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white70, size: 18),
                  tooltip: 'إخفاء الدردشة',
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),

          // شرائح أوامر سريعة
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            color: const Color(0xFFF8FAFC),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: _quickPrompts.map((p) {
                return ActionChip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  label: Text(p, style: const TextStyle(fontSize: 10.5)),
                  onPressed: _busy ? null : () => _send(p),
                );
              }).toList(),
            ),
          ),
          const Divider(height: 1),

          // قائمة الرسائل
          Expanded(
            child: ListView.builder(
              controller: _scrollCtrl,
              padding: const EdgeInsets.all(10),
              itemCount: _messages.length,
              itemBuilder: (ctx, i) {
                final m = _messages[i];
                return Align(
                  alignment: m.isUser ? Alignment.centerLeft : Alignment.centerRight,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.all(10),
                    constraints: const BoxConstraints(maxWidth: 285),
                    decoration: BoxDecoration(
                      color: m.isUser ? const Color(0xFF2563EB) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.text,
                          style: TextStyle(
                            fontSize: 12,
                            color: m.isUser ? Colors.white : const Color(0xFF0F172A),
                            height: 1.4,
                          ),
                        ),
                        if (!m.isUser && m.changesCount > 0) ...[
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDCFCE7),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '✓ تم تحديث ${m.changesCount} تعديل في جدول الأصناف',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF166534)),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: LinearProgressIndicator(minHeight: 2.5),
            ),

          // حقل إدخال الأمر
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    enabled: !_busy,
                    decoration: InputDecoration(
                      hintText: 'اكتب أمراً لتعديل الفاتورة أو التسعير...',
                      hintStyle: const TextStyle(fontSize: 11.5),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
                  icon: const Icon(Icons.send_rounded, size: 18),
                  onPressed: _busy ? null : () => _send(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
