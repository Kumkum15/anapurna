import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/env.dart';
import '../storage/token_storage.dart';

final dioProvider = Provider<Dio>((ref) {
  final tokens = ref.watch(tokenStorageProvider);
  final options = BaseOptions(
    baseUrl: '${Env.apiBaseUrl}/api/',
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
    headers: {'Accept': 'application/json'},
  );
  final dio = Dio(options);
  dio.interceptors.add(_AuthInterceptor(tokens, dio, Dio(options)));
  return dio;
});

/// Adds `Authorization: Bearer <access>` and, on 401, refreshes the token once and retries.
/// Queued so parallel requests wait for a single refresh instead of each refreshing.
class _AuthInterceptor extends QueuedInterceptor {
  _AuthInterceptor(this._tokens, this._dio, this._refreshDio);

  final TokenStorage _tokens;
  final Dio _dio;
  final Dio _refreshDio; // separate client so refresh calls don't loop through this interceptor

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final access = await _tokens.accessToken;
    if (access != null) options.headers['Authorization'] = 'Bearer $access';
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final req = err.requestOptions;
    final refresh = await _tokens.refreshToken;
    if (err.response?.statusCode != 401 || refresh == null || req.extra['retried'] == true) {
      return handler.next(err);
    }
    try {
      final res = await _refreshDio.post<Map<String, dynamic>>('auth/token/refresh/', data: {'refresh': refresh});
      await _tokens.save(access: res.data!['access'] as String, refresh: res.data!['refresh'] as String?);
      req.extra['retried'] = true;
      req.headers['Authorization'] = 'Bearer ${res.data!['access']}';
      handler.resolve(await _dio.fetch(req));
    } on DioException {
      await _tokens.clear(expired: true);
      handler.next(err);
    }
  }
}

/// Turns errors into short, user-friendly messages. Uses the server's `detail` when present.
String friendlyError(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map) {
      final detail = data['detail'] ?? data['non_field_errors'] ?? data.values.firstOrNull;
      final msg = detail is List ? detail.firstOrNull : detail;
      if (msg is String && msg.isNotEmpty) return msg;
      if (msg is Map && msg.values.isNotEmpty) return msg.values.first.toString();
    }
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
        return 'The server is taking too long. Please try again.';
      case DioExceptionType.connectionError:
        return 'Cannot reach the server. Check your internet connection.';
      default:
        return 'Something went wrong (${error.response?.statusCode ?? 'network'}).';
    }
  }
  return 'Something went wrong.';
}
