// مركز الرسائل والتواصل + الوكيل الذكي للتحصيل (Gemini 3.8/3.5 Live) + الربط الحقيقي برقم الصيدلية أو هاتف المدير - PharmaOS
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/services/gemini_online_ai_service.dart';
import '../../data/messaging_service.dart';

import '../../../../core/widgets/section_help_button.dart';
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

  // الوكيل الذكي للتحصيل (Gemini AI Live)
  bool _generatingAi = false;
  String? _aiAgentStatus;
  final List<_AiSmartSuggestion> _aiSuggestions = [];

  // إعدادات ربط رقم الصيدلية الحقيقي (WhatsApp Desktop | هاتف المدير عبر السحابة | WhatsApp Cloud API)
  String _dispatchMode = 'whatsapp_desktop';
  final _waPhoneCtrl = TextEditingController();
  final _waPhoneIdCtrl = TextEditingController();
  final _waTokenCtrl = TextEditingController();
  bool _testingConnection = false;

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
      _dispatchMode = prefs.getString(MessagingService.prefModeKey) ?? 'whatsapp_desktop';
      _waPhoneCtrl.text = prefs.getString(MessagingService.prefPharmacyNumberKey) ?? '';
      _waPhoneIdCtrl.text = prefs.getString(MessagingService.prefCloudPhoneIdKey) ?? '';
      _waTokenCtrl.text = prefs.getString(MessagingService.prefCloudTokenKey) ?? '';
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(MessagingService.prefModeKey, _dispatchMode);
    await prefs.setString(MessagingService.prefPharmacyNumberKey, _waPhoneCtrl.text.trim());
    await prefs.setString(MessagingService.prefCloudPhoneIdKey, _waPhoneIdCtrl.text.trim());
    await prefs.setString(MessagingService.prefCloudTokenKey, _waTokenCtrl.text.trim());
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ إعدادات وقناة ربط الرقم بنجاح ✓'), backgroundColor: Colors.teal),
      );
    }
  }

  Future<void> _testLinkNow() async {
    await _saveSettings();
    setState(() => _testingConnection = true);
    final res = await sl<MessagingService>().testConnection();
    if (!mounted) return;
    setState(() => _testingConnection = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.message),
        backgroundColor: res.success ? const Color(0xFF059669) : Colors.red.shade700,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final db = sl<AppDatabase>();
      final now = DateTime.now();

      final custRows = await db.customSelect(
        'SELECT c.id, c.name, COALESCE(c.phone, \'\') AS phone, '
        '(COALESCE((SELECT SUM(s.total_amount) FROM sales s WHERE s.customer_id = c.id AND s.payment_method = \'آجل\' AND s.status NOT IN (\'cancelled\', \'void\')), 0) '
        '+ COALESCE((SELECT SUM(lb.base_amount) FROM legacy_balances lb WHERE lb.party_type = \'customer\' AND lb.party_id = c.id AND lb.direction = \'debit_receivable\'), 0) '
        '- COALESCE((SELECT SUM(cp.amount) FROM customer_payments cp WHERE cp.customer_id = c.id), 0) '
        '- COALESCE((SELECT SUM(lb2.base_amount) FROM legacy_balances lb2 WHERE lb2.party_type = \'customer\' AND lb2.party_id = c.id AND lb2.direction = \'credit_payable\'), 0)) AS bal, '
        '(SELECT MIN(s2.created_at) FROM sales s2 WHERE s2.customer_id = c.id AND s2.payment_method = \'آجل\') AS oldest_ts '
        'FROM customers c WHERE c.is_active = 1 ORDER BY bal DESC, c.name ASC;',
      ).get();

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

  Future<void> _sendToParty(
    _PartyContactRow p, {
    String? customBody,
    String? forceChannel,
  }) async {
    final dateStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final body = customBody ??
        MessagingService.renderTemplate(
          _templateBodyCtrl.text,
          name: p.name,
          balance: p.balance.abs(),
          currency: 'ر.ي',
          date: dateStr,
        );
    final res = await sl<MessagingService>().dispatchMessage(
      partyType: p.partyType,
      partyId: p.partyId,
      partyName: p.name,
      phone: p.phone,
      templateName: customBody != null ? 'الوكيل الذكي (Gemini AI)' : MessagingService.defaultTemplates[_selectedTemplateIdx].name,
      body: body,
      forceChannel: forceChannel,
    );
    await _loadData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: res.success ? Colors.teal : Colors.orange.shade800,
          duration: const Duration(seconds: 4),
        ),
      );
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
      await _sendToParty(p);
      await Future.delayed(const Duration(milliseconds: 500));
    }
  }

  /// تشغيل الوكيل الذكي للتحصيل عبر محرك Gemini الموحد الحي (3.8-flash / 3.5-flash-lite / 3.7-flash / 4-carbon)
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

    final aiRes = await GeminiOnlineAiService.generateStructuredJson(
      prompt: prompt,
      temperature: 0.3,
      timeoutPerAttempt: const Duration(seconds: 20),
    );

    final generated = <String, String>{};
    if (aiRes.text != null && aiRes.text!.isNotEmpty) {
      try {
        var cleaned = aiRes.text!.trim();
        final sIdx = cleaned.indexOf('{');
        final eIdx = cleaned.lastIndexOf('}');
        if (sIdx >= 0 && eIdx > sIdx) cleaned = cleaned.substring(sIdx, eIdx + 1);
        final decoded = jsonDecode(cleaned) as Map<String, dynamic>;
        final arr = decoded['reminders'] as List? ?? [];
        for (final item in arr) {
          if (item is Map) {
            generated[item['id'].toString()] = item['message'].toString();
          }
        }
      } catch (_) {}
    }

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
          ? 'تم توليد ${built.length} إشعار تذكير ذكي عبر (${aiRes.usedModel}) — راجع واضغط «موافقة وإرسال» ✓'
          : 'تم توليد ${built.length} تذكير ذكي محلياً (${aiRes.error ?? 'بدون اتصال'}) — راجع واضغط «موافقة وإرسال»';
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
          actions: const [SectionHelpButton(sectionKey: SectionHelpKey.messaging)],
          title: const Text('مركز الرسائل والتواصل والوكيل الذكي للتحصيل'),
          bottom: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabs: [
              Tab(icon: const Icon(Icons.people_alt_outlined), text: 'العملاء والموردون (${_allParties.length})'),
              Tab(icon: const Icon(Icons.auto_awesome_rounded), text: 'الوكيل الذكي للتحصيل ($debtorsCount)'),
              const Tab(icon: Icon(Icons.settings_phone_rounded), text: 'ربط رقم الصيدلية / هاتف المدير'),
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
                            Flexible(child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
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
                              icon: const Icon(Icons.chat_rounded, size: 15),
                              label: const Text('واتساب'),
                              onPressed: () => _sendToParty(p),
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.phone_android_rounded, size: 15),
                              label: const Text('عبر هاتف المدير'),
                              onPressed: () => _sendToParty(p, forceChannel: 'owner_phone'),
                            ),
                            OutlinedButton.icon(
                              icon: const Icon(Icons.sms_outlined, size: 15),
                              label: const Text('SMS'),
                              onPressed: () => _sendToParty(p, forceChannel: 'sms'),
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
                        'الوكيل الذكي للتحصيل (Gemini 3.8 / 3.5 AI Agent)',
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
                                  Expanded(
                                    child: Text(
                                      '${p.name} (${p.partyType == 'customer' ? 'عميل' : 'مورد'}) — الرصيد: ${_fmt.format(p.balance)} ر.ي',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                    ),
                                  ),
                                  FilledButton.icon(
                                    style: FilledButton.styleFrom(backgroundColor: sug.sent ? Colors.grey : const Color(0xFF059669)),
                                    icon: const Icon(Icons.check_rounded, size: 17),
                                    label: Text(sug.sent ? 'تم الإرسال ✓' : 'موافقة وإرسال'),
                                    onPressed: () async {
                                      await _sendToParty(p, customBody: sug.messageCtrl.text.trim());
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
                  const Text(
                    'اختر قناة الإرسال الافتراضية المرتبطة برقم الصيدلية:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'whatsapp_desktop', label: Text('واتساب الكمبيوتر (فوري)'), icon: Icon(Icons.laptop_windows)),
                      ButtonSegment(value: 'owner_phone', label: Text('هاتف المدير (تطبيق PharmaOS)'), icon: Icon(Icons.phone_android)),
                      ButtonSegment(value: 'whatsapp_cloud_api', label: Text('WhatsApp Cloud API (آلي)'), icon: Icon(Icons.cloud_done)),
                    ],
                    selected: {_dispatchMode},
                    onSelectionChanged: (s) => setState(() => _dispatchMode = s.first),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _waPhoneCtrl,
                    decoration: const InputDecoration(
                      labelText: 'رقم واتساب / هاتف الصيدلية الرسمي (مثال: 776065503 أو 967776065503)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (_dispatchMode == 'whatsapp_cloud_api') ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _waPhoneIdCtrl,
                      decoration: const InputDecoration(labelText: 'WhatsApp Cloud Phone Number ID', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _waTokenCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'WhatsApp Cloud Permanent Access Token', border: OutlineInputBorder()),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        icon: const Icon(Icons.save_rounded),
                        label: const Text('حفظ إعدادات الربط'),
                        onPressed: _saveSettings,
                      ),
                      FilledButton.tonalIcon(
                        icon: _testingConnection
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.verified_user_outlined),
                        label: const Text('فحص وتجربة الربط الفعلي الآن'),
                        onPressed: _testingConnection ? null : _testLinkNow,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('الخطة العملية لربط الرقم الحقيقي للصيدلية (3 خيارات شغالة 100%):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  SizedBox(height: 10),
                  Text(
                    '1️⃣ واتساب الكمبيوتر (WhatsApp Desktop / Web — مجاني وفوري):\n'
                    '   • ثبّت WhatsApp Desktop على كمبيوتر الصيدلية (أو افتح web.whatsapp.com) وامسح الباركود برقم الصيدلية الرسمي مرة واحدة فقط.\n'
                    '   • فور الضغط على «واتساب» بجانب أي عميل أو مورد، يفتح النظام المحادثة بالرقم اليمني (+967) والرصيد والنص جاهزاً للإرسال مباشرة من رقم الصيدلية.\n\n'
                    '2️⃣ عبر هاتف المدير (تطبيق PharmaOS Owner — مثالي عندما تكون الشريحة في جوال المدير):\n'
                    '   • اختر «هاتف المدير» أعلاه (أو اضغط زر «عبر هاتف المدير» بجانب أي عميل).\n'
                    '   • يرسل النظام بطاقة تذكير فورية عبر السحابة إلى «تطبيق المدير» على هاتفك تحتوي الرقم والرابط المباشر لتضغط إرسال من شريحتك/واتسابك بلمسة واحدة.\n\n'
                    '3️⃣ الإرسال الآلي المباشر (WhatsApp Business Cloud API من Meta):\n'
                    '   • أنشئ حساب مطور على developers.facebook.com، أضف رقم الصيدلية، وأدخل Phone Number ID + Access Token أعلاه.\n'
                    '   • عند تفعيله، يرسل النظام الرسائل مباشرة في الخلفية عبر خوادم Meta الرسمية دون فتح متصفح.',
                    style: TextStyle(height: 1.7, fontSize: 13),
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
            subtitle: Text('${log.body}\nالقناة: ${log.channel} • ${DateFormat('yyyy-MM-dd HH:mm').format(log.sentAt)}'),
            trailing: Chip(label: Text(log.status)),
          ),
        );
      },
    );
  }
}
