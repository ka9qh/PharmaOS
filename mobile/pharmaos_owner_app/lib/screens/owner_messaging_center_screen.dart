// مركز الرسائل وربط الواتساب والـ SMS على هاتف المدير + الوكيل الذكي AI - PharmaOS Owner App
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/owner_ai_service.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';

class OwnerMessagingCenterScreen extends StatefulWidget {
  final OwnerConfig config;

  const OwnerMessagingCenterScreen({super.key, required this.config});

  @override
  State<OwnerMessagingCenterScreen> createState() => _OwnerMessagingCenterScreenState();
}

class _OwnerMessagingCenterScreenState extends State<OwnerMessagingCenterScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');
  final _searchCtrl = TextEditingController();

  List<IncomingReminderTask> _incomingReminders = [];
  List<CloudCustomer> _customers = [];
  List<CloudSupplier> _suppliers = [];
  bool _loading = true;
  bool _showSuppliers = false;
  bool _onlyIndebted = false;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadAll();
    _pollTimer = Timer.periodic(const Duration(seconds: 6), (_) => _loadAll(silent: true));
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final results = await Future.wait([
        OwnerApiService.fetchChatMessages(widget.config),
        OwnerApiService.fetchCustomers(widget.config),
        OwnerApiService.fetchSuppliers(widget.config),
      ]);
      final msgs = results[0] as List<OwnerChatMessage>;
      final reminders = <IncomingReminderTask>[];
      for (final m in msgs.reversed) {
        final parsed = OwnerAiService.parseIncomingReminder(m);
        if (parsed != null) reminders.add(parsed);
      }

      if (!mounted) return;
      setState(() {
        _incomingReminders = reminders;
        _customers = results[1] as List<CloudCustomer>;
        _suppliers = results[2] as List<CloudSupplier>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirmSentToDesktop(IncomingReminderTask task, String channelLabel) async {
    await OwnerApiService.sendChatMessage(
      cfg: widget.config,
      messageText: '✅ تم إرسال تذكير (${task.partyName} • +${task.phone}) عبر $channelLabel من هاتف المدير.',
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم إرسال التأكيد لنظام الصيدلية ✓'),
          backgroundColor: OwnerTheme.successGreen,
        ),
      );
    }
  }

  Future<void> _openComposeAndSendSheet({
    required String partyName,
    required String partyType,
    required String rawPhone,
    required double balance,
  }) async {
    final phoneCtrl = TextEditingController(text: rawPhone);
    final isSup = partyType == 'supplier';
    final defaultBody = isSup
        ? 'السلام عليكم الإخوة $partyName، نحيطكم علماً بأن رصيدكم الحالي لدى صيدلية ${widget.config.pharmacyName} هو ${_fmt.format(balance)} ر.ي. نرجو المطابقة ولكم جزيل الشكر.'
        : 'السلام عليكم الأخ/ت $partyName، نذكركم بلطف بوجود رصيد مستحق لصالح صيدلية ${widget.config.pharmacyName} بمبلغ ${_fmt.format(balance)} ر.ي. نشكر تعاونكم الدائم.';
    final bodyCtrl = TextEditingController(text: defaultBody);
    bool generatingAi = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: OwnerTheme.cardBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.send_to_mobile_rounded, color: OwnerTheme.primaryTeal),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'إرسال تذكير إلى $partyName',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                      ),
                    ),
                    TextButton.icon(
                      icon: generatingAi
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.auto_awesome_rounded, size: 17),
                      label: const Text('صياغة بالذكاء AI'),
                      onPressed: generatingAi
                          ? null
                          : () async {
                              setS(() => generatingAi = true);
                              try {
                                final aiText = await OwnerAiService.generateCollectionReminder(
                                  partyName: partyName,
                                  partyType: partyType,
                                  balance: balance,
                                  pharmacyName: widget.config.pharmacyName,
                                );
                                bodyCtrl.text = aiText;
                              } catch (_) {}
                              if (ctx.mounted) setS(() => generatingAi = false);
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'رقم الهاتف / الواتساب (مثال: 777123456)',
                    prefixIcon: Icon(Icons.phone_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: bodyCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: 'نص الرسالة'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                        icon: const Icon(Icons.chat_rounded, size: 18),
                        label: const Text('إرسال واتساب'),
                        onPressed: () async {
                          final ok = await OwnerAiService.launchWhatsApp(
                            phone: phoneCtrl.text.trim(),
                            body: bodyCtrl.text.trim(),
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (!ok && mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('تأكد من إدخال رقم هاتف صحيح'), backgroundColor: OwnerTheme.dangerRed),
                            );
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.sms_outlined, size: 18),
                        label: const Text('إرسال SMS (الشريحة)'),
                        onPressed: () async {
                          final ok = await OwnerAiService.launchSms(
                            phone: phoneCtrl.text.trim(),
                            body: bodyCtrl.text.trim(),
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (!ok && mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('تأكد من إدخال رقم هاتف صحيح'), backgroundColor: OwnerTheme.dangerRed),
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    phoneCtrl.dispose();
    bodyCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: OwnerTheme.lightBg,
        appBar: AppBar(
          title: const Text('مركز الرسائل والواتساب وSMS'),
          actions: [
            IconButton(
              tooltip: 'تحديث',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => _loadAll(),
            ),
          ],
          bottom: TabBar(
            controller: _tabController,
            labelColor: OwnerTheme.primaryTeal,
            indicatorColor: OwnerTheme.primaryTeal,
            tabs: [
              Tab(
                icon: const Icon(Icons.mark_chat_unread_outlined, size: 19),
                text: 'الواردة من النظام (${_incomingReminders.length})',
              ),
              const Tab(
                icon: Icon(Icons.people_outline_rounded, size: 19),
                text: 'العملاء والموردون',
              ),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                controller: _tabController,
                children: [
                  _buildIncomingRemindersTab(),
                  _buildDirectContactsTab(),
                ],
              ),
      ),
    );
  }

  Widget _buildIncomingRemindersTab() {
    if (_incomingReminders.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.send_to_mobile_rounded, size: 54, color: OwnerTheme.primaryTeal.withValues(alpha: 0.4)),
              const SizedBox(height: 12),
              const Text(
                'لا توجد طلبات تذكير واردة من النظام حالياً',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
              const SizedBox(height: 6),
              const Text(
                'عند اختيار «إرسال عبر هاتف المدير» في نظام الكمبيوتر، ستصل بطاقة الرسالة هنا فوراً لتضغط إرسال عبر واتساب أو SMS من رقمك وشريحتك مباشرة.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: OwnerTheme.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadAll(),
      child: ListView.separated(
        padding: const EdgeInsets.all(14),
        itemCount: _incomingReminders.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final task = _incomingReminders[i];
          return Container(
            padding: const EdgeInsets.all(14),
            decoration: OwnerTheme.cardDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const CircleAvatar(
                      radius: 18,
                      backgroundColor: OwnerTheme.primaryTealSoft,
                      child: Icon(Icons.notifications_active_outlined, color: OwnerTheme.primaryTeal, size: 19),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(task.partyName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                          Text(
                            '+${task.phone} • ${DateFormat('yyyy-MM-dd HH:mm').format(task.createdAt)}',
                            style: const TextStyle(fontSize: 11.5, color: OwnerTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'اتصال مباشر',
                      icon: const Icon(Icons.call_outlined, color: OwnerTheme.accentBlue),
                      onPressed: () => OwnerAiService.launchDialer(task.phone),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: OwnerTheme.lightBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(task.body, style: const TextStyle(fontSize: 12.5, height: 1.45)),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                      icon: const Icon(Icons.chat_rounded, size: 17),
                      label: const Text('إرسال واتساب'),
                      onPressed: () async {
                        await OwnerAiService.launchWhatsApp(phone: task.phone, body: task.body);
                        await _confirmSentToDesktop(task, 'واتساب');
                      },
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.sms_outlined, size: 17),
                      label: const Text('إرسال SMS'),
                      onPressed: () async {
                        await OwnerAiService.launchSms(phone: task.phone, body: task.body);
                        await _confirmSentToDesktop(task, 'SMS');
                      },
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildDirectContactsTab() {
    final q = _searchCtrl.text.trim().toLowerCase();
    final filteredCusts = _customers.where((c) {
      if (_onlyIndebted && c.totalDebt <= 0) return false;
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) || c.phone.toLowerCase().contains(q);
    }).toList();
    final filteredSups = _suppliers.where((s) {
      if (_onlyIndebted && s.totalDebt <= 0) return false;
      if (q.isEmpty) return true;
      return s.name.toLowerCase().contains(q) || s.phone.toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      label: Text('العملاء (${_customers.length})'),
                      selected: !_showSuppliers,
                      onSelected: (_) => setState(() => _showSuppliers = false),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ChoiceChip(
                      label: Text('الموردون (${_suppliers.length})'),
                      selected: _showSuppliers,
                      onSelected: (_) => setState(() => _showSuppliers = true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('عليهم رصيد فقط'),
                    selected: _onlyIndebted,
                    onSelected: (v) => setState(() => _onlyIndebted = v),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _searchCtrl,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'ابحث بالاسم أو رقم الهاتف...',
                  prefixIcon: Icon(Icons.search),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _showSuppliers
              ? (filteredSups.isEmpty
                  ? const Center(child: Text('لا يوجد موردون مطابقون'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: filteredSups.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final s = filteredSups[i];
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: OwnerTheme.cardDecoration(),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(s.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                                    Text(
                                      '${s.phone.isNotEmpty ? s.phone : 'بدون رقم'} • الرصيد: ${_fmt.format(s.totalDebt)} ر.ي',
                                      style: const TextStyle(fontSize: 11.5, color: OwnerTheme.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: OwnerTheme.primaryTeal,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                ),
                                icon: const Icon(Icons.send_rounded, size: 16),
                                label: const Text('رسالة / AI', style: TextStyle(fontSize: 12)),
                                onPressed: () => _openComposeAndSendSheet(
                                  partyName: s.name,
                                  partyType: 'supplier',
                                  rawPhone: s.phone,
                                  balance: s.totalDebt,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ))
              : (filteredCusts.isEmpty
                  ? const Center(child: Text('لا يوجد عملاء مطابقون'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: filteredCusts.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final c = filteredCusts[i];
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: OwnerTheme.cardDecoration(),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(c.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                                    Text(
                                      '${c.phone.isNotEmpty ? c.phone : 'بدون رقم'} • الرصيد: ${_fmt.format(c.totalDebt)} ر.ي',
                                      style: const TextStyle(fontSize: 11.5, color: OwnerTheme.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: OwnerTheme.primaryTeal,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                ),
                                icon: const Icon(Icons.send_rounded, size: 16),
                                label: const Text('رسالة / AI', style: TextStyle(fontSize: 12)),
                                onPressed: () => _openComposeAndSendSheet(
                                  partyName: c.name,
                                  partyType: 'customer',
                                  rawPhone: c.phone,
                                  balance: c.totalDebt,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    )),
        ),
      ],
    );
  }
}
