import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Notification and background-execution permission status reported by Android.
class NotificationSettingsStatus {
  const NotificationSettingsStatus({
    this.notificationsEnabled = true,
    this.exactAlarmsEnabled = true,
    this.ignoringBatteryOptimizations = true,
    this.backgroundRestricted = false,
    this.isAndroid = false,
    this.androidSdkInt = 0,
  });

  final bool notificationsEnabled;
  final bool exactAlarmsEnabled;
  final bool ignoringBatteryOptimizations;
  final bool backgroundRestricted;
  final bool isAndroid;
  final int androidSdkInt;
}

/// Thin MethodChannel client for the local Android `notification_settings` plugin.
class NotificationSettingsClient {
  const NotificationSettingsClient({
    this.channel = defaultChannel,
    this.platform,
  });

  static const String channelName = 'top.clickfling.notification_settings';
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  final MethodChannel channel;

  /// Override for tests; `null` resolves from [defaultTargetPlatform].
  final TargetPlatform? platform;

  bool get _isSupported {
    if (kIsWeb) return false;
    final target = platform ?? defaultTargetPlatform;
    return target == TargetPlatform.android;
  }

  Future<NotificationSettingsStatus> getPermissionStatus() async {
    if (!_isSupported) return const NotificationSettingsStatus();
    try {
      final raw = await channel.invokeMapMethod<String, Object?>(
        'getPermissionStatus',
      );
      if (raw == null || raw.isEmpty) {
        return const NotificationSettingsStatus();
      }
      return NotificationSettingsStatus(
        notificationsEnabled: raw['notificationsEnabled'] as bool? ?? true,
        exactAlarmsEnabled: raw['exactAlarmsEnabled'] as bool? ?? true,
        ignoringBatteryOptimizations:
            raw['ignoringBatteryOptimizations'] as bool? ?? true,
        backgroundRestricted: raw['backgroundRestricted'] as bool? ?? false,
        isAndroid: raw['isAndroid'] as bool? ?? true,
        androidSdkInt: raw['androidSdkInt'] as int? ?? 0,
      );
    } on MissingPluginException {
      return const NotificationSettingsStatus();
    } on PlatformException {
      return const NotificationSettingsStatus();
    }
  }

  Future<void> openNotificationSettings() =>
      _invokeVoid('openNotificationSettings');

  Future<void> openExactAlarmSettings() =>
      _invokeVoid('openExactAlarmSettings');

  Future<void> openBatteryOptimizationSettings() =>
      _invokeVoid('openBatteryOptimizationSettings');

  Future<void> openAppDetailsSettings() =>
      _invokeVoid('openAppDetailsSettings');

  Future<void> _invokeVoid(String method) async {
    if (!_isSupported) return;
    try {
      await channel.invokeMethod<void>(method);
    } on MissingPluginException {
      // Best-effort when the plugin is unavailable.
    } on PlatformException {
      // Best-effort when settings navigation fails.
    }
  }
}
