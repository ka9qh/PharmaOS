// الوكيل الذكي متعدد الخطوات للصيدلية (PharmaOS Autonomous AI Agent Orchestrator)
// يعمل كمساعد بشري منفّذ بدقة عالية وفق خطوات واضحة:
// 1. يستقبل صورة أو عدة صور (فواتير مشتريات مطبوعة أو بخط اليد، كشوفات حساب، ديون قديمة).
// 2. يحلل كل صورة، يصنفها، يطابق الموردين والعملاء والأدوية مع قاعدة البيانات، ويطبق ذاكرته التطويرية.
// 3. يكتشف النواقص تلقائياً ويسأل المدير بوضوح (لا يخمن ولا ينفّذ ببيانات ناقصة).
// 4. يعرض خطة تنفيذ كاملة قابلة للتعديل بالدردشة التفاعلية قبل أي حفظ.
// 5. قفل أمني صارم: التنفيذ للمدير فقط (Admin/Owner Only) ولا يتم أبداً إلا بعد موافقة المدير الصريحة.
// 6. ينفّذ المهام خطوة بخطوة في SQLite (مخزون + دفعات + بونص + حسابات الموردين/العملاء + أرشفة الصور + audit_log + AppRefreshBus).

import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' as drift;
import 'package:intl/intl.dart';

import '../../../core/database/app_database.dart';
import '../../../core/security/role_guard.dart';
import '../../../core/services/app_refresh_bus.dart';
import '../../../core/services/gemini_online_ai_service.dart';
import '../../../core/utils/smart_pricing_engine.dart';
import '../../ai_scanner/data/ai_document_enhancer_service.dart';
import '../../ai_scanner/data/ai_document_scanner_service.dart';
import '../../customers/domain/repositories/customers_repository.dart';
import '../../invoices/data/services/admin_invoice_editor_service.dart';
import '../../medicines/domain/repositories/medicines_repository.dart';
import '../../opening_balances/data/opening_balances_repository.dart';
import '../../purchases/domain/entities/purchases_entity.dart';
import '../../purchases/domain/repositories/purchases_repository.dart';
import '../../suppliers/domain/repositories/suppliers_repository.dart';

/// ذاكرة التطوير الذاتي للوكيل (تحفظ تفضيلات المدير ومطابقات أسماء الموردين عبر الجلسات)
class AgentLearningMemory {
  final double preferredMarginPct;
  final double preferredRoundingStep;
  final bool defaultPayCash;
  final Map<String, String> supplierAliases; // rawExtractedName -> canonicalSupplierName
  final List<String> learnedRules;

  const AgentLearningMemory({
    this.preferredMarginPct = 20.0,
    this.preferredRoundingStep = 0.0,
    this.defaultPayCash = false,
    this.supplierAliases = const {},
    this.learnedRules = const [],
  });

  Map<String, dynamic> toJson() => {
        'preferredMarginPct': preferredMarginPct,
        'preferredRoundingStep': preferredRoundingStep,
        'defaultPayCash': defaultPayCash,
        'supplierAliases': supplierAliases,
        'learnedRules': learnedRules,
      };

  factory AgentLearningMemory.fromJson(Map<String, dynamic> json) {
    final rawAliases = json['supplierAliases'];
    final aliases = <String, String>{};
    if (rawAliases is Map) {
      rawAliases.forEach((k, v) {
        if (k != null && v != null) aliases[k.toString()] = v.toString();
      });
    }
    return AgentLearningMemory(
      preferredMarginPct: (json['preferredMarginPct'] as num?)?.toDouble() ?? 20.0,
      preferredRoundingStep: (json['preferredRoundingStep'] as num?)?.toDouble() ?? 0.0,
      defaultPayCash: json['defaultPayCash'] == true,
      supplierAliases: aliases,
      learnedRules: (json['learnedRules'] as List? ?? []).map((e) => e.toString()).toList(),
    );
  }

  AgentLearningMemory copyWith({
    double? preferredMarginPct,
    double? preferredRoundingStep,
    bool? defaultPayCash,
    Map<String, String>? supplierAliases,
    List<String>? learnedRules,
  }) {
    return AgentLearningMemory(
      preferredMarginPct: preferredMarginPct ?? this.preferredMarginPct,
      preferredRoundingStep: preferredRoundingStep ?? this.preferredRoundingStep,
      defaultPayCash: defaultPayCash ?? this.defaultPayCash,
      supplierAliases: supplierAliases ?? this.supplierAliases,
      learnedRules: learnedRules ?? this.learnedRules,
    );
  }
}

class AgentDocumentTask {
  final int index; // 1..N
  final File? imageFile;
  final String fileName;
  String taskType; // 'purchase_invoice' | 'supplier_statement' | 'supplier_debt' | 'customer_debt'
  String partyName;
  int? matchedPartyId;
  bool isNewParty;
  String invoiceNumber;
  String docDate;
  String currencyCode;
  bool payCash;
  bool importStatementDetailed;
  double manualAmount;
  double reportedFinalBalance;
  String finalBalanceInWords;
  String clarifiedTranscript;
  int rotationDegrees;
  String summary;
  List<AiExtractedPurchaseItem> purchaseItems;
  List<AiExtractedStatementRow> statementRows;
  List<String> missingFields;
  bool enabled;
  String status; // 'pending_review' | 'executing' | 'completed' | 'failed'
  String? resultMessage;

  AgentDocumentTask({
    required this.index,
    this.imageFile,
    required this.fileName,
    required this.taskType,
    required this.partyName,
    this.matchedPartyId,
    this.isNewParty = false,
    this.invoiceNumber = '',
    required this.docDate,
    this.currencyCode = 'YER_OLD',
    this.payCash = false,
    this.importStatementDetailed = true,
    this.manualAmount = 0.0,
    this.reportedFinalBalance = 0.0,
    this.finalBalanceInWords = '',
    this.clarifiedTranscript = '',
    this.rotationDegrees = 0,
    this.summary = '',
    List<AiExtractedPurchaseItem>? purchaseItems,
    List<AiExtractedStatementRow>? statementRows,
    List<String>? missingFields,
    this.enabled = true,
    this.status = 'pending_review',
    this.resultMessage,
  })  : purchaseItems = purchaseItems ?? [],
        statementRows = statementRows ?? [],
        missingFields = missingFields ?? [];

  double get computedTotal {
    if (taskType == 'purchase_invoice') {
      return purchaseItems.fold<double>(0.0, (s, i) => s + i.lineTotal);
    }
    if (taskType == 'supplier_statement' && statementRows.isNotEmpty) {
      final d = statementRows.fold<double>(0.0, (s, r) => s + r.debit);
      final c = statementRows.fold<double>(0.0, (s, r) => s + r.credit);
      return double.parse((d - c).abs().toStringAsFixed(2));
    }
    return manualAmount > 0 ? manualAmount : reportedFinalBalance;
  }

  String get taskTypeLabelAr {
    switch (taskType) {
      case 'purchase_invoice':
        return 'فاتورة مشتريات للمخزون';
      case 'supplier_statement':
        return 'كشف حساب مورد';
      case 'customer_debt':
        return 'دين قديم على عميل';
      default:
        return 'دين قديم لمورد';
    }
  }

  void recomputeMissingFields() {
    final missing = <String>[];
    if (partyName.trim().isEmpty || partyName.trim() == 'مورد' || partyName.trim() == 'غير محدد') {
      missing.add(taskType == 'customer_debt' ? 'اسم العميل غير واضح في الصورة' : 'اسم المورد / الشركة غير واضح في الصورة');
    }
    if (taskType == 'purchase_invoice') {
      if (invoiceNumber.trim().isEmpty) {
        missing.add('رقم فاتورة الشراء غير مقروء أو ناقص');
      }
      if (purchaseItems.isEmpty) {
        missing.add('لم تُستخرج أصناف تفصيلية من الفاتورة');
      }
    } else if (taskType == 'supplier_statement') {
      if (statementRows.isEmpty && computedTotal <= 0) {
        missing.add('لا توجد حركات أو رصيد مستخرج من الكشف');
      } else if (reportedFinalBalance > 0 && (computedTotal - reportedFinalBalance.abs()).abs() > 5.0) {
        missing.add('توجد فروقات حسابية بين مجموع الأسطر ($computedTotal) والرصيد النهائي ($reportedFinalBalance)');
      }
    } else {
      if (computedTotal <= 0) {
        missing.add('المبلغ غير واضح أو يساوي صفراً');
      }
    }
    missingFields = missing;
  }

  AgentDocumentTask copy() => AgentDocumentTask(
        index: index,
        imageFile: imageFile,
        fileName: fileName,
        taskType: taskType,
        partyName: partyName,
        matchedPartyId: matchedPartyId,
        isNewParty: isNewParty,
        invoiceNumber: invoiceNumber,
        docDate: docDate,
        currencyCode: currencyCode,
        payCash: payCash,
        importStatementDetailed: importStatementDetailed,
        manualAmount: manualAmount,
        reportedFinalBalance: reportedFinalBalance,
        finalBalanceInWords: finalBalanceInWords,
        clarifiedTranscript: clarifiedTranscript,
        rotationDegrees: rotationDegrees,
        summary: summary,
        purchaseItems: purchaseItems.map((e) => e.copy()).toList(),
        statementRows: List.of(statementRows),
        missingFields: List.of(missingFields),
        enabled: enabled,
        status: status,
        resultMessage: resultMessage,
      );
}

class AgentExecutionPlan {
  final String planId;
  final DateTime createdAt;
  final List<AgentDocumentTask> tasks;
  final String status; // 'draft_awaiting_approval' | 'executing' | 'completed'
  final List<String> executionLog;

  const AgentExecutionPlan({
    required this.planId,
    required this.createdAt,
    required this.tasks,
    this.status = 'draft_awaiting_approval',
    this.executionLog = const [],
  });

  List<AgentDocumentTask> get enabledTasks => tasks.where((t) => t.enabled).toList();

  bool get hasMissingRequiredData => enabledTasks.any((t) => t.missingFields.isNotEmpty);

  List<String> get questionsForManager {
    final list = <String>[];
    for (final t in enabledTasks) {
      if (t.missingFields.isEmpty) continue;
      list.add('الصورة #${t.index} (${t.fileName}): ${t.missingFields.join(' • ')}');
    }
    return list;
  }

  AgentExecutionPlan copyWith({
    List<AgentDocumentTask>? tasks,
    String? status,
    List<String>? executionLog,
  }) {
    return AgentExecutionPlan(
      planId: planId,
      createdAt: createdAt,
      tasks: tasks ?? this.tasks,
      status: status ?? this.status,
      executionLog: executionLog ?? this.executionLog,
    );
  }
}

class PharmaAgentOrchestrator {
  static const String _memorySettingKey = 'ai_agent_learning_memory_v1';

  final AppDatabase _db;
  final AiDocumentScannerService _scanner;
  final SuppliersRepository _suppliersRepo;
  final CustomersRepository _customersRepo;
  final MedicinesRepository _medicinesRepo;
  final PurchasesRepository _purchasesRepo;
  final OpeningBalancesRepository _openingRepo;

  PharmaAgentOrchestrator({
    required AppDatabase db,
    required AiDocumentScannerService scanner,
    required SuppliersRepository suppliersRepo,
    required CustomersRepository customersRepo,
    required MedicinesRepository medicinesRepo,
    required PurchasesRepository purchasesRepo,
    required OpeningBalancesRepository openingRepo,
  })  : _db = db,
        _scanner = scanner,
        _suppliersRepo = suppliersRepo,
        _customersRepo = customersRepo,
        _medicinesRepo = medicinesRepo,
        _purchasesRepo = purchasesRepo,
        _openingRepo = openingRepo;

  // ==================== ذاكرة التطوير الذاتي (Self-Improving Memory) ====================

  Future<AgentLearningMemory> loadMemory() async {
    try {
      final row = await (_db.select(_db.settings)..where((s) => s.key.equals(_memorySettingKey))).getSingleOrNull();
      if (row != null && row.value.trim().isNotEmpty) {
        return AgentLearningMemory.fromJson(jsonDecode(row.value) as Map<String, dynamic>);
      }
    } catch (_) {}
    final defMargin = await SmartPricingEngine.getDefaultMarginPct();
    return AgentLearningMemory(preferredMarginPct: defMargin);
  }

  Future<void> saveMemory(AgentLearningMemory memory) async {
    final jsonStr = jsonEncode(memory.toJson());
    await _db.customStatement(
      'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      [_memorySettingKey, jsonStr],
    );
  }

  // ==================== المرحلة 1: تحليل وتصنيف الصور المتعددة وإعداد خطة التنفيذ ====================

  Future<AgentExecutionPlan> analyzeDocumentsIntoPlan({
    required List<File> files,
    String? managerNote,
    void Function(String step)? onProgress,
  }) async {
    onProgress?.call('الخطوة 1/3: استرجاع ذاكرة الوكيل وقائمة الموردين والعملاء...');
    final memory = await loadMemory();
    final suppliers = await _suppliersRepo.getAll();
    final customers = await _customersRepo.getAll();
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());

    final tasks = <AgentDocumentTask>[];

    for (int i = 0; i < files.length; i++) {
      final file = files[i];
      final fileName = file.path.split(RegExp(r'[/\\]')).last;
      onProgress?.call('الخطوة 2/3: قراءة وتحليل الصورة ${i + 1} من ${files.length} ($fileName) عبر Gemini Vision...');

      final scan = await _scanner.analyzeImages([file], defaultMarginPct: memory.preferredMarginPct);

      // تطبيق تقريب الأسعار المتعلّم تلقائياً إن وُجد
      final items = scan.purchaseItems.map((e) => e.copy()).toList();
      if (memory.preferredRoundingStep > 0) {
        for (final it in items) {
          it.roundSellingPriceToNearest(memory.preferredRoundingStep);
        }
      }

      // تصنيف المهمة
      String taskType = 'purchase_invoice';
      if (scan.documentType == 'supplier_statement' || scan.statementRows.isNotEmpty) {
        taskType = 'supplier_statement';
      } else if (scan.documentType == 'legacy_debt' && items.isEmpty) {
        taskType = 'supplier_debt';
      }

      // تطبيق ذاكرة مطابقة أسماء الموردين ثم المطابقة مع قاعدة البيانات
      var partyName = scan.partyName.trim();
      if (partyName.isNotEmpty && memory.supplierAliases.containsKey(partyName.toLowerCase())) {
        partyName = memory.supplierAliases[partyName.toLowerCase()]!;
      }

      int? matchedId;
      bool isNewParty = false;
      if (partyName.isNotEmpty) {
        final norm = partyName.toLowerCase();
        if (taskType == 'customer_debt') {
          final cm = customers.where((c) => c.name.toLowerCase().contains(norm) || norm.contains(c.name.toLowerCase())).firstOrNull;
          if (cm != null) {
            matchedId = cm.id;
            partyName = cm.name;
          } else {
            isNewParty = true;
          }
        } else {
          final sm = suppliers.where((s) => s.name.toLowerCase().contains(norm) || norm.contains(s.name.toLowerCase())).firstOrNull;
          if (sm != null) {
            matchedId = sm.id;
            partyName = sm.name;
          } else {
            // تحقق إن كان اسماً لعميل مسجل
            final cm = customers.where((c) => c.name.toLowerCase().contains(norm) || norm.contains(c.name.toLowerCase())).firstOrNull;
            if (cm != null && items.isEmpty && scan.statementRows.isEmpty) {
              taskType = 'customer_debt';
              matchedId = cm.id;
              partyName = cm.name;
            } else {
              isNewParty = true;
            }
          }
        }
      }

      final estAmount = scan.reportedFinalBalance > 0
          ? scan.reportedFinalBalance
          : (items.isNotEmpty ? items.fold<double>(0.0, (s, it) => s + it.lineTotal) : scan.computedNetBalance);

      final task = AgentDocumentTask(
        index: i + 1,
        imageFile: file,
        fileName: fileName,
        taskType: taskType,
        partyName: partyName,
        matchedPartyId: matchedId,
        isNewParty: isNewParty,
        invoiceNumber: scan.invoiceNumber.trim(),
        docDate: scan.docDate.trim().isNotEmpty ? scan.docDate.trim() : todayStr,
        currencyCode: scan.currencyCode,
        payCash: memory.defaultPayCash,
        manualAmount: estAmount,
        reportedFinalBalance: scan.reportedFinalBalance,
        finalBalanceInWords: scan.finalBalanceInWords,
        clarifiedTranscript: scan.clarifiedTranscript,
        rotationDegrees: 0,
        summary: scan.errorMessage != null ? '⚠️ ${scan.errorMessage}' : scan.rawSummary,
        purchaseItems: items,
        statementRows: List.of(scan.statementRows),
      );
      task.recomputeMissingFields();
      tasks.add(task);
    }

    onProgress?.call('الخطوة 3/3: فحص النواقص وبناء خطة التنفيذ الشاملة لمراجعة المدير...');
    return AgentExecutionPlan(
      planId: 'AGT-${DateTime.now().millisecondsSinceEpoch}',
      createdAt: DateTime.now(),
      tasks: tasks,
      status: 'draft_awaiting_approval',
    );
  }

  /// تنسيق جدول Markdown كامل وواضح لكل صفوف المستند (كشف حساب أو فاتورة مشتريات)
  static String formatTaskDetailedMarkdown(AgentDocumentTask t, {bool includeTranscript = false}) {
    final buf = StringBuffer();
    if (t.taskType == 'supplier_statement' && t.statementRows.isNotEmpty) {
      buf.writeln('📋 **جدول حركات كشف الحساب الكامل (${t.statementRows.length} حركة):**');
      buf.writeln('| # | التاريخ | نوع المستند | الرقم | البيان | مدين | دائن |');
      buf.writeln('|---|---|---|---|---|---|---|');
      double sumDebit = 0;
      double sumCredit = 0;
      for (int i = 0; i < t.statementRows.length; i++) {
        final r = t.statementRows[i];
        sumDebit += r.debit;
        sumCredit += r.credit;
        final dStr = r.debit > 0 ? r.debit.toStringAsFixed(0) : '-';
        final cStr = r.credit > 0 ? r.credit.toStringAsFixed(0) : '-';
        final desc = r.description.replaceAll('|', '/').trim();
        final dtype = r.docType.replaceAll('|', '/').trim();
        final dno = r.docNumber.trim().isEmpty ? '-' : r.docNumber.trim();
        buf.writeln('| ${i + 1} | ${r.docDate} | $dtype | $dno | $desc | $dStr | $cStr |');
      }
      final net = (sumDebit - sumCredit).abs();
      buf.writeln('| **المجموع** | - | - | - | **صافي الرصيد: ${net.toStringAsFixed(0)} ${t.currencyCode}** | **${sumDebit.toStringAsFixed(0)}** | **${sumCredit.toStringAsFixed(0)}** |');
      if (t.finalBalanceInWords.trim().isNotEmpty) {
        buf.writeln('✍️ **تفقيد المبلغ بالحروف في الورقة:** ${t.finalBalanceInWords.trim()}');
      }
    } else if (t.taskType == 'purchase_invoice' && t.purchaseItems.isNotEmpty) {
      buf.writeln('📦 **جدول أصناف فاتورة المشتريات (${t.purchaseItems.length} صنف):**');
      buf.writeln('| # | الصنف | الكمية | البونص | التكلفة | البيع | الصلاحية | الإجمالي |');
      buf.writeln('|---|---|---|---|---|---|---|---|');
      for (int i = 0; i < t.purchaseItems.length; i++) {
        final it = t.purchaseItems[i];
        final nm = it.name.replaceAll('|', '/').trim();
        buf.writeln('| ${i + 1} | $nm | ${it.qty} | ${it.bonusQty} | ${it.unitCost.toStringAsFixed(0)} | ${it.packSellingPrice.toStringAsFixed(0)} | ${it.expiryDate.isEmpty ? '-' : it.expiryDate} | ${it.lineTotal.toStringAsFixed(0)} |');
      }
    }
    if (includeTranscript && t.clarifiedTranscript.trim().isNotEmpty) {
      buf.writeln('\n✨ **النص الموضّح الكامل لما داخل الصورة:**');
      buf.writeln(t.clarifiedTranscript.trim());
    }
    return buf.toString().trim();
  }

  /// إعادة قراءة صورة مهمة محددة بـ Gemini 4 Hydrogen (مع خيار تدوير 90°/180°/270°)
  Future<({AgentExecutionPlan updatedPlan, String reply})> reScanTaskImage({
    required AgentExecutionPlan plan,
    required int taskIndex,
    int? rotationDegrees,
    void Function(String step)? onProgress,
  }) async {
    final updatedTasks = plan.tasks.map((t) => t.copy()).toList();
    final idx = updatedTasks.indexWhere((t) => t.index == taskIndex);
    if (idx < 0 || updatedTasks[idx].imageFile == null) {
      return (updatedPlan: plan, reply: '⚠️ لا توجد صورة مرفقة للمهمة #$taskIndex لإعادة قراءتها.');
    }

    final target = updatedTasks[idx];
    final nextRot = rotationDegrees ?? ((target.rotationDegrees + 90) % 360);
    final memory = await loadMemory();
    final suppliers = await _suppliersRepo.getAll();
    final customers = await _customersRepo.getAll();
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());

    onProgress?.call('🔄 جاري إعادة قراءة الصورة #${target.index} (زاوية $nextRot°) بدقة Gemini 4 Hydrogen الفائقة...');
    final scan = await _scanner.analyzeImages(
      [target.imageFile!],
      defaultMarginPct: memory.preferredMarginPct,
      manualRotationDegrees: nextRot,
      onProgress: onProgress,
    );

    final items = scan.purchaseItems.map((e) => e.copy()).toList();
    String taskType = target.taskType;
    if (scan.documentType == 'supplier_statement' || scan.statementRows.isNotEmpty) {
      taskType = 'supplier_statement';
    } else if (scan.documentType == 'purchase_invoice' && items.isNotEmpty) {
      taskType = 'purchase_invoice';
    } else if (scan.documentType == 'legacy_debt' && items.isEmpty) {
      taskType = 'supplier_debt';
    }

    var partyName = scan.partyName.trim().isNotEmpty ? scan.partyName.trim() : target.partyName;
    int? matchedId;
    bool isNewParty = false;
    if (partyName.isNotEmpty) {
      final norm = partyName.toLowerCase();
      final sm = suppliers.where((s) => s.name.toLowerCase().contains(norm) || norm.contains(s.name.toLowerCase())).firstOrNull;
      if (sm != null) {
        matchedId = sm.id;
        partyName = sm.name;
      } else {
        final cm = customers.where((c) => c.name.toLowerCase().contains(norm) || norm.contains(c.name.toLowerCase())).firstOrNull;
        if (cm != null && taskType == 'customer_debt') {
          matchedId = cm.id;
          partyName = cm.name;
        } else {
          isNewParty = true;
        }
      }
    }

    final estAmount = scan.reportedFinalBalance > 0
        ? scan.reportedFinalBalance
        : (items.isNotEmpty ? items.fold<double>(0.0, (s, it) => s + it.lineTotal) : scan.computedNetBalance);

    target
      ..taskType = taskType
      ..partyName = partyName
      ..matchedPartyId = matchedId
      ..isNewParty = isNewParty
      ..invoiceNumber = scan.invoiceNumber.trim()
      ..docDate = scan.docDate.trim().isNotEmpty ? scan.docDate.trim() : todayStr
      ..currencyCode = scan.currencyCode
      ..manualAmount = estAmount
      ..reportedFinalBalance = scan.reportedFinalBalance
      ..finalBalanceInWords = scan.finalBalanceInWords
      ..clarifiedTranscript = scan.clarifiedTranscript
      ..rotationDegrees = nextRot
      ..summary = scan.errorMessage != null ? '⚠️ ${scan.errorMessage}' : scan.rawSummary
      ..purchaseItems = items
      ..statementRows = List.of(scan.statementRows);
    target.recomputeMissingFields();

    final newPlan = plan.copyWith(tasks: updatedTasks);
    final tableMd = formatTaskDetailedMarkdown(target, includeTranscript: true);
    final reply = '✨ **تمت إعادة قراءة الصورة #${target.index} (زاوية $nextRot°) بدقة Gemini 4 Hydrogen:**\n'
        '• نوع المستند: **${target.taskTypeLabelAr}** | الجهة: **${target.partyName.isEmpty ? 'غير محددة' : target.partyName}**\n'
        '• التاريخ: `${target.docDate}` | الصافي: **${target.computedTotal.toStringAsFixed(0)} ${target.currencyCode}**\n\n'
        '$tableMd';
    return (updatedPlan: newPlan, reply: reply);
  }

  // ==================== المرحلة 2: تعديل الخطة التفاعلي والتعلم من تعليمات المدير ====================

  Future<({AgentExecutionPlan updatedPlan, String reply, int changes})> revisePlanFromManagerMessage({
    required AgentExecutionPlan plan,
    required String message,
  }) async {
    final updatedTasks = plan.tasks.map((t) => t.copy()).toList();
    final suppliers = await _suppliersRepo.getAll();
    final customers = await _customersRepo.getAll();
    var memory = await loadMemory();
    int changes = 0;
    final replyNotes = <String>[];

    // 1. تجهيز ملخص كامل للخطة يتضمن جميع حركات الكشف (statement_rows) + الأصناف + النص الموضّح حتى لا يكون Gemini أعمى أبداً!
    final planSummaryJson = updatedTasks.map((t) => {
          'task_index': t.index,
          'file_name': t.fileName,
          'task_type': t.taskType,
          'party_name': t.partyName,
          'invoice_number': t.invoiceNumber,
          'doc_date': t.docDate,
          'currency_code': t.currencyCode,
          'pay_cash': t.payCash,
          'manual_amount': t.manualAmount,
          'reported_final_balance': t.reportedFinalBalance,
          'final_balance_in_words': t.finalBalanceInWords,
          'enabled': t.enabled,
          'missing_fields': t.missingFields,
          'items_count': t.purchaseItems.length,
          'items': t.purchaseItems
              .asMap()
              .entries
              .map((e) => {
                    'item_index': e.key + 1,
                    'name': e.value.name,
                    'qty': e.value.qty,
                    'bonus_qty': e.value.bonusQty,
                    'unit_cost': e.value.unitCost,
                    'profit_margin_pct': e.value.profitMarginPct,
                    'pack_selling_price': e.value.packSellingPrice,
                    'expiry_date': e.value.expiryDate,
                  })
              .toList(),
          'statement_rows_count': t.statementRows.length,
          'statement_rows': t.statementRows
              .asMap()
              .entries
              .map((e) => {
                    'row_index': e.key + 1,
                    'doc_date': e.value.docDate,
                    'doc_type': e.value.docType,
                    'doc_number': e.value.docNumber,
                    'description': e.value.description,
                    'debit': e.value.debit,
                    'credit': e.value.credit,
                  })
              .toList(),
        }).toList();

    // إرفاق الصور الأصلية فعلياً مع الرسالة عندما يطلب المدير قراءة أو فحص أو تدقيق الصورة!
    final lowerMsg = message.toLowerCase();
    final wantsVisualInspect = lowerMsg.contains('صور') ||
        lowerMsg.contains('استخرج') ||
        lowerMsg.contains('اقرأ') ||
        lowerMsg.contains('اقرا') ||
        lowerMsg.contains('دق') ||
        lowerMsg.contains('راجع') ||
        lowerMsg.contains('تأكد') ||
        lowerMsg.contains('تاكد') ||
        lowerMsg.contains('وض') ||
        lowerMsg.contains('جدول') ||
        lowerMsg.contains('جداول') ||
        lowerMsg.contains('تفاصيل') ||
        lowerMsg.contains('دور') ||
        lowerMsg.contains('دوّر');

    final attachedImagesB64 = <String>[];
    if (wantsVisualInspect) {
      for (final t in updatedTasks.take(3)) {
        if (t.imageFile != null && t.imageFile!.existsSync()) {
          try {
            final prepared = await AiDocumentEnhancerService.prepareCleanDocumentFile(
              t.imageFile!,
              rotationDegrees: t.rotationDegrees,
            );
            attachedImagesB64.add(base64Encode(prepared.enhancedBytes));
          } catch (_) {}
        }
      }
    }

    final prompt = '''
أنت الوكيل الصيدلاني والمحاسبي الأسطوري (Gemini 4 Hydrogen) داخل نظام PharmaOS تناقش المدير حول المستندات المرفوعة قبل اعتمادها.
بيانات الخطة المستخرجة حالياً (شاملة كل السطور والحركات والأصناف):
${jsonEncode(planSummaryJson)}

رسالة المدير الآن:
"$message"

⚠️ قواعد ذهبية صارمة (ممنوع مخالفتها أبداً):
1. **إذا طلب المدير عرض التفاصيل أو الجداول الكاملة أو استخراج ما في الصورة بدقة** (مثل: "طيب التفاصيل والجداول الكاملة؟" أو "استخرجلي الذي بالصورة بدقة"):
   - **لا تغيّر `task_type` ولا تمسح السطور!** أعد `operations: []` (أو عمليات تصحيح فعلية فقط إن اكتشفت خطأً بصرياً في الصورة المرفقة).
   - ضع في `"reply"` **جدول Markdown كاملاً ومنظماً بجميع السطور والأرقام والتواريخ والبيان والمدين والدائن والمجموع وتفقيد المبلغ بالحروف** كما في الصورة المرفقة حرفياً!
2. **فهم نوع المستند والدين بدقة:**
   - إذا قال المدير "فاتورة دين" أو "دين" أو "كشف حساب" أو "آجل" أو "مديونية": فهذا يعني `task_type: "supplier_statement"` (إذا كانت هناك حركات في `statement_rows`) أو `task_type: "supplier_debt"` (إن كان ديناً إجمالياً)، ويجب أن يكون `pay_cash: false` دائماً! **ممنوع** تحويلها إلى `purchase_invoice` أو `pay_cash: true`!
   - لا تغيّر `task_type` إلى `purchase_invoice` إلا إذا طلب المدير صراحةً إضافة أصناف للمخزون كفاتورة مشتريات!
3. **عند تعديل المبلغ أو اسم الجهة:** طبّق التعديل بدقة عبر `set_party` و/أو `set_amount`، وإذا كانت الصورة مرفقة وتحتاج إعادة استخراج كامل (مثلاً مقلوبة أو أخطأ المسح الأول) يمكنك إضافة `{"op": "re_scan_image", "task_index": 1, "rotation_degrees": 0}`.
4. **أسلوب رد Gemini الاحترافي:** أجب بذكاء وبشرية ودقة محاسبية عالية بالعربية الواضحة، واذكر دائماً الجداول والأرقام الحقيقية من الصورة، لا تكتب عبارات إنشائية فارغة!

أعد JSON صافياً بهذا الهيكل فقط:
{
  "reply": "رد عربي احترافي مفصّل (يدعم جداول Markdown الكاملة | العمود | ... | وعرض النص الموضّح)",
  "operations": [
    {"op": "set_party", "task_index": 1, "party_name": "اسم المورد أو العميل"},
    {"op": "set_invoice_number", "task_index": 1, "invoice_number": "12345"},
    {"op": "set_task_type", "task_index": 1, "task_type": "purchase_invoice | supplier_statement | supplier_debt | customer_debt"},
    {"op": "set_pay_cash", "task_index": 1, "pay_cash": false},
    {"op": "set_amount", "task_index": 1, "amount": 446450},
    {"op": "set_margin_all", "task_index": 0, "margin_pct": 25},
    {"op": "round_prices", "task_index": 0, "step": 50},
    {"op": "toggle_task", "task_index": 2, "enabled": false},
    {"op": "re_scan_image", "task_index": 1, "rotation_degrees": 90},
    {"op": "learn_preference", "preferred_margin_pct": 25, "rounding_step": 50, "rule": "وصف التفضيل"}
  ]
}
ملاحظات: task_index=0 يعني تطبيق التعديل على جميع المهام في الخطة. أدرج فقط العمليات المطلوبة فعلياً (أو [] إذا كانت الرسالة سؤالاً أو طلب عرض جدول).
''';

    final aiRes = await GeminiOnlineAiService.generateStructuredJson(
      prompt: prompt,
      imagesBase64: attachedImagesB64,
      temperature: 0.08,
      timeoutPerAttempt: Duration(seconds: attachedImagesB64.isNotEmpty ? 40 : 20),
    );

    List<Map<String, dynamic>> ops = [];
    String? aiReply;
    if (aiRes.text != null && aiRes.text!.isNotEmpty) {
      try {
        var cleaned = aiRes.text!.trim();
        final s = cleaned.indexOf('{');
        final e = cleaned.lastIndexOf('}');
        if (s >= 0 && e > s) cleaned = cleaned.substring(s, e + 1);
        final map = jsonDecode(cleaned) as Map<String, dynamic>;
        aiReply = map['reply']?.toString().trim();
        ops = (map['operations'] as List? ?? []).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      } catch (_) {}
    }

    // 2. محلل محلي احتياطي فقط لو فشل الاتصال بـ Gemini تماماً (لم يرجع aiReply ولم يرجع ops)
    if (ops.isEmpty && (aiReply == null || aiReply.isEmpty)) {
      ops = _parseLocalRevisionOps(message, updatedTasks);
    }

    // حماية إضافية: لو كتب المدير "فاتورة دين" / "دين" ولم يحوّلها Gemini لـ supplier_statement/supplier_debt أو حوّلها لنقدي بالخطأ
    if ((lowerMsg.contains('فاتورة دين') || lowerMsg.contains('فاتوره دين') || lowerMsg.contains('كشف حساب')) &&
        !lowerMsg.contains('مشتريات')) {
      final hasTypeOp = ops.any((o) => o['op'] == 'set_task_type');
      ops.removeWhere((o) => o['op'] == 'set_pay_cash' && o['pay_cash'] == true);
      if (!hasTypeOp && updatedTasks.isNotEmpty && updatedTasks.first.taskType == 'purchase_invoice') {
        ops.add({
          'op': 'set_task_type',
          'task_index': 1,
          'task_type': updatedTasks.first.statementRows.isNotEmpty ? 'supplier_statement' : 'supplier_debt',
        });
      }
      ops.add({'op': 'set_pay_cash', 'task_index': 1, 'pay_cash': false});
    }

    bool memoryDirty = false;
    for (final opMap in ops) {
      final op = (opMap['op']?.toString() ?? '').trim().toLowerCase();
      final tIdx = (opMap['task_index'] as num?)?.toInt() ?? 1;
      final targets = tIdx == 0
          ? updatedTasks
          : updatedTasks.where((t) => t.index == tIdx).toList();

      if (op == 'set_party') {
        final newName = (opMap['party_name']?.toString() ?? '').trim();
        if (newName.isNotEmpty) {
          for (final t in targets) {
            final prevName = t.partyName.trim();
            t.partyName = newName;
            final norm = newName.toLowerCase();
            if (t.taskType == 'customer_debt') {
              final cm = customers.where((c) => c.name.toLowerCase().contains(norm) || norm.contains(c.name.toLowerCase())).firstOrNull;
              t.matchedPartyId = cm?.id;
              t.isNewParty = cm == null;
              if (cm != null) t.partyName = cm.name;
            } else {
              final sm = suppliers.where((s) => s.name.toLowerCase().contains(norm) || norm.contains(s.name.toLowerCase())).firstOrNull;
              t.matchedPartyId = sm?.id;
              t.isNewParty = sm == null;
              if (sm != null) t.partyName = sm.name;
            }
            if (prevName.isNotEmpty && prevName.toLowerCase() != t.partyName.toLowerCase()) {
              final aliases = Map<String, String>.from(memory.supplierAliases);
              aliases[prevName.toLowerCase()] = t.partyName;
              memory = memory.copyWith(supplierAliases: aliases);
              memoryDirty = true;
            }
            t.recomputeMissingFields();
            changes++;
          }
          replyNotes.add('تم تحديث اسم الجهة إلى «$newName»');
        }
      } else if (op == 'set_invoice_number') {
        final inv = (opMap['invoice_number']?.toString() ?? '').trim();
        if (inv.isNotEmpty) {
          for (final t in targets) {
            t.invoiceNumber = inv;
            t.recomputeMissingFields();
            changes++;
          }
          replyNotes.add('تم تعيين رقم الفاتورة إلى #$inv');
        }
      } else if (op == 'set_task_type') {
        final newType = (opMap['task_type']?.toString() ?? '').trim();
        if (const ['purchase_invoice', 'supplier_statement', 'supplier_debt', 'customer_debt'].contains(newType)) {
          for (final t in targets) {
            t.taskType = newType;
            t.recomputeMissingFields();
            changes++;
          }
          replyNotes.add('تم تغيير نوع المستند');
        }
      } else if (op == 'set_pay_cash') {
        final payCash = opMap['pay_cash'] == true;
        for (final t in targets) {
          t.payCash = payCash;
          changes++;
        }
        replyNotes.add(payCash ? 'تم تحويل الدفع إلى نقدي (من الصندوق)' : 'تم تحويل الدفع إلى آجل (على حساب المورد)');
      } else if (op == 'set_amount') {
        final amt = (opMap['amount'] as num?)?.toDouble();
        if (amt != null && amt > 0) {
          for (final t in targets) {
            t.manualAmount = amt;
            t.reportedFinalBalance = amt;
            t.recomputeMissingFields();
            changes++;
          }
          replyNotes.add('تم تحديث المبلغ إلى ${amt.toStringAsFixed(0)}');
        }
      } else if (op == 're_scan_image') {
        final rot = (opMap['rotation_degrees'] as num?)?.toInt();
        for (final t in targets) {
          if (t.imageFile != null && t.imageFile!.existsSync()) {
            final rescan = await reScanTaskImage(
              plan: plan.copyWith(tasks: updatedTasks),
              taskIndex: t.index,
              rotationDegrees: rot ?? t.rotationDegrees,
            );
            final fresh = rescan.updatedPlan.tasks.where((x) => x.index == t.index).firstOrNull;
            if (fresh != null) {
              t
                ..taskType = fresh.taskType
                ..partyName = fresh.partyName
                ..matchedPartyId = fresh.matchedPartyId
                ..isNewParty = fresh.isNewParty
                ..invoiceNumber = fresh.invoiceNumber
                ..docDate = fresh.docDate
                ..currencyCode = fresh.currencyCode
                ..manualAmount = fresh.manualAmount
                ..reportedFinalBalance = fresh.reportedFinalBalance
                ..finalBalanceInWords = fresh.finalBalanceInWords
                ..clarifiedTranscript = fresh.clarifiedTranscript
                ..rotationDegrees = fresh.rotationDegrees
                ..purchaseItems = fresh.purchaseItems
                ..statementRows = fresh.statementRows
                ..missingFields = fresh.missingFields;
              changes++;
              aiReply = rescan.reply;
            }
          }
        }
      } else if (op == 'set_margin_all') {
        final pct = (opMap['margin_pct'] as num?)?.toDouble();
        if (pct != null && pct >= 0 && pct <= 500) {
          for (final t in targets) {
            for (final it in t.purchaseItems) {
              it.applyProfitMargin(pct);
              changes++;
            }
          }
          replyNotes.add('تم تسعير الأصناف بنسبة ربح ${pct.toStringAsFixed(0)}%');
        }
      } else if (op == 'round_prices') {
        final step = (opMap['step'] as num?)?.toDouble() ?? 50.0;
        if (step > 0) {
          for (final t in targets) {
            for (final it in t.purchaseItems) {
              it.roundSellingPriceToNearest(step);
              changes++;
            }
          }
          replyNotes.add('تم تقريب أسعار البيع لأقرب ${step.toStringAsFixed(0)}');
        }
      } else if (op == 'toggle_task') {
        final en = opMap['enabled'] == true;
        for (final t in targets) {
          t.enabled = en;
          changes++;
        }
        replyNotes.add(en ? 'تم تفعيل المهمة' : 'تم استبعاد المهمة من التنفيذ');
      } else if (op == 'learn_preference') {
        final pMargin = (opMap['preferred_margin_pct'] as num?)?.toDouble();
        final pRound = (opMap['rounding_step'] as num?)?.toDouble();
        final rule = opMap['rule']?.toString().trim();
        final rules = List<String>.from(memory.learnedRules);
        if (rule != null && rule.isNotEmpty && !rules.contains(rule)) rules.add(rule);
        memory = memory.copyWith(
          preferredMarginPct: pMargin ?? memory.preferredMarginPct,
          preferredRoundingStep: pRound ?? memory.preferredRoundingStep,
          learnedRules: rules,
        );
        memoryDirty = true;
        changes++;
        replyNotes.add('تم حفظ التفضيل في ذاكرة الوكيل التطويرية للمرات القادمة');
      }
    }

    if (memoryDirty) {
      await saveMemory(memory);
    }

    final newPlan = plan.copyWith(tasks: updatedTasks);

    // إذا طلب المدير عرض التفاصيل أو الجداول ولم يُدرجها الرد تلقائياً، ألحق الجدول الكامل فوراً
    String finalReply = (aiReply != null && aiReply.isNotEmpty) ? aiReply : '';
    final askedForTable = lowerMsg.contains('جدول') ||
        lowerMsg.contains('جداول') ||
        lowerMsg.contains('تفاصيل') ||
        lowerMsg.contains('استخرج') ||
        lowerMsg.contains('اقرأ') ||
        lowerMsg.contains('اقرا') ||
        lowerMsg.contains('كامل');
    if (askedForTable && !finalReply.contains('|---|')) {
      final tableParts = updatedTasks
          .map((t) => formatTaskDetailedMarkdown(t, includeTranscript: lowerMsg.contains('نص') || lowerMsg.contains('استخرج')))
          .where((s) => s.isNotEmpty)
          .toList();
      if (tableParts.isNotEmpty) {
        finalReply = finalReply.isEmpty
            ? tableParts.join('\n\n')
            : '$finalReply\n\n${tableParts.join('\n\n')}';
      }
    }

    final remainingQuestions = newPlan.questionsForManager;
    final defaultReply = replyNotes.isNotEmpty
        ? '✅ ${replyNotes.join(' • ')}.${remainingQuestions.isNotEmpty ? '\n\n⚠️ ما زالت هناك بيانات ناقصة:\n- ${remainingQuestions.join('\n- ')}' : '\n\nالخطة مكتملة وجاهزة لموافقتك وتنفيذها الآن!'}'
        : (remainingQuestions.isNotEmpty
            ? 'يرجى تحديد التعديل المطلوب (مثل: «المورد في الصورة 1 هو ... ورقم الفاتورة ...» أو «سعّر الكل 25%»).'
            : 'الخطة جاهزة! يمكنك الضغط على «موافقة المدير وتنفيذ الخطة» أدناه.');

    return (
      updatedPlan: newPlan,
      reply: finalReply.isNotEmpty ? finalReply : defaultReply,
      changes: changes,
    );
  }

  List<Map<String, dynamic>> _parseLocalRevisionOps(String msg, List<AgentDocumentTask> tasks) {
    final ops = <Map<String, dynamic>>[];
    final clean = msg.trim().replaceAll('٪', '%');

    // استخراج رقم المهمة إن ذُكر (الصورة 1 / الفاتورة 2)، وإلا 1 للمهمة الأولى أو 0 للتسعير
    int taskIdx = 1;
    final idxMatch = RegExp(r'(صورة|صوره|فاتورة|فاتوره|مهمة|رقم)\s*#?\s*(\d+)').firstMatch(clean);
    if (idxMatch != null) {
      final parsed = int.tryParse(idxMatch.group(2) ?? '');
      if (parsed != null && parsed >= 1 && parsed <= tasks.length) {
        taskIdx = parsed;
      }
    }

    final marginMatch = RegExp(r'(سعر|سعّر|ربح|نسب).*?(\d+(?:\.\d+)?)\s*%?').firstMatch(clean);
    if (marginMatch != null) {
      final pct = double.tryParse(marginMatch.group(2) ?? '');
      if (pct != null && pct >= 0 && pct <= 500) {
        ops.add({'op': 'set_margin_all', 'task_index': 0, 'margin_pct': pct});
        if (clean.contains('احفظ') || clean.contains('دائما') || clean.contains('دائماً') || clean.contains('تفضيل')) {
          ops.add({'op': 'learn_preference', 'preferred_margin_pct': pct, 'rule': 'نسبة الربح الافتراضية $pct%'});
        }
      }
    }

    final roundMatch = RegExp(r'(قرب|قرّب).*?(\d+)').firstMatch(clean);
    if (roundMatch != null) {
      final step = double.tryParse(roundMatch.group(2) ?? '');
      if (step != null && step > 0) {
        ops.add({'op': 'round_prices', 'task_index': 0, 'step': step});
      }
    }

    final invMatch = RegExp(r'رقم\s*(?:الفاتورة|الفاتوره|المستند|الكشف)\s*(?:هو|:|=)?\s*([A-Za-z0-9\-/]+)').firstMatch(clean);
    if (invMatch != null) {
      ops.add({'op': 'set_invoice_number', 'task_index': taskIdx, 'invoice_number': invMatch.group(1)});
    }

    final partyMatch = RegExp(r'(?:المورد|الشركة|الشركه|العميل)\s*(?:هو|اسمه|:|=)\s*([^\n،,]+)').firstMatch(clean);
    if (partyMatch != null) {
      var pName = (partyMatch.group(1) ?? '').trim();
      pName = pName.split(RegExp(r'\s+ورقم|\s+رقم\s+الفاتور')).first.trim();
      if (pName.isNotEmpty) {
        ops.add({'op': 'set_party', 'task_index': taskIdx, 'party_name': pName});
      }
    }

    if (clean.contains('فاتورة دين') || clean.contains('فاتوره دين') || clean.contains('كشف حساب') || clean.contains('دين قديم')) {
      final t = tasks.where((x) => x.index == taskIdx).firstOrNull;
      ops.add({
        'op': 'set_task_type',
        'task_index': taskIdx,
        'task_type': (t != null && t.statementRows.isNotEmpty) ? 'supplier_statement' : 'supplier_debt',
      });
      ops.add({'op': 'set_pay_cash', 'task_index': taskIdx, 'pay_cash': false});
    } else if (clean.contains('نقدي') || clean.contains('كاش')) {
      ops.add({'op': 'set_pay_cash', 'task_index': taskIdx, 'pay_cash': true});
    } else if (clean.contains('آجل') || clean.contains('اجل')) {
      ops.add({'op': 'set_pay_cash', 'task_index': taskIdx, 'pay_cash': false});
    }

    return ops;
  }

  // ==================== المرحلة 3: التنفيذ الذرّي للمهام — للمدير فقط وبعد موافقته الصريحة ====================

  Future<({AgentExecutionPlan completedPlan, String summaryReport})> executeApprovedPlan({
    required AgentExecutionPlan plan,
    required int actingUserId,
    AppRole? actingRole,
    void Function(String step)? onProgress,
  }) async {
    // 1. قفل أمني صارم (Admin/Owner Only)
    if (actingRole != null && !RoleGuard.isAdminRole(actingRole)) {
      throw const AdminPermissionDeniedException(
        'مرفوض أمنياً: تنفيذ المهام المالية والمخزنية عبر الوكيل الذكي مسموح للمدير فقط.',
      );
    }
    final actor = await (_db.select(_db.users)..where((u) => u.id.equals(actingUserId))).getSingleOrNull();
    if (actor == null || !actor.isActive || !RoleGuard.isAdminRoleName(actor.role)) {
      throw const AdminPermissionDeniedException(
        'مرفوض أمنياً: يجب أن يكون المنفّذ مديراً/مالكاً نشطاً (Admin/Owner) لتنفيذ خطة الوكيل.',
      );
    }

    final tasks = plan.tasks.map((t) => t.copy()).toList();
    final enabled = tasks.where((t) => t.enabled).toList();
    if (enabled.isEmpty) {
      throw const FormatException('لا توجد مهام مفعّلة للتنفيذ في الخطة.');
    }

    // 2. التحقق الصارم من عدم وجود نواقص حرجة قبل التنفيذ
    for (final t in enabled) {
      t.recomputeMissingFields();
      if (t.partyName.trim().isEmpty) {
        throw FormatException('الصورة #${t.index} ينقصها اسم المورد/العميل — يرجى تزويد الوكيل به قبل التنفيذ.');
      }
      if (t.taskType == 'purchase_invoice' && t.purchaseItems.isEmpty) {
        throw FormatException('الصورة #${t.index} مصنّفة كفاتورة شراء بدون أصناف — عدّل نوعها أو أضف أصنافها أولاً.');
      }
    }

    final execLogs = <String>[];
    int successCount = 0;

    Future<int> resolveOrCreateSupplier(AgentDocumentTask t) async {
      if (t.matchedPartyId != null) return t.matchedPartyId!;
      final clean = t.partyName.trim();
      final existing = (await _suppliersRepo.getAll())
          .where((s) => s.name.trim().toLowerCase() == clean.toLowerCase())
          .firstOrNull;
      if (existing != null) {
        t.matchedPartyId = existing.id;
        return existing.id;
      }
      final created = await _suppliersRepo.create(name: clean);
      t.matchedPartyId = created.id;
      return created.id;
    }

    Future<int> resolveOrCreateCustomer(AgentDocumentTask t) async {
      if (t.matchedPartyId != null) return t.matchedPartyId!;
      final clean = t.partyName.trim();
      final existing = (await _customersRepo.getAll())
          .where((c) => c.name.trim().toLowerCase() == clean.toLowerCase())
          .firstOrNull;
      if (existing != null) {
        t.matchedPartyId = existing.id;
        return existing.id;
      }
      final created = await _customersRepo.create(name: clean);
      t.matchedPartyId = created.id;
      return created.id;
    }

    for (final task in enabled) {
      task.status = 'executing';
      onProgress?.call('جاري تنفيذ المهمة ${task.index}/${enabled.length}: ${task.taskTypeLabelAr} — ${task.partyName}...');

      try {
        if (task.taskType == 'purchase_invoice') {
          // أ) التأكد من المورد أو إنشاؤه (مع منع تكرار إنشاء نفس المورد بين صور متعددة)
          final supId = await resolveOrCreateSupplier(task);

          // ب) مطابقة/إنشاء الأصناف وتحديث التعبئة وأسعار البيع المتعددة
          final lineInputs = <PurchaseLineInput>[];
          final extras = <({int medicineId, int bonusQty, double marginPct})>[];
          for (final item in task.purchaseItems) {
            if (item.name.trim().isEmpty) continue;
            final found = await _medicinesRepo.getAll(searchQuery: item.name.trim());
            final packCost = item.effectiveUnitCost > 0 ? item.effectiveUnitCost : item.unitCost;
            final packSell = item.packSellingPrice;
            final stripCost = double.parse((packCost / item.safeStripsPerPack).toStringAsFixed(2));
            final stripSell = item.stripSellingPrice;
            final pillCost = double.parse((packCost / item.pillsPerPack).toStringAsFixed(2));
            final pillSell = item.pillSellingPrice;

            int medId;
            String medName = item.name.trim();
            if (found.isNotEmpty) {
              medId = found.first.id;
              medName = found.first.nameAr;
              await (_db.update(_db.medicines)..where((m) => m.id.equals(medId))).write(
                MedicinesCompanion(
                  purchasePrice: drift.Value(pillCost > 0 ? pillCost : packCost),
                  sellingPrice: drift.Value(pillSell > 0 ? pillSell : packSell),
                  qtyPerPack: drift.Value(item.safeStripsPerPack),
                  qtyPerStrip: drift.Value(item.safePillsPerStrip),
                  packPurchasePrice: drift.Value(packCost),
                  packSellingPrice: drift.Value(packSell),
                  stripPurchasePrice: drift.Value(stripCost),
                  stripSellingPrice: drift.Value(stripSell),
                ),
              );
            } else {
              final createdMed = await _medicinesRepo.create(
                nameAr: item.name.trim(),
                nameEn: item.name.trim(),
                unit: item.pillsPerPack > 1 ? 'حبة' : 'باكت',
                reorderLevel: 5,
                purchasePrice: pillCost > 0 ? pillCost : packCost,
                sellingPrice: pillSell > 0 ? pillSell : packSell,
                qtyPerPack: item.safeStripsPerPack,
                qtyPerStrip: item.safePillsPerStrip,
                packPurchasePrice: packCost,
                packSellingPrice: packSell,
                stripPurchasePrice: stripCost,
                stripSellingPrice: stripSell,
              );
              medId = createdMed.id;
            }

            final totalPacks = (item.qty + item.bonusQty).clamp(1, 999999);
            final totalBaseQty = totalPacks * item.pillsPerPack;
            final exp = DateTime.tryParse(item.expiryDate) ?? DateTime.now().add(const Duration(days: 365));
            lineInputs.add(PurchaseLineInput(
              medicineId: medId,
              medicineName: medName,
              quantity: totalBaseQty,
              unitCost: item.pillsPerPack > 1 ? pillCost : packCost,
              sellingPrice: item.pillsPerPack > 1 ? pillSell : packSell,
              unitName: 'باكت',
              selectedQuantity: totalPacks,
              batchNumber: item.batchNo.isNotEmpty ? item.batchNo : 'AGT-${DateTime.now().millisecondsSinceEpoch % 10000}',
              expiryDate: exp,
              qtyCarton: 0,
              qtyPack: totalPacks,
              qtyStrip: 0,
              qtyPill: 0,
            ));
            extras.add((medicineId: medId, bonusQty: item.bonusQty, marginPct: item.profitMarginPct));
          }

          String? savedImg;
          int? archiveId;
          if (task.imageFile != null && await task.imageFile!.exists()) {
            final arch = await _scanner.saveAndArchiveAttachment(
              sourceFile: task.imageFile!,
              docType: 'purchase_invoice',
              partyType: 'supplier',
              partyId: supId,
              partyName: task.partyName,
              referenceNumber: task.invoiceNumber,
              aiSummary: 'مُنفّذة عبر الوكيل الذكي بموافقة المدير',
            );
            savedImg = arch.savedPath;
            archiveId = arch.archiveId;
          }

          final totalInv = lineInputs.fold<double>(0.0, (s, l) => s + (l.unitCost * l.quantity));
          final createdPurchase = await _purchasesRepo.createPurchase(
            supplierId: supId,
            supplierInvoiceRef: task.invoiceNumber.trim().isEmpty ? null : task.invoiceNumber.trim(),
            items: lineInputs,
            paidAmount: task.payCash ? totalInv : 0.0,
            invoiceImagePath: savedImg,
          );

          final rate = await _openingRepo.getRateForCurrency(task.currencyCode);
          await _db.customStatement(
            'UPDATE purchases SET currency_code = ?, exchange_rate = ? WHERE id = ?;',
            [task.currencyCode, rate, createdPurchase.id],
          );
          for (final ex in extras) {
            await _db.customStatement(
              'UPDATE purchase_items SET bonus_qty = ?, margin_pct = ? WHERE purchase_id = ? AND medicine_id = ?;',
              [ex.bonusQty, ex.marginPct, createdPurchase.id, ex.medicineId],
            );
          }
          if (savedImg != null && archiveId != null) {
            await _db.customStatement(
              'UPDATE purchases SET invoice_image_path = ?, attachment_image_path = ?, archived_document_id = ? WHERE id = ?;',
              [savedImg, savedImg, archiveId, createdPurchase.id],
            );
            await _db.customStatement(
              'UPDATE archived_documents SET reference_id = ?, linked_table = \'purchases\', linked_record_id = ?, reference_number = ? WHERE id = ?;',
              [createdPurchase.id, createdPurchase.id, createdPurchase.purchaseNumber, archiveId],
            );
          }

          task.status = 'completed';
          task.resultMessage = 'تم إنشاء فاتورة الشراء #${createdPurchase.purchaseNumber} (${lineInputs.length} صنف للمخزون + حساب المورد ${task.partyName}) ✓';
          execLogs.add('✅ الصورة #${task.index}: ${task.resultMessage}');
          successCount++;
        } else if (task.taskType == 'supplier_statement' || task.taskType == 'supplier_debt') {
          final supId = await resolveOrCreateSupplier(task);

          String? savedImg;
          int? archiveId;
          if (task.imageFile != null && await task.imageFile!.exists()) {
            final arch = await _scanner.saveAndArchiveAttachment(
              sourceFile: task.imageFile!,
              docType: task.taskType,
              partyType: 'supplier',
              partyId: supId,
              partyName: task.partyName,
              referenceNumber: task.invoiceNumber,
              aiSummary: 'مُرحّل عبر الوكيل الذكي بموافقة المدير',
            );
            savedImg = arch.savedPath;
            archiveId = arch.archiveId;
          }

          int? firstId;
          if (task.taskType == 'supplier_statement' && task.importStatementDetailed && task.statementRows.isNotEmpty) {
            for (final row in task.statementRows) {
              final isCreditPayable = row.debit >= row.credit;
              final amt = isCreditPayable ? row.debit : row.credit;
              if (amt <= 0) continue;
              final id = await _openingRepo.addLegacyBalance(
                partyType: 'supplier',
                partyId: supId,
                partyName: task.partyName,
                invoiceNumber: row.docNumber.trim().isNotEmpty ? row.docNumber.trim() : (task.invoiceNumber.isNotEmpty ? task.invoiceNumber : null),
                direction: isCreditPayable ? 'credit_payable' : 'debit_receivable',
                amount: amt,
                currencyCode: row.currencyCode,
                docDate: row.docDate.isNotEmpty ? row.docDate : task.docDate,
                docType: row.docType,
                referenceNo: row.referenceNo.isNotEmpty ? row.referenceNo : null,
                notes: row.description,
                attachmentImagePath: savedImg,
                archivedDocumentId: archiveId,
              );
              firstId ??= id;
            }
          } else {
            firstId = await _openingRepo.addLegacyBalance(
              partyType: 'supplier',
              partyId: supId,
              partyName: task.partyName,
              invoiceNumber: task.invoiceNumber.isNotEmpty ? task.invoiceNumber : null,
              direction: 'credit_payable',
              amount: task.computedTotal,
              currencyCode: task.currencyCode,
              docDate: task.docDate,
              notes: task.summary.isNotEmpty ? task.summary : 'دين قديم مُرحّل بالوكيل الذكي',
              attachmentImagePath: savedImg,
              archivedDocumentId: archiveId,
            );
          }

          if (archiveId != null && firstId != null) {
            await _db.customStatement(
              'UPDATE archived_documents SET reference_id = ?, linked_table = \'legacy_balances\', linked_record_id = ? WHERE id = ?;',
              [firstId, firstId, archiveId],
            );
          }

          task.status = 'completed';
          task.resultMessage = 'تم ترحيل ${task.taskTypeLabelAr} لحساب المورد «${task.partyName}» وأرشفة الصورة الأصلية ✓';
          execLogs.add('✅ الصورة #${task.index}: ${task.resultMessage}');
          successCount++;
        } else if (task.taskType == 'customer_debt') {
          final custId = await resolveOrCreateCustomer(task);

          String? savedImg;
          int? archiveId;
          if (task.imageFile != null && await task.imageFile!.exists()) {
            final arch = await _scanner.saveAndArchiveAttachment(
              sourceFile: task.imageFile!,
              docType: 'customer_debt',
              partyType: 'customer',
              partyId: custId,
              partyName: task.partyName,
              referenceNumber: task.invoiceNumber,
              aiSummary: 'دين عميل مُرحّل عبر الوكيل الذكي بموافقة المدير',
            );
            savedImg = arch.savedPath;
            archiveId = arch.archiveId;
          }

          final recId = await _openingRepo.addLegacyBalance(
            partyType: 'customer',
            partyId: custId,
            partyName: task.partyName,
            invoiceNumber: task.invoiceNumber.isNotEmpty ? task.invoiceNumber : null,
            direction: 'debit_receivable',
            amount: task.computedTotal,
            currencyCode: task.currencyCode,
            docDate: task.docDate,
            notes: task.summary.isNotEmpty ? task.summary : 'دين قديم لعميل مُرحّل بالوكيل الذكي',
            attachmentImagePath: savedImg,
            archivedDocumentId: archiveId,
          );
          if (archiveId != null) {
            await _db.customStatement(
              'UPDATE archived_documents SET reference_id = ?, linked_table = \'legacy_balances\', linked_record_id = ? WHERE id = ?;',
              [recId, recId, archiveId],
            );
          }

          task.status = 'completed';
          task.resultMessage = 'تم ترحيل دين العميل «${task.partyName}» (${task.computedTotal} ${task.currencyCode}) وأرشفة الصورة ✓';
          execLogs.add('✅ الصورة #${task.index}: ${task.resultMessage}');
          successCount++;
        }
      } catch (e) {
        task.status = 'failed';
        task.resultMessage = 'فشل التنفيذ: $e';
        execLogs.add('❌ الصورة #${task.index}: $e');
      }
    }

    // توثيق كامل في audit_logs + تحديث كافة الشاشات عبر AppRefreshBus
    try {
      await _db.into(_db.auditLogs).insert(
        AuditLogsCompanion.insert(
          userId: drift.Value(actor.id),
          actionType: 'AI_AGENT_PLAN_EXECUTED',
          targetTable: 'ai_agent_plans',
          recordId: drift.Value(plan.planId),
          newValue: drift.Value(jsonEncode({
            'executedBy': actor.username,
            'totalTasks': enabled.length,
            'successCount': successCount,
            'log': execLogs,
          })),
        ),
      );
    } catch (_) {}

    AppRefreshBus.notify('ai_agent_executed_${plan.planId}');

    final completedPlan = plan.copyWith(
      tasks: tasks,
      status: 'completed',
      executionLog: execLogs,
    );

    final report = StringBuffer('🤖 **تقرير تنفيذ الوكيل الذكي (بموافقة المدير):**\n\n');
    report.writeln('تم تنفيذ **$successCount من أصل ${enabled.length}** مستند بنجاح وتحديث المخزون وحسابات الموردين/العملاء والأرشيف لحظياً:\n');
    for (final line in execLogs) {
      report.writeln(line);
    }
    report.writeln('\n[ACTION:NAVIGATE|screen=purchases|title=فتح فواتير المشتريات والتوريد ↗]');
    report.writeln('[ACTION:NAVIGATE|screen=suppliers|title=فتح دليل الموردين والحسابات الموحّدة ↗]');
    report.writeln('[ACTION:NAVIGATE|screen=inventory|title=فتح مخزون الصيدلية المتوفر ↗]');

    return (completedPlan: completedPlan, summaryReport: report.toString().trim());
  }
}
