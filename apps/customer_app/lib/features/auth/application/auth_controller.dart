import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/token_storage.dart';
import '../data/auth_repository.dart';

/// Logged-in user, or null when signed out. Restores the session from secure storage on start.
class AuthController extends AsyncNotifier<AppUser?> {
  @override
  Future<AppUser?> build() async {
    final sub = ref.read(tokenStorageProvider).onSessionExpired.listen((_) => state = const AsyncData(null));
    ref.onDispose(sub.cancel);
    try {
      return await ref.read(authRepositoryProvider).currentUser();
    } catch (_) {
      return null; // offline at start-up: treat as signed out for now, menu still works
    }
  }

  Future<OtpRequestResult> requestOtp(String phone) => ref.read(authRepositoryProvider).requestOtp(phone);

  /// Returns true when the user still needs to enter their name.
  Future<bool> verifyOtp(String phone, String code) async {
    final result = await ref.read(authRepositoryProvider).verifyOtp(phone, code);
    state = AsyncData(result.user);
    return result.isNew || result.user.name.isEmpty;
  }

  Future<void> updateName(String name) async {
    final user = await ref.read(authRepositoryProvider).updateProfile(name: name);
    state = AsyncData(user);
  }

  Future<void> logout() async {
    await ref.read(authRepositoryProvider).logout();
    state = const AsyncData(null);
  }
}

final authControllerProvider = AsyncNotifierProvider<AuthController, AppUser?>(AuthController.new);

/// Convenience: true when signed in.
final isLoggedInProvider = Provider<bool>((ref) => ref.watch(authControllerProvider).value != null);
