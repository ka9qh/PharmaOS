// استوديو الوكيل والمستشار الصيدلاني الذكي الموحد (PharmaOS Autonomous Agent & Copilot)
// يدعم:
// 1. الاستشارات الطبية والدوائية السريرية وبدائل الأدوية المتوفرة بالمخزون.
// 2. التنقل التفاعلي الذكي لجميع أقسام النظام الـ 7 بأزرار فتح مباشرة.
// 3. وكيل تنفيذي متعدد الخطوات (للمدير فقط وبعد موافقته الصريحة):
//    رفع عدة صور (فواتير شراء مطبوعة أو بخط اليد، كشوفات حساب، ديون قديمة) ←
//    تحليل وفرز واكتشاف النواقص وسؤال المدير ← تعديل تفاعلي بالدردشة ←
//    موافقة المدير ← ترحيل ذرّي للمخزون وحسابات الموردين والعملاء والأرشيف.

import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/ai/presentation/providers/ai_chat_provider.dart';
import '../../features/ai/presentation/widgets/ai_chat_widget.dart';
import '../../features/auth/presentation/providers/auth_provider.dart';
import '../security/role_guard.dart';
import '../services/connectivity_monitor_service.dart';

class FloatingAiDialog extends ConsumerStatefulWidget {
  final String? initialMessage;

  const FloatingAiDialog({super.key, this.initialMessage});

  static void show(BuildContext context, {String? initialMessage}) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => FloatingAiDialog(initialMessage: initialMessage),
    );
  }

  @override
  ConsumerState<FloatingAiDialog> createState() => _FloatingAiDialogState();
}

class _FloatingAiDialogState extends ConsumerState<FloatingAiDialog> {
  final _textController = TextEditingController();
  final _scrollController = ScrollController();

  final List<String> _quickSuggestions = [
    'أين أجد مرتجعات الموردين؟',
    'كيف أعدل كلمة مرور موظف؟',
    'أين مطابقة الجرد وضمار المحل؟',
    'كم مبيعات وأرباح اليوم؟',
    'ما هي النواقص التي نفدت؟',
    'افتح الاستيراد الذكي للفواتير بالـ AI',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.initialMessage != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _sendMessage(widget.initialMessage);
      });
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _sendMessage([String? customText]) {
    final text = (customText ?? _textController.text).trim();
    if (text.isEmpty) return;

    ref.read(aiChatNotifierProvider.notifier).send(text);
    _textController.clear();
    _scrollToBottom();
  }

  Future<void> _pickAndAnalyzeDocuments(bool isAdmin) async {
    if (!isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('🔒 ميزة رفع الصور وتنفيذ مهام الوكيل التنفيذي متاحة للمدير (Admin/Owner) فقط.'),
          backgroundColor: Color(0xFFDC2626),
        ),
      );
      return;
    }

    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        dialogTitle: 'اختر صورة أو عدة صور (فواتير شراء / كشوفات حساب / ديون)',
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
      );
      if (result == null || result.files.isEmpty) return;

      final files = result.files
          .where((f) => f.path != null && f.path!.isNotEmpty)
          .map((f) => File(f.path!))
          .where((f) => f.existsSync())
          .toList();
      if (files.isEmpty) return;

      _scrollToBottom();
      await ref.read(aiChatNotifierProvider.notifier).analyzeFilesWithAgent(files);
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر فتح منتقي الملفات: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _approveAndExecute() async {
    final user = ref.read(authNotifierProvider).user;
    if (user == null || !RoleGuard.isAdminRole(user.role)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('🔒 مرفوض أمنياً: تنفيذ المهام المالية والمخزنية متاح للمدير فقط.'),
          backgroundColor: Color(0xFFDC2626),
        ),
      );
      return;
    }

    await ref.read(aiChatNotifierProvider.notifier).approveAndExecutePlan(
          actingUserId: user.id,
          actingRole: user.role,
        );
    _scrollToBottom();
  }

  Future<void> _showTaskInspectionDialog(AgentDocumentTask task) async {
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          child: SizedBox(
            width: 1020,
            height: 680,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFF0F172A),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.fact_check_rounded, color: Color(0xFF2DD4BF)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'معاينة تفصيلية للمستند #${task.index} — ${task.taskTypeLabelAr} (${task.partyName.isEmpty ? "جهة غير محددة" : task.partyName})',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ),
                      if (task.imageFile != null)
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            ref.read(aiChatNotifierProvider.notifier).reScanPlanTask(task.index);
                            _scrollToBottom();
                          },
                          icon: const Icon(Icons.rotate_right_rounded, color: Color(0xFF2DD4BF), size: 18),
                          label: const Text('تدوير 90° وإعادة قراءة AI', style: TextStyle(color: Colors.white, fontSize: 12)),
                        ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Row(
                    children: [
                      // الصورة الأصلية النقية مع التكبير
                      if (task.imageFile != null && task.imageFile!.existsSync())
                        Expanded(
                          flex: 4,
                          child: Container(
                            color: const Color(0xFF1E293B),
                            child: InteractiveViewer(
                              minScale: 0.5,
                              maxScale: 5.0,
                              child: Center(
                                child: RotatedBox(
                                  quarterTurns: (task.rotationDegrees ~/ 90) % 4,
                                  child: Image.file(task.imageFile!, fit: BoxFit.contain),
                                ),
                              ),
                            ),
                          ),
                        ),
                      // الجدول الكامل + النص الموضّح AI
                      Expanded(
                        flex: 6,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (task.finalBalanceInWords.trim().isNotEmpty)
                                Container(
                                  width: double.infinity,
                                  margin: const EdgeInsets.only(bottom: 12),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF0FDFA),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0xFF99F6E4)),
                                  ),
                                  child: Text(
                                    '✍️ تفقيد المبلغ بالحروف: ${task.finalBalanceInWords}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F766E)),
                                  ),
                                ),
                              if (task.statementRows.isNotEmpty) ...[
                                Text(
                                  'جدول حركات كشف الحساب (${task.statementRows.length} حركة):',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                                ),
                                const SizedBox(height: 8),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: DataTable(
                                    headingRowHeight: 34,
                                    dataRowMinHeight: 30,
                                    dataRowMaxHeight: 42,
                                    columnSpacing: 14,
                                    headingRowColor: WidgetStateProperty.all(const Color(0xFF0F766E)),
                                    columns: const [
                                      DataColumn(label: Text('#', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('التاريخ', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('المستند', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('الرقم', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('البيان', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('مدين', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('دائن', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                    ],
                                    rows: task.statementRows.asMap().entries.map((e) {
                                      final r = e.value;
                                      return DataRow(
                                        cells: [
                                          DataCell(Text('${e.key + 1}')),
                                          DataCell(Text(r.docDate)),
                                          DataCell(Text(r.docType)),
                                          DataCell(Text(r.docNumber.isEmpty ? '-' : r.docNumber)),
                                          DataCell(Text(r.description)),
                                          DataCell(Text(r.debit > 0 ? r.debit.toStringAsFixed(0) : '-', style: const TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold))),
                                          DataCell(Text(r.credit > 0 ? r.credit.toStringAsFixed(0) : '-', style: const TextStyle(color: Color(0xFF059669), fontWeight: FontWeight.bold))),
                                        ],
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ],
                              if (task.purchaseItems.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Text(
                                  'أصناف فاتورة الشراء (${task.purchaseItems.length} صنف):',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                                ),
                                const SizedBox(height: 8),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: DataTable(
                                    headingRowHeight: 34,
                                    headingRowColor: WidgetStateProperty.all(const Color(0xFF2563EB)),
                                    columns: const [
                                      DataColumn(label: Text('#', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('الصنف', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('الكمية', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('البونص', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('التكلفة', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('البيع', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                      DataColumn(label: Text('الصلاحية', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                                    ],
                                    rows: task.purchaseItems.asMap().entries.map((e) {
                                      final it = e.value;
                                      return DataRow(
                                        cells: [
                                          DataCell(Text('${e.key + 1}')),
                                          DataCell(Text(it.name)),
                                          DataCell(Text('${it.qty}')),
                                          DataCell(Text('${it.bonusQty}')),
                                          DataCell(Text(it.unitCost.toStringAsFixed(0))),
                                          DataCell(Text(it.packSellingPrice.toStringAsFixed(0))),
                                          DataCell(Text(it.expiryDate.isEmpty ? '-' : it.expiryDate)),
                                        ],
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ],
                              if (task.clarifiedTranscript.trim().isNotEmpty) ...[
                                const SizedBox(height: 16),
                                const Text(
                                  '✨ النص الموضّح بالذكاء الاصطناعي (Gemini 4 Hydrogen):',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: Color(0xFF0F766E)),
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0xFFE2E8F0)),
                                  ),
                                  child: SelectableText(
                                    task.clarifiedTranscript,
                                    style: const TextStyle(fontSize: 12.5, height: 1.6),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 180), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _confirmClearChat() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.delete_outline, color: Colors.red),
            SizedBox(width: 8),
            Text('مسح سجل الدردشة'),
          ],
        ),
        content: const Text('هل تريد مسح سجل المحادثات السابقة والبدء من جديد؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () {
              Navigator.pop(ctx);
              ref.read(aiChatNotifierProvider.notifier).clearChat();
            },
            child: const Text('مسح'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(aiChatNotifierProvider);
    final currentUser = ref.watch(authNotifierProvider).user;
    final isAdmin = currentUser != null && RoleGuard.isAdminRole(currentUser.role);
    final hasActivePlan = state.activePlan != null && state.activePlan!.status == 'draft_awaiting_approval';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
        child: Container(
          width: 960,
          height: 740,
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                  ),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0D9488), Color(0xFF2563EB)],
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.auto_awesome, color: Colors.white, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Flexible(
                                child: Text(
                                  'الوكيل والمستشار الصيدلاني الذكي (Gemini 4 Hydrogen)',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: isAdmin
                                      ? const Color(0xFF10B981).withOpacity(0.22)
                                      : Colors.white.withOpacity(0.12),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isAdmin ? const Color(0xFF34D399) : Colors.white30,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      isAdmin ? Icons.verified_user_rounded : Icons.lock_outline_rounded,
                                      size: 12,
                                      color: isAdmin ? const Color(0xFF6EE7B7) : Colors.white70,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      isAdmin ? 'وضع المدير: تنفيذ المهام مفعّل' : 'استشارة وتنقل فقط',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: isAdmin ? const Color(0xFF6EE7B7) : Colors.white70,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          ValueListenableBuilder<bool>(
                            valueListenable: ConnectivityMonitorService.isOnlineNotifier,
                            builder: (_, isOnline, __) => Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isOnline
                                        ? const Color(0xFF10B981).withValues(alpha: 0.2)
                                        : const Color(0xFFF59E0B).withValues(alpha: 0.22),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isOnline ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.circle,
                                        size: 7,
                                        color: isOnline ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        isOnline ? 'متصل بجيمناي مباشر (Gemini Live)' : 'وضع الأوفلاين (المساعد المحلي)',
                                        style: TextStyle(
                                          color: isOnline ? const Color(0xFF6EE7B7) : const Color(0xFFFDE68A),
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Text(
                                    'تحليل الفواتير والكشوفات (حتى بخط اليد) والاستشارات والتنفيذ بعد موافقة المدير',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_sweep_outlined, color: Colors.white70),
                      tooltip: 'مسح سجل الدردشة',
                      onPressed: _confirmClearChat,
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),

              // Suggestions & Agent Upload Chips
              Container(
                height: 48,
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _quickSuggestions.length + 1,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (ctx, idx) {
                    if (idx == 0) {
                      return ActionChip(
                        avatar: const Icon(Icons.add_photo_alternate_rounded, size: 15, color: Colors.white),
                        label: const Text(
                          'رفع صور فواتير / كشوفات / ديون للوكيل',
                          style: TextStyle(fontSize: 11.5, color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                        backgroundColor: isAdmin ? const Color(0xFF0D9488) : const Color(0xFF64748B),
                        side: BorderSide.none,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        onPressed: state.isProcessing ? null : () => _pickAndAnalyzeDocuments(isAdmin),
                      );
                    }
                    final suggestion = _quickSuggestions[idx - 1];
                    return ActionChip(
                      avatar: const Icon(Icons.flash_on, size: 14, color: Color(0xFF0D9488)),
                      label: Text(suggestion, style: const TextStyle(fontSize: 11)),
                      backgroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      onPressed: state.isProcessing ? null : () => _sendMessage(suggestion),
                    );
                  },
                ),
              ),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),

              // Messages List
              Expanded(
                child: ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  itemCount: state.messages.length,
                  itemBuilder: (ctx, idx) => ChatBubble(message: state.messages[idx]),
                ),
              ),

              // Active Agent Execution Plan Card (بانتظار مراجعة وموافقة المدير)
              if (hasActivePlan)
                _AgentExecutionPlanCard(
                  plan: state.activePlan!,
                  isAdmin: isAdmin,
                  isBusy: state.isProcessing || state.isExecutingPlan,
                  onToggleTask: (idx) => ref.read(aiChatNotifierProvider.notifier).togglePlanTask(idx),
                  onInspectTask: (task) => _showTaskInspectionDialog(task),
                  onRotateAndRescan: (idx) {
                    ref.read(aiChatNotifierProvider.notifier).reScanPlanTask(idx);
                    _scrollToBottom();
                  },
                  onCancel: () => ref.read(aiChatNotifierProvider.notifier).cancelActivePlan(),
                  onApproveAndExecute: _approveAndExecute,
                ),

              // Loading / Thinking indicator
              if (state.isProcessing)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF2563EB)),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          state.statusMessage ?? 'جاري التفكير وفحص المخزون والتحليل الذكي...',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: Color(0xFF1E40AF)),
                        ),
                      ),
                    ],
                  ),
                ),

              // Input Bar
              Container(
                padding: const EdgeInsets.all(12),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(20)),
                ),
                child: Row(
                  children: [
                    Tooltip(
                      message: isAdmin
                          ? 'رفع صورة أو عدة صور (فواتير شراء / كشوفات حساب / ديون) للوكيل الذكي'
                          : 'رفع الصور للتنفيذ متاح للمدير فقط',
                      child: InkWell(
                        onTap: state.isProcessing ? null : () => _pickAndAnalyzeDocuments(isAdmin),
                        borderRadius: BorderRadius.circular(24),
                        child: Container(
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: isAdmin ? const Color(0xFFCCFBF1) : const Color(0xFFF1F5F9),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isAdmin ? const Color(0xFF0D9488) : const Color(0xFFCBD5E1),
                            ),
                          ),
                          child: Icon(
                            Icons.add_photo_alternate_rounded,
                            color: isAdmin ? const Color(0xFF0F766E) : Colors.grey.shade500,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        decoration: InputDecoration(
                          hintText: hasActivePlan
                              ? 'اكتب تعديلاً أو إجابة للوكيل (مثلاً: المورد في 1 هو ... ورقم الفاتورة ... وسعّر 25%)...'
                              : 'اسأل عن أي دواء، أو ارفع صور فواتير وكشوفات ليحللها الوكيل ويرتبها...',
                          hintStyle: TextStyle(fontSize: 13, color: Colors.grey.shade500),
                          filled: true,
                          fillColor: const Color(0xFFF1F5F9),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onSubmitted: (_) => _sendMessage(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        shape: const CircleBorder(),
                        padding: const EdgeInsets.all(12),
                      ),
                      onPressed: state.isProcessing ? null : () => _sendMessage(),
                      child: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AgentExecutionPlanCard extends StatelessWidget {
  final AgentExecutionPlan plan;
  final bool isAdmin;
  final bool isBusy;
  final ValueChanged<int> onToggleTask;
  final ValueChanged<AgentDocumentTask> onInspectTask;
  final ValueChanged<int> onRotateAndRescan;
  final VoidCallback onCancel;
  final VoidCallback onApproveAndExecute;

  const _AgentExecutionPlanCard({
    required this.plan,
    required this.isAdmin,
    required this.isBusy,
    required this.onToggleTask,
    required this.onInspectTask,
    required this.onRotateAndRescan,
    required this.onCancel,
    required this.onApproveAndExecute,
  });

  @override
  Widget build(BuildContext context) {
    final enabledCount = plan.enabledTasks.length;
    final hasMissing = plan.hasMissingRequiredData;

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 4, 14, 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: hasMissing ? const Color(0xFFF59E0B) : const Color(0xFF0D9488),
          width: 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Plan Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: hasMissing ? const Color(0xFFFFFBEB) : const Color(0xFFF0FDFA),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
            ),
            child: Row(
              children: [
                Icon(
                  hasMissing ? Icons.fact_check_outlined : Icons.verified_rounded,
                  size: 18,
                  color: hasMissing ? const Color(0xFFD97706) : const Color(0xFF0F766E),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'خطة تنفيذ الوكيل الذكي ($enabledCount من ${plan.tasks.length} مستند محدد)',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: Color(0xFF0F172A)),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: hasMissing ? const Color(0xFFFEF3C7) : const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    hasMissing ? '⚠️ توجد نواقص للتأكيد' : '✅ جاهز لاعتماد المدير',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                      color: hasMissing ? const Color(0xFFB45309) : const Color(0xFF15803D),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Tasks List (scrollable max height 140)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 140),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              itemCount: plan.tasks.length,
              separatorBuilder: (_, __) => const Divider(height: 8, color: Color(0xFFF1F5F9)),
              itemBuilder: (ctx, i) {
                final t = plan.tasks[i];
                final details = t.taskType == 'purchase_invoice'
                    ? '${t.purchaseItems.length} صنف • الإجمالي: ${t.computedTotal.toStringAsFixed(0)} ${t.currencyCode} • ${t.payCash ? 'نقدي' : 'آجل'}'
                    : t.taskType == 'supplier_statement'
                        ? '${t.statementRows.length} حركة • صافي: ${t.computedTotal.toStringAsFixed(0)} ${t.currencyCode}'
                        : 'المبلغ: ${t.computedTotal.toStringAsFixed(0)} ${t.currencyCode}';

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Checkbox(
                      value: t.enabled,
                      onChanged: isBusy ? null : (_) => onToggleTask(t.index),
                      visualDensity: VisualDensity.compact,
                      activeColor: const Color(0xFF0D9488),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '#${t.index} ${t.taskTypeLabelAr}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF0F172A)),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: t.partyName.trim().isEmpty
                                        ? const Color(0xFFFEE2E2)
                                        : (t.isNewParty ? const Color(0xFFFEF3C7) : const Color(0xFFDCFCE7)),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    t.partyName.trim().isEmpty
                                        ? 'الجهة غير محددة'
                                        : '${t.partyName}${t.isNewParty ? ' (جديد)' : ''}',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      color: t.partyName.trim().isEmpty
                                          ? const Color(0xFFB91C1C)
                                          : (t.isNewParty ? const Color(0xFFB45309) : const Color(0xFF166534)),
                                    ),
                                  ),
                                ),
                                if (t.invoiceNumber.trim().isNotEmpty)
                                  Text(
                                    'فاتورة #${t.invoiceNumber}',
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                  ),
                                Text(
                                  details,
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF0F766E), fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                            if (t.missingFields.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  '⚠️ ${t.missingFields.join(' • ')}',
                                  style: const TextStyle(fontSize: 10.5, color: Color(0xFFB45309)),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Tooltip(
                      message: 'عرض الصورة الأصلية والجدول الكامل والنص الموضّح',
                      child: OutlinedButton.icon(
                        onPressed: () => onInspectTask(t),
                        icon: const Icon(Icons.table_view_rounded, size: 14),
                        label: const Text('الجدول والصورة', style: TextStyle(fontSize: 11)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF0F766E),
                          side: const BorderSide(color: Color(0xFF99F6E4)),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ),
                    if (t.imageFile != null) ...[
                      const SizedBox(width: 4),
                      Tooltip(
                        message: 'تدوير الصورة 90° وإعادة القراءة عبر Gemini 4 Hydrogen',
                        child: IconButton(
                          onPressed: isBusy ? null : () => onRotateAndRescan(t.index),
                          icon: const Icon(Icons.rotate_right_rounded, size: 17, color: Color(0xFF2563EB)),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),

          // Approval Action Footer
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(12)),
            ),
            child: isAdmin
                ? Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'يمكنك التعديل عبر الدردشة بالأسفل، ولن يتم حفظ أي شيء قبل موافقتك.',
                          style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: isBusy ? null : onCancel,
                        icon: const Icon(Icons.close, size: 15),
                        label: const Text('إلغاء الخطة', style: TextStyle(fontSize: 12)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFDC2626),
                          side: const BorderSide(color: Color(0xFFFCA5A5)),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: (isBusy || enabledCount == 0) ? null : onApproveAndExecute,
                        icon: const Icon(Icons.check_circle_rounded, size: 16),
                        label: Text(
                          'موافقة المدير وتنفيذ الخطة ($enabledCount)',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        ),
                      ),
                    ],
                  )
                : const Row(
                    children: [
                      Icon(Icons.lock_rounded, size: 16, color: Color(0xFFDC2626)),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'تنفيذ خطط الوكيل الذكي وترحيل الفواتير والمخزون مسموح للمدير (Admin/Owner) فقط.',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFFDC2626)),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
