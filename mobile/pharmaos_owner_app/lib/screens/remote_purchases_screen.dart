// شاشة إنشاء فاتورة شراء عن بعد وإرسالها للنظام المكتبي (مربوطة بكتالوج الـ 33,558 دواء و 275 مورد)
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
  final int quantity;
  final double purchasePrice;
  final double sellingPrice;

  _DraftPurchaseLine({
    required this.medicineId,
    required this.medicineName,
    required this.barcode,
    required this.batchNumber,
    required this.expiryDate,
    required this.quantity,
    required this.purchasePrice,
    required this.sellingPrice,
  });

  double get lineTotal => quantity * purchasePrice;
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
  final List<_DraftPurchaseLine> _lines = [];
  final _fmt = NumberFormat('#,##0.##', 'en');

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
    final qtyCtrl = TextEditingController(text: '10');
    final costCtrl = TextEditingController(text: '0');
    final sellCtrl = TextEditingController(text: '0');
    final batchCtrl = TextEditingController(
      text: 'B-${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}',
    );
    DateTime expiry = DateTime.now().add(const Duration(days: 540));

    if (!mounted) return;
    final line = await showDialog<_DraftPurchaseLine>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إضافة صنف لفاتورة الشراء', style: TextStyle(fontSize: 15)),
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
                      height: 135,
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
                            subtitle: Text('${m.nameEn} • ${m.sellingPrice} ر.ي', style: const TextStyle(fontSize: 11)),
                            onTap: () {
                              setS(() {
                                selected = m;
                                costCtrl.text = m.purchasePrice.toString();
                                sellCtrl.text = m.sellingPrice.toString();
                              });
                            },
                          );
                        },
                      ),
                    ),
                    if (selected != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        'الصنف المختار: ${selected!.nameAr}',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: OwnerTheme.primaryTeal, fontSize: 12.5),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: qtyCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'الكمية'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: batchCtrl,
                              decoration: const InputDecoration(labelText: 'التشغيلة'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: costCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر التكلفة'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: sellCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'سعر البيع'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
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
                        icon: const Icon(Icons.calendar_today, size: 16),
                        label: Text('الانتهاء: ${DateFormat('yyyy-MM-dd').format(expiry)}'),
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
                onPressed: selected == null
                    ? null
                    : () {
                        Navigator.pop(
                          ctx,
                          _DraftPurchaseLine(
                            medicineId: selected!.id,
                            medicineName: selected!.nameAr,
                            barcode: selected!.barcode,
                            batchNumber: batchCtrl.text.trim(),
                            expiryDate: expiry,
                            quantity: int.tryParse(qtyCtrl.text) ?? 1,
                            purchasePrice: double.tryParse(costCtrl.text) ?? 0.0,
                            sellingPrice: double.tryParse(sellCtrl.text) ?? 0.0,
                          ),
                        );
                      },
                child: const Text('إضافة'),
              ),
            ],
          ),
        ),
      ),
    );

    searchCtrl.dispose();
    qtyCtrl.dispose();
    costCtrl.dispose();
    sellCtrl.dispose();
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

  Future<void> _submitPurchase() async {
    if (_supplierCtrl.text.trim().isEmpty || _lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى تحديد المورد وإضافة صنف واحد على الأقل')),
      );
      return;
    }

    setState(() => _sending = true);
    final payload = {
      'invoice_number': _invoiceNumCtrl.text.trim(),
      'supplier_id': _selectedSupplierId,
      'supplier_name': _supplierCtrl.text.trim(),
      'invoice_date': DateTime.now().toIso8601String(),
      'payment_type': _paymentType,
      'total_amount': _totalAmount,
      'paid_amount': double.tryParse(_paidCtrl.text) ?? 0.0,
      'items': _lines
          .map((e) => {
                'medicine_id': e.medicineId,
                'medicine_name': e.medicineName,
                'barcode': e.barcode,
                'batch_number': e.batchNumber,
                'expiry_date': e.expiryDate.toIso8601String(),
                'quantity': e.quantity,
                'purchase_price': e.purchasePrice,
                'selling_price': e.sellingPrice,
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
          content: Text('تم إرسال فاتورة الشراء للنظام المكتبي بنجاح'),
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
                          decoration: const InputDecoration(labelText: 'المبلغ المدفوع'),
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
                      DataColumn(label: Text('التكلفة')),
                      DataColumn(label: Text('الإجمالي')),
                      DataColumn(label: Text('حذف')),
                    ],
                    rows: List.generate(_lines.length, (i) {
                      final l = _lines[i];
                      return DataRow(cells: [
                        DataCell(Text(l.medicineName)),
                        DataCell(Text('${l.quantity}')),
                        DataCell(Text('${_fmt.format(l.purchasePrice)}')),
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
