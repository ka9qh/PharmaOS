import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../stock_alerts/presentation/screens/stock_alerts_screen.dart';
import '../../../supplier_returns/presentation/screens/supplier_returns_screen.dart';
import '../../domain/entities/notifications_entity.dart';
import '../providers/notifications_provider.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(notificationsNotifierProvider);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          leading: const BackButton(),
          title: const Text('مركز التنبيهات والإشعارات (الصلاحيات والنواقص)'),
          actions: [
            FilledButton.tonalIcon(
              icon: const Icon(Icons.event_busy_rounded, size: 17),
              label: const Text('إدارة الصلاحيات والارتجاع'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const StockAlertsScreen(initialTabIndex: 0)),
              ).then((_) => ref.read(notificationsNotifierProvider.notifier).loadAll()),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: 'تحديث',
              icon: const Icon(Icons.refresh),
              onPressed: () => ref.read(notificationsNotifierProvider.notifier).loadAll(),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: state.isLoading
            ? const Center(child: CircularProgressIndicator())
            : state.items.isEmpty
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.verified_rounded, size: 58, color: Color(0xFF10B981)),
                        SizedBox(height: 10),
                        Text('لا توجد تنبيهات صلاحية أو نواقص حاليًا ✓', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: state.items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final n = state.items[index];
                      final isExpired = n.type == AppNotificationType.expired;
                      final isExpiring = n.type == AppNotificationType.expiringSoon;
                      final color = isExpired
                          ? const Color(0xFFDC2626)
                          : (isExpiring ? const Color(0xFFD97706) : const Color(0xFF0284C7));
                      final bg = isExpired
                          ? const Color(0xFFFEF2F2)
                          : (isExpiring ? const Color(0xFFFFFBEB) : Colors.white);

                      return Card(
                        color: bg,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: color.withValues(alpha: 0.35)),
                        ),
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: color.withValues(alpha: 0.14),
                            child: Icon(
                              isExpired
                                  ? Icons.error_outline_rounded
                                  : (isExpiring ? Icons.event_busy_rounded : Icons.inventory_2_outlined),
                              color: color,
                            ),
                          ),
                          title: Text(n.title, style: TextStyle(fontWeight: FontWeight.bold, color: isExpired ? const Color(0xFF991B1B) : const Color(0xFF0F172A))),
                          subtitle: Text(n.subtitle, style: const TextStyle(fontSize: 12.5)),
                          trailing: (isExpired || isExpiring) && n.batchId != null
                              ? FilledButton.tonalIcon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: color.withValues(alpha: 0.15),
                                    foregroundColor: color,
                                  ),
                                  icon: const Icon(Icons.assignment_return_rounded, size: 17),
                                  label: const Text('إرجاع / استبدال للمورد'),
                                  onPressed: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => SupplierReturnsScreen(
                                        initialSupplierId: n.supplierId,
                                        initialBatchId: n.batchId,
                                        initialReason: isExpired ? 'منتهي الصلاحية' : 'قريب الانتهاء',
                                      ),
                                    ),
                                  ).then((_) => ref.read(notificationsNotifierProvider.notifier).loadAll()),
                                )
                              : null,
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}
