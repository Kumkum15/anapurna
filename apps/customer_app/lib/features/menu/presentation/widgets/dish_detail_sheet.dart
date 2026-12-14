import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../cart/application/cart_controller.dart';
import '../../data/menu_models.dart';
import 'dish_card.dart';

Future<void> showDishDetail(BuildContext context, MenuItem item) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.offWhite,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => DishDetailSheet(item: item),
  );
}

/// Lets the customer pick a variant, add-ons, Jain option and quantity, then adds it to the cart.
class DishDetailSheet extends ConsumerStatefulWidget {
  const DishDetailSheet({super.key, required this.item});
  final MenuItem item;

  @override
  ConsumerState<DishDetailSheet> createState() => _DishDetailSheetState();
}

class _DishDetailSheetState extends ConsumerState<DishDetailSheet> {
  Variant? _variant;
  final Set<int> _addOnIds = {};
  bool _jain = false;
  int _qty = 1;

  MenuItem get item => widget.item;

  @override
  void initState() {
    super.initState();
    if (item.variants.isNotEmpty) {
      _variant = item.variants.firstWhere((v) => v.isDefault, orElse: () => item.variants.first);
    }
  }

  void _addToCart() {
    ref.read(cartProvider.notifier).add(CartLine(
          menuItemId: item.id,
          name: item.name,
          imageUrl: item.imageUrl,
          variantId: _variant?.id,
          variantName: _variant?.name ?? '',
          addOns: item.addOns.where((a) => _addOnIds.contains(a.id)).toList(),
          isJain: _jain,
          unitPrice: _unitPrice,
          quantity: _qty,
        ));
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Added $_qty × ${item.name}'), duration: const Duration(seconds: 2)));
  }

  double get _unitPrice {
    final base = _variant?.price ?? item.price;
    final extras = item.addOns.where((a) => _addOnIds.contains(a.id)).fold(0.0, (s, a) => s + a.price);
    return base + extras;
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (context, controller) => Column(
        children: [
          Expanded(
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(color: AppColors.divider, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 16),
                Center(child: DishImage(url: item.imageUrl, size: 220)),
                const SizedBox(height: 16),
                Row(children: [
                  const VegMark(),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(item.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  ),
                ]),
                const SizedBox(height: 8),
                Text(item.description, style: const TextStyle(color: AppColors.textMuted, height: 1.4)),
                if (item.variants.isNotEmpty) ...[
                  const _SectionTitle('Portion'),
                  RadioGroup<int>(
                    groupValue: _variant?.id,
                    onChanged: (id) => setState(() => _variant = item.variants.firstWhere((v) => v.id == id)),
                    child: Column(
                      children: [
                        for (final v in item.variants)
                          RadioListTile<int>(
                            value: v.id,
                            contentPadding: EdgeInsets.zero,
                            activeColor: AppColors.green,
                            title: Text(v.name),
                            secondary: Text(rupees(v.price), style: const TextStyle(fontWeight: FontWeight.w600)),
                          ),
                      ],
                    ),
                  ),
                ],
                if (item.addOns.isNotEmpty) ...[
                  const _SectionTitle('Add-ons'),
                  for (final a in item.addOns)
                    CheckboxListTile(
                      value: _addOnIds.contains(a.id),
                      contentPadding: EdgeInsets.zero,
                      activeColor: AppColors.green,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(a.name),
                      secondary: Text('+${rupees(a.price)}'),
                      onChanged: (on) => setState(() => on! ? _addOnIds.add(a.id) : _addOnIds.remove(a.id)),
                    ),
                ],
                if (item.jainAvailable)
                  SwitchListTile(
                    value: _jain,
                    contentPadding: EdgeInsets.zero,
                    activeTrackColor: AppColors.green,
                    title: const Text('Make it Jain'),
                    subtitle: const Text('No onion, no garlic'),
                    onChanged: (v) => setState(() => _jain = v),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: AppColors.divider)),
              ),
              child: Row(
                children: [
                  _QtyStepper(
                    qty: _qty,
                    onChanged: (q) => setState(() => _qty = q),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: FilledButton(
                        onPressed: item.isAvailable ? _addToCart : null,
                        child: Text(
                          'Add  •  ${rupees(_unitPrice * _qty)}',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 4),
        child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      );
}

class _QtyStepper extends StatelessWidget {
  const _QtyStepper({required this.qty, required this.onChanged});
  final int qty;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.green),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.remove, color: AppColors.green),
            onPressed: qty > 1 ? () => onChanged(qty - 1) : null,
          ),
          Text('$qty', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          IconButton(
            icon: const Icon(Icons.add, color: AppColors.green),
            onPressed: qty < 20 ? () => onChanged(qty + 1) : null,
          ),
        ],
      ),
    );
  }
}
