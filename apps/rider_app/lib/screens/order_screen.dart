import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/network/api_client.dart';
import '../core/theme/app_theme.dart';
import '../data/rider_repository.dart';
import '../state/providers.dart';
import 'home_screen.dart' show rupees;

class OrderScreen extends ConsumerStatefulWidget {
  const OrderScreen({super.key, required this.orderId});
  final int orderId;

  @override
  ConsumerState<OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends ConsumerState<OrderScreen> {
  bool _busy = false;

  DeliveryOrder? _find(Dashboard d) {
    for (final o in [...d.active, ...d.deliveredToday]) {
      if (o.id == widget.orderId) return o;
    }
    return null;
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() => _busy = true);
    try {
      await action();
      ref.invalidate(dashboardProvider);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done), backgroundColor: AppColors.green));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deliver(DeliveryOrder o) async {
    var cash = false;
    if (o.cashToCollect > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Collect cash'),
          content: Text('Have you collected ${rupees(o.cashToCollect)} from the customer?',
              style: const TextStyle(fontSize: 16)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not yet')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes, collected')),
          ],
        ),
      );
      if (ok != true) return;
      cash = true;
    }
    await _run(() => ref.read(riderRepositoryProvider).deliver(o.id, cashCollected: cash), 'Delivered ✓');
    if (mounted) Navigator.pop(context);
  }

  /// Opens Google Maps turn-by-turn navigation (two-wheeler mode) to the customer's pin,
  /// falling back to the Maps website if the app isn't installed.
  Future<void> _navigate(DeliveryOrder o) async {
    final nav = Uri.parse('google.navigation:q=${o.lat},${o.lng}&mode=l');
    final web = Uri.parse('https://www.google.com/maps/dir/?api=1&destination=${o.lat},${o.lng}&travelmode=two-wheeler');
    try {
      if (await launchUrl(nav)) return;
    } catch (_) {
      // Google Maps app not installed
    }
    await launchUrl(web, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final d = ref.watch(dashboardProvider);
    final o = d.value == null ? null : _find(d.value!);

    return Scaffold(
      appBar: AppBar(title: Text(o?.orderNumber ?? 'Order')),
      body: o == null
          ? Center(child: d.isLoading ? const CircularProgressIndicator(color: AppColors.green) : const Text('This order is no longer assigned to you.'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (o.cashToCollect > 0 && o.status != 'delivered')
                  Container(
                    padding: const EdgeInsets.all(16),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(color: const Color(0xFFFFF3E0), borderRadius: BorderRadius.circular(14)),
                    child: Row(children: [
                      const Icon(Icons.payments, color: Color(0xFFE65100), size: 32),
                      const SizedBox(width: 12),
                      Text('Collect ${rupees(o.cashToCollect)} cash',
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Color(0xFFE65100))),
                    ]),
                  )
                else if (o.status != 'delivered')
                  Container(
                    padding: const EdgeInsets.all(14),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(color: AppColors.greenLight, borderRadius: BorderRadius.circular(14)),
                    child: const Text('✓ Prepaid online — do not collect cash',
                        style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.greenDark)),
                  ),
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.person, color: AppColors.green),
                        title: Text(o.customerName.isEmpty ? 'Customer' : o.customerName, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('+91 ${o.customerPhone}'),
                        trailing: IconButton.filled(
                          style: IconButton.styleFrom(backgroundColor: AppColors.green),
                          icon: const Icon(Icons.call, color: Colors.white),
                          onPressed: () => launchUrl(Uri.parse('tel:+91${o.customerPhone}')),
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.location_on, color: AppColors.green),
                        title: Text(o.address),
                        subtitle: Text('${o.distanceKm.toStringAsFixed(1)} km from restaurant'),
                        trailing: IconButton.filled(
                          style: IconButton.styleFrom(backgroundColor: AppColors.green),
                          icon: const Icon(Icons.navigation, color: Colors.white),
                          tooltip: 'Navigate',
                          onPressed: () => _navigate(o),
                        ),
                      ),
                    ],
                  ),
                ),
                if (o.instructions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Card(child: ListTile(leading: const Icon(Icons.sticky_note_2_outlined), title: Text(o.instructions))),
                ],
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Items (${o.itemCount}) — check the bag', style: const TextStyle(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        for (final i in o.items)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Text('${i.quantity} × ${i.name}${i.options.isEmpty ? '' : '  (${i.options})'}'),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 90),
              ],
            ),
      bottomNavigationBar: o == null ? null : _ActionBar(order: o, busy: _busy, onPickup: () => _run(() => ref.read(riderRepositoryProvider).pickup(o.id), 'Picked up — drive safe! 🛵'), onDeliver: () => _deliver(o)),
    );
  }
}

class _ActionBar extends StatelessWidget {
  const _ActionBar({required this.order, required this.busy, required this.onPickup, required this.onDeliver});
  final DeliveryOrder order;
  final bool busy;
  final VoidCallback onPickup;
  final VoidCallback onDeliver;

  @override
  Widget build(BuildContext context) {
    final (String label, VoidCallback? action) = switch (order.status) {
      'accepted' || 'preparing' => ('Being prepared in the kitchen…', null),
      'ready' => ('Picked up from restaurant', onPickup),
      'picked_up' || 'out_for_delivery' => ('Mark as delivered', onDeliver),
      _ => ('Delivered ✓', null),
    };
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: SizedBox(
          height: 56,
          child: FilledButton(
            onPressed: busy ? null : action,
            child: busy
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ),
      ),
    );
  }
}
