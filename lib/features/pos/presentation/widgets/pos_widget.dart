import 'package:flutter/material.dart';
import '../../domain/entities/pos_entity.dart';
import '../../../medicines/presentation/widgets/medicine_clinical_details_dialog.dart';
import '../../../../core/services/medicine_clinical_helper.dart';
import 'select_batch_dialog.dart';

class CartItemRow extends StatelessWidget {
  final CartItem item;
  final ValueChanged<int> onQuantityChanged;
  final ValueChanged<double>? onPriceChanged;
  final void Function(int?, DateTime?)? onBatchChanged;
  final VoidCallback onRemove;
  final VoidCallback onUnitChangeRequested;
  final VoidCallback? onFindAlternatives;
  final VoidCallback? onDuplicateUnitBatch;
  final int index;
  final bool isSelected;
  final VoidCallback? onSelect;

  const CartItemRow({
    super.key,
    required this.item,
    required this.index,
    required this.onQuantityChanged,
    this.onPriceChanged,
    this.onBatchChanged,
    required this.onRemove,
    required this.onUnitChangeRequested,
    this.onFindAlternatives,
    this.onDuplicateUnitBatch,
    this.isSelected = false,
    this.onSelect,
  });

  void _showEditPriceDialog(BuildContext context) {
    final ctrl = TextEditingController(text: item.unitPrice.toStringAsFixed(0));
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.edit_note, color: Colors.green),
              const SizedBox(width: 8),
              Expanded(child: Text('تعديل سعر البيع: ${item.medicineName}', style: const TextStyle(fontSize: 15))),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('السعر الحالي: ${item.unitPrice.toStringAsFixed(0)} ر.ي / ${item.selectedUnitName}',
                  style: const TextStyle(color: Colors.blueGrey, fontSize: 13)),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'السعر الجديد (ريال)',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.monetization_on_outlined),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.green),
              onPressed: () {
                final val = double.tryParse(ctrl.text.trim());
                if (val != null && val >= 0) {
                  onPriceChanged?.call(val);
                  Navigator.pop(ctx);
                }
              },
              child: const Text('حفظ السعر'),
            ),
          ],
        ),
      ),
    ).whenComplete(() => Future.delayed(const Duration(milliseconds: 300), () => ctrl.dispose()));
  }

  void _showEditQuantityDialog(BuildContext context) {
    final ctrl = TextEditingController(text: '${item.selectedQuantity}');
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.format_list_numbered, color: Colors.blue),
              const SizedBox(width: 8),
              Expanded(child: Text('تعديل الكمية: ${item.medicineName}', style: const TextStyle(fontSize: 15))),
            ],
          ),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'الكمية المطلوبة (${item.selectedUnitName})',
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.numbers),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () {
                final val = int.tryParse(ctrl.text.trim());
                if (val != null && val > 0) {
                  onQuantityChanged(val);
                  Navigator.pop(ctx);
                }
              },
              child: const Text('تطبيق الكمية'),
            ),
          ],
        ),
      ),
    ).whenComplete(() => Future.delayed(const Duration(milliseconds: 300), () => ctrl.dispose()));
  }

  void _showEditExpiryDialog(BuildContext context) {
    showSelectBatchDialog(
      context: context,
      medicineId: item.medicineId,
      medicineName: item.medicineName,
      onSelect: (batchId, expiryDate) {
        onBatchChanged?.call(batchId, expiryDate);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEven = index % 2 == 0;
    final preg = MedicineClinicalHelper.getPregnancySafety(medicineName: item.medicineName);
    final card = MedicineClinicalHelper.getCardiacSafety(medicineName: item.medicineName);

    const cellBorder = Border(left: BorderSide(color: Color(0xFFE2E8F0), width: 1));

    return InkWell(
      onTap: onSelect,
      child: Container(
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFFEFF6FF)
              : (isEven ? Colors.white : const Color(0xFFF8FAFC)),
          border: Border(
            bottom: const BorderSide(color: Color(0xFFE2E8F0)),
            right: isSelected
                ? const BorderSide(color: Color(0xFF3B82F6), width: 4)
                : BorderSide.none,
          ),
        ),
        padding: EdgeInsets.zero,
        child: Row(
          children: [
            // 1. الترقيم (#)
            Container(
              width: 45,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              decoration: const BoxDecoration(border: cellBorder),
              alignment: Alignment.center,
              child: Text(
                '${index + 1}',
                style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.blueGrey, fontSize: 12),
              ),
            ),

            // 2. اسم الدواء والتركيب السريري
            Container(
              width: 240,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
              decoration: const BoxDecoration(border: cellBorder),
              child: InkWell(
                onTap: () => MedicineClinicalDetailsDialog.show(
                  context,
                  medicineId: item.medicineId,
                  fallbackName: item.medicineName,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.medicineName,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF0F172A)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (!preg.isSafe) ...[
                      const SizedBox(width: 3),
                      Tooltip(
                        message: 'تحذير الحوامل: ${preg.statusLabel}\nالبديل: ${preg.safeAlternative}',
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: Colors.red.shade100,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: Colors.red.shade300, width: 0.8),
                          ),
                          child: const Text('🤰⚠️', style: TextStyle(fontSize: 10)),
                        ),
                      ),
                    ],
                    if (!card.isSafe) ...[
                      const SizedBox(width: 3),
                      Tooltip(
                        message: 'تحذير مرضى القلب والضغط: ${card.statusLabel}\nالبديل: ${card.safeAlternative}',
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: Colors.orange.shade100,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: Colors.orange.shade300, width: 0.8),
                          ),
                          child: const Text('❤️⚠️', style: TextStyle(fontSize: 10)),
                        ),
                      ),
                    ],
                    const SizedBox(width: 4),
                    const Icon(Icons.info_outline, size: 15, color: Colors.teal),
                  ],
                ),
              ),
            ),

            // 3. الشركة المصنعة
            Container(
              width: 120,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
              decoration: const BoxDecoration(border: cellBorder),
              alignment: Alignment.center,
              child: Text(
                item.companyName != null && item.companyName!.isNotEmpty ? item.companyName! : '-',
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xFF0369A1),
                  fontWeight: FontWeight.w600,
                ),
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ),

            // 4. المورد / الوكيل
            Container(
              width: 110,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
              decoration: const BoxDecoration(border: cellBorder),
              alignment: Alignment.center,
              child: Text(
                item.supplierName != null && item.supplierName!.isNotEmpty ? item.supplierName! : '-',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.purple.shade700,
                  fontWeight: FontWeight.w500,
                ),
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ),

            // 4. الوحدة المحددة
            Container(
              width: 100,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
              decoration: const BoxDecoration(border: cellBorder),
              alignment: Alignment.center,
              child: InkWell(
                onTap: onUnitChangeRequested,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blue.shade200),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          item.selectedUnitName,
                          style: TextStyle(fontSize: 11, color: Colors.blue.shade900, fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(Icons.arrow_drop_down, size: 16, color: Colors.blue.shade900),
                    ],
                  ),
                ),
              ),
            ),

            // 5. سعر الوحدة ✏️
            Container(
              width: 110,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
              decoration: const BoxDecoration(border: cellBorder),
              alignment: Alignment.center,
              child: InkWell(
                onTap: () => _showEditPriceDialog(context),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${item.unitPrice.toStringAsFixed(0)} ر.ي',
                        style: const TextStyle(fontSize: 11, color: Colors.blueGrey, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.edit, size: 11, color: Colors.blueGrey),
                    ],
                  ),
                ),
              ),
            ),

            // 6. الكمية (+/-)
            Container(
              width: 135,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
              decoration: const BoxDecoration(border: cellBorder),
              alignment: Alignment.center,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.remove, size: 15, color: Colors.redAccent),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      onPressed: () => onQuantityChanged(item.selectedQuantity - 1),
                    ),
                    InkWell(
                      onTap: () => _showEditQuantityDialog(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        child: Text(
                          '${item.selectedQuantity}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, decoration: TextDecoration.underline),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add, size: 15, color: Colors.green),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      onPressed: () => onQuantityChanged(item.selectedQuantity + 1),
                    ),
                  ],
                ),
              ),
            ),

            // 7. الدفعة / الانتهاء 📅
            Container(
              width: 135,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
              decoration: const BoxDecoration(border: cellBorder),
              alignment: Alignment.center,
              child: InkWell(
                onTap: () => _showEditExpiryDialog(context),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          item.batchId != null
                              ? (item.expiryDate != null ? '${item.expiryDate!.year}-${item.expiryDate!.month.toString().padLeft(2, '0')}' : 'دفعة مخصصة')
                              : 'تلقائي (FEFO)',
                          style: TextStyle(fontSize: 11, color: Colors.amber.shade900, fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 3),
                      Icon(Icons.date_range, size: 13, color: Colors.amber.shade900),
                    ],
                  ),
                ),
              ),
            ),

            // 8. الإجمالي
            Container(
              width: 115,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
              decoration: const BoxDecoration(border: cellBorder),
              alignment: Alignment.center,
              child: Text(
                '${item.subtotal.toStringAsFixed(0)} ر.ي',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF059669)),
                textAlign: TextAlign.center,
              ),
            ),

            // 9. زر تكرار الدواء بوحدة/تاريخ مختلف ➕
            Container(
              width: 110,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              decoration: const BoxDecoration(border: cellBorder),
              alignment: Alignment.center,
              child: InkWell(
                onTap: onDuplicateUnitBatch,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF6366F1).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF6366F1).withValues(alpha: 0.3)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.control_point_duplicate_rounded, size: 14, color: Color(0xFF6366F1)),
                      SizedBox(width: 4),
                      Text(
                        'تكرار بوحدة ➕',
                        style: TextStyle(fontSize: 10, color: Color(0xFF4F46E5), fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // 10. الإجراءات (البدائل والحذف)
            Container(
              width: 110,
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
              alignment: Alignment.center,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (onFindAlternatives != null)
                    IconButton(
                      icon: const Icon(Icons.swap_horizontal_circle_outlined, size: 19, color: Color(0xFF10B981)),
                      onPressed: onFindAlternatives,
                      tooltip: 'البدائل العلمية والمخزنية المتوفرة',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 19, color: Colors.redAccent),
                    onPressed: onRemove,
                    tooltip: 'حذف من السلة',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
