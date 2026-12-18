// شاشة المساعد الذكي لمدير الصيدلية (Gemini AI الحي + بيانات الصيدلية الحقيقية) - PharmaOS Owner App
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/models.dart';
import '../services/owner_ai_service.dart';
import '../theme/owner_theme.dart';

class OwnerAiAssistantScreen extends StatefulWidget {
  final OwnerConfig config;

  const OwnerAiAssistantScreen({super.key, required this.config});

  @override
  State<OwnerAiAssistantScreen> createState() => _OwnerAiAssistantScreenState();
}

class _OwnerAiAssistantScreenState extends State<OwnerAiAssistantScreen> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final List<Map<String, String>> _messages = [
    {
      'role': 'ai',
      'text':
          'أهلاً بك يا مدير 👋\nأنا المساعد الذكي المرتبط ببيانات صيدليتك الحية. اسألني عن المبيعات والدرج، الديون والتحصيل، الأدوية قريبة الانتهاء، البدائل والتفاعلات الدوائية، أو اطلب مني صياغة رسالة واتساب لأي عميل أو مورد.',
    },
  ];
  bool _thinking = false;

  static const _quickPrompts = [
    'حلّل وضع المبيعات ودرج الصيدلية اليوم باختصار',
    'أعطني ملخص الديون المستحقة عند العملاء والموردين',
    'ما هي الأدوية قريبة الانتهاء وما خطة تصريفها؟',
    'ما هي البدائل العلمية لـ أمول إكسترا؟',
    'اقترح رسالة تذكير مهذبة لعميل عليه دين متأخر',
  ];

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _inputCtrl.text).trim();
    if (text.isEmpty || _thinking) return;

    setState(() {
      _messages.add({'role': 'user', 'text': text});
      _thinking = true;
      if (preset == null) _inputCtrl.clear();
    });
    _scrollToBottom();

    try {
      final reply = await OwnerAiService.askOwnerAi(
        config: widget.config,
        question: text,
        recentHistory: _messages.length > 1 ? _messages.sublist(0, _messages.length - 1) : const [],
      );
      if (!mounted) return;
      setState(() {
        _messages.add({'role': 'ai', 'text': reply});
        _thinking = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages.add({'role': 'ai', 'text': '⚠️ $e'});
        _thinking = false;
      });
    }
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(
          title: const Text('المساعد الذكي للمدير (Gemini AI)'),
          actions: [
            IconButton(
              tooltip: 'محادثة جديدة',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () {
                setState(() {
                  _messages.removeRange(1, _messages.length);
                });
              },
            ),
          ],
        ),
        body: Column(
          children: [
            // اقتراحات سريعة بلمسة واحدة
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: const BoxDecoration(
                color: OwnerTheme.cardBg,
                border: Border(bottom: BorderSide(color: OwnerTheme.borderColor)),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _quickPrompts
                      .map((p) => Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: ActionChip(
                              backgroundColor: OwnerTheme.primaryTealSoft,
                              label: Text(
                                p,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: OwnerTheme.primaryTeal,
                                ),
                              ),
                              onPressed: _thinking ? null : () => _send(p),
                            ),
                          ))
                      .toList(),
                ),
              ),
            ),

            // الرسائل
            Expanded(
              child: ListView.builder(
                controller: _scrollCtrl,
                padding: const EdgeInsets.all(14),
                itemCount: _messages.length + (_thinking ? 1 : 0),
                itemBuilder: (_, idx) {
                  if (_thinking && idx == _messages.length) {
                    return Align(
                      alignment: Alignment.centerRight,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: OwnerTheme.cardDecoration(),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                            SizedBox(width: 10),
                            Text('جاري التحليل بالذكاء الاصطناعي...', style: TextStyle(fontSize: 12.5, color: OwnerTheme.textSecondary)),
                          ],
                        ),
                      ),
                    );
                  }

                  final m = _messages[idx];
                  final isUser = m['role'] == 'user';
                  return Align(
                    alignment: isUser ? Alignment.centerLeft : Alignment.centerRight,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.84),
                      decoration: BoxDecoration(
                        color: isUser ? OwnerTheme.primaryTeal : OwnerTheme.cardBg,
                        borderRadius: BorderRadius.circular(14),
                        border: isUser ? null : Border.all(color: OwnerTheme.borderColor),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildRichMobileText(
                            m['text'] ?? '',
                            isUser: isUser,
                          ),
                          if (!isUser && idx > 0) ...[
                            const SizedBox(height: 6),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: OwnerTheme.primaryTeal,
                                ),
                                icon: const Icon(Icons.copy_rounded, size: 15),
                                label: const Text('نسخ الرد', style: TextStyle(fontSize: 11)),
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: m['text'] ?? ''));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('تم نسخ الرد ✓'), duration: Duration(seconds: 1)),
                                  );
                                },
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

            // شريط الإدخال
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              decoration: const BoxDecoration(
                color: OwnerTheme.cardBg,
                border: Border(top: BorderSide(color: OwnerTheme.borderColor)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputCtrl,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        hintText: 'اسأل الذكاء الاصطناعي عن صيدليتك أو أي دواء...',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _thinking ? null : () => _send(),
                    child: const Icon(Icons.auto_awesome_rounded, size: 20),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRichMobileText(String raw, {required bool isUser}) {
    final baseColor = isUser ? Colors.white : OwnerTheme.textPrimary;
    final spans = <InlineSpan>[];
    final pattern = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');
    int last = 0;
    for (final match in pattern.allMatches(raw)) {
      if (match.start > last) {
        spans.add(TextSpan(
          text: raw.substring(last, match.start),
          style: TextStyle(fontSize: 13.5, height: 1.5, color: baseColor),
        ));
      }
      final bold = match.group(1);
      final code = match.group(2);
      if (bold != null) {
        spans.add(TextSpan(
          text: bold,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.5,
            fontWeight: FontWeight.w800,
            color: baseColor,
          ),
        ));
      } else if (code != null) {
        spans.add(TextSpan(
          text: ' $code ',
          style: TextStyle(
            fontSize: 12.8,
            height: 1.5,
            fontWeight: FontWeight.w700,
            color: isUser ? Colors.white : OwnerTheme.primaryTeal,
          ),
        ));
      }
      last = match.end;
    }
    if (last < raw.length) {
      spans.add(TextSpan(
        text: raw.substring(last),
        style: TextStyle(fontSize: 13.5, height: 1.5, color: baseColor),
      ));
    }
    return SelectableText.rich(
      TextSpan(children: spans),
      textDirection: TextDirection.rtl,
    );
  }
}
