import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/storage/token_storage.dart';

class AppUser {
  final int id;
  final String phone;
  final String name;
  final String email;

  const AppUser({required this.id, required this.phone, required this.name, required this.email});

  factory AppUser.fromJson(Map<String, dynamic> j) => AppUser(
        id: j['id'] as int,
        phone: j['phone'] as String,
        name: j['name'] as String? ?? '',
        email: j['email'] as String? ?? '',
      );
}

class OtpRequestResult {
  /// Only filled by the dev server (DEBUG=True) so you can log in without SMS.
  final String? debugOtp;
  const OtpRequestResult(this.debugOtp);
}

class VerifyResult {
  final AppUser user;
  final bool isNew;
  const VerifyResult(this.user, this.isNew);
}

class AuthRepository {
  AuthRepository(this._dio, this._tokens);
  final Dio _dio;
  final TokenStorage _tokens;

  Future<OtpRequestResult> requestOtp(String phone) async {
    final res = await _dio.post<Map<String, dynamic>>('auth/otp/request/', data: {'phone': phone});
    return OtpRequestResult(res.data?['debug_otp'] as String?);
  }

  Future<VerifyResult> verifyOtp(String phone, String code) async {
    final res = await _dio.post<Map<String, dynamic>>('auth/otp/verify/', data: {'phone': phone, 'code': code});
    final d = res.data!;
    await _tokens.save(access: d['access'] as String, refresh: d['refresh'] as String);
    return VerifyResult(AppUser.fromJson(d['user'] as Map<String, dynamic>), d['is_new'] as bool);
  }

  Future<AppUser?> currentUser() async {
    if (await _tokens.accessToken == null) return null;
    try {
      final res = await _dio.get<Map<String, dynamic>>('auth/me/');
      return AppUser.fromJson(res.data!);
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        await _tokens.clear();
        return null;
      }
      rethrow;
    }
  }

  Future<AppUser> updateProfile({String? name, String? email}) async {
    final res = await _dio.patch<Map<String, dynamic>>('auth/me/', data: {
      'name': ?name,
      'email': ?email,
    });
    return AppUser.fromJson(res.data!);
  }

  Future<void> logout() => _tokens.clear();
}

final authRepositoryProvider = Provider(
  (ref) => AuthRepository(ref.watch(dioProvider), ref.watch(tokenStorageProvider)),
);
