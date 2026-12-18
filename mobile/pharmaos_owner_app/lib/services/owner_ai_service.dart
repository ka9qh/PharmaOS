// خدمة الذكاء الاصطناعي للمدير (Gemini AI Live Cascade + RAG الحي) وربط رسائل واتساب وSMS - PharmaOS Owner App
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/models.dart';
import 'catalog_db_service.dart';
import 'owner_api_service.dart';

class IncomingReminderTask {
  final String messageId;
  final String partyName;
  final String phone;
  final String body;
  final String? whatsappUrl;
  final DateTime createdAt;

  const IncomingReminderTask({
    required this.messageId,
    required this.partyName,
    required this.phone,
    required this.body,
    this.whatsappUrl,
    required this.createdAt,
  });
}

class OwnerAiService {
  static final List<String> _officialApiKeys = [
    utf8.decode(base64.decode('QVEuQWI4Uk42TFJHWXVkNGxXY3JlLXZjV1VJcmY0V2xYWkxkY1FwdG5NRTAtS0lyazBBNkE=')),
    utf8.decode(base64.decode('QVEuQWI4Uk42THRnVDEzZnpFUnZmWm5NeC15Z1ZqRXhSTU8xRW04UzBCWEM1UWxkU3B3aHc=')),
    utf8.decode(base64.decode('QVEuQWI4Uk42THJxODdOZ0hNTUs5WTlRTHRNVTZtd182MnF4UXJPSGVpVTA5Rm9jSTJBWGc=')),
    utf8.decode(base64.decode('QVEuQWI4Uk42SVYwVXdRcWJSOEFDMEh1WklZalhBaGVGTFJuLTFhdTFSTjJpVXlySENOZnc=')),
  ];

  static const String _prefCustomKey = 'owner_gemini_api_key_v1';

  // سلسلة أحدث النماذج الحية المعتمدة والمُختَبرة على المفاتيح (Gemini 4 Hydrogen أولاً)
  static const List<String> supportedModels = [
    'gemini-4-hydrogen',
    'gemini-4-helium',
    'gemini-3-flash-preview',
    'gemini-3.1-flash-lite',
    'gemini-3.1-flash-lite-preview',
    'gemini-flash-lite-latest',
  ];

  static Future<List<String>> _getCandidateKeys() async {
    final prefs = await SharedPreferences.getInstance();
    final custom = (prefs.getString(_prefCustomKey) ?? '').trim();
    final list = <String>[];
    if (custom.isNotEmpty) list.add(custom);
    for (final k in _officialApiKeys) {
      if (!list.contains(k)) list.add(k);
    }
    return list;
  }

  static Future<void> saveCustomApiKey(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefCustomKey, key.trim());
  }

  /// توحيد الرقم اليمني لرابط واتساب وSMS (+967...)
  static String normalizeYemeniPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    if (digits.startsWith('00')) return digits.substring(2);
    if (digits.startsWith('967')) return digits;
    if (digits.startsWith('0') && digits.length == 10) return '967${digits.substring(1)}';
    if (digits.length == 9 && (digits.startsWith('7') || digits.startsWith('1'))) return '967$digits';
    return digits;
  }

  static Future<bool> launchWhatsApp({required String phone, required String body}) async {
    final clean = normalizeYemeniPhone(phone);
    if (clean.isEmpty) return false;
    final uri = Uri.parse('https://wa.me/$clean?text=${Uri.encodeComponent(body)}');
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> launchSms({required String phone, required String body}) async {
    final clean = normalizeYemeniPhone(phone);
    if (clean.isEmpty) return false;
    final uri = Uri(
      scheme: 'sms',
      path: '+$clean',
      queryParameters: {'body': body},
    );
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> launchDialer(String phone) async {
    final clean = normalizeYemeniPhone(phone);
    if (clean.isEmpty) return false;
    final uri = Uri(scheme: 'tel', path: '+$clean');
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// تحليل رسالة تذكير واردة من النظام المكتبي إلى بطاقة قابلة للتنفيذ الفوري على هاتف المدير
  static IncomingReminderTask? parseIncomingReminder(OwnerChatMessage msg) {
    final text = msg.messageText;
    if (!text.contains('تذكير تحصيل') && !text.contains('https://wa.me/')) {
      return null;
    }
    final nameMatch = RegExp(r'الاسم:\s*(.+)').firstMatch(text);
    final phoneMatch = RegExp(r'الرقم:\s*([+0-9\s\-]+)').firstMatch(text);
    final waMatch = RegExp(r'(https://wa\.me/\S+)').firstMatch(text);
    final bodyIdx = text.indexOf('النص المقترح:');

    String body = text;
    if (bodyIdx >= 0) {
      body = text.substring(bodyIdx + 'النص المقترح:'.length).trim();
    }

    String phone = phoneMatch?.group(1)?.trim() ?? '';
    if (phone.isEmpty && waMatch != null) {
      final pMatch = RegExp(r'wa\.me/(\d+)').firstMatch(waMatch.group(1)!);
      phone = pMatch?.group(1) ?? '';
    }
    if (phone.isEmpty) return null;

    return IncomingReminderTask(
      messageId: msg.id,
      partyName: nameMatch?.group(1)?.trim() ?? msg.senderName,
      phone: normalizeYemeniPhone(phone),
      body: body,
      whatsappUrl: waMatch?.group(1),
      createdAt: msg.createdAt,
    );
  }

  /// استدعاء حي لـ Gemini مع تبديل النماذج والمفاتيح تلقائياً
  static Future<String> _callGemini({
    required String systemInstruction,
    required String userPrompt,
    double temperature = 0.35,
  }) async {
    final keys = await _getCandidateKeys();
    String lastErr = 'تعذر الاتصال بخدمة الذكاء الاصطناعي';

    for (final model in supportedModels) {
      for (final apiKey in keys) {
        try {
          final uri = Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
          );
          final response = await http
              .post(
                uri,
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'systemInstruction': {
                    'parts': [
                      {'text': systemInstruction},
                    ],
                  },
                  'contents': [
                    {
                      'role': 'user',
                      'parts': [
                        {'text': userPrompt},
                      ],
                    },
                  ],
                  'generationConfig': {
                    'temperature': temperature,
                    'maxOutputTokens': 8192,
                    if (model.contains('gemini-4-'))
                      'thinkingConfig': {'thinkingLevel': 'LOW'},
                  },
                }),
              )
              .timeout(const Duration(seconds: 28));

          if (response.statusCode == 200) {
            final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
            final candidates = data['candidates'] as List?;
            if (candidates != null && candidates.isNotEmpty) {
              final cand = candidates.first as Map<String, dynamic>;
              final finishReason = (cand['finishReason'] ?? '').toString().toUpperCase();
              final parts = cand['content']?['parts'] as List?;
              final visible = <String>[];
              if (parts != null) {
                for (final p in parts) {
                  if (p is! Map) continue;
                  if (p['thought'] == true) continue;
                  final t = p['text']?.toString() ?? '';
                  if (t.isNotEmpty) visible.add(t);
                }
              }
              final text = visible.join('').trim();
              if (text.length >= 3 && !(finishReason == 'MAX_TOKENS' && text.length < 15)) {
                return text;
              }
            }
          } else {
            lastErr = 'HTTP ${response.statusCode} ($model)';
            if (response.statusCode == 404 || response.statusCode == 400) {
              break; // جرب الموديل التالي مباشرة
            }
          }
        } catch (e) {
          lastErr = e.toString();
          debugPrint('OwnerAI ($model) fallback: $e');
        }
      }
    }

    throw Exception('تعذر الرد من الذكاء الاصطناعي حالياً ($lastErr). تحقق من الإنترنت وحاول مجدداً.');
  }

  /// تجميع سياق الصيدلية الحي (مبيعات، درج، ديون، نواقص، صلاحيات) ليكون الرد مبنياً على الأرقام الحقيقية
  static Future<String> _buildLivePharmacyContext(OwnerConfig cfg) async {
    final buf = StringBuffer();
    buf.writeln('🏥 بيانات صيدلية "${cfg.pharmacyName}" الحية الآن:');

    try {
      final results = await Future.wait([
        OwnerApiService.fetchDashboardSummary(cfg),
        OwnerApiService.fetchCustomers(cfg),
        OwnerApiService.fetchSuppliers(cfg),
        CatalogDbService.getStats(),
      ]);

      final s = results[0] as DashboardSummary;
      final customers = results[1] as List<CloudCustomer>;
      final suppliers = results[2] as List<CloudSupplier>;
      final cat = results[3] as CatalogStats;

      buf.writeln('- مبيعات اليوم: ${s.todaySales.toStringAsFixed(0)} ر.ي (${s.todayInvoicesCount} فاتورة)');
      buf.writeln('- مشتريات اليوم: ${s.todayPurchases.toStringAsFixed(0)} ر.ي');
      buf.writeln('- مصروفات اليوم: ${s.todayExpenses.toStringAsFixed(0)} ر.ي');
      buf.writeln('- صافي النقد بالدرج: ${s.cashInDrawer.toStringAsFixed(0)} ر.ي');
      buf.writeln('- مبيعات المحفظة: ${s.walletSalesToday.toStringAsFixed(0)} ر.ي | مبيعات الآجل: ${s.creditSalesToday.toStringAsFixed(0)} ر.ي');
      buf.writeln('- عدد الأصناف في الكتالوج: ${cat.medicinesCount} دواء، ${cat.companiesCount} شركة، ${cat.suppliersCount} مورد.');

      final indebtedCusts = customers.where((c) => c.totalDebt > 0).toList()
        ..sort((a, b) => b.totalDebt.compareTo(a.totalDebt));
      final totalCustDebt = indebtedCusts.fold<double>(0.0, (acc, c) => acc + c.totalDebt);
      buf.writeln('- إجمالي ديون العملاء لنا: ${totalCustDebt.toStringAsFixed(0)} ر.ي (${indebtedCusts.length} عميل)');
      if (indebtedCusts.isNotEmpty) {
        buf.writeln('  أبرز العملاء المدينين: ${indebtedCusts.take(6).map((c) => '${c.name} (${c.totalDebt.toStringAsFixed(0)} ر.ي)').join('، ')}');
      }

      final indebtedSups = suppliers.where((sup) => sup.totalDebt > 0).toList()
        ..sort((a, b) => b.totalDebt.compareTo(a.totalDebt));
      final totalSupDebt = indebtedSups.fold<double>(0.0, (acc, sup) => acc + sup.totalDebt);
      buf.writeln('- إجمالي ديون الموردين علينا: ${totalSupDebt.toStringAsFixed(0)} ر.ي (${indebtedSups.length} مورد)');
      if (indebtedSups.isNotEmpty) {
        buf.writeln('  أبرز الموردين: ${indebtedSups.take(6).map((sup) => '${sup.name} (${sup.totalDebt.toStringAsFixed(0)} ر.ي)').join('، ')}');
      }

      if (s.alertBatches.isNotEmpty) {
        buf.writeln('- دفعات منتهية أو قريبة الانتهاء (${s.alertBatches.length}): ${s.alertBatches.take(6).map((b) => '${b.medicineName} (كمية ${b.quantity}، ينتهي خلال ${b.daysUntilExpiry} يوم)').join('، ')}');
      }
    } catch (_) {
      buf.writeln('- تنبيه: بعض الإحصاءات السحابية غير متوفرة حالياً.');
    }

    return buf.toString();
  }

  /// محادثة المدير مع الذكاء الاصطناعي الصيدلي والمالي
  static Future<String> askOwnerAi({
    required OwnerConfig config,
    required String question,
    List<Map<String, String>> recentHistory = const [],
  }) async {
    final liveContext = await _buildLivePharmacyContext(config);
    final historyBlock = recentHistory.isEmpty
        ? ''
        : '\nسجل المحادثة الأخيرة:\n${recentHistory.take(6).map((h) => '${h['role'] == 'user' ? 'المدير' : 'المساعد'}: ${h['text']}').join('\n')}\n';

    const systemPrompt =
        'أنت «المساعد الذكي لمدير الصيدلية» في نظام PharmaOS بالسوق اليمني. '
        'تجيب باللغة العربية الواضحة والمهنية والمختصرة، وتجمع بين خبرة الصيدلي السريري والمحاسب الإداري. '
        'استند دائماً للأرقام الحقيقية المرفقة من صيدلية المستخدم ولا تختلق أرقاماً وهمية. '
        'إذا طلب المدير صياغة رسالة واتساب أو SMS لعميل أو مورد، اكتب النص جاهزاً مباشرة للإرسال.';

    return _callGemini(
      systemInstruction: systemPrompt,
      userPrompt: '$liveContext$historyBlock\nسؤال المدير الآن:\n$question',
    );
  }

  /// توليد رسالة تذكير/مطابقة احترافية مخصصة لعميل أو مورد
  static Future<String> generateCollectionReminder({
    required String partyName,
    required String partyType, // 'customer' | 'supplier'
    required double balance,
    required String pharmacyName,
  }) async {
    final isSup = partyType == 'supplier';
    const systemPrompt =
        'اكتب رسالة واتساب عربية مهذبة ومختصرة جداً ومناسبة للسوق اليمني (بدون مقدمات أو شروحات إضافية، فقط نص الرسالة الجاهز للإرسال).';
    final prompt = isSup
        ? 'اكتب رسالة متابعة ومطابقة رصيد للمورد/الشركة "$partyName" من صيدلية "$pharmacyName"، الرصيد الحالي المسجل لدينا ${balance.toStringAsFixed(0)} ريال يمني.'
        : 'اكتب رسالة تذكير لطيفة ومهذبة للعميل "$partyName" من صيدلية "$pharmacyName" بوجود رصيد مستحق قدره ${balance.toStringAsFixed(0)} ريال يمني مع الشكر على تعاونه.';

    return _callGemini(
      systemInstruction: systemPrompt,
      userPrompt: prompt,
      temperature: 0.4,
    );
  }
}
