import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinned_shortcut/pinned_shortcut.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = PinnedShortcutClient.defaultChannel;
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

  test('isSupported returns platform boolean and defaults to false', () async {
    const client = PinnedShortcutClient(platform: TargetPlatform.android);

    installHandler((_) async => true);
    expect(await client.isSupported(), isTrue);
    expect(calls.single.method, 'isShortcutSupported');

    installHandler((_) async => null);
    expect(await client.isSupported(), isFalse);
  });

  test('isPinned short-circuits empty ID and forwards non-empty ID', () async {
    installHandler((_) async => true);
    const client = PinnedShortcutClient(platform: TargetPlatform.android);

    expect(await client.isPinned(''), isFalse);
    expect(calls, isEmpty);

    expect(await client.isPinned('acct|list-1'), isTrue);
    expect(calls.single.method, 'isShortcutPinned');
    expect(calls.single.arguments, <String, Object?>{
      'shortcutId': 'acct|list-1',
    });
  });

  test('pinOrUpdate forwards all arguments and maps result enum', () async {
    const client = PinnedShortcutClient(platform: TargetPlatform.android);

    installHandler((_) async => 'requested');
    final requested = await client.pinOrUpdate(
      shortcutId: 'acct|my_day',
      label: 'My Day',
      launchUri: 'yata://widget/open_list?listId=my_day',
      launchAction: 'es.antonborri.home_widget.action.LAUNCH',
      colorArgb: 0xFF112233,
      emoji: '☀️',
      iconName: 'ic_widget_list_my_day',
    );
    expect(requested, PinnedShortcutResult.requested);
    expect(calls.single.method, 'pinOrUpdateShortcut');
    expect(calls.single.arguments, <String, Object?>{
      'shortcutId': 'acct|my_day',
      'label': 'My Day',
      'launchUri': 'yata://widget/open_list?listId=my_day',
      'launchAction': 'es.antonborri.home_widget.action.LAUNCH',
      'colorArgb': 0xFF112233,
      'emoji': '☀️',
      'iconName': 'ic_widget_list_my_day',
    });

    installHandler((_) async => 'updated');
    expect(
      await client.pinOrUpdate(
        shortcutId: 'acct|my_day',
        label: 'My Day',
        launchUri: 'yata://widget/open_list?listId=my_day',
      ),
      PinnedShortcutResult.updated,
    );

    installHandler((_) async => null);
    expect(
      await client.pinOrUpdate(
        shortcutId: 'acct|my_day',
        label: 'My Day',
        launchUri: 'yata://widget/open_list?listId=my_day',
      ),
      isNull,
    );
  });

  test('does not invoke channel on non-Android platforms', () async {
    installHandler((_) async => throw StateError('should not be called'));
    const client = PinnedShortcutClient(platform: TargetPlatform.linux);

    expect(await client.isSupported(), isFalse);
    expect(await client.isPinned('id'), isFalse);
    expect(
      await client.pinOrUpdate(
        shortcutId: 'id',
        label: 'Label',
        launchUri: 'yata://widget/open_list?listId=id',
      ),
      isNull,
    );
    expect(calls, isEmpty);
  });

  test('swallows PlatformException and MissingPluginException', () async {
    const client = PinnedShortcutClient(platform: TargetPlatform.android);

    installHandler((_) async {
      throw PlatformException(code: 'ERR');
    });
    expect(await client.isSupported(), isFalse);
    expect(await client.isPinned('id'), isFalse);
    expect(
      await client.pinOrUpdate(
        shortcutId: 'id',
        label: 'Label',
        launchUri: 'yata://widget/open_list?listId=id',
      ),
      isNull,
    );

    installHandler((_) async {
      throw MissingPluginException('missing');
    });
    expect(await client.isSupported(), isFalse);
    expect(await client.isPinned('id'), isFalse);
    expect(
      await client.pinOrUpdate(
        shortcutId: 'id',
        label: 'Label',
        launchUri: 'yata://widget/open_list?listId=id',
      ),
      isNull,
    );
  });
}
