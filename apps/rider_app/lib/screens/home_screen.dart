import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/network/api_client.dart';
import '../core/theme/app_theme.dart';
import '../data/rider_repository.dart';
import '../state/providers.dart';
import 'order_screen.dart';

String rupees(double v) => '₹${NumberFormat('#,##,##0.##', 'en_IN').format(v)}';

const _statusColors = {
  'accepted': AppColors.textMuted,
  'preparing': AppColors.gold,
  'ready': Color(0xFFC62828),
  'picked_up': AppColors.green,
  'out_for_delivery': AppColors.green,
};

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // New assignment / order ready / cancelled -> refresh the list and alert the rider.
    ref.listen(riderLiveProvider, (_, next) {
      final ev = next.value;
      if (ev == null) return;
      ref.invalidate(dashboardProvider);
      if (ev['status'] == 'ready') {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Order ${ev['order_number']} is ready for pickup!'),
          backgroundColor: AppColors.green,
        ));
      }
    });

    final profile = ref.watch(riderAuthProvider).value!;
    final dashboard = ref.watch(dashboardProvider);
    final sharing = ref.watch(locationSharingProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text('Hi, ${profile.name.split(' ').first}', style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(riderAuthProvider.notifier).logout(),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.green,
        onRefresh: () => ref.refresh(dashboardProvider.future),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _DutyCard(profile: profile, sharing: sharing),
            const SizedBox(height: 16),
            ...dashboard.when(
              loading: () => [const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator(color: AppColors.green)))],
              error: (e, _) => [Center(child: Text(friendlyError(e)))],
              data: (d) => [
                Row(children: [
                  Expanded(child: _Stat(label: 'Delivered today', value: '${d.deliveredToday.length}')),
                  const SizedBox(width: 12),
                  Expanded(child: _Stat(label: 'Cash collected', value: rupees(d.cashCollectedToday))),
                ]),
                const SizedBox(height: 20),
                Text('Active orders (${d.active.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                if (d.active.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        profile.isOnDuty ? 'No orders assigned yet. New orders will appear here.' : 'Go on duty to receive orders.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.textMuted),
                      ),
                    ),
                  ),
                for (final o in d.active) _OrderTile(order: o),
                if (d.deliveredToday.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text('Delivered today', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  for (final o in d.deliveredToday)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.check_circle, color: AppColors.green),
                      title: Text(o.orderNumber),
                      subtitle: Text(o.address, maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: Text(o.isCod ? 'COD ${rupees(o.total)}' : 'Prepaid'),
                    ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DutyCard extends ConsumerStatefulWidget {
  const _DutyCard({required this.profile, required this.sharing});
  final RiderProfile profile;
  final bool sharing;

  @override
  ConsumerState<_DutyCard> createState() => _DutyCardState();
}

class _DutyCardState extends ConsumerState<_DutyCard> {
  bool _busy = false;

  Future<void> _toggle(bool on) async {
    setState(() => _busy = true);
    try {
      await ref.read(riderAuthProvider.notifier).setDuty(on);
      ref.invalidate(dashboardProvider);
    } catch (e) {
      if (mounted) {
        final msg = e is LocationPermissionException ? e.message : friendlyError(e);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.profile.isOnDuty;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
      decoration: BoxDecoration(color: on ? AppColors.green : Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: on ? AppColors.green : AppColors.divider)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(on ? 'ON DUTY' : 'OFF DUTY', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: on ? Colors.white : AppColors.textDark)),
                const SizedBox(height: 2),
                Text(
                  on
                      ? (widget.sharing ? '📍 Sharing live location' : '⚠ Location not shared — check permission')
                      : 'Switch on to receive deliveries',
                  style: TextStyle(color: on ? Colors.white70 : AppColors.textMuted),
                ),
              ],
            ),
          ),
          _busy
              ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)))
              : Transform.scale(
                  scale: 1.3,
                  child: Switch(
                    value: on,
                    activeThumbColor: Colors.white,
                    activeTrackColor: AppColors.greenDark,
                    onChanged: _toggle,
                  ),
                ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
              const SizedBox(height: 4),
              Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
            ],
          ),
        ),
      );
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({required this.order});
  final DeliveryOrder order;

  @override
  Widget build(BuildContext context) {
    final color = _statusColors[order.status] ?? AppColors.textMuted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => OrderScreen(orderId: order.id))),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Text(order.orderNumber, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                    child: Text(order.status == 'ready' ? 'READY — PICK UP' : order.statusDisplay.toUpperCase(),
                        style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
                  ),
                ]),
                const SizedBox(height: 8),
                Text(order.address, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 6),
                Text(
                  '${order.itemCount} items • ${order.distanceKm.toStringAsFixed(1)} km • '
                  '${order.cashToCollect > 0 ? 'Collect ${rupees(order.cashToCollect)}' : 'Prepaid'}',
                  style: TextStyle(color: order.cashToCollect > 0 ? const Color(0xFFE65100) : AppColors.textMuted, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
