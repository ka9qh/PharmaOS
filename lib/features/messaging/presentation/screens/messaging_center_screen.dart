// مركز الرسائل والتواصل + الوكيل الذكي للتحصيل (Gemini AI Agent) + شرح ربط الرقم - PharmaOS
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/gemini_online_ai_service.dart';
import '../../data/messaging_service.dart';

class _PartyContactRow {
  final String partyType; // 'customer' | 'supplier'
  final int partyId;
  final String name;
  final String phone;
  final double balance;
  final int overdueDays;
  bool selected = false;

  _PartyContactRow({
    required this.partyType,
    required this.partyId,
    required this.name,
    required this.phone,
    required this.balance,
    this.overdueDays = 0,
  });
}

class _AiSmartSuggestion {
  final _PartyContactRow party;
  final TextEditingController messageCtrl;
  bool sent = false;

  _AiSmartSuggestion({
    required this.party,
    required String draft,
  }) : messageCtrl = TextEditingController(text: draft);
}

class MessagingCenterScreen extends ConsumerStatefulWidget {
  const MessagingCenterScreen({super.key});

  @override
  ConsumerState<MessagingCenterScreen> createState() => _MessagingCenterScreenState();
}

class _MessagingCenterScreenState extends ConsumerState<MessagingCenterScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<_PartyContactRow> _allParties = [];
  List<MessageLogEntity> _logs = [];
  bool _loading = true;

  String _partyFilter = 'all'; // all | debtors | overdue
  final _searchCtrl = TextEditingController();
  int _selectedTemplateIdx = 0;
  final _templateBodyCtrl = TextEditingController(text: MessagingService.defaultTemplates.first.body);

  // الوكيل الذكي للتحصيل (Gemini AI)
  bool _generatingAi = false;
  String? _aiAgentStatus;
  final List<_AiSmartSuggestion> _aiSuggestions = [];

  // إعدادات ربط رقم الصيدلية (WhatsApp Cloud API الاختيارية)
  final _waPhoneCtrl = TextEditingController();
  final _waPhoneIdCtrl = TextEditingController();
  final _waTokenCtrl = TextEditingController();

  void _onBusRefresh() {
    if (mounted) _loadData();
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    AppRefreshBus.version.addListener(_onBusRefresh);
    _loadSettings();
    _loadData();
  }

  @override
  void dispose() {
    AppRefreshBus.version.removeListener(_onBusRefresh);
    _tabController.dispose();
    _searchCtrl.dispose();
    _templateBodyCtrl.dispose();
    _waPhoneCtrl.dispose();
    _waPhoneIdCtrl.dispose();
    _waTokenCtrl.dispose();
    for (final s in _aiSuggestions) {
      s.messageCtrl.dispose();
    }
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _waPhoneCtrl.text = prefs.getString('pharmacy_whatsapp_number') ?? '';
      _waPhoneIdCtrl.text = prefs.getString('whatsapp_cloud_phone_id') ?? '';
      _waTokenCtrl.text = prefs.getString('whatsapp_cloud_token') ?? '';
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pharmacy_whatsapp_number', _waPhoneCtrl.text.trim());
    await prefs.setString('whatsapp_cloud_phone_id', _waPhoneIdCtrl.text.trim());
    await prefs.setString('whatsapp_cloud_token', _waTokenCtrl.text.trim());
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ إعدادات ربط الرقم بنجاح ✓'), backgroundColor: Colors.teal),
      );
    }
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final db = sl<AppDatabase>();
      final now = DateTime.now();

      // جلب جميع العملاء مع رصيدهم الفعلي وأقدم فاتورة غير مسددة
      final custRows = await db.customSelect(
        'SELECT c.id, c.name, COALESCE(c.phone, \'\') AS phone, '
        '(COALESCE((SELECT SUM(s.total_amount) FROM sales s WHERE s.customer_id = c.id AND s.payment_method = \'آجل\' AND s.status NOT IN (\'cancelled\', \'void\')), 0) '
        '+ COALESCE((SELECT SUM(lb.base_amount) FROM legacy_balances lb WHERE lb.party_type = \'customer\' AND lb.party_id = c.id AND lb.direction = \'debit_receivable\'), 0) '
        '- COALESCE((SELECT SUM(cp.amount) FROM customer_payments cp WHERE cp.customer_id = c.id), 0) '
        '- COALESCE((SELECT SUM(lb2.base_amount) FROM legacy_balances lb2 WHERE lb2.party_type = \'customer\' AND lb2.party_id = c.id AND lb2.direction = \'credit_payable\'), 0)) AS bal, '
        '(SELECT MIN(s2.created_at) FROM sales s2 WHERE s2.customer_id = c.id AND s2.payment_method = \'آجل\') AS oldest_ts '
        'FROM customers c WHERE c.is_active = 1 ORDER BY bal DESC, c.name ASC;',
      ).get();

      // جلب جميع الموردين مع رصيدهم الفعلي
      final supRows = await db.customSelect(
        'SELECT s.id, s.name, COALESCE(s.contact_info, \'\') AS phone, '
        '(COALESCE((SELECT SUM(p.total_amount - p.paid_amount) FROM purchases p WHERE p.supplier_id = s.id), 0) '
        '+ COALESCE((SELECT SUM(lb.base_amount) FROM legacy_balances lb WHERE lb.party_type = \'supplier\' AND lb.party_id = s.id AND lb.direction = \'credit_payable\'), 0) '
        '- COALESCE((SELECT SUM(vp.amount) FROM vendor_payments vp WHERE vp.supplier_id = s.id), 0) '
        '- COALESCE((SELECT SUM(lb2.base_amount) FROM legacy_balances lb2 WHERE lb2.party_type = \'supplier\' AND lb2.party_id = s.id AND lb2.direction = \'debit_receivable\'), 0)) AS bal, '
        '(SELECT MIN(p2.created_at) FROM purchases p2 WHERE p2.supplier_id = s.id AND p2.total_amount > p2.paid_amount) AS oldest_ts '
        'FROM suppliers s WHERE s.is_active = 1 ORDER BY bal DESC, s.name ASC;',
      ).get();

      final list = <_PartyContactRow>[];
      for (final r in custRows) {
        final oldest = r.readNullable<int>('oldest_ts');
        final days = oldest != null ? now.difference(DateTime.fromMillisecondsSinceEpoch(oldest * 1000)).inDays : 0;
        list.add(_PartyContactRow(
          partyType: 'customer',
          partyId: r.read<int>('id'),
          name: r.read<String>('name'),
          phone: r.read<String>('phone'),
          balance: (r.data['bal'] as num?)?.toDouble() ?? 0.0,
          overdueDays: days > 0 ? days : 0,
        ));
      }
      for (final r in supRows) {
        final oldest = r.readNullable<int>('oldest_ts');
        final days = oldest != null ? now.difference(DateTime.fromMillisecondsSinceEpoch(oldest * 1000)).inDays : 0;
        list.add(_PartyContactRow(
          partyType: 'supplier',
          partyId: r.read<int>('id'),
          name: r.read<String>('name'),
          phone: r.read<String>('phone'),
          balance: (r.data['bal'] as num?)?.toDouble() ?? 0.0,
          overdueDays: days > 0 ? days : 0,
        ));
      }

      final logs = await sl<MessagingService>().getHistory();
      if (!mounted) return;
      setState(() {
        _allParties = list;
        _logs = logs;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendWhatsAppToParty(_PartyContactRow p, {String? customBody}) async {
    if (p.phone.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('لا يوجد رقم هاتف مسجل لـ ${p.name}'), backgroundColor: Colors.orange),
      );
      return;
    }
    final dateStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final body = customBody ??
        MessagingService.renderTemplate(
          _templateBodyCtrl.text,
          name: p.name,
          balance: p.balance.abs(),
          currency: 'ر.ي',
          date: dateStr,
        );
    final ok = await sl<MessagingService>().sendAndLog(
      partyType: p.partyType,
      partyId: p.partyId,
      partyName: p.name,
      phone: p.phone,
      templateName: customBody != null ? 'الوكيل الذكي (Gemini AI)' : MessagingService.defaultTemplates[_selectedTemplateIdx].name,
      body: body,
    );
    await _loadData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok ? 'تم فتح محادثة واتساب مع ${p.name} وتوثيقها بالسجل ✓' : 'تعذر فتح واتساب لـ ${p.name}'),
          backgroundColor: ok ? Colors.teal : Colors.orange,
        ),
      );
    }
  }

  Future<void> _sendSmsToParty(_PartyContactRow p) async {
    final cleanPhone = WhatsAppUrlMessagingProvider.normalizeYemeniPhone(p.phone);
    if (cleanPhone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('لا يوجد رقم هاتف صالح لـ ${p.name}'), backgroundColor: Colors.orange),
      );
      return;
    }
    final body = MessagingService.renderTemplate(
      _templateBodyCtrl.text,
      name: p.name,
      balance: p.balance.abs(),
      currency: 'ر.ي',
      date: DateFormat('yyyy-MM-dd').format(DateTime.now()),
    );
    final uri = Uri.parse('sms:+$cleanPhone?body=${Uri.encodeComponent(body)}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _sendBulkSelected() async {
    final targets = _allParties.where((p) => p.selected && p.phone.trim().isNotEmpty).toList();
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('حدد عميلاً أو مورداً واحداً على الأقل لديه رقم هاتف'), backgroundColor: Colors.orange),
      );
      return;
    }
    for (final p in targets) {
      await _sendWhatsAppToParty(p);
      await Future.delayed(const Duration(milliseconds: 500));
    }
  }

  /// تشغيل الوكيل الذكي للتحصيل باستخدام نفس مفتاح Gemini API المستخدم في المساعد الصيدلي
  Future<void> _runAiCollectionAgent() async {
    final debtors = _allParties.where((p) => p.balance > 0).take(12).toList();
    if (debtors.isEmpty) {
      setState(() => _aiAgentStatus = 'لا توجد ديون قائمة حالياً تستدعي إرسال تذكيرات تحصيل ✓');
      return;
    }

    setState(() {
      _generatingAi = true;
      _aiAgentStatus = 'جاري فحص الديون وصياغة تذكيرات احترافية مخصصة عبر Gemini AI...';
      for (final s in _aiSuggestions) {
        s.messageCtrl.dispose();
      }
      _aiSuggestions.clear();
    });

    final keys = await GeminiOnlineAiService.getAllCandidateKeys();
    final summaryInput = debtors
        .map((d) => {
              'id': '${d.partyType}_${d.partyId}',
              'type': d.partyType == 'customer' ? 'عميل' : 'مورد',
              'name': d.name,
              'balance_yer': d.balance.round(),
              'overdue_days': d.overdueDays,
            })
        .toList();

    final prompt = '''
أنت وكيل تحصيل ذكي لصيدلية يمنية راقية.
لديك قائمة بالعملاء والموردين ذوي الأرصدة المستحقة التالية:
${jsonEncode(summaryInput)}

اكتب لكل جهة رسالة واتساب قصيرة ومهذبة جداً وودودة بلهجة تجارية يمنية/عربية محترفة تذكر الاسم والرصيد المستحق بالريال اليمني دون إزعاج.
أعد النتيجة كـ JSON فقط بالهيكل:
{
  "reminders": [
    {"id": "customer_1", "message": "نص الرسالة المقترحة"}
  ]
}
''';

    Map<String, String> generated = {};
    if (keys.isNotEmpty) {
      for (final key in keys) {
        try {
          final uri = Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=$key',
          );
          final res = await http
              .post(
                uri,
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'contents': [
                    {
                      'parts': [
                        {'text': prompt}
                      ]
                    }
                  ],
                  'generationConfig': {'responseMimeType': 'application/json', 'temperature': 0.3},
                }),
              )
              .timeout(const Duration(seconds: 25));

          if (res.statusCode == 200) {
            final root = jsonDecode(res.body) as Map<String, dynamic>;
            final text = root['candidates']?.firstOrNull?['content']?['parts']?.firstOrNull?['text']?.toString() ?? '';
            final decoded = jsonDecode(text) as Map<String, dynamic>;
            final arr = decoded['reminders'] as List? ?? [];
            for (final item in arr) {
              if (item is Map) {
                generated[item['id'].toString()] = item['message'].toString();
              }
            }
            if (generated.isNotEmpty) break;
          }
        } catch (_) {}
      }
    }

    // تعبئة المقترحات (مع بديل ذكي فوري إن تعذر الاتصال بالإنترنت)
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final built = <_AiSmartSuggestion>[];
    for (final d in debtors) {
      final key = '${d.partyType}_${d.partyId}';
      final fallback = d.partyType == 'customer'
          ? 'السلام عليكم الأخ/ت ${d.name}، تحية طيبة من الصيدلية. نذكركم بلطف بأن الرصيد المستحق لديكم هو ${_fmt.format(d.balance)} ر.ي حتى تاريخ $todayStr. نسعد بزيارتكم أو التنسيق للسداد وشكراً لتعاونكم.'
          : 'السلام عليكم الإخوة ${d.name}، تحية طيبة. نحيطكم علماً بأن رصيد حسابكم لدينا هو ${_fmt.format(d.balance)} ر.ي بتاريخ $todayStr، ونرجو التنسيق لمطابقة الحساب أو جدولة الدفعة القادمة.';
      built.add(_AiSmartSuggestion(party: d, draft: generated[key] ?? fallback));
    }

    if (!mounted) return;
    setState(() {
      _generatingAi = false;
      _aiSuggestions.addAll(built);
      _aiAgentStatus = generated.isNotEmpty
          ? 'تم توليد ${built.length} إشعار تذكير ذكي عبر Gemini AI — راجع واضغط «موافقة وإرسال» ✓'
          : 'تم توليد ${built.length} تذكير ذكي محلياً (لم يتوفر اتصال بـ Gemini) — راجع واضغط «موافقة وإرسال»';
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filtered = _allParties.where((p) {
      if (_partyFilter == 'debtors' && p.balance <= 0) return false;
      if (_partyFilter == 'overdue' && !(p.balance > 0 && p.overdueDays >= 30)) return false;
      if (q.isNotEmpty && !p.name.toLowerCase().contains(q) && !p.phone.contains(q)) return false;
      return true;
    }).toList();

    final debtorsCount = _allParties.where((p) => p.balance > 0).length;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('مركز الرسائل والتواصل والوكيل الذكي للتحصيل'),
          bottom: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabs: [
              Tab(icon: const Icon(Icons.people_alt_outlined), text: 'العملاء والموردون (${_allParties.length})'),
              Tab(icon: const Icon(Icons.auto_awesome_rounded), text: 'الوكيل الذكي للتحصيل ($debtorsCount)'),
              const Tab(icon: Icon(Icons.settings_phone_rounded), text: 'إعداد وشرح ربط الرقم'),
              Tab(icon: const Icon(Icons.history_rounded), text: 'سجل الرسائل (${_logs.length})'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                controller: _tabController,
                children: [
                  _buildContactsTab(filtered),
                  _buildAiAgentTab(),
                  _buildSetupGuideTab(),
                  _buildLogsTab(),
                ],
              ),
      ),
    );
  }

  Widget _buildContactsTab(List<_PartyContactRow> filtered) {
    return Column(
      children: [
        Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.teal.shade200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 240,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'بحث بالاسم أو الرقم...',
                        prefixIcon: Icon(Icons.search, size: 18),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  ChoiceChip(label: Text('الكل (${_allParties.length})'), selected: _partyFilter == 'all', onSelected: (_) => setState(() => _partyFilter = 'all')),
                  ChoiceChip(
                    label: Text('عليهم ديون (${_allParties.where((p) => p.balance > 0).length})'),
                    selected: _partyFilter == 'debtors',
                    onSelected: (_) => setState(() => _partyFilter = 'debtors'),
                  ),
                  ChoiceChip(
                    label: Text('متأخرة +30 يوم (${_allParties.where((p) => p.balance > 0 && p.overdueDays >= 30).length})'),
                    selected: _partyFilter == 'overdue',
                    onSelected: (_) => setState(() => _partyFilter = 'overdue'),
                  ),
                  const SizedBox(width: 8),
                  ...List.generate(MessagingService.defaultTemplates.length, (i) {
                    final t = MessagingService.defaultTemplates[i];
                    return ChoiceChip(
                      label: Text(t.name, style: const TextStyle(fontSize: 11.5)),
                      selected: _selectedTemplateIdx == i,
                      onSelected: (_) => setState(() {
                        _selectedTemplateIdx = i;
                        _templateBodyCtrl.text = t.body;
                      }),
                    );
                  }),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                    icon: const Icon(Icons.send_rounded, size: 17),
                    label: const Text('إرسال جماعي للمحددين'),
                    onPressed: _sendBulkSelected,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _templateBodyCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'نص القالب (المتغيرات المتاحة: {name}, {balance}, {currency}, {date})',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? const Center(child: Text('لا توجد جهات مطابقة للفلتر الحالي.'))
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (_, i) {
                    final p = filtered[i];
                    final formattedPhone = WhatsAppUrlMessagingProvider.normalizeYemeniPhone(p.phone);
                    return Card(
                      child: ListTile(
                        leading: Checkbox(
                          value: p.selected,
                          onChanged: (v) => setState(() => p.selected = v ?? false),
                        ),
                        title: Row(
                          children: [
                            Text(p.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                            const SizedBox(width: 8),
                            Chip(
                              label: Text(p.partyType == 'customer' ? 'عميل' : 'مورد', style: const TextStyle(fontSize: 11)),
                              visualDensity: VisualDensity.compact,
                            ),
                            if (p.overdueDays >= 30 && p.balance > 0) ...[
                              const SizedBox(width: 6),
                              Chip(
                                backgroundColor: Colors.red.shade50,
                                label: Text('متأخر ${p.overdueDays} يوم', style: TextStyle(fontSize: 10.5, color: Colors.red.shade800, fontWeight: FontWeight.bold)),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          'الهاتف: ${p.phone.isNotEmpty ? '+$formattedPhone' : 'غير مسجل'} • الرصيد: ${_fmt.format(p.balance)} ر.ي',
                        ),
                        trailing: Wrap(
                          spacing: 6,
                          children: [
                            FilledButton.icon(
                              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF16A34A)),
                              icon: const Icon(Icons.chat_rounded, size: 16),
                              label: const Text('تذكير واتساب'),
                              onPressed: () => _sendWhatsAppToParty(p),
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.sms_outlined, size: 16),
                              label: const Text('SMS'),
                              onPressed: () => _sendSmsToParty(p),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildAiAgentTab() {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFF0F172A), Color(0xFF134E4A)]),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Icon(Icons.auto_awesome_rounded, color: Colors.amberAccent, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'الوكيل الذكي للتحصيل (Gemini AI Messaging Agent)',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _aiAgentStatus ??
                            'يفحص تلقائياً أرصدة العملاء والموردين المستحقة ويقترح رسائل تذكير مخصصة ولطيفة جاهزة للموافقة والإرسال بضغطة زر.',
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.teal),
                  icon: _generatingAi
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.psychology_rounded),
                  label: const Text('فحص الديون وتوليد تذكيرات ذكية'),
                  onPressed: _generatingAi ? null : _runAiCollectionAgent,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _aiSuggestions.isEmpty
                ? const Center(
                    child: Text(
                      'اضغط «فحص الديون وتوليد تذكيرات ذكية» ليقوم Gemini AI بصياغة إشعارات مخصصة لكل عميل ومورد مستحق.',
                      style: TextStyle(color: Colors.blueGrey),
                    ),
                  )
                : ListView.separated(
                    itemCount: _aiSuggestions.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final sug = _aiSuggestions[idx];
                      final p = sug.party;
                      return Card(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: sug.sent ? Colors.green.shade300 : Colors.teal.shade200),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(sug.sent ? Icons.check_circle : Icons.notifications_active_rounded,
                                      color: sug.sent ? Colors.green : Colors.amber.shade800),
                                  const SizedBox(width: 8),
                                  Text(
                                    '${p.name} (${p.partyType == 'customer' ? 'عميل' : 'مورد'}) — الرصيد: ${_fmt.format(p.balance)} ر.ي',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                  const Spacer(),
                                  FilledButton.icon(
                                    style: FilledButton.styleFrom(backgroundColor: sug.sent ? Colors.grey : const Color(0xFF059669)),
                                    icon: const Icon(Icons.check_rounded, size: 17),
                                    label: Text(sug.sent ? 'تم الإرسال ✓' : 'موافقة وإرسال عبر واتساب'),
                                    onPressed: () async {
                                      await _sendWhatsAppToParty(p, customBody: sug.messageCtrl.text.trim());
                                      if (mounted) setState(() => sug.sent = true);
                                    },
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: sug.messageCtrl,
                                maxLines: 2,
                                decoration: const InputDecoration(
                                  labelText: 'نص التذكير المقترح من Gemini AI (قابل للتعديل قبل الإرسال)',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSetupGuideTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.verified_rounded, color: Colors.green, size: 24),
                      SizedBox(width: 8),
                      Text('الطريقة الأولى (مفعّلة ومجانية 100% — عبر WhatsApp Desktop أو Web)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    '1️⃣ ثبّت تطبيق WhatsApp Desktop على هذا الجهاز (أو سجّل الدخول في web.whatsapp.com برقم الصيدلية الرسمي).\n'
                    '2️⃣ عند الضغط على زر «تذكير واتساب» بجانب أي عميل أو مورد، يقوم النظام تلقائياً بتصحيح الرقم اليمني (إضافة 967+) وفتح المحادثة بالنص والرصيد جاهزاً.\n'
                    '3️⃣ اضغط Enter في واتساب ليصل التذكير فوراً من رقم صيدليتك الرسمي، ويُوثّق الإرسال تلقائياً في سجل الرسائل.',
                    style: TextStyle(height: 1.7, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.cloud_sync_rounded, color: Colors.indigo, size: 24),
                      SizedBox(width: 8),
                      Text('الطريقة الثانية (اختياري — ربط WhatsApp Cloud API الرسمي من Meta)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '1️⃣ أنشئ تطبيقاً على developers.facebook.com وأضف منتج WhatsApp Business.\n'
                    '2️⃣ انسخ معرّف رقم الهاتف (Phone Number ID) ومفتاح الوصول (Permanent Access Token) وألصقهما أدناه للحفظ الآمن.',
                    style: TextStyle(height: 1.6, fontSize: 12.5, color: Colors.blueGrey),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _waPhoneCtrl,
                    decoration: const InputDecoration(labelText: 'رقم واتساب الصيدلية الرسمي (مثال: 967776065503)', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _waPhoneIdCtrl,
                    decoration: const InputDecoration(labelText: 'WhatsApp Cloud Phone Number ID (اختياري)', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _waTokenCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'WhatsApp Cloud API Token (اختياري)', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    icon: const Icon(Icons.save_rounded),
                    label: const Text('حفظ إعدادات ربط الرقم'),
                    onPressed: _saveSettings,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogsTab() {
    if (_logs.isEmpty) {
      return const Center(child: Text('لا توجد رسائل مرسلة مسجلة بعد.'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _logs.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final log = _logs[i];
        return Card(
          child: ListTile(
            leading: const Icon(Icons.mark_chat_read_outlined, color: Colors.teal),
            title: Text('${log.partyName} (${log.phone}) — ${log.templateName}', style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${log.body}\n${DateFormat('yyyy-MM-dd HH:mm').format(log.sentAt)}'),
            trailing: Chip(label: Text(log.status)),
          ),
        );
      },
    );
  }
}
