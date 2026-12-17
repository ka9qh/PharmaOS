// نظام الرسائل والتواصل وتذكير التحصيل التلقائي - PharmaOS Messaging Service
import 'package:url_launcher/url_launcher.dart';
import '../../../core/database/app_database.dart';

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

/// واجهة مرنة (MessagingProvider) لربط WhatsApp Business API أو بوابات SMS لاحقاً
abstract class MessagingProvider {
  String get channelName;
  Future<bool> sendMessage({required String phone, required String body});
}

class WhatsAppUrlMessagingProvider implements MessagingProvider {
  @override
  String get channelName => 'whatsapp';

  static String normalizeYemeniPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.isEmpty) return '';
    if (digits.startsWith('+')) return digits.substring(1);
    if (digits.startsWith('00')) return digits.substring(2);
    if (digits.startsWith('967')) return digits;
    if (digits.startsWith('0') && digits.length >= 9) return '967${digits.substring(1)}';
    if (digits.length == 9 && digits.startsWith('7')) return '967$digits';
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
      name: 'تأكيد استلام فاتورة / طلبية',
      body: 'مرحباً {name}، تم استلام وتوثيق الفاتورة بتاريخ {date} بقيمة {balance} {currency} بنجاح. مع تحيات إدارة الصيدلية.',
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

  Future<bool> sendAndLog({
    required String partyType, // 'customer' | 'supplier'
    int? partyId,
    required String partyName,
    required String phone,
    required String templateName,
    required String body,
  }) async {
    final ok = await _provider.sendMessage(phone: phone, body: body);
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _db.customStatement(
      'INSERT INTO messages_log (party_type, party_id, party_name, phone, channel, template_name, body, status, sent_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        partyType,
        partyId,
        partyName,
        phone,
        _provider.channelName,
        templateName,
        body,
        ok ? 'sent' : 'failed',
        nowTs,
      ],
    );
    return ok;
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
