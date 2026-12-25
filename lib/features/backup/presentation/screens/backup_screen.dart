// شاشة الحماية والربط المباشر مع Google Drive واستعادة البيانات - PharmaOS
// تدعم ربط حساب جوجل درايف والرفع التلقائي للنسخ كل 24 ساعة وعند إغلاق اليومية
// مع إمكانية فتح جوجل درايف بالمتصفح بضغطة زر وتحميل النسخة واستعادتها في أي وقت.

import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/backup_provider.dart';
import '../widgets/backup_widget.dart';
import '../widgets/google_drive_oauth_dialog.dart';
import '../../../../core/services/cloud_backup_service.dart';
import '../../../../core/services/compact_backup_builder.dart';
import '../../../../core/services/google_drive_service.dart';
import '../../../../core/services/multi_destination_backup_service.dart';
import '../../../../core/services/supabase_cloud_backup_service.dart';
import '../../../../core/services/license_service.dart';
import '../../../../core/widgets/cloud_backup_restore_dialog.dart';
import '../../../../core/security/role_guard.dart';

import '../../../../core/widgets/section_help_button.dart';
class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  final _gmailCtrl = TextEditingController();
  bool _isDriveConnected = false;
  String _connectedGmail = '';
  String _lastDriveUpload = 'لم يتم بعد';

  bool _isConnectingDrive = false;
  bool _isUploadingDrive = false;
  bool _isExportingLocal = false;
  bool _isRestoring = false;
  bool _isCheckingCloudRestore = false;
  Map<String, dynamic>? _pendingOfflineManifest;
  List<CloudBackupMetadata> _cloudBackups = const [];
  bool _loadingCloudList = false;

  @override
  void initState() {
    super.initState();
    _loadGoogleDriveInfo();
    _loadPendingOfflineStatus();
    _loadCloudBackupsList();
  }

  Future<void> _loadCloudBackupsList() async {
    if (mounted) setState(() => _loadingCloudList = true);
    try {
      final list = await SupabaseCloudBackupService.listAvailableCloudBackups();
      if (mounted) {
        setState(() {
          _cloudBackups = list;
          _loadingCloudList = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingCloudList = false);
    }
  }

  Future<void> _loadPendingOfflineStatus() async {
    final manifest = await SupabaseCloudBackupService.readPendingBackupManifest();
    if (mounted) {
      setState(() => _pendingOfflineManifest = manifest);
    }
  }

  Future<void> _restoreFromSupabaseCloud() async {
    RoleGuard.checkPermission(
      context: context,
      ref: ref,
      permission: AppPermission.restoreBackup,
      onGranted: () async {
        setState(() => _isCheckingCloudRestore = true);
        try {
          final cfg = await LicenseService.getTenantConfig();
          final backups = await SupabaseCloudBackupService.listAvailableCloudBackups();
          if (!mounted) return;
          setState(() => _isCheckingCloudRestore = false);
          if (backups.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('لا توجد نسخة احتياطية مرفوعة في Supabase لهذه الصيدلية حتى الآن.'),
                backgroundColor: Colors.orange,
              ),
            );
            return;
          }
          await CloudBackupRestoreDialog.show(
            context,
            pharmacyName: cfg.pharmacyName.isNotEmpty ? cfg.pharmacyName : 'صيدليتي',
            backups: backups,
            isDuringActivation: false,
          );
        } catch (e) {
          if (!mounted) return;
          setState(() => _isCheckingCloudRestore = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر فحص النسخ السحابية: $e'), backgroundColor: Colors.red),
          );
        }
      },
    );
  }

  @override
  void dispose() {
    _gmailCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadGoogleDriveInfo() async {
    final driveInfo = await GoogleDriveService.getDriveInfo();
    if (mounted) {
      setState(() {
        _isDriveConnected = driveInfo['isConnected'] ?? false;
        _connectedGmail = driveInfo['email'] ?? '';
        _lastDriveUpload = driveInfo['lastUpload'] ?? 'لم يتم بعد';
        if (_connectedGmail.isNotEmpty) {
          _gmailCtrl.text = _connectedGmail;
        }
      });
    }
  }

  Future<void> _connectGoogleDrive() async {
    if (!await GoogleDriveService.hasValidOAuthCredentials()) {
      if (!mounted) return;
      final saved = await GoogleDriveOAuthDialog.show(context);
      if (!saved || !mounted) return;
    }

    setState(() => _isConnectingDrive = true);
    final result = await GoogleDriveService.connectGoogleAccount(email: _gmailCtrl.text.trim());
    setState(() => _isConnectingDrive = false);

    if (mounted) {
      await _loadGoogleDriveInfo();
      showDialog(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(result.success ? Icons.cloud_done : Icons.error_outline,
                    color: result.success ? Colors.green : Colors.red),
                const SizedBox(width: 8),
                Text(result.success ? 'تم ربط Google Drive بنجاح' : 'خطأ في الربط'),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(result.message, style: const TextStyle(fontSize: 14, height: 1.5)),
                const SizedBox(height: 12),
                const Text(
                  '💡 أصبحت صيدليتك مربوطة بالكامل مع Google Drive، وسيتم رفع نسخة أمان تلقائياً كل 24 ساعة وعند إغلاق اليومية.',
                  style: TextStyle(fontSize: 12, color: Colors.teal),
                ),
              ],
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('حسناً، رائع'),
              ),
            ],
          ),
        ),
      );
    }
  }

  Future<void> _uploadToDriveNow() async {
    setState(() => _isUploadingDrive = true);
    final file = await CloudBackupService.createPharmacyBackupFile();
    final result = await GoogleDriveService.uploadToGoogleDrive(backupFile: file);
    setState(() => _isUploadingDrive = false);

    if (mounted) {
      await _loadGoogleDriveInfo();
      showDialog(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(result.success ? Icons.cloud_done : Icons.error_outline,
                    color: result.success ? Colors.green : Colors.red),
                const SizedBox(width: 8),
                Text(result.success ? 'نجاح الرفع إلى Google Drive' : 'تنبيه الاتصال'),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(result.message, style: const TextStyle(fontSize: 14, height: 1.5)),
                if (result.backupFile != null) ...[
                  const SizedBox(height: 12),
                  const Text('تم حفظ نسخة محلية أيضاً في:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  SelectableText(result.backupFile!.path, style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
                ],
              ],
            ),
            actions: [
              TextButton.icon(
                icon: const Icon(Icons.open_in_browser),
                label: const Text('فتح Google Drive بالمتصفح'),
                onPressed: () {
                  Navigator.pop(ctx);
                  GoogleDriveService.openGoogleDriveInBrowser();
                },
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إغلاق'),
              ),
            ],
          ),
        ),
      );
    }
  }

  Future<void> _disconnectGoogleDrive() async {
    await GoogleDriveService.disconnectGoogleAccount();
    await _loadGoogleDriveInfo();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم إلغاء ربط حساب Google Drive.'), backgroundColor: Colors.blueGrey),
      );
    }
  }

  Future<void> _exportLocalBackup() async {
    setState(() => _isExportingLocal = true);
    try {
      final result = await MultiDestinationBackupService.performFullBackup(
        triggerReason: 'طلب يدوي من شاشة النسخ الاحتياطي',
      );
      if (mounted) {
        setState(() => _isExportingLocal = false);
        ref.read(backupNotifierProvider.notifier).loadAll();
        _loadCloudBackupsList();
        final m = result.metrics;
        final isBlocked = result.emptyOverwriteBlocked;
        showDialog(
          context: context,
          builder: (ctx) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Icon(
                    isBlocked
                        ? Icons.gpp_maybe_rounded
                        : (result.hasError ? Icons.error_outline : Icons.shield_rounded),
                    color: isBlocked ? Colors.orange : (result.hasError ? Colors.red : Colors.green),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isBlocked
                          ? 'حارس الأمان: تم حماية نسخك السابقة'
                          : (result.hasError
                              ? 'تعذر إتمام النسخة الاحتياطية'
                              : 'تم إصدار وفحص النسخة الاحتياطية بنجاح'),
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    result.message ?? 'تم حفظ وتأمين نسخة صيدليتك بنجاح.',
                    style: const TextStyle(fontWeight: FontWeight.bold, height: 1.5),
                  ),
                  if (m != null && !isBlocked) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.teal.shade200),
                      ),
                      child: Text(
                        '📦 الحجم: ${m.sizeReadable} | الإصدار: v${m.schemaVersion} (PRAGMA integrity_check = OK)\n'
                        '💊 الأدوية: ${m.medicines} | 🧾 المبيعات: ${m.sales} | 📥 المشتريات: ${m.purchases}\n'
                        '📋 أصناف الجرد: ${m.stocktakeItems} | 📑 الديون القديمة: ${m.legacyBalances}\n'
                        '👥 العملاء: ${m.customers} | 🚚 الموردون: ${m.suppliers}',
                        style: const TextStyle(fontSize: 12, height: 1.6),
                      ),
                    ),
                  ],
                  if (result.localPath != null && !isBlocked) ...[
                    const SizedBox(height: 8),
                    SelectableText(result.localPath!, style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
                  ],
                ],
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('حسناً'),
                ),
              ],
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isExportingLocal = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر إنشاء النسخة: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _requestRestoreWithPermission({String? initialFilePath}) {
    RoleGuard.checkPermission(
      context: context,
      ref: ref,
      permission: AppPermission.restoreBackup,
      onGranted: () => _showRestoreDialog(initialFilePath: initialFilePath),
    );
  }

  Future<void> _executeRestoreFlow(String rawPath) async {
    setState(() => _isRestoring = true);
    final RestoreBackupResult res = await CloudBackupService.restoreDatabaseDetailed(rawPath);
    if (!mounted) return;
    setState(() => _isRestoring = false);

    if (res.success) {
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (alertCtx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: const Row(
              children: [
                Icon(Icons.verified_rounded, color: Colors.green, size: 28),
                SizedBox(width: 8),
                Expanded(child: Text('تمت استعادة البيانات بنجاح 100%')),
              ],
            ),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(res.message, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.green.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('• عدد الأدوية المستعادة: ${res.medicinesCount} صنف', style: const TextStyle(fontSize: 13)),
                        Text('• عدد الفواتير المستعادة: ${res.totalInvoicesCount} (مبيعات: ${res.salesCount} | مشتريات: ${res.purchasesCount})', style: const TextStyle(fontSize: 13)),
                        Text('• عدد الموردين: ${res.suppliersCount} | العملاء: ${res.customersCount} | الديون القديمة: ${res.legacyBalancesCount}', style: const TextStyle(fontSize: 13)),
                        Text('• الترقية التلقائية لقاعدة البيانات: v${res.previousSchemaVersion} ← v${res.migratedSchemaVersion}', style: const TextStyle(fontSize: 12, color: Colors.teal)),
                      ],
                    ),
                  ),
                  if (res.safetySnapshotPath != null) ...[
                    const SizedBox(height: 8),
                    Text('تم حفظ نسخة أمان تلقائية للحالة السابقة في:\n${res.safetySnapshotPath}',
                        style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                  ],
                  const SizedBox(height: 10),
                  const Text(
                    'لضمان تحديث جميع الشاشات والذاكرة بالكامل، يُنصح بإعادة تشغيل البرنامج الآن.',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(alertCtx),
                child: const Text('متابعة العمل الآن'),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('إغلاق وإعادة التشغيل الآن'),
                onPressed: () async {
                  Navigator.pop(alertCtx);
                  try {
                    if (Platform.isWindows) {
                      await Process.start(Platform.resolvedExecutable, [], mode: ProcessStartMode.detached);
                    }
                  } catch (_) {}
                  exit(0);
                },
              ),
            ],
          ),
        ),
      );
    } else {
      await showDialog(
        context: context,
        builder: (errCtx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.error_outline_rounded, color: Colors.red, size: 26),
                SizedBox(width: 8),
                Text('تعذر استعادة النسخة الاحتياطية'),
              ],
            ),
            content: SelectableText(
              res.message,
              style: const TextStyle(fontSize: 13, height: 1.5, color: Color(0xFF991B1B)),
            ),
            actions: [
              FilledButton(onPressed: () => Navigator.pop(errCtx), child: const Text('حسناً')),
            ],
          ),
        ),
      );
    }
  }

  void _showRestoreDialog({String? initialFilePath}) {
    final pathCtrl = TextEditingController(text: initialFilePath ?? '');
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.restore, color: Colors.orange),
              SizedBox(width: 8),
              Expanded(child: Text('استعادة بيانات الصيدلية من ملف نسخة احتياطية')),
            ],
          ),
          content: SizedBox(
            width: 540,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '⚠️ سيتم فحص سلامة الملف أولاً (integrity_check) وأخذ نسخة أمان تلقائية للحالة الحالية قبل الاستبدال والترقية التلقائية إلى v26.',
                  style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold, fontSize: 12.5),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: pathCtrl,
                        decoration: const InputDecoration(
                          labelText: 'مسار ملف النسخة (.pharmaos_backup / .db / .sqlite / .zip)',
                          hintText: 'اختر الملف بالزر المجاور أو الصق المسار...',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.folder_open_rounded),
                      label: const Text('استعراض...'),
                      onPressed: () async {
                        final picked = await FilePicker.platform.pickFiles(
                          dialogTitle: 'اختر ملف النسخة الاحتياطية لنظام PharmaOS',
                          type: FileType.custom,
                          allowedExtensions: ['pharmaos_backup', 'db', 'sqlite', 'zip', 'gz'],
                        );
                        final chosenPath = picked?.files.single.path;
                        if (chosenPath != null && chosenPath.isNotEmpty) {
                          pathCtrl.text = chosenPath;
                        }
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton.icon(
              icon: const Icon(Icons.check_circle),
              label: const Text('تأكيد الاستعادة الفورية'),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () async {
                final cleanPath = pathCtrl.text.trim().replaceAll('"', '').replaceAll("'", '').trim();
                if (cleanPath.isEmpty || !File(cleanPath).existsSync()) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('مسار الملف غير صحيح أو الملف غير موجود — استخدم زر «استعراض...» لاختياره.'),
                      backgroundColor: Colors.red,
                    ),
                  );
                  return;
                }
                Navigator.pop(ctx);
                await _executeRestoreFlow(cleanPath);
              },
            ),
          ],
        ),
      ),
    ).whenComplete(() => Future.delayed(const Duration(milliseconds: 300), () => pathCtrl.dispose()));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(backupNotifierProvider);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('النسخ السحابي والربط مع Google Drive'),
          actions: [
            const SectionHelpButton(sectionKey: SectionHelpKey.backup),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'تحديث',
              onPressed: () {
                _loadGoogleDriveInfo();
                ref.read(backupNotifierProvider.notifier).loadAll();
              },
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ---------------- بطاقة ربط Google Drive ----------------
              _isDriveConnected ? _buildConnectedDriveCard() : _buildConnectDriveCard(),

              const SizedBox(height: 18),

              // ---------------- بطاقة الخزينة السحابية المشفرة (Cloud Security Vault) ----------------
              _buildCloudVaultCard(),

              const SizedBox(height: 18),

              // ---------------- كيف تعمل الحماية ----------------
              Card(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                child: const Padding(
                  padding: EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.cloud_done_outlined, color: Colors.blue),
                          SizedBox(width: 8),
                          Text('كيف تصل لنسخك من أي هاتف أو كمبيوتر عبر Google Drive؟',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                        ],
                      ),
                      SizedBox(height: 10),
                      Text(
                        '1️⃣ بمجرد ربط حسابك في Google Drive، يرفع النظام نسخة أمان تلقائياً كل 24 ساعة وعند إغلاق اليومية.\n'
                        '2️⃣ في حال احتراق المحل أو تلف الكمبيوتر: افتح drive.google.com من أي جوال أو لابتوب ونزل ملف النسخة الاحتياطية.\n'
                        '3️⃣ افتح البرنامج على أي جهاز جديد واضغط "استعادة البيانات" لتسترجع كافة الأدوية والفواتير والديون في ثانية واحدة.',
                        style: TextStyle(fontSize: 13, height: 1.6, color: Colors.black87),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // ---------------- قائمة النسخ السابقة المتاحة للاستعادة (محلية + سحابية دوّارة 14 نسخة) ----------------
              Row(
                children: [
                  const Icon(Icons.history_rounded, color: Colors.teal),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'النسخ السابقة المتاحة للاستعادة (آخر 14 نسخة دوّارة محلية وسحابية):',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('تحديث القائمة'),
                    onPressed: () {
                      ref.read(backupNotifierProvider.notifier).loadAll();
                      _loadCloudBackupsList();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),

              if (_loadingCloudList)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: LinearProgressIndicator(minHeight: 3),
                ),

              if (_cloudBackups.isNotEmpty) ...[
                for (final cb in _cloudBackups)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    color: Colors.indigo.shade50.withOpacity(0.5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: Colors.indigo.shade200),
                    ),
                    child: ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFE0E7FF),
                        child: Icon(Icons.cloud_done_rounded, color: Colors.indigo),
                      ),
                      title: Text(
                        cb.fileName,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '📅 ${cb.updatedAt.toString().substring(0, 16)}  •  📦 ${cb.fileSize}  •  🏥 ${cb.branchName}  •  ☁️ Supabase Storage'
                        '${(cb.notes != null && cb.notes!.isNotEmpty) ? '\n📊 ${cb.notes}' : ''}',
                        style: const TextStyle(fontSize: 11, height: 1.4),
                      ),
                      isThreeLine: true,
                      trailing: FilledButton.tonalIcon(
                        icon: const Icon(Icons.cloud_download_rounded, size: 16),
                        label: const Text('استعادة'),
                        onPressed: _isRestoring
                            ? null
                            : () async {
                                final cfg = await LicenseService.getTenantConfig();
                                if (!mounted) return;
                                await CloudBackupRestoreDialog.show(
                                  context,
                                  pharmacyName: cfg.pharmacyName.isNotEmpty ? cfg.pharmacyName : 'صيدليتي',
                                  backups: [cb],
                                  isDuringActivation: false,
                                );
                              },
                      ),
                    ),
                  ),
              ],

              state.isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : (state.backups.isEmpty && _cloudBackups.isEmpty)
                      ? Card(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Center(
                              child: Column(
                                children: [
                                  Icon(Icons.inventory_2_outlined, size: 48, color: Colors.grey.shade400),
                                  const SizedBox(height: 8),
                                  const Text('لا توجد نسخ مسجلة بعد. اضغط على "تصدير نسخة لسطح المكتب" لإنشاء نسخة.'),
                                ],
                              ),
                            ),
                          ),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: state.backups.length,
                          itemBuilder: (context, index) => BackupFileTile(
                            backup: state.backups[index],
                            onRestore: _isRestoring
                                ? null
                                : () => _requestRestoreWithPermission(
                                      initialFilePath: state.backups[index].filePath,
                                    ),
                          ),
                        ),
            ],
          ),
        ),
      ),
    );
  }

  // بطاقة ربط Google Drive (إذا لم يكن مربوطاً)
  Widget _buildConnectDriveCard() {
    return Card(
      color: const Color(0xFF0F172A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue.withOpacity(0.2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.add_to_drive, color: Colors.lightBlueAccent, size: 32),
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('ربط حساب Google Drive السحابي (Google Cloud Sync)',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                      SizedBox(height: 4),
                      Text(
                        'اربط حسابك في Google لرفع نسخ الأمان تلقائياً كل 24 ساعة وعند إغلاق اليومية إلى درايف.',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(color: Colors.white24, height: 28),

            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _gmailCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'بريد حساب جوجل درايف (Gmail / Google Account)',
                      labelStyle: const TextStyle(color: Colors.lightBlueAccent),
                      hintText: 'your.pharmacy@gmail.com',
                      hintStyle: const TextStyle(color: Colors.white38),
                      prefixIcon: const Icon(Icons.email_outlined, color: Colors.lightBlueAccent),
                      filled: true,
                      fillColor: Colors.white.withOpacity(0.06),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  icon: _isConnectingDrive
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.link),
                  label: const Text('🔗 تسجيل الدخول والربط بحساب Google Drive الآن'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.blue.shade700,
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _isConnectingDrive ? null : _connectGoogleDrive,
                ),
                FilledButton.tonalIcon(
                  icon: _isExportingLocal
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.desktop_windows),
                  label: const Text('تصدير نسخة لسطح المكتب'),
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
                  onPressed: _isExportingLocal ? null : _exportLocalBackup,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.vpn_key_outlined, color: Colors.amberAccent),
                  label: const Text('إعداد مفاتيح Google OAuth', style: TextStyle(color: Colors.amberAccent)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.amberAccent),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () async {
                    final saved = await GoogleDriveOAuthDialog.show(context);
                    if (saved && mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('تم حفظ مفاتيح Google OAuth بنجاح ✓ اضغط الآن زر الربط لتسجيل الدخول.'), backgroundColor: Colors.green),
                      );
                    }
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.restore, color: Colors.orangeAccent),
                  label: const Text('استعادة البيانات من نسخة سابقة', style: TextStyle(color: Colors.orangeAccent)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.orangeAccent),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _requestRestoreWithPermission,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // بطاقة Google Drive المربوط والنشط
  Widget _buildConnectedDriveCard() {
    return Card(
      color: const Color(0xFF0F172A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue.withOpacity(0.2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.add_to_drive, color: Colors.lightBlueAccent, size: 32),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('حساب Google Drive متصل ونشط',
                              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.blue,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Text('🟢 مزامنة Google Drive مفعلة', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'الحساب المتصل: $_connectedGmail',
                        style: const TextStyle(color: Colors.lightBlueAccent, fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(color: Colors.white24, height: 28),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.check_circle_outline, color: Colors.lightBlueAccent, size: 18),
                    SizedBox(width: 6),
                    Text('الرفع التلقائي إلى Google Drive يعمل كل 24 ساعة وعند إغلاق اليومية',
                        style: TextStyle(color: Colors.white, fontSize: 12)),
                  ],
                ),
                Text('آخر رفع إلى درايف: $_lastDriveUpload', style: const TextStyle(color: Colors.white54, fontSize: 11)),
              ],
            ),
            const SizedBox(height: 18),

            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  icon: _isUploadingDrive
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.cloud_upload),
                  label: const Text('رفع نسخة إلى Google Drive الآن ☁️'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.blue.shade700,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _isUploadingDrive ? null : _uploadToDriveNow,
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.open_in_browser),
                  label: const Text('فتح Google Drive لتحميل النسخ'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.teal,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: GoogleDriveService.openGoogleDriveInBrowser,
                ),
                FilledButton.tonalIcon(
                  icon: _isExportingLocal
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.desktop_windows),
                  label: const Text('تصدير نسخة لسطح المكتب'),
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
                  onPressed: _isExportingLocal ? null : _exportLocalBackup,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.vpn_key_outlined, color: Colors.amberAccent),
                  label: const Text('إعداد مفاتيح Google OAuth', style: TextStyle(color: Colors.amberAccent)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.amberAccent),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () async {
                    final saved = await GoogleDriveOAuthDialog.show(context);
                    if (saved && mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('تم حفظ مفاتيح Google OAuth بنجاح ✓ اضغط الآن زر الربط لتسجيل الدخول.'), backgroundColor: Colors.green),
                      );
                    }
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.restore, color: Colors.orangeAccent),
                  label: const Text('استعادة البيانات من نسخة سابقة', style: TextStyle(color: Colors.orangeAccent)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.orangeAccent),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _requestRestoreWithPermission,
                ),
                TextButton.icon(
                  icon: const Icon(Icons.link_off, color: Colors.redAccent, size: 18),
                  label: const Text('إلغاء ربط Google Drive', style: TextStyle(color: Colors.redAccent)),
                  onPressed: _disconnectGoogleDrive,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // بطاقة الخزينة السحابية المشفرة (Cloud Security Vault)
  Widget _buildCloudVaultCard() {
    return Card(
      color: const Color(0xFF0F172A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0284C7).withOpacity(0.2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.shield_moon_rounded, color: Color(0xFF38BDF8), size: 32),
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'الخزينة السحابية المشفرة (Cloud Security Vault)',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                          SizedBox(width: 8),
                          Chip(
                            label: Text('تلقائي نشط 🔒', style: TextStyle(fontSize: 10, color: Colors.white)),
                            backgroundColor: Color(0xFF0284C7),
                            padding: EdgeInsets.zero,
                          ),
                        ],
                      ),
                      SizedBox(height: 4),
                      Text(
                        'إرسال نسخة احتياطية فورية ومشفرة من قاعدة البيانات إلى الخزينة السحابية الآمنة مع كل تصدير وعند إغلاق البرنامج.',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(color: Colors.white24, height: 28),
            if (_pendingOfflineManifest != null) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.amberAccent.withOpacity(0.6)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.cloud_queue_rounded, color: Colors.amberAccent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'توجد نسخة أوفلاين محفوظة (${_pendingOfflineManifest!['file_name'] ?? ''}) بانتظار عودة الإنترنت ليتم رفعها تلقائياً إلى Supabase حتى والنظام مغلق.',
                        style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  icon: _isExportingLocal
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.cloud_upload_outlined),
                  label: const Text('رفع نسخة شاملة إلى Supabase والخزينة الآن 🚀'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _isExportingLocal
                      ? null
                      : () async {
                          await _exportLocalBackup();
                          await _loadPendingOfflineStatus();
                        },
                ),
                FilledButton.icon(
                  icon: _isCheckingCloudRestore
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.cloud_download_rounded),
                  label: const Text('استعادة النسخة من Supabase (برمز التفعيل) ☁️'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _isCheckingCloudRestore ? null : _restoreFromSupabaseCloud,
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.verified_user_outlined),
                  label: const Text('فحص جاهزية الخزينة السحابية 🧪'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () async {
                    final res = await MultiDestinationBackupService.testTelegramConnection();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(res['message'] ?? ''),
                          backgroundColor: res['success'] == true ? const Color(0xFF059669) : Colors.orange.shade800,
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
