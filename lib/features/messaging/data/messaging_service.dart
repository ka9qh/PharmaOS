// نظام الرسائل والتواصل وتذكير التحصيل التلقائي (WhatsApp Desktop + WhatsApp Cloud API + جسر هاتف المدير + SMS) - PharmaOS
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/database/app_database.dart';
import '../../../core/services/owner_live_sync_service.dart';

class MessageLogEntity {
  final int id;
  final String partyType;
  final int? partyId;
  final String partyName;
  final String phone;
  final String channel;
  final String templateName;
  final String body;
  final String status;
  final DateTime sentAt;

  const MessageLogEntity({
    required this.id,
    required this.partyType,
    this.partyId,
    required this.partyName,
    required this.phone,
    required this.channel,
    required this.templateName,
    required this.body,
    required this.status,
    required this.sentAt,
  });
}

class MessageDispatchResult {
  final bool success;
  final String channelUsed;
  final String message;

  const MessageDispatchResult({
    required this.success,
    required this.channelUsed,
    required this.message,
  });
}

/// واجهة مرنة (MessagingProvider) لربط WhatsApp Desktop / Cloud API / Owner App / SMS
abstract class MessagingProvider {
  String get channelName;
  Future<bool> sendMessage({required String phone, required String body});
}

/// مزوّد الإرسال عبر رابط واتساب الرسمي (wa.me) — يعمل فورياً عبر WhatsApp Desktop أو Web المرتبط برقم الصيدلية
class WhatsAppUrlMessagingProvider implements MessagingProvider {
  @override
  String get channelName => 'whatsapp';

  static String normalizeYemeniPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    if (digits.startsWith('00')) return digits.substring(2);
    if (digits.startsWith('967')) return digits;
    if (digits.startsWith('0') && digits.length == 10) return '967${digits.substring(1)}';
    if (digits.length == 9 && (digits.startsWith('7') || digits.startsWith('1'))) return '967$digits';
    return digits;
  }

  @override
  Future<bool> sendMessage({required String phone, required String body}) async {
    final cleanPhone = normalizeYemeniPhone(phone);
    if (cleanPhone.isEmpty) return false;
    final uri = Uri.parse('https://wa.me/$cleanPhone?text=${Uri.encodeComponent(body)}');
    if (await canLaunchUrl(uri)) {
      return launchUrl(uri, mode: LaunchMode.externalApplication);
    }
    return false;
  }
}

/// مزوّد WhatsApp Business Cloud API الرسمي (Meta Graph API v21.0) — إرسال مباشر من رقم الصيدلية دون فتح متصفح
class WhatsAppCloudApiProvider implements MessagingProvider {
  final String phoneNumberId;
  final String accessToken;

  const WhatsAppCloudApiProvider({
    required this.phoneNumberId,
    required this.accessToken,
  });

  @override
  String get channelName => 'whatsapp_cloud_api';

  @override
  Future<bool> sendMessage({required String phone, required String body}) async {
    final res = await sendDetailed(phone: phone, body: body);
    return res.success;
  }

  Future<MessageDispatchResult> sendDetailed({required String phone, required String body}) async {
    final cleanPhone = WhatsAppUrlMessagingProvider.normalizeYemeniPhone(phone);
    if (cleanPhone.isEmpty) {
      return const MessageDispatchResult(success: false, channelUsed: 'whatsapp_cloud_api', message: 'رقم الهاتف غير صالح.');
    }
    try {
      final uri = Uri.parse('https://graph.facebook.com/v21.0/$phoneNumberId/messages');
      final response = await http
          .post(
            uri,
            headers: {
              'Authorization': 'Bearer $accessToken',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'messaging_product': 'whatsapp',
              'to': cleanPhone,
              'type': 'text',
              'text': {'preview_url': false, 'body': body},
            }),
          )
          .timeout(const Duration(seconds: 20));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const MessageDispatchResult(
          success: true,
          channelUsed: 'whatsapp_cloud_api',
          message: 'تم إرسال الرسالة تلقائياً ومباشرة من رقم الصيدلية عبر WhatsApp Cloud API ✓',
        );
      }
      return MessageDispatchResult(
        success: false,
        channelUsed: 'whatsapp_cloud_api',
        message: 'رد Meta API (${response.statusCode}): ${response.body.length > 160 ? response.body.substring(0, 160) : response.body}',
      );
    } catch (e) {
      return MessageDispatchResult(
        success: false,
        channelUsed: 'whatsapp_cloud_api',
        message: 'تعذر الاتصال بـ WhatsApp Cloud API: $e',
      );
    }
  }
}

class MessagingTemplate {
  final String name;
  final String body;
  const MessagingTemplate({required this.name, required this.body});
}

class MessagingService {
  final AppDatabase _db;
  final MessagingProvider _provider;

  MessagingService(this._db, {MessagingProvider? provider})
      : _provider = provider ?? WhatsAppUrlMessagingProvider();

  static const String prefModeKey = 'messaging_dispatch_mode_v1'; // 'whatsapp_desktop' | 'whatsapp_cloud_api' | 'owner_phone'
  static const String prefPharmacyNumberKey = 'pharmacy_whatsapp_number';
  static const String prefCloudPhoneIdKey = 'whatsapp_cloud_phone_id';
  static const String prefCloudTokenKey = 'whatsapp_cloud_token';

  static const List<MessagingTemplate> defaultTemplates = [
    MessagingTemplate(
      name: 'تذكير سداد دين عميل',
      body: 'السلام عليكم الأخ/ت {name}، نذكركم بلطف بوجود رصيد مستحق لصالح الصيدلية بمبلغ {balance} {currency} حتى تاريخ {date}. نشكر تعاونكم الدائم.',
    ),
    MessagingTemplate(
      name: 'إشعار سداد دفعة لمورد',
      body: 'السلام عليكم الإخوة {name}، نحيطكم علماً بأن رصيدكم الحالي لدينا هو {balance} {currency} بتاريخ {date}. نرجو مطابقة الحساب ولكم جزيل الشكر.',
    ),
    MessagingTemplate(
      name: 'مطابقة كشف حساب دوري',
      body: 'تحية طيبة {name}، نرجو التكرم بمطابقة رصيدكم الحالي ({balance} {currency}) كما في {date} وإفادتنا بأي ملاحظات.',
    ),
  ];

  static String renderTemplate(
    String template, {
    required String name,
    required double balance,
    String currency = 'ر.ي',
    String? date,
  }) {
    final dt = date ?? DateTime.now().toIso8601String().split('T').first;
    return template
        .replaceAll('{name}', name)
        .replaceAll('{balance}', balance.toStringAsFixed(0))
        .replaceAll('{currency}', currency)
        .replaceAll('{date}', dt);
  }

  /// إرسال ذكي يختار تلقائياً القناة المضبوطة (WhatsApp Desktop | WhatsApp Cloud API | هاتف المدير عبر السحابة | SMS)
  Future<MessageDispatchResult> dispatchMessage({
    required String partyType,
    int? partyId,
    required String partyName,
    required String phone,
    required String templateName,
    required String body,
    String? forceChannel, // 'whatsapp_desktop' | 'whatsapp_cloud_api' | 'owner_phone' | 'sms'
  }) async {
    final cleanPhone = WhatsAppUrlMessagingProvider.normalizeYemeniPhone(phone);
    if (cleanPhone.isEmpty) {
      return const MessageDispatchResult(
        success: false,
        channelUsed: 'none',
        message: 'لا يوجد رقم هاتف صالح مسجل لهذا الحساب.',
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final mode = forceChannel ?? (prefs.getString(prefModeKey) ?? 'whatsapp_desktop');
    final cloudPhoneId = (prefs.getString(prefCloudPhoneIdKey) ?? '').trim();
    final cloudToken = (prefs.getString(prefCloudTokenKey) ?? '').trim();

    MessageDispatchResult result;

    if (mode == 'whatsapp_cloud_api' && cloudPhoneId.isNotEmpty && cloudToken.isNotEmpty) {
      final api = WhatsAppCloudApiProvider(phoneNumberId: cloudPhoneId, accessToken: cloudToken);
      result = await api.sendDetailed(phone: cleanPhone, body: body);
    } else if (mode == 'owner_phone') {
      result = await _dispatchToOwnerAppViaSupabase(
        partyName: partyName,
        cleanPhone: cleanPhone,
        body: body,
      );
    } else if (mode == 'sms') {
      final smsUri = Uri.parse('sms:+$cleanPhone?body=${Uri.encodeComponent(body)}');
      bool launched = false;
      try {
        if (await canLaunchUrl(smsUri)) {
          launched = await launchUrl(smsUri);
        }
      } catch (_) {}
      if (launched) {
        result = const MessageDispatchResult(
          success: true,
          channelUsed: 'sms',
          message: 'تم فتح تطبيق الرسائل النصية (SMS) بالرقم والنص جاهزاً ✓',
        );
      } else {
        await Clipboard.setData(ClipboardData(text: '+$cleanPhone\n$body'));
        result = const MessageDispatchResult(
          success: true,
          channelUsed: 'sms_clipboard',
          message: 'تم نسخ الرقم والنص للحافظة (لم يُثبّت تطبيق SMS افتراضي على ويندوز) — يمكنك إرساله عبر هاتف المدير أو Phone Link ✓',
        );
      }
    } else {
      final ok = await _provider.sendMessage(phone: cleanPhone, body: body);
      result = MessageDispatchResult(
        success: ok,
        channelUsed: _provider.channelName,
        message: ok
            ? 'تم فتح محادثة واتساب مع $partyName (+$cleanPhone) بالنص جاهزاً للإرسال من رقم الصيدلية ✓'
            : 'تعذر فتح رابط واتساب على هذا الجهاز.',
      );
    }

    await _logMessage(
      partyType: partyType,
      partyId: partyId,
      partyName: partyName,
      phone: '+$cleanPhone',
      channel: result.channelUsed,
      templateName: templateName,
      body: body,
      status: result.success ? 'sent' : 'failed',
    );

    return result;
  }

  /// إرسال أمر التذكير لهاتف المدير (تطبيق PharmaOS Owner) عبر الدردشة السحابية الحية ليضغط المدير إرسال من رقمه/شريحته مباشرة
  Future<MessageDispatchResult> _dispatchToOwnerAppViaSupabase({
    required String partyName,
    required String cleanPhone,
    required String body,
  }) async {
    try {
      final chatText = '📲 تذكير تحصيل جاهز للإرسال من هاتفك:\n'
          '• الاسم: $partyName\n'
          '• الرقم: +$cleanPhone\n'
          '• رابط واتساب مباشر: https://wa.me/$cleanPhone?text=${Uri.encodeComponent(body)}\n\n'
          'النص المقترح:\n$body';

      final sent = await OwnerLiveSyncService.sendChatMessage(text: chatText);
      if (sent) {
        return const MessageDispatchResult(
          success: true,
          channelUsed: 'owner_phone',
          message: 'تم إرسال بطاقة التذكير والرابط الفوري إلى «تطبيق المدير» على هاتفك للإرسال من رقمك بلمسة واحدة ✓',
        );
      }
      return MessageDispatchResult(
        success: false,
        channelUsed: 'owner_phone',
        message: OwnerLiveSyncService.lastChatError ?? 'تعذر الإرسال إلى تطبيق المدير. تأكد من الاتصال بالإنترنت وربط السحابة.',
      );
    } catch (e) {
      return MessageDispatchResult(
        success: false,
        channelUsed: 'owner_phone',
        message: 'تعذر الوصول إلى تطبيق المدير عبر الإنترنت: $e',
      );
    }
  }

  /// اختبار فعلي لربط رقم الصيدلية (WhatsApp Desktop أو Cloud API)
  Future<MessageDispatchResult> testConnection() async {
    final prefs = await SharedPreferences.getInstance();
    final mode = prefs.getString(prefModeKey) ?? 'whatsapp_desktop';
    final pharmacyNum = (prefs.getString(prefPharmacyNumberKey) ?? '').trim();
    final cloudPhoneId = (prefs.getString(prefCloudPhoneIdKey) ?? '').trim();
    final cloudToken = (prefs.getString(prefCloudTokenKey) ?? '').trim();

    if (mode == 'whatsapp_cloud_api') {
      if (cloudPhoneId.isEmpty || cloudToken.isEmpty) {
        return const MessageDispatchResult(
          success: false,
          channelUsed: 'whatsapp_cloud_api',
          message: 'يرجى إدخال Phone Number ID و Access Token أولاً.',
        );
      }
      try {
        final uri = Uri.parse('https://graph.facebook.com/v21.0/$cloudPhoneId');
        final resp = await http.get(
          uri,
          headers: {'Authorization': 'Bearer $cloudToken'},
        ).timeout(const Duration(seconds: 12));
        if (resp.statusCode == 200) {
          return const MessageDispatchResult(
            success: true,
            channelUsed: 'whatsapp_cloud_api',
            message: 'تم التحقق من ربط WhatsApp Business Cloud API بنجاح 100% ✓',
          );
        }
        return MessageDispatchResult(
          success: false,
          channelUsed: 'whatsapp_cloud_api',
          message: 'بيانات Cloud API غير صالحة (HTTP ${resp.statusCode}). تحقق من Token و Phone Number ID.',
        );
      } catch (e) {
        return MessageDispatchResult(
          success: false,
          channelUsed: 'whatsapp_cloud_api',
          message: 'تعذر الاتصال بخوادم Meta: $e',
        );
      }
    }

    if (mode == 'owner_phone') {
      return _dispatchToOwnerAppViaSupabase(
        partyName: 'اختبار ربط النظام',
        cleanPhone: WhatsAppUrlMessagingProvider.normalizeYemeniPhone(pharmacyNum.isNotEmpty ? pharmacyNum : '776065503'),
        body: 'رسالة اختبار من نظام الصيدلية PharmaOS — جسر هاتف المدير يعمل بنجاح ✓',
      );
    }

    // اختبار WhatsApp Desktop / Web برقم الصيدلية نفسه
    final target = pharmacyNum.isNotEmpty ? pharmacyNum : '776065503';
    final ok = await _provider.sendMessage(
      phone: target,
      body: 'اختبار ربط واتساب الصيدلية بنظام PharmaOS — الربط جاهز وشغال بنجاح ✓',
    );
    return MessageDispatchResult(
      success: ok,
      channelUsed: 'whatsapp',
      message: ok
          ? 'تم فتح واتساب برقم الاختبار بنجاح ✓ إذا ظهرت نافذة المحادثة فجهازك مربوط وجاهز للإرسال الفوري.'
          : 'تعذر فتح واتساب على هذا الجهاز.',
    );
  }

  /// متوافق مع الاستدعاءات السابقة (ERP Reports Hub)
  Future<bool> sendAndLog({
    required String partyType,
    int? partyId,
    required String partyName,
    required String phone,
    required String templateName,
    required String body,
  }) async {
    final res = await dispatchMessage(
      partyType: partyType,
      partyId: partyId,
      partyName: partyName,
      phone: phone,
      templateName: templateName,
      body: body,
    );
    return res.success;
  }

  Future<void> _logMessage({
    required String partyType,
    int? partyId,
    required String partyName,
    required String phone,
    required String channel,
    required String templateName,
    required String body,
    required String status,
  }) async {
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _db.customStatement(
      'INSERT INTO messages_log (party_type, party_id, party_name, phone, channel, template_name, body, status, sent_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [partyType, partyId, partyName, phone, channel, templateName, body, status, nowTs],
    );
  }

  Future<List<MessageLogEntity>> getHistory() async {
    final rows = await _db.customSelect(
      'SELECT * FROM messages_log ORDER BY sent_at DESC, id DESC LIMIT 200;',
    ).get();
    return rows.map((r) {
      return MessageLogEntity(
        id: r.read<int>('id'),
        partyType: r.read<String>('party_type'),
        partyId: r.readNullable<int>('party_id'),
        partyName: r.readNullable<String>('party_name') ?? '',
        phone: r.readNullable<String>('phone') ?? '',
        channel: r.read<String>('channel'),
        templateName: r.readNullable<String>('template_name') ?? '',
        body: r.read<String>('body'),
        status: r.read<String>('status'),
        sentAt: DateTime.fromMillisecondsSinceEpoch(r.read<int>('sent_at') * 1000),
      );
    }).toList();
  }
}
