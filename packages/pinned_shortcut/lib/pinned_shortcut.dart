import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Result returned when pinning or updating an Android home screen shortcut.
enum PinnedShortcutResult {
  requested,
  updated,
}

/// Thin MethodChannel client for the local Android `pinned_shortcut` plugin.
class PinnedShortcutClient {
  const PinnedShortcutClient({
    this.channel = defaultChannel,
    this.platform,
  });

  static const String channelName = 'top.clickfling.pinned_shortcut';
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  final MethodChannel channel;

  /// Override for tests; `null` resolves from [defaultTargetPlatform].
  final TargetPlatform? platform;

  bool get _isSupported {
    if (kIsWeb) return false;
    final target = platform ?? defaultTargetPlatform;
    return target == TargetPlatform.android;
  }

  Future<bool> isSupported() async =>
      await _invoke<bool>('isShortcutSupported') ?? false;

  Future<bool> isPinned(String shortcutId) async {
    if (shortcutId.isEmpty) return false;
    return await _invoke<bool>(
          'isShortcutPinned',
          <String, Object?>{'shortcutId': shortcutId},
        ) ??
        false;
  }

  Future<PinnedShortcutResult?> pinOrUpdate({
    required String shortcutId,
    required String label,
    required String launchUri,
    String? launchAction,
    int colorArgb = 0xFF2564CF,
    String? emoji,
    String? iconName,
  }) async {
    final result = await _invoke<String>(
      'pinOrUpdateShortcut',
      <String, Object?>{
        'shortcutId': shortcutId,
        'label': label,
        'launchUri': launchUri,
        'launchAction': launchAction,
        'colorArgb': colorArgb,
        'emoji': emoji,
        'iconName': iconName,
      },
    );
    return switch (result) {
      'updated' => PinnedShortcutResult.updated,
      'requested' => PinnedShortcutResult.requested,
      _ => null,
    };
  }

  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    if (!_isSupported) return null;
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
