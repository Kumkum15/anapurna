import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../../core/config/env.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/token_storage.dart';
import '../../address/data/address_repository.dart';
import '../../auth/application/auth_controller.dart';
import '../../cart/application/cart_controller.dart';
import '../../payments/razorpay_checkout.dart';
import 'order_models.dart';

class OrderRepository {
  OrderRepository(this._dio, this._tokens);
  final Dio _dio;
  final TokenStorage _tokens;

  Future<Quote> quote(List<CartLine> lines, {int? addressId}) async {
    final res = await _dio.post<Map<String, dynamic>>('orders/quote/', data: {
      'items': lines.map((l) => l.toApi()).toList(),
      'address_id': ?addressId,
    });
    return Quote.fromJson(res.data!);
  }

  /// Places the order. For online payment, [razorpay] holds the checkout options
  /// (null if the gateway was briefly unavailable — the app then offers "Retry payment").
  Future<({Order order, Map<String, dynamic>? razorpay})> place(
    List<CartLine> lines, {
    required int addressId,
    required String paymentMethod,
    String instructions = '',
  }) async {
    final res = await _dio.post<Map<String, dynamic>>('orders/', data: {
      'items': lines.map((l) => l.toApi()).toList(),
      'address_id': addressId,
      'payment_method': paymentMethod,
      'instructions': instructions,
    });
    return (order: Order.fromJson(res.data!), razorpay: (res.data!['razorpay'] as Map?)?.cast<String, dynamic>());
  }

  /// Checkout options for paying (or retrying payment of) an unpaid online order.
  Future<Map<String, dynamic>> startPayment(int orderId) async {
    final res = await _dio.post<Map<String, dynamic>>('payments/razorpay/start/', data: {'order_id': orderId});
    return res.data!;
  }

  Future<void> verifyPayment({required String razorpayOrderId, required String paymentId, required String signature}) =>
      _dio.post('payments/razorpay/verify/', data: {
        'razorpay_order_id': razorpayOrderId,
        'razorpay_payment_id': paymentId,
        'razorpay_signature': signature,
      });

  Future<List<Order>> list() async {
    final res = await _dio.get<List<dynamic>>('orders/');
    return res.data!.map((e) => Order.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<Order> get(int id) async {
    final res = await _dio.get<Map<String, dynamic>>('orders/$id/');
    return Order.fromJson(res.data!);
  }

  Future<Order> cancel(int id) async {
    final res = await _dio.post<Map<String, dynamic>>('orders/$id/cancel/');
    return Order.fromJson(res.data!);
  }

  /// Live status events for one order. Reconnects automatically with back-off
  /// (e.g. when the phone switches between Wi-Fi and mobile data).
  Stream<Map<String, dynamic>> live(int orderId) async* {
    var delay = const Duration(seconds: 1);
    while (true) {
      WebSocketChannel? channel;
      try {
        final token = await _tokens.accessToken;
        channel = WebSocketChannel.connect(Uri.parse('${Env.wsBaseUrl}/ws/orders/$orderId/?token=$token'));
        await channel.ready;
        delay = const Duration(seconds: 1);
        await for (final msg in channel.stream) {
          yield jsonDecode(msg as String) as Map<String, dynamic>;
        }
      } catch (_) {
        // fall through to reconnect
      } finally {
        await channel?.sink.close();
      }
      await Future<void>.delayed(delay);
      if (delay < const Duration(seconds: 30)) delay *= 2;
    }
  }
}

final orderRepositoryProvider = Provider(
  (ref) => OrderRepository(ref.watch(dioProvider), ref.watch(tokenStorageProvider)),
);

/// Server-side price breakdown for the current cart + selected address.
final quoteProvider = FutureProvider.autoDispose<Quote?>((ref) async {
  final lines = ref.watch(cartProvider);
  if (lines.isEmpty || !ref.watch(isLoggedInProvider)) return null;
  final addressId = ref.watch(selectedAddressIdProvider);
  return ref.watch(orderRepositoryProvider).quote(lines, addressId: addressId);
});

final ordersProvider = FutureProvider.autoDispose<List<Order>>((ref) async {
  if (!ref.watch(isLoggedInProvider)) return const [];
  return ref.watch(orderRepositoryProvider).list();
});

/// Most recent order that is still in progress (for the "Track order" banner on the menu).
final activeOrderProvider = Provider.autoDispose<Order?>((ref) {
  final orders = ref.watch(ordersProvider).value ?? const [];
  for (final o in orders) {
    if (o.isActive) return o;
  }
  return null;
});

final orderDetailProvider = FutureProvider.autoDispose.family<Order, int>(
  (ref, id) => ref.watch(orderRepositoryProvider).get(id),
);

final orderLiveProvider = StreamProvider.autoDispose.family<Map<String, dynamic>, int>(
  (ref, id) => ref.watch(orderRepositoryProvider).live(id),
);

/// Rider's last known position for an order on its way: starts from the order details,
/// then follows live `location` events from the WebSocket.
class RiderPosition extends Notifier<({double lat, double lng})?> {
  RiderPosition(this.orderId);
  final int orderId;

  @override
  ({double lat, double lng})? build() {
    ref.listen(orderLiveProvider(orderId), (_, next) {
      final m = next.value;
      if (m != null && m['type'] == 'location') {
        state = (lat: (m['latitude'] as num).toDouble(), lng: (m['longitude'] as num).toDouble());
      }
    });
    final rider = ref.watch(orderDetailProvider(orderId)).value?.rider;
    if (rider?.lat != null && rider?.lng != null) return (lat: rider!.lat!, lng: rider.lng!);
    return null;
  }
}

final riderPositionProvider =
    NotifierProvider.autoDispose.family<RiderPosition, ({double lat, double lng})?, int>(RiderPosition.new);

/// Pay (or retry paying) an unpaid online order. Returns null on success, else a message.
Future<String?> payForOrder(OrderRepository repo, int orderId, {Map<String, dynamic>? options}) async {
  try {
    final opts = options ?? await repo.startPayment(orderId);
    final result = await openRazorpayCheckout(opts);
    switch (result) {
      case CheckoutSuccess(:final orderId, :final paymentId, :final signature):
        await repo.verifyPayment(razorpayOrderId: orderId, paymentId: paymentId, signature: signature);
        return null;
      case CheckoutFailed(:final message):
        return message;
    }
  } catch (e) {
    return friendlyError(e);
  }
}
