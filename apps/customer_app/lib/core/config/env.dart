/// App configuration, overridable at build time:
///   flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000
///
/// Default `10.0.2.2` is how the Android emulator reaches your PC's localhost.
class Env {
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );

  /// ws:// or wss:// version of [apiBaseUrl] for live order tracking.
  static String get wsBaseUrl => apiBaseUrl.replaceFirst(RegExp(r'^http'), 'ws');
}
