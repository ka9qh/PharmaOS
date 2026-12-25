class UnitConverter {
  /// تحويل إجمالي الحبات إلى نص منسق بحسب نوع الدواء أو الصنف التجميلي
  static String formatQuantity({
    required int totalPills,
    int? qtyPerCarton,
    int? qtyPerPack,
    int? qtyPerStrip,
    int medicineType = 1,
    String? unitName,
  }) {
    final cleanUnit = (unitName ?? '').trim();
    if (totalPills <= 0) {
      if (medicineType == 3) return '0 علبة';
      if (medicineType == 2) return '0 إبرة';
      if (medicineType == 5) return '0 ${cleanUnit.isNotEmpty ? cleanUnit : 'علبة'}';
      if (medicineType == 6) return '0 حبة';
      if (medicineType == 7) return '0 مل';
      if (medicineType == 8) return '0 ${cleanUnit.isNotEmpty ? cleanUnit : 'ظرف'}';
      return '0 حبة';
    }

    int remaining = totalPills;
    List<String> parts = [];

    final qCarton = (qtyPerCarton != null && qtyPerCarton > 0) ? qtyPerCarton : 1;
    final qPack = (qtyPerPack != null && qtyPerPack > 0) ? qtyPerPack : 1;
    final qStrip = (qtyPerStrip != null && qtyPerStrip > 0) ? qtyPerStrip : 1;

    if (medicineType == 5) {
      // مستحضرات تجميل / حليب / بيسكي / ريري / رضاعات / مراهم / شامبو / عطر مغلف: وحدة مفردة فقط (+ كرتون اختياري)
      final uLabel = cleanUnit.isNotEmpty ? cleanUnit : 'علبة';
      if (qtyPerCarton != null && qtyPerCarton > 1) {
        int cartons = remaining ~/ qCarton;
        if (cartons > 0) {
          parts.add('$cartons كرتون');
          remaining %= qCarton;
        }
      }
      if (remaining > 0 || parts.isEmpty) {
        parts.add('$remaining $uLabel');
      }
    } else if (medicineType == 6) {
      // حفاضات / باكت + حبة مفردة (بدون شرائط): كرتون + باكت + حبة
      final cartonBase = qCarton * qPack;
      if (qtyPerCarton != null && qtyPerCarton > 1 && cartonBase > 0) {
        int cartons = remaining ~/ cartonBase;
        if (cartons > 0) {
          parts.add('$cartons كرتون');
          remaining %= cartonBase;
        }
      }
      if (qtyPerPack != null && qtyPerPack > 1) {
        int packs = remaining ~/ qPack;
        if (packs > 0) {
          parts.add('$packs باكت');
          remaining %= qPack;
        }
      }
      if (remaining > 0 || parts.isEmpty) {
        parts.add('$remaining ${cleanUnit.isNotEmpty ? cleanUnit : 'حبة'}');
      }
    } else if (medicineType == 7) {
      // عطور تعبئة بالملي: زجاجة (N مل) + مل
      if (qtyPerPack != null && qtyPerPack > 1) {
        int bottles = remaining ~/ qPack;
        if (bottles > 0) {
          parts.add('$bottles زجاجة');
          remaining %= qPack;
        }
      }
      if (remaining > 0 || parts.isEmpty) {
        parts.add('$remaining مل');
      }
    } else if (medicineType == 8) {
      // فوارات وظروف (Sachets / Effervescents): كرتون + علبة (X ظرف) + ظرف
      final cartonBase = qCarton * qPack;
      if (qtyPerCarton != null && qtyPerCarton > 1 && cartonBase > 0) {
        int cartons = remaining ~/ cartonBase;
        if (cartons > 0) {
          parts.add('$cartons كرتون');
          remaining %= cartonBase;
        }
      }
      if (qtyPerPack != null && qtyPerPack > 1) {
        int boxes = remaining ~/ qPack;
        if (boxes > 0) {
          parts.add('$boxes علبة');
          remaining %= qPack;
        }
      }
      if (remaining > 0 || parts.isEmpty) {
        parts.add('$remaining ${cleanUnit.isNotEmpty ? cleanUnit : 'ظرف'}');
      }
    } else if (medicineType == 2) {
      // إبر وحقن: كرتون + باكت + حبة (إبرة)
      final cartonBase = qCarton * qPack;
      if (qtyPerCarton != null && qtyPerCarton > 0 && cartonBase > 0) {
        int cartons = remaining ~/ cartonBase;
        if (cartons > 0) {
          parts.add('$cartons كرتون');
          remaining %= cartonBase;
        }
      }
      if (qtyPerPack != null && qtyPerPack > 0) {
        int packs = remaining ~/ qPack;
        if (packs > 0) {
          parts.add('$packs باكت');
          remaining %= qPack;
        }
      }
      if (remaining > 0 || parts.isEmpty) {
        parts.add('$remaining حبة (إبرة)');
      }

    } else if (medicineType == 3) {
      // علب ومعلبات وزجاج ومغذيات: كرتون + علبة
      if (qtyPerCarton != null && qtyPerCarton > 0) {
        int cartons = remaining ~/ qCarton;
        if (cartons > 0) {
          parts.add('$cartons كرتون');
          remaining %= qCarton;
        }
      }
      if (remaining > 0 || parts.isEmpty) {
        parts.add('$remaining علبة');
      }

    } else if (medicineType == 4) {
      // فراشات وشرنجات: كرتون + حبة
      if (qtyPerCarton != null && qtyPerCarton > 0) {
        int cartons = remaining ~/ qCarton;
        if (cartons > 0) {
          parts.add('$cartons كرتون');
          remaining %= qCarton;
        }
      }
      if (remaining > 0 || parts.isEmpty) {
        parts.add('$remaining حبة');
      }

    } else {
      // حبوب وأقراص (1): كرتون + باكت + شريط + حبة
      final packBase = qPack * qStrip;
      final cartonBase = qCarton * packBase;

      if (qtyPerCarton != null && qtyPerCarton > 0 && cartonBase > 0) {
        int cartons = remaining ~/ cartonBase;
        if (cartons > 0) {
          parts.add('$cartons كرتون');
          remaining %= cartonBase;
        }
      }
      if (qtyPerPack != null && qtyPerPack > 0 && packBase > 0) {
        int packs = remaining ~/ packBase;
        if (packs > 0) {
          parts.add('$packs باكت');
          remaining %= packBase;
        }
      }
      if (qtyPerStrip != null && qtyPerStrip > 0) {
        int strips = remaining ~/ qStrip;
        if (strips > 0) {
          parts.add('$strips شريط');
          remaining %= qStrip;
        }
      }
      if (remaining > 0 || parts.isEmpty) {
        parts.add('$remaining حبة');
      }
    }

    return parts.join(' و ');
  }

  /// تحويل الكميات المدخلة إلى إجمالي الحبات (الوحدات الصغرى) بدقة بحسب نوع الدواء
  static int toTotalPills({
    int cartons = 0,
    int packs = 0,
    int strips = 0,
    int pills = 0,
    int? qtyPerCarton,
    int? qtyPerPack,
    int? qtyPerStrip,
    int medicineType = 1,
  }) {
    int total = pills;
    final qCarton = (qtyPerCarton != null && qtyPerCarton > 0) ? qtyPerCarton : 1;
    final qPack = (qtyPerPack != null && qtyPerPack > 0) ? qtyPerPack : 1;
    final qStrip = (qtyPerStrip != null && qtyPerStrip > 0) ? qtyPerStrip : 1;

    if (medicineType == 6 || medicineType == 7 || medicineType == 8) {
      // حفاضات (باكت + حبة) أو عطور تعبئة (زجاجة + مل) أو فوارات/ظروف (علبة + ظرف) — بدون شرائط
      if (qtyPerPack != null && qtyPerPack > 0) {
        total += packs * qPack;
      } else {
        total += packs;
      }
      if (qtyPerCarton != null && qtyPerCarton > 0) {
        total += cartons * qCarton * (qtyPerPack != null && qtyPerPack > 0 ? qPack : 1);
      } else {
        total += cartons;
      }
    } else if (medicineType == 5) {
      // مستحضرات وحدة واحدة فقط (علبة/عبوة/قطعة + كرتون اختياري)
      total += packs;
      if (qtyPerCarton != null && qtyPerCarton > 0) {
        total += cartons * qCarton;
      } else {
        total += cartons;
      }
    } else if (medicineType == 2) {
      // إبر وحقن: كرتون (يحوي بواكت) + باكت (يحوي إبر) + إبر
      if (qtyPerPack != null && qtyPerPack > 0) {
        total += packs * qPack;
      } else {
        total += packs;
      }
      if (qtyPerCarton != null && qtyPerCarton > 0) {
        total += cartons * qCarton * (qtyPerPack != null && qtyPerPack > 0 ? qPack : 1);
      } else {
        total += cartons;
      }

    } else if (medicineType == 3 || medicineType == 4) {
      // علب/شرنجات: كرتون (يحوي علب/حبات) + علبة أو حبة
      // في حال كتب في الباكت أو الحبة
      total += packs;
      if (qtyPerCarton != null && qtyPerCarton > 0) {
        total += cartons * qCarton;
      } else {
        total += cartons;
      }

    } else {
      // حبوب وأقراص (1)
      final packBase = (qtyPerStrip != null && qtyPerStrip > 0) ? (qPack * qStrip) : qPack;
      final cartonBase = (qtyPerCarton != null && qtyPerCarton > 0) ? (qCarton * packBase) : packBase;

      if (qtyPerStrip != null && qtyPerStrip > 0) total += strips * qStrip;
      if (qtyPerPack != null && qtyPerPack > 0) total += packs * packBase;
      if (qtyPerCarton != null && qtyPerCarton > 0) total += cartons * cartonBase;
    }

    return total;
  }

  /// تفكيك إجمالي الوحدات الصغرى إلى (كراتين، بواكت، أشرطة، حبات) بحسب نوع الدواء
  static ({int cartons, int packs, int strips, int pills}) decomposeQuantity({
    required int totalPills,
    int? qtyPerCarton,
    int? qtyPerPack,
    int? qtyPerStrip,
    int medicineType = 1,
  }) {
    if (totalPills <= 0) {
      return (cartons: 0, packs: 0, strips: 0, pills: 0);
    }

    int remaining = totalPills;
    int cartons = 0;
    int packs = 0;
    int strips = 0;

    final qCarton = (qtyPerCarton != null && qtyPerCarton > 0) ? qtyPerCarton : 1;
    final qPack = (qtyPerPack != null && qtyPerPack > 0) ? qtyPerPack : 1;
    final qStrip = (qtyPerStrip != null && qtyPerStrip > 0) ? qtyPerStrip : 1;

    if (medicineType == 6 || medicineType == 7 || medicineType == 8) {
      final cartonBase = qCarton * qPack;
      if (qtyPerCarton != null && qtyPerCarton > 1 && cartonBase > 0) {
        cartons = remaining ~/ cartonBase;
        remaining %= cartonBase;
      }
      if (qtyPerPack != null && qtyPerPack > 1) {
        packs = remaining ~/ qPack;
        remaining %= qPack;
      }
      return (cartons: cartons, packs: packs, strips: 0, pills: remaining);
    } else if (medicineType == 5) {
      if (qtyPerCarton != null && qtyPerCarton > 1) {
        cartons = remaining ~/ qCarton;
        remaining %= qCarton;
      }
      return (cartons: cartons, packs: 0, strips: 0, pills: remaining);
    } else if (medicineType == 2) {
      final cartonBase = qCarton * qPack;
      if (qtyPerCarton != null && qtyPerCarton > 0 && cartonBase > 0) {
        cartons = remaining ~/ cartonBase;
        remaining %= cartonBase;
      }
      if (qtyPerPack != null && qtyPerPack > 0) {
        packs = remaining ~/ qPack;
        remaining %= qPack;
      }
      return (cartons: cartons, packs: packs, strips: 0, pills: remaining);
    } else if (medicineType == 3 || medicineType == 4) {
      if (qtyPerCarton != null && qtyPerCarton > 0) {
        cartons = remaining ~/ qCarton;
        remaining %= qCarton;
      }
      return (cartons: cartons, packs: 0, strips: 0, pills: remaining);
    } else if (medicineType == 1) {
      final packBase = (qtyPerStrip != null && qtyPerStrip > 0) ? (qPack * qStrip) : qPack;
      final cartonBase = (qtyPerCarton != null && qtyPerCarton > 0) ? (qCarton * packBase) : packBase;

      if (qtyPerCarton != null && qtyPerCarton > 0 && cartonBase > 0) {
        cartons = remaining ~/ cartonBase;
        remaining %= cartonBase;
      }
      if (qtyPerPack != null && qtyPerPack > 0 && packBase > 0) {
        packs = remaining ~/ packBase;
        remaining %= packBase;
      }
      if (qtyPerStrip != null && qtyPerStrip > 0) {
        strips = remaining ~/ qStrip;
        remaining %= qStrip;
      }
      return (cartons: cartons, packs: packs, strips: strips, pills: remaining);
    } else {
      return (cartons: 0, packs: 0, strips: 0, pills: remaining);
    }
  }

  /// تنسيق وصف التعبئة بشكل واضح وحقيقي متطابق مع شاشة التعديل
  static String formatPacking({
    int? qtyPerCarton,
    int? qtyPerPack,
    int? qtyPerStrip,
    int medicineType = 1,
    String fallbackUnit = 'حبة',
  }) {
    final qCarton = (qtyPerCarton != null && qtyPerCarton > 0) ? qtyPerCarton : 0;
    final qPack = (qtyPerPack != null && qtyPerPack > 0) ? qtyPerPack : 0;
    final qStrip = (qtyPerStrip != null && qtyPerStrip > 0) ? qtyPerStrip : 0;

    if (medicineType == 5) {
      final u = fallbackUnit.trim().isNotEmpty ? fallbackUnit.trim() : 'علبة';
      return qCarton > 1 ? '$qCarton $u/كرتون • يباع بالـ$u فقط' : 'يباع بالـ$u فقط';
    } else if (medicineType == 6) {
      final parts = <String>[];
      if (qPack > 1) parts.add('$qPack حبة/باكت');
      if (qCarton > 1) parts.add('$qCarton باكت/كرتون');
      return parts.isNotEmpty ? parts.join(' • ') : 'باكت / حبة';
    } else if (medicineType == 7) {
      return qPack > 1 ? 'زجاجة ($qPack مل) • يباع بالزجاجة أو بالملي' : 'مل';
    } else if (medicineType == 8) {
      final u = fallbackUnit.trim().isNotEmpty ? fallbackUnit.trim() : 'ظرف';
      final parts = <String>[];
      if (qPack > 1) parts.add('علبة = $qPack $u');
      if (qCarton > 1) parts.add('$qCarton علبة/كرتون');
      return parts.isNotEmpty ? parts.join(' • ') : 'علبة / $u';
    } else if (medicineType == 1) {
      final parts = <String>[];
      if (qPack > 0) parts.add('$qPack شريط/باكت');
      if (qStrip > 0) parts.add('$qStrip حبة/شريط');
      if (qCarton > 0) parts.add('$qCarton باكت/كرتون');
      return parts.isNotEmpty ? parts.join(' • ') : fallbackUnit;
    } else if (medicineType == 2) {
      final parts = <String>[];
      if (qPack > 0) parts.add('$qPack إبرة/باكت');
      if (qCarton > 0) parts.add('$qCarton باكت/كرتون');
      return parts.isNotEmpty ? parts.join(' • ') : 'حبة (إبرة)';
    } else if (medicineType == 3) {
      return qCarton > 0 ? '$qCarton علبة/كرتون' : 'علبة';
    } else if (medicineType == 4) {
      return qCarton > 0 ? '$qCarton حبة/كرتون' : 'حبة';
    } else {
      return fallbackUnit.trim().isNotEmpty ? fallbackUnit : 'قطعة';
    }
  }

  /// تنسيق الأسعار بدقة دون تقريب عشوائي يخفي الكسور أو يكرر الأصفار
  static String formatPrice(double value) {
    if (!value.isFinite) return '0';
    final rounded = value.roundToDouble();
    if ((value - rounded).abs() < 0.005) {
      return rounded.toStringAsFixed(0);
    }
    final formatted = value.toStringAsFixed(2);
    return formatted.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  /// مصدر الحقيقة الموحد لاحتساب الأسعار المتسقة عبر كل وحدات الدواء
  static NormalizedMedicinePricing resolvePricing({
    required int medicineType,
    required String unit,
    required double purchasePrice,
    required double sellingPrice,
    int? qtyPerCarton,
    int? qtyPerPack,
    int? qtyPerStrip,
    double? cartonPurchasePrice,
    double? cartonSellingPrice,
    double? packPurchasePrice,
    double? packSellingPrice,
    double? stripPurchasePrice,
    double? stripSellingPrice,
  }) {
    final normalizedType = medicineType;

    // نوع 5: مستحضرات تجميل / حليب / بيسكي / ريري / رضاعات / مراهم / شامبو / عطر مغلف (وحدة واحدة فقط + كرتون اختياري)
    if (normalizedType == 5) {
      final effUnit = unit.trim().isNotEmpty ? unit.trim() : 'علبة';
      final qCarton = (qtyPerCarton != null && qtyPerCarton > 1) ? qtyPerCarton : 0;
      final unitSell = sellingPrice > 0
          ? sellingPrice
          : ((cartonSellingPrice != null && cartonSellingPrice > 0 && qCarton > 0)
              ? cartonSellingPrice / qCarton
              : 0.0);
      final unitPurch = purchasePrice > 0
          ? purchasePrice
          : ((cartonPurchasePrice != null && cartonPurchasePrice > 0 && qCarton > 0)
              ? cartonPurchasePrice / qCarton
              : unitSell * 0.8);
      final cartonSell = qCarton > 0
          ? (cartonSellingPrice != null && cartonSellingPrice > 0 ? cartonSellingPrice : unitSell * qCarton)
          : null;
      final cartonPurch = qCarton > 0
          ? (cartonPurchasePrice != null && cartonPurchasePrice > 0 ? cartonPurchasePrice : unitPurch * qCarton)
          : null;

      return NormalizedMedicinePricing(
        medicineType: 5,
        effectiveUnitName: effUnit,
        qtyPerCarton: qCarton,
        qtyPerPack: 1,
        qtyPerStrip: 1,
        unitPurchase: unitPurch,
        unitSell: unitSell,
        stripPurchase: null,
        stripSell: null,
        packPurchase: null,
        packSell: null,
        cartonPurchase: cartonPurch,
        cartonSell: cartonSell,
      );
    }

    // نوع 6 (حفاضات / باكت + حبة بدون شرائط)، نوع 7 (عطور تعبئة: زجاجة + مل)، ونوع 8 (فوارات / ظروف: علبة = X ظرف)
    if (normalizedType == 6 || normalizedType == 7 || normalizedType == 8) {
      final isPerfumeMl = normalizedType == 7;
      final isSachet = normalizedType == 8;
      final qPack = (qtyPerPack != null && qtyPerPack > 0)
          ? qtyPerPack
          : (isPerfumeMl ? 100 : (isSachet ? 10 : 44));
      final qCarton = (qtyPerCarton != null && qtyPerCarton > 1) ? qtyPerCarton : 0;
      final effUnit = isPerfumeMl
          ? 'مل'
          : (isSachet
              ? (unit.trim().isNotEmpty && unit.trim() != 'حبة' ? unit.trim() : 'ظرف')
              : (unit.trim().isNotEmpty ? unit.trim() : 'حبة'));

      final double packSell = (packSellingPrice != null && packSellingPrice > 0)
          ? packSellingPrice
          : (sellingPrice > 0 ? sellingPrice * qPack : 0.0);
      final double packPurch = (packPurchasePrice != null && packPurchasePrice > 0)
          ? packPurchasePrice
          : (purchasePrice > 0
              ? (packSell > 0 && qPack > 1 && purchasePrice < (packSell / qPack) * 1.5
                  ? purchasePrice * qPack
                  : purchasePrice)
              : packSell * 0.8);

      final unitSell = qPack > 0 ? packSell / qPack : packSell;
      final unitPurch = qPack > 0 ? packPurch / qPack : packPurch;
      final cartonSell = qCarton > 0
          ? (cartonSellingPrice != null && cartonSellingPrice > 0 ? cartonSellingPrice : packSell * qCarton)
          : null;
      final cartonPurch = qCarton > 0
          ? (cartonPurchasePrice != null && cartonPurchasePrice > 0 ? cartonPurchasePrice : packPurch * qCarton)
          : null;

      return NormalizedMedicinePricing(
        medicineType: normalizedType,
        effectiveUnitName: effUnit,
        qtyPerCarton: qCarton,
        qtyPerPack: qPack,
        qtyPerStrip: 1,
        unitPurchase: unitPurch,
        unitSell: unitSell,
        stripPurchase: null,
        stripSell: null,
        packPurchase: packPurch,
        packSell: packSell,
        cartonPurchase: cartonPurch,
        cartonSell: cartonSell,
      );
    }

    if (normalizedType == 1) {
      final qPack = (qtyPerPack != null && qtyPerPack > 0) ? qtyPerPack : 1;
      final qStrip = (qtyPerStrip != null && qtyPerStrip > 0) ? qtyPerStrip : 1;
      final qCarton = (qtyPerCarton != null && qtyPerCarton > 0) ? qtyPerCarton : 0;
      final pillsPerPack = qPack * qStrip;

      final uLower = unit.trim().toLowerCase();
      final isSingleUnit = uLower == 'حبة' ||
          uLower == 'حبه' ||
          uLower == 'كبسولة' ||
          uLower == 'قطعة' ||
          uLower == 'pill' ||
          uLower == 'tab';

      final double packSell;
      if (packSellingPrice != null && packSellingPrice > 0) {
        packSell = packSellingPrice;
      } else if (stripSellingPrice != null && stripSellingPrice > 0) {
        packSell = stripSellingPrice * qPack;
      } else {
        packSell = isSingleUnit ? sellingPrice * pillsPerPack : sellingPrice;
      }

      final double packPurch;
      if (packPurchasePrice != null && packPurchasePrice > 0) {
        packPurch = packPurchasePrice;
      } else if (stripPurchasePrice != null && stripPurchasePrice > 0) {
        packPurch = stripPurchasePrice * qPack;
      } else if (purchasePrice > 0) {
        if (packSell > 0 &&
            pillsPerPack > 1 &&
            purchasePrice < (packSell / pillsPerPack) * 1.5) {
          packPurch = purchasePrice * pillsPerPack;
        } else if (packSellingPrice != null && packSellingPrice > 0) {
          packPurch = purchasePrice <= packSell * 1.5 ? purchasePrice : (packSell * 0.8);
        } else {
          packPurch = isSingleUnit ? purchasePrice * pillsPerPack : purchasePrice;
        }
      } else {
        packPurch = packSell * 0.8;
      }

      final stripSell = packSell / qPack;
      final stripPurch = packPurch / qPack;
      final unitSell = pillsPerPack > 0 ? packSell / pillsPerPack : packSell;
      final unitPurch = pillsPerPack > 0 ? packPurch / pillsPerPack : packPurch;
      final cartonSell = qCarton > 0
          ? packSell * qCarton
          : (cartonSellingPrice != null && cartonSellingPrice > 0 ? cartonSellingPrice : null);
      final cartonPurch = qCarton > 0
          ? packPurch * qCarton
          : (cartonPurchasePrice != null && cartonPurchasePrice > 0 ? cartonPurchasePrice : null);

      return NormalizedMedicinePricing(
        medicineType: 1,
        effectiveUnitName: 'حبة',
        qtyPerCarton: qCarton,
        qtyPerPack: qPack,
        qtyPerStrip: qStrip,
        unitPurchase: unitPurch,
        unitSell: unitSell,
        stripPurchase: stripPurch,
        stripSell: stripSell,
        packPurchase: packPurch,
        packSell: packSell,
        cartonPurchase: cartonPurch,
        cartonSell: cartonSell,
      );
    }

    if (normalizedType == 2) {
      final qPack = (qtyPerPack != null && qtyPerPack > 0) ? qtyPerPack : 5;
      final qCarton = (qtyPerCarton != null && qtyPerCarton > 0) ? qtyPerCarton : 10;
      final uLower = unit.trim().toLowerCase();
      final isPackUnit = uLower.contains('باكت') || uLower.contains('علبة');

      final double packSell;
      if (packSellingPrice != null && packSellingPrice > 0) {
        packSell = packSellingPrice;
      } else if (sellingPrice > 0) {
        packSell = isPackUnit ? sellingPrice : sellingPrice * qPack;
      } else {
        packSell = 0;
      }

      final double packPurch;
      if (packPurchasePrice != null && packPurchasePrice > 0) {
        packPurch = packPurchasePrice;
      } else if (purchasePrice > 0) {
        if (packSell > 0 && qPack > 1 && purchasePrice < (packSell / qPack) * 1.5) {
          packPurch = purchasePrice * qPack;
        } else if (packSellingPrice != null && packSellingPrice > 0) {
          packPurch = purchasePrice <= packSell * 1.5 ? purchasePrice : (packSell * 0.8);
        } else {
          packPurch = isPackUnit ? purchasePrice : purchasePrice * qPack;
        }
      } else {
        packPurch = packSell * 0.8;
      }

      final unitSell = qPack > 0 ? packSell / qPack : packSell;
      final unitPurch = qPack > 0 ? packPurch / qPack : packPurch;
      final cartonSell = qCarton > 0
          ? packSell * qCarton
          : (cartonSellingPrice != null && cartonSellingPrice > 0 ? cartonSellingPrice : null);
      final cartonPurch = qCarton > 0
          ? packPurch * qCarton
          : (cartonPurchasePrice != null && cartonPurchasePrice > 0 ? cartonPurchasePrice : null);

      return NormalizedMedicinePricing(
        medicineType: 2,
        effectiveUnitName: 'حبة (إبرة)',
        qtyPerCarton: qCarton,
        qtyPerPack: qPack,
        qtyPerStrip: 1,
        unitPurchase: unitPurch,
        unitSell: unitSell,
        stripPurchase: null,
        stripSell: null,
        packPurchase: packPurch,
        packSell: packSell,
        cartonPurchase: cartonPurch,
        cartonSell: cartonSell,
      );
    }

    if (normalizedType == 3) {
      final qCarton = (qtyPerCarton != null && qtyPerCarton > 0) ? qtyPerCarton : 12;
      final double cartonSell = (cartonSellingPrice != null && cartonSellingPrice > 0)
          ? cartonSellingPrice
          : (sellingPrice > 0 ? sellingPrice * qCarton : 0.0);
      final double unitSell = qCarton > 0 ? (cartonSell / qCarton) : sellingPrice;

      final double cartonPurch = (cartonPurchasePrice != null && cartonPurchasePrice > 0)
          ? cartonPurchasePrice
          : (purchasePrice > 0 ? purchasePrice * qCarton : cartonSell * 0.8);
      final double unitPurch = qCarton > 0 ? (cartonPurch / qCarton) : purchasePrice;

      return NormalizedMedicinePricing(
        medicineType: 3,
        effectiveUnitName: 'علبة',
        qtyPerCarton: qCarton,
        qtyPerPack: 1,
        qtyPerStrip: 1,
        unitPurchase: unitPurch,
        unitSell: unitSell,
        stripPurchase: null,
        stripSell: null,
        packPurchase: null,
        packSell: null,
        cartonPurchase: cartonPurch,
        cartonSell: cartonSell,
      );
    }

    if (normalizedType == 4) {
      final qCarton = (qtyPerCarton != null && qtyPerCarton > 0) ? qtyPerCarton : 100;
      final double cartonSell = (cartonSellingPrice != null && cartonSellingPrice > 0)
          ? cartonSellingPrice
          : (sellingPrice > 0 ? sellingPrice * qCarton : 0.0);
      final double unitSell = qCarton > 0 ? (cartonSell / qCarton) : sellingPrice;

      final double cartonPurch = (cartonPurchasePrice != null && cartonPurchasePrice > 0)
          ? cartonPurchasePrice
          : (purchasePrice > 0 ? purchasePrice * qCarton : cartonSell * 0.8);
      final double unitPurch = qCarton > 0 ? (cartonPurch / qCarton) : purchasePrice;

      return NormalizedMedicinePricing(
        medicineType: 4,
        effectiveUnitName: 'حبة',
        qtyPerCarton: qCarton,
        qtyPerPack: 1,
        qtyPerStrip: 1,
        unitPurchase: unitPurch,
        unitSell: unitSell,
        stripPurchase: null,
        stripSell: null,
        packPurchase: null,
        packSell: null,
        cartonPurchase: cartonPurch,
        cartonSell: cartonSell,
      );
    }

    // نوع 0: مراهم وأخرى / صنف عام
    return NormalizedMedicinePricing(
      medicineType: 0,
      effectiveUnitName: unit.trim().isNotEmpty ? unit.trim() : 'قطعة',
      qtyPerCarton: (qtyPerCarton != null && qtyPerCarton > 0) ? qtyPerCarton : 0,
      qtyPerPack: (qtyPerPack != null && qtyPerPack > 0) ? qtyPerPack : 1,
      qtyPerStrip: (qtyPerStrip != null && qtyPerStrip > 0) ? qtyPerStrip : 1,
      unitPurchase: purchasePrice,
      unitSell: sellingPrice,
      stripPurchase: null,
      stripSell: null,
      packPurchase: (packPurchasePrice != null && packPurchasePrice > 0) ? packPurchasePrice : null,
      packSell: (packSellingPrice != null && packSellingPrice > 0) ? packSellingPrice : null,
      cartonPurchase: (cartonPurchasePrice != null && cartonPurchasePrice > 0) ? cartonPurchasePrice : null,
      cartonSell: (cartonSellingPrice != null && cartonSellingPrice > 0) ? cartonSellingPrice : null,
    );
  }

  /// وصف نصي واضح وموحد لتعبئة الدواء (باكت / شريط / حبة)
  static String describePacking({
    required int medicineType,
    int? qtyPerCarton,
    int? qtyPerPack,
    int? qtyPerStrip,
  }) {
    final qCarton = (qtyPerCarton != null && qtyPerCarton > 0) ? qtyPerCarton : 0;
    final qPack = (qtyPerPack != null && qtyPerPack > 0) ? qtyPerPack : 1;
    final qStrip = (qtyPerStrip != null && qtyPerStrip > 0) ? qtyPerStrip : 1;

    if (medicineType == 5) {
      return qCarton > 1 ? 'التعبئة: $qCarton وحدة/كرتون • يباع بالعبوة الكاملة فقط' : 'التعبئة: يباع بالعلبة / العبوة الكاملة فقط';
    }
    if (medicineType == 6) {
      final cartonPart = qCarton > 1 ? '$qCarton باكت/كرتون • ' : '';
      return 'التعبئة: $cartonPartالباكت = $qPack حبة (يباع بالباكت أو بالحبة)';
    }
    if (medicineType == 7) {
      return 'التعبئة: الزجاجة = $qPack مل (يباع بالزجاجة أو بالملي)';
    }
    if (medicineType == 2) {
      final cartonPart = qCarton > 0 ? '$qCarton باكت/كرتون • ' : '';
      return 'التعبئة: $cartonPart$qPack إبرة/باكت';
    }
    if (medicineType == 3) {
      return qCarton > 0 ? 'التعبئة: $qCarton علبة/كرتون' : 'التعبئة: علبة مفردة';
    }
    if (medicineType == 4) {
      return qCarton > 0 ? 'التعبئة: $qCarton حبة/كرتون' : 'التعبئة: وحدة مفردة';
    }
    if (medicineType == 1) {
      final cartonPart = qCarton > 0 ? '$qCarton باكت/كرتون • ' : '';
      return 'التعبئة: $cartonPart$qPack شريط/باكت • $qStrip حبة/شريط';
    }
    return qPack > 1 ? 'التعبئة: $qPack وحدة/باكت' : 'التعبئة: وحدة مفردة';
  }
}

/// تمثيل موحد ومحسوب بدقة لأسعار وتعبئة الدواء بمختلف وحداته
class NormalizedMedicinePricing {
  final int medicineType;
  final String effectiveUnitName;
  final int qtyPerCarton;
  final int qtyPerPack;
  final int qtyPerStrip;
  final double unitPurchase;
  final double unitSell;
  final double? stripPurchase;
  final double? stripSell;
  final double? packPurchase;
  final double? packSell;
  final double? cartonPurchase;
  final double? cartonSell;

  const NormalizedMedicinePricing({
    required this.medicineType,
    required this.effectiveUnitName,
    required this.qtyPerCarton,
    required this.qtyPerPack,
    required this.qtyPerStrip,
    required this.unitPurchase,
    required this.unitSell,
    this.stripPurchase,
    this.stripSell,
    this.packPurchase,
    this.packSell,
    this.cartonPurchase,
    this.cartonSell,
  });

  int get pillsPerPack => (medicineType == 1)
      ? qtyPerPack * qtyPerStrip
      : ((medicineType == 2 || medicineType == 6 || medicineType == 7) ? qtyPerPack : 1);
}
