// محرك التحليل الذكي للفواتير وكشوفات الحسابات اليمنية عبر Gemini Vision + الأرشفة الإلكترونية - PharmaOS
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/database/app_database.dart';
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

  double get lineNetTotal => (qty * unitCost) * (1.0 - (discountPct.clamp(0.0, 100.0) / 100.0));
  double get effectiveUnitCost => SmartPricingEngine.calculateEffectiveUnitCostWithBonus(
        unitCost: unitCost,
        paidQty: qty,
        bonusQty: bonusQty,
        discountPct: discountPct,
      );
}

class AiStatementRow {
  String date;
  String docType; // فاتورة آجل | سند قبض | مردود | فاتورة تعويضية | رصيد افتتاحي
  String docNumber;
  String description;
  String referenceNo;
  double debit;
  double credit;
  String currency;
  bool hasIssue;

  AiStatementRow({
    this.date = '',
    this.docType = '',
    this.docNumber = '',
    this.description = '',
    this.referenceNo = '',
    this.debit = 0.0,
    this.credit = 0.0,
    this.currency = 'YER_OLD',
    this.hasIssue = false,
  });
}

class AiScannedDocumentResult {
  final String detectedType; // 'purchase_invoice' | 'account_statement'
  final String partyName;
  final String invoiceNumber;
  final String docDate;
  final String currencyCode;
  final double declaredFinalBalance;
  final List<AiExtractedPurchaseItem> purchaseItems;
  final List<AiStatementRow> statementRows;
  final String archivedImagePath;

  const AiScannedDocumentResult({
    required this.detectedType,
    required this.partyName,
    required this.invoiceNumber,
    required this.docDate,
    required this.currencyCode,
    required this.declaredFinalBalance,
    required this.purchaseItems,
    required this.statementRows,
    required this.archivedImagePath,
  });

  double get statementTotalDebit => statementRows.fold(0.0, (s, r) => s + r.debit);
  double get statementTotalCredit => statementRows.fold(0.0, (s, r) => s + r.credit);
  double get statementComputedBalance => statementTotalDebit - statementTotalCredit;
  double get balanceDiscrepancy => (statementComputedBalance - declaredFinalBalance).abs();
  bool get isStatementBalanced => detectedType != 'account_statement' || declaredFinalBalance == 0 || balanceDiscrepancy <= 1.0;
}

class ArchivedDocumentEntity {
  final int id;
  final String docType;
  final String? partyName;
  final String? referenceNumber;
  final String filePath;
  final String? aiSummary;
  final DateTime createdAt;

  const ArchivedDocumentEntity({
    required this.id,
    required this.docType,
    this.partyName,
    this.referenceNumber,
    required this.filePath,
    this.aiSummary,
    required this.createdAt,
  });
}

class AiDocumentScannerService {
  final AppDatabase _db;
  AiDocumentScannerService(this._db);

  static String _normalizeCurrency(String? raw) {
    final c = (raw ?? '').trim().toUpperCase();
    if (c.contains('SAR') || c.contains('سعودي')) return 'SAR';
    if (c.contains('USD') || c.contains('\$') || c.contains('دولار')) return 'USD';
    if (c.contains('NEW') || c.contains('جديد')) return 'YER_NEW';
    return 'YER_OLD';
  }

  /// أرشفة الصورة محلياً داخل مجلد دائم
  Future<String> archiveImageFile(File sourceFile, String prefix) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'PharmaOS', 'ArchivedDocuments'));
    if (!await dir.exists()) await dir.create(recursive: true);
    final ext = p.extension(sourceFile.path).isEmpty ? '.jpg' : p.extension(sourceFile.path);
    final target = File(p.join(dir.path, '${prefix}_${DateTime.now().millisecondsSinceEpoch}$ext'));
    await sourceFile.copy(target.path);
    return target.path;
  }

  Future<void> saveArchiveRecord({
    required String docType,
    String? partyType,
    int? partyId,
    String? partyName,
    int? referenceId,
    String? referenceNumber,
    required String filePath,
    String? aiSummary,
  }) async {
    final nowTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _db.customStatement(
      'INSERT INTO archived_documents '
      '(doc_type, party_type, party_id, party_name, reference_id, reference_number, file_path, ai_summary, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [docType, partyType, partyId, partyName, referenceId, referenceNumber, filePath, aiSummary, nowTs],
    );
  }

  Future<List<ArchivedDocumentEntity>> getArchivedDocuments() async {
    final rows = await _db.customSelect(
      'SELECT * FROM archived_documents ORDER BY created_at DESC, id DESC LIMIT 200;',
    ).get();
    return rows.map((r) {
      return ArchivedDocumentEntity(
        id: r.read<int>('id'),
        docType: r.read<String>('doc_type'),
        partyName: r.readNullable<String>('party_name'),
        referenceNumber: r.readNullable<String>('reference_number'),
        filePath: r.read<String>('file_path'),
        aiSummary: r.readNullable<String>('ai_summary'),
        createdAt: DateTime.fromMillisecondsSinceEpoch(r.read<int>('created_at') * 1000),
      );
    }).toList();
  }

  /// تحليل صورة فاتورة مشتريات أو كشف حساب شركة أدوية يمنية عبر Gemini Vision
  Future<AiScannedDocumentResult> analyzeDocumentImage(
    File imageFile, {
    String? preferredMode, // null = auto | 'purchase_invoice' | 'account_statement'
  }) async {
    final archivedPath = await archiveImageFile(imageFile, 'AI_DOC');
    final bytes = await imageFile.readAsBytes();
    final b64 = base64Encode(bytes);
    final defaultMargin = await SmartPricingEngine.getDefaultMarginPct();

    final systemInstruction = '''
أنت محاسب صيدلاني خبير في أنظمة الصيدليات بالسوق اليمني ومحلل مستندات عبر الرؤية الحاسوبية.
حلل الصورة المرفقة بدقة وحدد تلقائياً هل هي:
1) "purchase_invoice": فاتورة مشتريات تفصيلية بأصناف أدوية.
2) "account_statement": كشف حساب مورد / شركة أدوية (مثل كشوفات شركات الأدوية اليمنية التي تحتوي على الرصيد الافتتاحي، فاتورة مبيعات آجل، سند قبض نقدي، مردود فاتورة، فاتورة تعويضية، رقم المرجع، مدين، دائن، وإجمالي الرصيد النهائي).

أعد JSON صحيحاً فقط بدون أي نص إضافي بالبنية التالية:
{
  "detectedType": "purchase_invoice" أو "account_statement",
  "partyName": "اسم الشركة أو المورد أو الوكيل",
  "invoiceNumber": "رقم الفاتورة إن وجد",
  "docDate": "YYYY-MM-DD",
  "currency": "YER_OLD" أو "YER_NEW" أو "SAR" أو "USD",
  "declaredFinalBalance": 0.0,
  "purchaseItems": [
    {
      "name": "اسم الصنف",
      "qty": 10,
      "bonusQty": 0,
      "unitCost": 1500.0,
      "discountPct": 0.0,
      "expiryDate": "2027-12-31",
      "batchNo": "",
      "section": "أدوية"
    }
  ],
  "statementRows": [
    {
      "date": "2026-08-29",
      "docType": "رصيد افتتاحي / فاتورة مبيعات آجل / سند قبض نقدي / مردود فاتورة مبيعات / فاتورة تعويضية",
      "docNumber": "3100",
      "description": "البيان كما هو مكتوب",
      "referenceNo": "3100",
      "debit": 0.0,
      "credit": 0.0,
      "currency": "YER_OLD"
    }
  ]
}
ملاحظات مهمة:
- احذر من الخلط بين عمود (مدين) وعمود (دائن) في كشوف الحسابات، وتأكد من الأرقام بدقة (حذف الفواصل من الأرقام).
- إذا كان المستند كشف حساب، اجعل الرصيد الافتتاحي أول سطر في statementRows وضع قيمته في debit أو credit حسب عموده، وضع إجمالي الرصيد النهائي في declaredFinalBalance.
''';

    final prompt = preferredMode == 'account_statement'
        ? 'استخرج كافة سطور كشف الحساب المرفق بدقة (التاريخ، نوع المستند، الرقم، البيان، رقم المرجع، مدين، دائن، العملة، والرصيد النهائي).'
        : (preferredMode == 'purchase_invoice'
            ? 'استخرج كافة بنود فاتورة المشتريات المرفقة (المورد، الرقم، التاريخ، الأصناف، الكمية، البونص، سعر الشراء، الخصم، الصلاحية، رقم التشغيلة).'
            : 'حدد نوع المستند (فاتورة مشتريات أو كشف حساب) واستخرج كافة البيانات بدقة تامة.');

    final raw = await GeminiOnlineAiService.askAi(
      prompt: prompt,
      imageBase64: b64,
      customSystemInstruction: systemInstruction,
      jsonMode: true,
    );

    String clean = raw.trim();
    if (clean.startsWith('```json')) clean = clean.substring(7);
    if (clean.startsWith('```')) clean = clean.substring(3);
    if (clean.endsWith('```')) clean = clean.substring(0, clean.length - 3);
    final decoded = jsonDecode(clean.trim()) as Map<String, dynamic>;

    final detected = (decoded['detectedType'] ?? preferredMode ?? 'purchase_invoice').toString();
    final currency = _normalizeCurrency(decoded['currency']?.toString());

    final pItems = <AiExtractedPurchaseItem>[];
    if (decoded['purchaseItems'] is List) {
      for (final rawItem in decoded['purchaseItems'] as List) {
        if (rawItem is! Map) continue;
        final cost = (rawItem['unitCost'] as num?)?.toDouble() ?? 0.0;
        final sell = SmartPricingEngine.calculateSellingPrice(cost: cost, marginPct: defaultMargin);
        pItems.add(AiExtractedPurchaseItem(
          name: (rawItem['name'] ?? 'صنف').toString(),
          qty: (rawItem['qty'] as num?)?.toInt() ?? 1,
          bonusQty: (rawItem['bonusQty'] as num?)?.toInt() ?? 0,
          unitCost: cost,
          discountPct: (rawItem['discountPct'] as num?)?.toDouble() ?? 0.0,
          profitMarginPct: defaultMargin,
          sellingPrice: sell,
          expiryDate: (rawItem['expiryDate'] ?? '').toString(),
          batchNo: (rawItem['batchNo'] ?? '').toString(),
          section: (rawItem['section'] ?? 'أدوية').toString(),
        ));
      }
    }

    final sRows = <AiStatementRow>[];
    if (decoded['statementRows'] is List) {
      for (final rawRow in decoded['statementRows'] as List) {
        if (rawRow is! Map) continue;
        final d = (rawRow['debit'] as num?)?.toDouble() ?? 0.0;
        final c = (rawRow['credit'] as num?)?.toDouble() ?? 0.0;
        sRows.add(AiStatementRow(
          date: (rawRow['date'] ?? '').toString(),
          docType: (rawRow['docType'] ?? '').toString(),
          docNumber: (rawRow['docNumber'] ?? '').toString(),
          description: (rawRow['description'] ?? '').toString(),
          referenceNo: (rawRow['referenceNo'] ?? '').toString(),
          debit: d,
          credit: c,
          currency: _normalizeCurrency(rawRow['currency']?.toString() ?? currency),
          hasIssue: (d == 0 && c == 0) || (d > 0 && c > 0),
        ));
      }
    }

    return AiScannedDocumentResult(
      detectedType: detected,
      partyName: (decoded['partyName'] ?? '').toString(),
      invoiceNumber: (decoded['invoiceNumber'] ?? '').toString(),
      docDate: (decoded['docDate'] ?? DateTime.now().toIso8601String().split('T').first).toString(),
      currencyCode: currency,
      declaredFinalBalance: (decoded['declaredFinalBalance'] as num?)?.toDouble() ?? 0.0,
      purchaseItems: pItems,
      statementRows: sRows,
      archivedImagePath: archivedPath,
    );
  }
}
