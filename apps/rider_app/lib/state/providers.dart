import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../core/storage/token_storage.dart';
import '../data/rider_repository.dart';

/// Signed-in rider (null when signed out).
class RiderAuth extends AsyncNotifier<RiderProfile?> {
  @override
  Future<RiderProfile?> build() async {
    final sub = ref.read(tokenStorageProvider).onSessionExpired.listen((_) => state = const AsyncData(null));
    ref.onDispose(sub.cancel);
    final profile = await ref.read(riderRepositoryProvider).restore();
    if (profile?.isOnDuty == true) {
      // App restarted while on duty: resume location sharing.
      Future.microtask(() => ref.read(locationSharingProvider.notifier).start());
    }
    return profile;
  }

  Future<void> login(String phone, String password) async {
    state = AsyncData(await ref.read(riderRepositoryProvider).login(phone, password));
  }

  /// Turning duty on starts location sharing (asks for permission first).
  Future<void> setDuty(bool onDuty) async {
    if (onDuty) {
      await ref.read(locationSharingProvider.notifier).ensurePermission();
    }
    final profile = await ref.read(riderRepositoryProvider).setDuty(onDuty);
    state = AsyncData(profile);
    final sharing = ref.read(locationSharingProvider.notifier);
    onDuty ? await sharing.start() : sharing.stop();
  }

  Future<void> logout() async {
    final p = state.value;
    if (p != null && p.isOnDuty) {
      try {
        await ref.read(riderRepositoryProvider).setDuty(false);
      } catch (_) {/* e.g. mid-delivery: stays on duty on the server */}
    }
    ref.read(locationSharingProvider.notifier).stop();
    await ref.read(riderRepositoryProvider).logout();
    state = const AsyncData(null);
  }
}

final riderAuthProvider = AsyncNotifierProvider<RiderAuth, RiderProfile?>(RiderAuth.new);

final dashboardProvider = FutureProvider.autoDispose<Dashboard>((ref) async {
  if (ref.watch(riderAuthProvider).value == null) return const Dashboard([], [], 0);
  return ref.watch(riderRepositoryProvider).dashboard();
});

final riderLiveProvider = StreamProvider.autoDispose<Map<String, dynamic>>((ref) {
  if (ref.watch(riderAuthProvider).value == null) return const Stream.empty();
  return ref.watch(riderRepositoryProvider).live();
});

class LocationPermissionException implements Exception {
  final String message;
  const LocationPermissionException(this.message);
  @override
  String toString() => message;
}

/// Shares the rider's GPS position with the server every ~10 s while on duty.
/// Runs as an Android foreground service ("On duty" notification) so it keeps
/// working with the screen off.
class LocationSharing extends Notifier<bool> {
  static const sendEvery = Duration(seconds: 10);
  StreamSubscription<Position>? _sub;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  bool build() {
    ref.onDispose(() => _sub?.cancel());
    return false;
  }

  Future<void> ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationPermissionException('Turn on GPS / location to go on duty.');
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      throw const LocationPermissionException(
        'Location permission is needed while on duty, so customers can see their order coming. '
        'Allow it in Settings → Apps → Anapurna Rider → Permissions.',
      );
    }
  }

  Future<void> start() async {
    if (_sub != null) return;
    try {
      await ensurePermission();
    } catch (_) {
      return;
    }
    final settings = AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 15,
      intervalDuration: sendEvery,
      foregroundNotificationConfig: const ForegroundNotificationConfig(
        notificationTitle: 'Anapurna Rider — on duty',
        notificationText: 'Sharing your location for active deliveries',
        notificationChannelName: 'On duty',
        enableWakeLock: true,
        setOngoing: true,
      ),
    );
    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(_onPosition, onError: (_) {});
    state = true;
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    state = false;
  }

  Future<void> _onPosition(Position p) async {
    final now = DateTime.now();
    if (now.difference(_lastSent) < sendEvery) return;
    _lastSent = now;
    try {
      await ref.read(riderRepositoryProvider).sendLocation(p.latitude, p.longitude);
    } catch (_) {
      // Offline for a moment: the next position will be sent.
    }
  }
}

final locationSharingProvider = NotifierProvider<LocationSharing, bool>(LocationSharing.new);
