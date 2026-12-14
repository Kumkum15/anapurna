import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../data/address_repository.dart';

/// Bottom sheet to choose a saved delivery address or add a new one.
Future<void> showAddressPicker(BuildContext context) => showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.offWhite,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => const _AddressPicker(),
    );

class _AddressPicker extends ConsumerWidget {
  const _AddressPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final addresses = ref.watch(addressesProvider).value ?? const <Address>[];
    final selected = ref.watch(selectedAddressIdProvider);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Text('Deliver to', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final a in addresses)
                    ListTile(
                      leading: Icon(
                        a.label == 'work' ? Icons.work_outline : (a.label == 'home' ? Icons.home_outlined : Icons.place_outlined),
                        color: AppColors.green,
                      ),
                      title: Text(a.labelDisplay, style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(
                        '${a.shortText}\n${a.distanceKm.toStringAsFixed(1)} km away${a.isDeliverable ? '' : ' • not deliverable'}',
                      ),
                      isThreeLine: true,
                      enabled: a.isDeliverable,
                      trailing: a.id == selected ? const Icon(Icons.check_circle, color: AppColors.green) : null,
                      onTap: () {
                        ref.read(selectedAddressIdProvider.notifier).select(a.id);
                        Navigator.pop(context);
                      },
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: OutlinedButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Add new address'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () {
                  Navigator.pop(context);
                  context.push('/addresses/new');
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
