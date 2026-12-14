import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../data/address_repository.dart';

/// Move the map so the pin sits on your building, then fill in the flat/house details.
class AddAddressScreen extends ConsumerStatefulWidget {
  const AddAddressScreen({super.key});

  @override
  ConsumerState<AddAddressScreen> createState() => _AddAddressScreenState();
}

class _AddAddressScreenState extends ConsumerState<AddAddressScreen> {
  final _map = MapController();
  final _form = GlobalKey<FormState>();
  final _line1 = TextEditingController();
  final _line2 = TextEditingController();
  final _landmark = TextEditingController();
  final _pincode = TextEditingController();
  String _label = 'home';
  LatLng? _pin;
  bool _locating = false;
  bool _saving = false;

  static const _distance = Distance();

  @override
  void dispose() {
    _line1.dispose();
    _line2.dispose();
    _landmark.dispose();
    _pincode.dispose();
    super.dispose();
  }

  Future<void> _useMyLocation() async {
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _toast('Please turn on location (GPS).');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        _toast('Location permission denied. Move the map to your location instead.');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)),
      );
      final here = LatLng(pos.latitude, pos.longitude);
      _map.move(here, 17);
      setState(() => _pin = here);
    } catch (_) {
      _toast('Could not get your location. Move the map to your location instead.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _toast(String msg) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _save(RestaurantInfo r) async {
    if (!_form.currentState!.validate() || _pin == null) return;
    setState(() => _saving = true);
    try {
      final created = await ref.read(addressRepositoryProvider).create({
        'label': _label,
        'line1': _line1.text.trim(),
        'line2': _line2.text.trim(),
        'landmark': _landmark.text.trim(),
        'city': 'Pune',
        'pincode': _pincode.text.trim(),
        'latitude': _pin!.latitude.toStringAsFixed(6),
        'longitude': _pin!.longitude.toStringAsFixed(6),
      });
      ref.invalidate(addressesProvider);
      await ref.read(addressesProvider.future);
      ref.read(selectedAddressIdProvider.notifier).select(created.id);
      if (mounted) context.pop(created.id);
    } catch (e) {
      _toast(friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(restaurantInfoProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Add delivery address')),
      body: info.when(
        loading: () => const Center(child: CircularProgressIndicator(color: AppColors.green)),
        error: (e, _) => Center(child: Text(friendlyError(e))),
        data: (r) {
          final restaurant = LatLng(r.latitude, r.longitude);
          final pin = _pin ?? restaurant;
          final km = _distance.as(LengthUnit.Meter, restaurant, pin) / 1000;
          final inside = km <= r.radiusKm;
          return Column(
            children: [
              SizedBox(
                height: 300,
                child: Stack(
                  children: [
                    FlutterMap(
                      mapController: _map,
                      options: MapOptions(
                        initialCenter: restaurant,
                        initialZoom: 14,
                        onPositionChanged: (camera, hasGesture) {
                          if (hasGesture) setState(() => _pin = camera.center);
                        },
                      ),
                      children: [
                        TileLayer(
                          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'com.anapurnapureveg.customer',
                        ),
                        CircleLayer(circles: [
                          CircleMarker(
                            point: restaurant,
                            radius: r.radiusKm * 1000,
                            useRadiusInMeter: true,
                            color: AppColors.green.withValues(alpha: 0.06),
                            borderColor: AppColors.green.withValues(alpha: 0.5),
                            borderStrokeWidth: 2,
                          ),
                        ]),
                        MarkerLayer(markers: [
                          Marker(
                            point: restaurant,
                            width: 36,
                            height: 36,
                            child: const CircleAvatar(
                              backgroundColor: AppColors.green,
                              child: Icon(Icons.storefront, color: Colors.white, size: 18),
                            ),
                          ),
                        ]),
                        SimpleAttributionLayer(
                          builder: (_) => const Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 11)),
                        ),
                      ],
                    ),
                    // Fixed pin in the centre of the map: the user moves the map underneath it.
                    const IgnorePointer(
                      child: Center(
                        child: Padding(
                          padding: EdgeInsets.only(bottom: 40),
                          child: Icon(Icons.location_on, size: 48, color: Color(0xFFD32F2F)),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      bottom: 28,
                      child: FloatingActionButton.small(
                        heroTag: 'locate',
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.green,
                        onPressed: _locating ? null : _useMyLocation,
                        child: _locating
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.my_location),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: double.infinity,
                color: inside ? AppColors.greenLight : const Color(0xFFFFEBEE),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text(
                  _pin == null
                      ? 'Move the map or tap ◎ to set your location'
                      : inside
                          ? '✓ We deliver here • ${km.toStringAsFixed(1)} km from the restaurant'
                          : '✕ Outside our ${r.radiusKm.toStringAsFixed(0)} km delivery area (${km.toStringAsFixed(1)} km)',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: inside ? AppColors.greenDark : const Color(0xFFC62828),
                  ),
                ),
              ),
              Expanded(
                child: Form(
                  key: _form,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _field(_line1, 'Flat / house no. / building *', required: true),
                      _field(_line2, 'Area / street'),
                      _field(_landmark, 'Landmark (optional)'),
                      _field(
                        _pincode,
                        'Pincode *',
                        keyboard: TextInputType.number,
                        formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                        validator: (v) => RegExp(r'^\d{6}$').hasMatch(v ?? '') ? null : 'Enter 6-digit pincode',
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final (value, text, icon) in const [
                            ('home', 'Home', Icons.home_outlined),
                            ('work', 'Work', Icons.work_outline),
                            ('other', 'Other', Icons.place_outlined),
                          ])
                            ChoiceChip(
                              avatar: Icon(icon, size: 18, color: _label == value ? Colors.white : AppColors.green),
                              label: Text(text),
                              selected: _label == value,
                              showCheckmark: false,
                              labelStyle: TextStyle(color: _label == value ? Colors.white : AppColors.textDark),
                              onSelected: (_) => setState(() => _label = value),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton(
                      onPressed: _pin != null && inside && !_saving ? () => _save(r) : null,
                      child: _saving
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                          : const Text('Save address', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _field(
    TextEditingController c,
    String label, {
    bool required = false,
    TextInputType? keyboard,
    List<TextInputFormatter>? formatters,
    String? Function(String?)? validator,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          controller: c,
          keyboardType: keyboard,
          inputFormatters: formatters,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: label),
          validator: validator ?? (required ? (v) => (v ?? '').trim().isEmpty ? 'Required' : null : null),
        ),
      );
}
