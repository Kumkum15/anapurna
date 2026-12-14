double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.parse(v.toString()));

/// Order statuses in the order customers see them.
const orderSteps = ['placed', 'accepted', 'preparing', 'ready', 'out_for_delivery', 'delivered'];

const stepTitles = {
  'payment_pending': 'Awaiting payment',
  'placed': 'Order placed',
  'accepted': 'Order confirmed',
  'preparing': 'Being prepared',
  'ready': 'Ready for pickup',
  'picked_up': 'Picked up by rider',
  'out_for_delivery': 'Out for delivery',
  'delivered': 'Delivered',
  'cancelled': 'Cancelled',
  'rejected': 'Rejected by restaurant',
};

class Quote {
  final double subtotal;
  final double packagingCharge;
  final double deliveryFee;
  final double tax;
  final double discount;
  final double total;
  final double? distanceKm;
  final bool canPlaceOrder;
  final List<String> errors;

  const Quote({
    required this.subtotal,
    required this.packagingCharge,
    required this.deliveryFee,
    required this.tax,
    required this.discount,
    required this.total,
    required this.distanceKm,
    required this.canPlaceOrder,
    required this.errors,
  });

  factory Quote.fromJson(Map<String, dynamic> j) => Quote(
        subtotal: _d(j['subtotal']),
        packagingCharge: _d(j['packaging_charge']),
        deliveryFee: _d(j['delivery_fee']),
        tax: _d(j['tax']),
        discount: _d(j['discount']),
        total: _d(j['total']),
        distanceKm: j['distance_km'] == null ? null : _d(j['distance_km']),
        canPlaceOrder: j['can_place_order'] as bool? ?? false,
        errors: (j['errors'] as List? ?? []).cast<String>(),
      );
}

class OrderLine {
  final String name;
  final String variantName;
  final List<String> addOns;
  final int quantity;
  final bool isJain;
  final double lineTotal;

  const OrderLine({
    required this.name,
    required this.variantName,
    required this.addOns,
    required this.quantity,
    required this.isJain,
    required this.lineTotal,
  });

  String get optionsSummary => [if (variantName.isNotEmpty) variantName, ...addOns, if (isJain) 'Jain'].join(' • ');

  factory OrderLine.fromJson(Map<String, dynamic> j) => OrderLine(
        name: j['name'] as String,
        variantName: j['variant_name'] as String? ?? '',
        addOns: (j['add_ons'] as List? ?? []).map((a) => (a as Map)['name'] as String).toList(),
        quantity: j['quantity'] as int,
        isJain: j['is_jain'] as bool? ?? false,
        lineTotal: _d(j['line_total']),
      );
}

class Order {
  final int id;
  final String orderNumber;
  final String status;
  final String statusDisplay;
  final bool isActive;
  final bool canCancel;
  final List<OrderLine> items;
  final double subtotal;
  final double packagingCharge;
  final double deliveryFee;
  final double tax;
  final double discount;
  final double total;
  final String paymentMethodDisplay;
  final String paymentStatus;
  final String deliveryAddress;
  final double deliveryLat;
  final double deliveryLng;
  final String instructions;
  final ({String name, String phone, double? lat, double? lng})? rider;
  final Map<String, DateTime> timeline;
  final DateTime createdAt;

  const Order({
    required this.id,
    required this.orderNumber,
    required this.status,
    required this.statusDisplay,
    required this.isActive,
    required this.canCancel,
    required this.items,
    required this.subtotal,
    required this.packagingCharge,
    required this.deliveryFee,
    required this.tax,
    required this.discount,
    required this.total,
    required this.paymentMethodDisplay,
    required this.paymentStatus,
    required this.deliveryAddress,
    required this.deliveryLat,
    required this.deliveryLng,
    required this.instructions,
    required this.rider,
    required this.timeline,
    required this.createdAt,
  });

  int get itemCount => items.fold(0, (s, i) => s + i.quantity);

  factory Order.fromJson(Map<String, dynamic> j) {
    final rider = j['rider'] as Map<String, dynamic>?;
    return Order(
      id: j['id'] as int,
      orderNumber: j['order_number'] as String,
      status: j['status'] as String,
      statusDisplay: j['status_display'] as String? ?? '',
      isActive: j['is_active'] as bool? ?? false,
      canCancel: j['can_cancel'] as bool? ?? false,
      items: (j['items'] as List? ?? []).map((e) => OrderLine.fromJson(e as Map<String, dynamic>)).toList(),
      subtotal: _d(j['subtotal']),
      packagingCharge: _d(j['packaging_charge']),
      deliveryFee: _d(j['delivery_fee']),
      tax: _d(j['tax']),
      discount: _d(j['discount']),
      total: _d(j['total']),
      paymentMethodDisplay: j['payment_method_display'] as String? ?? '',
      paymentStatus: j['payment_status'] as String? ?? '',
      deliveryAddress: j['delivery_address'] as String? ?? '',
      deliveryLat: _d(j['delivery_latitude']),
      deliveryLng: _d(j['delivery_longitude']),
      instructions: j['instructions'] as String? ?? '',
      rider: rider == null
          ? null
          : (
              name: rider['name'] as String? ?? 'Rider',
              phone: rider['phone'] as String? ?? '',
              lat: (rider['latitude'] as num?)?.toDouble(),
              lng: (rider['longitude'] as num?)?.toDouble(),
            ),
      timeline: {
        for (final t in (j['timeline'] as List? ?? []))
          (t as Map)['to_status'] as String: DateTime.parse(t['created_at'] as String).toLocal(),
      },
      createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
    );
  }
}
