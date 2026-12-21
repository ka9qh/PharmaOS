// شاشة إدارة العملات وأسعار الصرف وفوارق الصرف للسوق اليمني - PharmaOS
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../../../../core/di/service_locator.dart';
import '../../data/opening_balances_repository.dart';

import '../../../../core/widgets/section_help_button.dart';
class ExchangeRatesScreen extends StatefulWidget {
  const ExchangeRatesScreen({super.key});

  @override
  State<ExchangeRatesScreen> createState() => _ExchangeRatesScreenState();
}

class _ExchangeRatesScreenState extends State<ExchangeRatesScreen> {
  final _fmt = NumberFormat('#,##0.##', 'en');
  List<ExchangeRateEntity> _rates = [];
  List<LegacyBalanceEntity> _balances = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final repo = sl<OpeningBalancesRepository>();
    final rates = await repo.getExchangeRates();
    final bals = await repo.getLegacyBalances();
    if (!mounted) return;
    setState(() {
      _rates = rates;
      _balances = bals;
      _loading = false;
    });
  }

  Future<void> _editRateDialog(ExchangeRateEntity rate) async {
    final ctrl = TextEditingController(text: rate.rateToBase.toStringAsFixed(2));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('تحديث سعر صرف ${rate.nameAr}'),
          content: TextField(
            controller: ctrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'سعر الصرف مقابل العملة الأساسية (ر.ي)', border: OutlineInputBorder()),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ السعر')),
          ],
        ),
      ),
    );
    final v = double.tryParse(ctrl.text.trim());
    ctrl.dispose();
    if (ok == true && v != null && v > 0) {
      await sl<OpeningBalancesRepository>().updateExchangeRate(rate.code, v);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rateMap = {for (final r in _rates) r.code: r.rateToBase};
    double totalFxVariance = 0.0;
    for (final b in _balances) {
      final curRate = rateMap[b.currencyCode] ?? b.exchangeRate;
      final revalued = b.amount * curRate;
      totalFxVariance += (revalued - b.baseAmount);
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('تعدد العملات وأسعار الصرف وفوارق الصرف'),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.exchangeRates),IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      color: Colors.indigo.shade50,
                      child: ListTile(
                        leading: const Icon(Icons.currency_exchange_rounded, color: Colors.indigo, size: 32),
                        title: const Text('إجمالي فوارق إعادة تقييم العملات على المديونيات الحالية', style: TextStyle(fontWeight: FontWeight.bold)),
                        trailing: Text(
                          '${totalFxVariance >= 0 ? '+' : ''}${_fmt.format(totalFxVariance)} ر.ي',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: totalFxVariance >= 0 ? Colors.green.shade800 : Colors.red.shade700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.separated(
                        itemCount: _rates.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final r = _rates[i];
                          final currencyDebt = _balances
                              .where((b) => b.currencyCode == r.code)
                              .fold<double>(0.0, (s, b) => s + b.amount);
                          return Card(
                            child: ListTile(
                              leading: CircleAvatar(child: Text(r.symbol, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
                              title: Text('${r.nameAr} (${r.code})', style: const TextStyle(fontWeight: FontWeight.bold)),
                              subtitle: Text('إجمالي المديونيات بهذه العملة: ${_fmt.format(currencyDebt)} ${r.symbol}'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('1 ${r.symbol} = ${_fmt.format(r.rateToBase)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal)),
                                  const SizedBox(width: 8),
                                  if (!r.isBase)
                                    FilledButton.tonal(
                                      onPressed: () => _editRateDialog(r),
                                      child: const Text('تعديل الصرف'),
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
              ),
      ),
    );
  }
}
