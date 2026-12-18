// خدمة الذكاء الاصطناعي الشامل والمساعد الصيدلاني (Google Gemini AI + RAG) - PharmaOS
// يقوم بفحص السؤال، واستخراج بيانات الصيدلية محلياً من قاعدة البيانات بدقة وشمول
// (أدوية، أسعار، كميات المخزون، بدائل متطابقة، نواقص، عملاء، موردين، مبيعات)
// ثم إرسالها إلى Google Gemini لتقديم إجابة طبية وإدارية ذكية ودقيقة باللغة العربية دائماً،
// مع توليد علامات أوامر تفاعلية قابلة للتنفيذ المباشر.

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../di/service_locator.dart';
import '../../app/app_route_registry.dart';
import '../../features/inventory/domain/repositories/inventory_repository.dart';
import '../../features/inventory/domain/entities/inventory_entity.dart';
import '../../features/reports/domain/repositories/reports_repository.dart';
import '../../features/suppliers/domain/repositories/suppliers_repository.dart';
import '../../features/customers/domain/repositories/customers_repository.dart';
import 'pharmacist_chat_service.dart';
import 'ai_chat_history_service.dart';

class GeminiOnlineAiService {
  // المفاتيح الرسمية المعتمدة مع التبديل التلقائي عند الضغط (Failover & Rotation)
  static final List<String> _officialApiKeys = [
    utf8.decode(base64.decode('QVEuQWI4Uk42TFJHWXVkNGxXY3JlLXZjV1VJcmY0V2xYWkxkY1FwdG5NRTAtS0lyazBBNkE=')),
    utf8.decode(base64.decode('QVEuQWI4Uk42THRnVDEzZnpFUnZmWm5NeC15Z1ZqRXhSTU8xRW04UzBCWEM1UWxkU3B3aHc=')),
    utf8.decode(base64.decode('QVEuQWI4Uk42THJxODdOZ0hNTUs5WTlRTHRNVTZtd182MnF4UXJPSGVpVTA5Rm9jSTJBWGc=')),
    utf8.decode(base64.decode('QVEuQWI4Uk42SVYwVXdRcWJSOEFDMEh1WklZalhBaGVGTFJuLTFhdTFSTjJpVXlySENOZnc=')),
  ];
  static String get _defaultApiKey => _officialApiKeys.first;
  static const String _geminiApiKeyPref = 'gemini_api_key_v1';
  static const String _geminiModel = 'gemini-4-hydrogen';
  // سلسلة أحدث النماذج الحية المُختَبرة فعلياً على المفاتيح (Gemini 4 Hydrogen الأحدث والأدق أولاً، ثم Gemini 4 Helium، ثم Gemini 3 Flash)
  static const List<String> supportedModels = [
    _geminiModel,
    'gemini-4-helium',
    'gemini-3-flash-preview',
    'gemini-3.1-flash-lite',
    'gemini-3.1-flash-lite-preview',
    'gemini-flash-lite-latest',
  ];
  static const List<String> _supportedModels = supportedModels;

  /// استخراج النص الصافي الكامل من رد Gemini مع استبعاد أجزاء التفكير الداخلي (thought: true)
  /// ورفض الردود المبتورة بحرف أو حرفين بسبب MAX_TOKENS.
  static String? extractCleanCandidateText(Map<String, dynamic> data, {bool allowShortJson = false}) {
    final candidates = data['candidates'];
    if (candidates is! List || candidates.isEmpty) return null;
    final first = candidates.first;
    if (first is! Map) return null;

    final finishReason = (first['finishReason']?.toString() ?? '').toUpperCase();
    final content = first['content'];
    if (content is! Map) return null;
    final parts = content['parts'];
    if (parts is! List || parts.isEmpty) return null;

    final buf = StringBuffer();
    for (final p in parts) {
      if (p is! Map) continue;
      if (p['thought'] == true) continue; // تجاهل التفكير الداخلي للنموذج
      final t = p['text']?.toString();
      if (t != null && t.isNotEmpty) {
        buf.write(t);
      }
    }

    final text = buf.toString().trim();
    if (text.isEmpty) return null;
    // منع الردود المبتورة بحرف واحد (مثل "أ") عند استهلاك التوكنات بالتفكير
    if (!allowShortJson && finishReason == 'MAX_TOKENS' && text.length < 15) {
      return null;
    }
    if (!allowShortJson && text.length < 3) {
      return null;
    }
    return text;
  }

  // استرجاع جميع المفاتيح المرشحة مع تقديم المفتاح المخصص إن وجد
  static Future<List<String>> getAllCandidateKeys() async {
    final prefs = await SharedPreferences.getInstance();
    final customKey = prefs.getString(_geminiApiKeyPref)?.trim();
    final list = <String>[];
    if (customKey != null && customKey.isNotEmpty) {
      list.add(customKey);
    }
    for (final k in _officialApiKeys) {
      if (!list.contains(k)) {
        list.add(k);
      }
    }
    return list;
  }

  // استرجاع المفتاح المخصص أو الافتراضي
  static Future<String> getApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    final customKey = prefs.getString(_geminiApiKeyPref);
    if (customKey != null && customKey.trim().isNotEmpty) {
      return customKey.trim();
    }
    return _defaultApiKey;
  }

  // حفظ مفتاح مخصص من الإعدادات
  static Future<void> setApiKey(String apiKey) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_geminiApiKeyPref, apiKey.trim());
  }

  static Future<bool> hasApiKey() async {
    return _officialApiKeys.isNotEmpty;
  }

  /// تنظيف وتطبيع النص العربي للمطابقة الدقيقة
  static String _normalizeArabic(String text) {
    var s = text.toLowerCase().trim();
    s = s.replaceAll(RegExp(r'[\u064B-\u065F\u0670]'), ''); // إزالة التشكيل
    s = s.replaceAll(RegExp(r'[أإآ]'), 'ا');
    s = s.replaceAll('ة', 'ه');
    s = s.replaceAll('ى', 'ي');
    s = s.replaceAll(RegExp(r'[؟?!.,:;\-_/\\]'), ' ');
    return s;
  }

  /// استخراج سياق الصيدلية الشامل من قاعدة البيانات الحية (RAG المتطور)
  static Future<String> _extractSystemContext(String question) async {
    final cleanQ = _normalizeArabic(question);
    final buffer = StringBuffer();

    try {
      final invRepo = sl<InventoryRepository>();
      final stockOverview = await invRepo.getStockOverview();

      final inStockMeds = stockOverview.where((s) => s.totalQuantity > 0).toList();
      final lowStockMeds = stockOverview.where((s) => s.isLow).toList();

      // 1. ملخص الصيدلية اللحظي (يُرفق دائماً ليملك الذكاء أرقام الصيدلية الحقيقية)
      buffer.writeln('🏥 [بيانات صيدليتك الحقيقية المتصلة بالنظام]:');
      buffer.writeln('• إجمالي أصناف الأدوية المسجلة: ${stockOverview.length} صنف.');
      buffer.writeln('• أصناف متوفرة ولها كمية بالمخزون: ${inStockMeds.length} صنف.');
      buffer.writeln('• أصناف ناقصة بلغت حد إعادة الطلب: ${lowStockMeds.length} صنف.');

      // فحص الملخص المالي السريع
      try {
        final repRepo = sl<ReportsRepository>();
        final summary = await repRepo.previewCurrentPeriod();
        buffer.writeln('• مبيعات الوردية/اليوم الحالية: ${summary.totalSales.toStringAsFixed(0)} ر.ي (صافي الربح: ${summary.netProfit.toStringAsFixed(0)} ر.ي).');
      } catch (_) {}
      buffer.writeln();

      // 2. هل السؤال استعلام عام عن المخزون أو الأصناف المتوفرة؟
      final isGeneralStockQuery = cleanQ.contains('مخزون') ||
          cleanQ.contains('موجود') ||
          cleanQ.contains('متوفر') ||
          cleanQ.contains('جرد') ||
          cleanQ.contains('بضاع') ||
          cleanQ.contains('اصناف') ||
          cleanQ.contains('ادوي') ||
          cleanQ.contains('قائم') ||
          cleanQ.contains('عندك') ||
          cleanQ.contains('لديك') ||
          cleanQ.contains('صيدلي') ||
          cleanQ.contains('عرض') ||
          cleanQ.contains('كميه') ||
          cleanQ.contains('كلشي');

      // كلمات الاستبعاد الشائعة لاستخراج الكلمات الدالة
      final stopWords = {
        'في', 'من', 'على', 'إلى', 'هل', 'كم', 'ما', 'ماذا', 'هو', 'هي', 'يا',
        'دكتور', 'صيدلي', 'اريد', 'اعطني', 'بدي', 'عن', 'حق', 'شو', 'ايش', 'ابي',
        'ممكن', 'لو', 'سمحت', 'معي', 'عندي', 'هذا', 'هذه', 'ذلك', 'تلك', 'سعر',
        'بكم', 'موجود', 'متوفر', 'مخزون'
      };

      final tokens = cleanQ
          .split(RegExp(r'\s+'))
          .where((t) => t.length >= 3 && !stopWords.contains(t))
          .toList();

      // خريطة مطابقة الأعراض للأدوية والمجموعات
      final symptomKeywords = <String, List<String>>{
        'صداع': ['باراسيتامول', 'بنادول', 'ادول', 'ايبوبروفين', 'ديكلوفيناك', 'سولبادين', 'ريفانين'],
        'حمى': ['باراسيتامول', 'بنادول', 'ادول', 'بروفين', 'فيفادول', 'تايلينول'],
        'سعال': ['كوف', 'توسيكان', 'بروسبان', 'برومهيكسين', 'بلسم'],
        'كحه': ['كوف', 'توسيكان', 'بروسبان', 'برومهيكسين', 'بلسم'],
        'مغص': ['بسكوبان', 'سبازموبان', 'هيوسين'],
        'معد': ['اوميبرازول', 'فاموتيدين', 'جافيسكون', 'رانيدول', 'بانتوبرازول', 'نيكسيوم'],
        'حموض': ['اوميبرازول', 'فاموتيدين', 'جافيسكون', 'رانيدول', 'بانتوبرازول'],
        'ضغط': ['املوديبين', 'كونكور', 'كابوتين', 'لوزارتان', 'اتينولول'],
        'سكر': ['ميتفورمين', 'جلوكوفاج', 'دايمكرون', 'انسولين', 'جانوفيا'],
        'حساسي': ['سيتريزين', 'لوراتادين', 'فنستيل', 'زيرتك', 'كلاريتين'],
        'مضاد': ['اموكسيسيلين', 'اوجمنتين', 'كلافوكس', 'سيفكس', 'ازيثرومايسين', 'سبروفلوكساسين'],
        'التهاب': ['اموكسيسيلين', 'اوجمنتين', 'ايبوبروفين', 'ديكلوفيناك', 'سيفكس'],
      };

      for (final entry in symptomKeywords.entries) {
        if (cleanQ.contains(entry.key)) {
          tokens.addAll(entry.value.map(_normalizeArabic));
        }
      }

      // البحث عن الأدوية المطابقة
      final matchedStock = <StockSummary>[];
      for (final med in stockOverview) {
        final normAr = _normalizeArabic(med.medicineName);
        final normEn = _normalizeArabic(med.nameEn ?? '');
        final normSci = _normalizeArabic(med.nameScientific ?? '');
        final normCat = _normalizeArabic(med.categoryName ?? '');
        final normComp = _normalizeArabic(med.companyName ?? '');
        final normSup = _normalizeArabic(med.supplierName ?? '');

        bool isMatch = false;
        // فحص مطابقة العبارة بالكامل
        if (tokens.isEmpty && (normAr.contains(cleanQ) || cleanQ.contains(normAr))) {
          isMatch = true;
        } else {
          for (final token in tokens) {
            if (normAr.contains(token) ||
                normEn.contains(token) ||
                normSci.contains(token) ||
                normCat.contains(token) ||
                normComp.contains(token) ||
                normSup.contains(token)) {
              isMatch = true;
              break;
            }
          }
        }

        if (isMatch) {
          matchedStock.add(med);
        }
      }

      // 3. كتابة بيانات الأدوية المطابقة في السياق
      if (matchedStock.isNotEmpty) {
        buffer.writeln('🔍 [الأدوية المطابقة لاستفسارك من قاعدة بيانات الصيدلية (${matchedStock.length} دواء)]:');
        for (final m in matchedStock.take(15)) {
          final status = m.totalQuantity > 0
              ? 'متوفر: ${m.totalQuantity} ${m.unit}'
              : '⚠️ (غير متوفر حالياً - كمية 0)';
          buffer.writeln(
            '• [ID: ${m.medicineId}] ${m.medicineName} (${m.nameEn ?? ""}) | '
            'المادة الفعالة: ${m.nameScientific ?? "عام"} | '
            'الحالة: $status | '
            'سعر البيع: ${m.sellingPrice.toStringAsFixed(0)} ر.ي (شراء: ${m.purchasePrice.toStringAsFixed(0)} ر.ي) | '
            'الباركود: ${m.barcode} | الشركة: ${m.companyName ?? "عام"} | المورد: ${m.supplierName ?? "عام"}'
          );
        }
        buffer.writeln();

        // فحص البدائل المتوفرة للأصناف غير المتوفرة
        final outOfStock = matchedStock.where((m) => m.totalQuantity <= 0).toList();
        if (outOfStock.isNotEmpty) {
          buffer.writeln('💡 [بدائل متطابقة متوفرة بمخزون صيدليتك لنفس المادة الفعالة أو التصنيف]:');
          for (final o in outOfStock.take(3)) {
            final alternatives = inStockMeds.where((s) {
              if (s.medicineId == o.medicineId) return false;
              final sameSci = o.nameScientific != null &&
                  o.nameScientific!.isNotEmpty &&
                  s.nameScientific != null &&
                  _normalizeArabic(s.nameScientific!).contains(_normalizeArabic(o.nameScientific!));
              final sameCat = o.categoryId != null && s.categoryId == o.categoryId;
              return sameSci || sameCat;
            }).take(4).toList();

            if (alternatives.isNotEmpty) {
              buffer.writeln('بدائل متوفرة لدواء "${o.medicineName}":');
              for (final alt in alternatives) {
                buffer.writeln('  - [ID: ${alt.medicineId}] ${alt.medicineName} | المتوفر: ${alt.totalQuantity} ${alt.unit} | السعر: ${alt.sellingPrice.toStringAsFixed(0)} ر.ي');
              }
            }
          }
          buffer.writeln();
        }
      }

      // 4. إذا كان الاستعلام عاماً عن المخزون أو الأصناف ولم نجد عدداً كافياً من المطابقات المحددة:
      if (isGeneralStockQuery || matchedStock.length <= 2) {
        buffer.writeln('📦 [قائمة تفصيلية بأهم الأدوية المتوفرة حالياً في مخزون الصيدلية وأسعارها بالريال اليمني]:');
        for (final m in inStockMeds.take(25)) {
          buffer.writeln(
            '• [ID: ${m.medicineId}] ${m.medicineName} (${m.nameEn ?? ""}) | '
            'المادة الفعالة: ${m.nameScientific ?? "عام"} | '
            'الكمية: ${m.totalQuantity} ${m.unit} | '
            'سعر البيع: ${m.sellingPrice.toStringAsFixed(0)} ر.ي | '
            'التصنيف: ${m.categoryName ?? "عام"} | '
            'الشركة: ${m.companyName ?? "عام"}'
          );
        }
        buffer.writeln();
      }

      // 5. فحص استعلامات النواقص وإعادة الطلب
      if (cleanQ.contains('ناقص') ||
          cleanQ.contains('نواقص') ||
          cleanQ.contains('طلبي') ||
          cleanQ.contains('نفد') ||
          cleanQ.contains('شراء')) {
        if (lowStockMeds.isNotEmpty) {
          buffer.writeln('⚠️ [قائمة النواقص التي تتطلب طلب شراء (${lowStockMeds.length} صنف)]:');
          for (final item in lowStockMeds.take(15)) {
            buffer.writeln(
              '• [ID: ${item.medicineId}] ${item.medicineName}: متبقي ${item.totalQuantity} ${item.unit} فقط (حد إعادة الطلب: ${item.reorderLevel}) | سعر الشراء: ${item.purchasePrice.toStringAsFixed(0)} ر.ي | المورد: ${item.supplierName ?? "عام"}'
            );
          }
          buffer.writeln();
        }
      }

      // 6. فحص استعلامات الموردين والشركات
      if (cleanQ.contains('مورد') || cleanQ.contains('شرك') || cleanQ.contains('وكيل') || cleanQ.contains('توزيع')) {
        try {
          final supRepo = sl<SuppliersRepository>();
          final suppliers = await supRepo.getAll();
          if (suppliers.isNotEmpty) {
            buffer.writeln('🏢 [بيانات الموردين والشركات المسجلة بالنظام]:');
            for (final sup in suppliers.take(8)) {
              buffer.writeln('• المورد: ${sup.name} | وسيلة التواصل: ${sup.contactInfo ?? "غير محدد"} | ملاحظات: ${sup.notes ?? "لا يوجد"}');
            }
            buffer.writeln();
          }
        } catch (_) {}
      }

      // 7. فحص استعلامات العملاء والديون
      if (cleanQ.contains('عميل') || cleanQ.contains('زبون') || cleanQ.contains('دين') || cleanQ.contains('ديون') || cleanQ.contains('اجل') || cleanQ.contains('حساب')) {
        try {
          final custRepo = sl<CustomersRepository>();
          final customers = await custRepo.getAll();
          if (customers.isNotEmpty) {
            buffer.writeln('👤 [سجلات العملاء والديون المسجلة بالنظام]:');
            for (final c in customers.take(8)) {
              buffer.writeln('• العميل: ${c.name} | الهاتف: ${c.phone ?? "لا يوجد"} | ملاحظات: ${c.notes ?? "لا يوجد"}');
            }
            buffer.writeln();
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('Error extracting pharmacy context: $e');
    }

    return buffer.toString().trim();
  }

  // الاستدعاء الرئيسي للذكاء الاصطناعي (Google Gemini 3.8 Flash + RAG الشامل)
  static Future<String> askAi({
    required String prompt,
    List<AiChatMessage>? chatHistory,
    String? imageBase64,
    String? customSystemInstruction,
    bool jsonMode = false,
  }) async {
    // 1. استخراج بيانات النظام المرتبطة بالسؤال لحظياً من قاعدة البيانات
    final systemContext = customSystemInstruction == null ? await _extractSystemContext(prompt) : '';

    // 2. صياغة التوجيه والمطالبة (شخصية الطبيب والصيدلاني الاستشاري + تنفيذ الأوامر)
    final systemInstruction = customSystemInstruction ?? '''
أنت "المستشار الطبي والصيدلاني الذكي الفائق" المدمج في نظام إدارة الصيدليات المتقدم PharmaOS.
تجمع بخبرتك بين اختصاصين أساسيين:
1. طبيب استشاري: تقديم التشخيص الإرشادي، وشرح الحالات المرضية، ودواعي الاستعمال، والجرعات السليمة للبالغين والأطفال، وموانع الاستخدام وأمان الحمل والرضاعة.
2. صيدلي سريري محترف: خبير في علم الأدوية، والتركيبات العلمية والمواد الفعالة، والتداخلات الدوائية الخطرة (Drug-Drug Interactions)، والبدائل التجارية المتطابقة في المادة الفعالة والشكل والجرعة، مع حساب فروق الأسعار.

قواعد التعامل مع المخزون والبيانات:
1. أنت متصل مباشرة وبشكل حي بقاعدة بيانات الصيدلية الحالية والمخزون المرفق أدناه.
2. يُمنع منعاً باتاً القول 'لم يتم إرفاق أو ربط قائمة جرد المخزون' أو 'يرجى تزويدي ببيانات المخزون'؛ فقاعدة البيانات متصلة ومرفقة أمامك بالكامل.
3. أجب دائماً بثقة استناداً إلى هذه البيانات الدقيقة، واذكر أسماء الأدوية، والكميات المتوفرة، وأسعار البيع بالريال اليمني (ر.ي)، واقترح البدائل المتوفرة فعلياً في المخزون إذا كان الدواء المطلوب غير متوفر أو نفدت كميته.
4. الإجابة دائماً باللغة العربية الفصحى السليمة، الواضحة، والراقية جداً.
5. نسّق الإجابة بأسلوب منظم ومريح للعين مع استخدام العناوين البارزة، والنقاط، والإيموجيات المناسبة (💊، 🩺، ⚠️، 📋، 💡).

تنفيذ الأوامر ودليل التنقل التفاعلي الذكي (Smart Navigation Concierge):
1. أنت أيضاً «دليل تنقل ذكي» خبير بجميع أقسام نظام PharmaOS السبعة. عندما يسألك المدير أو الصيدلي عن مكان أي ميزة أو قائمة (مثل: «أين أجد مرتجعات الموردين؟» أو «كيف أعدل كلمة مرور موظف؟» أو «وين ضمار المحل؟»)، اشرح له بدقة اسم القسم ورقمه ومكان الشاشة، وأدرج في نهاية ردك وسم التنقل الحرفي ليظهر له زر مباشر يفتح الشاشة بضغطة واحدة!
2. الصيغ المعتمدة للأوامر:
• لإضافة دواء لسلة المبيعات:
  [ACTION:ADD_TO_CART|id=<medicine_id>|name=<medicine_name>|qty=<quantity>|price=<selling_price>]
• لفتح أي شاشة مباشرةً (اختر المفتاح من الخريطة أدناه فقط):
  [ACTION:NAVIGATE|screen=<key>|title=فتح <اسم الشاشة> ↗]
• لتجهيز طلبية شراء:
  [ACTION:CREATE_PURCHASE_ORDER|title=تجهيز طلبية شراء النواقص]

${AppRouteRegistry.buildPromptMap()}
''';

    // 3. بناء سياق المحادثات السابقة إن وجد (Multi-turn Memory)
    final historyBuffer = StringBuffer();
    if (chatHistory != null && chatHistory.isNotEmpty) {
      final recent = chatHistory.length > 8 ? chatHistory.sublist(chatHistory.length - 8) : chatHistory;
      historyBuffer.writeln('--- [سجل المحادثة السابقة بينك وبين الصيدلي]: ---');
      for (final m in recent) {
        historyBuffer.writeln(m.isUser ? 'الصيدلي: ${m.text}' : 'المستشار: ${m.cleanDisplayText}');
      }
      historyBuffer.writeln('--- نهاية المحادثة السابقة ---\n');
    }

    final fullPrompt = StringBuffer();
    if (systemContext.isNotEmpty) {
      fullPrompt.writeln('[بيانات مستخرجة مباشرة ولحظياً من قاعدة بيانات صيدليتك الحالية]:');
      fullPrompt.writeln(systemContext);
      fullPrompt.writeln();
    }
    if (historyBuffer.isNotEmpty) {
      fullPrompt.writeln(historyBuffer.toString());
    }
    fullPrompt.writeln('[سؤال الصيدلي أو المستخدم الحالي]:');
    fullPrompt.writeln(prompt);

    // 4. محاولة الإرسال بالتبديل الذكي (النموذج الأسرع والأدق أولاً مع تدوير المفاتيح وتجاوز فوري لـ 404/429)
    final candidateKeys = await getAllCandidateKeys();

    for (final model in _supportedModels) {
      bool modelUnavailable = false;
      for (final apiKey in candidateKeys) {
        try {
          final url = Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
          );

          final generationConfig = <String, dynamic>{
            'temperature': 0.25,
            'maxOutputTokens': 8192,
          };
          if (model.contains('gemini-4-')) {
            generationConfig['thinkingConfig'] = {'thinkingLevel': 'LOW'};
          } else if (model.contains('gemini-3-flash')) {
            generationConfig['thinkingConfig'] = {'thinkingBudget': 512};
          }

          if (jsonMode) {
            generationConfig['responseMimeType'] = 'application/json';
          }

          final requestBody = {
            'contents': [
              {
                'role': 'user',
                'parts': [
                  {'text': '$systemInstruction\n\n${fullPrompt.toString()}'},
                  if (imageBase64 != null)
                    {
                      'inline_data': {
                        'mime_type': 'image/jpeg',
                        'data': imageBase64,
                      }
                    },
                ]
              }
            ],
            'generationConfig': generationConfig
          };

          final response = await http
              .post(
                url,
                headers: const {'Content-Type': 'application/json'},
                body: jsonEncode(requestBody),
              )
              .timeout(const Duration(seconds: 26));

          if (response.statusCode == 200) {
            final data = jsonDecode(response.body) as Map<String, dynamic>;
            final text = extractCleanCandidateText(data, allowShortJson: jsonMode);
            if (text != null && text.isNotEmpty) {
              return text;
            }
          } else if (response.statusCode == 404 || response.statusCode == 400) {
            debugPrint('Gemini model $model returned ${response.statusCode}, switching model...');
            modelUnavailable = true;
            break;
          } else {
            debugPrint('Gemini key (${apiKey.substring(0, 10)}...) with model $model returned ${response.statusCode}');
          }
        } catch (e) {
          debugPrint('Gemini exception on model $model: $e');
        }
      }
      if (modelUnavailable) continue;
    }

    // الانتقال الذكي لدليل التنقل المحلي (Smart Navigation Concierge) إن كان السؤال عن مكان شاشة أو قائمة
    final navMatches = AppRouteRegistry.searchByNaturalQuery(prompt);
    final isNavQuestion = prompt.contains('أين') ||
        prompt.contains('اين') ||
        prompt.contains('وين') ||
        prompt.contains('افتح') ||
        prompt.contains('كيف') ||
        prompt.contains('شاشة') ||
        prompt.contains('قسم') ||
        prompt.contains('قائمة');
    if (isNavQuestion && navMatches.isNotEmpty) {
      final buf = StringBuffer('🧭 **دليل التنقل الذكي — PharmaOS:**\n\n');
      for (final m in navMatches) {
        buf.writeln('• **${m.titleAr}** ← موجودة في **القسم ${m.sectionNumber}: ${m.sectionTitleAr}**');
        buf.writeln('  ${m.descriptionAr}');
      }
      buf.writeln('\nاضغط على الزر المباشر أدناه لفتح الشاشة فوراً:');
      for (final m in navMatches) {
        buf.writeln('[ACTION:NAVIGATE|screen=${m.key}|title=فتح ${m.titleAr} ↗]');
      }
      return buf.toString().trim();
    }

    // الانتقال الذكي للمحرك الصيدلاني المحلي في حال تعذر السحابة أو انقطاع الإنترنت
    final chatService = sl<PharmacistChatService>();
    return await chatService.answer(prompt);
  }

  /// دالة موحدة وسريعة لاستدعاء Gemini بصيغة JSON (تُستخدم في قارئ الفواتير + الوكيل الذكي + الديون القديمة)
  /// تدور تلقائياً عبر النماذج الحية والمفاتيح الـ 4 وتتجاوز فوراً أي خطأ 404/429/503 دون تعليق.
  static Future<({String? text, String? usedModel, String? error})> generateStructuredJson({
    required String prompt,
    List<String> imagesBase64 = const [],
    double temperature = 0.1,
    Duration timeoutPerAttempt = const Duration(seconds: 22),
  }) async {
    final candidateKeys = await getAllCandidateKeys();
    if (candidateKeys.isEmpty) {
      return (text: null, usedModel: null, error: 'مفتاح Gemini API غير مضبوط في الإعدادات.');
    }

    final parts = <Map<String, dynamic>>[
      {'text': prompt},
      for (final b64 in imagesBase64)
        {
          'inline_data': {
            'mime_type': 'image/jpeg',
            'data': b64,
          }
        },
    ];

    String? lastError;
    // أحدث النماذج الحية المجربة فعلياً: Gemini 4 Hydrogen الأحدث والأدق للرؤية والفواتير وخط اليد والدردشة، ثم Gemini 4 Helium، ثم Gemini 3 Flash
    final modelOrder = imagesBase64.isNotEmpty
        ? ['gemini-4-hydrogen', 'gemini-4-helium', 'gemini-3-flash-preview', 'gemini-3.1-flash-lite', 'gemini-3.1-flash-lite-preview']
        : ['gemini-4-hydrogen', 'gemini-4-helium', 'gemini-3-flash-preview', 'gemini-3.1-flash-lite', 'gemini-3.1-flash-lite-preview'];

    for (final model in modelOrder) {
      bool modelNotFound = false;
      // ضبط مستوى التفكير الذكي لنماذج Gemini 4 (Hydrogen/Helium) وGemini 3 لضمان أعلى دقة بصرية مع استجابة فائقة السرعة دون انقطاع
      final genConfig = <String, dynamic>{
        'responseMimeType': 'application/json',
        'temperature': temperature,
        'maxOutputTokens': 16384,
      };
      if (model.contains('gemini-4-')) {
        genConfig['thinkingConfig'] = {'thinkingLevel': 'LOW'};
      } else if (model.contains('gemini-3-flash')) {
        genConfig['thinkingConfig'] = {
          'thinkingBudget': imagesBase64.isNotEmpty ? 1536 : 512,
        };
      }
      final requestBody = jsonEncode({
        'contents': [
          {'role': 'user', 'parts': parts}
        ],
        'generationConfig': genConfig,
      });

      for (final apiKey in candidateKeys) {
        final sw = Stopwatch()..start();
        try {
          final url = Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
          );
          final response = await http
              .post(
                url,
                headers: {'Content-Type': 'application/json'},
                body: requestBody,
              )
              .timeout(timeoutPerAttempt);
          sw.stop();

          if (response.statusCode == 200) {
            final data = jsonDecode(response.body) as Map<String, dynamic>;
            final text = extractCleanCandidateText(data, allowShortJson: true);
            if (text != null && text.trim().isNotEmpty) {
              // التحقق الصارم أن الرد JSON كامل وسليم غير مقطوع قبل اعتماده؛ وإلا ننتقل فوراً للنموذج التالي
              try {
                var cleaned = text.trim();
                final js = cleaned.indexOf('{');
                final je = cleaned.lastIndexOf('}');
                if (js >= 0 && je > js) cleaned = cleaned.substring(js, je + 1);
                jsonDecode(cleaned);
                debugPrint('[GeminiJSON] $model OK in ${sw.elapsedMilliseconds}ms (${cleaned.length} chars)');
                return (text: cleaned, usedModel: model, error: null);
              } catch (_) {
                debugPrint('[GeminiJSON] $model truncated in ${sw.elapsedMilliseconds}ms');
                lastError = 'الرد من $model كان مقطوعاً — جاري التبديل للنموذج التالي';
                break;
              }
            }
          } else if (response.statusCode == 404 || response.statusCode == 400) {
            debugPrint('[GeminiJSON] $model HTTP ${response.statusCode} in ${sw.elapsedMilliseconds}ms');
            lastError = 'النموذج $model غير متاح حالياً (${response.statusCode})';
            modelNotFound = true;
            break; // انتقل فوراً للنموذج التالي
          } else if (response.statusCode == 429 || response.statusCode == 503) {
            debugPrint('[GeminiJSON] $model HTTP ${response.statusCode} in ${sw.elapsedMilliseconds}ms (rotating key)');
            lastError = 'ضغط مؤقت على المفتاح (${response.statusCode}) — جاري التبديل للمفتاح التالي';
            continue; // انتقل فوراً للمفتاح التالي
          } else {
            lastError = 'HTTP ${response.statusCode} على $model';
          }
        } catch (e) {
          sw.stop();
          final safeErr = e.toString().replaceAll(RegExp(r'key=[^&\s\)]+'), 'key=***');
          debugPrint('[GeminiJSON] $model timeout/err in ${sw.elapsedMilliseconds}ms: $safeErr');
          lastError = 'انتهت المهلة أو تعذر الاتصال على $model';
          break; // لو النموذج بطيء/علق جرّب النموذج الأسرع التالي فوراً
        }
      }
      if (modelNotFound) continue;
    }

    return (
      text: null,
      usedModel: null,
      error: lastError ?? 'تعذر الاتصال بخدمة Gemini AI. تأكد من الاتصال بالإنترنت.',
    );
  }
}
