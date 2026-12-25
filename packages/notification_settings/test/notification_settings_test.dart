import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notification_settings/notification_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = NotificationSettingsClient.defaultChannel;
  final calls = <MethodCall>[];

  void installHandler(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add(call);
          return handler(call);
        });
  }

  setUp(() {
    calls.clear();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('reads populated permission status payload', () async {
    installHandler(
      (_) async => <String, Object?>{
        'notificationsEnabled': false,
        'exactAlarmsEnabled': false,
        'ignoringBatteryOptimizations': false,
        'backgroundRestricted': true,
        'isAndroid': true,
        'androidSdkInt': 35,
      },
    );
    const client = NotificationSettingsClient(platform: TargetPlatform.android);

    final status = await client.getPermissionStatus();

    expect(status.notificationsEnabled, isFalse);
    expect(status.exactAlarmsEnabled, isFalse);
    expect(status.ignoringBatteryOptimizations, isFalse);
    expect(status.backgroundRestricted, isTrue);
    expect(status.isAndroid, isTrue);
    expect(status.androidSdkInt, 35);
    expect(calls.single.method, 'getPermissionStatus');
  });

  test('returns default status for null, empty, and partial payloads', () async {
    const client = NotificationSettingsClient(platform: TargetPlatform.android);

    installHandler((_) async => null);
    var status = await client.getPermissionStatus();
    expect(status.notificationsEnabled, isTrue);
    expect(status.isAndroid, isFalse);

    installHandler((_) async => <String, Object?>{});
    status = await client.getPermissionStatus();
    expect(status.notificationsEnabled, isTrue);
    expect(status.isAndroid, isFalse);

    installHandler(
      (_) async => <String, Object?>{
        'notificationsEnabled': false,
      },
    );
    status = await client.getPermissionStatus();
    expect(status.notificationsEnabled, isFalse);
    expect(status.exactAlarmsEnabled, isTrue);
    expect(status.ignoringBatteryOptimizations, isTrue);
    expect(status.backgroundRestricted, isFalse);
    expect(status.isAndroid, isTrue);
    expect(status.androidSdkInt, 0);
  });

  test('swallows PlatformException and MissingPluginException', () async {
    const client = NotificationSettingsClient(platform: TargetPlatform.android);

    installHandler((_) async {
      throw PlatformException(code: 'ERR');
    });
    expect((await client.getPermissionStatus()).notificationsEnabled, isTrue);
    await client.openNotificationSettings();

    installHandler((_) async {
      throw MissingPluginException('missing');
    });
    expect((await client.getPermissionStatus()).notificationsEnabled, isTrue);
    await client.openExactAlarmSettings();
    await client.openBatteryOptimizationSettings();
    await client.openAppDetailsSettings();
  });

  test('invokes all four settings navigation methods on Android', () async {
    installHandler((_) async => null);
    const client = NotificationSettingsClient(platform: TargetPlatform.android);

    await client.openNotificationSettings();
    await client.openExactAlarmSettings();
    await client.openBatteryOptimizationSettings();
    await client.openAppDetailsSettings();

    expect(
      calls.map((c) => c.method).toList(),
      <String>[
        'openNotificationSettings',
        'openExactAlarmSettings',
        'openBatteryOptimizationSettings',
        'openAppDetailsSettings',
      ],
    );
  });

  test('does not invoke channel on non-Android platforms', () async {
    installHandler((_) async => throw StateError('should not be called'));
    const client = NotificationSettingsClient(platform: TargetPlatform.linux);

    final status = await client.getPermissionStatus();
    await client.openNotificationSettings();
    await client.openExactAlarmSettings();
    await client.openBatteryOptimizationSettings();
    await client.openAppDetailsSettings();

    expect(status.notificationsEnabled, isTrue);
    expect(status.isAndroid, isFalse);
    expect(calls, isEmpty);
  });
}
