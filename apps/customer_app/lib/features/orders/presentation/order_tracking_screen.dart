import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../menu/presentation/widgets/dish_card.dart' show VegMark, rupees;
import '../data/order_models.dart';
import '../data/order_repository.dart';

/// Live order status. Listens on the WebSocket and refreshes details on every status change.
class OrderTrackingScreen extends ConsumerWidget {
  const OrderTrackingScreen({super.key, required this.orderId});
  final int orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // When a live event reports a new status, reload the full order (timeline, rider, payment).
    ref.listen(orderLiveProvider(orderId), (prev, next) {
      final status = next.value?['status'];
      final current = ref.read(orderDetailProvider(orderId)).value?.status;
      if (status != null && status != current) {
        ref.invalidate(orderDetailProvider(orderId));
        ref.invalidate(ordersProvider);
      }
    });
    final live = ref.watch(orderLiveProvider(orderId));
    final order = ref.watch(orderDetailProvider(orderId));

    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: () => context.canPop() ? context.pop() : context.go('/')),
        title: Text(order.value?.orderNumber ?? 'Order'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Row(children: [
              Icon(Icons.circle, size: 10, color: live.hasValue ? AppColors.green : Colors.grey),
              const SizedBox(width: 6),
              Text(live.hasValue ? 'Live' : 'Connecting…', style: const TextStyle(fontSize: 12)),
            ]),
          ),
        ],
      ),
      body: order.when(
        loading: () => const Center(child: CircularProgressIndicator(color: AppColors.green)),
        error: (e, _) => Center(child: Text(friendlyError(e))),
        data: (o) => RefreshIndicator(
          color: AppColors.green,
          onRefresh: () => ref.refresh(orderDetailProvider(orderId).future),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _StatusHeader(order: o),
              const SizedBox(height: 16),
              if (o.status == 'payment_pending') ...[
                _PayNowCard(order: o),
                const SizedBox(height: 16),
              ],
              if (o.rider != null) ...[
                _RiderMap(order: o),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: AppColors.greenLight,
                      child: Icon(Icons.delivery_dining, color: AppColors.green),
                    ),
                    title: Text(o.rider!.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text('Your delivery partner'),
                    trailing: IconButton.filled(
                      style: IconButton.styleFrom(backgroundColor: AppColors.green),
                      icon: const Icon(Icons.call, color: Colors.white),
                      tooltip: 'Call rider',
                      onPressed: () => launchUrl(Uri.parse('tel:+91${o.rider!.phone}')),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (!const ['cancelled', 'rejected', 'payment_pending'].contains(o.status)) ...[
                _Timeline(order: o),
                const SizedBox(height: 16),
              ],
              _OrderSummary(order: o),
              if (o.canCancel) ...[
                const SizedBox(height: 16),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFC62828),
                    side: const BorderSide(color: Color(0xFFC62828)),
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: () => _confirmCancel(context, ref, o),
                  child: const Text('Cancel order'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmCancel(BuildContext context, WidgetRef ref, Order o) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Cancel this order?'),
        content: const Text('You can cancel only until the restaurant confirms your order.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep order')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Cancel order')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(orderRepositoryProvider).cancel(o.id);
      ref.invalidate(orderDetailProvider(o.id));
      ref.invalidate(ordersProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
  }
}

class _StatusHeader extends StatelessWidget {
  const _StatusHeader({required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) {
    final failed = order.status == 'cancelled' || order.status == 'rejected';
    final (icon, subtitle) = switch (order.status) {
      'payment_pending' => (Icons.hourglass_top, 'Complete the payment to send your order to the kitchen'),
      'placed' => (Icons.receipt_long, 'Waiting for the restaurant to confirm'),
      'accepted' => (Icons.thumb_up_alt_outlined, 'The kitchen has your order'),
      'preparing' => (Icons.soup_kitchen_outlined, 'Your food is being freshly prepared'),
      'ready' => (Icons.takeout_dining, 'Packed and waiting for the rider'),
      'picked_up' || 'out_for_delivery' => (Icons.delivery_dining, 'Your food is on the way'),
      'delivered' => (Icons.check_circle_outline, 'Enjoy your meal!'),
      _ => (Icons.cancel_outlined, 'This order will not be delivered'),
    };
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: failed ? const Color(0xFFFFEBEE) : AppColors.green,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(icon, size: 44, color: failed ? const Color(0xFFC62828) : Colors.white),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  stepTitles[order.status] ?? order.statusDisplay,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: failed ? const Color(0xFFC62828) : Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(color: failed ? AppColors.textDark : Colors.white70)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) {
    // 'picked_up' is shown as part of 'out_for_delivery' for customers.
    final status = order.status == 'picked_up' ? 'out_for_delivery' : order.status;
    final currentIndex = orderSteps.indexOf(status);
    final time = DateFormat('h:mm a');

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        child: Column(
          children: [
            for (var i = 0; i < orderSteps.length; i++)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
                    children: [
                      Icon(
                        i <= currentIndex ? Icons.check_circle : Icons.radio_button_unchecked,
                        color: i <= currentIndex ? AppColors.green : AppColors.divider,
                        size: 22,
                      ),
                      if (i < orderSteps.length - 1)
                        Container(width: 2, height: 26, color: i < currentIndex ? AppColors.green : AppColors.divider),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(
                        stepTitles[orderSteps[i]]!,
                        style: TextStyle(
                          fontWeight: i == currentIndex ? FontWeight.w800 : FontWeight.w500,
                          color: i <= currentIndex ? AppColors.textDark : AppColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                  if (order.timeline[orderSteps[i]] case final t?)
                    Text(time.format(t), style: const TextStyle(color: AppColors.textMuted, fontSize: 12))
                  else if (i == 0)
                    Text(time.format(order.createdAt), style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _OrderSummary extends StatelessWidget {
  const _OrderSummary({required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) {
    Widget row(String l, double v, {bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(l, style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w500))),
            Text(rupees(v), style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w500)),
          ]),
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Order summary', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 10),
            for (final i in order.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(padding: EdgeInsets.only(top: 3), child: VegMark(size: 12)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${i.quantity} × ${i.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          if (i.optionsSummary.isNotEmpty)
                            Text(i.optionsSummary, style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                        ],
                      ),
                    ),
                    Text(rupees(i.lineTotal)),
                  ],
                ),
              ),
            const Divider(height: 20),
            row('Item total', order.subtotal),
            row('Packaging', order.packagingCharge),
            row('Delivery fee', order.deliveryFee),
            row('GST', order.tax),
            if (order.discount > 0) row('Discount', -order.discount),
            const Divider(height: 20),
            row('Total', order.total, bold: true),
            const SizedBox(height: 8),
            Text('${order.paymentMethodDisplay} • ${order.paymentStatus == 'paid' ? 'Paid' : 'To be paid'}',
                style: const TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: 12),
            const Text('Delivering to', style: TextStyle(fontWeight: FontWeight.w700)),
            Text(order.deliveryAddress, style: const TextStyle(color: AppColors.textMuted)),
            if (order.instructions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Note: ${order.instructions}', style: const TextStyle(fontStyle: FontStyle.italic)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shown while an online order is unpaid: pay (again) or cancel.
class _PayNowCard extends ConsumerStatefulWidget {
  const _PayNowCard({required this.order});
  final Order order;

  @override
  ConsumerState<_PayNowCard> createState() => _PayNowCardState();
}

class _PayNowCardState extends ConsumerState<_PayNowCard> {
  bool _paying = false;

  Future<void> _pay() async {
    setState(() => _paying = true);
    final error = await payForOrder(ref.read(orderRepositoryProvider), widget.order.id);
    if (!mounted) return;
    setState(() => _paying = false);
    ref.invalidate(orderDetailProvider(widget.order.id));
    ref.invalidate(ordersProvider);
    if (error != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Payment not completed yet. If money was deducted, it will be confirmed automatically in a minute.',
              style: TextStyle(color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 50,
              child: FilledButton.icon(
                onPressed: _paying ? null : _pay,
                icon: _paying
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.lock_outline),
                label: Text('Pay ${rupees(widget.order.total)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Map with the rider's live position and the delivery address.
class _RiderMap extends ConsumerWidget {
  const _RiderMap({required this.order});
  final Order order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rider = ref.watch(riderPositionProvider(order.id));
    final home = LatLng(order.deliveryLat, order.deliveryLng);
    final riderPoint = rider == null ? null : LatLng(rider.lat, rider.lng);
    final km = riderPoint == null ? null : const Distance().as(LengthUnit.Meter, riderPoint, home) / 1000;

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: 220,
        child: Stack(
          children: [
            FlutterMap(
              // Re-fit when the rider first appears.
              key: ValueKey(riderPoint == null),
              options: MapOptions(
                initialCameraFit: riderPoint == null
                    ? null
                    : CameraFit.coordinates(coordinates: [riderPoint, home], padding: const EdgeInsets.all(48)),
                initialCenter: home,
                initialZoom: 15,
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'com.anapurnapureveg.customer',
                ),
                MarkerLayer(markers: [
                  Marker(
                    point: home,
                    width: 40,
                    height: 40,
                    child: const Icon(Icons.home_rounded, color: AppColors.greenDark, size: 34),
                  ),
                  if (riderPoint != null)
                    Marker(
                      point: riderPoint,
                      width: 40,
                      height: 40,
                      child: const CircleAvatar(
                        backgroundColor: AppColors.green,
                        child: Icon(Icons.delivery_dining, color: Colors.white, size: 22),
                      ),
                    ),
                ]),
                SimpleAttributionLayer(
                  builder: (_) => const Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 10)),
                ),
              ],
            ),
            Positioned(
              left: 10,
              top: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                child: Text(
                  km == null ? 'Waiting for rider location…' : 'Rider is ${km.toStringAsFixed(1)} km away',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
