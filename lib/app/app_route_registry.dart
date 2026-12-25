// سجل المسارات المركزي للأقسام الـ 7 في PharmaOS (Route Registry)
// يُستخدم لتزويد «المستشار الصيدلي الذكي» بخريطة دقيقة لكافة شاشات النظام
// وتوليد أزرار فتح مباشر («فتح [اسم الشاشة] ↗») تعمل عبر GoRouter فوراً.

class AppRouteEntry {
  final String key;
  final String routePath;
  final String titleAr;
  final int sectionNumber;
  final String sectionTitleAr;
  final String descriptionAr;
  final List<String> keywords;
  final bool useGoInsteadOfPush;

  const AppRouteEntry({
    required this.key,
    required this.routePath,
    required this.titleAr,
    required this.sectionNumber,
    required this.sectionTitleAr,
    required this.descriptionAr,
    required this.keywords,
    this.useGoInsteadOfPush = false,
  });
}

class AppRouteRegistry {
  AppRouteRegistry._();

  static const List<AppRouteEntry> entries = [
    // ==================== القسم 1: المبيعات ونقطة البيع ====================
    AppRouteEntry(
      key: 'pos',
      routePath: '/pos',
      titleAr: 'نقطة البيع (POS)',
      sectionNumber: 1,
      sectionTitleAr: 'المبيعات ونقطة البيع',
      descriptionAr: 'البيع السريع بالباركود واختصارات F2/F9 والخصم بالنسبة والمبلغ ودرج الكاشير.',
      keywords: ['بيع', 'مبيعات', 'كاشير', 'نقطة البيع', 'سلة', 'pos', 'باركود'],
      useGoInsteadOfPush: true,
    ),
    AppRouteEntry(
      key: 'quotations',
      routePath: '/quotations',
      titleAr: 'عروض الأسعار',
      sectionNumber: 1,
      sectionTitleAr: 'المبيعات ونقطة البيع',
      descriptionAr: 'إنشاء عروض أسعار للعملاء وتحويلها لفاتورة بيع.',
      keywords: ['عرض سعر', 'عروض اسعار', 'عروض الأسعار', 'تسعيرة', 'quotations'],
    ),
    AppRouteEntry(
      key: 'closing',
      routePath: '/closing',
      titleAr: 'تقفيل الوردية (Z-Report)',
      sectionNumber: 1,
      sectionTitleAr: 'المبيعات ونقطة البيع',
      descriptionAr: 'مراجعة مبيعات وأرباح اليومية ومطابقة درج الصندوق وإغلاق الوردية.',
      keywords: ['وردية', 'تقفيل', 'اغلاق', 'إغلاق', 'يومية', 'درج', 'صندوق', 'z-report', 'closing'],
    ),
    AppRouteEntry(
      key: 'prescriptions',
      routePath: '/prescriptions',
      titleAr: 'الوصفات الطبية',
      sectionNumber: 1,
      sectionTitleAr: 'المبيعات ونقطة البيع',
      descriptionAr: 'سجل الوصفات والروشتات الطبية المرتبطة بالمرضى والأطباء.',
      keywords: ['وصفة', 'وصفات', 'روشتة', 'روشتات', 'prescriptions'],
    ),
    AppRouteEntry(
      key: 'doctors',
      routePath: '/doctors',
      titleAr: 'الأطباء والعيادات',
      sectionNumber: 1,
      sectionTitleAr: 'المبيعات ونقطة البيع',
      descriptionAr: 'دليل الأطباء والعيادات المرتبطة بالصيدلية.',
      keywords: ['طبيب', 'اطباء', 'أطباء', 'عيادة', 'عيادات', 'doctors'],
    ),

    // ==================== القسم 2: قسم الفواتير الشامل ====================
    AppRouteEntry(
      key: 'invoices',
      routePath: '/invoices',
      titleAr: 'الفواتير الشاملة',
      sectionNumber: 2,
      sectionTitleAr: 'قسم الفواتير الشامل',
      descriptionAr: 'استعراض وبحث وطباعة وتعديل (للمدير) جميع الفواتير: مبيعات، مشتريات، مرتجعات، ومصاريف.',
      keywords: ['فواتير', 'فاتورة', 'تعديل فاتورة', 'جميع الفواتير', 'invoices'],
    ),
    AppRouteEntry(
      key: 'sales_invoices',
      routePath: '/invoices/sales',
      titleAr: 'فواتير المبيعات',
      sectionNumber: 2,
      sectionTitleAr: 'قسم الفواتير الشامل',
      descriptionAr: 'قائمة فواتير المبيعات وتفاصيلها وطباعتها وتعديلها للمدير.',
      keywords: ['فواتير المبيعات', 'فاتورة بيع', 'sales_invoices'],
    ),
    AppRouteEntry(
      key: 'purchases',
      routePath: '/purchases',
      titleAr: 'فواتير المشتريات والتوريد',
      sectionNumber: 2,
      sectionTitleAr: 'قسم الفواتير الشامل',
      descriptionAr: 'إدخال واستعراض فواتير المشتريات وتوريد الأدوية للمخزون وحساب الموردين.',
      keywords: ['مشتريات', 'شراء', 'توريد', 'فاتورة شراء', 'purchases'],
    ),
    AppRouteEntry(
      key: 'sales_returns',
      routePath: '/returns/sales',
      titleAr: 'مرتجعات المبيعات',
      sectionNumber: 2,
      sectionTitleAr: 'قسم الفواتير الشامل',
      descriptionAr: 'تسجيل واستعراض مرتجعات العملاء والمبيعات.',
      keywords: ['مرتجع مبيعات', 'مرتجعات المبيعات', 'مرتجع عميل', 'مرتجع فواتير', 'مرتجع', 'مرتجعات', 'ارجاع بيع', 'sales_returns'],
    ),
    AppRouteEntry(
      key: 'supplier_returns',
      routePath: '/supplier-returns',
      titleAr: 'مرتجعات الموردين',
      sectionNumber: 2,
      sectionTitleAr: 'قسم الفواتير الشامل',
      descriptionAr: 'إرجاع دفعات أدوية للمورد وخصمها من المخزون وحساب المورد الموحّد مع طباعة A4/80mm.',
      keywords: ['مرتجع مورد', 'مرتجعات الموردين', 'مردود مشتريات', 'مرتجع فواتير', 'مرتجع', 'مرتجعات', 'ارجاع للمورد', 'مرتجع شراء', 'supplier_returns'],
    ),
    AppRouteEntry(
      key: 'ai_scanner',
      routePath: '/ai-scanner',
      titleAr: 'الاستيراد الذكي للفواتير بالـ AI',
      sectionNumber: 2,
      sectionTitleAr: 'قسم الفواتير الشامل',
      descriptionAr: 'رفع صور فواتير المشتريات وكشوفات الحساب لقراءتها بالذكاء الاصطناعي والتسعير بالنسبة وAI Co-Pilot.',
      keywords: ['قارئ الفواتير', 'استيراد ذكي', 'تصوير فاتورة', 'ذكاء اصطناعي', 'كشف حساب صورة', 'ai_scanner', 'copilot'],
    ),
    AppRouteEntry(
      key: 'archive',
      routePath: '/archive',
      titleAr: 'الأرشفة الإلكترونية للوثائق',
      sectionNumber: 2,
      sectionTitleAr: 'قسم الفواتير الشامل',
      descriptionAr: 'أرشيف صور الفواتير والكشوفات الأصلية مع البحث والتكبير والطباعة.',
      keywords: ['ارشفة', 'أرشفة', 'ارشيف', 'أرشيف', 'صور الفواتير', 'archive'],
    ),

    // ==================== القسم 3: قسم الموردين والشركات ====================
    AppRouteEntry(
      key: 'suppliers',
      routePath: '/suppliers',
      titleAr: 'دليل الموردين والحسابات الموحّدة',
      sectionNumber: 3,
      sectionTitleAr: 'قسم الموردين والشركات',
      descriptionAr: 'دليل الموردين بصفحة حساب موحّدة لكل مورد (ديون قديمة + مشتريات + مرتجعات + سداد).',
      keywords: ['مورد', 'موردين', 'موردون', 'شركات', 'حساب مورد', 'suppliers'],
    ),
    AppRouteEntry(
      key: 'active_suppliers',
      routePath: '/suppliers/active',
      titleAr: 'الموردون المتعامل معهم',
      sectionNumber: 3,
      sectionTitleAr: 'قسم الموردين والشركات',
      descriptionAr: 'قائمة الموردين النشطين الذين تتعامل معهم الصيدلية يومياً.',
      keywords: ['موردين متعامل', 'الموردون المتعامل', 'active_suppliers'],
    ),
    AppRouteEntry(
      key: 'supplier_legacy',
      routePath: '/suppliers/legacy',
      titleAr: 'ديون الموردين القديمة والأرصدة',
      sectionNumber: 3,
      sectionTitleAr: 'قسم الموردين والشركات',
      descriptionAr: 'تسجيل الديون القديمة والفواتير السابقة للموردين بدون أصناف مع إرفاق الصور.',
      keywords: ['دين قديم مورد', 'ديون قديمة', 'ارصدة افتتاحية مورد', 'أرصدة سابقة', 'supplier_legacy'],
    ),
    AppRouteEntry(
      key: 'supplier_debts',
      routePath: '/suppliers/debts',
      titleAr: 'ديون الصيدلية للموردين',
      sectionNumber: 3,
      sectionTitleAr: 'قسم الموردين والشركات',
      descriptionAr: 'متابعة أرصدة ومستحقات الموردين وسدادها.',
      keywords: ['ديون الصيدلية', 'مديونية الموردين', 'supplier_debts'],
    ),
    AppRouteEntry(
      key: 'supplier_payments',
      routePath: '/suppliers/payments',
      titleAr: 'سندات سداد الموردين',
      sectionNumber: 3,
      sectionTitleAr: 'قسم الموردين والشركات',
      descriptionAr: 'سندات الصرف والدفعات المسددة للموردين.',
      keywords: ['سداد مورد', 'سند صرف', 'دفعات الموردين', 'supplier_payments'],
    ),

    // ==================== القسم 4: قسم العملاء والتحصيل ====================
    AppRouteEntry(
      key: 'customers',
      routePath: '/customers',
      titleAr: 'دليل العملاء والحسابات الموحّدة',
      sectionNumber: 4,
      sectionTitleAr: 'قسم العملاء والتحصيل',
      descriptionAr: 'دليل العملاء بصفحة حساب موحّدة لكل عميل (ديون قديمة + مبيعات آجلة + قبض + واتساب).',
      keywords: ['عميل', 'عملاء', 'زبائن', 'ديون العملاء', 'حساب عميل', 'customers'],
    ),
    AppRouteEntry(
      key: 'customer_legacy',
      routePath: '/customers/legacy',
      titleAr: 'ديون العملاء القديمة والأرصدة',
      sectionNumber: 4,
      sectionTitleAr: 'قسم العملاء والتحصيل',
      descriptionAr: 'تسجيل الديون القديمة والفواتير السابقة للعملاء بدون أصناف.',
      keywords: ['دين قديم عميل', 'ديون العملاء القديمة', 'customer_legacy'],
    ),
    AppRouteEntry(
      key: 'messaging',
      routePath: '/messaging',
      titleAr: 'مركز الرسائل وتذكير التحصيل',
      sectionNumber: 4,
      sectionTitleAr: 'قسم العملاء والتحصيل',
      descriptionAr: 'إرسال تذكيرات الواتساب والرسائل النصية والوكيل الذكي للتحصيل.',
      keywords: ['رسائل', 'واتساب', 'واتس', 'تذكير', 'تحصيل', 'sms', 'messaging'],
    ),

    // ==================== القسم 5: المخزون والجرد والمستودعات ====================
    AppRouteEntry(
      key: 'medicines',
      routePath: '/medicines',
      titleAr: 'دليل الأدوية والتعبئة الشامل',
      sectionNumber: 5,
      sectionTitleAr: 'المخزون والجرد والمستودعات',
      descriptionAr: 'إدارة أصناف الأدوية والباركود والتعبئة والأسعار.',
      keywords: ['ادوية', 'أدوية', 'دواء', 'دليل الأدوية', 'تعبئة', 'medicines'],
    ),
    AppRouteEntry(
      key: 'inventory',
      routePath: '/inventory',
      titleAr: 'مخزون الصيدلية المتوفر',
      sectionNumber: 5,
      sectionTitleAr: 'المخزون والجرد والمستودعات',
      descriptionAr: 'عرض الدفعات المتوفرة وتواريخ الصلاحية وإتلاف الأصناف.',
      keywords: ['مخزون', 'المخزون', 'رصيد المخزون', 'دفعات', 'اتلاف', 'إتلاف', 'inventory'],
    ),
    AppRouteEntry(
      key: 'stocktake',
      routePath: '/stocktake',
      titleAr: 'الجرد الافتتاحي والسنوي السريع',
      sectionNumber: 5,
      sectionTitleAr: 'المخزون والجرد والمستودعات',
      descriptionAr: 'الجرد السريع بالحفظ التلقائي وتعدد تواريخ الصلاحية وحسبة الباكت/الشريط/الحبة.',
      keywords: ['جرد', 'جرد سريع', 'جرد سنوي', 'جرد افتتاحي', 'stocktake'],
    ),
    AppRouteEntry(
      key: 'reconciliation',
      routePath: '/inventory-reconciliation',
      titleAr: 'التسوية المخزنية (مستقلة)',
      sectionNumber: 5,
      sectionTitleAr: 'المخزون والجرد والمستودعات',
      descriptionAr: 'تسوية فروقات العجز والزيادة المخزنية بشكل مستقل عن الجرد.',
      keywords: ['تسوية', 'تسوية مخزنية', 'تسوية جردية', 'reconciliation'],
    ),
    AppRouteEntry(
      key: 'warehouses',
      routePath: '/warehouses',
      titleAr: 'المستودعات والتحويلات المخزنية',
      sectionNumber: 5,
      sectionTitleAr: 'المخزون والجرد والمستودعات',
      descriptionAr: 'إدارة المخزن الخلفي ومعرض الصيدلية وسندات التحويل المخزني بينهما.',
      keywords: ['مستودع', 'مستودعات', 'مخزن', 'تحويل مخزني', 'warehouses'],
    ),
    AppRouteEntry(
      key: 'shortages',
      routePath: '/stock-alerts',
      titleAr: 'النواقص وقريب الانتهاء',
      sectionNumber: 5,
      sectionTitleAr: 'المخزون والجرد والمستودعات',
      descriptionAr: 'تنبيهات الأدوية التي أوشكت على النفاد أو قريبة انتهاء الصلاحية.',
      keywords: ['نواقص', 'ناقص', 'منتهي', 'صلاحية', 'قريب الانتهاء', 'تنبيهات', 'shortages'],
    ),

    // ==================== القسم 6: المالية والتقارير الشاملة ====================
    AppRouteEntry(
      key: 'expenses',
      routePath: '/expenses',
      titleAr: 'الصندوق ومصاريف الصيدلية',
      sectionNumber: 6,
      sectionTitleAr: 'المالية والتقارير الشاملة',
      descriptionAr: 'تسجيل ومراجعة المصروفات التشغيلية وسندات الصرف.',
      keywords: ['مصاريف', 'مصروف', 'مصروفات', 'نفقات', 'expenses'],
    ),
    AppRouteEntry(
      key: 'capital_reconciliation',
      routePath: '/capital-reconciliation',
      titleAr: 'مطابقة الجرد وضمار المحل',
      sectionNumber: 6,
      sectionTitleAr: 'المالية والتقارير الشاملة',
      descriptionAr: 'حساب وترحيل صافي ضمار المحل (رأس المال) منفصلاً عن الصندوق النقدي.',
      keywords: ['ضمار', 'ضمار المحل', 'راس المال', 'رأس المال', 'مطابقة', 'حقوق الملكية', 'capital'],
    ),
    AppRouteEntry(
      key: 'fiscal_year_closing',
      routePath: '/fiscal-year-closing',
      titleAr: 'إقفال وترحيل السنة المالية',
      sectionNumber: 6,
      sectionTitleAr: 'المالية والتقارير الشاملة',
      descriptionAr: 'إقفال السنة المالية بقيد متوازن وترحيل الأرصدة الافتتاحية للسنة الجديدة مع نسخة احتياطية إلزامية (للمدير فقط).',
      keywords: ['اقفال', 'إقفال', 'سنة مالية', 'ترحيل سنوي', 'تدوير', 'fiscal', 'rollover'],
    ),
    AppRouteEntry(
      key: 'assets',
      routePath: '/assets',
      titleAr: 'الأصول الثابتة',
      sectionNumber: 6,
      sectionTitleAr: 'المالية والتقارير الشاملة',
      descriptionAr: 'تسجيل الأصول الثابتة للصيدلية وربطها تلقائياً بالمركز المالي.',
      keywords: ['اصول', 'أصول', 'اصول ثابتة', 'أصول ثابتة', 'assets'],
    ),
    AppRouteEntry(
      key: 'cheques',
      routePath: '/cheques',
      titleAr: 'الشيكات وتقارير الشيكات',
      sectionNumber: 6,
      sectionTitleAr: 'المالية والتقارير الشاملة',
      descriptionAr: 'إدارة الشيكات الواردة والصادرة وتواريخ استحقاقها.',
      keywords: ['شيك', 'شيكات', 'cheques'],
    ),
    AppRouteEntry(
      key: 'exchange_rates',
      routePath: '/exchange-rates',
      titleAr: 'أسعار الصرف وتعدد العملات',
      sectionNumber: 6,
      sectionTitleAr: 'المالية والتقارير الشاملة',
      descriptionAr: 'إدارة أسعار الصرف (ريال يمني قديم/جديد، سعودي، دولار).',
      keywords: ['صرف', 'عملة', 'عملات', 'دولار', 'سعودي', 'اسعار الصرف', 'exchange_rates'],
    ),
    AppRouteEntry(
      key: 'erp_reports',
      routePath: '/erp-reports',
      titleAr: 'مركز التقارير الشامل (ERP)',
      sectionNumber: 6,
      sectionTitleAr: 'المالية والتقارير الشاملة',
      descriptionAr: 'كشف حساب تفصيلي، أعمار الديون، ميزان المراجعة، المركز المالي، قائمة الدخل، وتقييم المخزون مع تصدير PDF/Excel.',
      keywords: ['تقارير', 'تقرير', 'مركز التقارير', 'ارباح', 'أرباح', 'مركز مالي', 'ميزان مراجعة', 'اعمار الديون', 'كشف حساب', 'erp_reports', 'reports'],
    ),
    AppRouteEntry(
      key: 'accounting_chart',
      routePath: '/accounting/chart',
      titleAr: 'شجرة الحسابات (GL)',
      sectionNumber: 6,
      sectionTitleAr: 'المالية والتقارير الشاملة',
      descriptionAr: 'دليل وشجرة الحسابات المحاسبية.',
      keywords: ['شجرة الحسابات', 'دليل الحسابات', 'accounting_chart'],
    ),
    AppRouteEntry(
      key: 'accounting_journals',
      routePath: '/accounting/journals',
      titleAr: 'دفتر القيود اليومية',
      sectionNumber: 6,
      sectionTitleAr: 'المالية والتقارير الشاملة',
      descriptionAr: 'استعراض جميع القيود المحاسبية المتوازنة.',
      keywords: ['قيود', 'دفتر اليومية', 'قيد محاسبي', 'journals'],
    ),

    // ==================== القسم 7: الإدارة والإعدادات والأمان ====================
    AppRouteEntry(
      key: 'users',
      routePath: '/users',
      titleAr: 'المستخدمون وكلمات المرور',
      sectionNumber: 7,
      sectionTitleAr: 'الإدارة والإعدادات والأمان',
      descriptionAr: 'إضافة المستخدمين وتفعيل/تعطيل الحسابات وتغيير كلمات مرور الموظفين (للمدير فقط).',
      keywords: ['مستخدم', 'مستخدمين', 'مستخدمون', 'موظف', 'كلمة مرور', 'كلمات المرور', 'باسورد', 'تغيير كلمة المرور', 'users'],
    ),
    AppRouteEntry(
      key: 'permissions',
      routePath: '/permissions',
      titleAr: 'مصفوفة الصلاحيات',
      sectionNumber: 7,
      sectionTitleAr: 'الإدارة والإعدادات والأمان',
      descriptionAr: 'تخصيص صلاحيات كل موظف بشكل مستقل.',
      keywords: ['صلاحيات', 'صلاحية', 'ادوار', 'أدوار', 'permissions'],
    ),
    AppRouteEntry(
      key: 'settings',
      routePath: '/settings',
      titleAr: 'إعدادات النظام وبيانات المدير',
      sectionNumber: 7,
      sectionTitleAr: 'الإدارة والإعدادات والأمان',
      descriptionAr: 'إعدادات الصيدلية والضريبة وتغيير اسم مستخدم وكلمة مرور المدير وGemini API.',
      keywords: ['اعدادات', 'إعدادات', 'بيانات المدير', 'حساب المدير', 'اسم المستخدم', 'gemini', 'api', 'settings'],
    ),
    AppRouteEntry(
      key: 'backup',
      routePath: '/backup',
      titleAr: 'النسخ الاحتياطي والاستعادة',
      sectionNumber: 7,
      sectionTitleAr: 'الإدارة والإعدادات والأمان',
      descriptionAr: 'إنشاء واستعادة النسخ الاحتياطي المحلي والسحابي وعلى Google Drive.',
      keywords: ['نسخ احتياطي', 'نسخة احتياطية', 'استعادة', 'درايف', 'backup'],
    ),
    AppRouteEntry(
      key: 'owner_portal',
      routePath: '/owner-portal',
      titleAr: 'بوابة وتطبيق المدير السحابي',
      sectionNumber: 7,
      sectionTitleAr: 'الإدارة والإعدادات والأمان',
      descriptionAr: 'ربط تطبيق المدير على الهاتف عبر QR Code والمزامنة السحابية.',
      keywords: ['تطبيق المدير', 'بوابة المدير', 'سحابي', 'باركود الربط', 'owner_portal'],
    ),
    AppRouteEntry(
      key: 'audit_logs',
      routePath: '/audit-logs',
      titleAr: 'سجل العمليات والرقابة',
      sectionNumber: 7,
      sectionTitleAr: 'الإدارة والإعدادات والأمان',
      descriptionAr: 'سجل الرقابة وتعديلات الفواتير وكلمات المرور (audit_log).',
      keywords: ['رقابة', 'سجل العمليات', 'تدقيق', 'audit'],
    ),
  ];

  /// البحث عن مسار عبر المفتاح أو المسار المباشر أو الأسماء الشائعة
  static AppRouteEntry? resolve(String rawKeyOrPath) {
    final clean = rawKeyOrPath.trim().toLowerCase();
    if (clean.isEmpty) return null;

    // أسماء قديمة للتوافق التام
    final aliasMap = <String, String>{
      'reports': 'erp_reports',
      'debts': 'supplier_debts',
      'legacy': 'supplier_legacy',
      'opening_balances': 'supplier_legacy',
      'capital': 'capital_reconciliation',
      'returns': 'sales_returns',
      'purchase_returns': 'supplier_returns',
      'ai': 'ai_scanner',
      'scanner': 'ai_scanner',
      'whatsapp': 'messaging',
    };
    final effectiveKey = aliasMap[clean] ?? clean;

    for (final entry in entries) {
      if (entry.key == effectiveKey || entry.routePath.toLowerCase() == effectiveKey) {
        return entry;
      }
    }
    return null;
  }

  /// مطابقة استعلام طبيعي بالعربية أو الإنجليزية لاقتراح الشاشات المطابقة
  static List<AppRouteEntry> searchByNaturalQuery(String query, {int maxResults = 3}) {
    final q = query
        .toLowerCase()
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي')
        .trim();
    if (q.isEmpty) return const [];

    final scored = <({AppRouteEntry entry, int score})>[];
    for (final entry in entries) {
      int score = 0;
      for (final kw in entry.keywords) {
        final nkw = kw.toLowerCase().replaceAll('أ', 'ا').replaceAll('إ', 'ا').replaceAll('آ', 'ا').replaceAll('ة', 'ه').replaceAll('ى', 'ي');
        if (q.contains(nkw)) {
          score += nkw.length >= 6 ? 10 : 5;
        }
      }
      final nTitle = entry.titleAr.toLowerCase().replaceAll('أ', 'ا').replaceAll('إ', 'ا').replaceAll('آ', 'ا').replaceAll('ة', 'ه').replaceAll('ى', 'ي');
      if (q.contains(nTitle)) score += 15;
      if (score > 0) {
        scored.add((entry: entry, score: score));
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(maxResults).map((s) => s.entry).toList();
  }

  /// بناء خريطة نصية مدمجة ومنظمة للأقسام الـ 7 لحقنها في System Prompt للمستشار الصيدلي
  static String buildPromptMap() {
    final buf = StringBuffer();
    buf.writeln('خريطة أقسام وشاشات نظام PharmaOS الـ 7 (استخدم المفاتيح الحرفية داخل [ACTION:NAVIGATE|screen=<key>|title=فتح <اسم الشاشة> ↗]):');
    for (int sec = 1; sec <= 7; sec++) {
      final secEntries = entries.where((e) => e.sectionNumber == sec).toList();
      if (secEntries.isEmpty) continue;
      buf.writeln('القسم $sec — ${secEntries.first.sectionTitleAr}:');
      for (final e in secEntries) {
        buf.writeln('  • key=${e.key} | الشاشة: ${e.titleAr} | الوظيفة: ${e.descriptionAr}');
      }
    }
    return buf.toString();
  }
}
