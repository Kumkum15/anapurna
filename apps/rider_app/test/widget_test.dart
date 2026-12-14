import 'package:flutter_test/flutter_test.dart';
import 'package:rider_app/data/rider_repository.dart';

Map<String, dynamic> _order({String method = 'cod', String payment = 'pending'}) => {
      'id': 5,
      'order_number': 'AN2612140001A',
      'status': 'ready',
      'status_display': 'Ready for pickup',
      'items': [
        {'name': 'Dal Makhani', 'variant_name': 'Full', 'add_ons': [{'name': 'Extra Butter', 'price': '15.00'}], 'quantity': 2, 'is_jain': false},
        {'name': 'Butter Naan', 'variant_name': '', 'add_ons': [], 'quantity': 4, 'is_jain': true},
      ],
      'total': '487.25',
      'payment_method': method,
      'payment_status': payment,
      'customer_name': 'Asha',
      'customer_phone': '9876543210',
      'delivery_address': 'Flat 4, Karve Road, Pune 411038',
      'delivery_latitude': '18.504000',
      'delivery_longitude': '73.800000',
      'distance_km': '1.20',
      'instructions': 'Ring the bell',
      'created_at': '2026-12-14T12:30:00Z',
      'delivered_at': null,
    };

void main() {
  test('parses a delivery order from the API', () {
    final o = DeliveryOrder.fromJson(_order());
    expect(o.itemCount, 6);
    expect(o.items.first.options, 'Full • Extra Butter');
    expect(o.items.last.options, 'Jain');
    expect(o.lat, 18.504);
    expect(o.cashToCollect, 487.25);
  });

  test('prepaid orders need no cash collection', () {
    expect(DeliveryOrder.fromJson(_order(method: 'online', payment: 'paid')).cashToCollect, 0);
  });
}
