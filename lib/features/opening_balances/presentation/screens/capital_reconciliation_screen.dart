// شاشة مطابقة الجرد والمديونية وترحيل الفارق إلى «ضمار المحل / رأس المال» - PharmaOS
// فصل محاسبي كامل: الفارق يرحَّل إلى حقوق الملكية (owner_capital_entries + 3101) وممنوع دخوله للصندوق النقدي (Cash 1101).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/di/service_locator.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../data/opening_balances_repository.dart';

import '../../../../core/widgets/section_help_button.dart';
class CapitalReconciliationScreen extends ConsumerStatefulWidget {
  const CapitalReconciliationScreen({super.key});

  @override
  ConsumerState<CapitalReconciliationScreen> createState() => _CapitalReconciliationScreenState();
}

class _CapitalReconciliationScreenState extends ConsumerState<CapitalReconciliationScreen> {
  final _fmt = NumberFormat('#,##0.##', 'en');
  final _openingCashCtrl = TextEditingController(text: '0');
  final _notesCtrl = TextEditingController();

  CapitalReconciliationSnapshot? _snapshot;
  List<OwnerCapitalEntryEntity> _entries = [];
  double _currentTotalCapital = 0.0;
  bool _loading = true;
  bool _posting = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _openingCashCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final repo = sl<OpeningBalancesRepository>();
      final cash = double.tryParse(_openingCashCtrl.text.trim()) ?? 0.0;
      final snap = await repo.computeCapitalReconciliation(openingCash: cash);
      final entries = await repo.getCapitalEntries();
      final totalCap = await repo.getCurrentNetOwnerCapital();
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        _entries = entries;
        _currentTotalCapital = totalCap;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _postReconciliation() async {
    final snap = _snapshot;
    if (snap == null) return;
    final openingCash = double.tryParse(_openingCashCtrl.text.trim()) ?? 0.0;
    final net = (snap.inventoryTotal + snap.customerReceivablesTotal + openingCash) -
        (snap.supplierPayablesTotal + snap.customerCreditsTotal);

    final statusDesc = net > 0
        ? 'الفارق موجب (+${_fmt.format(net)} ر.ي) ← سيُرحَّل إلى حساب «ضمار المحل (رأس المال)» ولن يُضاف إلى الصندوق النقدي.'
        : (net == 0
            ? 'تطابق تام (صافي ضمار المحل = 0 ر.ي).'
            : 'تنبيه: يوجد عجز افتتاحي (${_fmt.format(net)} ر.ي) ← سيُسجل كـ «عجز افتتاحي» في حقوق الملكية دون المساس بالصندوق.');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد اعتماد المطابقة والترحيل'),
          content: Text(statusDesc),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اعتماد وترحيل الآن')),
          ],
        ),
      ),
    );
    if (ok != true) return;

    setState(() => _posting = true);
    try {
      await sl<OpeningBalancesRepository>().postOpeningCapitalReconciliation(
        inventoryTotal: snap.inventoryTotal,
        customerReceivablesTotal: snap.customerReceivablesTotal,
        customerCreditsTotal: snap.customerCreditsTotal,
        supplierPayablesTotal: snap.supplierPayablesTotal,
        openingCash: openingCash,
        notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        userId: ref.read(authNotifierProvider).user?.id,
      );
      _notesCtrl.clear();
      await _loadData();
      if (mounted) {
        setState(() => _posting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم ترحيل مطابقة الجرد والمديونية إلى «ضمار المحل» بنجاح ✓'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _posting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ أثناء الترحيل: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _recordCapitalMovementDialog(String type) async {
    final amtCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final isAdd = type == 'capital_addition';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(isAdd ? 'زيادة ضمار المحل (إضافة رأس مال)' : 'مسحوبات مالك من ضمار المحل'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: amtCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'المبلغ (ر.ي) *', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(labelText: 'البيان / السبب', border: OutlineInputBorder()),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تسجيل الحركة')),
          ],
        ),
      ),
    );
    final amt = double.tryParse(amtCtrl.text.trim()) ?? 0;
    final note = noteCtrl.text.trim();
    amtCtrl.dispose();
    noteCtrl.dispose();
    if (ok == true && amt > 0) {
      await sl<OpeningBalancesRepository>().recordCapitalMovement(
        entryType: type,
        amount: amt,
        notes: note,
        userId: ref.read(authNotifierProvider).user?.id,
      );
      await _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snapshot;
    final openingCash = double.tryParse(_openingCashCtrl.text.trim()) ?? 0.0;
    final liveNet = snap == null
        ? 0.0
        : (snap.inventoryTotal + snap.customerReceivablesTotal + openingCash) -
            (snap.supplierPayablesTotal + snap.customerCreditsTotal);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('مطابقة الجرد والمديونية (ضمار المحل / رأس المال)'),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.capitalReconciliation),
            TextButton.icon(
              icon: const Icon(Icons.add_circle_outline),
              label: const Text('زيادة رأس مال'),
              onPressed: () => _recordCapitalMovementDialog('capital_addition'),
            ),
            TextButton.icon(
              icon: const Icon(Icons.remove_circle_outline, color: Colors.orange),
              label: const Text('مسحوبات مالك', style: TextStyle(color: Colors.orange)),
              onPressed: () => _recordCapitalMovementDialog('capital_withdrawal'),
            ),
            IconButton(icon: const Icon(Icons.refresh), onPressed: _loadData),
          ],
        ),
        body: _loading || snap == null
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // بطاقة رصيد ضمار المحل المعتمد حالياً (منفصل تماماً عن الصندوق)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: [Color(0xFF0F172A), Color(0xFF1E3A8A)]),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.account_balance_rounded, color: Colors.amberAccent, size: 40),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('إجمالي ضمار المحل (رأس المال المعتمد) — مستقل عن الصندوق النقدي', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                                const SizedBox(height: 4),
                                Text(
                                  '${_fmt.format(_currentTotalCapital)} ر.ي',
                                  style: const TextStyle(color: Colors.amberAccent, fontSize: 26, fontWeight: FontWeight.w900),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // معادلة المطابقة التلقائية
                    Card(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('معادلة مطابقة الجرد والمديونية الافتتاحية', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 12),
                            _eqRow('(+) إجمالي الجرد المعتمد (${snap.inventorySourceLabel})', snap.inventoryTotal, Colors.teal),
                            _eqRow('(+) ديون العملاء لنا (أرصدة مدينة)', snap.customerReceivablesTotal, Colors.blue),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(
                                children: [
                                  const Expanded(child: Text('(+) النقدية الافتتاحية المصرح بها في الصندوق (اختياري)', style: TextStyle(fontWeight: FontWeight.w600))),
                                  SizedBox(
                                    width: 180,
                                    child: TextField(
                                      controller: _openingCashCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      textAlign: TextAlign.center,
                                      decoration: const InputDecoration(isDense: true, suffixText: 'ر.ي', border: OutlineInputBorder()),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Divider(),
                            _eqRow('(-) ديون الموردين علينا (أرصدة دائنة)', snap.supplierPayablesTotal, Colors.red.shade700),
                            _eqRow('(-) أرصدة العملاء الدائنة (لهم عندنا)', snap.customerCreditsTotal, Colors.orange.shade800),
                            const Divider(thickness: 1.5),
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: liveNet > 0
                                    ? Colors.green.shade50
                                    : (liveNet == 0 ? Colors.blue.shade50 : Colors.red.shade50),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: liveNet > 0 ? Colors.green : (liveNet == 0 ? Colors.blue : Colors.red),
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    liveNet > 0
                                        ? 'صافي ضمار المحل (زيادة تُرحَّل لرأس المال فقط):'
                                        : (liveNet == 0 ? 'تطابق تام (ضمار المحل = 0):' : 'عجز افتتاحي (يُسجل في حقوق الملكية فقط):'),
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                  Text(
                                    '${_fmt.format(liveNet)} ر.ي',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                      fontSize: 20,
                                      color: liveNet >= 0 ? Colors.green.shade800 : Colors.red.shade800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _notesCtrl,
                              decoration: const InputDecoration(labelText: 'ملاحظات اعتماد المطابقة (اختياري)', border: OutlineInputBorder()),
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1E3A8A)),
                                icon: _posting
                                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                    : const Icon(Icons.verified_rounded),
                                label: const Text('اعتماد المطابقة وترحيل الفارق إلى «ضمار المحل»', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                onPressed: _posting ? null : _postReconciliation,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),

                    const Text('سجل حركات ضمار المحل (حقوق الملكية)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    const SizedBox(height: 8),
                    if (_entries.isEmpty)
                      const Card(child: Padding(padding: EdgeInsets.all(20), child: Center(child: Text('لم يتم ترحيل أي قيد لضمار المحل بعد.'))))
                    else
                      ..._entries.map((e) => Card(
                            child: ListTile(
                              leading: Icon(
                                e.netCapital >= 0 ? Icons.trending_up_rounded : Icons.warning_amber_rounded,
                                color: e.netCapital >= 0 ? Colors.green : Colors.red,
                              ),
                              title: Text('${_labelForType(e.entryType)} — ${_fmt.format(e.netCapital)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold)),
                              subtitle: Text(
                                'الجرد: ${_fmt.format(e.inventoryTotal)} | عملاء: ${_fmt.format(e.receivablesTotal)} | موردين: ${_fmt.format(e.payablesTotal)} | ${DateFormat('yyyy-MM-dd HH:mm').format(e.createdAt)}\n${e.notes ?? ''}',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                          )),
                  ],
                ),
              ),
      ),
    );
  }

  String _labelForType(String t) {
    switch (t) {
      case 'opening_capital':
        return 'ضمار محل افتتاحي';
      case 'opening_deficit':
        return 'عجز افتتاحي (حقوق ملكية)';
      case 'capital_addition':
        return 'زيادة رأس مال';
      case 'capital_withdrawal':
        return 'مسحوبات مالك';
      default:
        return t;
    }
  }

  Widget _eqRow(String label, double val, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text('${_fmt.format(val)} ر.ي', style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: 15)),
        ],
      ),
    );
  }
}
