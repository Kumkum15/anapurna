import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/config/env.dart';
import '../core/network/api_client.dart';
import '../core/storage/token_storage.dart';

double _d(dynamic v) => v == null ? 0 : (v is num ? v.toDouble() : double.parse(v.toString()));

class RiderProfile {
  final int id;
  final String name;
  final String phone;
  final String vehicleNumber;
  final bool isOnDuty;

  const RiderProfile({required this.id, required this.name, required this.phone, required this.vehicleNumber, required this.isOnDuty});

  factory RiderProfile.fromJson(Map<String, dynamic> j) => RiderProfile(
        id: j['id'] as int,
        name: j['name'] as String? ?? '',
        phone: j['phone'] as String,
        vehicleNumber: j['vehicle_number'] as String? ?? '',
        isOnDuty: j['is_on_duty'] as bool? ?? false,
      );
}

class DeliveryItem {
  final String name;
  final String options;
  final int quantity;
  const DeliveryItem(this.name, this.options, this.quantity);
}

class DeliveryOrder {
  final int id;
  final String orderNumber;
  final String status;
  final String statusDisplay;
  final List<DeliveryItem> items;
  final double total;
  final bool isCod;
  final String paymentStatus;
  final String customerName;
  final String customerPhone;
  final String address;
  final double lat;
  final double lng;
  final double distanceKm;
  final String instructions;
  final DateTime createdAt;
  final DateTime? deliveredAt;

  const DeliveryOrder({
    required this.id,
    required this.orderNumber,
    required this.status,
    required this.statusDisplay,
    required this.items,
    required this.total,
    required this.isCod,
    required this.paymentStatus,
    required this.customerName,
    required this.customerPhone,
    required this.address,
    required this.lat,
    required this.lng,
    required this.distanceKm,
    required this.instructions,
    required this.createdAt,
    required this.deliveredAt,
  });

  /// Cash the rider must collect at the door (0 for prepaid orders).
  double get cashToCollect => isCod && paymentStatus != 'paid' ? total : 0;

  int get itemCount => items.fold(0, (s, i) => s + i.quantity);

  factory DeliveryOrder.fromJson(Map<String, dynamic> j) => DeliveryOrder(
        id: j['id'] as int,
        orderNumber: j['order_number'] as String,
        status: j['status'] as String,
        statusDisplay: j['status_display'] as String? ?? '',
        items: [
          for (final i in (j['items'] as List? ?? []))
            DeliveryItem(
              (i as Map)['name'] as String,
              [
                if ((i['variant_name'] as String? ?? '').isNotEmpty) i['variant_name'],
                ...((i['add_ons'] as List? ?? []).map((a) => (a as Map)['name'])),
                if (i['is_jain'] == true) 'Jain',
              ].join(' • '),
              i['quantity'] as int,
            ),
        ],
        total: _d(j['total']),
        isCod: j['payment_method'] == 'cod',
        paymentStatus: j['payment_status'] as String? ?? 'pending',
        customerName: j['customer_name'] as String? ?? '',
        customerPhone: j['customer_phone'] as String? ?? '',
        address: j['delivery_address'] as String? ?? '',
        lat: _d(j['delivery_latitude']),
        lng: _d(j['delivery_longitude']),
        distanceKm: _d(j['distance_km']),
        instructions: j['instructions'] as String? ?? '',
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
        deliveredAt: j['delivered_at'] == null ? null : DateTime.parse(j['delivered_at'] as String).toLocal(),
      );
}

class Dashboard {
  final List<DeliveryOrder> active;
  final List<DeliveryOrder> deliveredToday;
  final double cashCollectedToday;
  const Dashboard(this.active, this.deliveredToday, this.cashCollectedToday);
}

class RiderRepository {
  RiderRepository(this._dio, this._tokens);
  final Dio _dio;
  final TokenStorage _tokens;

  /// Phone + password login. Only accounts with the rider role may use this app.
  Future<RiderProfile> login(String phone, String password) async {
    final res = await _dio.post<Map<String, dynamic>>('auth/token/', data: {'phone': phone, 'password': password});
    await _tokens.save(access: res.data!['access'] as String, refresh: res.data!['refresh'] as String);
    try {
      return await me();
    } on DioException catch (e) {
      await _tokens.clear();
      if (e.response?.statusCode == 403) throw Exception('This app is for Anapurna delivery riders only.');
      rethrow;
    }
  }

  Future<RiderProfile?> restore() async {
    if (await _tokens.accessToken == null) return null;
    try {
      return await me();
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 || e.response?.statusCode == 403) {
        await _tokens.clear();
        return null;
      }
      rethrow;
    }
  }

  Future<RiderProfile> me() async => RiderProfile.fromJson((await _dio.get<Map<String, dynamic>>('rider/me/')).data!);

  Future<RiderProfile> setDuty(bool onDuty) async =>
      RiderProfile.fromJson((await _dio.post<Map<String, dynamic>>('rider/duty/', data: {'on_duty': onDuty})).data!);

  Future<Dashboard> dashboard() async {
    final d = (await _dio.get<Map<String, dynamic>>('rider/orders/')).data!;
    List<DeliveryOrder> parse(String k) => (d[k] as List).map((e) => DeliveryOrder.fromJson(e as Map<String, dynamic>)).toList();
    return Dashboard(parse('active'), parse('delivered_today'), _d(d['cash_collected_today']));
  }

  Future<void> pickup(int orderId) => _dio.post('rider/orders/$orderId/pickup/');

  Future<void> deliver(int orderId, {required bool cashCollected}) =>
      _dio.post('rider/orders/$orderId/deliver/', data: {'cash_collected': cashCollected});

  Future<void> sendLocation(double lat, double lng) =>
      _dio.post('rider/location/', data: {'latitude': lat, 'longitude': lng});

  Future<void> logout() => _tokens.clear();

  /// Live events (new assignment, order ready...). Reconnects with back-off.
  Stream<Map<String, dynamic>> live() async* {
    var delay = const Duration(seconds: 1);
    while (true) {
      WebSocketChannel? channel;
      try {
        final token = await _tokens.accessToken;
        if (token == null) return;
        channel = WebSocketChannel.connect(Uri.parse('${Env.wsBaseUrl}/ws/rider/?token=$token'));
        await channel.ready;
        delay = const Duration(seconds: 1);
        await for (final msg in channel.stream) {
          yield jsonDecode(msg as String) as Map<String, dynamic>;
        }
      } catch (_) {
        // reconnect below
      } finally {
        await channel?.sink.close();
      }
      await Future<void>.delayed(delay);
      if (delay < const Duration(seconds: 30)) delay *= 2;
    }
  }
}

final riderRepositoryProvider = Provider((ref) => RiderRepository(ref.watch(dioProvider), ref.watch(tokenStorageProvider)));
