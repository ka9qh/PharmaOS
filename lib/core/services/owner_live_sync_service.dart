// محرك المزامنة الحية المباشرة مع تطبيق المدير - PharmaOS
// يستخدم قناة C++ أصلية في الذاكرة (RAM) لبث الفيديو الحي للشاشة والكاميرا بدون حفظ أي صور على القرص
// ويتكيف ديناميكياً مع سرعة الإنترنت (حتى الضعيف جداً) مع مزامنة مستمرة لكل العمليات والأوامر
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:drift/drift.dart' as drift;

import '../database/app_database.dart';
import '../di/service_locator.dart';
import '../models/live_remote_models.dart';
import '../security/role_guard.dart';
import '../widgets/owner_floating_notification.dart';
import 'backup_offline_queue_service.dart';
import 'backup_service.dart';
import 'cloud_sync_service.dart';
import 'license_service.dart';
import 'multi_destination_backup_service.dart';
import 'onyx_treasury_guard.dart';
import 'screenshot_service.dart';
import 'shift_manager_service.dart';
import 'supabase_cloud_backup_service.dart';
import '../config/supabase_config.dart';
import '../../features/accounting/data/repositories/general_ledger_repository_impl.dart';
import '../../features/accounting/domain/entities/accounting_entities.dart';
import '../../features/accounting/domain/repositories/general_ledger_repository.dart';
import '../../features/fiscal_year/data/fiscal_year_closing_service.dart';
import '../../features/inventory/domain/repositories/inventory_repository.dart';
import '../../features/reports/domain/repositories/reports_repository.dart';

class _StreamQualityProfile {
  final int maxWidth;
  final double quality;
  final int minIntervalMs;
  final String label;

  const _StreamQualityProfile({
    required this.maxWidth,
    required this.quality,
    required this.minIntervalMs,
    required this.label,
  });
}

class OwnerLiveSyncService {
  static const MethodChannel _mediaChannel = MethodChannel('pharmaos/live_media');

  static Timer? _pollingTimer;
  static Timer? _screenStreamTimer;
  static Timer? _cameraStreamTimer;
  static Timer? _keepaliveWatchdogTimer;

  static WebSocket? _realtimeWs;
  static Timer? _wsHeartbeatTimer;
  static bool _isConnectingWs = false;
  static int _wsRef = 1;
  static String? _joinedTopic;

  static DateTime? _lastScreenKeyframeTime;
  static DateTime? _lastCameraKeyframeTime;
  static DateTime? _lastScreenKeepalive;
  static DateTime? _lastCameraKeepalive;

  static bool isScreenStreamingActive = false;
  static bool isCameraStreamingActive = false;
  static bool _isScreenFrameInProgress = false;
  static bool _isCameraFrameInProgress = false;
  static bool _isPolling = false;
  static bool _cameraHardwareReady = false;
  static bool _wholeScreenMode = false;
  static int _consecutiveFailures = 0;

  // ملفات الجودة التكيفية للإنترنت الضعيف والمتوسط والسريع
  static String _qualityMode = 'auto'; // auto, low, medium, high
  static int _autoTier = 1; // 0 = ultra-low, 1 = balanced, 2 = smooth

  static const List<_StreamQualityProfile> _autoProfiles = [
    _StreamQualityProfile(
        maxWidth: 320, quality: 0.30, minIntervalMs: 650, label: 'low'),
    _StreamQualityProfile(
        maxWidth: 480, quality: 0.45, minIntervalMs: 280, label: 'medium'),
    _StreamQualityProfile(
        maxWidth: 640, quality: 0.62, minIntervalMs: 140, label: 'high'),
  ];

  static final ValueNotifier<bool> isConnectedNotifier =
      ValueNotifier<bool>(false);
  static final ValueNotifier<List<ChatMessage>> chatMessagesNotifier =
      ValueNotifier<List<ChatMessage>>([]);
  static final ValueNotifier<List<OwnerAuditAction>> auditLogsNotifier =
      ValueNotifier<List<OwnerAuditAction>>([]);

  static final Set<String> _processedCommandIds = {};
  static final Set<String> _processedMessageIds = {};

  static String? lastChatError;
  static String _activeLicenseKey = '';
  static int _pollCycleCount = 0;

  static String _generateUuidV4() {
    final random = math.Random();
    String hex(int length) {
      final buffer = StringBuffer();
      for (int i = 0; i < length; i++) {
        buffer.write(random.nextInt(16).toRadixString(16));
      }
      return buffer.toString();
    }

    final p1 = hex(8);
    final p2 = hex(4);
    final p3 = '4${hex(3)}';
    final p4Variant = (8 + random.nextInt(4)).toRadixString(16);
    final p4 = '$p4Variant${hex(3)}';
    final p5 = hex(12);
    return '$p1-$p2-$p3-$p4-$p5';
  }

  /// تشغيل خدمة المزامنة الحية والاستماع الفوري لأوامر وبث تطبيق المدير
  static void start() {
    // تنظيف أي صور قديمة متبقية من النسخة السابقة لمرة واحدة فقط
    unawaited(_cleanupLegacyPhotos());

    // ربط إشعارات انتهاء المزامنة ببث WebSocket لتحديث تطبيق المدير لحظياً
    CloudSyncService.onSyncCompleted = (pId, bId, reason) {
      _broadcastEvent('sync_updated', {
        'pharmacy_id': pId,
        'branch_id': bId,
        'reason': reason,
        'timestamp': DateTime.now().toIso8601String(),
      });
    };

    _pollingTimer?.cancel();
    _pollingTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      _pollRelay();
    });
    _pollRelay();

    // التحقق من مهلة بقاء البث نشطاً لإيقاف الكاميرا/الشاشة تلقائياً فور خروج المدير
    _keepaliveWatchdogTimer?.cancel();
    _keepaliveWatchdogTimer =
        Timer.periodic(const Duration(seconds: 5), (_) {
      final now = DateTime.now();
      if (isScreenStreamingActive &&
          _lastScreenKeepalive != null &&
          now.difference(_lastScreenKeepalive!).inSeconds > 24) {
        stopScreenLiveStream();
      }
      if (isCameraStreamingActive &&
          _lastCameraKeepalive != null &&
          now.difference(_lastCameraKeepalive!).inSeconds > 24) {
        stopCameraLiveStream();
      }
    });
  }

  static Future<void> _cleanupLegacyPhotos() async {
    if (!Platform.isWindows) return;
    try {
      await _mediaChannel.invokeMethod('cleanupLegacyPhotos');
    } catch (_) {}
  }

  static void stop() {
    _pollingTimer?.cancel();
    _keepaliveWatchdogTimer?.cancel();
    stopScreenLiveStream();
    stopCameraLiveStream();
    _wsHeartbeatTimer?.cancel();
    try {
      _realtimeWs?.close();
    } catch (_) {}
    _realtimeWs = null;
    _joinedTopic = null;
    _isPolling = false;
  }

  static int _resolveIntId(dynamic val, int fallback) {
    if (val is int && val > 0) return val;
    if (val != null) {
      final str = val.toString().trim();
      final parsed = int.tryParse(str);
      if (parsed != null && parsed > 0) return parsed;
      final digits = str.replaceAll(RegExp(r'[^0-9]'), '');
      final ext = int.tryParse(digits);
      if (ext != null && ext > 0) return ext;
    }
    return fallback;
  }

  static Map<String, String> _headers(String apiKey, {String? licenseKey}) {
    final key = apiKey.trim().isNotEmpty ? apiKey.trim() : SupabaseConfig.anonKey;
    final lKey = (licenseKey != null && licenseKey.trim().isNotEmpty)
        ? licenseKey.trim()
        : _activeLicenseKey;
    return {
      'apikey': key,
      'Authorization': 'Bearer $key',
      'x-license-key': lKey,
      'Content-Type': 'application/json',
      'Prefer': 'return=representation',
    };
  }

  /// استطلاع الأوامر ورسائل الدردشة الحية مع الحفاظ على اتصال WebSocket اللحظي
  static Future<void> _pollRelay() async {
    if (_isPolling) return;
    _isPolling = true;

    try {
      final tenantConfig = await LicenseService.getTenantConfig();
      if (!tenantConfig.isActivated ||
          tenantConfig.pausedByAdmin ||
          tenantConfig.licenseKey.trim().isEmpty) {
        return;
      }
      // تقليل وتيرة الاستطلاع تلقائياً عند انقطاع الإنترنت لتوفير المعالج والرام على الأجهزة القديمة
      if (_consecutiveFailures >= 3 && DateTime.now().second % 18 > 6) {
        return;
      }

      // فحص دوري صارم لحالة الترخيص في السحابة كل ~24 ثانية (لاكتشاف الإيقاف أو الحذف من SuperAdmin فوراً)
      _pollCycleCount++;
      if (_pollCycleCount == 1 || _pollCycleCount % 4 == 0) {
        final stillValid = await LicenseService.verifyLicenseCloudNow(
          timeout: const Duration(seconds: 5),
          notifyOnFailure: true,
        );
        if (!stillValid) {
          stop();
          return;
        }
      }
      _activeLicenseKey = tenantConfig.licenseKey;
      final supabaseUrl = await CloudSyncService.getSupabaseUrl();
      final apiKey = await CloudSyncService.getSupabaseAnonKey();
      final pharmacyId = _resolveIntId(tenantConfig.pharmacyId, 2);
      final branchId = _resolveIntId(tenantConfig.branchId, 2);

      // الإبقاء على قناة WebSocket الخاصة بهذه الصيدلية والفرع مفتوحة للاستجابة بأقل من 100ms
      unawaited(_ensureRealtimeWsConnected(supabaseUrl, apiKey, pharmacyId, branchId));

      // 1. فحص الأوامر المعلقة (شاملة branch_id المطابق أو null للأوامر العامة)
      final cmdUrl =
          '$supabaseUrl/rest/v1/remote_commands?pharmacy_id=eq.$pharmacyId&or=(branch_id.eq.$branchId,branch_id.is.null)&status=eq.pending&order=created_at.asc&limit=15';
      final cmdRes = await http
          .get(Uri.parse(cmdUrl), headers: _headers(apiKey))
          .timeout(SupabaseConfig.requestTimeout);

      if (cmdRes.statusCode >= 200 && cmdRes.statusCode < 300) {
        _consecutiveFailures = 0;
        isConnectedNotifier.value = true;
        final data = jsonDecode(cmdRes.body);
        if (data is List) {
          for (final item in data) {
            final cmd = RemoteCommand.fromJson(item);
            if (!_processedCommandIds.contains(cmd.id)) {
              _processedCommandIds.add(cmd.id);
              await _executeCommand(cmd, supabaseUrl, apiKey);
            }
          }
        }
      } else {
        debugPrint(
            '[Poll] remote_commands failed [${cmdRes.statusCode}]: ${cmdRes.body}');
      }

      // 2. فحص الرسائل الواردة من المدير
      final msgUrl =
          '$supabaseUrl/rest/v1/owner_chat_messages?pharmacy_id=eq.$pharmacyId&or=(branch_id.eq.$branchId,branch_id.is.null)&sender_type=eq.owner&read_at=is.null&order=created_at.asc&limit=15';
      final msgRes = await http
          .get(Uri.parse(msgUrl), headers: _headers(apiKey))
          .timeout(SupabaseConfig.requestTimeout);

      if (msgRes.statusCode >= 200 && msgRes.statusCode < 300) {
        _consecutiveFailures = 0;
        isConnectedNotifier.value = true;
        final data = jsonDecode(msgRes.body);
        if (data is List && data.isNotEmpty) {
          for (final item in data) {
            final msg = ChatMessage.fromJson(item);
            if (!_processedMessageIds.contains(msg.id)) {
              _processedMessageIds.add(msg.id);
              _handleIncomingMessage(msg);
              _markMessageRead(msg.id, supabaseUrl, apiKey);
            }
          }
        }
      }
    } catch (e) {
      _consecutiveFailures++;
      if (_consecutiveFailures >= 3) {
        isConnectedNotifier.value = false;
      }
      debugPrint('Owner sync poll note (attempt $_consecutiveFailures): $e');
    } finally {
      _isPolling = false;
    }
  }

  /// تنفيذ أمر وارد من تطبيق المدير
  static Future<void> _executeCommand(
      RemoteCommand cmd, String supabaseUrl, String apiKey) async {
    final db = sl<AppDatabase>();
    String status = 'completed';
    String resultMessage = 'تم التنفيذ بنجاح';

    try {
      switch (cmd.type) {
        case 'license_paused':
          stop();
          await LicenseService.revokeLocalLicense(
            reason: cmd.payload['reason']?.toString().trim().isNotEmpty == true
                ? cmd.payload['reason'].toString().trim()
                : 'تم إيقاف ترخيص هذه الصيدلية مؤقتاً من لوحة تحكم المطور.',
            clearCompletely: false,
            notifyCallback: true,
          );
          return;

        case 'license_revoked':
          stop();
          await LicenseService.revokeLocalLicense(
            reason: cmd.payload['reason']?.toString().trim().isNotEmpty == true
                ? cmd.payload['reason'].toString().trim()
                : 'تم إلغاء وحذف ترخيص هذه الصيدلية نهائياً من لوحة تحكم المطور.',
            clearCompletely: true,
            notifyCallback: true,
          );
          return;

        case 'backup':
          final backupResult =
              await MultiDestinationBackupService.performFullBackup(
            triggerReason: 'بأمر فوري من المدير عبر تطبيق الهاتف',
          );

          String reportSummary = '';
          try {
            final reportsRepo = sl<ReportsRepository>();
            final summary = await reportsRepo.previewCurrentPeriod();
            reportSummary =
                'مبيعات الفترة: ${summary.totalSales} ر.ي | صافي الأرباح: ${summary.netProfit} ر.ي';
          } catch (_) {}

          resultMessage =
              'تم إنشاء وتأمين النسخة الاحتياطية بنجاح. $reportSummary (${backupResult.message ?? 'مكتمل'})';

          OwnerFloatingNotification.show(
            title: 'نسخ احتياطي فوري 🛡️',
            message:
                'تم تنفيذ أمر النسخ الاحتياطي الصادر من المدير بنجاح.',
            icon: Icons.cloud_done_rounded,
            color: const Color(0xFF10B981),
          );
          break;

        case 'price_update':
          final localId = int.tryParse(
              cmd.payload['local_medicine_id']?.toString() ?? '');
          final medId =
              int.tryParse(cmd.payload['medicine_id']?.toString() ?? '');
          final barcode = cmd.payload['barcode']?.toString().trim();
          final medName = cmd.payload['medicine_name']?.toString() ?? 'دواء';
          final newSelling = double.tryParse(
              cmd.payload['new_selling_price']?.toString() ?? '');
          final newPurchase = double.tryParse(
              cmd.payload['new_purchase_price']?.toString() ?? '');
          final newPackSell = double.tryParse(
              cmd.payload['new_pack_selling_price']?.toString() ?? '');

          MedicineRow? med;
          if (localId != null && localId > 0) {
            med = await (db.select(db.medicines)
                  ..where((m) => m.id.equals(localId)))
                .getSingleOrNull();
          }
          if (med == null && barcode != null && barcode.isNotEmpty) {
            med = await (db.select(db.medicines)
                  ..where((m) => m.barcode.equals(barcode)))
                .getSingleOrNull();
          }
          if (med == null && medId != null && medId > 0) {
            med = await (db.select(db.medicines)
                  ..where((m) => m.id.equals(medId)))
                .getSingleOrNull();
          }
          if (med == null && medName.isNotEmpty) {
            med = await (db.select(db.medicines)
                  ..where((m) => m.nameAr.equals(medName))
                  ..limit(1))
                .getSingleOrNull();
          }

          if (med != null && newSelling != null) {
            await (db.update(db.medicines)..where((m) => m.id.equals(med!.id)))
                .write(
              MedicinesCompanion(
                sellingPrice: drift.Value(newSelling),
                purchasePrice: newPurchase != null
                    ? drift.Value(newPurchase)
                    : const drift.Value.absent(),
                packSellingPrice: newPackSell != null
                    ? drift.Value(newPackSell)
                    : const drift.Value.absent(),
                updatedAt: drift.Value(DateTime.now()),
              ),
            );

            if (newPurchase != null) {
              await (db.update(db.batches)
                    ..where((b) => b.medicineId.equals(med!.id)))
                  .write(BatchesCompanion(purchasePrice: drift.Value(newPurchase)));
            }

            resultMessage = 'تم تعديل سعر ${med.nameAr} بنجاح إلى $newSelling ر.ي';
            CloudSyncService.scheduleSync(reason: 'remote_price_update');

            _logAudit(
              pharmacyId: cmd.pharmacyId,
              actionType: 'price_changed',
              title: 'تعديل سعر دواء',
              description:
                  'تم تعديل سعر ${med.nameAr} إلى $newSelling ر.ي من قبل المدير',
            );

            OwnerFloatingNotification.show(
              title: 'تعديل أسعار عن بعد 🏷️',
              message:
                  'قام المدير بتعديل سعر [${med.nameAr}] إلى $newSelling ر.ي',
              icon: Icons.price_change_rounded,
              color: const Color(0xFF0EA5E9),
            );
          } else {
            status = 'failed';
            resultMessage = 'تعذر العثور على الصنف $medName لتعديل سعره';
          }
          break;

        case 'add_medicine':
          final nameAr = cmd.payload['name_ar']?.toString() ?? '';
          final nameEn = cmd.payload['name_en']?.toString();
          final barcode = cmd.payload['barcode']?.toString();
          final sellPrice = double.tryParse(
                  cmd.payload['selling_price']?.toString() ?? '0') ??
              0.0;
          final purPrice = double.tryParse(
                  cmd.payload['purchase_price']?.toString() ?? '0') ??
              0.0;
          final reorder =
              int.tryParse(cmd.payload['reorder_level']?.toString() ?? '5') ??
                  5;

          if (nameAr.isNotEmpty) {
            final skuCode = (barcode != null && barcode.isNotEmpty)
                ? barcode
                : 'SKU-${DateTime.now().millisecondsSinceEpoch}';
            final newId = await db.into(db.medicines).insert(
                  MedicinesCompanion.insert(
                    nameAr: nameAr,
                    nameEn: drift.Value(nameEn),
                    barcode: skuCode,
                    sku: skuCode,
                    sellingPrice: sellPrice,
                    purchasePrice: purPrice,
                    reorderLevel: drift.Value(reorder),
                  ),
                );

            resultMessage = 'تمت إضافة الدواء $nameAr بنجاح برقم #$newId';
            CloudSyncService.scheduleSync(reason: 'remote_add_medicine');

            _logAudit(
              pharmacyId: cmd.pharmacyId,
              actionType: 'medicine_added',
              title: 'إضافة دواء جديد',
              description: 'أضاف المدير الدواء $nameAr بسعر بيع $sellPrice ر.ي',
            );

            OwnerFloatingNotification.show(
              title: 'دواء جديد في المخزون 💊',
              message: 'أضاف المدير الدواء [$nameAr] إلى قائمة الأصناف.',
              icon: Icons.medication_rounded,
              color: const Color(0xFF8B5CF6),
            );
          }
          break;

        case 'add_supplier':
          final name = cmd.payload['name']?.toString() ?? '';
          final contact = cmd.payload['contact_info']?.toString();
          final notes = cmd.payload['notes']?.toString();

          if (name.isNotEmpty) {
            final newSupId = await db.into(db.suppliers).insert(
                  SuppliersCompanion.insert(
                    name: name,
                    contactInfo: drift.Value(contact),
                    notes: drift.Value(notes),
                  ),
                );

            resultMessage = 'تمت إضافة المورد $name بنجاح برقم #$newSupId';
            CloudSyncService.scheduleSync(reason: 'remote_add_supplier');

            _logAudit(
              pharmacyId: cmd.pharmacyId,
              actionType: 'supplier_added',
              title: 'إضافة مورد جديد',
              description: 'أضاف المدير المورد $name إلى قائمة الموردين',
            );

            OwnerFloatingNotification.show(
              title: 'مورد جديد 🤝',
              message: 'أضاف المدير المورد [$name] إلى النظام.',
              icon: Icons.local_shipping_rounded,
              color: const Color(0xFFF59E0B),
            );
          }
          break;

        case 'add_purchase_invoice':
          final invoicePayload =
              RemotePurchaseInvoicePayload.fromJson(cmd.payload);
          final ownerInjected =
              (cmd.payload['owner_injection_amount'] as num?)?.toDouble() ?? 0.0;

          // إذا اختار المدير من التطبيق تمويل فرق العجز شخصياً، يُسجل قيد تغذية الصندوق أولاً
          if (ownerInjected > 0) {
            await OnyxTreasuryGuard.recordOwnerCapitalInjection(
              amount: ownerInjected,
              reason: 'فاتورة شراء عن بعد #${invoicePayload.invoiceNumber}',
              userId: 1,
            );
          }

          int supplierId = invoicePayload.supplierId ?? 1;
          final existingSup = await (db.select(db.suppliers)
                ..where((s) => s.id.equals(supplierId)))
              .getSingleOrNull();
          if (existingSup == null && invoicePayload.supplierName.isNotEmpty) {
            supplierId = await db.into(db.suppliers).insert(
                  SuppliersCompanion.insert(
                    name: invoicePayload.supplierName,
                    contactInfo: const drift.Value('أدخل من تطبيق المدير'),
                  ),
                );
          }

          final effectivePaid = invoicePayload.paidAmount.clamp(0.0, invoicePayload.totalAmount);

          final purchaseId = await db.into(db.purchases).insert(
                PurchasesCompanion.insert(
                  purchaseNumber: invoicePayload.invoiceNumber,
                  supplierInvoiceRef: drift.Value(invoicePayload.invoiceNumber),
                  supplierId: supplierId,
                  totalAmount: invoicePayload.totalAmount,
                  paidAmount: drift.Value(effectivePaid),
                  paymentMethod: drift.Value(
                      effectivePaid <= 0 ? 'آجل' : 'نقدي'),
                  createdAt: drift.Value(invoicePayload.invoiceDate),
                ),
              );

          for (final item in invoicePayload.items) {
            int medicineId = item.medicineId ?? 0;
            if (medicineId == 0) {
              final found = await (db.select(db.medicines)
                    ..where((m) => m.nameAr.equals(item.medicineName))
                    ..limit(1))
                  .getSingleOrNull();
              if (found != null) {
                medicineId = found.id;
              } else {
                final sku = (item.barcode != null && item.barcode!.isNotEmpty)
                    ? item.barcode!
                    : 'SKU-${DateTime.now().millisecondsSinceEpoch}';
                medicineId = await db.into(db.medicines).insert(
                      MedicinesCompanion.insert(
                        nameAr: item.medicineName,
                        barcode: sku,
                        sku: sku,
                        sellingPrice: item.sellingPrice,
                        purchasePrice: item.purchasePrice,
                      ),
                    );
              }
            }

            final batchId = await db.into(db.batches).insert(
                  BatchesCompanion.insert(
                    medicineId: medicineId,
                    batchNumber: drift.Value(item.batchNumber),
                    expiryDate: drift.Value(item.expiryDate),
                    quantity: item.quantity,
                    purchasePrice: item.purchasePrice,
                    receivedAt: drift.Value(invoicePayload.invoiceDate),
                  ),
                );

            await db.into(db.purchaseItems).insert(
                  PurchaseItemsCompanion.insert(
                    purchaseId: purchaseId,
                    medicineId: medicineId,
                    batchId: batchId,
                    quantity: item.quantity,
                    unitCost: item.purchasePrice,
                    subtotal: item.purchasePrice * item.quantity,
                    total: drift.Value(
                        (item.purchasePrice * item.quantity) - item.discount),
                  ),
                );
          }

          // ترحيل قيد أونكس المحاسبي المتكامل لفاتورة الشراء عن بعد
          try {
            final glRepo = sl<GeneralLedgerRepository>();
            await glRepo.seedDefaultAccountsIfEmpty();
            final invAccId = await glRepo.getAccountIdByCode('1102');
            final cashAccId = await glRepo.getAccountIdByCode('1101');
            final apAccId = await glRepo.getAccountIdByCode('2101-$supplierId') ??
                await glRepo.getAccountIdByCode('2101');

            if (invAccId != null && cashAccId != null && apAccId != null) {
              final lines = <JournalEntryLineEntity>[
                JournalEntryLineEntity(
                  id: 0,
                  journalEntryId: 0,
                  accountId: invAccId,
                  accountName: 'المخزون',
                  debit: invoicePayload.totalAmount,
                  credit: 0,
                  description: 'مشتريات عن بعد #${invoicePayload.invoiceNumber}',
                ),
              ];
              if (effectivePaid > 0) {
                lines.add(JournalEntryLineEntity(
                  id: 0,
                  journalEntryId: 0,
                  accountId: cashAccId,
                  accountName: 'صندوق المعرض',
                  debit: 0,
                  credit: effectivePaid,
                  description: 'دفعة نقدية مشتريات #${invoicePayload.invoiceNumber}',
                ));
              }
              final remDebt = invoicePayload.totalAmount - effectivePaid;
              if (remDebt > 0.01) {
                lines.add(JournalEntryLineEntity(
                  id: 0,
                  journalEntryId: 0,
                  accountId: apAccId,
                  accountName: 'الموردين',
                  debit: 0,
                  credit: remDebt,
                  description: 'آجل مشتريات #${invoicePayload.invoiceNumber}',
                ));
              }
              await glRepo.postJournalEntry(
                referenceNumber: 'JE-${invoicePayload.invoiceNumber}',
                date: DateTime.now(),
                description: 'فاتورة مشتريات عن بعد #${invoicePayload.invoiceNumber}',
                source: 'Purchases',
                sourceId: purchaseId,
                createdBy: 1,
                lines: lines,
              );
            }
          } catch (e) {
            debugPrint('Remote purchase GL post note: $e');
          }

          resultMessage =
              'تم تسجيل فاتورة الشراء رقم ${invoicePayload.invoiceNumber} وترحيل القيد المحاسبي بنجاح برقم #$purchaseId';
          unawaited(CloudSyncService.triggerFullSync(reason: 'remote_purchase'));

          _logAudit(
            pharmacyId: cmd.pharmacyId,
            actionType: 'purchase_recorded',
            title: 'فاتورة شراء عن بعد',
            description:
                'أدخل المدير فاتورة شراء ${invoicePayload.invoiceNumber} بقيمة ${invoicePayload.totalAmount} ر.ي من ${invoicePayload.supplierName}',
          );

          OwnerFloatingNotification.show(
            title: 'فاتورة شراء جديدة من المدير 📦',
            message:
                'أدخل المدير فاتورة شراء [${invoicePayload.invoiceNumber}] بقيمة ${invoicePayload.totalAmount.toStringAsFixed(0)} ر.ي.',
            icon: Icons.receipt_long_rounded,
            color: const Color(0xFFEAB308),
          );
          break;

        case 'reconcile_stock':
          final medId = (cmd.payload['medicine_id'] as num?)?.toInt() ?? 0;
          final actualPills = (cmd.payload['actual_quantity'] as num?)?.toDouble() ?? 0.0;
          final medName = cmd.payload['medicine_name']?.toString() ?? 'صنف #$medId';
          final note = cmd.payload['note']?.toString() ?? 'جرد فعلي من تطبيق المدير';

          if (medId > 0) {
            final medBatches = await (db.select(db.batches)
                  ..where((b) => b.medicineId.equals(medId)))
                .get();
            final sysQty = medBatches.fold<int>(0, (s, b) => s + b.quantity).toDouble();

            await sl<InventoryRepository>().reconcileStock(
              medicineId: medId,
              actualQuantity: actualPills,
              systemQuantity: sysQty,
              note: note,
              userId: 1,
            );
            resultMessage = 'تم اعتماد الجرد الفعلي للصنف $medName بنجاح';
            unawaited(CloudSyncService.triggerFullSync(reason: 'remote_reconcile'));

            OwnerFloatingNotification.show(
              title: 'تسوية جردية من المدير 📋',
              message: 'اعتمد المدير الجرد الفعلي للصنف [$medName].',
              icon: Icons.fact_check_rounded,
              color: const Color(0xFF0D9488),
            );
          }
          break;

        case 'start_screen_stream':
          final quality = cmd.payload['quality']?.toString();
          if (quality != null && quality.isNotEmpty) _qualityMode = quality;
          if (cmd.payload['whole_screen'] != null) {
            _wholeScreenMode = cmd.payload['whole_screen'] == true;
          }
          startScreenLiveStream();
          resultMessage = 'تم بدء بث شاشة النظام المباشر';
          break;

        case 'stop_screen_stream':
          stopScreenLiveStream();
          resultMessage = 'تم إيقاف بث شاشة النظام';
          break;

        case 'start_camera_stream':
          final quality = cmd.payload['quality']?.toString();
          if (quality != null && quality.isNotEmpty) _qualityMode = quality;
          startCameraLiveStream();
          resultMessage = 'تم بدء بث كاميرا اللابتوب المباشرة';
          break;

        case 'stop_camera_stream':
          stopCameraLiveStream();
          resultMessage = 'تم إيقاف بث كاميرا اللابتوب';
          break;

        case 'force_sync':
          await CloudSyncService.triggerFullSync(reason: 'remote_request');
          resultMessage = 'تمت مزامنة كافة الجداول بنجاح';
          break;

        case 'zero_cash_drawer':
          final reason = cmd.payload['reason']?.toString().trim();
          final zeroRes = await ShiftManagerService.zeroCashDrawer(
            actingUserId: 1,
            actingUserName: 'المدير العام (تطبيق الهاتف)',
            actingRole: AppRole.owner,
            verifiedRemoteOwner: true,
            reason: (reason != null && reason.isNotEmpty)
                ? reason
                : 'تصفير الدرج وتوريد النقدية للخزنة (بأمر المدير عبر الهاتف)',
          );
          resultMessage = zeroRes.previousBalance.abs() < 0.01
              ? 'درج الصيدلية مصفّر بالفعل (0 ر.ي)'
              : 'تم تصفير درج الصيدلية بنجاح وتوريد ${zeroRes.withdrawnAmount.toStringAsFixed(0)} ر.ي إلى الخزنة (الرصيد الآن: 0 ر.ي)';
          unawaited(
              CloudSyncService.triggerFullSync(reason: 'remote_zero_cash_drawer'));
          _logAudit(
            pharmacyId: cmd.pharmacyId,
            actionType: 'cash_drawer_zeroed',
            title: 'تصفير درج الصيدلية عن بعد',
            description: resultMessage,
          );
          OwnerFloatingNotification.show(
            title: 'تصفير درج الصيدلية 💼',
            message: resultMessage,
            icon: Icons.cleaning_services_rounded,
            color: const Color(0xFF0D9488),
          );
          break;

        case 'fetch_erp_executive_summary':
          final db = sl<AppDatabase>();
          final fySvc = FiscalYearClosingService(db, GeneralLedgerRepositoryImpl(db));
          final openYear = await fySvc.ensureCurrentOpenYear();
          final allYears = await fySvc.listFiscalYears();
          final fyPreview = await fySvc.previewClosing(yearCode: openYear.yearCode);

          final chqRows = await db.customSelect(
            'SELECT cheque_type, status, COUNT(*) AS cnt, COALESCE(SUM(amount), 0) AS tot '
            'FROM cheques GROUP BY cheque_type, status;',
          ).get();
          int pendingInChq = 0, pendingOutChq = 0, clearedChq = 0;
          double pendingInAmt = 0.0, pendingOutAmt = 0.0, clearedAmt = 0.0;
          for (final r in chqRows) {
            final t = (r.data['cheque_type'] ?? '').toString();
            final st = (r.data['status'] ?? '').toString();
            final cnt = (r.data['cnt'] as num?)?.toInt() ?? 0;
            final tot = (r.data['tot'] as num?)?.toDouble() ?? 0.0;
            if (st == 'cleared') {
              clearedChq += cnt;
              clearedAmt += tot;
            } else if (st == 'pending') {
              if (t == 'incoming') {
                pendingInChq += cnt;
                pendingInAmt += tot;
              } else {
                pendingOutChq += cnt;
                pendingOutAmt += tot;
              }
            }
          }

          final qRows = await db.customSelect(
            'SELECT status, COUNT(*) AS cnt, COALESCE(SUM(total_amount), 0) AS tot '
            'FROM quotations GROUP BY status;',
          ).get();
          int openQuotes = 0, convertedQuotes = 0;
          double openQuotesAmt = 0.0, convertedQuotesAmt = 0.0;
          for (final r in qRows) {
            final st = (r.data['status'] ?? '').toString();
            final cnt = (r.data['cnt'] as num?)?.toInt() ?? 0;
            final tot = (r.data['tot'] as num?)?.toDouble() ?? 0.0;
            if (st == 'converted') {
              convertedQuotes += cnt;
              convertedQuotesAmt += tot;
            } else {
              openQuotes += cnt;
              openQuotesAmt += tot;
            }
          }

          final localBackups = await BackupService().listBackups(includeMetrics: false);
          final hasPendingBackup = await BackupOfflineQueueService.hasPendingUpload();

          resultMessage = jsonEncode({
            'generated_at': DateTime.now().toIso8601String(),
            'fiscal_year': {
              'open_year_code': openYear.yearCode,
              'open_year_label': openYear.label,
              'closed_years_count': allYears.where((y) => y.isClosed).length,
              'net_sales': fyPreview.incomeStatement.netSales,
              'net_profit': fyPreview.incomeStatement.netProfit,
              'operating_expenses': fyPreview.incomeStatement.operatingExpenses,
              'shift_shortages_total': fyPreview.shiftShortagesTotal,
              'expired_batches_count': fyPreview.expiredBatchesCount,
              'expired_inventory_value': fyPreview.expiredInventoryValue,
              'healthy_inventory_value': fyPreview.healthyInventoryCostValue,
              'cash_and_wallets': fyPreview.totalCashAndWallets,
              'customer_receivables': fyPreview.balanceSheet.customerReceivables,
              'supplier_payables': fyPreview.balanceSheet.supplierPayables,
              'owner_capital_before': fyPreview.ownerCapitalBefore,
              'owner_capital_after': fyPreview.ownerCapitalAfter,
            },
            'cheques': {
              'pending_incoming_count': pendingInChq,
              'pending_incoming_amount': pendingInAmt,
              'pending_outgoing_count': pendingOutChq,
              'pending_outgoing_amount': pendingOutAmt,
              'cleared_count': clearedChq,
              'cleared_amount': clearedAmt,
            },
            'quotations': {
              'open_count': openQuotes,
              'open_amount': openQuotesAmt,
              'converted_count': convertedQuotes,
              'converted_amount': convertedQuotesAmt,
            },
            'backups': {
              'local_hidden_count': localBackups.length,
              'local_rolling_limit': 14,
              'cloud_rolling_days': SupabaseCloudBackupService.rollingCloudKeepCount,
              'has_pending_cloud_upload': hasPendingBackup,
              'latest_local_file': localBackups.isNotEmpty ? localBackups.first.fileName : '',
            },
          });
          break;
      }
    } catch (e) {
      status = 'failed';
      resultMessage = 'خطأ أثناء التنفيذ: $e';
    }

    final finalStatus =
        (status == 'completed' || status == 'executed') ? 'executed' : 'failed';
    try {
      final patchBody = {
        'status': finalStatus,
        'result_message': resultMessage,
        'executed_at': DateTime.now().toIso8601String(),
      };
      var pRes = await http.patch(
        Uri.parse('$supabaseUrl/rest/v1/remote_commands?id=eq.${cmd.id}'),
        headers: _headers(apiKey),
        body: jsonEncode(patchBody),
      );
      if (pRes.statusCode >= 400) {
        await http.patch(
          Uri.parse('$supabaseUrl/rest/v1/remote_commands?id=eq.${cmd.id}'),
          headers: _headers(apiKey),
          body: jsonEncode({
            'status': finalStatus,
            'error_message': resultMessage,
            'executed_at': DateTime.now().toIso8601String(),
          }),
        );
      }
    } catch (e) {
      debugPrint('Unable to acknowledge remote command ${cmd.id}: $e');
    }
  }

  static void _handleIncomingMessage(ChatMessage msg) {
    final list = List<ChatMessage>.from(chatMessagesNotifier.value)..add(msg);
    chatMessagesNotifier.value = list;
    OwnerFloatingNotification.incrementUnreadChat();

    OwnerFloatingNotification.show(
      title: 'رسالة من المدير العام 💬',
      message: msg.text.isNotEmpty
          ? msg.text
          : (msg.audioBase64 != null ? '🎙️ رسالة صوتية' : '📷 صورة مرفقة'),
      icon: Icons.chat_bubble_rounded,
      color: const Color(0xFF0D9488),
    );
  }

  static Future<void> _markMessageRead(
      String id, String supabaseUrl, String apiKey) async {
    try {
      await http.patch(
        Uri.parse('$supabaseUrl/rest/v1/owner_chat_messages?id=eq.$id'),
        headers: _headers(apiKey),
        body: jsonEncode({
          'read_at': DateTime.now().toIso8601String(),
          'is_read': true,
        }),
      );
    } catch (_) {}
  }

  static Future<List<ChatMessage>> fetchChatMessages() async {
    try {
      final tenantConfig = await LicenseService.getTenantConfig();
      _activeLicenseKey = tenantConfig.licenseKey;
      final supabaseUrl = await CloudSyncService.getSupabaseUrl();
      final apiKey = await CloudSyncService.getSupabaseAnonKey();
      final pharmacyId = _resolveIntId(tenantConfig.pharmacyId, 2);
      final branchId = _resolveIntId(tenantConfig.branchId, 2);

      final url =
          '$supabaseUrl/rest/v1/owner_chat_messages?pharmacy_id=eq.$pharmacyId&or=(branch_id.eq.$branchId,branch_id.is.null)&order=created_at.asc&limit=100';
      final res = await http
          .get(Uri.parse(url), headers: _headers(apiKey))
          .timeout(SupabaseConfig.requestTimeout);

      if (res.statusCode >= 200 && res.statusCode < 300) {
        final data = jsonDecode(res.body);
        if (data is List) {
          final list = data.map((j) => ChatMessage.fromJson(j)).toList();
          chatMessagesNotifier.value = list;
          return list;
        }
      }
    } catch (e) {
      debugPrint('[Chat] fetchChatMessages error: $e');
    }
    return chatMessagesNotifier.value;
  }

  static Future<bool> sendChatMessage({
    required String text,
    String? audioBase64,
    String? imageBase64,
    String? targetBranchId,
  }) async {
    lastChatError = null;
    try {
      final tenantConfig = await LicenseService.getTenantConfig();
      _activeLicenseKey = tenantConfig.licenseKey;
      final supabaseUrl = await CloudSyncService.getSupabaseUrl();
      final apiKey = await CloudSyncService.getSupabaseAnonKey();
      final pharmacyId = _resolveIntId(tenantConfig.pharmacyId, 2);
      final branchId =
          _resolveIntId(targetBranchId ?? tenantConfig.branchId, 2);

      final msg = ChatMessage(
        id: _generateUuidV4(),
        pharmacyId: pharmacyId,
        branchId: branchId.toString(),
        deviceId: tenantConfig.deviceId.isNotEmpty
            ? tenantConfig.deviceId
            : 'server-1',
        senderName: 'الصيدلي / الكاشير',
        senderRole: 'cashier',
        text: text,
        audioBase64: audioBase64,
        imageBase64: imageBase64,
        createdAt: DateTime.now(),
      );

      final payload = {
        'id': msg.id,
        'pharmacy_id': pharmacyId,
        'branch_id': branchId,
        'sender_type': 'cashier',
        'sender_name': 'الصيدلي / الكاشير',
        'sender_role': 'cashier',
        'message_text': text,
        'text': text,
        'device_id': tenantConfig.deviceId.isNotEmpty
            ? tenantConfig.deviceId
            : 'server-1',
        if (imageBase64 != null || audioBase64 != null)
          'attachment_url': (imageBase64 ?? audioBase64),
        'created_at': msg.createdAt.toIso8601String(),
      };

      for (int attempt = 1; attempt <= 3; attempt++) {
        try {
          final res = await http
              .post(
                Uri.parse('$supabaseUrl/rest/v1/owner_chat_messages'),
                headers: _headers(apiKey),
                body: jsonEncode(payload),
              )
              .timeout(SupabaseConfig.requestTimeout);

          if (res.statusCode >= 200 && res.statusCode < 300) {
            final list = List<ChatMessage>.from(chatMessagesNotifier.value)
              ..add(msg);
            chatMessagesNotifier.value = list;
            lastChatError = null;
            return true;
          } else {
            lastChatError = 'HTTP ${res.statusCode}: ${res.body}';
            if (res.statusCode >= 400 && res.statusCode < 500) break;
          }
        } catch (e) {
          lastChatError = '$e';
          if (attempt < 3) {
            await Future.delayed(Duration(milliseconds: 500 * attempt));
          }
        }
      }
    } catch (e) {
      lastChatError = '$e';
    }
    return false;
  }

  /// الاتصال بقناة WebSocket المعزولة لكل صيدلية وفرع للبث الحي والأوامر الفورية
  static Future<void> _ensureRealtimeWsConnected(
      String supabaseUrl, String apiKey, int pharmacyId, int branchId) async {
    final targetTopic = 'realtime:stream_${pharmacyId}_$branchId';
    if (_realtimeWs != null &&
        _realtimeWs!.readyState == WebSocket.open &&
        _joinedTopic == targetTopic) {
      return;
    }
    if (_isConnectingWs) return;
    _isConnectingWs = true;

    try {
      final wsBase = supabaseUrl.replaceFirst(RegExp(r'^http'), 'ws');
      final wsUrl = '$wsBase/realtime/v1/websocket?apikey=$apiKey&vsn=1.0.0';
      try {
        _realtimeWs?.close();
      } catch (_) {}

      _realtimeWs = await WebSocket.connect(
        wsUrl,
        headers: {
          'apikey': apiKey,
          'Authorization': 'Bearer $apiKey',
        },
      ).timeout(const Duration(seconds: 5));

      _joinedTopic = targetTopic;

      _wsHeartbeatTimer?.cancel();
      _wsHeartbeatTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (_realtimeWs != null && _realtimeWs!.readyState == WebSocket.open) {
          try {
            _realtimeWs!.add(jsonEncode({
              'topic': 'phoenix',
              'event': 'heartbeat',
              'payload': {},
              'ref': '${_wsRef++}',
            }));
          } catch (_) {}
        }
      });

      // الانضمام لقناة الصيدلية والفرع المعزولة
      _realtimeWs!.add(jsonEncode({
        'topic': targetTopic,
        'event': 'phx_join',
        'payload': {
          'config': {
            'broadcast': {'self': false, 'ack': false}
          }
        },
        'ref': '${_wsRef++}',
      }));

      _realtimeWs!.listen(
        (rawMessage) => _handleRealtimeSocketMessage(rawMessage),
        onError: (err) {
          debugPrint('[StreamWS] Socket error: $err');
          _realtimeWs = null;
          _joinedTopic = null;
        },
        onDone: () {
          _realtimeWs = null;
          _joinedTopic = null;
        },
      );
      isConnectedNotifier.value = true;
    } catch (e) {
      debugPrint('[StreamWS] WebSocket connect note: $e');
      _realtimeWs = null;
      _joinedTopic = null;
    } finally {
      _isConnectingWs = false;
    }
  }

  /// استقبال إشارات التحكم اللحظية بالبث من المدير في أقل من 100ms
  static void _handleRealtimeSocketMessage(dynamic rawMessage) {
    try {
      if (rawMessage is! String) return;
      final data = jsonDecode(rawMessage);
      if (data is! Map || data['event'] != 'broadcast') return;
      final payload = data['payload'];
      if (payload is! Map) return;
      final ev = payload['event']?.toString();
      final inner = payload['payload'];
      if (inner is! Map) return;

      if (ev == 'stream_control') {
        final action = inner['action']?.toString() ?? '';
        final channel = inner['channel']?.toString() ?? 'screen';
        final quality = inner['quality']?.toString();
        if (quality != null && quality.isNotEmpty) {
          _qualityMode = quality;
        }
        if (inner['whole_screen'] != null) {
          _wholeScreenMode = inner['whole_screen'] == true;
        }

        if (action == 'start' || action == 'keepalive') {
          if (channel == 'camera') {
            _lastCameraKeepalive = DateTime.now();
            if (!isCameraStreamingActive) startCameraLiveStream();
          } else {
            _lastScreenKeepalive = DateTime.now();
            if (!isScreenStreamingActive) startScreenLiveStream();
          }
        } else if (action == 'stop') {
          if (channel == 'camera') {
            stopCameraLiveStream();
          } else if (channel == 'screen') {
            stopScreenLiveStream();
          } else if (channel == 'all') {
            stopScreenLiveStream();
            stopCameraLiveStream();
          }
        }
      } else if (ev == 'poll_now') {
        unawaited(_pollRelay());
      }
    } catch (_) {}
  }

  static void _broadcastEvent(String eventName, Map<String, dynamic> data) {
    if (_realtimeWs == null ||
        _realtimeWs!.readyState != WebSocket.open ||
        _joinedTopic == null) {
      return;
    }
    try {
      _realtimeWs!.add(jsonEncode({
        'topic': _joinedTopic,
        'event': 'broadcast',
        'payload': {
          'type': 'broadcast',
          'event': eventName,
          'payload': data,
        },
        'ref': '${_wsRef++}',
      }));
    } catch (_) {}
  }

  static _StreamQualityProfile _currentProfile() {
    switch (_qualityMode) {
      case 'low':
        return _autoProfiles[0];
      case 'medium':
        return _autoProfiles[1];
      case 'high':
        return _autoProfiles[2];
      default:
        return _autoProfiles[_autoTier.clamp(0, 2)];
    }
  }

  /// بدء بث شاشة النظام المباشر (تفاعلي مع سرعة الشبكة)
  static void startScreenLiveStream() {
    _lastScreenKeepalive = DateTime.now();
    if (isScreenStreamingActive) return;
    isScreenStreamingActive = true;
    _scheduleNextScreenFrame(immediate: true);
    debugPrint('[LiveStream] Screen live video stream started');
  }

  static void _scheduleNextScreenFrame({bool immediate = false}) {
    _screenStreamTimer?.cancel();
    if (!isScreenStreamingActive) return;
    final profile = _currentProfile();
    if (immediate) {
      unawaited(_captureAndBroadcastFrame('screen').then((_) {
        if (isScreenStreamingActive) _scheduleNextScreenFrame();
      }));
      return;
    }
    _screenStreamTimer =
        Timer(Duration(milliseconds: profile.minIntervalMs), () async {
      if (!isScreenStreamingActive) return;
      await _captureAndBroadcastFrame('screen');
      if (isScreenStreamingActive) _scheduleNextScreenFrame();
    });
  }

  static void stopScreenLiveStream() {
    isScreenStreamingActive = false;
    _screenStreamTimer?.cancel();
    _screenStreamTimer = null;
    _isScreenFrameInProgress = false;
    _lastScreenKeepalive = null;
    debugPrint('[LiveStream] Screen live video stream stopped');
  }

  /// بدء بث كاميرا اللابتوب المباشر في الذاكرة عبر Windows Media Foundation (بدون أي ملفات صور)
  static void startCameraLiveStream() async {
    _lastCameraKeepalive = DateTime.now();
    if (isCameraStreamingActive) return;
    isCameraStreamingActive = true;

    if (Platform.isWindows) {
      try {
        final res = await _mediaChannel.invokeMethod('startCamera', {
          'deviceIndex': 0,
          'width': 640,
          'height': 360,
        });
        _cameraHardwareReady = (res is Map && res['started'] == true);
        if (!_cameraHardwareReady) {
          _broadcastEvent('stream_status', {
            'channel': 'camera',
            'available': false,
            'message': res is Map ? (res['error'] ?? 'لا توجد كاميرا متصلة') : 'تعذر فتح الكاميرا',
          });
        }
      } catch (e) {
        _cameraHardwareReady = false;
        debugPrint('[LiveStream] Native camera start error: $e');
      }
    }

    _scheduleNextCameraFrame(immediate: true);
    debugPrint('[LiveStream] Native Camera live stream active (in-memory)');
  }

  static void _scheduleNextCameraFrame({bool immediate = false}) {
    _cameraStreamTimer?.cancel();
    if (!isCameraStreamingActive) return;
    final profile = _currentProfile();
    if (immediate) {
      unawaited(_captureAndBroadcastFrame('camera').then((_) {
        if (isCameraStreamingActive) _scheduleNextCameraFrame();
      }));
      return;
    }
    _cameraStreamTimer =
        Timer(Duration(milliseconds: profile.minIntervalMs), () async {
      if (!isCameraStreamingActive) return;
      await _captureAndBroadcastFrame('camera');
      if (isCameraStreamingActive) _scheduleNextCameraFrame();
    });
  }

  static void stopCameraLiveStream() {
    isCameraStreamingActive = false;
    _cameraStreamTimer?.cancel();
    _cameraStreamTimer = null;
    _isCameraFrameInProgress = false;
    _cameraHardwareReady = false;
    _lastCameraKeepalive = null;
    if (Platform.isWindows) {
      unawaited(_mediaChannel.invokeMethod('stopCamera').catchError((_) {}));
    }
    debugPrint('[LiveStream] Camera live video stream stopped');
  }

  /// التقاط إطار JPEG خفيف في الذاكرة وبثه عبر WebSocket فقط (مع إسناد احتياطي متباعد)
  static Future<void> _captureAndBroadcastFrame(String channel) async {
    if (channel == 'screen') {
      if (_isScreenFrameInProgress) return;
      _isScreenFrameInProgress = true;
    } else {
      if (_isCameraFrameInProgress) return;
      _isCameraFrameInProgress = true;
    }

    final sw = Stopwatch()..start();
    try {
      final tenantConfig = await LicenseService.getTenantConfig();
      _activeLicenseKey = tenantConfig.licenseKey;
      final supabaseUrl = await CloudSyncService.getSupabaseUrl();
      final apiKey = await CloudSyncService.getSupabaseAnonKey();
      final pharmacyId = _resolveIntId(tenantConfig.pharmacyId, 2);
      final branchId = _resolveIntId(tenantConfig.branchId, 2);

      await _ensureRealtimeWsConnected(supabaseUrl, apiKey, pharmacyId, branchId);
      final profile = _currentProfile();

      Uint8List? frameBytes;
      if (channel == 'screen') {
        if (Platform.isWindows) {
          try {
            frameBytes = await _mediaChannel.invokeMethod<Uint8List>(
              'captureScreenFrame',
              {
                'maxWidth': profile.maxWidth,
                'quality': profile.quality,
                'wholeScreen': _wholeScreenMode,
              },
            );
          } catch (_) {}
        }
        if (frameBytes == null || frameBytes.isEmpty) {
          frameBytes = await ScreenshotService.captureFrameBytes(pixelRatio: 0.25);
        }
      } else {
        if (Platform.isWindows) {
          try {
            frameBytes = await _mediaChannel.invokeMethod<Uint8List>(
              'captureCameraFrame',
              {
                'maxWidth': profile.maxWidth,
                'quality': profile.quality,
              },
            );
          } catch (_) {}
        }
      }

      if (frameBytes == null || frameBytes.isEmpty) {
        return;
      }

      final frameBase64 = base64Encode(frameBytes);
      final now = DateTime.now();
      final approxFps = (1000 / profile.minIntervalMs).round().clamp(1, 30);

      // 1. البث الحي المباشر عبر WebSocket (بدون أي كتابة على قاعدة البيانات)
      final wsOpen =
          _realtimeWs != null && _realtimeWs!.readyState == WebSocket.open;
      if (wsOpen) {
        _broadcastEvent('frame_chunk', {
          'channel': channel,
          'stream_type': channel,
          'branch_id': branchId.toString(),
          'pharmacy_id': pharmacyId,
          'frame': frameBase64,
          'mime': 'image/jpeg',
          'bytes': frameBytes.length,
          'quality': profile.label,
          'fps': approxFps,
          'timestamp': now.toIso8601String(),
        });
      }

      // 2. تحديث Keyframe في DB فقط إذا تعطل السوكت أو كل 3.5 ثوانٍ للطوارئ على أضعف نت
      final lastKeyframe = (channel == 'screen')
          ? _lastScreenKeyframeTime
          : _lastCameraKeyframeTime;
      final dbIntervalMs = wsOpen ? 3500 : 1200;
      if (lastKeyframe == null ||
          now.difference(lastKeyframe).inMilliseconds >= dbIntervalMs) {
        if (channel == 'screen') {
          _lastScreenKeyframeTime = now;
        } else {
          _lastCameraKeyframeTime = now;
        }

        final channelCode = channel == 'screen' ? '01' : '02';
        final deterministicId =
            '00000000-0000-4000-8000-${pharmacyId.toString().padLeft(6, '0')}$channelCode${branchId.toString().padLeft(4, '0')}';

        final framePayload = {
          'id': deterministicId,
          'pharmacy_id': pharmacyId,
          'branch_id': branchId,
          'stream_type': channel,
          'channel': channel,
          'frame_data': frameBase64,
          'frame_base64': frameBase64,
          'fps': approxFps,
          'device_id': 'dev-main',
          'created_at': now.toIso8601String(),
          'timestamp': now.toIso8601String(),
        };

        unawaited(http
            .post(
              Uri.parse('$supabaseUrl/rest/v1/cloud_stream_frames'),
              headers: {
                ..._headers(apiKey),
                'Prefer': 'resolution=merge-duplicates',
              },
              body: jsonEncode(framePayload),
            )
            .timeout(const Duration(seconds: 4))
            .catchError((_) => http.Response('', 500)));
      }

      // تكيف تلقائي حسب وقت المعالجة والإرسال وحجم الإطار
      sw.stop();
      if (_qualityMode == 'auto') {
        if (sw.elapsedMilliseconds > 450 || !wsOpen) {
          if (_autoTier > 0) _autoTier--;
        } else if (sw.elapsedMilliseconds < 120 && frameBytes.length < 35000) {
          if (_autoTier < 2) _autoTier++;
        }
      }
    } catch (e) {
      debugPrint('Error in _captureAndBroadcastFrame ($channel): $e');
    } finally {
      if (channel == 'screen') {
        _isScreenFrameInProgress = false;
      } else {
        _isCameraFrameInProgress = false;
      }
    }
  }

  static void _logAudit({
    required int pharmacyId,
    required String actionType,
    required String title,
    required String description,
  }) {
    final action = OwnerAuditAction(
      id: 'act-${DateTime.now().millisecondsSinceEpoch}',
      pharmacyId: pharmacyId,
      actionType: actionType,
      title: title,
      description: description,
      performedBy: 'المدير العام (عن بعد)',
      createdAt: DateTime.now(),
    );
    final list = List<OwnerAuditAction>.from(auditLogsNotifier.value)
      ..insert(0, action);
    auditLogsNotifier.value = list;
  }
}
