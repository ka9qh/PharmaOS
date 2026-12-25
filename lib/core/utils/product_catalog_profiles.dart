// دليل وتوصيفات أصناف التجميل والعناية والأطفال والحفاضات للسوق اليمني - PharmaOS
// يفصل هذه الأصناف تماماً عن الأدوية التقليدية ويضبط قواعد تعبئتها وبيعها بدقة محاسبية:
// - medicineType = 5 : وحدة واحدة فقط (حليب أطفال، بيسكي/ريري، رضاعات، مشهيات ومغذيات، مراهم/فازلين، شامبوهات، عطور مغلفة)
// - medicineType = 6 : باكت/كيس + حبة مفردة بدون شريط (حفاضات، باكت فرش أسنان/مناديل يباع بالباكت أو بالحبة)
// - medicineType = 7 : عطور تعبئة بالزجاجة أو بالملي (مل)

import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import '../database/app_database.dart';
import '../di/service_locator.dart';

class CosmeticProductProfile {
  final String key;
  final String labelAr;
  final IconData icon;
  final int defaultMedicineType; // 5 (علبة/عبوة فقط) | 6 (باكت + حبة) | 7 (زجاجة + مل)
  final bool allowToggleLooseSale; // هل يمكن تفعيل البيع بالتجزئة (حبة / مل)؟
  final String unitLabelAr; // الاسم الافتراضي للوحدة الصغرى: علبة / عبوة / حبة / رضاعة / مل / قطعة
  final String packLabelAr; // الاسم للوحدة الأكبر عند التجزئة: باكت / كيس / زجاجة
  final int defaultQtyPerPack; // مثل 44 حفاضة بالباكت أو 100 مل بالزجاجة
  final String sizeFieldLabelAr; // مثل: المقاس / الحجم بالملي / الوزن والمرحلة
  final List<String> sizePresets;
  final String packingRuleHintAr;
  final String? careUsageHintAr; // إرشادات عناية دقيقة غير دوائية (أو null إذا لا يحتاج وصفة)
  final bool isCustom;

  const CosmeticProductProfile({
    required this.key,
    required this.labelAr,
    required this.icon,
    required this.defaultMedicineType,
    required this.allowToggleLooseSale,
    required this.unitLabelAr,
    required this.packLabelAr,
    required this.defaultQtyPerPack,
    required this.sizeFieldLabelAr,
    required this.sizePresets,
    required this.packingRuleHintAr,
    this.careUsageHintAr,
    this.isCustom = false,
  });

  CosmeticProductProfile copyWith({
    String? labelAr,
    int? defaultMedicineType,
    bool? allowToggleLooseSale,
    String? unitLabelAr,
    String? packLabelAr,
    int? defaultQtyPerPack,
    String? sizeFieldLabelAr,
    List<String>? sizePresets,
    String? packingRuleHintAr,
    String? careUsageHintAr,
    bool? isCustom,
  }) {
    return CosmeticProductProfile(
      key: key,
      labelAr: labelAr ?? this.labelAr,
      icon: icon,
      defaultMedicineType: defaultMedicineType ?? this.defaultMedicineType,
      allowToggleLooseSale: allowToggleLooseSale ?? this.allowToggleLooseSale,
      unitLabelAr: unitLabelAr ?? this.unitLabelAr,
      packLabelAr: packLabelAr ?? this.packLabelAr,
      defaultQtyPerPack: defaultQtyPerPack ?? this.defaultQtyPerPack,
      sizeFieldLabelAr: sizeFieldLabelAr ?? this.sizeFieldLabelAr,
      sizePresets: sizePresets ?? this.sizePresets,
      packingRuleHintAr: packingRuleHintAr ?? this.packingRuleHintAr,
      careUsageHintAr: careUsageHintAr ?? this.careUsageHintAr,
      isCustom: isCustom ?? this.isCustom,
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'labelAr': labelAr,
        'defaultMedicineType': defaultMedicineType,
        'allowToggleLooseSale': allowToggleLooseSale,
        'unitLabelAr': unitLabelAr,
        'packLabelAr': packLabelAr,
        'defaultQtyPerPack': defaultQtyPerPack,
        'sizeFieldLabelAr': sizeFieldLabelAr,
        'sizePresets': sizePresets,
        'packingRuleHintAr': packingRuleHintAr,
        'careUsageHintAr': careUsageHintAr,
        'isCustom': isCustom,
      };

  factory CosmeticProductProfile.fromJson(Map<String, dynamic> j) {
    return CosmeticProductProfile(
      key: j['key']?.toString() ?? 'custom_${DateTime.now().millisecondsSinceEpoch}',
      labelAr: j['labelAr']?.toString() ?? 'صنف مخصص',
      icon: Icons.category_rounded,
      defaultMedicineType: (j['defaultMedicineType'] as num?)?.toInt() ?? 5,
      allowToggleLooseSale: j['allowToggleLooseSale'] == true,
      unitLabelAr: j['unitLabelAr']?.toString() ?? 'علبة',
      packLabelAr: j['packLabelAr']?.toString() ?? 'باكت',
      defaultQtyPerPack: (j['defaultQtyPerPack'] as num?)?.toInt() ?? 1,
      sizeFieldLabelAr: j['sizeFieldLabelAr']?.toString() ?? 'المرحلة / الوزن / المقاس',
      sizePresets: (j['sizePresets'] as List? ?? []).map((e) => e.toString()).toList(),
      packingRuleHintAr: j['packingRuleHintAr']?.toString() ?? 'صنف مخصص في قسم التجميل والعناية والأطفال.',
      careUsageHintAr: j['careUsageHintAr']?.toString(),
      isCustom: j['isCustom'] != false,
    );
  }
}

class ProductCatalogProfiles {
  ProductCatalogProfiles._();

  /// هل الصنف ضمن قسم مستحضرات التجميل والأطفال والحفاضات (غير دوائي)؟
  static bool isCosmeticType(int medicineType) => medicineType >= 5 && medicineType <= 7;

  static const List<CosmeticProductProfile> cosmeticProfiles = [
    CosmeticProductProfile(
      key: 'diapers',
      labelAr: 'حفاضات أطفال وكبار',
      icon: Icons.baby_changing_station_rounded,
      defaultMedicineType: 6,
      allowToggleLooseSale: true,
      unitLabelAr: 'حبة',
      packLabelAr: 'باكت',
      defaultQtyPerPack: 44,
      sizeFieldLabelAr: 'المقاس (مثال: مقاس 3 / مقاس 4 / XXL)',
      sizePresets: ['مقاس 1 (حديثي الولادة)', 'مقاس 2', 'مقاس 3', 'مقاس 4', 'مقاس 5', 'مقاس 6', 'كبار L', 'كبار XL'],
      packingRuleHintAr: 'تُباع الحفاضات بالباكت/الكيس الكامل أو بالحبة المفردة بدقة (مثلاً: الباكت = 44 حبة، بدون شرائط).',
    ),
    CosmeticProductProfile(
      key: 'baby_milk',
      labelAr: 'حليب أطفال',
      icon: Icons.child_care_rounded,
      defaultMedicineType: 5,
      allowToggleLooseSale: false,
      unitLabelAr: 'علبة',
      packLabelAr: 'علبة',
      defaultQtyPerPack: 1,
      sizeFieldLabelAr: 'المرحلة والوزن (مثال: مرحلة 1 - 400 جم)',
      sizePresets: ['مرحلة 1 - 400 جم', 'مرحلة 2 - 400 جم', 'مرحلة 3 - 400 جم', 'مرحلة 1 - 900 جم', 'مرحلة 2 - 900 جم', 'مرحلة 3 - 900 جم'],
      packingRuleHintAr: 'يُباع حليب الأطفال بالعلبة الكاملة فقط (ممنوع التجزئة لوحدات فرعية) مع دعم الكرتون للتوريد.',
    ),
    CosmeticProductProfile(
      key: 'baby_food',
      labelAr: 'أغذية أطفال (بيسكي / ريري / سيريلاك)',
      icon: Icons.rice_bowl_rounded,
      defaultMedicineType: 5,
      allowToggleLooseSale: false,
      unitLabelAr: 'علبة',
      packLabelAr: 'علبة',
      defaultQtyPerPack: 1,
      sizeFieldLabelAr: 'الوزن والنكهة (مثال: 250 جم قمح)',
      sizePresets: ['125 جم', '200 جم', '250 جم', '400 جم', 'قمح وعسل', 'أرز وحليب', 'فواكه'],
      packingRuleHintAr: 'تُباع أغذية الأطفال (البيسكي والريري والسيريلاك) بالعلبة/الباكت الكامل فقط بدون تجزئة.',
    ),
    CosmeticProductProfile(
      key: 'feeding_bottles',
      labelAr: 'رضاعات ومستلزمات أطفال',
      icon: Icons.local_drink_rounded,
      defaultMedicineType: 5,
      allowToggleLooseSale: false,
      unitLabelAr: 'قطعة',
      packLabelAr: 'قطعة',
      defaultQtyPerPack: 1,
      sizeFieldLabelAr: 'السعة بالملي / المقاس',
      sizePresets: ['60 مل', '120 مل', '150 مل', '240 مل', '260 مل', '300 مل', 'زجاج', 'بلاستيك صحي'],
      packingRuleHintAr: 'تُباع الرضاعات واللهايات بالقطعة الواحدة فقط (بدون وحدات متعددة أو شرائط).',
    ),
    CosmeticProductProfile(
      key: 'appetizers_nutrition',
      labelAr: 'مشهيات ومغذيات ومكملات',
      icon: Icons.health_and_safety_rounded,
      defaultMedicineType: 5,
      allowToggleLooseSale: false,
      unitLabelAr: 'علبة',
      packLabelAr: 'علبة',
      defaultQtyPerPack: 1,
      sizeFieldLabelAr: 'الحجم / السعة (مثال: 120 مل / 200 مل)',
      sizePresets: ['100 مل', '120 مل', '150 مل', '200 مل', '250 مل', '30 كبسولة', '60 كبسولة'],
      packingRuleHintAr: 'تُباع علب المشهيات والمغذيات والمكملات بالعلبة/الزجاجة الكاملة فقط بدون تجزئة.',
    ),
    CosmeticProductProfile(
      key: 'creams_vaseline',
      labelAr: 'مراهم وكريمات وفازلين',
      icon: Icons.spa_rounded,
      defaultMedicineType: 5,
      allowToggleLooseSale: false,
      unitLabelAr: 'علبة',
      packLabelAr: 'علبة',
      defaultQtyPerPack: 1,
      sizeFieldLabelAr: 'الحجم / الوزن (مل أو جم)',
      sizePresets: ['25 جم', '50 جم', '100 مل', '150 مل', '200 مل', '250 مل', '400 مل'],
      packingRuleHintAr: 'تُباع المراهم والكريمات والفازلين بالعلبة/الأنبوب الكامل فقط (الكمية = عدد العلب).',
    ),
    CosmeticProductProfile(
      key: 'shampoo_wash',
      labelAr: 'شامبوهات وغسولات وصابون',
      icon: Icons.clean_hands_rounded,
      defaultMedicineType: 5,
      allowToggleLooseSale: false,
      unitLabelAr: 'عبوة',
      packLabelAr: 'عبوة',
      defaultQtyPerPack: 1,
      sizeFieldLabelAr: 'الحجم بالملي / الوزن',
      sizePresets: ['100 مل', '200 مل', '300 مل', '400 مل', '500 مل', '700 مل', '1000 مل', 'صابون 100 جم'],
      packingRuleHintAr: 'تُباع الشامبوهات والغسولات والصابون بالعبوة/القطعة الكاملة فقط مع دعم الكرتون للتوريد.',
    ),
    CosmeticProductProfile(
      key: 'oral_care',
      labelAr: 'فرشاة أسنان ومعجون أسنان',
      icon: Icons.brush_rounded,
      defaultMedicineType: 5,
      allowToggleLooseSale: true,
      unitLabelAr: 'قطعة',
      packLabelAr: 'باكت',
      defaultQtyPerPack: 12,
      sizeFieldLabelAr: 'النوع / الحجم (مثال: ناعمة / 75 مل / 120 مل)',
      sizePresets: ['50 مل', '75 مل', '100 مل', '120 مل', 'فرشاة ناعمة', 'فرشاة متوسطة', 'فرشاة أطفال'],
      packingRuleHintAr: 'المعجون يُباع بالعلبة فقط، وباكت الفرش يمكن تفعيل بيعه بالباكت (مثلاً 12 قطعة) أو بالحبة.',
    ),
    CosmeticProductProfile(
      key: 'perfumes',
      labelAr: 'عطورات ومزيلات عرق (بالملي)',
      icon: Icons.auto_awesome_rounded,
      defaultMedicineType: 5,
      allowToggleLooseSale: true,
      unitLabelAr: 'زجاجة',
      packLabelAr: 'زجاجة',
      defaultQtyPerPack: 100,
      sizeFieldLabelAr: 'حجم العطر بالملي (ml)',
      sizePresets: ['15 مل', '30 مل', '50 مل', '75 مل', '100 مل', '150 مل', '200 مل', '250 مل'],
      packingRuleHintAr: 'العطور المغلفة تُباع بالزجاجة مع تحديد حجمها بالملي (مل)، ويمكن تفعيل خيار «البيع بالملي» لعطور التعبئة.',
    ),
    CosmeticProductProfile(
      key: 'cosmetics_skincare',
      labelAr: 'مستحضرات تجميل وعناية بالبشرة',
      icon: Icons.face_retouching_natural_rounded,
      defaultMedicineType: 5,
      allowToggleLooseSale: false,
      unitLabelAr: 'عبوة',
      packLabelAr: 'عبوة',
      defaultQtyPerPack: 1,
      sizeFieldLabelAr: 'الحجم / الدرجة (مل / جم)',
      sizePresets: ['30 مل', '50 مل', '100 مل', '150 مل', '200 مل', 'SPF 50+', 'درجة فاتحة', 'درجة متوسطة'],
      packingRuleHintAr: 'تُباع مستحضرات التجميل وواقيات الشمس والغسولات بالعبوة/القطعة الكاملة فقط.',
      careUsageHintAr: 'للاستخدام الخارجي فقط؛ يُحفظ بعيداً عن الحرارة وأشعة الشمس المباشرة.',
    ),
  ];

  /// إرشادات عناية دقيقة ومختصرة لكل فئة غير دوائية (أو null للفئات التي لا تحتاج وصفة إطلاقاً مثل الحفاضات والرضاعات)
  static String? accurateCareHintForProfile(String profileKey) {
    switch (profileKey) {
      case 'baby_milk':
        return 'يُحضّر بماء نقي مغلي ومبرّد وفق جدول المكاييل المطبوع على العبوة وحسب عمر الرضيع. تُحفظ العبوة مغلقة في مكان جاف وتُستهلك خلال 3–4 أسابيع من الفتح.';
      case 'baby_food':
        return 'يُحضّر طازجاً لكل وجبة بماء أو حليب دافئ حسب العمر الموضح على العبوة، ولا يُحتفظ ببقايا الوجبة للوجبة التالية.';
      case 'appetizers_nutrition':
        return 'مكمّل غذائي/مشهّي: يُلتزم بالكمية الموضحة على العبوة أو توجيه الصيدلي، ويُحفظ بعيداً عن متناول الأطفال.';
      case 'creams_vaseline':
        return 'للاستخدام الخارجي الموضعي فقط على بشرة نظيفة وجافة مع تجنب ملامسة العينين.';
      case 'shampoo_wash':
        return 'للاستخدام الخارجي فقط؛ يُشطف جيداً بالماء ويُتجنب دخوله للعينين.';
      case 'oral_care':
        return 'للعناية اليومية بالأسنان واللثة مرتين يومياً؛ يُحفظ بعيداً عن بلع الأطفال دون 6 سنوات.';
      case 'perfumes':
        return 'للاستخدام الخارجي فقط؛ قابل للاشتعال — يُحفظ بعيداً عن الحرارة المباشرة والعينين.';
      case 'cosmetics_skincare':
        return 'للاستخدام الخارجي فقط؛ يُختبر على جزء صغير من البشرة الحساسة ويُحفظ في درجة حرارة الغرفة.';
      case 'diapers':
      case 'feeding_bottles':
        return null; // لا يتطلب وصفة أو إرشادات طبية
      default:
        return null;
    }
  }

  static const String _customProfilesKey = 'custom_cosmetic_profiles_v1';
  static const String _customSizePresetsKey = 'custom_cosmetic_size_presets_v1';

  /// جلب كافة أنواع أصناف التجميل/الأطفال (الأساسية الـ 10 + المخصصة التي أضافها/عدّلها الصيدلي)
  static Future<List<CosmeticProductProfile>> loadAllProfiles() async {
    final customProfiles = <CosmeticProductProfile>[];
    final customPresetsMap = <String, List<String>>{};
    try {
      if (sl.isRegistered<AppDatabase>()) {
        final db = sl<AppDatabase>();
        final profRows = await db.customSelect(
          'SELECT value FROM settings WHERE key = ? LIMIT 1;',
          variables: [Variable.withString(_customProfilesKey)],
        ).get();
        if (profRows.isNotEmpty) {
          final raw = profRows.first.read<String>('value');
          final decoded = jsonDecode(raw) as List;
          for (final item in decoded) {
            if (item is Map) {
              customProfiles.add(CosmeticProductProfile.fromJson(Map<String, dynamic>.from(item)));
            }
          }
        }

        final presetRows = await db.customSelect(
          'SELECT value FROM settings WHERE key = ? LIMIT 1;',
          variables: [Variable.withString(_customSizePresetsKey)],
        ).get();
        if (presetRows.isNotEmpty) {
          final raw = presetRows.first.read<String>('value');
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          decoded.forEach((k, v) {
            if (v is List) {
              customPresetsMap[k] = v.map((e) => e.toString()).where((s) => s.trim().isNotEmpty).toList();
            }
          });
        }
      }
    } catch (_) {}

    final merged = <CosmeticProductProfile>[];
    for (final base in cosmeticProfiles) {
      final overridePresets = customPresetsMap[base.key];
      merged.add(
        overridePresets != null ? base.copyWith(sizePresets: overridePresets) : base,
      );
    }
    for (final c in customProfiles) {
      final overridePresets = customPresetsMap[c.key];
      final existingIdx = merged.indexWhere((m) => m.key == c.key);
      final resolved = overridePresets != null ? c.copyWith(sizePresets: overridePresets) : c;
      if (existingIdx >= 0) {
        merged[existingIdx] = resolved;
      } else {
        merged.add(resolved);
      }
    }
    return merged;
  }

  /// حفظ قائمة المراحل/الأوزان/المقاسات المخصصة لفئة محددة
  static Future<void> savePresetsForProfile(String profileKey, List<String> presets) async {
    if (!sl.isRegistered<AppDatabase>()) return;
    final db = sl<AppDatabase>();
    final map = <String, List<String>>{};
    try {
      final rows = await db.customSelect(
        'SELECT value FROM settings WHERE key = ? LIMIT 1;',
        variables: [Variable.withString(_customSizePresetsKey)],
      ).get();
      if (rows.isNotEmpty) {
        final decoded = jsonDecode(rows.first.read<String>('value')) as Map<String, dynamic>;
        decoded.forEach((k, v) {
          if (v is List) map[k] = v.map((e) => e.toString()).toList();
        });
      }
    } catch (_) {}
    map[profileKey] = presets.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    await db.customStatement(
      'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      [_customSizePresetsKey, jsonEncode(map)],
    );
  }

  /// إضافة أو تعديل نوع صنف تجميلي/أطفال مخصص وحفظه دائماً
  static Future<void> upsertCustomProfile(CosmeticProductProfile profile) async {
    if (!sl.isRegistered<AppDatabase>()) return;
    final db = sl<AppDatabase>();
    final list = <CosmeticProductProfile>[];
    try {
      final rows = await db.customSelect(
        'SELECT value FROM settings WHERE key = ? LIMIT 1;',
        variables: [Variable.withString(_customProfilesKey)],
      ).get();
      if (rows.isNotEmpty) {
        final decoded = jsonDecode(rows.first.read<String>('value')) as List;
        for (final item in decoded) {
          if (item is Map) list.add(CosmeticProductProfile.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    } catch (_) {}
    final idx = list.indexWhere((p) => p.key == profile.key);
    if (idx >= 0) {
      list[idx] = profile;
    } else {
      list.add(profile);
    }
    await db.customStatement(
      'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      [_customProfilesKey, jsonEncode(list.map((e) => e.toJson()).toList())],
    );
  }

  /// حذف نوع صنف مخصص
  static Future<void> deleteCustomProfile(String key) async {
    if (!sl.isRegistered<AppDatabase>()) return;
    final db = sl<AppDatabase>();
    final list = <CosmeticProductProfile>[];
    try {
      final rows = await db.customSelect(
        'SELECT value FROM settings WHERE key = ? LIMIT 1;',
        variables: [Variable.withString(_customProfilesKey)],
      ).get();
      if (rows.isNotEmpty) {
        final decoded = jsonDecode(rows.first.read<String>('value')) as List;
        for (final item in decoded) {
          if (item is Map) {
            final p = CosmeticProductProfile.fromJson(Map<String, dynamic>.from(item));
            if (p.key != key) list.add(p);
          }
        }
      }
    } catch (_) {}
    await db.customStatement(
      'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      [_customProfilesKey, jsonEncode(list.map((e) => e.toJson()).toList())],
    );
  }

  static CosmeticProductProfile findByKeyOrLabel(String? value, {List<CosmeticProductProfile>? pool}) {
    final source = (pool != null && pool.isNotEmpty) ? pool : cosmeticProfiles;
    if (value == null || value.trim().isEmpty) return source.first;
    final clean = value.trim().toLowerCase();
    for (final p in source) {
      if (p.key.toLowerCase() == clean || p.labelAr.toLowerCase() == clean || clean.contains(p.key.toLowerCase())) {
        return p;
      }
    }
    return source.last;
  }

  // ==================== أشكال وتعبئات الأدوية القياسية والمخصصة (شامل اختصار الفوارات / الظروف) ====================

  static const String _customMedicineFormsKey = 'custom_medicine_forms_v1';

  static const List<MedicineFormPreset> builtInMedicineForms = [
    MedicineFormPreset(
      key: 'tablets',
      labelAr: 'حبوب وأقراص وكبسولات',
      medicineType: 1,
      unitLabelAr: 'حبة',
      packLabelAr: 'باكت',
      defaultQtyPerPack: 2,
      defaultQtyPerStrip: 10,
      qtyPresets: [1, 2, 3, 5, 10],
      hintAr: 'باكت ← شرائط ← حبات (يدعم البيع بالباكت أو الشريط أو الحبة).',
    ),
    MedicineFormPreset(
      key: 'sachets_effervescent',
      labelAr: 'فوارات / ظروف (Sachets)',
      medicineType: 8,
      unitLabelAr: 'ظرف',
      packLabelAr: 'علبة',
      defaultQtyPerPack: 10,
      defaultQtyPerStrip: 1,
      qtyPresets: [6, 10, 12, 20, 24],
      hintAr: 'علبة = X ظرف (مثلاً 6 أو 10 أو 12 ظرف) — يُباع بالعلبة الكاملة أو بالظرف المفرد بدون شرائط.',
    ),
    MedicineFormPreset(
      key: 'syrup_bottles',
      labelAr: 'شراب / معلق / علب وزجاج',
      medicineType: 3,
      unitLabelAr: 'علبة',
      packLabelAr: 'علبة',
      defaultQtyPerPack: 1,
      defaultQtyPerStrip: 1,
      qtyPresets: [1, 12, 24],
      hintAr: 'يُباع بالزجاجة/العلبة الكاملة مع دعم الكرتون للتوريد.',
    ),
    MedicineFormPreset(
      key: 'injections',
      labelAr: 'إبر وحقن وأمبولات',
      medicineType: 2,
      unitLabelAr: 'حبة (إبرة)',
      packLabelAr: 'باكت',
      defaultQtyPerPack: 5,
      defaultQtyPerStrip: 1,
      qtyPresets: [3, 5, 6, 10, 50],
      hintAr: 'باكت = X إبرة/أمبول — يُباع بالباكت أو بالإبرة المفردة.',
    ),
    MedicineFormPreset(
      key: 'syringes',
      labelAr: 'فراشات وشرنجات ومستلزمات',
      medicineType: 4,
      unitLabelAr: 'حبة',
      packLabelAr: 'كرتون',
      defaultQtyPerPack: 1,
      defaultQtyPerStrip: 1,
      qtyPresets: [50, 100],
      hintAr: 'كرتون = X حبة/قطعة — يُباع بالحبة أو الكرتون.',
    ),
    MedicineFormPreset(
      key: 'ointments_other',
      labelAr: 'مراهم وكريمات وقطرات وأخرى',
      medicineType: 0,
      unitLabelAr: 'علبة',
      packLabelAr: 'علبة',
      defaultQtyPerPack: 1,
      defaultQtyPerStrip: 1,
      qtyPresets: [1],
      hintAr: 'وحدة مفردة مرنة (علبة / أنبوب / قطرة / بخاخ).',
    ),
  ];

  static Future<List<MedicineFormPreset>> loadAllMedicineForms() async {
    final result = List<MedicineFormPreset>.from(builtInMedicineForms);
    try {
      if (sl.isRegistered<AppDatabase>()) {
        final db = sl<AppDatabase>();
        final rows = await db.customSelect(
          'SELECT value FROM settings WHERE key = ? LIMIT 1;',
          variables: [Variable.withString(_customMedicineFormsKey)],
        ).get();
        if (rows.isNotEmpty) {
          final decoded = jsonDecode(rows.first.read<String>('value')) as List;
          for (final item in decoded) {
            if (item is Map) {
              final form = MedicineFormPreset.fromJson(Map<String, dynamic>.from(item));
              final idx = result.indexWhere((f) => f.key == form.key);
              if (idx >= 0) {
                result[idx] = form;
              } else {
                result.add(form);
              }
            }
          }
        }
      }
    } catch (_) {}
    return result;
  }

  static Future<void> upsertCustomMedicineForm(MedicineFormPreset form) async {
    if (!sl.isRegistered<AppDatabase>()) return;
    final db = sl<AppDatabase>();
    final list = <MedicineFormPreset>[];
    try {
      final rows = await db.customSelect(
        'SELECT value FROM settings WHERE key = ? LIMIT 1;',
        variables: [Variable.withString(_customMedicineFormsKey)],
      ).get();
      if (rows.isNotEmpty) {
        final decoded = jsonDecode(rows.first.read<String>('value')) as List;
        for (final item in decoded) {
          if (item is Map) list.add(MedicineFormPreset.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    } catch (_) {}
    final idx = list.indexWhere((f) => f.key == form.key);
    if (idx >= 0) {
      list[idx] = form;
    } else {
      list.add(form);
    }
    await db.customStatement(
      'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      [_customMedicineFormsKey, jsonEncode(list.map((e) => e.toJson()).toList())],
    );
  }

  static Future<void> deleteCustomMedicineForm(String key) async {
    if (!sl.isRegistered<AppDatabase>()) return;
    final db = sl<AppDatabase>();
    final list = <MedicineFormPreset>[];
    try {
      final rows = await db.customSelect(
        'SELECT value FROM settings WHERE key = ? LIMIT 1;',
        variables: [Variable.withString(_customMedicineFormsKey)],
      ).get();
      if (rows.isNotEmpty) {
        final decoded = jsonDecode(rows.first.read<String>('value')) as List;
        for (final item in decoded) {
          if (item is Map) {
            final f = MedicineFormPreset.fromJson(Map<String, dynamic>.from(item));
            if (f.key != key) list.add(f);
          }
        }
      }
    } catch (_) {}
    await db.customStatement(
      'INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;',
      [_customMedicineFormsKey, jsonEncode(list.map((e) => e.toJson()).toList())],
    );
  }
}

class MedicineFormPreset {
  final String key;
  final String labelAr;
  final int medicineType; // 1=حبوب، 8=فوارات/ظروف، 3=شراب/علب، 2=إبر، 4=شرنجات، 0=مراهم/أخرى
  final String unitLabelAr;
  final String packLabelAr;
  final int defaultQtyPerPack;
  final int defaultQtyPerStrip;
  final List<int> qtyPresets;
  final String hintAr;
  final bool isCustom;

  const MedicineFormPreset({
    required this.key,
    required this.labelAr,
    required this.medicineType,
    required this.unitLabelAr,
    required this.packLabelAr,
    required this.defaultQtyPerPack,
    required this.defaultQtyPerStrip,
    this.qtyPresets = const [10],
    required this.hintAr,
    this.isCustom = false,
  });

  Map<String, dynamic> toJson() => {
        'key': key,
        'labelAr': labelAr,
        'medicineType': medicineType,
        'unitLabelAr': unitLabelAr,
        'packLabelAr': packLabelAr,
        'defaultQtyPerPack': defaultQtyPerPack,
        'defaultQtyPerStrip': defaultQtyPerStrip,
        'qtyPresets': qtyPresets,
        'hintAr': hintAr,
        'isCustom': isCustom,
      };

  factory MedicineFormPreset.fromJson(Map<String, dynamic> j) {
    return MedicineFormPreset(
      key: j['key']?.toString() ?? 'med_form_${DateTime.now().millisecondsSinceEpoch}',
      labelAr: j['labelAr']?.toString() ?? 'شكل مخصص',
      medicineType: (j['medicineType'] as num?)?.toInt() ?? 8,
      unitLabelAr: j['unitLabelAr']?.toString() ?? 'ظرف',
      packLabelAr: j['packLabelAr']?.toString() ?? 'علبة',
      defaultQtyPerPack: (j['defaultQtyPerPack'] as num?)?.toInt() ?? 10,
      defaultQtyPerStrip: (j['defaultQtyPerStrip'] as num?)?.toInt() ?? 1,
      qtyPresets: (j['qtyPresets'] as List? ?? [10]).map((e) => (e as num).toInt()).toList(),
      hintAr: j['hintAr']?.toString() ?? 'شكل وتعبئة دوائية مخصصة.',
      isCustom: j['isCustom'] != false,
    );
  }
}
