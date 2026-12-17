// ناقل التحديث المركزي اللحظي (AppRefreshBus) - PharmaOS
// يُطلق إشعاراً فورياً عند أي عملية مالية أو مخزنية (بيع، شراء، مرتجع، مصروف،
// دين، سداد، جرد، ترحيل ضمار المحل، أو فتح/إغلاق وردية) لتتحدث تلقائياً ولحظياً:
// لوحة التحكم، شريط نقطة البيع، تقفيل الوردية (Z-Report)، ومركز التقارير بدون زر تحديث.

import 'package:flutter/foundation.dart';

class AppRefreshBus {
  AppRefreshBus._();

  /// عداد التحديث العام — يزداد مع كل عملية مالية أو مخزنية
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  /// آخر سبب للتحديث (للتشخيص والفلترة الاختيارية)
  static String lastReason = '';

  /// آخر طابع زمني للتحديث
  static DateTime lastUpdatedAt = DateTime.now();

  static void notify(String reason) {
    lastReason = reason;
    lastUpdatedAt = DateTime.now();
    version.value = version.value + 1;
  }
}
