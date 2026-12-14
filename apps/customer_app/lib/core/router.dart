import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/account/account_screen.dart';
import '../features/address/presentation/add_address_screen.dart';
import '../features/auth/application/auth_controller.dart';
import '../features/auth/presentation/login_screen.dart';
import '../features/cart/presentation/cart_screen.dart';
import '../features/menu/presentation/menu_screen.dart';
import '../features/orders/presentation/order_tracking_screen.dart';
import '../features/orders/presentation/orders_screen.dart';

/// Screens that need a signed-in user. Others (menu, cart) work signed out.
const _protected = ['/orders', '/addresses'];

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const MenuScreen()),
      GoRoute(path: '/login', builder: (_, s) => LoginScreen(redirectTo: s.uri.queryParameters['from'])),
      GoRoute(path: '/cart', builder: (_, _) => const CartScreen()),
      GoRoute(path: '/account', builder: (_, _) => const AccountScreen()),
      GoRoute(path: '/addresses/new', builder: (_, _) => const AddAddressScreen()),
      GoRoute(path: '/orders', builder: (_, _) => const OrdersScreen()),
      GoRoute(
        path: '/orders/:id',
        builder: (_, s) => OrderTrackingScreen(orderId: int.parse(s.pathParameters['id']!)),
      ),
    ],
    redirect: (context, state) {
      final auth = ref.read(authControllerProvider);
      if (auth.isLoading) return null;
      final loggedIn = auth.value != null;
      final path = state.uri.path;
      if (!loggedIn && _protected.any(path.startsWith)) {
        return '/login?from=${Uri.encodeComponent(state.uri.toString())}';
      }
      return null;
    },
  );
  // Re-check redirects when the user logs in/out or the session expires.
  ref.listen(authControllerProvider, (_, _) => router.refresh());
  ref.onDispose(router.dispose);
  return router;
});
