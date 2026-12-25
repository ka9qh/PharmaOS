// مكون نافذة وحقل الاختيار والبحث الفوري الموحّد للموردين والشركات - PharmaOS
// يتيح البحث الحي بالكتابة (عربي / إنجليزي / هاتف) + منع التكرار الفوري + زر "+ إضافة جديد" في كل مكان.

import 'package:flutter/material.dart';
import '../../features/suppliers/domain/entities/suppliers_entity.dart';
import '../../features/companies/domain/entities/companies_entity.dart';
import '../services/medicine_translation_service.dart';
import '../services/partnered_entities_service.dart';

/// حقل اختيار موحّد قابل للنقر يعرض الاسم الحالي ويفتح شريط البحث الفوري عن المورد أو الشركة
class SearchableEntityField extends StatelessWidget {
  final String label;
  final String? selectedText;
  final String placeholder;
  final IconData icon;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  const SearchableEntityField({
    super.key,
    required this.label,
    required this.selectedText,
    required this.placeholder,
    required this.icon,
    required this.onTap,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final hasVal = selectedText != null && selectedText!.trim().isNotEmpty;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
          prefixIcon: Icon(icon, size: 18, color: Colors.teal),
          suffixIcon: hasVal && onClear != null
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.clear, size: 16),
                      tooltip: 'مسح الاختيار',
                      onPressed: onClear,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.search, size: 18, color: Colors.teal),
                    const SizedBox(width: 8),
                  ],
                )
              : const Icon(Icons.search, size: 18, color: Colors.teal),
        ),
        child: Text(
          hasVal ? selectedText! : placeholder,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: hasVal ? FontWeight.w600 : FontWeight.normal,
            color: hasVal ? const Color(0xFF0F172A) : Colors.grey.shade600,
          ),
        ),
      ),
    );
  }
}

class SearchableSupplierPicker {
  static List<SupplierEntity> filterSuppliers(List<SupplierEntity> list, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return list;
    return list.where((s) {
      final name = s.name.toLowerCase();
      final nameEn = (s.nameEn ?? '').toLowerCase();
      final trans = MedicineTranslationService.translate(s.name).toLowerCase();
      final phone = (s.contactInfo ?? '').toLowerCase();
      return name.contains(q) || nameEn.contains(q) || trans.contains(q) || phone.contains(q) || s.id.toString().contains(q);
    }).toList();
  }

  static Future<SupplierEntity?> show(
    BuildContext context, {
    required List<SupplierEntity> allSuppliers,
    int? currentSelectedId,
    required Future<void> Function(String name, String? phone) onAddNewSupplier,
  }) async {
    final partneredIds = await PartneredEntitiesService.getPartneredSupplierIds();
    final searchController = TextEditingController();
    String searchQuery = '';
    int activeTab = partneredIds.isNotEmpty ? 0 : 1; // 0: المتعامل معهم, 1: الدليل العام

    if (!context.mounted) {
      searchController.dispose();
      return null;
    }

    final result = await showDialog<SupplierEntity>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final partneredList = allSuppliers.where((s) => partneredIds.contains(s.id)).toList();
          // عند الكتابة بالبحث، نبحث في كل الدليل تلقائياً إذا لم تظهر نتائج في المتعامل معهم
          final baseList = activeTab == 0 && searchQuery.trim().isEmpty
              ? (partneredList.isNotEmpty ? partneredList : allSuppliers)
              : (activeTab == 0 ? partneredList : allSuppliers);
          var filtered = filterSuppliers(baseList, searchQuery);
          if (filtered.isEmpty && activeTab == 0 && searchQuery.trim().isNotEmpty) {
            filtered = filterSuppliers(allSuppliers, searchQuery);
          }

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.person_search_outlined, color: Colors.teal),
                  SizedBox(width: 8),
                  Text('بحث واختيار المورد / الوكيل'),
                ],
              ),
              content: SizedBox(
                width: 560,
                height: 500,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: Text('الموردون المتعامل معهم (${partneredList.length})'),
                            selected: activeTab == 0,
                            onSelected: (_) => setDialogState(() => activeTab = 0),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            label: Text('الدليل العام (${allSuppliers.length})'),
                            selected: activeTab == 1,
                            onSelected: (_) => setDialogState(() => activeTab = 1),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: searchController,
                      autofocus: true,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search, color: Colors.teal),
                        hintText: 'اكتب اسم المورد (عربي/إنجليزي) أو الهاتف للبحث الفوري...',
                        suffixIcon: searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  searchController.clear();
                                  setDialogState(() => searchQuery = '');
                                },
                              )
                            : null,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        isDense: true,
                      ),
                      onChanged: (val) => setDialogState(() => searchQuery = val),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('لا يوجد مورد مطابق لهذا الاسم'),
                                  const SizedBox(height: 8),
                                  FilledButton.icon(
                                    icon: const Icon(Icons.person_add),
                                    label: Text('إضافة "${searchQuery.trim()}" كمورد جديد'),
                                    onPressed: () async {
                                      final preset = searchQuery.trim();
                                      Navigator.pop(ctx);
                                      await _showAddSupplierWithDuplicateCheck(
                                        context,
                                        allSuppliers: allSuppliers,
                                        initialName: preset,
                                        onAddNewSupplier: onAddNewSupplier,
                                      );
                                    },
                                  ),
                                ],
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final s = filtered[index];
                                final isSelected = s.id == currentSelectedId;
                                final isPartner = partneredIds.contains(s.id);
                                final trans = (s.nameEn != null && s.nameEn!.isNotEmpty)
                                    ? s.nameEn!
                                    : MedicineTranslationService.translate(s.name);
                                final hasTrans = trans.isNotEmpty && trans != s.name;

                                return Card(
                                  margin: const EdgeInsets.symmetric(vertical: 3),
                                  color: isSelected ? Colors.teal.shade50 : Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    side: BorderSide(color: isSelected ? Colors.teal : Colors.grey.shade200),
                                  ),
                                  child: ListTile(
                                    dense: true,
                                    leading: CircleAvatar(
                                      radius: 16,
                                      backgroundColor: isPartner ? Colors.teal.shade50 : Colors.grey.shade100,
                                      child: Text('${index + 1}',
                                          style: TextStyle(
                                              color: isPartner ? Colors.teal : Colors.blueGrey,
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold)),
                                    ),
                                    title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    subtitle: Text(
                                      '${hasTrans ? "$trans | " : ""}الهاتف: ${s.contactInfo ?? "غير محدد"}',
                                      style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                                    ),
                                    trailing: FilledButton.tonal(
                                      child: const Text('اختيار'),
                                      onPressed: () => Navigator.pop(ctx, s),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                FilledButton.icon(
                  icon: const Icon(Icons.person_add),
                  label: const Text('+ إضافة مورد جديد فوراً'),
                  style: FilledButton.styleFrom(backgroundColor: Colors.teal),
                  onPressed: () async {
                    final preset = searchQuery.trim();
                    Navigator.pop(ctx);
                    await _showAddSupplierWithDuplicateCheck(
                      context,
                      allSuppliers: allSuppliers,
                      initialName: preset,
                      onAddNewSupplier: onAddNewSupplier,
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
    Future.delayed(const Duration(milliseconds: 300), () => searchController.dispose());
    return result;
  }

  static Future<void> _showAddSupplierWithDuplicateCheck(
    BuildContext context, {
    required List<SupplierEntity> allSuppliers,
    String initialName = '',
    required Future<void> Function(String name, String? phone) onAddNewSupplier,
  }) async {
    final nameCtrl = TextEditingController(text: initialName);
    final phoneCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (addCtx) => StatefulBuilder(
        builder: (addCtx, setS) {
          final q = nameCtrl.text.trim();
          final matches = q.isEmpty ? const <SupplierEntity>[] : filterSuppliers(allSuppliers, q).take(5).toList();
          final exactExists = q.isNotEmpty &&
              allSuppliers.any((s) => s.name.trim().toLowerCase() == q.toLowerCase());
          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Text('إضافة مورد جديد (مع فحص عدم التكرار)'),
              content: SizedBox(
                width: 460,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: 'اسم المورد *',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        border: const OutlineInputBorder(),
                        errorText: exactExists ? 'هذا المورد مسجّل بالفعل بنفس الاسم!' : null,
                      ),
                      onChanged: (_) => setS(() {}),
                    ),
                    if (matches.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('⚠️ موردون مشابهون موجودون مسبقاً:',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF92400E))),
                            ...matches.map((m) => Text('• ${m.name} (${m.contactInfo ?? "بدون هاتف"})',
                                style: const TextStyle(fontSize: 11.5))),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(labelText: 'رقم الهاتف', border: OutlineInputBorder()),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(addCtx), child: const Text('إلغاء')),
                FilledButton(
                  onPressed: exactExists
                      ? null
                      : () async {
                          final name = nameCtrl.text.trim();
                          if (name.isEmpty) return;
                          await onAddNewSupplier(name, phoneCtrl.text.trim().isEmpty ? null : phoneCtrl.text.trim());
                          if (addCtx.mounted) Navigator.pop(addCtx);
                        },
                  child: const Text('حفظ واختيار'),
                ),
              ],
            ),
          );
        },
      ),
    );
    Future.delayed(const Duration(milliseconds: 300), () {
      nameCtrl.dispose();
      phoneCtrl.dispose();
    });
  }
}

class SearchableCompanyPicker {
  static List<CompanyEntity> filterCompanies(List<CompanyEntity> list, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return list;
    return list.where((c) {
      final name = c.name.toLowerCase();
      final nameEn = (c.nameEn ?? '').toLowerCase();
      final trans = MedicineTranslationService.translate(c.name).toLowerCase();
      return name.contains(q) || nameEn.contains(q) || trans.contains(q) || c.id.toString().contains(q);
    }).toList();
  }

  static Future<CompanyEntity?> show(
    BuildContext context, {
    required List<CompanyEntity> allCompanies,
    int? currentSelectedId,
    required Future<void> Function(String name) onAddNewCompany,
  }) async {
    final searchController = TextEditingController();
    String searchQuery = '';

    final result = await showDialog<CompanyEntity>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final filtered = filterCompanies(allCompanies, searchQuery);
          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.business_rounded, color: Colors.teal),
                  SizedBox(width: 8),
                  Text('بحث واختيار الشركة المصنّعة'),
                ],
              ),
              content: SizedBox(
                width: 560,
                height: 500,
                child: Column(
                  children: [
                    TextField(
                      controller: searchController,
                      autofocus: true,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search, color: Colors.teal),
                        hintText: 'اكتب اسم الشركة (عربي أو إنجليزي) للبحث الفوري...',
                        suffixIcon: searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  searchController.clear();
                                  setDialogState(() => searchQuery = '');
                                },
                              )
                            : null,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        isDense: true,
                      ),
                      onChanged: (val) => setDialogState(() => searchQuery = val),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('لا توجد شركة مطابقة لهذا الاسم'),
                                  const SizedBox(height: 8),
                                  FilledButton.icon(
                                    icon: const Icon(Icons.add_business),
                                    label: Text('إضافة "${searchQuery.trim()}" كشركة جديدة'),
                                    onPressed: () async {
                                      final preset = searchQuery.trim();
                                      Navigator.pop(ctx);
                                      await _showAddCompanyWithDuplicateCheck(
                                        context,
                                        allCompanies: allCompanies,
                                        initialName: preset,
                                        onAddNewCompany: onAddNewCompany,
                                      );
                                    },
                                  ),
                                ],
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final c = filtered[index];
                                final isSelected = c.id == currentSelectedId;
                                final trans = (c.nameEn != null && c.nameEn!.isNotEmpty)
                                    ? c.nameEn!
                                    : MedicineTranslationService.translate(c.name);
                                final hasTrans = trans.isNotEmpty && trans != c.name;

                                return Card(
                                  margin: const EdgeInsets.symmetric(vertical: 3),
                                  color: isSelected ? Colors.teal.shade50 : Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    side: BorderSide(color: isSelected ? Colors.teal : Colors.grey.shade200),
                                  ),
                                  child: ListTile(
                                    dense: true,
                                    leading: CircleAvatar(
                                      radius: 16,
                                      backgroundColor: Colors.teal.shade50,
                                      child: Text('${index + 1}',
                                          style: const TextStyle(color: Colors.teal, fontSize: 11, fontWeight: FontWeight.bold)),
                                    ),
                                    title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                    subtitle: hasTrans
                                        ? Text(trans, style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey))
                                        : null,
                                    trailing: FilledButton.tonal(
                                      child: const Text('اختيار'),
                                      onPressed: () => Navigator.pop(ctx, c),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                FilledButton.icon(
                  icon: const Icon(Icons.add_business),
                  label: const Text('+ إضافة شركة جديدة فوراً'),
                  style: FilledButton.styleFrom(backgroundColor: Colors.teal),
                  onPressed: () async {
                    final preset = searchQuery.trim();
                    Navigator.pop(ctx);
                    await _showAddCompanyWithDuplicateCheck(
                      context,
                      allCompanies: allCompanies,
                      initialName: preset,
                      onAddNewCompany: onAddNewCompany,
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
    Future.delayed(const Duration(milliseconds: 300), () => searchController.dispose());
    return result;
  }

  static Future<void> _showAddCompanyWithDuplicateCheck(
    BuildContext context, {
    required List<CompanyEntity> allCompanies,
    String initialName = '',
    required Future<void> Function(String name) onAddNewCompany,
  }) async {
    final nameCtrl = TextEditingController(text: initialName);
    await showDialog(
      context: context,
      builder: (addCtx) => StatefulBuilder(
        builder: (addCtx, setS) {
          final q = nameCtrl.text.trim();
          final matches = q.isEmpty ? const <CompanyEntity>[] : filterCompanies(allCompanies, q).take(5).toList();
          final exactExists = q.isNotEmpty &&
              allCompanies.any((c) => c.name.trim().toLowerCase() == q.toLowerCase());
          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Text('إضافة شركة مصنّعة جديدة (مع فحص عدم التكرار)'),
              content: SizedBox(
                width: 460,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: 'اسم الشركة (عربي أو إنجليزي) *',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        border: const OutlineInputBorder(),
                        errorText: exactExists ? 'هذه الشركة مسجّلة بالفعل بنفس الاسم!' : null,
                      ),
                      onChanged: (_) => setS(() {}),
                    ),
                    if (matches.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('⚠️ شركات مشابهة موجودة مسبقاً:',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF92400E))),
                            ...matches.map((m) => Text('• ${m.name}', style: const TextStyle(fontSize: 11.5))),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(addCtx), child: const Text('إلغاء')),
                FilledButton(
                  onPressed: exactExists
                      ? null
                      : () async {
                          final name = nameCtrl.text.trim();
                          if (name.isEmpty) return;
                          await onAddNewCompany(name);
                          if (addCtx.mounted) Navigator.pop(addCtx);
                        },
                  child: const Text('حفظ الشركة'),
                ),
              ],
            ),
          );
        },
      ),
    );
    Future.delayed(const Duration(milliseconds: 300), () => nameCtrl.dispose());
  }
}

Future<T?> showSearchableEntityPicker<T>({
  required BuildContext context,
  required List<T> items,
  required String title,
  required String searchHint,
  required String Function(T) itemLabelBuilder,
  required bool Function(T, String) searchFilter,
}) async {
  String searchQuery = '';
  return showDialog<T>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) {
        final filtered = items.where((i) => searchFilter(i, searchQuery)).toList();
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.search, color: Colors.teal),
                const SizedBox(width: 8),
                Text(title),
              ],
            ),
            content: SizedBox(
              width: 550,
              height: 500,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search, color: Colors.teal),
                      hintText: searchHint,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      isDense: true,
                    ),
                    onChanged: (val) => setDialogState(() => searchQuery = val),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(child: Text('لا توجد نتائج مطابقة للبحث'))
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (context, index) {
                              final item = filtered[index];
                              return Card(
                                margin: const EdgeInsets.symmetric(vertical: 4),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: BorderSide(color: Colors.grey.shade200),
                                ),
                                child: ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: Colors.teal.shade50,
                                    child: Text('${index + 1}',
                                        style: const TextStyle(color: Colors.teal, fontSize: 12, fontWeight: FontWeight.bold)),
                                  ),
                                  title: Text(itemLabelBuilder(item), style: const TextStyle(fontWeight: FontWeight.bold)),
                                  trailing: FilledButton.tonal(
                                    child: const Text('اختيار'),
                                    onPressed: () => Navigator.pop(ctx, item),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ],
          ),
        );
      },
    ),
  );
}
