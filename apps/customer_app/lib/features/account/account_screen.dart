import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../address/data/address_repository.dart';
import '../auth/application/auth_controller.dart';

class AccountScreen extends ConsumerWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).value;
    final addresses = ref.watch(addressesProvider).value ?? const <Address>[];

    if (user == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Account')),
        body: Center(
          child: FilledButton(
            onPressed: () => context.push('/login?from=/account'),
            child: const Text('Log in / Sign up'),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.all(16),
              leading: CircleAvatar(
                radius: 26,
                backgroundColor: AppColors.green,
                child: Text(
                  user.name.isEmpty ? '?' : user.name[0].toUpperCase(),
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                ),
              ),
              title: Text(user.name.isEmpty ? 'Hello!' : user.name,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              subtitle: Text('+91 ${user.phone}'),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.receipt_long_outlined, color: AppColors.green),
                  title: const Text('My orders'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/orders'),
                ),
                const Divider(height: 1),
                ExpansionTile(
                  leading: const Icon(Icons.location_on_outlined, color: AppColors.green),
                  title: Text('Saved addresses (${addresses.length})'),
                  children: [
                    for (final a in addresses)
                      ListTile(
                        dense: true,
                        title: Text(a.labelDisplay, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(a.shortText),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: 'Delete',
                          onPressed: () async {
                            await ref.read(addressRepositoryProvider).delete(a.id);
                            ref.invalidate(addressesProvider);
                          },
                        ),
                      ),
                    ListTile(
                      leading: const Icon(Icons.add, color: AppColors.green),
                      title: const Text('Add address', style: TextStyle(color: AppColors.green, fontWeight: FontWeight.w700)),
                      onTap: () => context.push('/addresses/new'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            icon: const Icon(Icons.logout),
            label: const Text('Log out'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () async {
              await ref.read(authControllerProvider.notifier).logout();
              if (context.mounted) context.go('/');
            },
          ),
          const SizedBox(height: 24),
          const Center(
            child: Text('Anapurna Pure Veg • Kothrud, Pune', style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
