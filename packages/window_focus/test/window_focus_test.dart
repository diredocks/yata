import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window_focus/window_focus.dart';

Future<void> _send(String method, [Object? arguments]) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        WindowFocus.channelName,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, arguments),
        ),
        (_) {},
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(WindowFocus.defaultChannel, null);
  });

  test('emits on windowFocusGained and ignores other methods', () async {
    final focus = WindowFocus(platform: TargetPlatform.android);
    var count = 0;
    final sub = focus.onFocusGained.listen((_) => count++);
    addTearDown(sub.cancel);

    await _send('windowFocusGained');
    await _send('otherMethod');
    await _send('windowFocusGained');

    expect(count, 2);
  });

  test('broadcasts to every listener from one installed handler', () async {
    final focus = WindowFocus(platform: TargetPlatform.android);
    var first = 0;
    var second = 0;
    final subs = [
      focus.onFocusGained.listen((_) => first++),
      focus.onFocusGained.listen((_) => second++),
    ];
    addTearDown(() => Future.wait(subs.map((s) => s.cancel())));

    await _send('windowFocusGained');

    expect((first, second), (1, 1));
  });

  test('installs no handler until the stream is read', () async {
    final focus = WindowFocus(platform: TargetPlatform.android);
    await _send('windowFocusGained');

    var count = 0;
    final sub = focus.onFocusGained.listen((_) => count++);
    addTearDown(sub.cancel);
    await _send('windowFocusGained');

    expect(count, 1);
  });

  test('returns empty stream on non-Android platforms', () async {
    final focus = WindowFocus(platform: TargetPlatform.linux);
    var count = 0;
    final sub = focus.onFocusGained.listen((_) => count++);
    addTearDown(sub.cancel);

    await _send('windowFocusGained');

    expect(count, 0);
  });
}
