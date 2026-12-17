// شاشة الاستيراد الذكي السريع بالذكاء الاصطناعي (Gemini 2.5 Flash) + المراجعة والتوجيه + الأرشفة الإلكترونية المربوطة - PharmaOS
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../../../../core/database/app_database.dart';
import '../../../../core/di/service_locator.dart';
import '../../../../core/services/app_refresh_bus.dart';
import '../../../../core/utils/smart_pricing_engine.dart';
import '../../../../core/widgets/original_document_viewer_dialog.dart';
import '../../../../core/widgets/searchable_entity_picker.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../customers/domain/entities/customers_entity.dart';
import '../../../customers/domain/repositories/customers_repository.dart';
import '../../../medicines/domain/repositories/medicines_repository.dart';
import '../../../opening_balances/data/opening_balances_repository.dart';
import '../../../opening_balances/presentation/screens/legacy_balances_screen.dart';
import '../../../purchases/domain/entities/purchases_entity.dart';
import '../../../purchases/domain/repositories/purchases_repository.dart';
import '../../../purchases/presentation/screens/purchases_screen.dart';
import '../../../stocktake/data/stocktake_repository.dart';
import '../../../stocktake/presentation/screens/stocktake_screen.dart';
import '../../../suppliers/domain/entities/suppliers_entity.dart';
import '../../../suppliers/domain/repositories/suppliers_repository.dart';
import '../../data/ai_document_scanner_service.dart';

class AiDocumentReviewScreen extends ConsumerStatefulWidget {
  const AiDocumentReviewScreen({super.key});

  @override
  ConsumerState<AiDocumentReviewScreen> createState() => _AiDocumentReviewScreenState();
}

class _AiDocumentReviewScreenState extends ConsumerState<AiDocumentReviewScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _fmt = NumberFormat('#,##0.##', 'en');

  List<File> _pickedFiles = [];
  int _activePreviewIndex = 0;
  bool _analyzing = false;
  bool _saving = false;

  AiDocumentScanResult? _result;
  List<AiExtractedPurchaseItem> _purchaseItems = [];
  List<AiExtractedStatementRow> _statementRows = [];

  final _partyNameCtrl = TextEditingController();
  final _invNoCtrl = TextEditingController();
  final _docDateCtrl = TextEditingController(text: DateFormat('yyyy-MM-dd').format(DateTime.now()));
  final _manualAmountCtrl = TextEditingController();
  String _currency = 'YER_OLD';
  String _targetRoute = 'purchase_invoice'; // purchase_invoice | supplier_debt | customer_debt | stocktake
  bool _importStatementDetailed = true;

  List<SupplierEntity> _suppliers = [];
  List<CustomerEntity> _customers = [];
  int? _matchedSupplierId;
  int? _matchedCustomerId;

  List<ArchivedDocumentEntity> _archive = [];
  final _archiveSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadInitial();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _partyNameCtrl.dispose();
    _invNoCtrl.dispose();
    _docDateCtrl.dispose();
    _manualAmountCtrl.dispose();
    _archiveSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    final sups = await sl<SuppliersRepository>().getAll();
    final custs = await sl<CustomersRepository>().getAll();
    final docs = await sl<AiDocumentScannerService>().listArchivedDocuments(searchQuery: _archiveSearchCtrl.text);
    if (!mounted) return;
    setState(() {
      _suppliers = sups;
      _customers = custs;
      _archive = docs;
    });
  }

  Future<void> _pickAndAnalyze() async {
    final picked = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (picked == null || picked.files.isEmpty) return;

    final files = picked.paths.whereType<String>().map((path) => File(path)).toList();
    setState(() {
      _pickedFiles = files;
      _activePreviewIndex = 0;
      _analyzing = true;
      _result = null;
    });

    final defaultMargin = await SmartPricingEngine.getDefaultMarginPct();
    final res = await sl<AiDocumentScannerService>().analyzeImages(files, defaultMarginPct: defaultMargin);
    if (!mounted) return;

    int? matchedSupId;
    int? matchedCustId;
    if (res.partyName.isNotEmpty) {
      final norm = res.partyName.toLowerCase();
      final supMatch = _suppliers.where((s) => s.name.toLowerCase().contains(norm) || norm.contains(s.name.toLowerCase())).firstOrNull;
      matchedSupId = supMatch?.id;
      final custMatch = _customers.where((c) => c.name.toLowerCase().contains(norm) || norm.contains(c.name.toLowerCase())).firstOrNull;
      matchedCustId = custMatch?.id;
    }

    String defaultRoute = 'purchase_invoice';
    if (res.documentType == 'supplier_statement' || res.statementRows.isNotEmpty) {
      defaultRoute = 'supplier_debt';
    } else if (res.documentType == 'legacy_debt') {
      defaultRoute = matchedCustId != null && matchedSupId == null ? 'customer_debt' : 'supplier_debt';
    }

    final estAmount = res.reportedFinalBalance > 0
        ? res.reportedFinalBalance
        : (res.purchaseItems.isNotEmpty
            ? res.purchaseItems.fold<double>(0, (s, i) => s + i.lineTotal)
            : res.computedNetBalance);

    setState(() {
      _analyzing = false;
      _result = res;
      _purchaseItems = List.of(res.purchaseItems);
      _statementRows = List.of(res.statementRows);
      _partyNameCtrl.text = res.partyName;
      _invNoCtrl.text = res.invoiceNumber;
      if (res.docDate.isNotEmpty) _docDateCtrl.text = res.docDate;
      _manualAmountCtrl.text = estAmount > 0 ? estAmount.toStringAsFixed(0) : '';
      _currency = res.currencyCode;
      _matchedSupplierId = matchedSupId;
      _matchedCustomerId = matchedCustId;
      _targetRoute = defaultRoute;
    });

    if (res.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.errorMessage!), backgroundColor: Colors.red.shade700, duration: const Duration(seconds: 6)),
      );
    }
  }

  Future<void> _pickSupplierDialog() async {
    final chosen = await showSearchableEntityPicker<SupplierEntity>(
      context: context,
      items: _suppliers,
      title: 'اختر المورد أو الشركة',
      searchHint: 'ابحث باسم المورد...',
      itemLabelBuilder: (s) => s.name,
      searchFilter: (s, q) => s.name.toLowerCase().contains(q.toLowerCase()),
    );
    if (chosen != null && mounted) {
      setState(() {
        _matchedSupplierId = chosen.id;
        _partyNameCtrl.text = chosen.name;
      });
    }
  }

  Future<void> _pickCustomerDialog() async {
    final chosen = await showSearchableEntityPicker<CustomerEntity>(
      context: context,
      items: _customers,
      title: 'اختر العميل',
      searchHint: 'ابحث باسم العميل...',
      itemLabelBuilder: (c) => c.name,
      searchFilter: (c, q) => c.name.toLowerCase().contains(q.toLowerCase()),
    );
    if (chosen != null && mounted) {
      setState(() {
        _matchedCustomerId = chosen.id;
        _partyNameCtrl.text = chosen.name;
      });
    }
  }

  Future<int?> _ensureSupplier() async {
    if (_matchedSupplierId != null) return _matchedSupplierId;
    final name = _partyNameCtrl.text.trim();
    if (name.isEmpty) return null;
    final created = await sl<SuppliersRepository>().create(name: name);
    await _loadInitial();
    if (mounted) setState(() => _matchedSupplierId = created.id);
    return created.id;
  }

  Future<int?> _ensureCustomer() async {
    if (_matchedCustomerId != null) return _matchedCustomerId;
    final name = _partyNameCtrl.text.trim();
    if (name.isEmpty) return null;
    final created = await sl<CustomersRepository>().create(name: name);
    await _loadInitial();
    if (mounted) setState(() => _matchedCustomerId = created.id);
    return created.id;
  }

  Future<void> _createPartyInline({required bool isCustomer}) async {
    final nameCtrl = TextEditingController(text: _partyNameCtrl.text.trim());
    final phoneCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(isCustomer ? 'إضافة عميل جديد فورياً' : 'إضافة مورد / شركة جديدة فورياً'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'الاسم *', border: OutlineInputBorder())),
                const SizedBox(height: 10),
                TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'رقم الهاتف / الواتساب', border: OutlineInputBorder())),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ واختيار')),
          ],
        ),
      ),
    );
    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      if (isCustomer) {
        final created = await sl<CustomersRepository>().create(name: nameCtrl.text.trim(), phone: phoneCtrl.text.trim());
        await _loadInitial();
        if (mounted) {
          setState(() {
            _matchedCustomerId = created.id;
            _partyNameCtrl.text = created.name;
          });
        }
      } else {
        final created = await sl<SuppliersRepository>().create(name: nameCtrl.text.trim(), contactInfo: phoneCtrl.text.trim());
        await _loadInitial();
        if (mounted) {
          setState(() {
            _matchedSupplierId = created.id;
            _partyNameCtrl.text = created.name;
          });
        }
      }
    }
    nameCtrl.dispose();
    phoneCtrl.dispose();
  }

  Future<void> _executeRouting() async {
    if (_pickedFiles.isEmpty && _result == null) return;
    setState(() => _saving = true);

    try {
      final scanner = sl<AiDocumentScannerService>();
      final medRepo = sl<MedicinesRepository>();
      final openRepo = sl<OpeningBalancesRepository>();
      final stkRepo = sl<StocktakeRepository>();
      final purchRepo = sl<PurchasesRepository>();

      if (_targetRoute == 'purchase_invoice') {
        if (_purchaseItems.isEmpty) {
          throw Exception('لا توجد أصناف مستخرجة لإضافتها كفاتورة مشتريات. يمكنك تغيير الوجهة إلى «دين/كشف حساب للمورد».');
        }
        final supId = await _ensureSupplier();
        if (supId == null) throw Exception('يرجى اختيار المورد أو كتابة اسمه قبل الاعتماد.');

        final lineItems = <PurchaseLineInput>[];

        for (final item in _purchaseItems) {
          if (item.name.trim().isEmpty) continue;
          final found = await medRepo.getAll(searchQuery: item.name.trim());
          int medId;
          String medName = item.name.trim();
          if (found.isNotEmpty) {
            medId = found.first.id;
            medName = found.first.nameAr;
          } else {
            final created = await medRepo.create(
              nameAr: item.name.trim(),
              nameEn: item.name.trim(),
              unit: 'باكت',
              reorderLevel: 5,
              purchasePrice: item.effectiveUnitCost,
              sellingPrice: item.sellingPrice > 0 ? item.sellingPrice : item.effectiveUnitCost * 1.2,
              packPurchasePrice: item.effectiveUnitCost,
              packSellingPrice: item.sellingPrice > 0 ? item.sellingPrice : item.effectiveUnitCost * 1.2,
            );
            medId = created.id;
          }
          final totalQty = item.qty + item.bonusQty;
          final safeQty = totalQty > 0 ? totalQty : 1;
          final exp = DateTime.tryParse(item.expiryDate) ?? DateTime.now().add(const Duration(days: 365));
          lineItems.add(PurchaseLineInput(
            medicineId: medId,
            medicineName: medName,
            quantity: safeQty,
            unitCost: item.effectiveUnitCost,
            sellingPrice: item.sellingPrice > 0 ? item.sellingPrice : null,
            unitName: 'باكت',
            selectedQuantity: safeQty,
            batchNumber: item.batchNo.isNotEmpty ? item.batchNo : 'AI-${DateTime.now().millisecondsSinceEpoch % 10000}',
            expiryDate: exp,
            qtyCarton: 0,
            qtyPack: safeQty,
            qtyStrip: 0,
            qtyPill: 0,
          ));
        }

        // حفظ الصورة الأصلية أولاً وتمريرها مباشرة لفاتورة المشتريات + ربطها بجدول الأرشفة
        String? savedPath;
        int? archiveId;
        if (_pickedFiles.isNotEmpty) {
          final arch = await scanner.saveAndArchiveAttachment(
            sourceFile: _pickedFiles.first,
            docType: 'purchase_invoice',
            partyType: 'supplier',
            partyId: supId,
            partyName: _partyNameCtrl.text.trim(),
            referenceNumber: _invNoCtrl.text.trim(),
            aiSummary: _result?.rawSummary ?? 'فاتورة مشتريات مستوردة بالذكاء الاصطناعي',
          );
          savedPath = arch.savedPath;
          archiveId = arch.archiveId;
        }

        final createdPurchase = await purchRepo.createPurchase(
          supplierId: supId,
          supplierInvoiceRef: _invNoCtrl.text.trim().isNotEmpty ? _invNoCtrl.text.trim() : null,
          items: lineItems,
          paidAmount: 0.0, // فاتورة آجل افتراضياً ويمكن تسديدها من الموردين أو التقارير
          invoiceImagePath: savedPath,
        );

        // ربط ثنائي الاتجاه بين سجل الفاتورة والأرشيف الإلكتروني
        if (savedPath != null && archiveId != null) {
          await sl<AppDatabase>().customStatement(
            'UPDATE purchases SET invoice_image_path = ?, attachment_image_path = ?, archived_document_id = ? WHERE id = ?;',
            [savedPath, savedPath, archiveId, createdPurchase.id],
          );
          await sl<AppDatabase>().customStatement(
            'UPDATE archived_documents SET reference_id = ?, linked_table = \'purchases\', linked_record_id = ?, reference_number = ? WHERE id = ?;',
            [createdPurchase.id, createdPurchase.id, createdPurchase.purchaseNumber, archiveId],
          );
        }

        await _loadInitial();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تم حفظ فاتورة المشتريات #${createdPurchase.purchaseNumber} في المخزون والفواتير الشاملة مع الصورة الأصلية ✓'),
            backgroundColor: const Color(0xFF059669),
          ),
        );
      } else if (_targetRoute == 'supplier_debt') {
        final supId = await _ensureSupplier();
        if (supId == null) throw Exception('يرجى اختيار المورد أو كتابة اسمه.');
        final supName = _partyNameCtrl.text.trim();

        String? savedPath;
        int? archiveId;
        if (_pickedFiles.isNotEmpty) {
          final arch = await scanner.saveAndArchiveAttachment(
            sourceFile: _pickedFiles.first,
            docType: 'supplier_statement',
            partyType: 'supplier',
            partyId: supId,
            partyName: supName,
            referenceNumber: _invNoCtrl.text.trim(),
            aiSummary: _result?.rawSummary ?? 'كشف حساب / دين سابق لمورد',
          );
          savedPath = arch.savedPath;
          archiveId = arch.archiveId;
        }

        int? firstRecordId;
        if (_importStatementDetailed && _statementRows.isNotEmpty) {
          for (final row in _statementRows) {
            final isCreditPayable = row.debit >= row.credit;
            final amt = isCreditPayable ? row.debit : row.credit;
            if (amt <= 0) continue;
            final id = await openRepo.addLegacyBalance(
              partyType: 'supplier',
              partyId: supId,
              partyName: supName,
              invoiceNumber: row.docNumber.isNotEmpty ? row.docNumber : null,
              direction: isCreditPayable ? 'credit_payable' : 'debit_receivable',
              amount: amt,
              currencyCode: row.currencyCode,
              docDate: row.docDate.isNotEmpty ? row.docDate : _docDateCtrl.text.trim(),
              docType: row.docType,
              referenceNo: row.referenceNo.isNotEmpty ? row.referenceNo : null,
              notes: row.description,
              attachmentImagePath: savedPath,
              archivedDocumentId: archiveId,
            );
            firstRecordId ??= id;
          }
        } else {
          final parsedManual = double.tryParse(_manualAmountCtrl.text.trim());
          final finalBal = (parsedManual != null && parsedManual > 0)
              ? parsedManual
              : ((_result?.reportedFinalBalance ?? 0) > 0
                  ? _result!.reportedFinalBalance
                  : (_result?.computedNetBalance ?? 0.0));
          if (finalBal <= 0) throw Exception('أدخل مبلغاً أكبر من صفر للترحيل.');
          firstRecordId = await openRepo.addLegacyBalance(
            partyType: 'supplier',
            partyId: supId,
            partyName: supName,
            invoiceNumber: _invNoCtrl.text.trim().isNotEmpty ? _invNoCtrl.text.trim() : null,
            direction: 'credit_payable',
            amount: finalBal,
            currencyCode: _currency,
            docDate: _docDateCtrl.text.trim(),
            docType: 'opening_balance',
            notes: _result?.rawSummary ?? 'رصيد سابق مستورد بالذكاء الاصطناعي',
            attachmentImagePath: savedPath,
            archivedDocumentId: archiveId,
          );
        }

        if (archiveId != null && firstRecordId != null) {
          await sl<AppDatabase>().customStatement(
            'UPDATE archived_documents SET reference_id = ?, linked_table = \'legacy_balances\', linked_record_id = ? WHERE id = ?;',
            [firstRecordId, firstRecordId, archiveId],
          );
        }
        await _loadInitial();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تم ترحيل كشف/دين المورد وحفظ الصورة الأصلية داخل نفس السجل والأرشيف الإلكتروني ✓'),
            backgroundColor: Color(0xFF059669),
          ),
        );
      } else if (_targetRoute == 'customer_debt') {
        final custId = await _ensureCustomer();
        if (custId == null) throw Exception('يرجى اختيار العميل أو كتابة اسمه.');
        final custName = _partyNameCtrl.text.trim();
        final parsedAmt = double.tryParse(_manualAmountCtrl.text.trim());
        final amt = (parsedAmt != null && parsedAmt > 0)
            ? parsedAmt
            : ((_result?.reportedFinalBalance ?? 0) > 0
                ? _result!.reportedFinalBalance
                : _purchaseItems.fold<double>(0, (s, i) => s + i.lineTotal));
        if (amt <= 0) throw Exception('أدخل مبلغ دين العميل للترحيل.');

        String? savedPath;
        int? archiveId;
        if (_pickedFiles.isNotEmpty) {
          final arch = await scanner.saveAndArchiveAttachment(
            sourceFile: _pickedFiles.first,
            docType: 'customer_debt',
            partyType: 'customer',
            partyId: custId,
            partyName: custName,
            referenceNumber: _invNoCtrl.text.trim(),
            aiSummary: _result?.rawSummary ?? 'دين عميل سابق مستورد بالذكاء الاصطناعي',
          );
          savedPath = arch.savedPath;
          archiveId = arch.archiveId;
        }

        final recId = await openRepo.addLegacyBalance(
          partyType: 'customer',
          partyId: custId,
          partyName: custName,
          invoiceNumber: _invNoCtrl.text.trim().isNotEmpty ? _invNoCtrl.text.trim() : null,
          direction: 'debit_receivable',
          amount: amt,
          currencyCode: _currency,
          docDate: _docDateCtrl.text.trim(),
          docType: 'opening_balance',
          notes: _result?.rawSummary ?? 'دين سابق لعميل مستورد بالذكاء الاصطناعي',
          attachmentImagePath: savedPath,
          archivedDocumentId: archiveId,
        );

        if (archiveId != null) {
          await sl<AppDatabase>().customStatement(
            'UPDATE archived_documents SET reference_id = ?, linked_table = \'legacy_balances\', linked_record_id = ? WHERE id = ?;',
            [recId, recId, archiveId],
          );
        }
        await _loadInitial();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تم ترحيل دين العميل مع حفظ الصورة الأصلية داخل نفس الفاتورة والأرشيف ✓'),
            backgroundColor: Color(0xFF059669),
          ),
        );
      } else {
        // إرسال لجلسة جرد سريع
        final sessionId = await stkRepo.createDraftSession(
          type: 'opening',
          notes: 'جرد مستورد بالذكاء الاصطناعي — ${_partyNameCtrl.text.trim()}',
          createdBy: ref.read(authNotifierProvider).user?.id,
        );
        for (final item in _purchaseItems) {
          if (item.name.trim().isEmpty) continue;
          final found = await medRepo.getAll(searchQuery: item.name.trim());
          int medId;
          if (found.isNotEmpty) {
            medId = found.first.id;
          } else {
            final created = await medRepo.create(
              nameAr: item.name.trim(),
              nameEn: item.name.trim(),
              unit: 'باكت',
              reorderLevel: 5,
              purchasePrice: item.effectiveUnitCost,
              sellingPrice: item.sellingPrice > 0 ? item.sellingPrice : item.effectiveUnitCost * 1.2,
            );
            medId = created.id;
          }
          await stkRepo.upsertStocktakeItem(
            sessionId: sessionId,
            medicineId: medId,
            actualQtyPills: (item.qty + item.bonusQty).clamp(1, 999999),
            unitCostPerPill: item.effectiveUnitCost,
            sellingPricePerPill: item.sellingPrice,
            profitMarginPct: item.profitMarginPct,
            expiryDate: item.expiryDate,
            batchNo: item.batchNo,
            categorySection: item.section,
          );
        }
        if (_pickedFiles.isNotEmpty) {
          await scanner.saveAndArchiveAttachment(
            sourceFile: _pickedFiles.first,
            docType: 'stocktake',
            partyName: _partyNameCtrl.text.trim(),
            referenceNumber: 'STK-$sessionId',
            linkedTable: 'stocktake_sessions',
            linkedRecordId: sessionId,
            aiSummary: _result?.rawSummary ?? 'ورقة جرد مستوردة بالذكاء الاصطناعي',
          );
        }
        AppRefreshBus.notify('ai_stocktake_$sessionId');
        await _loadInitial();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تم إرسال ${_purchaseItems.length} صنفاً لجلسة الجرد #$sessionId وأرشفة الصورة الأصلية ✓'),
            backgroundColor: Colors.teal,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر الاعتماد: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isCustomerRoute = _targetRoute == 'customer_debt';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('الاستيراد الذكي السريع بالذكاء الاصطناعي + الأرشفة الإلكترونية'),
          bottom: TabBar(
            controller: _tabController,
            tabs: [
              const Tab(icon: Icon(Icons.document_scanner_rounded), text: 'قراءة ومراجعة وتوجيه الفواتير والكشوفات (AI)'),
              Tab(icon: const Icon(Icons.folder_copy_outlined), text: 'الأرشفة الإلكترونية (${_archive.length})'),
            ],
          ),
          actions: [
            FilledButton.icon(
              icon: const Icon(Icons.add_a_photo_rounded, size: 18),
              label: const Text('رفع صورة / صور للتحليل السريع'),
              onPressed: _analyzing ? null : _pickAndAnalyze,
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: TabBarView(
          controller: _tabController,
          children: [
            // التبويب 1: المراجعة والتوجيه
            _analyzing
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 14),
                        Text('جاري ضغط الصورة وتحليلها سريعاً عبر Gemini AI (3.8 / 3.5)...', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                        SizedBox(height: 6),
                        Text('الحد الأقصى للانتظار 30 ثانية — يتم استخراج الأصناف والكشوفات والتواريخ والأرصدة تلقائياً', style: TextStyle(fontSize: 12, color: Colors.blueGrey)),
                      ],
                    ),
                  )
                : _pickedFiles.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.auto_awesome_rounded, size: 72, color: Colors.teal.shade300),
                            const SizedBox(height: 14),
                            const Text('ارفع صورة فاتورة مشتريات أو كشف حساب مورد/عميل أو ورقة دين سابق', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 6),
                            const Text('تُحفظ الصورة الأصلية تلقائياً داخل نفس الفاتورة وفي الأرشفة الإلكترونية مع إمكانية التكبير والطباعة', style: TextStyle(color: Colors.blueGrey)),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              icon: const Icon(Icons.upload_file_rounded),
                              label: const Text('اختيار صورة / صور الآن'),
                              onPressed: _pickAndAnalyze,
                            ),
                          ],
                        ),
                      )
                    : Row(
                        children: [
                          // اليمين: معاينة الصورة الأصلية
                          Expanded(
                            flex: 4,
                            child: Container(
                              margin: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F172A),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    child: Row(
                                      children: [
                                        Text('الصورة ${_activePreviewIndex + 1} من ${_pickedFiles.length}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                        const Spacer(),
                                        IconButton(
                                          tooltip: 'تكبير وطباعة الصورة الأصلية',
                                          icon: const Icon(Icons.zoom_out_map_rounded, color: Colors.tealAccent),
                                          onPressed: () => OriginalDocumentViewerDialog.show(
                                            context,
                                            imagePath: _pickedFiles[_activePreviewIndex].path,
                                            title: 'معاينة الصورة المرفوعة',
                                          ),
                                        ),
                                        if (_pickedFiles.length > 1) ...[
                                          IconButton(
                                            icon: const Icon(Icons.chevron_right, color: Colors.white),
                                            onPressed: _activePreviewIndex > 0 ? () => setState(() => _activePreviewIndex--) : null,
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.chevron_left, color: Colors.white),
                                            onPressed: _activePreviewIndex < _pickedFiles.length - 1 ? () => setState(() => _activePreviewIndex++) : null,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: InteractiveViewer(
                                      minScale: 0.5,
                                      maxScale: 4.0,
                                      child: Image.file(_pickedFiles[_activePreviewIndex], fit: BoxFit.contain),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // اليسار: التوجيه والجدول القابل للتعديل
                          Expanded(
                            flex: 6,
                            child: Column(
                              children: [
                                Container(
                                  margin: const EdgeInsets.fromLTRB(12, 12, 0, 8),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: Colors.teal.shade200),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (_result != null)
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: 8),
                                          child: Chip(
                                            backgroundColor: Colors.teal.shade50,
                                            label: Text(
                                              'النوع المكتشف تلقائياً: ${_result!.documentType == 'purchase_invoice' ? 'فاتورة مشتريات تفصيلية' : (_result!.documentType == 'supplier_statement' ? 'كشف حساب مورد/عميل' : 'دين سابق')}',
                                              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal.shade900, fontSize: 12),
                                            ),
                                          ),
                                        ),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          SizedBox(
                                            width: 220,
                                            child: TextField(
                                              controller: _partyNameCtrl,
                                              decoration: InputDecoration(
                                                labelText: isCustomerRoute ? 'اسم العميل' : 'اسم المورد / الشركة',
                                                border: const OutlineInputBorder(),
                                                isDense: true,
                                              ),
                                            ),
                                          ),
                                          FilledButton.tonalIcon(
                                            icon: const Icon(Icons.search, size: 17),
                                            label: Text(isCustomerRoute ? 'اختيار عميل' : 'اختيار مورد'),
                                            onPressed: isCustomerRoute ? _pickCustomerDialog : _pickSupplierDialog,
                                          ),
                                          OutlinedButton.icon(
                                            icon: const Icon(Icons.add, size: 17),
                                            label: Text(isCustomerRoute ? '+ عميل جديد' : '+ مورد جديد'),
                                            onPressed: () => _createPartyInline(isCustomer: isCustomerRoute),
                                          ),
                                          SizedBox(
                                            width: 120,
                                            child: TextField(
                                              controller: _invNoCtrl,
                                              decoration: const InputDecoration(labelText: 'رقم الفاتورة', border: OutlineInputBorder(), isDense: true),
                                            ),
                                          ),
                                          SizedBox(
                                            width: 155,
                                            child: TextField(
                                              controller: _docDateCtrl,
                                              readOnly: true,
                                              onTap: () async {
                                                final cur = DateTime.tryParse(_docDateCtrl.text.trim()) ?? DateTime.now();
                                                final picked = await showDatePicker(
                                                  context: context,
                                                  initialDate: cur,
                                                  firstDate: DateTime(2015),
                                                  lastDate: DateTime(2035),
                                                );
                                                if (picked != null) {
                                                  setState(() => _docDateCtrl.text = DateFormat('yyyy-MM-dd').format(picked));
                                                }
                                              },
                                              decoration: const InputDecoration(
                                                labelText: 'التاريخ (اختر)',
                                                border: OutlineInputBorder(),
                                                isDense: true,
                                                suffixIcon: Icon(Icons.calendar_month_rounded, size: 18, color: Colors.teal),
                                              ),
                                            ),
                                          ),
                                          if (_targetRoute == 'supplier_debt' || _targetRoute == 'customer_debt')
                                            SizedBox(
                                              width: 120,
                                              child: TextField(
                                                controller: _manualAmountCtrl,
                                                keyboardType: TextInputType.number,
                                                decoration: const InputDecoration(labelText: 'المبلغ/الرصيد', border: OutlineInputBorder(), isDense: true),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          const Text('وجهة الحفظ والموافقة:', style: TextStyle(fontWeight: FontWeight.bold)),
                                          ChoiceChip(
                                            label: const Text('حفظ في الفواتير والمخزون'),
                                            selected: _targetRoute == 'purchase_invoice',
                                            onSelected: (_) => setState(() => _targetRoute = 'purchase_invoice'),
                                          ),
                                          ChoiceChip(
                                            label: const Text('دين / كشف حساب مورد'),
                                            selected: _targetRoute == 'supplier_debt',
                                            onSelected: (_) => setState(() => _targetRoute = 'supplier_debt'),
                                          ),
                                          ChoiceChip(
                                            label: const Text('دين لعميل'),
                                            selected: _targetRoute == 'customer_debt',
                                            onSelected: (_) => setState(() => _targetRoute = 'customer_debt'),
                                          ),
                                          ChoiceChip(
                                            label: const Text('إرسال للجرد'),
                                            selected: _targetRoute == 'stocktake',
                                            onSelected: (_) => setState(() => _targetRoute = 'stocktake'),
                                          ),
                                          if (_targetRoute == 'supplier_debt' && _statementRows.isNotEmpty)
                                            FilterChip(
                                              label: Text(_importStatementDetailed ? 'استيراد كل حركات الكشف (${_statementRows.length})' : 'حفظ الرصيد النهائي فقط'),
                                              selected: _importStatementDetailed,
                                              onSelected: (v) => setState(() => _importStatementDetailed = v),
                                            ),
                                          FilledButton.icon(
                                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                                            icon: _saving
                                                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                                : const Icon(Icons.verified_rounded),
                                            label: const Text('موافقة وحفظ مع الصورة الأصلية'),
                                            onPressed: _saving ? null : _executeRouting,
                                          ),
                                        ],
                                      ),
                                      if (_result != null && _statementRows.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color: _result!.isStatementBalanced ? Colors.green.shade50 : Colors.orange.shade50,
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(color: _result!.isStatementBalanced ? Colors.green.shade200 : Colors.orange.shade300),
                                          ),
                                          child: Text(
                                            'فحص توازن الكشف: إجمالي المدين (${_fmt.format(_result!.computedTotalDebit)}) - إجمالي الدائن (${_fmt.format(_result!.computedTotalCredit)}) = ${_fmt.format(_result!.computedNetBalance)} | الرصيد بالكشف: ${_fmt.format(_result!.reportedFinalBalance)} ${_result!.isStatementBalanced ? '✓ متوازن' : '⚠️ يرجى مراجعة الأسطر المظللة'}',
                                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.fromLTRB(12, 0, 0, 12),
                                    child: (_targetRoute == 'supplier_debt' && _statementRows.isNotEmpty)
                                        ? _buildStatementTable()
                                        : _buildPurchaseItemsTable(),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),

            // التبويب 2: الأرشفة الإلكترونية مع البحث والفتح المباشر للفاتورة والصورة
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _archiveSearchCtrl,
                          onChanged: (_) => _loadInitial(),
                          decoration: InputDecoration(
                            labelText: 'ابحث في الأرشيف باسم المورد أو العميل أو رقم الفاتورة أو التاريخ (YYYY-MM-DD)...',
                            prefixIcon: const Icon(Icons.search),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                            filled: true,
                            fillColor: Colors.white,
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: 'تحديث الأرشيف',
                        icon: const Icon(Icons.refresh),
                        onPressed: _loadInitial,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _archive.isEmpty
                      ? const Center(child: Text('لا توجد مستندات مؤرشفة مطابقة للبحث.'))
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          itemCount: _archive.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final doc = _archive[idx];
                            final file = File(doc.filePath);
                            return Card(
                              child: ListTile(
                                leading: file.existsSync()
                                    ? ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.file(file, width: 52, height: 52, fit: BoxFit.cover),
                                      )
                                    : const Icon(Icons.image_not_supported_outlined),
                                title: Text(
                                  '${doc.partyName ?? 'مستند'} ${doc.referenceNumber != null && doc.referenceNumber!.isNotEmpty ? '• #${doc.referenceNumber}' : ''}',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                subtitle: Text(
                                  'النوع: ${doc.docType} • التاريخ: ${DateFormat('yyyy-MM-dd HH:mm').format(doc.createdAt)}\n${doc.aiSummary ?? ''}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Wrap(
                                  spacing: 6,
                                  children: [
                                    FilledButton.tonalIcon(
                                      icon: const Icon(Icons.zoom_in_rounded, size: 17),
                                      label: const Text('عرض / طباعة'),
                                      onPressed: () => OriginalDocumentViewerDialog.show(
                                        context,
                                        imagePath: doc.filePath,
                                        title: '${doc.partyName ?? 'مستند'} #${doc.referenceNumber ?? ''}',
                                        subtitle: DateFormat('yyyy-MM-dd HH:mm').format(doc.createdAt),
                                      ),
                                    ),
                                    if (doc.linkedTable != null)
                                      OutlinedButton.icon(
                                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                                        label: const Text('فتح السجل'),
                                        onPressed: () {
                                          if (doc.linkedTable == 'purchases') {
                                            Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchasesScreen()));
                                          } else if (doc.linkedTable == 'legacy_balances') {
                                            Navigator.push(context, MaterialPageRoute(builder: (_) => const LegacyBalancesScreen()));
                                          } else if (doc.linkedTable == 'stocktake_sessions') {
                                            Navigator.push(context, MaterialPageRoute(builder: (_) => const StocktakeScreen()));
                                          }
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPurchaseItemsTable() {
    if (_purchaseItems.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text('لا توجد أصناف تفصيلية مستخرجة. يمكنك حفظ المستند كدين مورد/عميل مع المبلغ الإجمالي أعلاه.'),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: WidgetStateProperty.all(const Color(0xFFE2E8F0)),
        columns: const [
          DataColumn(label: Text('الصنف')),
          DataColumn(label: Text('الكمية')),
          DataColumn(label: Text('بونص')),
          DataColumn(label: Text('الشراء')),
          DataColumn(label: Text('ربح %')),
          DataColumn(label: Text('البيع التلقائي')),
          DataColumn(label: Text('الصلاحية')),
          DataColumn(label: Text('حذف')),
        ],
        rows: List.generate(_purchaseItems.length, (i) {
          final item = _purchaseItems[i];
          return DataRow(cells: [
            DataCell(SizedBox(
              width: 170,
              child: TextFormField(
                initialValue: item.name,
                decoration: const InputDecoration(isDense: true, border: InputBorder.none),
                onChanged: (v) => item.name = v,
              ),
            )),
            DataCell(SizedBox(
              width: 50,
              child: TextFormField(
                initialValue: '${item.qty}',
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(isDense: true, border: InputBorder.none),
                onChanged: (v) => setState(() => item.qty = int.tryParse(v) ?? 1),
              ),
            )),
            DataCell(SizedBox(
              width: 45,
              child: TextFormField(
                initialValue: '${item.bonusQty}',
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(isDense: true, border: InputBorder.none),
                onChanged: (v) => setState(() => item.bonusQty = int.tryParse(v) ?? 0),
              ),
            )),
            DataCell(SizedBox(
              width: 75,
              child: TextFormField(
                initialValue: item.unitCost.toStringAsFixed(0),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(isDense: true, border: InputBorder.none),
                onChanged: (v) {
                  setState(() {
                    item.unitCost = double.tryParse(v) ?? 0;
                    item.sellingPrice = SmartPricingEngine.calculateSellingPrice(cost: item.unitCost, marginPct: item.profitMarginPct);
                  });
                },
              ),
            )),
            DataCell(SizedBox(
              width: 55,
              child: TextFormField(
                initialValue: item.profitMarginPct.toStringAsFixed(0),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(isDense: true, border: InputBorder.none),
                onChanged: (v) {
                  setState(() {
                    item.profitMarginPct = double.tryParse(v) ?? 20;
                    item.sellingPrice = SmartPricingEngine.calculateSellingPrice(cost: item.unitCost, marginPct: item.profitMarginPct);
                  });
                },
              ),
            )),
            DataCell(Text('${_fmt.format(item.sellingPrice)} ر.ي', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green))),
            DataCell(Text(item.expiryDate.isNotEmpty ? item.expiryDate : '-')),
            DataCell(IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
              onPressed: () => setState(() => _purchaseItems.removeAt(i)),
            )),
          ]);
        }),
      ),
    );
  }

  Widget _buildStatementTable() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: WidgetStateProperty.all(const Color(0xFFE2E8F0)),
        columns: const [
          DataColumn(label: Text('التاريخ')),
          DataColumn(label: Text('نوع المستند')),
          DataColumn(label: Text('الرقم')),
          DataColumn(label: Text('البيان')),
          DataColumn(label: Text('المرجع')),
          DataColumn(label: Text('مدين')),
          DataColumn(label: Text('دائن')),
          DataColumn(label: Text('حذف')),
        ],
        rows: List.generate(_statementRows.length, (i) {
          final r = _statementRows[i];
          return DataRow(
            color: r.isBalancedWarning ? WidgetStateProperty.all(Colors.orange.shade50) : null,
            cells: [
              DataCell(Text(r.docDate)),
              DataCell(Text(r.docType)),
              DataCell(Text(r.docNumber)),
              DataCell(SizedBox(width: 180, child: Text(r.description, overflow: TextOverflow.ellipsis))),
              DataCell(Text(r.referenceNo)),
              DataCell(Text(_fmt.format(r.debit), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red))),
              DataCell(Text(_fmt.format(r.credit), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green))),
              DataCell(IconButton(
                icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                onPressed: () => setState(() => _statementRows.removeAt(i)),
              )),
            ],
          );
        }),
      ),
    );
  }
}
