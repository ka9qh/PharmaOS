// محرك التحليل الذكي السريع للفواتير وكشوفات الحسابات اليمنية عبر Gemini Vision + الأرشفة الإلكترونية المربوطة - PharmaOS
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/database/app_database.dart';
import '../../../core/services/app_refresh_bus.dart';
import '../../../core/services/gemini_online_ai_service.dart';
import '../../../core/utils/smart_pricing_engine.dart';
import 'ai_document_enhancer_service.dart';

class AiExtractedPurchaseItem {
  String name;
  int qty;
  int bonusQty;
  double unitCost;
  double discountPct;
  double profitMarginPct;
  double sellingPrice; // سعر بيع الباكت
  int stripsPerPack;
  int pillsPerStrip;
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
    this.stripsPerPack = 1,
    this.pillsPerStrip = 1,
    this.expiryDate = '',
    this.batchNo = '',
    this.section = 'أدوية',
  });

  int get safeStripsPerPack => stripsPerPack > 0 ? stripsPerPack : 1;
  int get safePillsPerStrip => pillsPerStrip > 0 ? pillsPerStrip : 1;
  int get pillsPerPack => safeStripsPerPack * safePillsPerStrip;

  double get effectiveUnitCost => SmartPricingEngine.calculateEffectiveUnitCostWithBonus(
        unitCost: unitCost,
        paidQty: qty,
        bonusQty: bonusQty,
        discountPct: discountPct,
      );

  double get packSellingPrice =>
      sellingPrice > 0 ? sellingPrice : SmartPricingEngine.calculateSellingPrice(cost: effectiveUnitCost, marginPct: profitMarginPct);

  double get stripSellingPrice =>
      double.parse((packSellingPrice / safeStripsPerPack).toStringAsFixed(2));

  double get pillSellingPrice =>
      double.parse((packSellingPrice / pillsPerPack).toStringAsFixed(2));

  double get lineTotal => double.parse(((qty * unitCost) * (1.0 - (discountPct / 100.0))).toStringAsFixed(2));

  void applyProfitMargin(double marginPct) {
    profitMarginPct = marginPct;
    final baseCost = effectiveUnitCost > 0 ? effectiveUnitCost : unitCost;
    sellingPrice = SmartPricingEngine.calculateSellingPrice(cost: baseCost, marginPct: marginPct);
  }

  void roundSellingPriceToNearest(double step) {
    if (step <= 0) return;
    final cur = packSellingPrice;
    final rounded = ((cur / step).round() * step).toDouble();
    sellingPrice = double.parse(rounded.toStringAsFixed(2));
    final baseCost = effectiveUnitCost > 0 ? effectiveUnitCost : unitCost;
    if (baseCost > 0) {
      profitMarginPct = double.parse((((sellingPrice - baseCost) / baseCost) * 100.0).toStringAsFixed(1));
    }
  }

  AiExtractedPurchaseItem copy() => AiExtractedPurchaseItem(
        name: name,
        qty: qty,
        bonusQty: bonusQty,
        unitCost: unitCost,
        discountPct: discountPct,
        profitMarginPct: profitMarginPct,
        sellingPrice: sellingPrice,
        stripsPerPack: stripsPerPack,
        pillsPerStrip: pillsPerStrip,
        expiryDate: expiryDate,
        batchNo: batchNo,
        section: section,
      );
}

class AiInvoiceCoPilotResult {
  final String replyText;
  final int appliedChangesCount;
  final List<AiExtractedPurchaseItem> updatedItems;
  final String? modelUsed;

  const AiInvoiceCoPilotResult({
    required this.replyText,
    required this.appliedChangesCount,
    required this.updatedItems,
    this.modelUsed,
  });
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
  final String finalBalanceInWords;
  final String clarifiedTranscript; // توضيح كامل النصوص والمحتوى المقروء من الصورة بالذكاء الاصطناعي
  final List<AiExtractedPurchaseItem> purchaseItems;
  final List<AiExtractedStatementRow> statementRows;
  final List<File> enhancedFiles;
  final String enhancementSummary;
  final bool doubleChecked;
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
    this.finalBalanceInWords = '',
    this.clarifiedTranscript = '',
    this.purchaseItems = const [],
    this.statementRows = const [],
    this.enhancedFiles = const [],
    this.enhancementSummary = '',
    this.doubleChecked = false,
    this.rawSummary = '',
    this.errorMessage,
  });

  AiDocumentScanResult copyWith({
    List<File>? enhancedFiles,
    String? enhancementSummary,
    bool? doubleChecked,
    String? clarifiedTranscript,
  }) {
    return AiDocumentScanResult(
      documentType: documentType,
      partyName: partyName,
      invoiceNumber: invoiceNumber,
      docDate: docDate,
      currencyCode: currencyCode,
      reportedTotalDebit: reportedTotalDebit,
      reportedTotalCredit: reportedTotalCredit,
      reportedFinalBalance: reportedFinalBalance,
      finalBalanceInWords: finalBalanceInWords,
      clarifiedTranscript: clarifiedTranscript ?? this.clarifiedTranscript,
      purchaseItems: purchaseItems,
      statementRows: statementRows,
      enhancedFiles: enhancedFiles ?? this.enhancedFiles,
      enhancementSummary: enhancementSummary ?? this.enhancementSummary,
      doubleChecked: doubleChecked ?? this.doubleChecked,
      rawSummary: rawSummary,
      errorMessage: errorMessage,
    );
  }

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

/// تجهيز الصورة في Isolate منفصل بنقاء أصلي كامل (بدون أي تلاعب بالسطوع أو مسح للحبر) وبأعلى دقة (2200px) لقراءة النصوص وخط اليد
Uint8List enhanceImageForVision(Uint8List rawBytes) {
  try {
    var decoded = img.decodeImage(rawBytes);
    if (decoded == null) return rawBytes;
    decoded = img.bakeOrientation(decoded);
    const maxDim = 2200;
    if (decoded.width > maxDim || decoded.height > maxDim) {
      decoded = decoded.width >= decoded.height
          ? img.copyResize(decoded, width: maxDim, interpolation: img.Interpolation.cubic)
          : img.copyResize(decoded, height: maxDim, interpolation: img.Interpolation.cubic);
    }
    return Uint8List.fromList(img.encodeJpg(decoded, quality: 92));
  } catch (_) {
    return rawBytes;
  }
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

  /// تحليل صورة أو عدة صور مع توضيح كامل النصوص والمحتوى بالذكاء الاصطناعي بأحدث نماذج Gemini (3 Flash) بدون تشويه الصورة الأصلية
  Future<AiDocumentScanResult> analyzeImages(
    List<File> files, {
    double defaultMarginPct = 20.0,
    bool enhanceWithAi = true,
    int manualRotationDegrees = 0,
    void Function(String step)? onProgress,
  }) async {
    if (files.isEmpty) {
      return const AiDocumentScanResult(
        documentType: 'purchase_invoice',
        partyName: '',
        errorMessage: 'لم يتم اختيار أي صورة للتحليل.',
      );
    }

    const prompt = '''
أنت محاسب صيدليات يمني خبير جداً ومحلل مستندات طبية ومالية محترف متخصص في قراءة الفواتير المطبوعة، وكشوفات حسابات شركات الأدوية اليمنية، وفواتير خط اليد العربي والإنجليزي بدقة 100% وبدون أي تأليف أو هلوسة.

حلل صور المستند المرفق سطراً بسطر من الأعلى إلى الأسفل واكتشف نوعه تلقائياً:
- "purchase_invoice": فاتورة مشتريات أدوية/مستحضرات تفصيلية (مطبوعة أو خط يد) بها جدول أصناف وكميات وأسعار.
- "supplier_statement": كشف حساب مورد أو شركة أدوية يمنية يحتوي على جدول حركات (تاريخ، نوع المستند، رقم المستند، البيان، رقم المرجع، مدين، دائن، الرصيد).
- "legacy_debt": سند دين قديم أو فاتورة إجمالية بدون جدول أصناف أو جدول حركات.

⚠️ قواعد صارمة غير قابلة للتجاوز (قانون منع الأخطاء والهلوسة ودقة Gemini الفائقة):
1. **قراءة الورقة حتى لو كانت مائلة أو مقلوبة أو باهتة الحبر:** إذا كانت الصورة مصورة بزاوية أو مقلوبة (90°/180°/270°)، اقرأها ذهنياً بالاتجاه الصحيح بدقة متناهية حرفاً بحرف ورقماً برقم.
2. **ممنوع منعاً باتاً اختراع أو تخمين أي صنف أو حركة أو اسم غير موجود فعلياً في الصورة!** انقل الكلمات والأرقام الموجودة في الصورة حرفياً فقط.
3. **التمييز الدقيق بين اسم الشركة المُصدِرة واسم الصيدلية (العميل):**
   - في كشوف الحسابات اليمنية: ابحث أولاً عن اسم الشركة أو المؤسسة الدوائية في الترويسة أو الختم، وإذا لم تظهر ترويسة الشركة فاكتب الاسم الواضح في خانة الحساب/الصيدلية بدقة حرفية كما في الورقة، وانتبه للحروف العربية المتشابهة في الخط المطبوع ولا تخمن اسماً غير مكتوب!
4. **اقرأ الجدول بالكامل وبنفس الترتيب من أول سطر حتى آخر سطر** دون دمج سطرين أو تخطي أي سطر (سواء كان فاتورة مبيعات آجل، سند قبض نقدي، دفعة تسديد، إشعار مرتجع، فاتورة تعويضية، رصيد افتتاحي، أو أصناف فاتورة شراء).
5. **التحقق الحسابي الثلاثي من المبلغ النهائي (إلزامي 100%):**
   - اقرأ «تفقيد المبلغ بالحروف العربية» في أسفل الورقة كلمةً بكلمة واكتبه حرفياً في `final_balance_in_words` (انتبه للفرق الدقيق بين الأرقام المتشابهة مثل 6 و 8 أو 4 و 9).
   - اجمع عمود `debit` وعمود `credit` لجميع السطور المستخرجة وتأكد أن `(إجمالي المدين - إجمالي الدائن)` يطابق **الرصيد النهائي بالأرقام** و**تفقيد المبلغ بالحروف** بدقة تامة! إذا اختلف رقم غير واضح فصحّحه ليطابق التفقيد الكتابي والحساب الرياضي الدقيق!
6. **انقل نص البيان ونوع المستند بدقة كما في الورقة:** مثل (`دفعة من الحساب`، `دفعة تسديد`، `سند قبض نقدي`، `فاتورة مبيعات آجل`، `فاتورة تعويضية`، `مرتجع مبيعات`، `رصيد افتتاحي`) ولا تغير أو تختصر المعنى.
7. **توحيد الأرقام والتواريخ:** حوّل الأرقام الهندية (٠١٢٣٤٥٦٧٨٩) إلى غربية (0123456789) بدون فواصل داخل القيم الرقمية، ووحّد التواريخ إلى `YYYY-MM-DD` بدقة كما هي في عمود التاريخ (انتبه للسنة الفعلية في الورقة، لا تفترض سنة خاطئة!).
8. **في فواتير المشتريات:** استخرج التعبئة إن ذُكرت (مثلاً 3×10 يعني strips_per_pack=3 و pills_per_strip=10)، والكمية والبونص/المجاني وسعر الوحدة والخصم وتاريخ الصلاحية ورقم التشغيلة؛ إن كان السعر الظاهر هو إجمالي السطر فاقسمه على qty لإخراج unit_cost الدقيق.
9. إذا كان اسم المورد أو رقم الفاتورة غير مكتوب أو غير مقروء تماماً فاتركه نصاً فارغاً "" ولا تخترع بيانات.

أعد الإجابة بصيغة JSON صافية مطابقة تماماً لهذا الهيكل:
{
  "document_type": "purchase_invoice | supplier_statement | legacy_debt",
  "party_name": "اسم الشركة أو المورد أو العميل كما في ترويسة المستند",
  "invoice_number": "رقم الفاتورة إن وجد أو نص فارغ",
  "doc_date": "YYYY-MM-DD",
  "currency_code": "YER_OLD | YER_NEW | SAR | USD",
  "reported_total_debit": 0,
  "reported_total_credit": 0,
  "reported_final_balance": 0,
  "final_balance_in_words": "المبلغ مكتوباً بالحروف العربية كما في أسفل الورقة إن وجد أو نص فارغ",
  "clarified_transcript_ar": "نص واضح ومنسق ومقروء بالكامل لكل ما هو مكتوب داخل الصورة (الترويسة + التاريخ + كافة السطور والأرقام + التذييل وتفقيد المبلغ) لمساعدة المدير على قراءة أي نص غير واضح بالصورة",
  "summary": "ملخص مختصر ودقيق بالعربية للمستند كما في الصورة",
  "purchase_items": [
    {
      "name": "اسم الصنف التجاري حرفياً",
      "qty": 1,
      "bonus_qty": 0,
      "unit_cost": 0,
      "discount_pct": 0,
      "strips_per_pack": 1,
      "pills_per_strip": 1,
      "expiry_date": "YYYY-MM-DD",
      "batch_no": "",
      "section": "أدوية"
    }
  ],
  "statement_rows": [
    {
      "doc_date": "YYYY-MM-DD",
      "doc_type": "رصيد افتتاحي | فاتورة مبيعات آجل | سند قبض نقدي | دفعة تسديد | إشعار مرتجع | فاتورة تعويضية",
      "doc_number": "رقم المستند حرفياً",
      "description": "البيان حرفياً كما في الجدول",
      "reference_no": "رقم المرجع إن وجد",
      "debit": 0,
      "credit": 0,
      "currency_code": "YER_OLD"
    }
  ]
}
''';

    final imagesB64 = <String>[];
    final enhancedFiles = <File>[];
    final enhancementNotes = <String>[];

    for (int i = 0; i < files.length; i++) {
      final file = files[i];
      try {
        onProgress?.call('✨ الخطوة 1/2: جاري تجهيز الصورة الأصلية ${i + 1}/${files.length} بدقة عالية دون أي تشويه للألوان أو الحبر...');
        final prepared = await AiDocumentEnhancerService.prepareCleanDocumentFile(
          file,
          rotationDegrees: manualRotationDegrees,
        );
        enhancedFiles.add(prepared.enhancedFile);
        enhancementNotes.add(prepared.plan.summaryAr);
        imagesB64.add(base64Encode(prepared.enhancedBytes));
      } catch (e) {
        return AiDocumentScanResult(
          documentType: 'purchase_invoice',
          partyName: '',
          errorMessage: 'تعذرت قراءة ملف الصورة: $e',
        );
      }
    }

    onProgress?.call('🤖 الخطوة 2/2: جاري توضيح النصوص وقراءة كافة الجداول وتفقيد المبلغ بالحروف عبر Gemini 4 Hydrogen...');
    final aiRes = await GeminiOnlineAiService.generateStructuredJson(
      prompt: prompt,
      imagesBase64: imagesB64,
      temperature: 0.05,
      timeoutPerAttempt: const Duration(seconds: 70),
    );

    if (aiRes.text != null && aiRes.text!.isNotEmpty) {
      var parsed = _parseJsonResponse(aiRes.text!, defaultMarginPct: defaultMarginPct);
      bool didSecondPass = false;

      // مراجعة سريعة ثانية فقط إذا ظهر فرق واضح في التوازن الحسابي للكشف
      if (parsed.errorMessage == null &&
          parsed.statementRows.isNotEmpty &&
          !parsed.isStatementBalanced) {
        onProgress?.call('🔍 تدقيق إضافي سريع: مطابقة مجموع الأسطر مع تفقيد المبلغ بالحروف...');
        final verifyPrompt = '''
أنت مدقق حسابات صيدليات يمني. قارن الصورة الأصلية المرفقة مع القراءة الأولى أدناه، وصحّح أي رقم مقروء بشكل غير دقيق حتى يتطابق (إجمالي المدين - إجمالي الدائن) مع الرصيد النهائي وتفقيد المبلغ بالحروف في أسفل الورقة.
القراءة الأولى:
${aiRes.text}
أعد نفس هيكل JSON الكامل مصححاً بدون أي كلام خارج JSON.
''';
        final pass2 = await GeminiOnlineAiService.generateStructuredJson(
          prompt: verifyPrompt,
          imagesBase64: imagesB64,
          temperature: 0.02,
          timeoutPerAttempt: const Duration(seconds: 30),
        );
        if (pass2.text != null && pass2.text!.isNotEmpty) {
          final parsed2 = _parseJsonResponse(pass2.text!, defaultMarginPct: defaultMarginPct);
          if (parsed2.errorMessage == null && parsed2.statementRows.isNotEmpty) {
            final diff1 = (parsed.computedNetBalance - parsed.reportedFinalBalance.abs()).abs();
            final diff2 = (parsed2.computedNetBalance - parsed2.reportedFinalBalance.abs()).abs();
            if (parsed2.isStatementBalanced || diff2 <= diff1) {
              parsed = parsed2;
              didSecondPass = true;
            }
          }
        }
      }

      return parsed.copyWith(
        enhancedFiles: enhancedFiles,
        enhancementSummary: enhancementNotes.isNotEmpty ? enhancementNotes.first : '',
        doubleChecked: didSecondPass,
      );
    }

    return AiDocumentScanResult(
      documentType: 'purchase_invoice',
      partyName: '',
      enhancedFiles: enhancedFiles,
      enhancementSummary: enhancementNotes.isNotEmpty ? enhancementNotes.first : '',
      errorMessage: aiRes.error ?? 'تعذر تحليل الصورة بالذكاء الاصطناعي. تأكد من الاتصال بالإنترنت ومفتاح Gemini API.',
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
        final qty = (item['qty'] as num?)?.toInt() ?? 1;
        final bonusQty = (item['bonus_qty'] as num?)?.toInt() ?? 0;
        final discPct = (item['discount_pct'] as num?)?.toDouble() ?? 0.0;
        final strips = ((item['strips_per_pack'] as num?)?.toInt() ?? 1).clamp(1, 500);
        final pills = ((item['pills_per_strip'] as num?)?.toInt() ?? 1).clamp(1, 500);
        final effCost = SmartPricingEngine.calculateEffectiveUnitCostWithBonus(
          unitCost: cost,
          paidQty: qty,
          bonusQty: bonusQty,
          discountPct: discPct,
        );
        final sell = SmartPricingEngine.calculateSellingPrice(
          cost: effCost > 0 ? effCost : cost,
          marginPct: defaultMarginPct,
        );
        purchaseItems.add(AiExtractedPurchaseItem(
          name: (item['name']?.toString() ?? '').trim(),
          qty: qty,
          bonusQty: bonusQty,
          unitCost: cost,
          discountPct: discPct,
          profitMarginPct: defaultMarginPct,
          sellingPrice: sell,
          stripsPerPack: strips,
          pillsPerStrip: pills,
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
        finalBalanceInWords: (map['final_balance_in_words']?.toString() ?? '').trim(),
        clarifiedTranscript: (map['clarified_transcript_ar']?.toString() ?? '').trim(),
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

  /// تنفيذ أوامر تعديل مهيكلة على جدول أصناف فاتورة المشتريات (مستقلة وقابلة للاختبار الآلي)
  static ({List<AiExtractedPurchaseItem> items, int changes}) applyCoPilotOperations(
    List<AiExtractedPurchaseItem> sourceItems,
    List<Map<String, dynamic>> operations,
  ) {
    final list = sourceItems.map((e) => e.copy()).toList();
    int changes = 0;

    for (final opMap in operations) {
      final op = (opMap['op']?.toString() ?? '').trim().toLowerCase();
      if (op == 'set_margin_all') {
        final pct = (opMap['margin_pct'] as num?)?.toDouble();
        if (pct != null && pct >= 0 && pct <= 500) {
          for (final item in list) {
            item.applyProfitMargin(pct);
            changes++;
          }
        }
      } else if (op == 'set_margin_item') {
        final idx1 = (opMap['index'] as num?)?.toInt();
        final pct = (opMap['margin_pct'] as num?)?.toDouble();
        if (idx1 != null && idx1 >= 1 && idx1 <= list.length && pct != null && pct >= 0 && pct <= 500) {
          list[idx1 - 1].applyProfitMargin(pct);
          changes++;
        }
      } else if (op == 'round_prices') {
        final step = (opMap['step'] as num?)?.toDouble() ?? 50.0;
        if (step > 0) {
          for (final item in list) {
            item.roundSellingPriceToNearest(step);
            changes++;
          }
        }
      } else if (op == 'set_selling_price') {
        final idx1 = (opMap['index'] as num?)?.toInt();
        final price = (opMap['selling_price'] as num?)?.toDouble();
        if (idx1 != null && idx1 >= 1 && idx1 <= list.length && price != null && price >= 0) {
          final item = list[idx1 - 1];
          item.sellingPrice = double.parse(price.toStringAsFixed(2));
          final baseCost = item.effectiveUnitCost > 0 ? item.effectiveUnitCost : item.unitCost;
          if (baseCost > 0) {
            item.profitMarginPct = double.parse((((item.sellingPrice - baseCost) / baseCost) * 100.0).toStringAsFixed(1));
          }
          changes++;
        }
      } else if (op == 'set_packaging') {
        final idx1 = (opMap['index'] as num?)?.toInt();
        if (idx1 != null && idx1 >= 1 && idx1 <= list.length) {
          final item = list[idx1 - 1];
          final strips = (opMap['strips_per_pack'] as num?)?.toInt();
          final pills = (opMap['pills_per_strip'] as num?)?.toInt();
          if (strips != null && strips > 0) item.stripsPerPack = strips;
          if (pills != null && pills > 0) item.pillsPerStrip = pills;
          changes++;
        }
      } else if (op == 'set_bonus') {
        final idx1 = (opMap['index'] as num?)?.toInt();
        final bonus = (opMap['bonus_qty'] as num?)?.toInt();
        if (idx1 != null && idx1 >= 1 && idx1 <= list.length && bonus != null && bonus >= 0) {
          list[idx1 - 1].bonusQty = bonus;
          list[idx1 - 1].applyProfitMargin(list[idx1 - 1].profitMarginPct);
          changes++;
        }
      } else if (op == 'set_cost') {
        final idx1 = (opMap['index'] as num?)?.toInt();
        final cost = (opMap['unit_cost'] as num?)?.toDouble();
        if (idx1 != null && idx1 >= 1 && idx1 <= list.length && cost != null && cost >= 0) {
          list[idx1 - 1].unitCost = cost;
          list[idx1 - 1].applyProfitMargin(list[idx1 - 1].profitMarginPct);
          changes++;
        }
      } else if (op == 'delete_item') {
        final idx1 = (opMap['index'] as num?)?.toInt();
        if (idx1 != null && idx1 >= 1 && idx1 <= list.length) {
          list.removeAt(idx1 - 1);
          changes++;
        }
      }
    }

    return (items: list, changes: changes);
  }

  /// محلل أوامر حتمي محلي كاحتياط فوري للأوامر الشائعة (مثل التسعير والتقريب والتحقق من المجموع)
  static AiInvoiceCoPilotResult? tryLocalDeterministicCoPilot({
    required String command,
    required List<AiExtractedPurchaseItem> items,
    double reportedInvoiceTotal = 0.0,
    String currencyCode = 'YER_OLD',
  }) {
    final normalized = command.trim().replaceAll('٪', '%');
    final ops = <Map<String, dynamic>>[];

    // تقريب الأسعار لأقرب X
    final roundMatch = RegExp(r'(قرب|قرّب|round).*?(\d+(?:\.\d+)?)', caseSensitive: false).firstMatch(normalized);
    if (roundMatch != null) {
      final step = double.tryParse(roundMatch.group(2) ?? '') ?? 50.0;
      ops.add({'op': 'round_prices', 'step': step});
      final applied = applyCoPilotOperations(items, ops);
      return AiInvoiceCoPilotResult(
        replyText: 'تم تقريب أسعار بيع جميع الأصناف (${applied.items.length} صنف) لأقرب ${step.toStringAsFixed(0)} $currencyCode مع تحديث أسعار الباكت والشريط والحبة.',
        appliedChangesCount: applied.changes,
        updatedItems: applied.items,
        modelUsed: 'local-copilot',
      );
    }

    // تسعير الكل على X% (مع استثناء اختياري مثل: ما عدا الصنف الأول 30%)
    final allMarginMatch = RegExp(r'(سعر|سعّر|اربح|ربح|هامش|نسب|margin).*?(الكل|جميع|all).*?(\d+(?:\.\d+)?)\s*%?', caseSensitive: false)
        .firstMatch(normalized);
    if (allMarginMatch != null) {
      final basePct = double.tryParse(allMarginMatch.group(3) ?? '');
      if (basePct != null) {
        ops.add({'op': 'set_margin_all', 'margin_pct': basePct});
        final excMatch = RegExp(r'(ما\s*عدا|عدا|إلا|الا|except).*?(الأول|الاول|الثاني|الثالث|الرابع|الخامس|رقم\s*\d+|\d+).*?(\d+(?:\.\d+)?)\s*%?', caseSensitive: false)
            .firstMatch(normalized);
        String extraMsg = '';
        if (excMatch != null) {
          final targetWord = excMatch.group(2) ?? '';
          final excPct = double.tryParse(excMatch.group(3) ?? '');
          int? idx;
          if (targetWord.contains('الأول') || targetWord.contains('الاول')) {
            idx = 1;
          } else if (targetWord.contains('الثاني')) {
            idx = 2;
          } else if (targetWord.contains('الثالث')) {
            idx = 3;
          } else if (targetWord.contains('الرابع')) {
            idx = 4;
          } else if (targetWord.contains('الخامس')) {
            idx = 5;
          } else {
            idx = int.tryParse(targetWord.replaceAll(RegExp(r'[^0-9]'), ''));
          }
          if (idx != null && excPct != null) {
            ops.add({'op': 'set_margin_item', 'index': idx, 'margin_pct': excPct});
            extraMsg = ' باستثناء الصنف #$idx بنسبة ${excPct.toStringAsFixed(0)}%';
          }
        }
        final applied = applyCoPilotOperations(items, ops);
        return AiInvoiceCoPilotResult(
          replyText: 'تم تسعير جميع الأصناف بنسبة ربح ${basePct.toStringAsFixed(0)}%$extraMsg وتحديث أسعار بيع الباكت والشريط والحبة تلقائياً ✓',
          appliedChangesCount: applied.changes,
          updatedItems: applied.items,
          modelUsed: 'local-copilot',
        );
      }
    }

    // التحقق من تطابق المجموع الحسابي
    if (normalized.contains('مجموع') || normalized.contains('تطابق') || normalized.contains('تحقق')) {
      final computed = items.fold<double>(0.0, (s, i) => s + i.lineTotal);
      final diff = reportedInvoiceTotal > 0 ? (computed - reportedInvoiceTotal).abs() : 0.0;
      final fmt = NumberFormat('#,##0.##', 'en');
      if (reportedInvoiceTotal <= 0) {
        return AiInvoiceCoPilotResult(
          replyText: 'مجموع الأصناف الحالي في الجدول = ${fmt.format(computed)} $currencyCode (${items.length} صنف). لم يُرصد إجمالي مكتوب في الفاتورة للمقارنة التلقائية؛ يرجى مقارنته مع أسفل الصورة.',
          appliedChangesCount: 0,
          updatedItems: items,
          modelUsed: 'local-copilot',
        );
      }
      final balanced = diff <= 5.0;
      return AiInvoiceCoPilotResult(
        replyText: balanced
            ? '✅ المجموع متطابق تماماً! مجموع أسطر الجدول (${fmt.format(computed)}) يطابق إجمالي الفاتورة المستخرج (${fmt.format(reportedInvoiceTotal)}) $currencyCode.'
            : '⚠️ يوجد فرق بمقدار ${fmt.format(diff)} $currencyCode بين مجموع الجدول (${fmt.format(computed)}) وإجمالي الفاتورة في الصورة (${fmt.format(reportedInvoiceTotal)}). راجع الخصومات أو الكميات في الجدول.',
        appliedChangesCount: 0,
        updatedItems: items,
        modelUsed: 'local-copilot',
      );
    }

    return null;
  }

  /// الدردشة التفاعلية المدمجة بجانب الفاتورة (AI Invoice Co-Pilot) عبر محرك Gemini الحي الشغال
  Future<AiInvoiceCoPilotResult> runInvoiceCoPilotCommand({
    required String command,
    required List<AiExtractedPurchaseItem> items,
    double reportedInvoiceTotal = 0.0,
    String currencyCode = 'YER_OLD',
    List<File> invoiceImages = const [],
  }) async {
    final tableJson = List.generate(items.length, (i) {
      final it = items[i];
      return {
        'index': i + 1,
        'name': it.name,
        'qty': it.qty,
        'bonus_qty': it.bonusQty,
        'unit_cost': it.unitCost,
        'discount_pct': it.discountPct,
        'effective_unit_cost': it.effectiveUnitCost,
        'profit_margin_pct': it.profitMarginPct,
        'pack_selling_price': it.packSellingPrice,
        'strips_per_pack': it.safeStripsPerPack,
        'pills_per_strip': it.safePillsPerStrip,
        'line_total': it.lineTotal,
        'expiry_date': it.expiryDate,
        'batch_no': it.batchNo,
      };
    });

    final computedTotal = items.fold<double>(0.0, (s, i) => s + i.lineTotal);

    final prompt = '''
أنت مساعد محاسبي ذكي (AI Invoice Co-Pilot) داخل نظام صيدليات PharmaOS بجانب جدول فاتورة مشتريات قيد المراجعة.
بيانات الجدول الحالية (${items.length} صنف، العملة: $currencyCode):
${jsonEncode(tableJson)}

مجموع الجدول المحسوب: ${computedTotal.toStringAsFixed(2)} $currencyCode
إجمالي الفاتورة المستخرج من الصورة: ${reportedInvoiceTotal.toStringAsFixed(2)} $currencyCode

أمر المدير المطلوب تنفيذه الآن:
"$command"

أعد JSON صافياً تماماً بهذا الشكل فقط:
{
  "reply": "رد عربي واضح ومختصر يشرح ما تم تنفيذه أو نتيجة الفحص بدقة",
  "operations": [
    {"op": "set_margin_all", "margin_pct": 20},
    {"op": "set_margin_item", "index": 1, "margin_pct": 30},
    {"op": "round_prices", "step": 50},
    {"op": "set_selling_price", "index": 2, "selling_price": 1500},
    {"op": "set_packaging", "index": 1, "strips_per_pack": 3, "pills_per_strip": 10},
    {"op": "set_bonus", "index": 1, "bonus_qty": 2},
    {"op": "set_cost", "index": 1, "unit_cost": 1200},
    {"op": "delete_item", "index": 3}
  ]
}
قواعد إلزامية:
- أضف فقط العمليات المطلوبة فعلياً في "operations" (اجعلها [] إذا كان الأمر سؤالاً أو تحققاً فقط دون تعديل).
- الفهرس "index" يبدأ من 1 (الصنف الأول = 1).
- إذا طلب المدير التحقق من المجموع مع الصورة فافحص الصورة والجدول معاً وأذكر الفرق بدقة إن وجد.
''';

    // نرفق الصورة المضغوطة فقط إذا طلب المستخدم مقارنة/فحص الصورة لتسريع الأوامر الحسابية
    final imagesB64 = <String>[];
    final wantsImageCheck = command.contains('صور') || command.contains('ورق') || command.contains('فاتور') || command.contains('تحقق');
    if (wantsImageCheck && invoiceImages.isNotEmpty) {
      try {
        final rawBytes = await invoiceImages.first.readAsBytes();
        final compressed = await compute(enhanceImageForVision, rawBytes);
        imagesB64.add(base64Encode(compressed));
      } catch (_) {}
    }

    final aiRes = await GeminiOnlineAiService.generateStructuredJson(
      prompt: prompt,
      imagesBase64: imagesB64,
      temperature: 0.1,
      timeoutPerAttempt: const Duration(seconds: 22),
    );

    if (aiRes.text != null && aiRes.text!.isNotEmpty) {
      try {
        var cleaned = aiRes.text!.trim();
        final start = cleaned.indexOf('{');
        final end = cleaned.lastIndexOf('}');
        if (start >= 0 && end > start) {
          cleaned = cleaned.substring(start, end + 1);
        }
        final map = jsonDecode(cleaned) as Map<String, dynamic>;
        final reply = (map['reply']?.toString() ?? 'تم تنفيذ الأمر بنجاح ✓').trim();
        final rawOps = (map['operations'] as List? ?? [])
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();

        final applied = applyCoPilotOperations(items, rawOps);
        return AiInvoiceCoPilotResult(
          replyText: reply,
          appliedChangesCount: applied.changes,
          updatedItems: applied.items,
          modelUsed: aiRes.usedModel,
        );
      } catch (_) {
        // fallback للمحلل المحلي إن لم يكن JSON صالحاً
      }
    }

    final localFallback = tryLocalDeterministicCoPilot(
      command: command,
      items: items,
      reportedInvoiceTotal: reportedInvoiceTotal,
      currencyCode: currencyCode,
    );
    if (localFallback != null) return localFallback;

    return AiInvoiceCoPilotResult(
      replyText: aiRes.error ?? 'تعذر الاتصال بمحرك Gemini حالياً. جرّب أمراً مباشراً مثل: "سعّر الكل 20% ما عدا الأول 30%" أو "قرّب الأسعار لأقرب 50 ريال".',
      appliedChangesCount: 0,
      updatedItems: items,
    );
  }
}
