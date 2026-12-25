import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:system_font/system_font.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = SystemFontLoader.defaultChannel;
  final regular = Uint8List.fromList(<int>[1, 2, 3]);
  final bold = Uint8List.fromList(<int>[4, 5]);

  late List<MethodCall> calls;
  late List<(String, int)> registered;

  setUp(() {
    calls = <MethodCall>[];
    registered = <(String, int)>[];
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  void reply(Object? payload) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call);
          return payload;
        });
  }

  SystemFontLoader createLoader({
    SystemFontRegistrar? registrar,
    SystemFontFileReader? fileReader,
  }) => SystemFontLoader(
    registrar:
        registrar ??
        (family, fonts) async => registered.add((family, fonts.length)),
    fileReader: fileReader,
  );

  test('registers a unique family and exposes default fallbacks', () async {
    reply(<String, Object?>{'changed': true, 'regular': regular, 'bold': bold});
    final loader = createLoader();

    expect(loader.family, isNull);
    expect(
      loader.fontFamilyFallback,
      SystemFontLoader.defaultFontFamilyFallback,
    );

    expect(await loader.refresh(), isTrue);

    expect(loader.family, startsWith('SystemDynamicFont_'));
    expect(registered.single, (loader.family, 2));
    expect(calls.single.method, 'getSystemFont');
    expect(
      loader.fontFamilyFallback,
      SystemFontLoader.defaultFontFamilyFallback,
    );
  });

  test(
    'tracks lastFingerprint, preserves family on no-op, and generates distinct names',
    () async {
      var shouldFailRegistration = true;
      final loader = createLoader(
        registrar: (family, fonts) async {
          if (shouldFailRegistration) {
            throw StateError('font load failed');
          }
          registered.add((family, fonts.length));
        },
      );

      reply(<String, Object?>{
        'changed': true,
        'fingerprint': 'fp-1',
        'regular': regular,
      });
      expect(await loader.refresh(), isFalse);
      expect(calls.single.arguments, isNull);
      expect(loader.family, isNull);
      expect(registered, isEmpty);

      shouldFailRegistration = false;
      expect(await loader.refresh(), isTrue);
      final firstFamily = loader.family;
      expect(firstFamily, isNotNull);
      expect(calls.last.arguments, isNull);
      expect(registered, hasLength(1));

      reply(<String, Object?>{'changed': false, 'fingerprint': 'fp-1'});
      expect(await loader.refresh(), isFalse);
      expect(loader.family, firstFamily);
      expect(registered, hasLength(1));
      expect(calls.last.arguments, <String, Object?>{
        'lastFingerprint': 'fp-1',
      });

      reply(<String, Object?>{
        'changed': true,
        'fingerprint': 'fp-2',
        'regular': regular,
      });
      expect(await loader.refresh(), isTrue);
      final secondFamily = loader.family;
      expect(secondFamily, isNotNull);
      expect(secondFamily, isNot(firstFamily));
      expect(calls.last.arguments, <String, Object?>{
        'lastFingerprint': 'fp-1',
      });

      reply(<String, Object?>{'changed': false});
      expect(await loader.refresh(), isFalse);
      expect(loader.family, secondFamily);
      expect(calls.last.arguments, <String, Object?>{
        'lastFingerprint': 'fp-2',
      });
    },
  );

  test('coalesces concurrent refresh calls onto a single request', () async {
    final gate = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call);
          await gate.future;
          return <String, Object?>{
            'changed': true,
            'fingerprint': 'fp-concurrent',
            'regular': regular,
          };
        });
    final loader = createLoader();

    final first = loader.refresh();
    final second = loader.refresh();
    gate.complete();

    expect(await Future.wait(<Future<bool>>[first, second]), <bool>[
      true,
      true,
    ]);
    expect(calls, hasLength(1));
    expect(registered, hasLength(1));
  });

  test('ignores a change without readable font data', () async {
    reply(<String, Object?>{'changed': true});
    final loader = createLoader();
    expect(await loader.refresh(), isFalse);
    expect(loader.family, isNull);
    expect(registered, isEmpty);

    reply(<String, Object?>{
      'changed': true,
      'fingerprint': 'fp-missing',
      'regularPath': '/missing.ttf',
    });
    final missingLoader = createLoader(fileReader: (_) async => null);
    expect(await missingLoader.refresh(), isFalse);
    expect(await missingLoader.refresh(), isFalse);
    expect(calls.last.arguments, isNull);
    expect(missingLoader.family, isNull);

    final emptyLoader = createLoader(fileReader: (_) async => Uint8List(0));
    expect(await emptyLoader.refresh(), isFalse);
    expect(emptyLoader.family, isNull);
    expect(registered, isEmpty);
  });

  test('does nothing on non-Android platforms', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    reply(<String, Object?>{'changed': true, 'regular': regular});
    final loader = createLoader();

    expect(await loader.refresh(), isFalse);

    expect(loader.family, isNull);
    expect(calls, isEmpty);
  });

  test('swallows platform errors and missing plugin exceptions', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          throw PlatformException(code: 'boom');
        });
    final loader = createLoader();

    expect(await loader.refresh(), isFalse);
    expect(loader.family, isNull);
    expect(registered, isEmpty);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          throw MissingPluginException('missing');
        });
    expect(await loader.refresh(), isFalse);
    expect(loader.family, isNull);
    expect(registered, isEmpty);
  });

  test(
    'deduplicates platform fallbacks and keeps default fallbacks at the end',
    () async {
      reply(<String, Object?>{
        'changed': true,
        'regular': regular,
        'fallbackFamilies': <Object?>[
          '',
          42,
          'sans-serif',
          'HYQiHei',
          'Noto Sans CJK SC',
          'HYQiHei',
          'CustomCJK',
        ],
      });
      final loader = createLoader();

      expect(await loader.refresh(), isTrue);

      expect(loader.fontFamilyFallback, <String>[
        'HYQiHei',
        'CustomCJK',
        ...SystemFontLoader.defaultFontFamilyFallback,
      ]);
    },
  );

  test('loads faces by path and prefers inline bytes', () async {
    final readPaths = <String>[];
    final loader = createLoader(
      fileReader: (path) async {
        readPaths.add(path);
        return path.contains('Bold') ? bold : regular;
      },
    );

    reply(<String, Object?>{
      'changed': true,
      'fingerprint': 'fp-path',
      'regularPath': '/system/fonts/Custom-Regular.ttf',
      'boldPath': '/system/fonts/Custom-Bold.ttf',
    });
    expect(await loader.refresh(), isTrue);
    expect(readPaths, <String>[
      '/system/fonts/Custom-Regular.ttf',
      '/system/fonts/Custom-Bold.ttf',
    ]);
    expect(registered.single, (loader.family, 2));

    readPaths.clear();
    reply(<String, Object?>{
      'changed': true,
      'fingerprint': 'fp-inline',
      'regular': regular,
      'regularPath': '/system/fonts/ShouldNotRead.ttf',
    });
    expect(await loader.refresh(), isTrue);
    expect(readPaths, isEmpty);
    expect(registered.last, (loader.family, 1));
  });
}
