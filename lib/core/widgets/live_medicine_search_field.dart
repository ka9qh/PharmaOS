// مكون البحث الفوري الشامل عن الأدوية من أول حرف عبر قاعدة البيانات الكاملة (33,558+ صنف) - PharmaOS
// يمنع تماماً مشكلة محدودية أول 200 صنف ويدعم تطبيع العربية والبحث متعدد الكلمات والباركود
import 'dart:async';
import 'package:flutter/material.dart';
import '../di/service_locator.dart';
import '../utils/unit_converter.dart';
import '../../features/medicines/domain/entities/medicines_entity.dart';
import '../../features/medicines/domain/repositories/medicines_repository.dart';

/// حقل بحث فوري مدمج يبحث مباشرة في كامل دليل الأدوية من الحرف الأول بدون أي تأخير
class LiveMedicineSearchField extends StatefulWidget {
  final String initialText;
  final String labelText;
  final String? hintText;
  final ValueChanged<MedicineEntity> onSelected;
  final ValueChanged<String>? onTextChanged;
  final VoidCallback? onAddNewMedicine;
  final bool autofocus;
  final int maxResults;

  const LiveMedicineSearchField({
    super.key,
    this.initialText = '',
    this.labelText = 'ابحث عن الدواء بالاسم أو التركيبة أو الباركود',
    this.hintText,
    required this.onSelected,
    this.onTextChanged,
    this.onAddNewMedicine,
    this.autofocus = false,
    this.maxResults = 15,
  });

  @override
  State<LiveMedicineSearchField> createState() => _LiveMedicineSearchFieldState();
}

class _LiveMedicineSearchFieldState extends State<LiveMedicineSearchField> {
  late final TextEditingController _ctrl;
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  int _searchSeq = 0;
  bool _isSearching = false;
  bool _showDropdown = false;
  List<MedicineEntity> _results = [];

  void _onFocusChanged() {
    if (!_focusNode.hasFocus && mounted) {
      Future.delayed(const Duration(milliseconds: 180), () {
        if (mounted && !_focusNode.hasFocus) {
          setState(() => _showDropdown = false);
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant LiveMedicineSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialText != oldWidget.initialText &&
        widget.initialText.isNotEmpty &&
        widget.initialText != _ctrl.text) {
      _ctrl.text = widget.initialText;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focusNode.removeListener(_onFocusChanged);
    _ctrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onChanged(String raw) {
    widget.onTextChanged?.call(raw);
    _debounce?.cancel();
    final q = raw.trim();
    if (q.isEmpty) {
      setState(() {
        _results = [];
        _showDropdown = false;
        _isSearching = false;
      });
      return;
    }

    final seq = ++_searchSeq;
    setState(() {
      _isSearching = true;
      _showDropdown = true;
    });

    _debounce = Timer(const Duration(milliseconds: 110), () async {
      try {
        final meds = await sl<MedicinesRepository>().getAll(
          searchQuery: q,
          limit: widget.maxResults,
        );
        if (!mounted || seq != _searchSeq) return;
        setState(() {
          _results = meds;
          _isSearching = false;
          _showDropdown = true;
        });
      } catch (_) {
        if (!mounted || seq != _searchSeq) return;
        setState(() => _isSearching = false);
      }
    });
  }

  Future<void> _onSubmitted(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) return;
    final repo = sl<MedicinesRepository>();
    final byBarcode = await repo.getByBarcode(q);
    if (byBarcode != null && mounted) {
      _pick(byBarcode);
      return;
    }
    if (_results.isNotEmpty) {
      _pick(_results.first);
      return;
    }
    final meds = await repo.getAll(searchQuery: q, limit: 1);
    if (meds.isNotEmpty && mounted) {
      _pick(meds.first);
    }
  }

  void _pick(MedicineEntity med) {
    _debounce?.cancel();
    setState(() {
      _ctrl.text = med.nameAr;
      _results = [];
      _showDropdown = false;
      _isSearching = false;
    });
    widget.onSelected(med);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _ctrl,
          focusNode: _focusNode,
          autofocus: widget.autofocus,
          onChanged: _onChanged,
          onSubmitted: _onSubmitted,
          decoration: InputDecoration(
            labelText: widget.labelText,
            hintText: widget.hintText,
            prefixIcon: const Icon(Icons.search_rounded, color: Colors.teal),
            border: const OutlineInputBorder(),
            isDense: true,
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isSearching)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else if (_ctrl.text.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    tooltip: 'مسح البحث',
                    onPressed: () {
                      _ctrl.clear();
                      _onChanged('');
                      _focusNode.requestFocus();
                    },
                  ),
                if (widget.onAddNewMedicine != null)
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline, color: Colors.blue),
                    tooltip: 'إضافة دواء جديد للدليل',
                    onPressed: widget.onAddNewMedicine,
                  ),
              ],
            ),
          ),
        ),
        if (_showDropdown)
          Container(
            margin: const EdgeInsets.only(top: 4),
            constraints: const BoxConstraints(maxHeight: 240),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.teal.shade300),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: _isSearching && _results.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                        SizedBox(width: 10),
                        Text('جاري البحث في الدليل العام (33,558+ صنف)...', style: TextStyle(fontSize: 12)),
                      ],
                    ),
                  )
                : _results.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline, size: 18, color: Colors.orange),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'لم يُعثر على صنف مطابق في الدليل.',
                                style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                              ),
                            ),
                            if (widget.onAddNewMedicine != null)
                              TextButton.icon(
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('إضافة صنف جديد'),
                                onPressed: widget.onAddNewMedicine,
                              ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: _results.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final m = _results[idx];
                          final buy = m.packPurchasePrice ?? m.purchasePrice;
                          final sell = m.packSellingPrice ?? m.sellingPrice;
                          final packDesc = UnitConverter.describePacking(
                            medicineType: m.medicineType,
                            qtyPerCarton: m.qtyPerCarton,
                            qtyPerPack: m.qtyPerPack,
                            qtyPerStrip: m.qtyPerStrip,
                          );
                          return ListTile(
                            dense: true,
                            onTap: () => _pick(m),
                            leading: CircleAvatar(
                              radius: 15,
                              backgroundColor: Colors.teal.shade50,
                              child: const Icon(Icons.medication_rounded, size: 16, color: Colors.teal),
                            ),
                            title: Text(
                              m.nameAr,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            subtitle: Text(
                              [
                                if (m.nameEn != null && m.nameEn!.trim().isNotEmpty) m.nameEn!.trim(),
                                if (m.nameScientific != null && m.nameScientific!.trim().isNotEmpty)
                                  m.nameScientific!.trim(),
                                packDesc,
                                'شراء: ${UnitConverter.formatPrice(buy)} | بيع: ${UnitConverter.formatPrice(sell)}',
                              ].join(' • '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11, color: Colors.blueGrey),
                            ),
                          );
                        },
                      ),
          ),
      ],
    );
  }
}

/// نافذة اختيار دواء بالبحث المباشر في قاعدة البيانات الكاملة (33,558+ صنف) من الحرف الأول
class SearchableMedicinePicker {
  static Future<MedicineEntity?> show(
    BuildContext context, {
    String title = 'اختر الصنف من الدليل العام',
    String searchHint = 'اكتب أول حرف من اسم الدواء أو التركيبة أو الباركود...',
  }) async {
    final searchCtrl = TextEditingController();
    Timer? debounce;
    int seq = 0;
    bool loading = true;
    List<MedicineEntity> items = [];

    return showDialog<MedicineEntity>(
      context: context,
      builder: (ctx) {
        bool initialized = false;
        return StatefulBuilder(
          builder: (ctx, setD) {
            Future<void> runSearch(String q) async {
              final mySeq = ++seq;
              setD(() => loading = true);
              try {
                final res = await sl<MedicinesRepository>().getAll(
                  searchQuery: q.trim().isEmpty ? null : q.trim(),
                  limit: 40,
                );
                if (mySeq != seq) return;
                setD(() {
                  items = res;
                  loading = false;
                });
              } catch (_) {
                if (mySeq != seq) return;
                setD(() => loading = false);
              }
            }

            if (!initialized) {
              initialized = true;
              Future.microtask(() => runSearch(''));
            }

            return Directionality(
              textDirection: TextDirection.rtl,
              child: AlertDialog(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                title: Row(
                  children: [
                    const Icon(Icons.medication_rounded, color: Colors.teal),
                    const SizedBox(width: 8),
                    Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                  ],
                ),
                content: SizedBox(
                  width: 560,
                  height: 480,
                  child: Column(
                    children: [
                      TextField(
                        controller: searchCtrl,
                        autofocus: true,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search, color: Colors.teal),
                          hintText: searchHint,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          isDense: true,
                        ),
                        onChanged: (val) {
                          debounce?.cancel();
                          debounce = Timer(const Duration(milliseconds: 110), () => runSearch(val));
                        },
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: loading
                            ? const Center(child: CircularProgressIndicator())
                            : items.isEmpty
                                ? const Center(child: Text('لا توجد أصناف مطابقة للبحث'))
                                : ListView.separated(
                                    itemCount: items.length,
                                    separatorBuilder: (_, __) => const Divider(height: 1),
                                    itemBuilder: (_, idx) {
                                      final m = items[idx];
                                      return ListTile(
                                        dense: true,
                                        title: Text(m.nameAr, style: const TextStyle(fontWeight: FontWeight.bold)),
                                        subtitle: Text(
                                          '${m.nameEn ?? ''} ${m.nameScientific != null ? "• ${m.nameScientific}" : ""} • باركود: ${m.barcode}',
                                          style: const TextStyle(fontSize: 11.5),
                                        ),
                                        trailing: const Icon(Icons.chevron_left_rounded, color: Colors.teal),
                                        onTap: () {
                                          debounce?.cancel();
                                          Navigator.pop(ctx, m);
                                        },
                                      );
                                    },
                                  ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () {
                      debounce?.cancel();
                      Navigator.pop(ctx);
                    },
                    child: const Text('إلغاء'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
