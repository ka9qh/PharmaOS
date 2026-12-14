// شاشة إنشاء فاتورة شراء عن بعد بنظام أونكس المحاسبي الذكي (باكت/شريط/حبة + فحص الرصيد النقدي الفعلي بالدرج)
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../models/models.dart';
import '../services/catalog_db_service.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';

class _DraftPurchaseLine {
  final int medicineId;
  final String medicineName;
  final String barcode;
  final String batchNumber;
  final DateTime expiryDate;
  final int totalPills;
  final int qtyPerPack;
  final int qtyPerStrip;
  final double unitPurchasePrice;
  final double unitSellingPrice;

  _DraftPurchaseLine({
    required this.medicineId,
    required this.medicineName,
    required this.barcode,
    required this.batchNumber,
    required this.expiryDate,
    required this.totalPills,
    required this.qtyPerPack,
    required this.qtyPerStrip,
    required this.unitPurchasePrice,
    required this.unitSellingPrice,
  });

  String get formattedQty => CloudMedicine.formatPackStripPill(
        totalPills: totalPills,
        qtyPerPack: qtyPerPack,
        qtyPerStrip: qtyPerStrip,
      );

  double get lineTotal => totalPills * unitPurchasePrice;
}

enum _MobileOnyxChoice {
  payAvailableAndCreditRemainder,
  ownerFundsDeficit,
  fullCredit,
  cancel,
}

class RemotePurchasesScreen extends StatefulWidget {
  final OwnerConfig config;

  const RemotePurchasesScreen({super.key, required this.config});

  @override
  State<RemotePurchasesScreen> createState() => _RemotePurchasesScreenState();
}

class _RemotePurchasesScreenState extends State<RemotePurchasesScreen> {
  final _invoiceNumCtrl = TextEditingController(
    text: 'RP-${DateTime.now().millisecondsSinceEpoch.toString().substring(6)}',
  );
  final _supplierCtrl = TextEditingController();
  final _paidCtrl = TextEditingController(text: '0');

  int? _selectedSupplierId;
  String _paymentType = 'cash';
  bool _sending = false;
  double? _liveDrawerCash;
  final List<_DraftPurchaseLine> _lines = [];
  final _fmt = NumberFormat('#,##0.##', 'en');

  @override
  void initState() {
    super.initState();
    _loadLiveDrawer();
  }

  Future<void> _loadLiveDrawer() async {
    try {
      final summary = await OwnerApiService.fetchDashboardSummary(widget.config);
      if (mounted) {
        setState(() => _liveDrawerCash = summary.cashInDrawer);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _invoiceNumCtrl.dispose();
    _supplierCtrl.dispose();
    _paidCtrl.dispose();
    super.dispose();
  }

  double get _totalAmount =>
      _lines.fold<double>(0.0, (sum, e) => sum + e.lineTotal);

  Future<void> _pickSupplier() async {
    final sups = await CatalogDbService.getSuppliers(limit: 300);
    if (!mounted) return;
    final ctrl = TextEditingController();
    var filtered = sups;

    final chosen = await showDialog<CatalogSupplierRow>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('اختيار مورد من الدليل (275+)', style: TextStyle(fontSize: 15)),
            content: SizedBox(
              width: 340,
              height: 360,
              child: Column(
                children: [
                  TextField(
                    controller: ctrl,
                    decoration: const InputDecoration(
                      hintText: 'ابحث باسم المورد...',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (v) {
                      final q = v.trim().toLowerCase();
                      setS(() {
                        filtered = sups
                            .where((s) => s.name.toLowerCase().contains(q))
                            .toList();
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final s = filtered[i];
                        return ListTile(
                          dense: true,
                          title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: s.contactInfo != null ? Text(s.contactInfo!) : null,
                          onTap: () => Navigator.pop(ctx, s),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();
    if (chosen != null && mounted) {
      setState(() {
        _selectedSupplierId = chosen.id;
        _supplierCtrl.text = chosen.name;
      });
    }
  }

  Future<void> _addMedicineLineDialog() async {
    final searchCtrl = TextEditingController();
    List<CatalogMedicineRow> results =
        await CatalogDbService.searchMedicines(limit: 40);
    CatalogMedicineRow? selected;
    final packsCtrl = TextEditingController(text: '5');
    final stripsCtrl = TextEditingController(text: '0');
    final pillsCtrl = TextEditingController(text: '0');
    final packCostCtrl = TextEditingController(text: '0');
    final packSellCtrl = TextEditingController(text: '0');
    final batchCtrl = TextEditingController(
      text: 'B-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}',
    );
    DateTime expiry = DateTime.now().add(const Duration(days: 540));

    if (!mounted) return;
    final line = await showDialog<_DraftPurchaseLine>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final qPack = (selected?.qtyPerPack ?? 1) > 0 ? (selected?.qtyPerPack ?? 1) : 1;
          final qStrip = (selected?.qtyPerStrip ?? 1) > 0 ? (selected?.qtyPerStrip ?? 1) : 1;
          final pillsPerPack = qPack * qStrip;
          final pk = int.tryParse(packsCtrl.text.trim()) ?? 0;
          final st = int.tryParse(stripsCtrl.text.trim()) ?? 0;
          final pl = int.tryParse(pillsCtrl.text.trim()) ?? 0;
          final totalPills = pillsPerPack > 1 ? ((pk * pillsPerPack) + (st * qStrip) + pl) : (pk > 0 ? pk : pl);

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('إضافة صنف لفاتورة الشراء (باكت/شريط/حبة)', style: TextStyle(fontSize: 14.5)),
              content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: searchCtrl,
                        decoration: const InputDecoration(
                          hintText: 'ابحث في 33,558 دواء...',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (v) async {
                          final found = await CatalogDbService.searchMedicines(
                            query: v,
                            limit: 30,
                          );
                          setS(() => results = found);
                        },
                      ),
                      const SizedBox(height: 8),
                      Container(
                        height: 125,
                        decoration: OwnerTheme.cardDecoration(borderRadius: 10),
                        child: ListView.separated(
                          itemCount: results.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final m = results[i];
                            final isSel = selected?.id == m.id;
                            return ListTile(
                              dense: true,
                              selected: isSel,
                              selectedTileColor: OwnerTheme.primaryTealSoft,
                              title: Text(m.nameAr, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                              subtitle: Text('${m.nameEn} • ${m.packSellingPrice > 0 ? m.packSellingPrice : m.sellingPrice} ر.ي', style: const TextStyle(fontSize: 11)),
                              onTap: () {
                                setS(() {
                                  selected = m;
                                  final qp = m.qtyPerPack > 0 ? m.qtyPerPack : 1;
                                  final qs = m.qtyPerStrip > 0 ? m.qtyPerStrip : 1;
                                  final ppp = qp * qs;
                                  final pSell = m.packSellingPrice > 0 ? m.packSellingPrice : (m.sellingPrice * ppp);
                                  final pCost = m.purchasePrice > 0 ? (m.purchasePrice * ppp) : (pSell * 0.8);
                                  packCostCtrl.text = pCost.toStringAsFixed(0);
                                  packSellCtrl.text = pSell.toStringAsFixed(0);
                                });
                              },
                            );
                          },
                        ),
                      ),
                      if (selected != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          '${selected!.nameAr} (${CloudMedicine.formatPackStripPill(totalPills: totalPills, qtyPerPack: qPack, qtyPerStrip: qStrip)})',
                          style: const TextStyle(fontWeight: FontWeight.w700, color: OwnerTheme.primaryTeal, fontSize: 12.5),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: packsCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(labelText: 'باكت'),
                                onChanged: (_) => setS(() {}),
                              ),
                            ),
                            if (qStrip > 1) ...[
                              const SizedBox(width: 6),
                              Expanded(
                                child: TextField(
                                  controller: stripsCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'شريط'),
                                  onChanged: (_) => setS(() {}),
                                ),
                              ),
                            ],
                            if (pillsPerPack > 1) ...[
                              const SizedBox(width: 6),
                              Expanded(
                                child: TextField(
                                  controller: pillsCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(labelText: 'حبة'),
                                  onChanged: (_) => setS(() {}),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: packCostCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(labelText: 'تكلفة الباكت'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: packSellCtrl,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: const InputDecoration(labelText: 'بيع الباكت'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: batchCtrl,
                                decoration: const InputDecoration(labelText: 'التشغيلة'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final picked = await showDatePicker(
                                  context: ctx,
                                  initialDate: expiry,
                                  firstDate: DateTime.now(),
                                  lastDate: DateTime.now().add(const Duration(days: 3650)),
                                );
                                if (picked != null) setS(() => expiry = picked);
                              },
                              icon: const Icon(Icons.calendar_today, size: 15),
                              label: Text(DateFormat('yyyy-MM-dd').format(expiry), style: const TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إلغاء'),
                ),
                ElevatedButton(
                  onPressed: selected == null || totalPills <= 0
                      ? null
                      : () {
                          final packCost = double.tryParse(packCostCtrl.text) ?? 0.0;
                          final packSell = double.tryParse(packSellCtrl.text) ?? 0.0;
                          final denom = pillsPerPack > 0 ? pillsPerPack : 1;
                          Navigator.pop(
                            ctx,
                            _DraftPurchaseLine(
                              medicineId: selected!.id,
                              medicineName: selected!.nameAr,
                              barcode: selected!.barcode,
                              batchNumber: batchCtrl.text.trim(),
                              expiryDate: expiry,
                              totalPills: totalPills,
                              qtyPerPack: qPack,
                              qtyPerStrip: qStrip,
                              unitPurchasePrice: packCost / denom,
                              unitSellingPrice: packSell / denom,
                            ),
                          );
                        },
                  child: const Text('إضافة'),
                ),
              ],
            ),
          );
        },
      ),
    );

    searchCtrl.dispose();
    packsCtrl.dispose();
    stripsCtrl.dispose();
    pillsCtrl.dispose();
    packCostCtrl.dispose();
    packSellCtrl.dispose();
    batchCtrl.dispose();

    if (line != null && mounted) {
      setState(() {
        _lines.add(line);
        if (_paymentType == 'cash') {
          _paidCtrl.text = _totalAmount.toStringAsFixed(0);
        }
      });
    }
  }

  /// فحص الرصيد النقدي الفعلي لدرج الصيدلية بمعيار أونكس قبل اعتماد الدفع النقدي من تطبيق المدير
  Future<({bool approved, double finalPaid, double ownerInjection})> _guardWithOnyxDrawerCheck(
    double requestedPaid,
  ) async {
    if (requestedPaid <= 0.01) {
      return (approved: true, finalPaid: 0.0, ownerInjection: 0.0);
    }

    double availableCash = _liveDrawerCash ?? 0.0;
    try {
      final summary = await OwnerApiService.fetchDashboardSummary(widget.config);
      availableCash = summary.cashInDrawer;
      if (mounted) setState(() => _liveDrawerCash = availableCash);
    } catch (_) {}

    if (requestedPaid <= availableCash + 0.01) {
      return (approved: true, finalPaid: requestedPaid, ownerInjection: 0.0);
    }

    final deficit = (requestedPaid - availableCash).clamp(0.0, double.infinity);
    if (!mounted) return (approved: false, finalPaid: 0.0, ownerInjection: 0.0);

    _MobileOnyxChoice selected = availableCash > 0
        ? _MobileOnyxChoice.payAvailableAndCreditRemainder
        : _MobileOnyxChoice.ownerFundsDeficit;

    final chosen = await showDialog<_MobileOnyxChoice>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.account_balance_wallet_rounded, color: OwnerTheme.accentAmber),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'تنبيه رصيد الدرج الفعلي (محاسبة أونكس)',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFCD34D)),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('المطلوب دفعه نقداً:', style: TextStyle(fontSize: 12)),
                            Text('${_fmt.format(requestedPaid)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold)),
                          ],
                        ),
                        const Divider(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('المتوفر فعلياً بالدرج الآن:', style: TextStyle(fontSize: 12)),
                            Text('${_fmt.format(availableCash)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, color: OwnerTheme.primaryTeal)),
                          ],
                        ),
                        const Divider(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('العجز (الفرق):', style: TextStyle(fontSize: 12)),
                            Text('${_fmt.format(deficit)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, color: OwnerTheme.dangerRed)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('اختر المعالجة المحاسبية:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                  if (availableCash > 0)
                    RadioListTile<_MobileOnyxChoice>(
                      contentPadding: EdgeInsets.zero,
                      value: _MobileOnyxChoice.payAvailableAndCreditRemainder,
                      groupValue: selected,
                      onChanged: (v) => setS(() => selected = v!),
                      title: Text('دفع المتوفر (${_fmt.format(availableCash)}) والباقي دين للمورد', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                      subtitle: Text('يُقيّد ${_fmt.format(deficit)} ر.ي آجل لصالح ${_supplierCtrl.text.trim()}', style: const TextStyle(fontSize: 11)),
                    ),
                  RadioListTile<_MobileOnyxChoice>(
                    contentPadding: EdgeInsets.zero,
                    value: _MobileOnyxChoice.ownerFundsDeficit,
                    groupValue: selected,
                    onChanged: (v) => setS(() => selected = v!),
                    title: Text('المدير يقدّم العجز (${_fmt.format(deficit)}) وتُسدد كاملة', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    subtitle: const Text('يُسجّل قيد تغذية صندوق من جاري المالك تلقائياً بالنظام', style: TextStyle(fontSize: 11)),
                  ),
                  RadioListTile<_MobileOnyxChoice>(
                    contentPadding: EdgeInsets.zero,
                    value: _MobileOnyxChoice.fullCredit,
                    groupValue: selected,
                    onChanged: (v) => setS(() => selected = v!),
                    title: const Text('تحويل الفاتورة بالكامل إلى دين آجل (0 مدفوع)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, _MobileOnyxChoice.cancel),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, selected),
                child: const Text('اعتماد المعالجة'),
              ),
            ],
          ),
        ),
      ),
    );

    if (chosen == null || chosen == _MobileOnyxChoice.cancel) {
      return (approved: false, finalPaid: 0.0, ownerInjection: 0.0);
    }
    switch (chosen) {
      case _MobileOnyxChoice.payAvailableAndCreditRemainder:
        return (approved: true, finalPaid: availableCash, ownerInjection: 0.0);
      case _MobileOnyxChoice.ownerFundsDeficit:
        return (approved: true, finalPaid: requestedPaid, ownerInjection: deficit);
      case _MobileOnyxChoice.fullCredit:
        return (approved: true, finalPaid: 0.0, ownerInjection: 0.0);
      case _MobileOnyxChoice.cancel:
        return (approved: false, finalPaid: 0.0, ownerInjection: 0.0);
    }
  }

  Future<void> _submitPurchase() async {
    if (_supplierCtrl.text.trim().isEmpty || _lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى تحديد المورد وإضافة صنف واحد على الأقل')),
      );
      return;
    }

    var requestedPaid = (double.tryParse(_paidCtrl.text.trim()) ?? 0.0).clamp(0.0, _totalAmount);
    final guard = await _guardWithOnyxDrawerCheck(requestedPaid);
    if (!guard.approved) return;

    setState(() {
      _sending = true;
      _paidCtrl.text = guard.finalPaid.toStringAsFixed(0);
      if (guard.finalPaid < _totalAmount) _paymentType = 'credit';
    });

    final payload = {
      'invoice_number': _invoiceNumCtrl.text.trim(),
      'supplier_id': _selectedSupplierId,
      'supplier_name': _supplierCtrl.text.trim(),
      'invoice_date': DateTime.now().toIso8601String(),
      'payment_type': guard.finalPaid >= _totalAmount ? 'cash' : 'credit',
      'total_amount': _totalAmount,
      'paid_amount': guard.finalPaid,
      'owner_injection_amount': guard.ownerInjection,
      'items': _lines
          .map((e) => {
                'medicine_id': e.medicineId,
                'medicine_name': e.medicineName,
                'barcode': e.barcode,
                'batch_number': e.batchNumber,
                'expiry_date': e.expiryDate.toIso8601String(),
                'quantity': e.totalPills,
                'purchase_price': e.unitPurchasePrice,
                'selling_price': e.unitSellingPrice,
              })
          .toList(),
    };

    final ok = await OwnerApiService.sendRemoteCommand(
      cfg: widget.config,
      commandType: 'add_purchase_invoice',
      payload: payload,
    );

    if (!mounted) return;
    setState(() => _sending = false);

    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم إرسال فاتورة الشراء واعتماد قيد أونكس المحاسبي بنجاح ✓'),
          backgroundColor: OwnerTheme.successGreen,
        ),
      );
      Navigator.pop(context);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر إرسال الفاتورة — تحقق من الاتصال بالسحابة'),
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
        appBar: AppBar(title: const Text('إدخال فاتورة شراء عن بعد')),
        body: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            if (_liveDrawerCash != null)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: OwnerTheme.primaryTealSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('الرصيد النقدي الفعلي بدرج الصيدلية الآن:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    Text('${_fmt.format(_liveDrawerCash)} ر.ي', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: OwnerTheme.primaryTeal)),
                  ],
                ),
              ),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: OwnerTheme.cardDecoration(),
              child: Column(
                children: [
                  TextField(
                    controller: _invoiceNumCtrl,
                    decoration: const InputDecoration(labelText: 'رقم الفاتورة المرجعي'),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _supplierCtrl,
                          decoration: const InputDecoration(labelText: 'اسم المورد / الشركة'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _pickSupplier,
                        icon: const Icon(Icons.list),
                        label: const Text('اختيار'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _paymentType,
                          decoration: const InputDecoration(labelText: 'طريقة الدفع'),
                          items: const [
                            DropdownMenuItem(value: 'cash', child: Text('نقدي (سداد كامل)')),
                            DropdownMenuItem(value: 'credit', child: Text('آجل / دفعة جزئية')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() {
                                _paymentType = v;
                                if (v == 'cash') {
                                  _paidCtrl.text = _totalAmount.toStringAsFixed(0);
                                } else if (v == 'credit' && _paidCtrl.text == _totalAmount.toStringAsFixed(0)) {
                                  _paidCtrl.text = '0';
                                }
                              });
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _paidCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'المبلغ المدفوع نقداً'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('الأصناف (${_lines.length})', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                ElevatedButton.icon(
                  onPressed: _addMedicineLineDialog,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('إضافة صنف'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_lines.isNotEmpty)
              Container(
                decoration: OwnerTheme.cardDecoration(),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: const [
                      DataColumn(label: Text('الصنف')),
                      DataColumn(label: Text('الكمية')),
                      DataColumn(label: Text('الإجمالي')),
                      DataColumn(label: Text('حذف')),
                    ],
                    rows: List.generate(_lines.length, (i) {
                      final l = _lines[i];
                      return DataRow(cells: [
                        DataCell(Text(l.medicineName)),
                        DataCell(Text(l.formattedQty, style: const TextStyle(fontWeight: FontWeight.w700, color: OwnerTheme.primaryTeal))),
                        DataCell(Text('${_fmt.format(l.lineTotal)} ر.ي')),
                        DataCell(
                          IconButton(
                            icon: const Icon(Icons.delete_outline, color: OwnerTheme.dangerRed, size: 18),
                            onPressed: () => setState(() => _lines.removeAt(i)),
                          ),
                        ),
                      ]);
                    }),
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: OwnerTheme.cardDecoration(),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('إجمالي الفاتورة:', style: TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    '${_fmt.format(_totalAmount)} ر.ي',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: OwnerTheme.primaryTeal),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _sending ? null : _submitPurchase,
                icon: _sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.send_rounded),
                label: Text(_sending ? 'جاري الإرسال...' : 'إرسال واعتماد الفاتورة في النظام'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
