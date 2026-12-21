// نافذة استعادة النسخة الاحتياطية السحابية المعزولة برمز التفعيل (Supabase Cloud Restore) - PharmaOS
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../services/supabase_cloud_backup_service.dart';

class CloudBackupRestoreDialog {
  /// عرض نافذة اختيار واستعادة النسخة السحابية الخاصة بالصيدلية/الفرع المفعّل
  /// تُرجع `true` إذا تمّت الاستعادة بنجاح (ويتطلب إعادة تشغيل التطبيق).
  static Future<bool> show(
    BuildContext context, {
    required String pharmacyName,
    required List<CloudBackupMetadata> backups,
    bool isDuringActivation = false,
  }) async {
    if (backups.isEmpty || !context.mounted) return false;
    CloudBackupMetadata selected = backups.first;
    bool isRestoring = false;
    String? errorMsg;

    final restored = await showDialog<bool>(
      context: context,
      barrierDismissible: !isDuringActivation,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDBEAFE),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.cloud_download_rounded, color: Color(0xFF1D4ED8), size: 26),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'نسخة احتياطية سحابية جاهزة للاستعادة',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        'الصيدلية: $pharmacyName (معزولة برمز التفعيل 🔒)',
                        style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF6EE7B7)),
                      ),
                      child: const Text(
                        'تم العثور على نسخة احتياطية سحابية خاصة برمز تفعيل هذه الصيدلية على Supabase. '
                        'عند الاستعادة ستعود كافة الفواتير والديون والمخزون والأدوية والمستخدمين مع الحفاظ على دليل الأدوية العام (33,558+ صنف) بدون أي خلط مع أي صيدلية أخرى.',
                        style: TextStyle(fontSize: 12.5, height: 1.5, color: Color(0xFF065F46)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (backups.length > 1)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Text(
                          'اختر نسخة الفرع المراد استعادتها على هذا الجهاز (كل فرع معزول تماماً):',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                        ),
                      ),
                    ...backups.map((b) {
                      final isSelected = selected.storageObjectPath == b.storageObjectPath;
                      final dateStr = DateFormat('yyyy-MM-dd HH:mm').format(b.updatedAt);
                      return Card(
                        elevation: isSelected ? 2 : 0,
                        color: isSelected ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: isSelected ? const Color(0xFF2563EB) : const Color(0xFFCBD5E1),
                            width: isSelected ? 1.8 : 1,
                          ),
                        ),
                        child: RadioListTile<String>(
                          value: b.storageObjectPath,
                          groupValue: selected.storageObjectPath,
                          onChanged: isRestoring
                              ? null
                              : (_) => setState(() => selected = b),
                          title: Row(
                            children: [
                              const Icon(Icons.store_rounded, size: 18, color: Color(0xFF1D4ED8)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  b.branchName,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFF93C5FD)),
                                ),
                                child: Text(
                                  b.fileSize.isNotEmpty ? b.fileSize : 'مضغوطة',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF1D4ED8),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'آخر تحديث: $dateStr${b.notes != null && b.notes!.trim().isNotEmpty ? '\n${b.notes}' : ''}',
                              style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                            ),
                          ),
                        ),
                      );
                    }),
                    if (isRestoring) ...[
                      const SizedBox(height: 14),
                      const LinearProgressIndicator(),
                      const SizedBox(height: 8),
                      const Text(
                        'جارٍ تحميل النسخة وفحص سلامتها (PRAGMA integrity_check) واستعادتها بأمان...',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: Color(0xFF1D4ED8), fontWeight: FontWeight.bold),
                      ),
                    ],
                    if (errorMsg != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.red.shade200),
                        ),
                        child: Text(
                          errorMsg!,
                          style: TextStyle(color: Colors.red.shade900, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isRestoring ? null : () => Navigator.pop(ctx, false),
                child: Text(isDuringActivation ? 'تخطي والبدء ببيانات جديدة' : 'إلغاء'),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF059669),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                ),
                icon: isRestoring
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      )
                    : const Icon(Icons.cloud_download_rounded),
                label: const Text('استعادة النسخة السحابية الآن (موصى به)'),
                onPressed: isRestoring
                    ? null
                    : () async {
                        setState(() {
                          isRestoring = true;
                          errorMsg = null;
                        });
                        final res = await SupabaseCloudBackupService.downloadAndRestoreCloudBackup(
                          meta: selected,
                        );
                        if (!ctx.mounted) return;
                        if (res.success) {
                          Navigator.pop(ctx, true);
                        } else {
                          setState(() {
                            isRestoring = false;
                            errorMsg = res.message;
                          });
                        }
                      },
              ),
            ],
          ),
        ),
      ),
    );

    if (restored == true && context.mounted) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (alertCtx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.verified_rounded, color: Color(0xFF059669), size: 28),
                SizedBox(width: 8),
                Text('تمت استعادة النسخة السحابية بنجاح 100%'),
              ],
            ),
            content: const Text(
              'تم تحميل وفحص واستعادة كافة بيانات الصيدلية (المخزون، الفواتير، الديون، العملاء، الموردين، والإعدادات) بنجاح تام.\n'
              'اضغط الزر بالأسفل لإغلاق النظام ثم افتحه مجدداً للعمل على البيانات المستعادة فوراً.',
              style: TextStyle(height: 1.5),
            ),
            actions: [
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('إغلاق النظام لتطبيق البيانات المستعادة'),
                onPressed: () {
                  Navigator.pop(alertCtx);
                  exit(0);
                },
              ),
            ],
          ),
        ),
      );
      return true;
    }
    return false;
  }
}
