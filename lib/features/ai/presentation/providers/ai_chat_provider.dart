// مزود محادثة الوكيل والمستشار الصيدلاني الذكي (PharmaOS Autonomous Agent + Gemini AI + Persistent Memory)

import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/services/gemini_online_ai_service.dart';
import '../../../../core/services/ai_chat_history_service.dart';
import '../../data/pharma_agent_orchestrator.dart';

export '../../../../core/services/ai_chat_history_service.dart' show AiChatMessage, AiAction, AiActionType;
export '../../data/pharma_agent_orchestrator.dart' show AgentExecutionPlan, AgentDocumentTask;

// للاستخدام القديم المتوافق
typedef ChatMessage = AiChatMessage;

class AiChatState {
  final List<AiChatMessage> messages;
  final bool isProcessing;
  final bool isExecutingPlan;
  final String? statusMessage;
  final AgentExecutionPlan? activePlan;

  const AiChatState({
    this.messages = const [],
    this.isProcessing = false,
    this.isExecutingPlan = false,
    this.statusMessage,
    this.activePlan,
  });

  AiChatState copyWith({
    List<AiChatMessage>? messages,
    bool? isProcessing,
    bool? isExecutingPlan,
    String? statusMessage,
    AgentExecutionPlan? activePlan,
    bool clearPlan = false,
  }) {
    return AiChatState(
      messages: messages ?? this.messages,
      isProcessing: isProcessing ?? this.isProcessing,
      isExecutingPlan: isExecutingPlan ?? this.isExecutingPlan,
      statusMessage: statusMessage,
      activePlan: clearPlan ? null : (activePlan ?? this.activePlan),
    );
  }
}

class AiChatNotifier extends Notifier<AiChatState> {
  @override
  AiChatState build() {
    _initChatHistory();
    return const AiChatState(
      messages: [],
      isProcessing: true,
      statusMessage: 'جاري استرجاع سجل المحادثات...',
    );
  }

  Future<void> _initChatHistory() async {
    final history = await AiChatHistoryService.loadMessages();
    state = AiChatState(messages: history, isProcessing: false);
  }

  bool _shouldRouteToActivePlan(String cleanQ) {
    final q = cleanQ.toLowerCase();
    const generalPrefixes = [
      'أين أجد',
      'اين اجد',
      'كيف أعدل كلمة',
      'كيف اعدل كلمة',
      'افتح ',
      'كم مبيعات',
      'ما هي النواقص',
      'ماهي النواقص',
      'بديل ',
      'جرعة ',
      'تداخل ',
      'تفاعل ',
    ];
    for (final p in generalPrefixes) {
      if (q.startsWith(p)) return false;
    }
    return true;
  }

  /// المرحلة 1 من الوكيل: رفع صورة أو عدة صور (فواتير شراء / كشوفات / ديون) وتحليلها وبناء خطة للموافقة
  Future<void> analyzeFilesWithAgent(List<File> files) async {
    if (files.isEmpty || state.isProcessing) return;

    final names = files.asMap().entries.map((e) {
      final n = e.value.path.split(RegExp(r'[/\\]')).last;
      return '${e.key + 1}. $n';
    }).join('\n');

    final userMsg = AiChatMessage(
      text: '📎 رفعت ${files.length} ملف/صورة للوكيل الذكي للتحليل والفرز:\n$names',
      isUser: true,
    );

    final currentMessages = [...state.messages, userMsg];
    state = state.copyWith(
      messages: currentMessages,
      isProcessing: true,
      statusMessage: 'الخطوة 1/3: جاري تجهيز الوكيل الذكي وتحليل الصور عبر Gemini Vision...',
    );
    await AiChatHistoryService.saveMessages(currentMessages);

    try {
      final orchestrator = sl<PharmaAgentOrchestrator>();
      final plan = await orchestrator.analyzeDocumentsIntoPlan(
        files: files,
        onProgress: (step) {
          state = state.copyWith(statusMessage: step);
        },
      );

      final summary = _formatPlanOverview(plan);
      final aiMsg = AiChatMessage(
        text: summary,
        isUser: false,
      );

      final updatedMessages = [...state.messages, aiMsg];
      state = state.copyWith(
        messages: updatedMessages,
        activePlan: plan,
        isProcessing: false,
      );
      await AiChatHistoryService.saveMessages(updatedMessages);
    } catch (e) {
      final errMsg = AiChatMessage(
        text: '⚠️ تعذر تحليل الصور بالوكيل الذكي: $e\nتأكد من اتصال الإنترنت ووضوح الصور ثم حاول مجدداً.',
        isUser: false,
      );
      final updatedMessages = [...state.messages, errMsg];
      state = state.copyWith(
        messages: updatedMessages,
        isProcessing: false,
      );
      await AiChatHistoryService.saveMessages(updatedMessages);
    }
  }

  String _formatPlanOverview(AgentExecutionPlan plan) {
    final buf = StringBuffer('🤖 **اكتمل تحليل ${plan.tasks.length} مستند وإعداد خطة التنفيذ (بانتظار مراجعة وموافقة المدير):**\n\n');
    for (final t in plan.tasks) {
      final partyLabel = t.partyName.trim().isEmpty
          ? '⚠️ (غير محدد — مطلوب من المدير)'
          : '${t.partyName}${t.isNewParty ? ' (مورد/جهة جديدة ستُنشأ تلقائياً)' : ' (مطابق في قاعدة البيانات ✓)'}';
      buf.writeln('**#${t.index} — ${t.taskTypeLabelAr}** (`${t.fileName}`)');
      buf.writeln('• الجهة: $partyLabel');
      if (t.invoiceNumber.trim().isNotEmpty) {
        buf.writeln('• رقم المستند: `${t.invoiceNumber}` | التاريخ: `${t.docDate}`');
      } else {
        buf.writeln('• التاريخ: `${t.docDate}` | رقم المستند: غير واضح');
      }
      if (t.taskType == 'purchase_invoice') {
        buf.writeln('• الأصناف المستخرجة: **${t.purchaseItems.length} صنف** | الإجمالي: **${t.computedTotal.toStringAsFixed(0)} ${t.currencyCode}** | الدفع: ${t.payCash ? 'نقدي' : 'آجل للمورد'}');
      } else if (t.taskType == 'supplier_statement') {
        buf.writeln('• حركات الكشف: **${t.statementRows.length} حركة** | صافي الرصيد: **${t.computedTotal.toStringAsFixed(0)} ${t.currencyCode}**');
      } else {
        buf.writeln('• المبلغ: **${t.computedTotal.toStringAsFixed(0)} ${t.currencyCode}**');
      }
      final detailMd = PharmaAgentOrchestrator.formatTaskDetailedMarkdown(t);
      if (detailMd.isNotEmpty) {
        buf.writeln();
        buf.writeln(detailMd);
      }
      if (t.missingFields.isNotEmpty) {
        buf.writeln('• ⚠️ **بيانات ناقصة أحتاج تأكيدها منك:** ${t.missingFields.join(' — ')}');
      }
      buf.writeln();
    }

    if (plan.hasMissingRequiredData) {
      buf.writeln('❓ **أسئلة سريعة للمدير قبل التنفيذ:**');
      for (final q in plan.questionsForManager) {
        buf.writeln('- $q');
      }
      buf.writeln();
    }

    buf.writeln('✏️ **كيف تعدّل أو تستكمل؟** اكتب لي هنا مباشرة بالعربية (مثلاً: *"المورد في الصورة 1 هو شركة سبأ فارما ورقم الفاتورة 8821"* أو *"سعّر الكل بنسبة ربح 25% وقرّب لأقرب 50 ريال"* أو *"احفظ تفضيلي الدائم 25%"*).');
    buf.writeln('🔒 **لن يتم ترحيل أو حفظ أي بيانات في النظام إلا بعد موافقة المدير الصريحة بالضغط على زر «موافقة المدير وتنفيذ الخطة» بالأسفل.**');
    return buf.toString().trim();
  }

  Future<void> send(String question) async {
    final cleanQ = question.trim();
    if (cleanQ.isEmpty || state.isProcessing) return;

    final userMsg = AiChatMessage(
      text: cleanQ,
      isUser: true,
    );

    final currentMessages = [...state.messages, userMsg];
    final hasDraftPlan = state.activePlan != null && state.activePlan!.status == 'draft_awaiting_approval';

    if (hasDraftPlan && _shouldRouteToActivePlan(cleanQ)) {
      state = state.copyWith(
        messages: currentMessages,
        isProcessing: true,
        statusMessage: 'جاري تعديل خطة الوكيل وفق تعليمات المدير وتحديث الذاكرة...',
      );
      await AiChatHistoryService.saveMessages(currentMessages);

      try {
        final orchestrator = sl<PharmaAgentOrchestrator>();
        final res = await orchestrator.revisePlanFromManagerMessage(
          plan: state.activePlan!,
          message: cleanQ,
        );

        final replyBuf = StringBuffer(res.reply);
        if (res.updatedPlan.hasMissingRequiredData) {
          replyBuf.writeln('\n\n⚠️ **ما زالت هناك نواقص تحتاج توضيحاً قبل الاعتماد:**');
          for (final q in res.updatedPlan.questionsForManager) {
            replyBuf.writeln('- $q');
          }
        } else {
          replyBuf.writeln('\n\n✅ **الخطة مكتملة وجاهزة!** اضغط زر «موافقة المدير وتنفيذ الخطة» بالأسفل عند رغبتك بالترحيل.');
        }

        final aiMsg = AiChatMessage(
          text: replyBuf.toString().trim(),
          isUser: false,
        );
        final updatedMessages = [...state.messages, aiMsg];
        state = state.copyWith(
          messages: updatedMessages,
          activePlan: res.updatedPlan,
          isProcessing: false,
        );
        await AiChatHistoryService.saveMessages(updatedMessages);
        return;
      } catch (e) {
        final errMsg = AiChatMessage(
          text: '⚠️ تعذر تعديل الخطة حالياً: $e',
          isUser: false,
        );
        final updatedMessages = [...state.messages, errMsg];
        state = state.copyWith(messages: updatedMessages, isProcessing: false);
        await AiChatHistoryService.saveMessages(updatedMessages);
        return;
      }
    }

    state = state.copyWith(
      messages: currentMessages,
      isProcessing: true,
      statusMessage: 'جاري فحص المخزون والتحليل السريري والتنقل الذكي...',
    );
    await AiChatHistoryService.saveMessages(currentMessages);

    try {
      final answer = await GeminiOnlineAiService.askAi(
        prompt: cleanQ,
        chatHistory: currentMessages,
      );

      final actions = AiChatHistoryService.parseActions(answer);
      final aiMsg = AiChatMessage(
        text: answer,
        isUser: false,
        actions: actions,
      );

      final updatedMessages = [...state.messages, aiMsg];
      state = state.copyWith(
        messages: updatedMessages,
        isProcessing: false,
      );
      await AiChatHistoryService.saveMessages(updatedMessages);
    } catch (e) {
      final errorMsg = AiChatMessage(
        text: '⚠️ تعذر إكمال الاستعلام عبر الذكاء الاصطناعي: $e\nيرجى التأكد من اتصال الإنترنت أو المحاولة مجدداً.',
        isUser: false,
      );
      final updatedMessages = [...state.messages, errorMsg];
      state = state.copyWith(
        messages: updatedMessages,
        isProcessing: false,
      );
      await AiChatHistoryService.saveMessages(updatedMessages);
    }
  }

  /// إعادة قراءة صورة مستند محدد بزاوية دوران جديدة (90°/180°/270°) عبر Gemini 4 Hydrogen
  Future<void> reScanPlanTask(int taskIndex, {int? rotationDegrees}) async {
    final plan = state.activePlan;
    if (plan == null || state.isProcessing || state.isExecutingPlan) return;

    state = state.copyWith(
      isProcessing: true,
      statusMessage: '🔄 جاري إعادة قراءة الصورة #$taskIndex بدقة Gemini 4 Hydrogen...',
    );

    try {
      final orchestrator = sl<PharmaAgentOrchestrator>();
      final res = await orchestrator.reScanTaskImage(
        plan: plan,
        taskIndex: taskIndex,
        rotationDegrees: rotationDegrees,
        onProgress: (step) => state = state.copyWith(statusMessage: step),
      );
      final aiMsg = AiChatMessage(text: res.reply, isUser: false);
      final updatedMessages = [...state.messages, aiMsg];
      state = state.copyWith(
        messages: updatedMessages,
        activePlan: res.updatedPlan,
        isProcessing: false,
      );
      await AiChatHistoryService.saveMessages(updatedMessages);
    } catch (e) {
      final errMsg = AiChatMessage(text: '⚠️ تعذرت إعادة القراءة: $e', isUser: false);
      final updatedMessages = [...state.messages, errMsg];
      state = state.copyWith(messages: updatedMessages, isProcessing: false);
      await AiChatHistoryService.saveMessages(updatedMessages);
    }
  }

  /// تفعيل/استثناء مستند معين داخل خطة الوكيل قبل الموافقة
  void togglePlanTask(int taskIndex) {
    final plan = state.activePlan;
    if (plan == null || state.isExecutingPlan) return;
    final tasks = plan.tasks.map((t) {
      final copy = t.copy();
      if (copy.index == taskIndex) {
        copy.enabled = !copy.enabled;
      }
      return copy;
    }).toList();
    state = state.copyWith(activePlan: plan.copyWith(tasks: tasks));
  }

  /// إلغاء خطة الوكيل الحالية دون أي تعديل على قاعدة البيانات
  Future<void> cancelActivePlan() async {
    if (state.activePlan == null || state.isExecutingPlan) return;
    final msg = AiChatMessage(
      text: '🛑 تم إلغاء خطة الوكيل الذكي بناءً على طلبك ولم يتم تعديل أي بيانات في المخزون أو الحسابات.',
      isUser: false,
    );
    final updatedMessages = [...state.messages, msg];
    state = state.copyWith(
      messages: updatedMessages,
      clearPlan: true,
    );
    await AiChatHistoryService.saveMessages(updatedMessages);
  }

  /// المرحلة 3: موافقة المدير وتنفيذ الخطة فعلياً (محمي بقفل أمني Admin-Only)
  Future<void> approveAndExecutePlan({
    required int actingUserId,
    required AppRole actingRole,
  }) async {
    final plan = state.activePlan;
    if (plan == null || state.isExecutingPlan) return;

    state = state.copyWith(
      isProcessing: true,
      isExecutingPlan: true,
      statusMessage: '🔒 جاري التحقق من صلاحية المدير وتنفيذ المهام خطوة بخطوة...',
    );

    try {
      final orchestrator = sl<PharmaAgentOrchestrator>();
      final res = await orchestrator.executeApprovedPlan(
        plan: plan,
        actingUserId: actingUserId,
        actingRole: actingRole,
        onProgress: (step) {
          state = state.copyWith(statusMessage: step);
        },
      );

      final actions = AiChatHistoryService.parseActions(res.summaryReport);
      final reportMsg = AiChatMessage(
        text: res.summaryReport,
        isUser: false,
        actions: actions,
      );

      final updatedMessages = [...state.messages, reportMsg];
      state = state.copyWith(
        messages: updatedMessages,
        isProcessing: false,
        isExecutingPlan: false,
        clearPlan: true,
      );
      await AiChatHistoryService.saveMessages(updatedMessages);
    } catch (e) {
      final errMsg = AiChatMessage(
        text: '⚠️ لم يكتمل التنفيذ: $e\nيمكنك تعديل البيانات الناقصة في المحادثة ثم إعادة الضغط على موافقة المدير.',
        isUser: false,
      );
      final updatedMessages = [...state.messages, errMsg];
      state = state.copyWith(
        messages: updatedMessages,
        isProcessing: false,
        isExecutingPlan: false,
      );
      await AiChatHistoryService.saveMessages(updatedMessages);
    }
  }

  /// مسح سجل المحادثات والبدء من جديد
  Future<void> clearChat() async {
    state = state.copyWith(isProcessing: true, clearPlan: true);
    await AiChatHistoryService.clearHistory();
    final fresh = await AiChatHistoryService.loadMessages();
    state = AiChatState(messages: fresh, isProcessing: false);
  }

  /// تحديث حالة الأمر بأنه تم تنفيذه
  Future<void> markActionExecuted(String messageId, int actionIndex) async {
    final updated = state.messages.map((m) {
      if (m.id == messageId && actionIndex < m.actions.length) {
        m.actions[actionIndex].isExecuted = true;
      }
      return m;
    }).toList();
    state = state.copyWith(messages: updated);
    await AiChatHistoryService.saveMessages(updated);
  }
}

final aiChatNotifierProvider =
    NotifierProvider<AiChatNotifier, AiChatState>(() => AiChatNotifier());
