import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Registers font bytes with the Flutter engine; injectable in tests.
typedef SystemFontRegistrar = Future<void> Function(
  String family,
  List<Uint8List> fonts,
);

/// Reads raw font bytes from a filesystem path; injectable in tests.
typedef SystemFontFileReader = Future<Uint8List?> Function(String path);

/// Loads the device's default (OEM/system) font over a method channel and
/// registers it so the app can follow the system font. Best-effort on all
/// platforms; unchanged fingerprints skip the reload.
class SystemFontLoader {
  SystemFontLoader({
    MethodChannel? channel,
    SystemFontRegistrar? registrar,
    SystemFontFileReader? fileReader,
  })  : _channel = channel ?? defaultChannel,
        _registrar = registrar ?? _registerWithEngine,
        _fileReader = fileReader ?? _readFontFileBytes;

  static const String channelName = 'top.clickfling.system_font';
  static const MethodChannel defaultChannel = MethodChannel(channelName);
  static final SystemFontLoader instance = SystemFontLoader();

  /// Generic fallbacks kept last to preserve CJK coverage.
  static const List<String> defaultFontFamilyFallback = <String>[
    'Noto Sans CJK SC',
    'sans-serif',
  ];

  final MethodChannel _channel;
  final SystemFontRegistrar _registrar;
  final SystemFontFileReader _fileReader;

  String? _family;
  String? _fingerprint;
  List<String> _fontFamilyFallback = defaultFontFamilyFallback;
  int _generation = 0;
  Future<bool>? _inFlight;

  String? get family => _family;

  List<String> get fontFamilyFallback => _fontFamilyFallback;

  /// Requests the current system font (Android only); concurrent callers share
  /// a single in-flight request.
  Future<bool> refresh() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return Future<bool>.value(false);
    }
    return _inFlight ??= _refresh().whenComplete(() => _inFlight = null);
  }

  Future<bool> _refresh() async {
    try {
      final args = _fingerprint == null
          ? null
          : <String, Object?>{'lastFingerprint': _fingerprint};
      final payload = await _channel.invokeMapMethod<String, Object?>(
        'getSystemFont',
        args,
      );
      if (payload == null || payload['changed'] != true) return false;

      final faces = await Future.wait<Uint8List?>(<Future<Uint8List?>>[
        _resolveFaceBytes(payload['regular'], payload['regularPath']),
        _resolveFaceBytes(payload['bold'], payload['boldPath']),
      ]);
      final regular = faces[0];
      if (regular == null || regular.isEmpty) return false;

      final bold = faces[1];
      final fonts = <Uint8List>[
        regular,
        if (bold != null && bold.isNotEmpty) bold,
      ];

      // FontLoader registrations are permanent, so each face needs a fresh name.
      final dynamicFamily =
          'SystemDynamicFont_${DateTime.now().microsecondsSinceEpoch}_${++_generation}';
      await _registrar(dynamicFamily, fonts);

      final fingerprint = payload['fingerprint'];
      _family = dynamicFamily;
      _fingerprint = fingerprint is String && fingerprint.isNotEmpty
          ? fingerprint
          : null;
      _fontFamilyFallback = _mergeFallbacks(payload['fallbackFamilies']);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('SystemFontLoader: platform error: $error');
      return false;
    } catch (error) {
      debugPrint('SystemFontLoader: unable to load system font: $error');
      return false;
    }
  }

  Future<Uint8List?> _resolveFaceBytes(Object? bytes, Object? path) async {
    if (bytes is Uint8List && bytes.isNotEmpty) {
      return bytes;
    }
    if (path is String && path.isNotEmpty) {
      final loaded = await _fileReader(path);
      if (loaded != null && loaded.isNotEmpty) {
        return loaded;
      }
    }
    return null;
  }
}

List<String> _mergeFallbacks(Object? value) {
  const defaultFallbacks = SystemFontLoader.defaultFontFamilyFallback;
  if (value is! List || value.isEmpty) {
    return defaultFallbacks;
  }
  final merged = <String>[];
  for (final name in value) {
    if (name is String &&
        name.isNotEmpty &&
        !defaultFallbacks.contains(name) &&
        !merged.contains(name)) {
      merged.add(name);
    }
  }
  if (merged.isEmpty) {
    return defaultFallbacks;
  }
  return List<String>.unmodifiable(<String>[
    ...merged,
    ...defaultFallbacks,
  ]);
}

Future<Uint8List?> _readFontFileBytes(String path) async {
  try {
    final bytes = await File(path).readAsBytes();
    return bytes.isEmpty ? null : bytes;
  } catch (_) {
    return null;
  }
}

Future<void> _registerWithEngine(String family, List<Uint8List> fonts) async {
  final loader = FontLoader(family);
  for (final font in fonts) {
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(font)));
  }
  await loader.load();
}
