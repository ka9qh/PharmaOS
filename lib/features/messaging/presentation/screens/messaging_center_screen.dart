// شاشة مركز الرسائل والتواصل وتذكير التحصيل التلقائي للعملاء والموردين - PharmaOS
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../data/messaging_service.dart';

class _PartyDueRow {
  final String partyType;
  final int partyId;
  final String name;
  final String phone;
  final double balance;
  bool selected = false;

  _PartyDueRow({
    required this.partyType,
    required this.partyId,
    required this.name,
    required this.phone,
    required this.balance,
  });
}

class MessagingCenterScreen extends ConsumerStatefulWidget {
  const MessagingCenterScreen({super.key});

  @override
  ConsumerState<MessagingCenterScreen> createState() => _MessagingCenterScreenState();
}

class _MessagingCenterScreenState extends ConsumerState<MessagingCenterScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<_PartyDueRow> _overdueCustomers = [];
  List<_PartyDueRow> _suppliersList = [];
  List<MessageLogEntity> _logs = [];
  bool _loading = true;

  String _selectedTemplateName = MessagingService.defaultTemplates.first.name;
  final _templateBodyCtrl = TextEditingController(text: MessagingService.defaultTemplates.first.body);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _templateBodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final db = sl<AppDatabase>();
      final custRows = await db.customSelect(
        'SELECT c.id, c.name, COALESCE(c.phone, \'\') AS phone, '
        'COALESCE((SELECT SUM(s.total_amount) FROM sales s WHERE s.customer_id = c.id AND s.payment_method = \'آجل\' AND s.status != \'cancelled\'), 0) '
        '- COALESCE((SELECT SUM(cp.amount) FROM customer_payments cp WHERE cp.customer_id = c.id), 0) '
        '+ COALESCE((SELECT SUM(CASE WHEN lb.direction = \'debit_receivable\' THEN lb.base_amount ELSE -lb.base_amount END) FROM legacy_balances lb WHERE lb.party_type = \'customer\' AND lb.party_id = c.id), 0) AS bal '
        'FROM customers c ORDER BY bal DESC;',
      ).get();

      final supRows = await db.customSelect(
        'SELECT s.id, s.name, COALESCE(s.contact_info, \'\') AS phone, '
        'COALESCE((SELECT SUM(p.total_amount - p.paid_amount) FROM purchases p WHERE p.supplier_id = s.id), 0) '
        '- COALESCE((SELECT SUM(vp.amount) FROM vendor_payments vp WHERE vp.supplier_id = s.id), 0) '
        '+ COALESCE((SELECT SUM(CASE WHEN lb.direction = \'credit_payable\' THEN lb.base_amount ELSE -lb.base_amount END) FROM legacy_balances lb WHERE lb.party_type = \'supplier\' AND lb.party_id = s.id), 0) AS bal '
        'FROM suppliers s ORDER BY bal DESC LIMIT 100;',
      ).get();

      final history = await sl<MessagingService>().getHistory();

      if (!mounted) return;
      setState(() {
        _overdueCustomers = custRows
            .map((r) => _PartyDueRow(
                  partyType: 'customer',
                  partyId: r.read<int>('id'),
                  name: r.read<String>('name'),
                  phone: r.read<String>('phone'),
                  balance: (r.data['bal'] as num?)?.toDouble() ?? 0.0,
                ))
            .where((x) => x.balance > 0)
            .toList();
        _suppliersList = supRows
            .map((r) => _PartyDueRow(
                  partyType: 'supplier',
                  partyId: r.read<int>('id'),
                  name: r.read<String>('name'),
                  phone: r.read<String>('phone'),
                  balance: (r.data['bal'] as num?)?.toDouble() ?? 0.0,
                ))
            .where((x) => x.balance > 0 || x.phone.isNotEmpty)
            .toList();
        _logs = history;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendToRow(_PartyDueRow row) async {
    if (row.phone.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('لا يوجد رقم هاتف مسجل لـ ${row.name}'), backgroundColor: Colors.orange),
      );
      return;
    }
    final rendered = MessagingService.renderTemplate(
      _templateBodyCtrl.text,
      name: row.name,
      balance: row.balance,
    );
    await sl<MessagingService>().sendAndLog(
      partyType: row.partyType,
      partyId: row.partyId,
      partyName: row.name,
      phone: row.phone,
      templateName: _selectedTemplateName,
      body: rendered,
    );
    await _loadAll();
  }

  Future<void> _sendBulkSelected(List<_PartyDueRow> rows) async {
    final chosen = rows.where((r) => r.selected && r.phone.trim().isNotEmpty).toList();
    if (chosen.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('حدد جهة واحدة على الأقل لها رقم هاتف أولاً'), backgroundColor: Colors.orange),
      );
      return;
    }
    for (final r in chosen) {
      await _sendToRow(r);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('نظام الرسائل وتذكير التحصيل التلقائي (WhatsApp / SMS)'),
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              Tab(icon: const Icon(Icons.notifications_active_outlined), text: 'تحصيل العملاء (${_overdueCustomers.length})'),
              Tab(icon: const Icon(Icons.local_shipping_outlined), text: 'مراسلة الموردين (${_suppliersList.length})'),
              Tab(icon: const Icon(Icons.history), text: 'سجل الرسائل (${_logs.length})'),
            ],
          ),
        ),
        body: Column(
          children: [
            // محرر القالب السريع بالمتغيرات
            Container(
              padding: const EdgeInsets.all(12),
              color: Colors.white,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('قالب الرسالة:', style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(width: 10),
                      Wrap(
                        spacing: 6,
                        children: MessagingService.defaultTemplates.map((t) {
                          return ChoiceChip(
                            label: Text(t.name, style: const TextStyle(fontSize: 11.5)),
                            selected: _selectedTemplateName == t.name,
                            onSelected: (_) => setState(() {
                              _selectedTemplateName = t.name;
                              _templateBodyCtrl.text = t.body;
                            }),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _templateBodyCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'نص الرسالة (المتغيرات المتاحة: {name} {balance} {currency} {date})',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildPartyList(_overdueCustomers),
                        _buildPartyList(_suppliersList),
                        _buildLogsList(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPartyList(List<_PartyDueRow> rows) {
    if (rows.isEmpty) {
      return const Center(child: Text('لا توجد أرصدة مستحقة للمراسلة حالياً.'));
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.select_all, size: 18),
                label: const Text('تحديد الكل'),
                onPressed: () => setState(() {
                  for (final r in rows) {
                    r.selected = true;
                  }
                }),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF16A34A)),
                icon: const Icon(Icons.send_rounded, size: 18),
                label: const Text('إرسال جماعي للمحددين عبر واتساب'),
                onPressed: () => _sendBulkSelected(rows),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: rows.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (_, i) {
              final r = rows[i];
              return Card(
                child: ListTile(
                  leading: Checkbox(
                    value: r.selected,
                    onChanged: (v) => setState(() => r.selected = v ?? false),
                  ),
                  title: Text(r.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text('الهاتف: ${r.phone.isEmpty ? 'غير مسجل' : r.phone} • الرصيد: ${_fmt.format(r.balance)} ر.ي'),
                  trailing: FilledButton.tonalIcon(
                    icon: const Icon(Icons.chat_outlined, color: Color(0xFF16A34A), size: 18),
                    label: const Text('إرسال واتساب'),
                    onPressed: () => _sendToRow(r),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildLogsList() {
    if (_logs.isEmpty) return const Center(child: Text('سجل الرسائل فارغ.'));
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _logs.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final l = _logs[i];
        return Card(
          child: ListTile(
            leading: Icon(l.status == 'sent' ? Icons.check_circle : Icons.error_outline, color: l.status == 'sent' ? Colors.green : Colors.red),
            title: Text('${l.partyName} (${l.phone}) — ${l.templateName}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            subtitle: Text('${l.body}\n${DateFormat('yyyy-MM-dd HH:mm').format(l.sentAt)}', style: const TextStyle(fontSize: 11.5)),
          ),
        );
      },
    );
  }
}
