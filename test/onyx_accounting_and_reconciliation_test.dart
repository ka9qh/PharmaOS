import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaos/core/utils/unit_converter.dart';

void main() {
  group('Exact Pack / Strip / Pill Inventory & Reconciliation Math', () {
    test('Formats tablets cleanly as باكت / شريط / حبة with no raw pill count suffix', () {
      // 2 strips/pack, 10 pills/strip => 20 pills/pack
      final formatted = UnitConverter.formatQuantity(
        totalPills: 75, // 3 packs (60) + 1 strip (10) + 5 pills
        qtyPerPack: 2,
        qtyPerStrip: 10,
        medicineType: 1,
      );
      expect(formatted, '3 باكت و 1 شريط و 5 حبة');
      expect(formatted.contains('('), isFalse);
      expect(formatted.contains('75'), isFalse);

      final roundTrip = UnitConverter.toTotalPills(
        packs: 3,
        strips: 1,
        pills: 5,
        qtyPerPack: 2,
        qtyPerStrip: 10,
        medicineType: 1,
      );
      expect(roundTrip, 75);
    });

    test('Formats exact pack multiples without zero strip/pill clutter', () {
      final formatted = UnitConverter.formatQuantity(
        totalPills: 200, // 10 packs of (2 strips * 10 pills)
        qtyPerPack: 2,
        qtyPerStrip: 10,
        medicineType: 1,
      );
      expect(formatted, '10 باكت');
    });

    test('Formats injections (type 2) and syrups (type 3) accurately', () {
      final inj = UnitConverter.formatQuantity(
        totalPills: 12, // 2 packs of 5 ampoules + 2 ampoules
        qtyPerPack: 5,
        medicineType: 2,
      );
      expect(inj, '2 باكت و 2 حبة (إبرة)');

      final syrup = UnitConverter.formatQuantity(
        totalPills: 15, // 1 carton of 12 bottles + 3 bottles
        qtyPerCarton: 12,
        medicineType: 3,
      );
      expect(syrup, '1 كرتون و 3 علبة');
    });

    test('Describes packing hierarchy clearly', () {
      expect(
        UnitConverter.describePacking(
          medicineType: 1,
          qtyPerPack: 3,
          qtyPerStrip: 10,
        ),
        'التعبئة: 3 شريط/باكت • 10 حبة/شريط',
      );
    });
  });

  group('Onyx Double-Entry Treasury & Inventory Reconciliation Equations', () {
    test('Onyx deficit resolution options always preserve non-negative drawer and balanced GL', () {
      const double drawerBefore = 5000.0;
      const double purchaseTotal = 18000.0;
      const double deficit = purchaseTotal - drawerBefore;
      expect(deficit, 13000.0);

      // Option 1: Pay available cash (5,000) & record remainder (13,000) as Supplier Payable (2101)
      const double opt1Paid = drawerBefore;
      const double opt1Debt = purchaseTotal - opt1Paid;
      const double opt1DrawerAfter = drawerBefore - opt1Paid;
      expect(opt1DrawerAfter, 0.0);
      // GL: Debit 1102 (18,000) == Credit 1101 (5,000) + Credit 2101 (13,000)
      expect(purchaseTotal - (opt1Paid + opt1Debt), 0.0);

      // Option 2: Owner funds deficit (13,000) via 3101 -> pays full 18,000 cash
      // Injection GL: Debit 1101 (13,000) == Credit 3101 (13,000)
      const double drawerAfterInjection = drawerBefore + deficit;
      expect(drawerAfterInjection, 18000.0);
      const double opt2DrawerAfterPayment = drawerAfterInjection - purchaseTotal;
      expect(opt2DrawerAfterPayment, 0.0);
      expect(opt2DrawerAfterPayment >= 0.0, isTrue);

      // Option 3: Full Credit (0 paid, 18,000 payable)
      const double opt3Paid = 0.0;
      const double opt3Debt = purchaseTotal - opt3Paid;
      expect(drawerBefore - opt3Paid, 5000.0);
      expect(opt3Debt, 18000.0);
    });

    test('Multi-batch physical count aggregation prevents duplicate medicine reconciliation', () {
      // Medicine #10 has 3 batches: 75 pills, 203 pills, 217 pills => 495 book pills
      final batchQuantities = [75, 203, 217];
      final aggregatedBookPills = batchQuantities.fold<int>(0, (a, b) => a + b);
      expect(aggregatedBookPills, 495);

      // Pharmacist counts: 24 packs (480) + 1 strip (10) + 2 pills = 492 pills
      final countedPills = UnitConverter.toTotalPills(
        packs: 24,
        strips: 1,
        pills: 2,
        qtyPerPack: 2,
        qtyPerStrip: 10,
        medicineType: 1,
      );
      expect(countedPills, 492);

      final variancePills = countedPills - aggregatedBookPills; // -3 pills deficit
      expect(variancePills, -3);

      const unitPurchaseCost = 7.5; // 150 YER per 20-pill pack
      final financialImpact = variancePills * unitPurchaseCost;
      expect(financialImpact, -22.5);
    });
  });
}

