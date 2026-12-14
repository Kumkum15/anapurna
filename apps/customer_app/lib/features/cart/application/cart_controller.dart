import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../menu/data/menu_models.dart';

/// One line in the cart. Prices here are for display only; the server re-prices at checkout.
class CartLine {
  final int menuItemId;
  final String name;
  final String? imageUrl;
  final int? variantId;
  final String variantName;
  final List<AddOn> addOns;
  final bool isJain;
  final double unitPrice;
  final int quantity;

  const CartLine({
    required this.menuItemId,
    required this.name,
    required this.imageUrl,
    required this.variantId,
    required this.variantName,
    required this.addOns,
    required this.isJain,
    required this.unitPrice,
    required this.quantity,
  });

  /// Same dish + same choices = same line (quantities are merged).
  String get key {
    final ids = addOns.map((a) => a.id).toList()..sort();
    return '$menuItemId|${variantId ?? ''}|${ids.join(',')}|$isJain';
  }

  double get lineTotal => unitPrice * quantity;

  String get optionsSummary => [
        if (variantName.isNotEmpty) variantName,
        ...addOns.map((a) => a.name),
        if (isJain) 'Jain',
      ].join(' • ');

  CartLine copyWith({int? quantity}) => CartLine(
        menuItemId: menuItemId,
        name: name,
        imageUrl: imageUrl,
        variantId: variantId,
        variantName: variantName,
        addOns: addOns,
        isJain: isJain,
        unitPrice: unitPrice,
        quantity: quantity ?? this.quantity,
      );

  /// Payload for /api/orders/quote/ and /api/orders/.
  Map<String, dynamic> toApi() => {
        'menu_item': menuItemId,
        'variant': ?variantId,
        'add_ons': addOns.map((a) => a.id).toList(),
        'quantity': quantity,
        'is_jain': isJain,
      };

  Map<String, dynamic> toJson() => {
        'menu_item': menuItemId,
        'name': name,
        'image': imageUrl,
        'variant': variantId,
        'variant_name': variantName,
        'add_ons': addOns.map((a) => {'id': a.id, 'name': a.name, 'price': a.price}).toList(),
        'is_jain': isJain,
        'unit_price': unitPrice,
        'quantity': quantity,
      };

  factory CartLine.fromJson(Map<String, dynamic> j) => CartLine(
        menuItemId: j['menu_item'] as int,
        name: j['name'] as String,
        imageUrl: j['image'] as String?,
        variantId: j['variant'] as int?,
        variantName: j['variant_name'] as String? ?? '',
        addOns: (j['add_ons'] as List).map((e) => AddOn.fromJson(e as Map<String, dynamic>)).toList(),
        isJain: j['is_jain'] as bool? ?? false,
        unitPrice: (j['unit_price'] as num).toDouble(),
        quantity: j['quantity'] as int,
      );
}

class CartController extends Notifier<List<CartLine>> {
  static const _prefsKey = 'cart_v1';
  static const maxQty = 20;

  @override
  List<CartLine> build() {
    _restore();
    return const [];
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || state.isNotEmpty) return;
      state = (jsonDecode(raw) as List).map((e) => CartLine.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      // Corrupt/old cart data: start fresh.
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(state.map((l) => l.toJson()).toList()));
  }

  void _set(List<CartLine> lines) {
    state = lines;
    _persist();
  }

  void add(CartLine line) {
    final i = state.indexWhere((l) => l.key == line.key);
    if (i == -1) {
      _set([...state, line]);
    } else {
      final merged = state[i].copyWith(quantity: (state[i].quantity + line.quantity).clamp(1, maxQty));
      _set([...state]..[i] = merged);
    }
  }

  void setQuantity(String key, int qty) {
    if (qty <= 0) {
      _set(state.where((l) => l.key != key).toList());
    } else {
      _set([for (final l in state) l.key == key ? l.copyWith(quantity: qty.clamp(1, maxQty)) : l]);
    }
  }

  /// Total quantity of a dish across all its variants/options (for the menu card stepper).
  int quantityOf(int menuItemId) =>
      state.where((l) => l.menuItemId == menuItemId).fold(0, (s, l) => s + l.quantity);

  void clear() => _set(const []);
}

final cartProvider = NotifierProvider<CartController, List<CartLine>>(CartController.new);

final cartCountProvider = Provider<int>((ref) => ref.watch(cartProvider).fold(0, (s, l) => s + l.quantity));

final cartSubtotalProvider = Provider<double>((ref) => ref.watch(cartProvider).fold(0.0, (s, l) => s + l.lineTotal));
