// زر وواجهة «شرح القسم» التفاعلية لكل أقسام نظام PharmaOS
// تعرض بشكل منظم: ما هو القسم، متى يُستخدم، بماذا يرتبط في النظام، والفائدة العملية منه
import 'package:flutter/material.dart';

enum SectionHelpKey {
  dashboard,
  pos,
  invoices,
  purchases,
  purchaseForm,
  returns,
  supplierReturns,
  suppliers,
  activeSuppliers,
  supplierProfile,
  pharmacyDebts,
  vendorPayments,
  customers,
  customerDetails,
  legacyBalances,
  capitalReconciliation,
  exchangeRates,
  medicines,
  inventory,
  stocktake,
  inventoryReconciliation,
  stockAlerts,
  expenses,
  dailyClosing,
  erpReports,
  erpModules,
  aiScanner,
  messaging,
  backup,
  settings,
  users,
  permissions,
}

class SectionHelpInfo {
  final String title;
  final String subtitle;
  final String whatIsIt;
  final List<String> whenToUse;
  final List<String> connectedTo;
  final List<String> benefitsAndTips;
  final IconData icon;
  final Color color;

  const SectionHelpInfo({
    required this.title,
    required this.subtitle,
    required this.whatIsIt,
    required this.whenToUse,
    required this.connectedTo,
    required this.benefitsAndTips,
    required this.icon,
    required this.color,
  });
}

class SectionHelpRegistry {
  static const Map<SectionHelpKey, SectionHelpInfo> items = {
    SectionHelpKey.dashboard: SectionHelpInfo(
      title: 'لوحة التحكم الرئيسية',
      subtitle: 'مركز القيادة والمتابعة اليومية للصيدلية',
      whatIsIt:
          'الشاشة الرئيسية التي تجمع ملخص المبيعات والأرباح ورصيد درج الصيدلية والمصاريف وضمار المحل والوصول السريع إلى جميع الأقسام الـ 7 المنظمة.',
      whenToUse: [
        'في بداية اليوم لمراجعة رصيد الدرج والمبيعات والتنبيهات العاجلة (الأدوية المنتهية أو القريبة من الانتهاء).',
        'أثناء اليوم للانتقال السريع لأي قسم أو للتحدث مع الوكيل والمستشار الصيدلي الذكي (Gemini 4 Hydrogen).',
      ],
      connectedTo: [
        'نقطة البيع والوردية الحالية (تحديث لحظي)',
        'المخزون وتنبيهات الصلاحية',
        'الصندوق والمصاريف',
        'ضمار المحل ورأس المال',
        'تطبيق المدير على الهاتف',
      ],
      benefitsAndTips: [
        'الأرقام تتحدث تلقائياً ولحظياً بعد كل فاتورة أو سند صرف دون الحاجة لإغلاق النظام.',
        'يمكنك الضغط على أيقونة «شرح القسم» (?) في أي شاشة أخرى لمعرفة وظيفتها الكاملة.',
      ],
      icon: Icons.dashboard_rounded,
      color: Color(0xFF0F766E),
    ),
    SectionHelpKey.pos: SectionHelpInfo(
      title: 'نقطة البيع السريعة (POS)',
      subtitle: 'البيع الفوري بالباركود أو البحث السريع من أول حرف',
      whatIsIt:
          'واجهة الكاشير اليومية لبيع الأدوية ومواد التجميل والحفاضات بالباكت أو الشريط أو الحبة، نقداً أو بالمحفظة أو آجل على حساب عميل.',
      whenToUse: [
        'عند كل عملية بيع لعميل في الصيدلية (نقدي، آجل، أو محفظة إلكترونية).',
        'عند البحث السريع عن بدائل دواء غير متوفر أو فحص الأسعار والكميات.',
      ],
      connectedTo: [
        'المخزون (خصم فوري تلقائي وفق FEFO الأقرب انتهاءً)',
        'درج الصيدلية ومبيعات الوردية الحالية',
        'الفواتير الشاملة (تبويب المبيعات)',
        'حساب العميل الموحّد (عند البيع الآجل)',
        'الأرباح والتقارير المالية وتطبيق المدير',
      ],
      benefitsAndTips: [
        'اختصارات سريعة: F2 للبحث المباشر، Enter للإضافة السريعة، F9 لإتمام وطباعة الفاتورة.',
        'يدعم الخصم بنسبة مئوية (%) أو مبلغ ثابت بدقة محاسبية كاملة.',
      ],
      icon: Icons.point_of_sale_rounded,
      color: Color(0xFF059669),
    ),
    SectionHelpKey.invoices: SectionHelpInfo(
      title: 'قسم الفواتير الشامل (شامل الفواتير القديمة)',
      subtitle: 'الأرشيف الحي لجميع فواتير النظام وسندات التسديد',
      whatIsIt:
          'مركز واحد يضم كافة فواتير المبيعات، المشتريات، المرتجعات، المصاريف، بالإضافة إلى تبويب «الفواتير القديمة» الذي يعرض كل الفواتير السابقة وسندات تسديدها لحظياً.',
      whenToUse: [
        'لمراجعة أي فاتورة سابقة بالبحث بالاسم أو الرقم أو التاريخ أو اسم الدواء.',
        'لمراجعة الفواتير القديمة وتسديد دفعة عنها مباشرةً مع تسجيل سند صرف/قبض رسمي مرتبط بحساب المورد أو العميل.',
        'لتعديل فاتورة (للمدير فقط مع توثيق تلقائي في سجل الرقابة) أو طباعتها.',
      ],
      connectedTo: [
        'الحساب الموحّد للمورد والعميل',
        'الديون القديمة والجديدة (تخصم التسديدات فوراً)',
        'الصندوق والمخزون',
        'الأرشفة الإلكترونية لصور الفواتير',
      ],
      benefitsAndTips: [
        'أي تسديد يُسجَّل من تبويب «الفواتير القديمة» ينشئ سند صرف/قبض حقيقي ويخصم فوراً من الرصيد الموحّد للمورد أو العميل في كل الأقسام.',
      ],
      icon: Icons.receipt_long_rounded,
      color: Color(0xFF2563EB),
    ),
    SectionHelpKey.purchases: SectionHelpInfo(
      title: 'فواتير المشتريات والتوريد',
      subtitle: 'إدارة فواتير الشراء من الشركات والموردين',
      whatIsIt:
          'سجل كافة فواتير شراء الأدوية والمستلزمات من الشركات والموردين مع متابعة المدفوع والمتبقي وصور الفواتير المرفقة.',
      whenToUse: [
        'عند استلام بضاعة جديدة من مورد أو شركة أدوية (إدخال يدوي سريع أو بالذكاء الاصطناعي من صورة الفاتورة).',
        'لمتابعة فواتير الشراء الآجلة وما تبقى منها.',
      ],
      connectedTo: [
        'المخزون (إضافة الدفعات وتواريخ الصلاحية فوراً)',
        'الحساب الموحّد للمورد وديون الموردين',
        'الصندوق (عند الدفع النقدي وقت الشراء)',
        'الفواتير الشاملة والتقارير المالية',
      ],
      benefitsAndTips: [
        'يمكنك رفع صورة الفاتورة ليقرأها الذكاء الاصطناعي (Gemini 4 Hydrogen) ويستخرج الأصناف والبونص والصلاحيات تلقائياً.',
      ],
      icon: Icons.shopping_cart_rounded,
      color: Color(0xFF0284C7),
    ),
    SectionHelpKey.purchaseForm: SectionHelpInfo(
      title: 'إنشاء فاتورة شراء جديدة',
      subtitle: 'إدخال سريع من أول حرف وتسعير تلقائي بالنسبة',
      whatIsIt:
          'شاشة إدخال بضاعة مشتراة من مورد مع دعم البحث الفوري في كامل دليل الـ 33,558 دواء من أول حرف، والبونص المجاني، والتسعير التلقائي بنسبة الربح، ورفع صورة الفاتورة للذكاء الاصطناعي.',
      whenToUse: [
        'فور وصول فاتورة شراء من شركة أو وكيل لإدخال أصنافها للمخزون وتقييدها على حساب المورد.',
      ],
      connectedTo: [
        'دليل الأدوية الشامل (33,558+ صنف)',
        'المخزون (دفعات جديدة بصلاحيتها)',
        'الحساب الموحّد للمورد (إضافة الفاتورة والمدفوع الفوري)',
        'الصندوق النقدي (في حال دفع مبلغ نقدي الآن)',
      ],
      benefitsAndTips: [
        'اكتب أول حرف فقط من اسم الدواء (عربي أو إنجليزي أو تركيبة أو باركود) ليظهر فوراً.',
        'إذا كان الشراء بالآجل اترك «المبلغ المدفوع الآن» صفراً ليُقيد كاملاً على حساب المورد.',
      ],
      icon: Icons.add_shopping_cart_rounded,
      color: Color(0xFF0F766E),
    ),
    SectionHelpKey.returns: SectionHelpInfo(
      title: 'مرتجعات المبيعات (العملاء)',
      subtitle: 'إرجاع أصناف مباعة وإعادتها للمخزون',
      whatIsIt:
          'شاشة تسجيل مرتجع عميل عن فاتورة بيع سابقة وإعادة الكمية للمخزون مع تسوية المبلغ نقداً أو خصمه من دين العميل.',
      whenToUse: [
        'عندما يعيد عميل دواءً تم بيعه له سابقاً وترغب برد المبلغ أو تخفيض دينه.',
      ],
      connectedTo: [
        'المخزون (تُعاد الكمية تلقائياً)',
        'الصندوق والوردية الحالية (عند الرد النقدي)',
        'الحساب الموحّد للعميل (عند خصمها من البيع الآجل)',
        'الفواتير الشاملة وتقرير الأرباح',
      ],
      benefitsAndTips: [
        'يمنع النظام إرجاع كمية أكبر من المباعة أصلاً، ويخصم ربح المرتجع من صافي الربح بدقة.',
      ],
      icon: Icons.assignment_return_rounded,
      color: Color(0xFFEA580C),
    ),
    SectionHelpKey.supplierReturns: SectionHelpInfo(
      title: 'مرتجعات الموردين والشركات',
      subtitle: 'إرجاع الأصناف المنتهية أو التالفة وخصمها أو استبدالها',
      whatIsIt:
          'وحدة متكاملة لإرجاع دفعات محددة للمورد مع 3 خيارات تسوية: خصم المبلغ من دين المورد، أو استبدالها بدفعة جديدة من نفس الصنف، أو استبدالها بصنف آخر مختلف.',
      whenToUse: [
        'عند وجود أدوية قريبة الانتهاء أو منتهية الصلاحية أو غير مطابقة تريد إرجاعها للوكيل أو استبدالها.',
      ],
      connectedTo: [
        'المخزون (خصم الدفعة المرتجعة وإضافة الدفعة البديلة إن وُجدت)',
        'الحساب الموحّد للمورد وديون الصيدلية (تخفيض الدين تلقائياً)',
        'الفواتير الشاملة وتقارير الصلاحية',
      ],
      benefitsAndTips: [
        'عند الاستبدال بصنف آخر، يحسب النظام الفارق المالي تلقائياً ويعدّل رصيد المورد بدقة دون أي خطأ.',
      ],
      icon: Icons.keyboard_return_rounded,
      color: Color(0xFF7C3AED),
    ),
    SectionHelpKey.suppliers: SectionHelpInfo(
      title: 'دليل الموردين والشركات (الحسابات الموحّدة)',
      subtitle: 'إدارة جميع الموردين والوصول لحساب كل مورد',
      whatIsIt:
          'الدليل الكامل لشركات الأدوية والوكلاء والموردين، ومنه تفتح «الحساب الموحّد» لأي مورد لمعرفة رصيده الحقيقي وكل فواتيره وديونه.',
      whenToUse: [
        'لإضافة مورد جديد أو البحث عن شركة وفتح حسابها الموحّد لإدارة كل معاملاتها من مكان واحد.',
      ],
      connectedTo: [
        'الحساب الموحّد للمورد',
        'فواتير المشتريات ومرتجعات الموردين',
        'الديون القديمة والجديدة وسندات التسديد',
      ],
      benefitsAndTips: [
        'اضغط على أي مورد لفتح «الحساب الموحّد» حيث تجد: الديون القديمة + الفواتير الجديدة - المرتجعات - التسديدات في كشف واحد.',
      ],
      icon: Icons.local_shipping_rounded,
      color: Color(0xFF0F766E),
    ),
    SectionHelpKey.activeSuppliers: SectionHelpInfo(
      title: 'الموردون المتعامل معهم حالياً',
      subtitle: 'قائمتك المفضلة من الشركات التي تتعامل معها يومياً',
      whatIsIt:
          'قائمة مختصرة وسريعة تضم فقط الشركات والوكلاء الذين تتعامل معهم فعلياً بدلاً من البحث في كامل الدليل العام.',
      whenToUse: [
        'للوصول السريع لمورديك الدائمين ومعرفة رصيد كل مورد منهم فوراً.',
      ],
      connectedTo: [
        'الحساب الموحّد للمورد',
        'شاشة المشتريات (تظهر هذه القائمة أولاً عند اختيار المورد)',
        'ديون الصيدلية للموردين',
      ],
      benefitsAndTips: [
        'أضف مورديك الدائمين هنا لتسريع إدخال فواتير الشراء اليومية.',
      ],
      icon: Icons.handshake_rounded,
      color: Color(0xFF0D9488),
    ),
    SectionHelpKey.supplierProfile: SectionHelpInfo(
      title: 'الحساب الموحّد للمورد (كل شيء في مكان واحد)',
      subtitle: 'الديون القديمة + المشتريات الجديدة - المرتجعات - التسديدات',
      whatIsIt:
          'الشاشة المركزية الشاملة للمورد الواحد؛ تعرض رصيده الحقيقي الصافي (بكل عملة وبالمعادل الأساسي) وكشف حسابه التراكمي الكامل مع أزرار مباشرة لعمل فاتورة شراء، أو دين قديم، أو مرتجع، أو تسديد دفعة.',
      whenToUse: [
        'عندما يزورك مندوب المورد أو عند مراجعة كشف حسابه أو تسديد دفعة أو عمل فاتورة شراء أو مرتجع له.',
      ],
      connectedTo: [
        'الديون القديمة وكشوفات الحساب (legacy_balances)',
        'فواتير المشتريات الجديدة والمدفوع الفوري',
        'مرتجعات الموردين وسندات الصرف',
        'الصندوق النقدي وديون الصيدلية والتقارير المالية',
      ],
      benefitsAndTips: [
        'المعادلة الموحدة هنا هي مصدر الحقيقة الواحد: صافي المستحق = (الديون القديمة + المشتريات الجديدة) - (المرتجعات + السداد الفوري + سندات الصرف).',
        'أي عملية تجريها من الأزرار الأربعة هنا تنعكس فوراً في كل النظام.',
      ],
      icon: Icons.account_balance_wallet_rounded,
      color: Color(0xFF6D28D9),
    ),
    SectionHelpKey.pharmacyDebts: SectionHelpInfo(
      title: 'كشف ديون الصيدلية والمراجعة والتسديد السريع',
      subtitle: 'مراجعة كافة الديون المستحقة على الصيدلية وتدقيقها وتسديدها',
      whatIsIt:
          'شاشة متكاملة تعرض جميع الديون المستحقة على الصيدلية للموردين (شاملة الديون القديمة + الفواتير الجديدة - المرتجعات - المسدّد بدقة 100%)، بالإضافة لتبويب الالتزامات العامة (إيجار، كهرباء...).',
      whenToUse: [
        'عند مراجعة كم عليك للموردين وتدقيق تفصيل كل مورد (قديم + جديد - مسدد) وتسديد دفعة فوراً من نفس الشاشة.',
      ],
      connectedTo: [
        'الحساب الموحّد للمورد (نفس الرصيد الحقيقي 100%)',
        'الفواتير القديمة وفواتير المشتريات الجديدة',
        'مرتجعات الموردين وسندات الصرف',
        'الصندوق النقدي ومطابقة ضمار المحل',
      ],
      benefitsAndTips: [
        'اضغط «مراجعة التفصيل والتسديد» داخل أي بطاقة مورد لعرض تفاصيل ديونه القديمة والجديدة وسندات تسديده مباشرةً دون مغادرة الشاشة.',
      ],
      icon: Icons.account_balance_rounded,
      color: Color(0xFFDC2626),
    ),
    SectionHelpKey.vendorPayments: SectionHelpInfo(
      title: 'فواتير الموردين غير المسددة وسندات السداد',
      subtitle: 'متابعة الفواتير الآجلة وسدادها دفعةً بدفعة',
      whatIsIt:
          'تعرض فواتير المشتريات التي لم تُسدَّد بالكامل بعد مع زر سداد مباشر لكل فاتورة وزر الانتقال للحساب الموحّد للمورد.',
      whenToUse: [
        'عندما تريد تسديد فاتورة مشتريات محددة بعينها وربط سند الصرف برقم تلك الفاتورة.',
      ],
      connectedTo: [
        'فواتير المشتريات (يرتفع المدفوع فيها تلقائياً)',
        'الحساب الموحّد للمورد وديون الصيدلية (دون أي تكرار أو ازدواجية)',
        'الصندوق النقدي والقيود المحاسبية',
      ],
      benefitsAndTips: [
        'كل دفعة هنا تُربط برقم الفاتورة (`purchase_id`) فلا يحدث أي تكرار أو خطأ في الرصيد الموحّد.',
      ],
      icon: Icons.payments_rounded,
      color: Color(0xFF059669),
    ),
    SectionHelpKey.customers: SectionHelpInfo(
      title: 'دليل العملاء والحسابات الآجلة',
      subtitle: 'إدارة عملاء الصيدلية ومتابعة ديونهم وتحصيلها',
      whatIsIt:
          'قائمة عملاء الصيدلية مع رصيد كل عميل وفتح «الحساب الموحّد للعميل» لمتابعة مبيعاته الآجلة وديونه القديمة وسندات قبضه.',
      whenToUse: [
        'لإضافة عميل جديد أو مراجعة حساب عميل آجل وتحصيل دفعة منه أو تذكيره عبر واتساب.',
      ],
      connectedTo: [
        'نقطة البيع (البيع الآجل)',
        'الحساب الموحّد للعميل والديون القديمة',
        'مركز الرسائل والتذكير عبر واتساب',
      ],
      benefitsAndTips: [
        'اضغط على أي عميل لفتح حسابه الموحّد ومراجعة كل فواتيره وسندات قبضه.',
      ],
      icon: Icons.people_rounded,
      color: Color(0xFF2563EB),
    ),
    SectionHelpKey.customerDetails: SectionHelpInfo(
      title: 'الحساب الموحّد للعميل',
      subtitle: 'الديون القديمة + المبيعات الآجلة - المرتجعات - التحصيل',
      whatIsIt:
          'صفحة موحّدة لكل ما يخص العميل: ديونه القديمة وفواتيره الآجلة ومرتجعاته وسندات القبض المحصّلة منه مع زر تحصيل دفعة وتذكير واتساب.',
      whenToUse: [
        'عندما يأتي عميل لسداد جزء من حسابه أو طلب كشف حساب تفصيلي.',
      ],
      connectedTo: [
        'الديون القديمة والمبيعات الآجلة',
        'الصندوق النقدي (عند قبض الدفعة)',
        'مركز الرسائل وواتساب',
      ],
      benefitsAndTips: [
        'سند القبض يضيف المبلغ فوراً للصندوق ويخصمه من رصيد العميل في كل الشاشات.',
      ],
      icon: Icons.person_search_rounded,
      color: Color(0xFF1D4ED8),
    ),
    SectionHelpKey.legacyBalances: SectionHelpInfo(
      title: 'الديون القديمة وكشوفات الحساب ومراجعتها وتسديدها',
      subtitle: 'تسجيل ومراجعة وتسديد الديون السابقة قبل تشغيل النظام (مربوطة بالجديد)',
      whatIsIt:
          'شاشة متكاملة لإدخال ومراجعة وتسديد الديون والفواتير القديمة للعملاء والموردين (يدوياً أو بقراءة صورة كشف الحساب بالذكاء الاصطناعي)، مع دمجها تلقائياً مع الفواتير الجديدة والمرتجعات وسندات التسديد.',
      whenToUse: [
        'في بداية تشغيل النظام لتسجيل الديون السابقة على الصيدلية أو لها عند العملاء بدون إدخال أصناف.',
        'لمراجعة تفصيل ديون أي مورد أو عميل (قديم + جديد - مرتجع - مسدد) وتسديد دفعة مباشرة.',
      ],
      connectedTo: [
        'الفواتير الشاملة (تبويب الفواتير القديمة)',
        'الحساب الموحّد للمورد والعميل وكشف ديون الصيدلية',
        'مطابقة الجرد وضمار المحل (رأس المال)',
        'الصندوق النقدي (فقط عند التسديد الفعلي؛ تسجيل الدين القديم لا يمس الصندوق ولا المخزون)',
      ],
      benefitsAndTips: [
        'قاعدة محاسبية صارمة: إدخال دين قديم لا يزيد المخزون ولا يغيّر رصيد الصندوق، بينما «تسديد دفعة» يخصم من الصندوق ومن الدين فوراً ويوثّق بسند رسمي.',
        'افتح قسم «المراجعة التفصيلية» داخل أي بطاقة لتدقيق كل حركة قديمة وجديدة وسند تسديد بسرعة.',
      ],
      icon: Icons.history_edu_rounded,
      color: Color(0xFF0F766E),
    ),
    SectionHelpKey.capitalReconciliation: SectionHelpInfo(
      title: 'مطابقة الجرد والمديونية (ضمار المحل / رأس المال)',
      subtitle: 'حساب صافي رأس مال الصيدلية الحقيقي بمعزل عن الصندوق',
      whatIsIt:
          'تحسب تلقائياً صافي ضمار المحل = (إجمالي الجرد المعتمد + ديون العملاء لنا + النقدية الافتتاحية) - (ديون الموردين علينا + أرصدة العملاء الدائنة)، وترحّل الفارق إلى حقوق الملكية.',
      whenToUse: [
        'بعد إتمام الجرد الافتتاحي أو السنوي وتسجيل الديون القديمة لمعرفة رأس المال الحقيقي للصيدلية.',
      ],
      connectedTo: [
        'الجرد الافتتاحي والسنوي',
        'الديون القديمة للموردين والعملاء',
        'لوحة التحكم (بطاقة ضمار المحل) والمركز المالي',
      ],
      benefitsAndTips: [
        'ضمار المحل منفصل تماماً عن رصيد الصندوق النقدي حتى لا تتداخل الأرباح اليومية مع رأس المال.',
      ],
      icon: Icons.account_balance_rounded,
      color: Color(0xFF4338CA),
    ),
    SectionHelpKey.exchangeRates: SectionHelpInfo(
      title: 'أسعار الصرف وتعدد العملات',
      subtitle: 'إدارة الريال القديم والجديد والسعودي والدولار',
      whatIsIt:
          'شاشة ضبط أسعار الصرف المعتمدة لتحويل الفواتير والديون المسجلة بالريال السعودي أو الدولار أو الريال الجديد إلى العملة الأساسية بدقة.',
      whenToUse: [
        'عند تغير سعر الصرف أو قبل تسجيل فواتير وديون بعملات أجنبية.',
      ],
      connectedTo: [
        'الديون القديمة والحساب الموحّد للمورد/العميل',
        'الاستيراد الذكي للفواتير بالذكاء الاصطناعي',
        'تقارير فوارق صرف العملة والمركز المالي',
      ],
      benefitsAndTips: [
        'احرص على تحديث السعر دورياً لتحصل على تقييم دقيق لمديونية الموردين بكل عملة.',
      ],
      icon: Icons.currency_exchange_rounded,
      color: Color(0xFF0284C7),
    ),
    SectionHelpKey.medicines: SectionHelpInfo(
      title: 'دليل الأدوية والتجميل والتعبئة الشامل',
      subtitle: 'أكثر من 33,558 دواء ومستحضر تجميل وحفاضات وأغذية أطفال',
      whatIsIt:
          'الدليل العام لجميع الأصناف بتفاصيلها: الأسماء العربية والإنجليزية والعلمية، الباركود، التعبئة (كرتون/باكت/شريط/حبة أو علبة/ملي للتجميل)، والأسعار.',
      whenToUse: [
        'لإضافة دواء أو صنف تجميل/حفاضات/حليب أطفال جديد، أو تعديل أسعار وتعبئة وباركود صنف موجود.',
      ],
      connectedTo: [
        'البحث الفوري من أول حرف في نقطة البيع والمشتريات والجرد',
        'المخزون والدفعات والباركود',
        'بدائل الأدوية الذكية والوصفات',
      ],
      benefitsAndTips: [
        'للمستحضرات غير الدوائية (حفاضات، حليب أطفال، عطورات، كريمات) اختر تبويب «قسم التجميل والأطفال» لضبط وحدات بيعها بدقة.',
      ],
      icon: Icons.medication_rounded,
      color: Color(0xFF0F766E),
    ),
    SectionHelpKey.inventory: SectionHelpInfo(
      title: 'المخزون المتوفر والدفعات وتواريخ الصلاحية',
      subtitle: 'عرض الكميات الفعلية بالباكت والشريط والحبة وإدارة الدفعات',
      whatIsIt:
          'يعرض كل الأصناف المتوفرة فعلياً في الصيدلية مع تفاصيل الدفعات وتواريخ الانتهاء، ويوفر شاشة الإتلاف الدقيق وتعديل الباركود والتسوية المخزنية.',
      whenToUse: [
        'لمعرفة الرصيد الفعلي المتوفر من أي صنف وتواريخ صلاحيته، أو لإتلاف كمية تالفة/منتهية.',
      ],
      connectedTo: [
        'نقطة البيع (خصم FEFO)',
        'المشتريات والجرد ومرتجعات الموردين',
        'تنبيهات الصلاحية والنواقص',
      ],
      benefitsAndTips: [
        'الأصناف المنتهية أو القريبة من الانتهاء تُميَّز بوضوح ويمكن إرجاعها للمورد مباشرةً.',
      ],
      icon: Icons.inventory_2_rounded,
      color: Color(0xFF0D9488),
    ),
    SectionHelpKey.stocktake: SectionHelpInfo(
      title: 'الجرد السريع (الجرد الافتتاحي والجرد السنوي)',
      subtitle: 'جرد فائق السرعة مع تعدد تواريخ الصلاحية وحسبة الأسعار التلقائية',
      whatIsIt:
          'وحدة مستقلة للجرد الافتتاحي أو السنوي تدعم الإدخال السريع بالباركود أو البحث، وتعدد تواريخ الصلاحية لنفس الصنف، وحساب تكلفة وبيع الباكت والشريط والحبة تلقائياً مع حفظ تلقائي للمسودة.',
      whenToUse: [
        'عند افتتاح الصيدلية لأول مرة (جرد افتتاحي) أو في نهاية العام (جرد سنوي).',
      ],
      connectedTo: [
        'المخزون (تحديث الدفعات والكميات عند الاعتماد)',
        'مطابقة ضمار المحل (إرسال إجمالي قيمة الجرد بالتكلفة تلقائياً)',
        'تقارير الجرد السنوي (منفصلة عن التسوية المخزنية)',
      ],
      benefitsAndTips: [
        'المسودة تُحفظ تلقائياً مع كل صنف حتى لو انطفأ الجهاز، ويمكنك تعديل أي صنف جردته أو تكراره بتاريخ صلاحية آخر.',
      ],
      icon: Icons.fact_check_rounded,
      color: Color(0xFF059669),
    ),
    SectionHelpKey.inventoryReconciliation: SectionHelpInfo(
      title: 'التسوية المخزنية (مستقلة عن الجرد السنوي)',
      subtitle: 'تصحيح فوارق العجز والزيادة اليومية في المخزون',
      whatIsIt:
          'شاشة مستقلة لمعالجة الفوارق السريعة بين الرصيد الدفتري والفعلي (عجز أو زيادة) مع توثيق السبب.',
      whenToUse: [
        'أثناء العمل اليومي عند اكتشاف فرق في عدد شرائط أو علب صنف معين دون فتح جلسة جرد سنوي كاملة.',
      ],
      connectedTo: [
        'المخزون والدفعات',
        'تقارير التسويات المخزنية وسجل الرقابة',
      ],
      benefitsAndTips: [
        'مفصولة تماماً عن «الجرد الافتتاحي/السنوي» للحفاظ على نقاء تقارير الجرد.',
      ],
      icon: Icons.tune_rounded,
      color: Color(0xFF7C3AED),
    ),
    SectionHelpKey.stockAlerts: SectionHelpInfo(
      title: 'تنبيهات الصلاحية والنواقص والارتجاع السريع',
      subtitle: 'مراقبة الأدوية المنتهية والمقربة والنواقص',
      whatIsIt:
          'تجمع في مكان واحد: الأصناف المنتهية الصلاحية، المقربة للانتهاء، والأصناف التي وصلت لحد إعادة الطلب، مع زر إرجاع فوري للمورد.',
      whenToUse: [
        'أسبوعياً لمتابعة الصلاحيات القريبة وإرجاعها أو استبدالها قبل انتهائها وخسارة قيمتها.',
      ],
      connectedTo: [
        'المخزون والدفعات',
        'مرتجعات الموردين (إرجاع واستبدال بضغطة زر)',
        'لوحة التحكم وتطبيق المدير',
      ],
      benefitsAndTips: [
        'استخدم زر «إرجاع للمورد» بجانب أي دفعة قريبة الانتهاء لتجنب الخسارة.',
      ],
      icon: Icons.notifications_active_rounded,
      color: Color(0xFFDC2626),
    ),
    SectionHelpKey.expenses: SectionHelpInfo(
      title: 'الصندوق ومصاريف الصيدلية',
      subtitle: 'تسجيل المصروفات التشغيلية ومتابعة النقدية',
      whatIsIt:
          'شاشة لتسجيل كافة مصاريف الصيدلية (إيجار، كهرباء، رواتب، نثريات...) وتوثيقها بسند صرف يخصم من الدرج وصافي الأرباح.',
      whenToUse: [
        'فور دفع أي مصروف من درج الصيدلية أو المحفظة.',
      ],
      connectedTo: [
        'رصيد درج الصيدلية والوردية الحالية',
        'قائمة الدخل وصافي الأرباح في لوحة التحكم والتقارير',
        'الفواتير الشاملة (تبويب المصاريف)',
      ],
      benefitsAndTips: [
        'يدعم حارس الخزينة الذكي (Onyx Guard) في حال تجاوز المصروف للرصيد المتوفر بالدرج.',
      ],
      icon: Icons.account_balance_wallet_outlined,
      color: Color(0xFFB45309),
    ),
    SectionHelpKey.dailyClosing: SectionHelpInfo(
      title: 'تقفيل الوردية وإغلاق اليومية (Z-Report)',
      subtitle: 'مطابقة نقد الدرج الفعلي وتصفير الدرج للتوريد',
      whatIsIt:
          'تقرير إغلاق اليومية والوردية الذي يطابق النقد الفعلي بالدرج مع المبيعات والمرتجعات والمصاريف، ويوفر ميزة «تصفير الدرج (توريد للخزنة)» للمدير.',
      whenToUse: [
        'في نهاية الوردية أو نهاية اليوم عند تسليم الكاشير أو توريد النقدية للخزنة.',
      ],
      connectedTo: [
        'نقطة البيع والمصاريف والمدفوعات',
        'لوحة التحكم وتطبيق المدير والنسخ الاحتياطي التلقائي',
      ],
      benefitsAndTips: [
        '«تصفير الدرج» يصفّر النقدية المسحوبة للخزنة دون المساس بإجمالي مبيعات اليوم أو صافي الأرباح.',
      ],
      icon: Icons.lock_clock_rounded,
      color: Color(0xFF0F766E),
    ),
    SectionHelpKey.erpReports: SectionHelpInfo(
      title: 'مركز التقارير المالية والمخزنية الشامل',
      subtitle: 'كشوفات الحساب، أعمار الديون، الميزانية، الأرباح، والراكد',
      whatIsIt:
          'مركز تقارير احترافي بمعيار أنظمة ERP يشمل: كشف الحساب التفصيلي، أعمار الديون، قائمة الدخل والأرباح والخسائر، المركز المالي (شامل ضمار المحل والأصول)، الرصيد المخزني، الأصناف الراكدة، البونص، مع تصدير PDF وExcel.',
      whenToUse: [
        'لمراجعة الأداء المالي والمحاسبي أو طباعة كشف حساب رسمي أو تسديد دفعة مباشرةً من داخل كشف الحساب.',
      ],
      connectedTo: [
        'كافة أقسام النظام (مصدر الحقيقة الواحد بدون تكرار)',
        'الطباعة A4 و80mm وتصدير PDF/Excel',
      ],
      benefitsAndTips: [
        'يمكنك تسديد دفعة أو فتح صورة الفاتورة الأصلية أو إرسال تذكير واتساب مباشرةً من داخل كشف الحساب.',
      ],
      icon: Icons.analytics_rounded,
      color: Color(0xFF1D4ED8),
    ),
    SectionHelpKey.erpModules: SectionHelpInfo(
      title: 'المستودعات والأصول الثابتة والشيكات وعروض الأسعار',
      subtitle: 'وحدات ERP المتقدمة لإدارة المخازن والتحويلات والأصول',
      whatIsIt:
          'تضم 4 وحدات مترابطة: التحويل بين المستودعات (الصيدلية الرئيسية / المخزن الخلفي)، الأصول الثابتة (تُحسب تلقائياً في المركز المالي)، متابعة الشيكات، وعروض الأسعار القابلة للتحويل لفاتورة.',
      whenToUse: [
        'لنقل كميات بين المخزن والصيدلية، أو تسجيل أثاث وأجهزة الصيدلية كأصول ثابتة، أو إصدار عرض سعر لجهة.',
      ],
      connectedTo: [
        'المخزون والدفعات',
        'المركز المالي في مركز التقارير',
        'نقطة البيع والفواتير',
      ],
      benefitsAndTips: [
        'قيمة الأصول الثابتة تنعكس تلقائياً في تقرير المركز المالي.',
      ],
      icon: Icons.warehouse_rounded,
      color: Color(0xFF0F766E),
    ),
    SectionHelpKey.aiScanner: SectionHelpInfo(
      title: 'الاستيراد الذكي بالذكاء الاصطناعي والأرشفة الإلكترونية',
      subtitle: 'قراءة الفواتير وكشوفات الحساب (حتى بخط اليد) بـ Gemini 4 Hydrogen',
      whatIsIt:
          'يرفع صور فواتير المشتريات أو كشوفات حساب الموردين، فيحللها الذكاء الاصطناعي ويستخرج كل الجداول والأصناف والأسعار والمبلغ بالكلمات والأرقام، مع أرشفة الصورة الأصلية داخل نفس الفاتورة.',
      whenToUse: [
        'لتوفير وقت الإدخال اليدوي عند استلام فاتورة مشتريات طويلة أو كشف حساب مورد قديم.',
      ],
      connectedTo: [
        'فواتير المشتريات والمخزون (مع التسعير التلقائي بالنسبة)',
        'الديون القديمة والحساب الموحّد للمورد',
        'الأرشفة الإلكترونية (تبويب الأرشيف للرجوع لأي صورة فاتورة لاحقاً)',
      ],
      benefitsAndTips: [
        'يمكنك تدوير الصورة 90° وإعادة القراءة، أو تعديل أي خلية في الجدول قبل الاعتماد، ولن يُحفظ شيء إلا بموافقتك.',
      ],
      icon: Icons.auto_awesome_rounded,
      color: Color(0xFF0F766E),
    ),
    SectionHelpKey.messaging: SectionHelpInfo(
      title: 'مركز الرسائل والتذكير الذكي (واتساب / SMS)',
      subtitle: 'التواصل مع العملاء والموردين وتذكير التحصيل التلقائي',
      whatIsIt:
          'يعرض كافة العملاء والموردين وأرصدتهم مع إرسال تذكيرات فورية عبر واتساب أو الرسائل النصية ووكيل تحصيل ذكي يقترح صيغة الرسالة.',
      whenToUse: [
        'لمتابعة تحصيل الديون المتأخرة أو التواصل السريع مع الموردين والعملاء.',
      ],
      connectedTo: [
        'العملاء والموردين والديون المتأخرة',
        'سجل الرسائل المرسلة وتطبيق المدير',
      ],
      benefitsAndTips: [
        'يُنسّق النظام الأرقام اليمنية تلقائياً (967+) ويحفظ سجل كل تذكير تم إرساله.',
      ],
      icon: Icons.chat_rounded,
      color: Color(0xFF16A34A),
    ),
    SectionHelpKey.backup: SectionHelpInfo(
      title: 'النسخ الاحتياطي الذكي والاستعادة',
      subtitle: 'نسخ خفيفة جداً (~84 KB) أوفلاين وتليجرام وجوجل درايف',
      whatIsIt:
          'يحفظ نسخة احتياطية شاملة ومضغوطة جداً (مع استبدال النسخة الأوفلاين القديمة تلقائياً منعاً لامتلاء القرص) وإرسالها لبوت التليجرام خلال ثانية واحدة، مع إمكانية الاستعادة الآمنة.',
      whenToUse: [
        'يوميّاً (تلقائياً عند الإغلاق) أو يدوياً قبل أي عملية جرد كبيرة أو صيانة للجهاز.',
      ],
      connectedTo: [
        'كافة جداول قاعدة البيانات (الفواتير، المخزون، الحسابات، الديون)',
        'بوت التليجرام وجوجل درايف ومجلد سطح المكتب',
      ],
      benefitsAndTips: [
        'النسخة الأوفلاين الجديدة تحذف القديمة تلقائياً لتبقى أحدث نسخة سليمة فقط بدون تثقيل على الجهاز.',
      ],
      icon: Icons.backup_rounded,
      color: Color(0xFF0284C7),
    ),
    SectionHelpKey.settings: SectionHelpInfo(
      title: 'إعدادات النظام والربط السحابي وبيانات المدير',
      subtitle: 'بيانات الصيدلية، المزامنة، التحديث التلقائي، وكلمة مرور المدير',
      whatIsIt:
          'لوحة ضبط هوية الصيدلية والطباعة والضريبة والربط السحابي بتطبيق المدير، وفحص التحديثات التلقائية، وتعديل اسم المستخدم وكلمة مرور المدير (للمدير فقط).',
      whenToUse: [
        'عند ضبط بيانات الفواتير المطبوعة، أو ربط تطبيق المدير، أو تغيير كلمة مرور المدير، أو فحص التحديثات.',
      ],
      connectedTo: [
        'جميع الفواتير المطبوعة',
        'تطبيق المدير (QR والمزامنة السحابية)',
        'نظام التحديث التلقائي ومركز الأمان',
      ],
      benefitsAndTips: [
        'تعديل اسم المستخدم وكلمة مرور المدير محمي بكلمة المرور الحالية وموثّق في سجل الرقابة.',
      ],
      icon: Icons.settings_rounded,
      color: Color(0xFF475569),
    ),
    SectionHelpKey.users: SectionHelpInfo(
      title: 'إدارة المستخدمين وكلمات المرور',
      subtitle: 'إضافة الكاشيرات والصيادلة وتغيير كلمات المرور (للمدير فقط)',
      whatIsIt:
          'إدارة حسابات الموظفين وتحديد دور كل موظف (مدير / صيدلي / كاشير) مع صلاحية تغيير كلمة مرور أي مستخدم للمدير فقط.',
      whenToUse: [
        'عند توظيف كاشير أو صيدلي جديد أو إعادة تعيين كلمة مرور موظف.',
      ],
      connectedTo: [
        'شاشة تسجيل الدخول والصلاحيات',
        'سجل الرقابة وتوثيق الفواتير باسم الكاشير',
      ],
      benefitsAndTips: [
        'جميع كلمات المرور محفوظة مشفّرة بالكامل ولا تُخزَّن كنص صريح أبداً.',
      ],
      icon: Icons.manage_accounts_rounded,
      color: Color(0xFF334155),
    ),
    SectionHelpKey.permissions: SectionHelpInfo(
      title: 'مصفوفة الصلاحيات والأمان',
      subtitle: 'تحديد ما يُسمح لكل موظف برؤيته أو تنفيذه',
      whatIsIt:
          'التحكم الدقيق بصلاحيات كل مستخدم (الخصم، المرتجعات، تعديل الأسعار، استعادة النسخ الاحتياطي، التقارير الحساسة).',
      whenToUse: [
        'عند تخصيص صلاحيات كاشير معين لمنع التلاعب بالأسعار أو الفواتير.',
      ],
      connectedTo: [
        'حسابات المستخدمين وجميع الشاشات المحمية بالنظام',
      ],
      benefitsAndTips: [
        'تعديل الفواتير وتغيير كلمات المرور وتصفير الدرج مقفلة تلقائياً على المدير فقط.',
      ],
      icon: Icons.admin_panel_settings_rounded,
      color: Color(0xFF6D28D9),
    ),
  };

  static SectionHelpInfo get(SectionHelpKey key) =>
      items[key] ?? items[SectionHelpKey.dashboard]!;
}

/// زر صغير وأنيق يوضع في AppBar أي قسم لعرض شرح تفاعلي شامل للقسم الحالي
class SectionHelpButton extends StatelessWidget {
  final SectionHelpKey sectionKey;
  final bool compact;

  const SectionHelpButton({
    super.key,
    required this.sectionKey,
    this.compact = false,
  });

  static Future<void> showHelpDialog(
    BuildContext context,
    SectionHelpKey sectionKey,
  ) {
    final info = SectionHelpRegistry.get(sectionKey);
    return showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          titlePadding: EdgeInsets.zero,
          title: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              color: info.color,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: Colors.white.withValues(alpha: 0.2),
                  child: Icon(info.icon, color: Colors.white, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        info.title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        info.subtitle,
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
          ),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _HelpCard(
                    icon: Icons.info_outline_rounded,
                    title: 'ما هو هذا القسم؟',
                    color: info.color,
                    child: Text(
                      info.whatIsIt,
                      style: const TextStyle(fontSize: 13.5, height: 1.55),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _HelpCard(
                    icon: Icons.schedule_rounded,
                    title: 'متى أستخدم هذا القسم؟',
                    color: const Color(0xFF0284C7),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: info.whenToUse
                          .map((line) => Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('• ', style: TextStyle(fontWeight: FontWeight.bold)),
                                    Expanded(child: Text(line, style: const TextStyle(fontSize: 13, height: 1.45))),
                                  ],
                                ),
                              ))
                          .toList(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _HelpCard(
                    icon: Icons.hub_rounded,
                    title: 'بماذا يرتبط تلقائياً في النظام؟',
                    color: const Color(0xFF7C3AED),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: info.connectedTo
                          .map((link) => Chip(
                                visualDensity: VisualDensity.compact,
                                avatar: const Icon(Icons.link_rounded, size: 15, color: Color(0xFF6D28D9)),
                                backgroundColor: const Color(0xFFF5F3FF),
                                side: BorderSide(color: Colors.deepPurple.shade100),
                                label: Text(link, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                              ))
                          .toList(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _HelpCard(
                    icon: Icons.tips_and_updates_rounded,
                    title: 'الفائدة ونصائح مهمة',
                    color: const Color(0xFF059669),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: info.benefitsAndTips
                          .map((tip) => Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.check_circle_rounded, size: 15, color: Color(0xFF059669)),
                                    const SizedBox(width: 6),
                                    Expanded(child: Text(tip, style: const TextStyle(fontSize: 13, height: 1.45))),
                                  ],
                                ),
                              ))
                          .toList(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: info.color),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('فهمت، إغلاق'),
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = SectionHelpRegistry.get(sectionKey);
    if (compact) {
      return IconButton(
        tooltip: 'شرح القسم: ${info.title}',
        icon: Icon(Icons.help_outline_rounded, color: info.color, size: 22),
        onPressed: () => showHelpDialog(context, sectionKey),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: 'شرح تفصيلي لهذا القسم وفائدته وترابطه مع النظام',
        child: ActionChip(
          visualDensity: VisualDensity.compact,
          avatar: Icon(Icons.help_outline_rounded, size: 16, color: info.color),
          backgroundColor: info.color.withValues(alpha: 0.08),
          side: BorderSide(color: info.color.withValues(alpha: 0.25)),
          label: Text(
            'شرح القسم',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: info.color),
          ),
          onPressed: () => showHelpDialog(context, sectionKey),
        ),
      ),
    );
  }
}

class _HelpCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color color;
  final Widget child;

  const _HelpCard({
    required this.icon,
    required this.title,
    required this.color,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(width: 6),
              Text(
                title,
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: color),
              ),
            ],
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }
}
