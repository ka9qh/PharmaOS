import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaos_owner_app/main.dart';
import 'package:pharmaos_owner_app/models/models.dart';
import 'package:pharmaos_owner_app/theme/owner_theme.dart';

void main() {
  testWidgets('PharmaOSOwnerApp launches in light theme without logo images', (WidgetTester tester) async {
    await tester.pumpWidget(const PharmaOSOwnerApp());
    expect(find.byType(PharmaOSOwnerApp), findsOneWidget);
    expect(find.text('لوحة إدارة الصيدلية للمدير'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(OwnerTheme.themeData.brightness, Brightness.light);
  });

  test('Owner app models separate sales, purchases, returns and parse stream frames accurately', () {
    final frame = CloudStreamFrame.fromJson({
      'stream_type': 'camera',
      'frame_data': '',
      'created_at': '2026-12-01T00:00:00Z',
    });
    expect(frame.frameType, 'camera');

    final purchase = CloudPurchase.fromJson({
      'purchase_number': 'PUR-101',
      'supplier_name': 'شركة النهدي',
      'total_amount': 5000,
      'paid_amount': 2000,
    });
    expect(purchase.remainingAmount, 3000.0);

    final sale = CloudSale.fromJson({
      'invoice_number': 'INV-55',
      'total_amount': 1250,
      'payment_method': 'نقدي',
    });
    expect(sale.invoiceNumber, 'INV-55');
    expect(sale.totalAmount, 1250.0);
  });
}
