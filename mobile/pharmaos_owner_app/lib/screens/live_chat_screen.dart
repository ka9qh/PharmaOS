// شاشة الدردشة الفورية مع الكاشير (تصميم فاتح بسيط)
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/owner_ai_service.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';

class LiveChatScreen extends StatefulWidget {
  final OwnerConfig config;

  const LiveChatScreen({super.key, required this.config});

  @override
  State<LiveChatScreen> createState() => _LiveChatScreenState();
}

class _LiveChatScreenState extends State<LiveChatScreen> {
  final _msgCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  List<OwnerChatMessage> _messages = [];
  bool _loading = true;
  bool _sending = false;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _load();
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) => _load(silent: true));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    final data = await OwnerApiService.fetchChatMessages(widget.config);
    if (!mounted) return;
    setState(() {
      _messages = data;
      _loading = false;
    });
  }

  Future<void> _send() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    _msgCtrl.clear();

    final ok = await OwnerApiService.sendChatMessage(
      cfg: widget.config,
      messageText: text,
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      await _load(silent: true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر إرسال الرسالة — تحقق من الاتصال'),
          backgroundColor: OwnerTheme.dangerRed,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(
          title: const Text('الدردشة المباشرة مع الكاشير'),
          actions: [
            IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: _loading && _messages.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _messages.isEmpty
                      ? const Center(child: Text('ابدأ محادثة مباشرة مع طاقم الصيدلية'))
                      : ListView.builder(
                          controller: _scrollCtrl,
                          padding: const EdgeInsets.all(14),
                          itemCount: _messages.length,
                          itemBuilder: (_, i) {
                            final m = _messages[i];
                            final align = m.isOwner
                                ? CrossAxisAlignment.start
                                : CrossAxisAlignment.end;
                            final bubbleColor =
                                m.isOwner ? OwnerTheme.primaryTeal : OwnerTheme.cardBg;
                            final textColor =
                                m.isOwner ? Colors.white : OwnerTheme.textPrimary;

                            return Column(
                              crossAxisAlignment: align,
                              children: [
                                Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                  constraints: BoxConstraints(
                                    maxWidth: MediaQuery.of(context).size.width * 0.78,
                                  ),
                                  decoration: BoxDecoration(
                                    color: bubbleColor,
                                    borderRadius: BorderRadius.circular(14),
                                    border: m.isOwner
                                        ? null
                                        : Border.all(color: OwnerTheme.borderColor),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        m.senderName,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: m.isOwner
                                              ? Colors.white70
                                              : OwnerTheme.primaryTeal,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        m.messageText,
                                        style: TextStyle(fontSize: 13.5, color: textColor),
                                      ),
                                      if (OwnerAiService.parseIncomingReminder(m) != null) ...[
                                        const SizedBox(height: 8),
                                        Builder(builder: (_) {
                                          final task = OwnerAiService.parseIncomingReminder(m)!;
                                          return Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: [
                                              ElevatedButton.icon(
                                                style: ElevatedButton.styleFrom(
                                                  backgroundColor: const Color(0xFF059669),
                                                  foregroundColor: Colors.white,
                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                  visualDensity: VisualDensity.compact,
                                                ),
                                                icon: const Icon(Icons.chat_rounded, size: 15),
                                                label: const Text('إرسال واتساب الآن', style: TextStyle(fontSize: 11.5)),
                                                onPressed: () => OwnerAiService.launchWhatsApp(phone: task.phone, body: task.body),
                                              ),
                                              OutlinedButton.icon(
                                                style: OutlinedButton.styleFrom(
                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                  visualDensity: VisualDensity.compact,
                                                ),
                                                icon: const Icon(Icons.sms_outlined, size: 15),
                                                label: const Text('إرسال SMS', style: TextStyle(fontSize: 11.5)),
                                                onPressed: () => OwnerAiService.launchSms(phone: task.phone, body: task.body),
                                              ),
                                            ],
                                          );
                                        }),
                                      ],
                                      const SizedBox(height: 4),
                                      Text(
                                        DateFormat('HH:mm').format(m.createdAt),
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: m.isOwner ? Colors.white70 : OwnerTheme.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
            ),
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
                      controller: _msgCtrl,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        hintText: 'اكتب رسالتك أو توجيهك للكاشير...',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _sending ? null : _send,
                    child: const Icon(Icons.send_rounded, size: 20),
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
