// محرك التحليل الذكي السريع للفواتير وكشوفات الحسابات اليمنية عبر Gemini Vision + الأرشفة الإلكترونية المربوطة - PharmaOS
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/database/app_database.dart';
import '../../../core/services/app_refresh_bus.dart';
import '../../../core/services/gemini_online_ai_service.dart';
import '../../../core/utils/smart_pricing_engine.dart';

class AiExtractedPurchaseItem {
  String name;
  int qty;
  int bonusQty;
  double unitCost;
  double discountPct;
  double profitMarginPct;
  double sellingPrice;
  String expiryDate;
  String batchNo;
  String section;

  AiExtractedPurchaseItem({
    required this.name,
    this.qty = 1,
    this.bonusQty = 0,
    this.unitCost = 0.0,
    this.discountPct = 0.0,
    this.profitMarginPct = 20.0,
    this.sellingPrice = 0.0,
    this.expiryDate = '',
    this.batchNo = '',
    this.section = 'أدوية',
  });

  double get effectiveUnitCost => SmartPricingEngine.calculateEffectiveUnitCostWithBonus(
        unitCost: unitCost,
        paidQty: qty,
        bonusQty: bonusQty,
        discountPct: discountPct,
      );

  double get lineTotal => double.parse(((qty * unitCost) * (1.0 - (discountPct / 100.0))).toStringAsFixed(2));
}

class AiExtractedStatementRow {
  String docDate;
  String docType;
  String docNumber;
  String description;
  String referenceNo;
  double debit;
  double credit;
  String currencyCode;
  bool isBalancedWarning;

  AiExtractedStatementRow({
    required this.docDate,
    required this.docType,
    required this.docNumber,
    required this.description,
    this.referenceNo = '',
    this.debit = 0.0,
    this.credit = 0.0,
    this.currencyCode = 'YER_OLD',
    this.isBalancedWarning = false,
  });
}

class AiDocumentScanResult {
  final String documentType; // 'purchase_invoice' | 'supplier_statement' | 'legacy_debt'
  final String partyName;
  final String invoiceNumber;
  final String docDate;
  final String currencyCode;
  final double reportedTotalDebit;
  final double reportedTotalCredit;
  final double reportedFinalBalance;
  final List<AiExtractedPurchaseItem> purchaseItems;
  final List<AiExtractedStatementRow> statementRows;
  final String rawSummary;
  final String? errorMessage;

  const AiDocumentScanResult({
    required this.documentType,
    required this.partyName,
    this.invoiceNumber = '',
    this.docDate = '',
    this.currencyCode = 'YER_OLD',
    this.reportedTotalDebit = 0.0,
    this.reportedTotalCredit = 0.0,
    this.reportedFinalBalance = 0.0,
    this.purchaseItems = const [],
    this.statementRows = const [],
    this.rawSummary = '',
    this.errorMessage,
  });

  double get computedTotalDebit => statementRows.fold(0.0, (s, r) => s + r.debit);
  double get computedTotalCredit => statementRows.fold(0.0, (s, r) => s + r.credit);
  double get computedNetBalance => double.parse((computedTotalDebit - computedTotalCredit).abs().toStringAsFixed(2));
  bool get isStatementBalanced =>
      reportedFinalBalance == 0 || (computedNetBalance - reportedFinalBalance.abs()).abs() <= 5.0;
}

class ArchivedDocumentEntity {
  final int id;
  final String docType;
  final String? partyType;
  final int? partyId;
  final String? partyName;
  final String? referenceNumber;
  final String filePath;
  final String? linkedTable;
  final int? linkedRecordId;
  final String? aiSummary;
  final DateTime createdAt;

  const ArchivedDocumentEntity({
    required this.id,
    required this.docType,
    this.partyType,
    this.partyId,
    this.partyName,
    this.referenceNumber,
    required this.filePath,
    this.linkedTable,
    this.linkedRecordId,
    this.aiSummary,
    required this.createdAt,
  });
}

/// ضغط الصورة في Isolate منفصل لتسريع الإرسال لـ Gemini Vision (عرض أقصى 1600px وجودة JPEG 85%)
Uint8List _compressImageForVision(Uint8List rawBytes) {
  try {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return rawBytes;
    final resized = decoded.width > 1600
        ? img.copyResize(decoded, width: 1600, interpolation: img.Interpolation.average)
        : decoded;
    return Uint8List.fromList(img.encodeJpg(resized, quality: 85));
  } catch (_) {
    return rawBytes;
  }
}

class AiDocumentScannerService {
  final AppDatabase _db;
  AiDocumentScannerService(this._db);

  static const List<String> _visionModels = [
    'gemini-2.5-flash',
    'gemini-2.0-flash',
    'gemini-flash-latest',
  ];

  static String _normalizeCurrency(String? raw) {
    final c = (raw ?? '').trim().toUpperCase();
    if (c.contains('SAR') || c.contains('سعودي')) return 'SAR';
    if (c.contains('USD') || c.contains('\$') || c.contains('دولار')) return 'USD';
    if (c.contains('NEW') || c.contains('جديد')) return 'YER_NEW';
    return 'YER_OLD';
  }

  /// أرشفة الصورة الأصلية داخل مجلد منظم بالشهر داخل بيانات التطبيق (تبقى محفوظة دائماً)
  Future<String> archiveImageFile(File sourceFile, String prefix) async {
    final docs = await getApplicationDocumentsDirectory();
    final monthFolder = DateFormat('yyyy-MM').format(DateTime.now());
    final dir = Directory(p.join(docs.path, 'PharmaOS', 'ArchivedDocuments', monthFolder));
    if (!await dir.exists()) await dir.create(recursive: true);
    final ext = p.extension(sourceFile.path).isNotEmpty ? p.extension(sourceFile.path) : '.jpg';
    final safePrefix = prefix.replaceAll(RegExp(r'[^\w\-]'), '_');
    final targetPath = p.join(dir.path, '${safePrefix}_${DateTime.now().millisecondsSinceEpoch}$ext');
    await sourceFile.copy(targetPath);
    return targetPath;
  }

  /// حفظ سجل الأرشفة الإلكترونية وربطه مباشرة بالسجل/الفاتورة المستهدفة
  Future<({int archiveId, String savedPath})> saveAndArchiveAttachment({
    required File sourceFile,
    required String docType,
    String? partyType,
    int? partyId,
    String? partyName,
    String? referenceNumber,
    String? linkedTable,
    int? linkedRecordId,
    String? aiSummary,
  }) async {
    final savedPath = await archiveImageFile(sourceFile, '${docType}_${referenceNumber ?? 'doc'}');
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _db.customStatement(
      'INSERT INTO archived_documents '
      '(doc_type, party_type, party_id, party_name, reference_id, reference_number, file_path, linked_table, linked_record_id, ai_summary, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        docType,
        partyType,
        partyId,
        partyName,
        linkedRecordId,
        referenceNumber,
        savedPath,
        linkedTable,
        linkedRecordId,
        aiSummary,
        nowTs,
      ],
    );
    final row = await _db.customSelect('SELECT last_insert_rowid() AS id;').getSingle();
    final archiveId = row.read<int>('id');

    // ربط المسار ومعرف الأرشيف داخل نفس جدول الفاتورة أو الدين تلقائياً
    if (linkedTable != null && linkedRecordId != null) {
      if (linkedTable == 'purchases') {
        await _db.customStatement(
          'UPDATE purchases SET invoice_image_path = ?, attachment_image_path = ?, archived_document_id = ? WHERE id = ?;',
          [savedPath, savedPath, archiveId, linkedRecordId],
        );
      } else if (linkedTable == 'legacy_balances') {
        await _db.customStatement(
          'UPDATE legacy_balances SET attachment_image_path = ?, archived_document_id = ? WHERE id = ?;',
          [savedPath, archiveId, linkedRecordId],
        );
      } else if (linkedTable == 'sales') {
        await _db.customStatement(
          'UPDATE sales SET attachment_image_path = ?, archived_document_id = ? WHERE id = ?;',
          [savedPath, archiveId, linkedRecordId],
        );
      }
    }

    AppRefreshBus.notify('document_archived_$archiveId');
    return (archiveId: archiveId, savedPath: savedPath);
  }

  /// حفظ سجل أرشفة متوافق مع الاستدعاءات السابقة
  Future<int> saveArchivedDocumentRecord({
    required String docType,
    String? partyType,
    int? partyId,
    String? partyName,
    int? referenceId,
    String? referenceNumber,
    required String filePath,
    String? aiSummary,
    String? linkedTable,
  }) async {
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _db.customStatement(
      'INSERT INTO archived_documents '
      '(doc_type, party_type, party_id, party_name, reference_id, reference_number, file_path, linked_table, linked_record_id, ai_summary, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        docType,
        partyType,
        partyId,
        partyName,
        referenceId,
        referenceNumber,
        filePath,
        linkedTable,
        referenceId,
        aiSummary,
        nowTs,
      ],
    );
    final row = await _db.customSelect('SELECT last_insert_rowid() AS id;').getSingle();
    return row.read<int>('id');
  }

  Future<List<ArchivedDocumentEntity>> listArchivedDocuments({String? searchQuery}) async {
    final rows = await _db.customSelect(
      'SELECT * FROM archived_documents ORDER BY created_at DESC, id DESC LIMIT 300;',
    ).get();
    final q = (searchQuery ?? '').trim().toLowerCase();
    final list = rows.map((r) {
      return ArchivedDocumentEntity(
        id: r.read<int>('id'),
        docType: r.read<String>('doc_type'),
        partyType: r.readNullable<String>('party_type'),
        partyId: r.readNullable<int>('party_id'),
        partyName: r.readNullable<String>('party_name'),
        referenceNumber: r.readNullable<String>('reference_number'),
        filePath: r.read<String>('file_path'),
        linkedTable: r.readNullable<String>('linked_table'),
        linkedRecordId: r.readNullable<int>('linked_record_id') ?? r.readNullable<int>('reference_id'),
        aiSummary: r.readNullable<String>('ai_summary'),
        createdAt: DateTime.fromMillisecondsSinceEpoch(r.read<int>('created_at') * 1000),
      );
    }).toList();

    if (q.isEmpty) return list;
    return list.where((d) {
      final dateStr = DateFormat('yyyy-MM-dd').format(d.createdAt);
      return (d.partyName ?? '').toLowerCase().contains(q) ||
          (d.referenceNumber ?? '').toLowerCase().contains(q) ||
          (d.aiSummary ?? '').toLowerCase().contains(q) ||
          dateStr.contains(q);
    }).toList();
  }

  /// تحليل صورة أو عدة صور بسرعة عالية عبر Gemini 2.5 Flash مع ضغط الصورة و JSON منضبط و Timeout 30s
  Future<AiDocumentScanResult> analyzeImages(List<File> files, {double defaultMarginPct = 20.0}) async {
    if (files.isEmpty) {
      return const AiDocumentScanResult(
        documentType: 'purchase_invoice',
        partyName: '',
        errorMessage: 'لم يتم اختيار أي صورة للتحليل.',
      );
    }

    final keys = await GeminiOnlineAiService.getAllCandidateKeys();
    if (keys.isEmpty) {
      return const AiDocumentScanResult(
        documentType: 'purchase_invoice',
        partyName: '',
        errorMessage: 'مفتاح Gemini API غير مضبوط في الإعدادات.',
      );
    }

    // 1. ضغط الصور بالتوازي قبل الإرسال لتسريع التحليل خلال ثوانٍ
    final parts = <Map<String, dynamic>>[];
    const prompt = '''
أنت محاسب صيدليات يمني خبير ومحلل مستندات طبية ومالية.
حلل صور المستند المرفق بدقة عالية واكتشف نوعه تلقائياً:
- "purchase_invoice": فاتورة مشتريات أدوية تفصيلية بها أصناف وكميات وأسعار.
- "supplier_statement": كشف حساب مورد أو شركة أدوية يمنية (تاريخ، نوع المستند، رقم المستند، البيان، رقم المرجع، مدين، دائن، الرصيد النهائي).
- "legacy_debt": سند أو فاتورة دين قديم بدون تفاصيل أصناف.

أعد الإجابة بصيغة JSON صافية مطابقة تماماً لهذا الهيكل:
{
  "document_type": "purchase_invoice | supplier_statement | legacy_debt",
  "party_name": "اسم الشركة أو المورد أو العميل",
  "invoice_number": "رقم الفاتورة إن وجد أو نص فارغ",
  "doc_date": "YYYY-MM-DD",
  "currency_code": "YER_OLD | YER_NEW | SAR | USD",
  "reported_total_debit": 0,
  "reported_total_credit": 0,
  "reported_final_balance": 0,
  "summary": "ملخص مختصر بالعربية للمستند والمبلغ الإجمالي",
  "purchase_items": [
    {
      "name": "اسم الصنف التجاري",
      "qty": 1,
      "bonus_qty": 0,
      "unit_cost": 0,
      "discount_pct": 0,
      "expiry_date": "YYYY-MM-DD",
      "batch_no": "",
      "section": "أدوية"
    }
  ],
  "statement_rows": [
    {
      "doc_date": "YYYY-MM-DD",
      "doc_type": "رصيد افتتاحي | فاتورة مبيعات آجل | سند قبض نقدي | إشعار مرتجع | فاتورة تعويضية",
      "doc_number": "رقم المستند",
      "description": "البيان",
      "reference_no": "رقم المرجع",
      "debit": 0,
      "credit": 0,
      "currency_code": "YER_OLD"
    }
  ]
}
''';

    parts.add({'text': prompt});

    for (final file in files) {
      try {
        final rawBytes = await file.readAsBytes();
        final compressed = await compute(_compressImageForVision, rawBytes);
        parts.add({
          'inline_data': {
            'mime_type': 'image/jpeg',
            'data': base64Encode(compressed),
          }
        });
      } catch (e) {
        return AiDocumentScanResult(
          documentType: 'purchase_invoice',
          partyName: '',
          errorMessage: 'تعذرت قراءة ملف الصورة: $e',
        );
      }
    }

    String? lastError;
    for (final apiKey in keys) {
      for (final model in _visionModels) {
        try {
          final uri = Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$apiKey',
          );
          final body = jsonEncode({
            'contents': [
              {'parts': parts}
            ],
            'generationConfig': {
              'responseMimeType': 'application/json',
              'temperature': 0.1,
            },
          });

          final response = await http
              .post(
                uri,
                headers: {'Content-Type': 'application/json'},
                body: body,
              )
              .timeout(const Duration(seconds: 30));

          if (response.statusCode == 200) {
            final root = jsonDecode(response.body) as Map<String, dynamic>;
            final candidates = root['candidates'] as List?;
            final text = candidates?.firstOrNull?['content']?['parts']?.firstOrNull?['text']?.toString();
            if (text != null && text.trim().isNotEmpty) {
              return _parseJsonResponse(text, defaultMarginPct: defaultMarginPct);
            }
          } else {
            lastError = 'HTTP ${response.statusCode}: ${response.body.length > 140 ? response.body.substring(0, 140) : response.body}';
            if (response.statusCode == 400 || response.statusCode == 404) {
              continue; // جرب النموذج التالي
            }
          }
        } on TimeoutException {
          lastError = 'انتهت مهلة التحليل (30 ثانية). تحقق من سرعة الإنترنت أو أعد المحاولة.';
        } catch (e) {
          lastError = 'تعذر الاتصال بخدمة Gemini AI: $e';
        }
      }
    }

    return AiDocumentScanResult(
      documentType: 'purchase_invoice',
      partyName: '',
      errorMessage: lastError ?? 'تعذر تحليل الصورة بالذكاء الاصطناعي. تأكد من الاتصال بالإنترنت ومفتاح Gemini API.',
    );
  }

  AiDocumentScanResult _parseJsonResponse(String rawText, {required double defaultMarginPct}) {
    try {
      var cleaned = rawText.trim();
      final jsonStart = cleaned.indexOf('{');
      final jsonEnd = cleaned.lastIndexOf('}');
      if (jsonStart >= 0 && jsonEnd > jsonStart) {
        cleaned = cleaned.substring(jsonStart, jsonEnd + 1);
      }
      final map = jsonDecode(cleaned) as Map<String, dynamic>;
      final docType = (map['document_type']?.toString() ?? 'purchase_invoice').trim();
      final partyName = (map['party_name']?.toString() ?? '').trim();
      final invNo = (map['invoice_number']?.toString() ?? '').trim();
      final docDate = (map['doc_date']?.toString() ?? '').trim();
      final currency = _normalizeCurrency(map['currency_code']?.toString());

      final purchaseItems = <AiExtractedPurchaseItem>[];
      final rawItems = map['purchase_items'] as List? ?? [];
      for (final item in rawItems) {
        if (item is! Map) continue;
        final cost = (item['unit_cost'] as num?)?.toDouble() ?? 0.0;
        final sell = SmartPricingEngine.calculateSellingPrice(cost: cost, marginPct: defaultMarginPct);
        purchaseItems.add(AiExtractedPurchaseItem(
          name: (item['name']?.toString() ?? '').trim(),
          qty: (item['qty'] as num?)?.toInt() ?? 1,
          bonusQty: (item['bonus_qty'] as num?)?.toInt() ?? 0,
          unitCost: cost,
          discountPct: (item['discount_pct'] as num?)?.toDouble() ?? 0.0,
          profitMarginPct: defaultMarginPct,
          sellingPrice: sell,
          expiryDate: (item['expiry_date']?.toString() ?? '').trim(),
          batchNo: (item['batch_no']?.toString() ?? '').trim(),
          section: (item['section']?.toString() ?? 'أدوية').trim(),
        ));
      }

      final statementRows = <AiExtractedStatementRow>[];
      final rawRows = map['statement_rows'] as List? ?? [];
      for (final row in rawRows) {
        if (row is! Map) continue;
        final d = (row['debit'] as num?)?.toDouble() ?? 0.0;
        final c = (row['credit'] as num?)?.toDouble() ?? 0.0;
        statementRows.add(AiExtractedStatementRow(
          docDate: (row['doc_date']?.toString() ?? docDate).trim(),
          docType: (row['doc_type']?.toString() ?? 'حركة حساب').trim(),
          docNumber: (row['doc_number']?.toString() ?? '').trim(),
          description: (row['description']?.toString() ?? '').trim(),
          referenceNo: (row['reference_no']?.toString() ?? '').trim(),
          debit: d,
          credit: c,
          currencyCode: _normalizeCurrency(row['currency_code']?.toString() ?? currency),
          isBalancedWarning: d > 0 && c > 0,
        ));
      }

      return AiDocumentScanResult(
        documentType: docType,
        partyName: partyName,
        invoiceNumber: invNo,
        docDate: docDate,
        currencyCode: currency,
        reportedTotalDebit: (map['reported_total_debit'] as num?)?.toDouble() ?? 0.0,
        reportedTotalCredit: (map['reported_total_credit'] as num?)?.toDouble() ?? 0.0,
        reportedFinalBalance: (map['reported_final_balance'] as num?)?.toDouble() ?? 0.0,
        purchaseItems: purchaseItems,
        statementRows: statementRows,
        rawSummary: (map['summary']?.toString() ?? '').trim(),
      );
    } catch (e) {
      return AiDocumentScanResult(
        documentType: 'purchase_invoice',
        partyName: '',
        errorMessage: 'تم استلام استجابة من الذكاء الاصطناعي لكن تعذر تحويلها لجدول: $e',
      );
    }
  }
}
