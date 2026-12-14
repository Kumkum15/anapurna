import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../address/data/address_repository.dart';
import '../../address/presentation/address_picker_sheet.dart';
import '../../auth/application/auth_controller.dart';
import '../../menu/presentation/widgets/dish_card.dart' show VegMark, rupees;
import '../../orders/data/order_models.dart';
import '../../orders/data/order_repository.dart';
import '../application/cart_controller.dart';

class CartScreen extends ConsumerStatefulWidget {
  const CartScreen({super.key});

  @override
  ConsumerState<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends ConsumerState<CartScreen> {
  final _instructions = TextEditingController();
  String _payment = 'cod';
  bool _placing = false;

  @override
  void dispose() {
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _placeOrder(Address address) async {
    setState(() => _placing = true);
    try {
      final repo = ref.read(orderRepositoryProvider);
      final placed = await repo.place(
        ref.read(cartProvider),
        addressId: address.id,
        paymentMethod: _payment,
        instructions: _instructions.text.trim(),
      );
      final order = placed.order;
      // The order exists now (paid or not), so the cart is done either way.
      ref.read(cartProvider.notifier).clear();
      ref.invalidate(ordersProvider);

      String? paymentError;
      if (order.status == 'payment_pending') {
        paymentError = await payForOrder(repo, order.id, options: placed.razorpay);
      }
      if (!mounted) return;
      context.go('/orders/${order.id}');
      if (paymentError != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$paymentError You can retry payment from this screen.')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
      ref.invalidate(quoteProvider); // refresh, e.g. if an item just sold out
    } finally {
      if (mounted) setState(() => _placing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lines = ref.watch(cartProvider);
    final loggedIn = ref.watch(isLoggedInProvider);

    if (lines.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Cart')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.shopping_bag_outlined, size: 64, color: AppColors.textMuted),
              const SizedBox(height: 12),
              const Text('Your cart is empty', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => context.go('/'), child: const Text('Browse menu')),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Cart')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Column(
              children: [
                for (final l in lines) _CartLineTile(line: l),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _instructions,
            maxLength: 200,
            decoration: const InputDecoration(
              hintText: 'Cooking instructions (e.g. less spicy)',
              prefixIcon: Icon(Icons.edit_note),
              counterText: '',
            ),
          ),
          const SizedBox(height: 16),
          if (loggedIn) ...[
            const _AddressCard(),
            const SizedBox(height: 16),
            _PaymentCard(value: _payment, onChanged: (v) => setState(() => _payment = v)),
            const SizedBox(height: 16),
            const _BillCard(),
          ] else
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Expanded(child: Text('Log in to see delivery charges and place your order.')),
                    TextButton(onPressed: () => context.push('/login?from=/cart'), child: const Text('Log in')),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 90),
        ],
      ),
      bottomNavigationBar: _CheckoutBar(placing: _placing, onPlace: _placeOrder),
    );
  }
}

class _CartLineTile extends ConsumerWidget {
  const _CartLineTile({required this.line});
  final CartLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.read(cartProvider.notifier);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(padding: EdgeInsets.only(top: 3), child: VegMark(size: 14)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(line.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                if (line.optionsSummary.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(line.optionsSummary, style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                  ),
                const SizedBox(height: 4),
                Text(rupees(line.lineTotal), style: const TextStyle(fontWeight: FontWeight.w600)),
              ],
            ),
          ),
          _MiniStepper(
            qty: line.quantity,
            onChanged: (q) => cart.setQuantity(line.key, q),
          ),
        ],
      ),
    );
  }
}

class _MiniStepper extends StatelessWidget {
  const _MiniStepper({required this.qty, required this.onChanged});
  final int qty;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        height: 34,
        decoration: BoxDecoration(
          color: AppColors.greenLight,
          border: Border.all(color: AppColors.green),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () => onChanged(qty - 1),
              child: const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.remove, size: 18, color: AppColors.green)),
            ),
            Text('$qty', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.green)),
            InkWell(
              onTap: qty < CartController.maxQty ? () => onChanged(qty + 1) : null,
              child: const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.add, size: 18, color: AppColors.green)),
            ),
          ],
        ),
      );
}

class _AddressCard extends ConsumerWidget {
  const _AddressCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final addresses = ref.watch(addressesProvider);
    final selected = ref.watch(selectedAddressProvider);

    return Card(
      child: addresses.isLoading
          ? const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator(color: AppColors.green)))
          : ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              leading: const Icon(Icons.location_on_outlined, color: AppColors.green),
              title: Text(
                selected == null ? 'Add a delivery address' : 'Deliver to ${selected.labelDisplay}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: selected == null ? null : Text(selected.shortText, maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: Text(selected == null ? 'ADD' : 'CHANGE',
                  style: const TextStyle(color: AppColors.green, fontWeight: FontWeight.w800)),
              onTap: () => selected == null ? context.push('/addresses/new') : showAddressPicker(context),
            ),
    );
  }
}

class _PaymentCard extends ConsumerWidget {
  const _PaymentCard({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(restaurantInfoProvider).value;
    final codOn = info?.codEnabled ?? true;
    final onlineOn = info?.onlinePaymentEnabled ?? false;
    // If the selected method gets switched off by the restaurant, fall back to the other one.
    if ((value == 'cod' && !codOn && onlineOn) || (value == 'online' && !onlineOn && codOn)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onChanged(value == 'cod' ? 'online' : 'cod'));
    }
    return Card(
      child: RadioGroup<String>(
        groupValue: value,
        onChanged: (v) => onChanged(v!),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Text('Payment', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
            RadioListTile<String>(
              value: 'online',
              enabled: onlineOn,
              activeColor: AppColors.green,
              title: const Text('Pay online'),
              subtitle: Text(onlineOn ? 'UPI, cards, netbanking — secured by Razorpay' : 'Not available right now'),
              secondary: const Icon(Icons.qr_code_2),
            ),
            RadioListTile<String>(
              value: 'cod',
              enabled: codOn,
              activeColor: AppColors.green,
              title: const Text('Cash on delivery'),
              subtitle: Text(codOn ? 'Pay cash to the rider' : 'Not available right now'),
              secondary: const Icon(Icons.payments_outlined),
            ),
          ],
        ),
      ),
    );
  }
}

class _BillCard extends ConsumerWidget {
  const _BillCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quote = ref.watch(quoteProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: quote.when(
          loading: () => const Center(child: CircularProgressIndicator(color: AppColors.green)),
          error: (e, _) => Text(friendlyError(e), style: TextStyle(color: Theme.of(context).colorScheme.error)),
          data: (q) {
            if (q == null) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Bill details', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 10),
                _row('Item total', q.subtotal),
                _row('Packaging', q.packagingCharge),
                _row(
                  q.distanceKm == null ? 'Delivery fee' : 'Delivery fee (${q.distanceKm!.toStringAsFixed(1)} km)',
                  q.deliveryFee,
                  freeIfZero: q.distanceKm != null,
                ),
                _row('GST', q.tax),
                if (q.discount > 0) _row('Discount', -q.discount),
                const Divider(height: 20),
                _row('To pay', q.total, bold: true),
                for (final err in q.errors)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.info_outline, size: 18, color: Color(0xFFC62828)),
                        const SizedBox(width: 6),
                        Expanded(child: Text(err, style: const TextStyle(color: Color(0xFFC62828)))),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _row(String label, double amount, {bool bold = false, bool freeIfZero = false}) {
    final style = TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w500, fontSize: bold ? 16 : 14);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(
            freeIfZero && amount == 0 ? 'FREE' : rupees(amount),
            style: style.copyWith(color: freeIfZero && amount == 0 ? AppColors.green : null),
          ),
        ],
      ),
    );
  }
}

class _CheckoutBar extends ConsumerWidget {
  const _CheckoutBar({required this.placing, required this.onPlace});
  final bool placing;
  final void Function(Address) onPlace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loggedIn = ref.watch(isLoggedInProvider);
    final quote = ref.watch(quoteProvider).value;
    final address = ref.watch(selectedAddressProvider);
    final subtotal = ref.watch(cartSubtotalProvider);

    final (String label, VoidCallback? action) = switch ((loggedIn, address, quote)) {
      (false, _, _) => ('Log in to continue', () => context.push('/login?from=/cart')),
      (true, null, _) => ('Add delivery address', () => context.push('/addresses/new')),
      (true, final Address a, final Quote q) when q.canPlaceOrder => ('Place order • ${rupees(q.total)}', () => onPlace(a)),
      _ => ('Place order', null),
    };

    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: AppColors.divider)),
        ),
        child: SizedBox(
          height: 52,
          child: FilledButton(
            onPressed: placing ? null : action,
            child: placing
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : Text(loggedIn ? label : '$label  •  ${rupees(subtotal)}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ),
      ),
    );
  }
}
