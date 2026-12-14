import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../auth/application/auth_controller.dart';

double _d(dynamic v) => v is num ? v.toDouble() : double.parse(v.toString());

class Address {
  final int id;
  final String label;
  final String line1;
  final String line2;
  final String landmark;
  final String city;
  final String pincode;
  final double latitude;
  final double longitude;
  final bool isDefault;
  final double distanceKm;
  final bool isDeliverable;

  const Address({
    required this.id,
    required this.label,
    required this.line1,
    required this.line2,
    required this.landmark,
    required this.city,
    required this.pincode,
    required this.latitude,
    required this.longitude,
    required this.isDefault,
    required this.distanceKm,
    required this.isDeliverable,
  });

  String get labelDisplay => switch (label) { 'home' => 'Home', 'work' => 'Work', _ => 'Other' };

  String get shortText => [line1, line2, if (landmark.isNotEmpty) 'Near $landmark', '$city $pincode']
      .where((s) => s.trim().isNotEmpty)
      .join(', ');

  factory Address.fromJson(Map<String, dynamic> j) => Address(
        id: j['id'] as int,
        label: j['label'] as String? ?? 'home',
        line1: j['line1'] as String,
        line2: j['line2'] as String? ?? '',
        landmark: j['landmark'] as String? ?? '',
        city: j['city'] as String? ?? '',
        pincode: j['pincode'] as String? ?? '',
        latitude: _d(j['latitude']),
        longitude: _d(j['longitude']),
        isDefault: j['is_default'] as bool? ?? false,
        distanceKm: _d(j['distance_km'] ?? 0),
        isDeliverable: j['is_deliverable'] as bool? ?? true,
      );
}

class RestaurantInfo {
  final String name;
  final String address;
  final double latitude;
  final double longitude;
  final double radiusKm;
  final bool isOpenNow;
  final bool codEnabled;
  final bool onlinePaymentEnabled;
  final String phone;

  const RestaurantInfo({
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
    required this.radiusKm,
    required this.isOpenNow,
    required this.codEnabled,
    required this.onlinePaymentEnabled,
    required this.phone,
  });

  factory RestaurantInfo.fromJson(Map<String, dynamic> j) => RestaurantInfo(
        name: j['name'] as String,
        address: j['address'] as String? ?? '',
        latitude: _d(j['latitude']),
        longitude: _d(j['longitude']),
        radiusKm: _d(j['delivery_radius_km']),
        isOpenNow: j['is_open_now'] as bool? ?? true,
        codEnabled: j['cod_enabled'] as bool? ?? true,
        onlinePaymentEnabled: j['online_payment_enabled'] as bool? ?? false,
        phone: j['phone'] as String? ?? '',
      );
}

class AddressRepository {
  AddressRepository(this._dio);
  final Dio _dio;

  Future<List<Address>> list() async {
    final res = await _dio.get<List<dynamic>>('auth/addresses/');
    return res.data!.map((e) => Address.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<Address> create(Map<String, dynamic> data) async {
    final res = await _dio.post<Map<String, dynamic>>('auth/addresses/', data: data);
    return Address.fromJson(res.data!);
  }

  Future<void> delete(int id) => _dio.delete('auth/addresses/$id/');

  Future<RestaurantInfo> restaurant() async {
    final res = await _dio.get<Map<String, dynamic>>('restaurant/');
    return RestaurantInfo.fromJson(res.data!);
  }
}

final addressRepositoryProvider = Provider((ref) => AddressRepository(ref.watch(dioProvider)));

final restaurantInfoProvider = FutureProvider<RestaurantInfo>(
  (ref) => ref.watch(addressRepositoryProvider).restaurant(),
);

/// Saved addresses of the signed-in user (empty when signed out).
final addressesProvider = FutureProvider<List<Address>>((ref) async {
  if (!ref.watch(isLoggedInProvider)) return const [];
  return ref.watch(addressRepositoryProvider).list();
});

/// Address chosen for checkout. Defaults to the user's default address.
class SelectedAddressId extends Notifier<int?> {
  @override
  int? build() {
    final list = ref.watch(addressesProvider).value ?? const [];
    if (list.isEmpty) return null;
    return list.firstWhere((a) => a.isDefault, orElse: () => list.first).id;
  }

  void select(int id) => state = id;
}

final selectedAddressIdProvider = NotifierProvider<SelectedAddressId, int?>(SelectedAddressId.new);

final selectedAddressProvider = Provider<Address?>((ref) {
  final id = ref.watch(selectedAddressIdProvider);
  final list = ref.watch(addressesProvider).value ?? const [];
  for (final a in list) {
    if (a.id == id) return a;
  }
  return null;
});
