import 'package:customer_app/features/auth/application/auth_controller.dart';
import 'package:customer_app/features/auth/data/auth_repository.dart';
import 'package:customer_app/features/cart/application/cart_controller.dart';
import 'package:customer_app/features/menu/data/menu_models.dart';
import 'package:customer_app/features/menu/data/menu_repository.dart';
import 'package:customer_app/features/menu/presentation/menu_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

MenuItem _item(int id, String name, String category, {bool bestseller = false}) => MenuItem.fromJson({
      'id': id,
      'name': name,
      'slug': name.toLowerCase().replaceAll(' ', '-'),
      'category': category,
      'description': '$name description',
      'price': '120.00',
      'image': null,
      'spice_level': 1,
      'jain_available': false,
      'is_bestseller': bestseller,
      'is_available': true,
      'prep_time_minutes': 15,
      'variants': [
        {'id': 1, 'name': 'Half', 'price': '90.00', 'is_default': false},
        {'id': 2, 'name': 'Full', 'price': '120.00', 'is_default': true},
      ],
      'add_ons': [
        {'id': 7, 'name': 'Extra Butter', 'price': '15.00'},
      ],
    });

/// Signed-out user, without touching secure storage.
class _SignedOut extends AuthController {
  @override
  Future<AppUser?> build() async => null;
}

CartLine _line({int item = 1, int? variant = 2, List<AddOn> addOns = const [], int qty = 1, double price = 120}) =>
    CartLine(
      menuItemId: item,
      name: 'Dal Makhani',
      imageUrl: null,
      variantId: variant,
      variantName: variant == null ? '' : 'Full',
      addOns: addOns,
      isJain: false,
      unitPrice: price,
      quantity: qty,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('MenuItem parses API JSON and computes starting price', () {
    final item = _item(1, 'Dal Makhani', 'main-course');
    expect(item.price, 120.0);
    expect(item.variants.length, 2);
    expect(item.startingPrice, 90.0);
    expect(item.addOns.single.price, 15.0);
  });

  group('Cart', () {
    test('merges identical lines, keeps different options separate', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final cart = c.read(cartProvider.notifier);
      cart.add(_line(qty: 1));
      cart.add(_line(qty: 2));
      cart.add(_line(variant: 1, price: 90));
      cart.add(_line(addOns: const [AddOn(id: 7, name: 'Extra Butter', price: 15)], price: 135));

      final lines = c.read(cartProvider);
      expect(lines.length, 3);
      expect(lines.first.quantity, 3);
      expect(c.read(cartCountProvider), 5);
      expect(c.read(cartSubtotalProvider), 3 * 120 + 90 + 135);
    });

    test('quantity 0 removes the line and API payload has no prices', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final cart = c.read(cartProvider.notifier);
      cart.add(_line(addOns: const [AddOn(id: 7, name: 'Extra Butter', price: 15)], qty: 2));
      final line = c.read(cartProvider).single;

      expect(line.toApi(), {'menu_item': 1, 'variant': 2, 'add_ons': [7], 'quantity': 2, 'is_jain': false});
      cart.setQuantity(line.key, 0);
      expect(c.read(cartProvider), isEmpty);
    });

    test('cart survives an app restart', () async {
      final c1 = ProviderContainer();
      c1.read(cartProvider.notifier).add(_line(qty: 2));
      await Future<void>.delayed(Duration.zero);
      c1.dispose();

      final c2 = ProviderContainer();
      addTearDown(c2.dispose);
      c2.read(cartProvider);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(c2.read(cartProvider).single.quantity, 2);
    });
  });

  testWidgets('Menu screen filters by category and shows cart bar', (tester) async {
    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_SignedOut.new),
          categoriesProvider.overrideWith((ref) async => const [
                Category(id: 1, name: 'Main Course', slug: 'main-course'),
                Category(id: 2, name: 'Desserts', slug: 'desserts'),
              ]),
          menuItemsProvider.overrideWith((ref) async => [
                _item(1, 'Dal Makhani', 'main-course', bestseller: true),
                _item(2, 'Gulab Jamun', 'desserts'),
              ]),
        ],
        child: Consumer(builder: (context, ref, _) {
          container = ProviderScope.containerOf(context);
          return const MaterialApp(home: MenuScreen());
        }),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Dal Makhani'), findsOneWidget);
    expect(find.text('Gulab Jamun'), findsOneWidget);
    expect(find.text('Bestseller'), findsOneWidget);
    expect(find.text('View cart'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Desserts'));
    await tester.pumpAndSettle();
    expect(find.text('Dal Makhani'), findsNothing);
    expect(find.text('Gulab Jamun'), findsOneWidget);

    container.read(cartProvider.notifier).add(_line(qty: 2));
    await tester.pumpAndSettle();
    expect(find.text('View cart'), findsOneWidget);
    expect(find.text('2 items'), findsOneWidget);
    expect(find.text('₹240'), findsOneWidget);
  });
}
