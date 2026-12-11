// ودجت التحقق من التحديثات واستعادة نسخة ما قبل التحديث - PharmaOS Settings
import 'dart:io';
import 'package:flutter/material.dart';
import '../../../../core/models/app_update_info.dart';
import '../../../../core/services/update_service.dart';

class UpdateCheckerCard extends StatefulWidget {
  const UpdateCheckerCard({super.key});

  @override
  State<UpdateCheckerCard> createState() => _UpdateCheckerCardState();
}

class _UpdateCheckerCardState extends State<UpdateCheckerCard> {
  bool _isChecking = false;
  String? _statusMessage;
  AppUpdateInfo? _availableUpdate;
  File? _preUpdateBackup;

  @override
  void initState() {
    super.initState();
    _availableUpdate = UpdateService.availableUpdateNotifier.value;
    if (_availableUpdate != null) {
      _statusMessage = '🚀 إصدار جديد متوفر: v${_availableUpdate!.version}';
    }
    _loadPreUpdateBackup();
  }

  Future<void> _loadPreUpdateBackup() async {
    final backup = await UpdateService.getLatestPreUpdateBackup();
    if (mounted) setState(() => _preUpdateBackup = backup);
  }

  Future<void> _checkForUpdates() async {
    setState(() {
      _isChecking = true;
      _statusMessage = 'جاري التحقق من وجود إصدارات جديدة من GitHub...';
      _availableUpdate = null;
    });

    try {
      final update = await UpdateService.checkForUpdates();
      if (!mounted) return;

      setState(() {
        _isChecking = false;
        if (update != null) {
          _availableUpdate = update;
          _statusMessage = '🚀 إصدار جديد متوفر: v${update.version}';
          UpdateService.showUpdateDialog(context, update);
        } else {
          _statusMessage =
              '✓ النظام محدث لآخر إصدار متوفر (v${UpdateService.currentVersion})';
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _isChecking = false;
          _statusMessage = 'تعذر الاتصال بخادم التحديثات. تأكد من اتصال الإنترنت.';
        });
      }
    }
  }

  Future<void> _confirmRestorePreUpdateBackup() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Row(
            children: [
              Icon(Icons.restore_rounded, color: Colors.orange),
              SizedBox(width: 10),
              Text('استعادة نسخة ما قبل آخر تحديث'),
            ],
          ),
          content: const Text(
            'سيتم إغلاق النظام، استعادة قاعدة البيانات الكاملة كما كانت قبل آخر تحديث تماماً، ثم إعادة فتح النظام تلقائياً.\nهل تريد المتابعة؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.orange.shade800),
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.restore_rounded),
              label: const Text('نعم، استعادة وإعادة التشغيل'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      await UpdateService.restoreLatestPreUpdateBackup();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.indigo.shade100, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.indigo.shade50.withValues(alpha: 0.5),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.indigo.shade50,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.cloud_sync_rounded, color: Colors.indigo.shade800),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'تحديثات النظام التلقائية من GitHub (OTA Updates)',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    Text(
                      'الإصدار المثبت حالياً: v${UpdateService.currentVersion} (Build ${UpdateService.currentBuildNumber})',
                      style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.indigo.shade800),
                icon: _isChecking
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
                label: Text(_isChecking ? 'جاري الفحص...' : 'التحقق من وجود تحديثات'),
                onPressed: _isChecking ? null : _checkForUpdates,
              ),
            ],
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _availableUpdate != null ? Colors.green.shade50 : Colors.grey.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _availableUpdate != null ? Colors.green.shade200 : Colors.grey.shade300,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _availableUpdate != null
                        ? Icons.new_releases_rounded
                        : Icons.info_outline,
                    size: 16,
                    color: _availableUpdate != null ? Colors.green.shade800 : Colors.blueGrey,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _statusMessage!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _availableUpdate != null
                            ? Colors.green.shade900
                            : Colors.blueGrey.shade800,
                      ),
                    ),
                  ),
                  if (_availableUpdate != null)
                    TextButton(
                      onPressed: () =>
                          UpdateService.showUpdateDialog(context, _availableUpdate!),
                      child: const Text(
                        'تحديث الآن ⬅️',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (_preUpdateBackup != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.shade200),
              ),
              child: Row(
                children: [
                  Icon(Icons.shield_rounded, size: 18, color: Colors.orange.shade800),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'توجد نسخة احتياطية آمنة محفوظة قبل آخر تحديث (للاستعادة الفورية عند الحاجة).',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _confirmRestorePreUpdateBackup,
                    icon: const Icon(Icons.restore_rounded, size: 16),
                    label: const Text('استعادة النسخة', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
