// نماذج البيانات الشاملة لتطبيق المدير - PharmaOS Owner App
import 'dart:convert';
import 'dart:typed_data';

class OwnerConfig {
  final int pharmacyId;
  final int branchId;
  final String pharmacyName;
  final String licenseKey;
  final String licenseType;
  final String supabaseUrl;
  final String supabaseKey;

  const OwnerConfig({
    required this.pharmacyId,
    required this.branchId,
    required this.pharmacyName,
    required this.licenseKey,
    this.licenseType = 'Full',
    required this.supabaseUrl,
    required this.supabaseKey,
  });

  factory OwnerConfig.fromJson(Map<String, dynamic> json) {
    return OwnerConfig(
      pharmacyId: int.tryParse(json['pharmacy_id']?.toString() ?? '') ?? 2,
      branchId: int.tryParse(json['branch_id']?.toString() ?? '') ?? 2,
      pharmacyName: json['pharmacy_name']?.toString() ?? 'صيدلية PharmaOS',
      licenseKey: json['license_key']?.toString() ?? '',
      licenseType: json['license_type']?.toString() ?? 'Full',
      supabaseUrl: json['supabase_url']?.toString() ?? '',
      supabaseKey: json['supabase_key']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'pharmacy_id': pharmacyId,
        'branch_id': branchId,
        'pharmacy_name': pharmacyName,
        'license_key': licenseKey,
        'license_type': licenseType,
        'supabase_url': supabaseUrl,
        'supabase_key': supabaseKey,
      };
}

class CloudSale {
  final String id;
  final int pharmacyId;
  final int branchId;
  final String invoiceNumber;
  final double totalAmount;
  final double discount;
  final double netAmount;
  final String paymentMethod;
  final String cashierName;
  final String customerName;
  final int itemsCount;
  final String status;
  final String deviceId;
  final DateTime createdAt;

  const CloudSale({
    required this.id,
    required this.pharmacyId,
    required this.branchId,
    required this.invoiceNumber,
    required this.totalAmount,
    required this.discount,
    required this.netAmount,
    required this.paymentMethod,
    required this.cashierName,
    required this.customerName,
    required this.itemsCount,
    required this.status,
    this.deviceId = 'POS-01',
    required this.createdAt,
  });

  factory CloudSale.fromJson(Map<String, dynamic> json) {
    int parsedCount = (json['items_count'] as num?)?.toInt() ?? 0;
    final embedded = json['cloud_sale_items'];
    if (parsedCount == 0 && embedded is List && embedded.isNotEmpty) {
      final first = embedded.first;
      if (first is Map && first['count'] != null) {
        parsedCount = (first['count'] as num?)?.toInt() ?? 0;
      } else {
        parsedCount = embedded.length;
      }
    }
    return CloudSale(
      id: json['id']?.toString() ?? '',
      pharmacyId: (json['pharmacy_id'] as num?)?.toInt() ?? 2,
      branchId: (json['branch_id'] as num?)?.toInt() ?? 2,
      invoiceNumber: json['invoice_number']?.toString() ?? '-',
      totalAmount: (json['net_amount'] as num?)?.toDouble() ??
          (json['total_amount'] as num?)?.toDouble() ??
          0.0,
      discount: (json['discount_amount'] as num?)?.toDouble() ??
          (json['discount'] as num?)?.toDouble() ??
          0.0,
      netAmount: (json['net_amount'] as num?)?.toDouble() ??
          ((json['total_amount'] as num?)?.toDouble() ?? 0.0),
      paymentMethod: json['payment_method']?.toString() ?? 'نقدي',
      cashierName: json['cashier_name']?.toString() ?? 'الكاشير',
      customerName: json['customer_name']?.toString() ?? 'عميل نقدي',
      itemsCount: parsedCount > 0 ? parsedCount : 1,
      status: json['status']?.toString() ?? 'completed',
      deviceId: json['device_id']?.toString() ?? 'POS-01',
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class CloudSaleItem {
  final String id;
  final String invoiceNumber;
  final int medicineId;
  final String medicineName;
  final String barcode;
  final int quantity;
  final String unit;
  final double unitPrice;
  final double totalPrice;

  const CloudSaleItem({
    required this.id,
    required this.invoiceNumber,
    required this.medicineId,
    required this.medicineName,
    required this.barcode,
    required this.quantity,
    required this.unit,
    required this.unitPrice,
    required this.totalPrice,
  });

  factory CloudSaleItem.fromJson(Map<String, dynamic> json) {
    return CloudSaleItem(
      id: json['id']?.toString() ?? '',
      invoiceNumber: json['invoice_number']?.toString() ?? '',
      medicineId: (json['medicine_id'] as num?)?.toInt() ?? 0,
      medicineName: json['medicine_name']?.toString() ?? 'صنف',
      barcode: json['barcode']?.toString() ?? '',
      quantity: (json['quantity'] as num?)?.toInt() ?? 1,
      unit: (json['unit_name'] ?? json['unit'] ?? 'حبة').toString(),
      unitPrice: (json['unit_price'] as num?)?.toDouble() ?? 0.0,
      totalPrice: (json['total_price'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class CloudPurchase {
  final String id;
  final String purchaseNumber;
  final int? supplierId;
  final String supplierName;
  final String supplierInvoiceRef;
  final double totalAmount;
  final double paidAmount;
  final double remainingAmount;
  final int itemsCount;
  final String status;
  final String notes;
  final DateTime createdAt;

  const CloudPurchase({
    required this.id,
    required this.purchaseNumber,
    this.supplierId,
    required this.supplierName,
    required this.supplierInvoiceRef,
    required this.totalAmount,
    required this.paidAmount,
    required this.remainingAmount,
    required this.itemsCount,
    required this.status,
    required this.notes,
    required this.createdAt,
  });

  factory CloudPurchase.fromJson(Map<String, dynamic> json) {
    final total = (json['total_amount'] as num?)?.toDouble() ?? 0.0;
    final paid = (json['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final rem = (json['remaining_amount'] as num?)?.toDouble() ??
        ((total - paid) < 0 ? 0.0 : (total - paid));
    return CloudPurchase(
      id: json['id']?.toString() ?? '',
      purchaseNumber: json['purchase_number']?.toString() ?? '-',
      supplierId: (json['supplier_id'] as num?)?.toInt(),
      supplierName: json['supplier_name']?.toString() ?? 'مورد',
      supplierInvoiceRef: json['supplier_invoice_ref']?.toString() ?? '-',
      totalAmount: total,
      paidAmount: paid,
      remainingAmount: rem,
      itemsCount: (json['items_count'] as num?)?.toInt() ?? 0,
      status: json['status']?.toString() ?? 'received',
      notes: json['notes']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class CloudPurchaseItem {
  final String id;
  final String purchaseNumber;
  final int medicineId;
  final String medicineName;
  final String batchNumber;
  final String expiryDate;
  final int quantity;
  final double unitCost;
  final double sellingPrice;
  final double totalCost;

  const CloudPurchaseItem({
    required this.id,
    required this.purchaseNumber,
    required this.medicineId,
    required this.medicineName,
    required this.batchNumber,
    required this.expiryDate,
    required this.quantity,
    required this.unitCost,
    required this.sellingPrice,
    required this.totalCost,
  });

  factory CloudPurchaseItem.fromJson(Map<String, dynamic> json) {
    return CloudPurchaseItem(
      id: json['id']?.toString() ?? '',
      purchaseNumber: json['purchase_number']?.toString() ?? '',
      medicineId: (json['medicine_id'] as num?)?.toInt() ?? 0,
      medicineName: json['medicine_name']?.toString() ?? 'صنف',
      batchNumber: json['batch_number']?.toString() ?? '-',
      expiryDate: json['expiry_date']?.toString() ?? '-',
      quantity: (json['quantity'] as num?)?.toInt() ?? 0,
      unitCost: (json['unit_cost'] as num?)?.toDouble() ?? 0.0,
      sellingPrice: (json['selling_price'] as num?)?.toDouble() ?? 0.0,
      totalCost: (json['total_cost'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class CloudReturn {
  final String id;
  final int localId;
  final String returnType;
  final String referenceNumber;
  final String customerOrSupplier;
  final String medicineName;
  final int quantity;
  final double totalAmount;
  final String settlementMethod;
  final String paymentMethod;
  final String reason;
  final DateTime createdAt;

  const CloudReturn({
    required this.id,
    required this.localId,
    required this.returnType,
    required this.referenceNumber,
    required this.customerOrSupplier,
    required this.medicineName,
    required this.quantity,
    required this.totalAmount,
    required this.settlementMethod,
    required this.paymentMethod,
    required this.reason,
    required this.createdAt,
  });

  factory CloudReturn.fromJson(Map<String, dynamic> json) {
    final rawType = json['return_type']?.toString() ?? 'customer_return';
    final displayType = rawType == 'customer_return'
        ? 'مرتجع عميل'
        : (rawType == 'vendor_return' ? 'مرتجع مورد' : rawType);
    return CloudReturn(
      id: json['id']?.toString() ?? '',
      localId: (json['local_return_id'] as num?)?.toInt() ??
          (json['local_id'] as num?)?.toInt() ??
          0,
      returnType: displayType,
      referenceNumber: json['return_number']?.toString() ??
          json['reference_number']?.toString() ??
          '-',
      customerOrSupplier: json['customer_or_supplier']?.toString() ?? '-',
      medicineName: json['medicine_name']?.toString() ?? 'فاتورة مرتجع',
      quantity: (json['quantity'] as num?)?.toInt() ?? 1,
      totalAmount: (json['total_amount'] as num?)?.toDouble() ?? 0.0,
      settlementMethod: json['settlement_method']?.toString() ?? 'refund',
      paymentMethod: json['payment_method']?.toString() ?? 'نقدي',
      reason: json['reason']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class CloudMedicine {
  final String id;
  final int localId;
  final String barcode;
  final String nameAr;
  final String nameEn;
  final String nameScientific;
  final String medicineType;
  final String categoryName;
  final String companyName;
  final String supplierName;
  final double sellingPrice;
  final double purchasePrice;
  final int qtyPerStrip;
  final double stripSellingPrice;
  final double stripPurchasePrice;
  final int qtyPerPack;
  final double packSellingPrice;
  final double packPurchasePrice;
  final int qtyPerCarton;
  final double cartonSellingPrice;
  final double cartonPurchasePrice;
  final int availableQuantity;
  final int reorderLevel;
  final String unit;
  final String? reserveField1;
  final String? reserveField2;
  final String? reserveField3;

  const CloudMedicine({
    required this.id,
    required this.localId,
    required this.barcode,
    required this.nameAr,
    required this.nameEn,
    required this.nameScientific,
    required this.medicineType,
    required this.categoryName,
    required this.companyName,
    required this.supplierName,
    required this.sellingPrice,
    required this.purchasePrice,
    this.qtyPerStrip = 1,
    this.stripSellingPrice = 0,
    this.stripPurchasePrice = 0,
    this.qtyPerPack = 1,
    this.packSellingPrice = 0,
    this.packPurchasePrice = 0,
    this.qtyPerCarton = 1,
    this.cartonSellingPrice = 0,
    this.cartonPurchasePrice = 0,
    required this.availableQuantity,
    required this.reorderLevel,
    required this.unit,
    this.reserveField1,
    this.reserveField2,
    this.reserveField3,
  });

  factory CloudMedicine.fromJson(Map<String, dynamic> json) {
    final lid = (json['local_id'] as num?)?.toInt() ??
        (int.tryParse(json['id']?.toString() ?? '') ?? 0);
    return CloudMedicine(
      id: json['id']?.toString() ?? '',
      localId: lid,
      barcode: json['barcode']?.toString() ?? '',
      nameAr: json['name_ar']?.toString() ?? '',
      nameEn: json['name_en']?.toString() ?? '',
      nameScientific: json['name_scientific']?.toString() ?? '',
      medicineType: json['medicine_type']?.toString() ?? 'أدوية أخرى',
      categoryName: json['category_name']?.toString() ?? '',
      companyName: json['company_name']?.toString() ?? '',
      supplierName: json['supplier_name']?.toString() ?? '',
      sellingPrice: (json['selling_price'] as num?)?.toDouble() ?? 0.0,
      purchasePrice: (json['purchase_price'] as num?)?.toDouble() ?? 0.0,
      qtyPerStrip: (json['qty_per_strip'] as num?)?.toInt() ?? 1,
      stripSellingPrice: (json['strip_selling_price'] as num?)?.toDouble() ?? 0.0,
      stripPurchasePrice: (json['strip_purchase_price'] as num?)?.toDouble() ?? 0.0,
      qtyPerPack: (json['qty_per_pack'] as num?)?.toInt() ?? 1,
      packSellingPrice: (json['pack_selling_price'] as num?)?.toDouble() ?? 0.0,
      packPurchasePrice: (json['pack_purchase_price'] as num?)?.toDouble() ?? 0.0,
      qtyPerCarton: (json['qty_per_carton'] as num?)?.toInt() ?? 1,
      cartonSellingPrice: (json['carton_selling_price'] as num?)?.toDouble() ?? 0.0,
      cartonPurchasePrice: (json['carton_purchase_price'] as num?)?.toDouble() ?? 0.0,
      availableQuantity: (json['available_quantity'] as num?)?.toInt() ?? 0,
      reorderLevel: (json['reorder_level'] as num?)?.toInt() ?? 10,
      unit: json['unit']?.toString() ?? 'علبة',
      reserveField1: json['reserve_field1']?.toString(),
      reserveField2: json['reserve_field2']?.toString(),
      reserveField3: json['reserve_field3']?.toString(),
    );
  }

  /// تنسيق الكمية بالباكت والشريط والحبة تماماً مثل النظام المكتبي بدون إظهار إجمالي الحبات الخام
  static String formatPackStripPill({
    required int totalPills,
    required int qtyPerPack,
    required int qtyPerStrip,
    String unitLabel = 'حبة',
  }) {
    if (totalPills <= 0) return '0 $unitLabel';
    final sPerPack = qtyPerPack > 0 ? qtyPerPack : 1;
    final pPerStrip = qtyPerStrip > 0 ? qtyPerStrip : 1;
    final pillsPerPack = sPerPack * pPerStrip;

    if (pillsPerPack <= 1) {
      return '$totalPills $unitLabel';
    }

    final packs = totalPills ~/ pillsPerPack;
    int rem = totalPills % pillsPerPack;
    final strips = pPerStrip > 1 ? (rem ~/ pPerStrip) : 0;
    final pills = pPerStrip > 1 ? (rem % pPerStrip) : rem;

    final parts = <String>[];
    if (packs > 0) parts.add('$packs باكت');
    if (strips > 0) parts.add('$strips شريط');
    if (pills > 0) parts.add('$pills حبة');
    return parts.isEmpty ? '0 حبة' : parts.join(' و ');
  }
}

class CloudBatch {
  final String id;
  final int localId;
  final int medicineId;
  final String medicineName;
  final String barcode;
  final String batchNumber;
  final DateTime expiryDate;
  final int quantity;
  final double purchasePrice;
  final double sellingPrice;

  const CloudBatch({
    required this.id,
    required this.localId,
    required this.medicineId,
    required this.medicineName,
    required this.barcode,
    required this.batchNumber,
    required this.expiryDate,
    required this.quantity,
    required this.purchasePrice,
    required this.sellingPrice,
  });

  bool get isExpired => expiryDate.isBefore(DateTime.now());
  int get daysUntilExpiry => expiryDate.difference(DateTime.now()).inDays;

  factory CloudBatch.fromJson(Map<String, dynamic> json) {
    return CloudBatch(
      id: json['id']?.toString() ?? '',
      localId: (json['local_id'] as num?)?.toInt() ?? 0,
      medicineId: (json['medicine_id'] as num?)?.toInt() ?? 0,
      medicineName: json['medicine_name']?.toString() ?? 'صنف',
      barcode: json['barcode']?.toString() ?? '',
      batchNumber: json['batch_number']?.toString() ?? '-',
      expiryDate:
          DateTime.tryParse(json['expiry_date']?.toString() ?? '') ??
              DateTime.now().add(const Duration(days: 365)),
      quantity: (json['quantity'] as num?)?.toInt() ?? 0,
      purchasePrice: (json['purchase_price'] as num?)?.toDouble() ?? 0.0,
      sellingPrice: (json['selling_price'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class CloudSupplier {
  final String id;
  final int localId;
  final String name;
  final String phone;
  final double totalDebt;
  final double totalPurchases;
  final double totalPaid;
  final String representedCompanies;
  final String notes;

  const CloudSupplier({
    required this.id,
    required this.localId,
    required this.name,
    required this.phone,
    required this.totalDebt,
    required this.totalPurchases,
    required this.totalPaid,
    required this.representedCompanies,
    required this.notes,
  });

  factory CloudSupplier.fromJson(Map<String, dynamic> json) {
    return CloudSupplier(
      id: json['id']?.toString() ?? '',
      localId: (json['local_id'] as num?)?.toInt() ?? 0,
      name: json['name']?.toString() ?? 'مورد',
      phone: json['phone']?.toString() ?? '',
      totalDebt: (json['total_debt'] as num?)?.toDouble() ??
          (json['balance'] as num?)?.toDouble() ??
          0.0,
      totalPurchases: (json['total_purchases'] as num?)?.toDouble() ?? 0.0,
      totalPaid: (json['total_paid'] as num?)?.toDouble() ?? 0.0,
      representedCompanies: json['represented_companies']?.toString() ??
          json['company_name']?.toString() ??
          '',
      notes: json['notes']?.toString() ?? '',
    );
  }
}

class CloudCustomer {
  final String id;
  final int localId;
  final String name;
  final String phone;
  final double totalDebt;
  final String notes;

  const CloudCustomer({
    required this.id,
    required this.localId,
    required this.name,
    required this.phone,
    required this.totalDebt,
    required this.notes,
  });

  factory CloudCustomer.fromJson(Map<String, dynamic> json) {
    return CloudCustomer(
      id: json['id']?.toString() ?? '',
      localId: (json['local_id'] as num?)?.toInt() ?? 0,
      name: json['name']?.toString() ?? 'عميل',
      phone: json['phone']?.toString() ?? '',
      totalDebt: (json['total_debt'] as num?)?.toDouble() ??
          (json['current_balance'] as num?)?.toDouble() ??
          0.0,
      notes: json['notes']?.toString() ?? '',
    );
  }
}

class CloudExpense {
  final String id;
  final int localId;
  final String title;
  final double amount;
  final String category;
  final String paymentMethod;
  final String notes;
  final DateTime createdAt;

  const CloudExpense({
    required this.id,
    required this.localId,
    required this.title,
    required this.amount,
    required this.category,
    required this.paymentMethod,
    required this.notes,
    required this.createdAt,
  });

  factory CloudExpense.fromJson(Map<String, dynamic> json) {
    return CloudExpense(
      id: json['id']?.toString() ?? '',
      localId: (json['local_id'] as num?)?.toInt() ?? 0,
      title: json['title']?.toString() ?? 'مصروف',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      category: json['category']?.toString() ?? 'عام',
      paymentMethod: json['payment_method']?.toString() ?? 'نقدي',
      notes: json['notes']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class CloudDayClosing {
  final String id;
  final String closingDate;
  final double totalSales;
  final double totalReturns;
  final double totalExpenses;
  final double totalVendorPayments;
  final double costOfGoodsSold;
  final double netProfit;
  final double cashInDrawer;
  final String closingUser;

  const CloudDayClosing({
    required this.id,
    required this.closingDate,
    required this.totalSales,
    required this.totalReturns,
    required this.totalExpenses,
    required this.totalVendorPayments,
    required this.costOfGoodsSold,
    required this.netProfit,
    required this.cashInDrawer,
    required this.closingUser,
  });

  factory CloudDayClosing.fromJson(Map<String, dynamic> json) {
    return CloudDayClosing(
      id: json['id']?.toString() ?? '',
      closingDate: json['closing_date']?.toString() ?? '-',
      totalSales: (json['total_sales'] as num?)?.toDouble() ?? 0.0,
      totalReturns: (json['total_returns'] as num?)?.toDouble() ?? 0.0,
      totalExpenses: (json['total_expenses'] as num?)?.toDouble() ?? 0.0,
      totalVendorPayments: (json['total_vendor_payments'] as num?)?.toDouble() ?? 0.0,
      costOfGoodsSold: (json['cost_of_goods_sold'] as num?)?.toDouble() ?? 0.0,
      netProfit: (json['net_profit'] as num?)?.toDouble() ?? 0.0,
      cashInDrawer: (json['cash_in_drawer'] as num?)?.toDouble() ?? 0.0,
      closingUser: json['closing_user']?.toString() ?? 'النظام',
    );
  }
}

class CloudShift {
  final String shiftId;
  final int shiftNumber;
  final String cashierName;
  final bool isClosed;
  final double openingCash;
  final double expectedCashInDrawer;
  final double totalSales;
  final double cashSales;
  final double walletSales;
  final double creditSales;
  final double totalReturns;
  final double totalExpenses;
  final DateTime startedAt;
  final DateTime updatedAt;

  const CloudShift({
    required this.shiftId,
    required this.shiftNumber,
    required this.cashierName,
    required this.isClosed,
    required this.openingCash,
    required this.expectedCashInDrawer,
    required this.totalSales,
    required this.cashSales,
    required this.walletSales,
    required this.creditSales,
    required this.totalReturns,
    required this.totalExpenses,
    required this.startedAt,
    required this.updatedAt,
  });

  factory CloudShift.fromJson(Map<String, dynamic> json) {
    return CloudShift(
      shiftId: json['shift_id']?.toString() ?? '',
      shiftNumber: (json['shift_number'] as num?)?.toInt() ?? 0,
      cashierName: json['cashier_name']?.toString() ?? 'الصندوق الرئيسي',
      isClosed: json['is_closed'] == true,
      openingCash: (json['opening_cash'] as num?)?.toDouble() ?? 0.0,
      expectedCashInDrawer:
          (json['expected_cash_in_drawer'] as num?)?.toDouble() ?? 0.0,
      totalSales: (json['total_sales'] as num?)?.toDouble() ?? 0.0,
      cashSales: (json['cash_sales'] as num?)?.toDouble() ?? 0.0,
      walletSales: (json['wallet_sales'] as num?)?.toDouble() ?? 0.0,
      creditSales: (json['credit_sales'] as num?)?.toDouble() ?? 0.0,
      totalReturns: (json['total_returns'] as num?)?.toDouble() ?? 0.0,
      totalExpenses: (json['total_expenses'] as num?)?.toDouble() ?? 0.0,
      startedAt:
          DateTime.tryParse(json['started_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
      updatedAt:
          DateTime.tryParse(json['updated_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class CloudPrescription {
  final String id;
  final int localId;
  final String prescriptionNumber;
  final String customerName;
  final String doctorName;
  final String doctorSpecialty;
  final String diagnosis;
  final String notes;
  final DateTime issueDate;

  const CloudPrescription({
    required this.id,
    required this.localId,
    required this.prescriptionNumber,
    required this.customerName,
    required this.doctorName,
    required this.doctorSpecialty,
    required this.diagnosis,
    required this.notes,
    required this.issueDate,
  });

  factory CloudPrescription.fromJson(Map<String, dynamic> json) {
    return CloudPrescription(
      id: json['id']?.toString() ?? '',
      localId: (json['local_id'] as num?)?.toInt() ?? 0,
      prescriptionNumber: json['prescription_number']?.toString() ?? '-',
      customerName: json['customer_name']?.toString() ?? 'مريض',
      doctorName: json['doctor_name']?.toString() ?? '-',
      doctorSpecialty: json['doctor_specialty']?.toString() ?? '',
      diagnosis: json['diagnosis']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      issueDate:
          DateTime.tryParse(json['issue_date']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class CloudWallet {
  final String id;
  final int localId;
  final String name;
  final bool isActive;

  const CloudWallet({
    required this.id,
    required this.localId,
    required this.name,
    required this.isActive,
  });

  factory CloudWallet.fromJson(Map<String, dynamic> json) {
    return CloudWallet(
      id: json['id']?.toString() ?? '',
      localId: (json['local_id'] as num?)?.toInt() ?? 0,
      name: json['name']?.toString() ?? 'محفظة',
      isActive: json['is_active'] != false,
    );
  }
}

class CloudWantedItem {
  final String id;
  final int localId;
  final String medicineName;
  final String scientificName;
  final int requestedQty;
  final String customerName;
  final String customerPhone;
  final String notes;
  final bool isFulfilled;
  final DateTime createdAt;

  const CloudWantedItem({
    required this.id,
    required this.localId,
    required this.medicineName,
    required this.scientificName,
    required this.requestedQty,
    required this.customerName,
    required this.customerPhone,
    required this.notes,
    required this.isFulfilled,
    required this.createdAt,
  });

  factory CloudWantedItem.fromJson(Map<String, dynamic> json) {
    return CloudWantedItem(
      id: json['id']?.toString() ?? '',
      localId: (json['local_id'] as num?)?.toInt() ?? 0,
      medicineName: json['medicine_name']?.toString() ?? '',
      scientificName: json['scientific_name']?.toString() ?? '',
      requestedQty: (json['requested_qty'] as num?)?.toInt() ?? 1,
      customerName: json['customer_name']?.toString() ?? '',
      customerPhone: json['customer_phone']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      isFulfilled: json['is_fulfilled'] == true,
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class CloudWorker {
  final String id;
  final int localId;
  final String name;
  final String role;
  final String phone;
  final double baseSalary;
  final bool isActive;

  const CloudWorker({
    required this.id,
    required this.localId,
    required this.name,
    required this.role,
    required this.phone,
    required this.baseSalary,
    required this.isActive,
  });

  factory CloudWorker.fromJson(Map<String, dynamic> json) {
    return CloudWorker(
      id: json['id']?.toString() ?? '',
      localId: (json['local_id'] as num?)?.toInt() ?? 0,
      name: json['name']?.toString() ?? 'موظف',
      role: json['role']?.toString() ?? 'صيدلي',
      phone: json['phone']?.toString() ?? '',
      baseSalary: (json['base_salary'] as num?)?.toDouble() ?? 0.0,
      isActive: json['is_active'] != false,
    );
  }
}

class CloudStreamFrame {
  final String frameType;
  final String imageBase64;
  final DateTime capturedAt;
  final Uint8List? decodedBytes;

  CloudStreamFrame({
    required this.frameType,
    required this.imageBase64,
    required this.capturedAt,
    Uint8List? preDecoded,
  }) : decodedBytes = preDecoded ?? _tryDecode(imageBase64);

  static Uint8List? _tryDecode(String b64) {
    if (b64.isEmpty) return null;
    try {
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  factory CloudStreamFrame.fromJson(Map<String, dynamic> json) {
    return CloudStreamFrame(
      frameType: (json['stream_type'] ?? json['channel'] ?? json['frame_type'] ?? 'screen').toString(),
      imageBase64: (json['frame_data'] ?? json['frame_base64'] ?? json['image_base64'] ?? '').toString(),
      capturedAt: DateTime.tryParse(
                (json['created_at'] ?? json['timestamp'] ?? json['captured_at'] ?? '').toString(),
              )?.toLocal() ??
          DateTime.now(),
    );
  }
}

class LiveStreamUpdate {
  final String frameType;
  final Uint8List bytes;
  final int byteLength;
  final DateTime capturedAt;
  final String profile;

  const LiveStreamUpdate({
    required this.frameType,
    required this.bytes,
    required this.byteLength,
    required this.capturedAt,
    this.profile = 'auto',
  });
}

class TeleConsultation {
  final String id;
  final String senderName;
  final String title;
  final String notes;
  final String? imageBase64;
  final String? imageUrl;
  final String status;
  final String urgency;
  final String patientName;
  final String? ownerReply;
  final List<String> suggestedMedicines;
  final DateTime createdAt;
  final DateTime? repliedAt;

  const TeleConsultation({
    required this.id,
    required this.senderName,
    required this.title,
    required this.notes,
    this.imageBase64,
    this.imageUrl,
    required this.status,
    required this.urgency,
    required this.patientName,
    this.ownerReply,
    required this.suggestedMedicines,
    required this.createdAt,
    this.repliedAt,
  });

  Uint8List? get imageBytes {
    if (imageBase64 == null || imageBase64!.isEmpty) return null;
    try {
      return base64Decode(imageBase64!);
    } catch (_) {
      return null;
    }
  }

  factory TeleConsultation.fromJson(Map<String, dynamic> json) {
    List<String> meds = [];
    final raw = json['suggested_medicines'];
    if (raw is List) {
      meds = raw.map((e) => e.toString()).toList();
    } else if (raw is String && raw.isNotEmpty) {
      try {
        final d = jsonDecode(raw);
        if (d is List) meds = d.map((e) => e.toString()).toList();
      } catch (_) {}
    }

    return TeleConsultation(
      id: json['id']?.toString() ?? '',
      senderName: json['sender_name']?.toString() ?? 'الصيدلي المناوب',
      title: json['title']?.toString() ?? 'روشتة طبية',
      notes: json['notes']?.toString() ?? '',
      imageBase64: json['image_base64']?.toString(),
      imageUrl: json['image_url']?.toString(),
      status: json['status']?.toString() ?? 'pending',
      urgency: json['urgency']?.toString() ?? 'normal',
      patientName: json['patient_name']?.toString() ?? '',
      ownerReply: json['owner_reply']?.toString(),
      suggestedMedicines: meds,
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
      repliedAt: json['replied_at'] != null
          ? DateTime.tryParse(json['replied_at'].toString())?.toLocal()
          : null,
    );
  }
}

class OwnerChatMessage {
  final String id;
  final String senderType; // 'owner' | 'cashier'
  final String senderName;
  final String messageText;
  final String? imageBase64;
  final DateTime createdAt;

  const OwnerChatMessage({
    required this.id,
    required this.senderType,
    required this.senderName,
    required this.messageText,
    this.imageBase64,
    required this.createdAt,
  });

  bool get isOwner => senderType == 'owner' || senderType == 'admin';

  factory OwnerChatMessage.fromJson(Map<String, dynamic> json) {
    return OwnerChatMessage(
      id: json['id']?.toString() ?? '',
      senderType:
          (json['sender_type'] ?? json['sender'] ?? 'cashier').toString(),
      senderName: json['sender_name']?.toString() ?? 'النظام',
      messageText:
          (json['message_text'] ?? json['message'] ?? '').toString(),
      imageBase64: json['image_base64']?.toString(),
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class CloudBackupRecord {
  final String id;
  final String fileName;
  final String fileSize;
  final String backupType;
  final String status;
  final String notes;
  final DateTime createdAt;

  const CloudBackupRecord({
    required this.id,
    required this.fileName,
    required this.fileSize,
    required this.backupType,
    required this.status,
    required this.notes,
    required this.createdAt,
  });

  factory CloudBackupRecord.fromJson(Map<String, dynamic> json) {
    return CloudBackupRecord(
      id: json['id']?.toString() ?? '',
      fileName: json['file_name']?.toString() ?? 'backup.db',
      fileSize: json['file_size']?.toString() ?? '-',
      backupType: json['backup_type']?.toString() ?? 'auto',
      status: json['status']?.toString() ?? 'completed',
      notes: json['notes']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class DashboardSummary {
  final double todaySales;
  final int todayInvoicesCount;
  final double todayPurchases;
  final double todayReturns;
  final double todayExpenses;
  final double cashInDrawer;
  final double walletSalesToday;
  final double creditSalesToday;
  final double totalSupplierDebt;
  final double totalCustomerDebt;
  final int expiringSoonCount;
  final int lowStockCount;
  final int pendingConsultationsCount;
  final int unreadWantedCount;
  final double lastClosingProfit;
  final CloudShift? activeShift;
  final List<CloudSale> recentSales;
  final List<CloudBatch> alertBatches;
  final bool isFromCache;

  const DashboardSummary({
    required this.todaySales,
    required this.todayInvoicesCount,
    required this.todayPurchases,
    required this.todayReturns,
    required this.todayExpenses,
    required this.cashInDrawer,
    required this.walletSalesToday,
    required this.creditSalesToday,
    required this.totalSupplierDebt,
    required this.totalCustomerDebt,
    required this.expiringSoonCount,
    required this.lowStockCount,
    required this.pendingConsultationsCount,
    required this.unreadWantedCount,
    required this.lastClosingProfit,
    this.activeShift,
    required this.recentSales,
    required this.alertBatches,
    this.isFromCache = false,
  });
}

class CloudBranch {
  final int id;
  final int pharmacyId;
  final String name;
  final String activationKey;
  final bool isActive;
  final DateTime createdAt;

  const CloudBranch({
    required this.id,
    required this.pharmacyId,
    required this.name,
    required this.activationKey,
    required this.isActive,
    required this.createdAt,
  });

  bool get isOwnerPhone =>
      activationKey.startsWith('OWNER-') || name.contains('هاتف المدير');

  factory CloudBranch.fromJson(Map<String, dynamic> json) {
    return CloudBranch(
      id: (json['id'] as num?)?.toInt() ?? 0,
      pharmacyId: (json['pharmacy_id'] as num?)?.toInt() ?? 2,
      name: json['name']?.toString() ?? 'الفرع الرئيسي',
      activationKey: json['branch_activation_key']?.toString() ?? '',
      isActive: json['is_active'] != false,
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class CloudDevice {
  final String id;
  final int pharmacyId;
  final int branchId;
  final String branchName;
  final String deviceId;
  final String deviceName;
  final String deviceRole; // 'server' | 'cashier' | 'owner_mobile'
  final bool isMainServer;
  final bool isActive;
  final DateTime lastSeenAt;

  const CloudDevice({
    required this.id,
    required this.pharmacyId,
    required this.branchId,
    required this.branchName,
    required this.deviceId,
    required this.deviceName,
    required this.deviceRole,
    required this.isMainServer,
    required this.isActive,
    required this.lastSeenAt,
  });

  factory CloudDevice.fromJson(Map<String, dynamic> json) {
    return CloudDevice(
      id: json['id']?.toString() ?? '',
      pharmacyId: (json['pharmacy_id'] as num?)?.toInt() ?? 2,
      branchId: (json['branch_id'] as num?)?.toInt() ?? 2,
      branchName: json['branch_name']?.toString() ?? 'الفرع الرئيسي',
      deviceId: json['device_id']?.toString() ?? 'POS-01',
      deviceName: json['device_name']?.toString() ?? 'نقطة بيع',
      deviceRole: json['device_role']?.toString() ?? 'cashier',
      isMainServer: json['is_main_server'] == true,
      isActive: json['is_active'] != false,
      lastSeenAt:
          DateTime.tryParse(json['last_seen_at']?.toString() ?? '')?.toLocal() ??
              DateTime.now(),
    );
  }
}

class OwnerViewScope {
  final int? branchId; // null = جميع الفروع
  final String branchLabel;
  final String? deviceId; // null = جميع الأجهزة
  final String deviceLabel;

  const OwnerViewScope({
    this.branchId,
    this.branchLabel = 'جميع الفروع',
    this.deviceId,
    this.deviceLabel = 'جميع الأجهزة',
  });

  static const OwnerViewScope all = OwnerViewScope();

  String get cacheSuffix => '${branchId ?? 'all'}_${deviceId ?? 'all'}';
}
