// محرك التسعير التلقائي وحساب نسبة الربح والبونص - PharmaOS Smart Pricing Engine
import 'package:shared_preferences/shared_preferences.dart';

class SmartPricingResult {
  final double effectiveUnitCost;
  final double sellingPrice;
  final double profitAmount;
  final double profitMarginPct;

  const SmartPricingResult({
    required this.effectiveUnitCost,
    required this.sellingPrice,
    required this.profitAmount,
    required this.profitMarginPct,
  });
}

class SmartPricingEngine {
  static const String _prefDefaultMarginKey = 'smart_pricing_default_margin_pct_v1';
  static const String _prefRoundStepKey = 'smart_pricing_round_step_v1';

  /// جلب نسبة الربح الافتراضية المحفوظة (الافتراضي 20%)
  static Future<double> getDefaultMarginPct() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_prefDefaultMarginKey) ?? 20.0;
  }

  /// حفظ نسبة الربح الافتراضية للصيدلية
  static Future<void> setDefaultMarginPct(double pct) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_prefDefaultMarginKey, pct.clamp(0.0, 500.0));
  }

  /// جلب خطوة التقريب للسعر (مثلاً 0 = بدون تقريب، 10 = لأقرب 10 ريال، 50 = لأقرب 50 ريال)
  static Future<double> getRoundStep() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_prefRoundStepKey) ?? 0.0;
  }

  static Future<void> setRoundStep(double step) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_prefRoundStepKey, step.clamp(0.0, 1000.0));
  }

  /// حساب سعر البيع تلقائياً انطلاقاً من التكلفة ونسبة الربح %
  static double calculateSellingPrice({
    required double cost,
    required double marginPct,
    double roundStep = 0.0,
  }) {
    if (cost <= 0) return 0.0;
    final raw = cost * (1.0 + (marginPct / 100.0));
    if (roundStep > 0) {
      return (raw / roundStep).ceil() * roundStep;
    }
    return double.parse(raw.toStringAsFixed(2));
  }

  /// حساب نسبة الربح % عكسياً عند تعديل سعر البيع يدوياً
  static double calculateMarginPct({
    required double cost,
    required double sellingPrice,
  }) {
    if (cost <= 0 || sellingPrice <= 0) return 0.0;
    final pct = ((sellingPrice - cost) / cost) * 100.0;
    return double.parse(pct.toStringAsFixed(1));
  }

  /// حساب التكلفة الفعلية للوحدة بعد خصم الشراء والبونص (الكمية المجانية)
  static double calculateEffectiveUnitCostWithBonus({
    required double unitCost,
    required int paidQty,
    int bonusQty = 0,
    double discountPct = 0.0,
  }) {
    if (unitCost <= 0 || paidQty <= 0) return unitCost;
    final netPaidTotal = (unitCost * paidQty) * (1.0 - (discountPct.clamp(0.0, 100.0) / 100.0));
    final totalReceived = paidQty + (bonusQty > 0 ? bonusQty : 0);
    if (totalReceived <= 0) return unitCost;
    return double.parse((netPaidTotal / totalReceived).toStringAsFixed(2));
  }

  /// حساب شامل (التكلفة الفعلية + سعر البيع المقترح + الربح + نسبة الربح)
  static SmartPricingResult compute({
    required double unitCost,
    required double marginPct,
    int paidQty = 1,
    int bonusQty = 0,
    double discountPct = 0.0,
    double roundStep = 0.0,
    bool basePriceOnEffectiveBonusCost = false,
  }) {
    final effectiveCost = calculateEffectiveUnitCostWithBonus(
      unitCost: unitCost,
      paidQty: paidQty,
      bonusQty: bonusQty,
      discountPct: discountPct,
    );
    final baseCost = basePriceOnEffectiveBonusCost ? effectiveCost : unitCost;
    final sellingPrice = calculateSellingPrice(
      cost: baseCost,
      marginPct: marginPct,
      roundStep: roundStep,
    );
    final profitAmount = double.parse((sellingPrice - effectiveCost).toStringAsFixed(2));
    final actualMargin = calculateMarginPct(cost: effectiveCost, sellingPrice: sellingPrice);

    return SmartPricingResult(
      effectiveUnitCost: effectiveCost,
      sellingPrice: sellingPrice,
      profitAmount: profitAmount,
      profitMarginPct: actualMargin,
    );
  }
}
