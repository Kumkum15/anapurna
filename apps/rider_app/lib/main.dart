import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'state/providers.dart';

void main() {
  runApp(const ProviderScope(child: RiderApp()));
}

class RiderApp extends ConsumerWidget {
  const RiderApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(riderAuthProvider);
    return MaterialApp(
      title: 'Anapurna Rider',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: auth.when(
        loading: () => const Scaffold(body: Center(child: CircularProgressIndicator(color: AppColors.green))),
        error: (_, _) => const LoginScreen(),
        data: (rider) => rider == null ? const LoginScreen() : const HomeScreen(),
      ),
    );
  }
}
