import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import '../services/connectivity_monitor_service.dart';
import '../services/multi_destination_backup_service.dart';
import '../services/official_date_time_service.dart';

/// نافذة التأمين الإلزامي قبل إغلاق النظام/اليومية:
/// - تعرض للعميل بوضوح: النسخة المحلية (PharmaOS_Backups — 14 يوماً) + الأرشيف المخفي المضغوط الدائم + سوبا بيس (Supabase — 3 أيام).
/// - في الخلفية وبنفس اللحظة ترفع إلى سوبا بيس والخزينة السحابية الصامتة معاً وتتحقق من التأكيد الكامل قبل الإغلاق عند توفر الإنترنت.
/// - عند انقطاع الإنترنت فعلياً: تحفظ محلياً وفي الأرشيف المخفي وتستكمل الرفع تلقائياً لأحدث نسخة فقط فور عودة الإنترنت.
class PreExitBackupDialog extends StatefulWidget {
  const PreExitBackupDialog({super.key});

  static Future<void> show(BuildContext context) async {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const PreExitBackupDialog(),
    );
  }

  @override
  State<PreExitBackupDialog> createState() => _PreExitBackupDialogState();
}

class _PreExitBackupDialogState extends State<PreExitBackupDialog> {
  bool _isProcessing = true;
  bool _isCompleted = false;
  bool _cloudDeliveryRequiredFailed = false;
  bool _isOfflineMode = false;
  String _currentStatus = 'جاري دمج البيانات وحفظ النسخة الاحتياطية المضغوطة...';
  bool _localSaved = false;
  bool _supabaseSaved = false;
  bool _silentVaultSaved = false;
  String _savedPath = '';
  final String _dateTimeStr = OfficialDateTimeService.formatOfficialDateTime(DateTime.now());

  @override
  void initState() {
    super.initState();
    _startExitBackup();
  }

  Future<void> _safeExitApp() async {
    try {
      await windowManager.destroy();
      exit(0);
    } catch (_) {
      exit(0);
    }
  }

  Future<void> _startExitBackup() async {
    if (!mounted) return;
    setState(() {
      _isProcessing = true;
      _isCompleted = false;
      _cloudDeliveryRequiredFailed = false;
      _isOfflineMode = false;
      _currentStatus = 'جاري تأمين النسخة المحلية (14 يوماً + الأرشيف المخفي) ثم الرفع الإلزامي إلى سوبا بيس (Supabase)...';
    });

    try {
      final onlineBefore = await ConnectivityMonitorService.checkOnlineNow();
      final progress = await MultiDestinationBackupService.performFullBackup(
        triggerReason: 'إغلاق اليومية والنسخ الإلزامي قبل الإغلاق',
        onProgress: (p) {
          if (mounted) {
            setState(() {
              _localSaved = p.localDone;
              _supabaseSaved = p.supabaseDone;
              _silentVaultSaved = p.telegramDone;
              if (p.localPath != null) _savedPath = p.localPath!;
              if (p.message != null) _currentStatus = p.message!;
            });
          }
        },
      );

      final allCloudConfirmed = progress.supabaseDone && progress.telegramDone;

      if (!mounted) {
        if (allCloudConfirmed || !onlineBefore) {
          await _safeExitApp();
        }
        return;
      }

      final onlineAfter = await ConnectivityMonitorService.checkOnlineNow();
      final isOnline = onlineBefore || onlineAfter || progress.internetAvailable;

      setState(() {
        _localSaved = progress.localDone;
        _supabaseSaved = progress.supabaseDone;
        _silentVaultSaved = progress.telegramDone;
        _isProcessing = false;
      });

      if (allCloudConfirmed) {
        setState(() {
          _isCompleted = true;
          _currentStatus = 'تم رفع النسخة الاحتياطية إلى سوبا بيس (Supabase) وتأمين الأرشيف المخفي بنجاح 100% ✅';
        });
        await Future.delayed(const Duration(milliseconds: 900));
        await _safeExitApp();
      } else if (!isOnline) {
        setState(() {
          _isOfflineMode = true;
          _currentStatus =
              'لا يوجد اتصال بالإنترنت حالياً — تم حفظ النسخة محلياً في PharmaOS_Backups والأرشيف المخفي بأمان، وسيتم رفعها تلقائياً إلى سوبا بيس فور عودة الإنترنت.';
        });
      } else {
        setState(() {
          _cloudDeliveryRequiredFailed = true;
          _currentStatus =
              'لم يكتمل تأكيد رفع النسخة إلى سوبا بيس (Supabase) بعد! لا يمكن إغلاق اليومية قبل التأكد من استلام السحابة للنسخة. اضغط «إعادة المحاولة الآن».';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _cloudDeliveryRequiredFailed = true;
          _currentStatus = 'تعذر تأكيد رفع النسخة إلى سوبا بيس ($e). اضغط إعادة المحاولة.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool canCloseNow = !_isProcessing && (_isCompleted || _isOfflineMode);
    final bool cloudBothOk = _supabaseSaved && _silentVaultSaved;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: PopScope(
        canPop: false,
        child: Dialog(
          backgroundColor: const Color(0xFF0F172A),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          child: Container(
            width: 540,
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: _cloudDeliveryRequiredFailed
                    ? Colors.redAccent.withValues(alpha: 0.5)
                    : Colors.cyanAccent.withValues(alpha: 0.3),
              ),
              gradient: const LinearGradient(
                colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _isCompleted
                        ? Colors.greenAccent.withValues(alpha: 0.15)
                        : (_cloudDeliveryRequiredFailed
                            ? Colors.redAccent.withValues(alpha: 0.18)
                            : (_isOfflineMode
                                ? Colors.amberAccent.withValues(alpha: 0.15)
                                : Colors.cyanAccent.withValues(alpha: 0.15))),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    _isCompleted
                        ? Icons.check_circle_rounded
                        : (_cloudDeliveryRequiredFailed
                            ? Icons.warning_amber_rounded
                            : (_isOfflineMode ? Icons.wifi_off_rounded : Icons.shield_rounded)),
                    color: _isCompleted
                        ? Colors.greenAccent
                        : (_cloudDeliveryRequiredFailed
                            ? Colors.redAccent
                            : (_isOfflineMode ? Colors.amberAccent : Colors.cyanAccent)),
                    size: 44,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'تأمين النسخة الاحتياطية الإلزامية قبل الإغلاق',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'التوقيت الرسمي: $_dateTimeStr',
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 22),

                _buildChannelTile(
                  icon: Icons.folder_copy_rounded,
                  title: 'النسخة المحلية الظاهرة (PharmaOS_Backups — 14 يوماً)',
                  subtitle: _savedPath.isNotEmpty ? 'تم الحفظ والتحقق من السلامة ✓' : 'جاري الدمج والضغط والفحص...',
                  isDone: _localSaved,
                  isLoading: _isProcessing && !_localSaved,
                ),
                const SizedBox(height: 10),
                _buildChannelTile(
                  icon: Icons.lock_outline_rounded,
                  title: 'الأرشيف المحلي المخفي المضغوط (حفظ دائم)',
                  subtitle: _localSaved ? 'مُؤرشَف ومضغوط بأمان داخل المسار المخفي ✓' : 'بانتظار إكمال الضغط...',
                  isDone: _localSaved,
                  isLoading: _isProcessing && !_localSaved,
                ),
                const SizedBox(height: 10),
                _buildChannelTile(
                  icon: Icons.cloud_upload_rounded,
                  title: 'السحابة المعزولة — سوبا بيس (Supabase — إلزامي قبل الإغلاق)',
                  subtitle: cloudBothOk
                      ? 'تم تأكيد استلام سوبا بيس للنسخة وحفظ آخر 3 أيام بنجاح 100% ✅'
                      : (_cloudDeliveryRequiredFailed
                          ? 'لم يكتمل تأكيد سوبا بيس بعد — أعد المحاولة قبل الإغلاق ⚠️'
                          : (_isOfflineMode
                              ? 'لا يوجد إنترنت — سيُرفع تلقائياً إلى سوبا بيس فور عودة الاتصال ⏳'
                              : 'جاري الرفع وانتظار تأكيد سوبا بيس...')),
                  isDone: cloudBothOk,
                  isLoading: _isProcessing && _localSaved && !cloudBothOk,
                ),
                const SizedBox(height: 20),

                if (_isProcessing)
                  Column(
                    children: [
                      const LinearProgressIndicator(
                        color: Colors.cyanAccent,
                        backgroundColor: Colors.white12,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _currentStatus,
                        style: const TextStyle(fontSize: 12, color: Colors.cyanAccent),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  )
                else
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                    decoration: BoxDecoration(
                      color: (_isCompleted
                              ? Colors.greenAccent
                              : (_cloudDeliveryRequiredFailed ? Colors.redAccent : Colors.amberAccent))
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: (_isCompleted
                                ? Colors.greenAccent
                                : (_cloudDeliveryRequiredFailed ? Colors.redAccent : Colors.amberAccent))
                            .withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      _currentStatus,
                      style: TextStyle(
                        color: _isCompleted
                            ? Colors.greenAccent
                            : (_cloudDeliveryRequiredFailed ? Colors.redAccent : Colors.amberAccent),
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),

                const SizedBox(height: 18),

                if (_cloudDeliveryRequiredFailed) ...[
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF059669),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 20),
                      label: const Text(
                        'إعادة المحاولة والرفع إلى سوبا بيس الآن',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      onPressed: _startExitBackup,
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Colors.white60),
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                      label: const Text('العودة للنظام (عدم الإغلاق الآن)'),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                ] else if (_isOfflineMode) ...[
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0284C7),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          icon: const Icon(Icons.wifi_find_rounded, size: 18),
                          label: const Text('فحص النت والرفع الآن'),
                          onPressed: _startExitBackup,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.amberAccent,
                            side: const BorderSide(color: Colors.amberAccent),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          icon: const Icon(Icons.power_settings_new_rounded, size: 18),
                          label: const Text('إغلاق (أوفلاين)'),
                          onPressed: _safeExitApp,
                        ),
                      ),
                    ],
                  ),
                ] else if (canCloseNow) ...[
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.greenAccent,
                        side: const BorderSide(color: Colors.greenAccent),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.power_settings_new_rounded, size: 18),
                      label: const Text('إغلاق النظام الآن'),
                      onPressed: _safeExitApp,
                    ),
                  ),
                ] else ...[
                  const Text(
                    'يرجى الانتظار حتى يؤكد سوبا بيس استلام النسخة لضمان عدم ضياع بيانات اليومية...',
                    style: TextStyle(fontSize: 11, color: Colors.white54),
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChannelTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool isDone,
    required bool isLoading,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDone
              ? Colors.greenAccent.withValues(alpha: 0.35)
              : Colors.white.withValues(alpha: 0.06),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isDone
                  ? Colors.greenAccent.withValues(alpha: 0.15)
                  : Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              icon,
              color: isDone ? Colors.greenAccent : Colors.grey,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 10.5, color: Colors.grey),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isDone)
            const Icon(Icons.check_circle_rounded, color: Colors.greenAccent, size: 20)
          else if (isLoading)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.cyanAccent),
            )
          else
            const Icon(Icons.hourglass_empty_rounded, color: Colors.grey, size: 18),
        ],
      ),
    );
  }
}
