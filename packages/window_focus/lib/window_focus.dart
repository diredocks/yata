import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Broadcasts Android window focus regained events over a method channel.
class WindowFocus {
  WindowFocus({
    MethodChannel? channel,
    this.platform,
  }) : _channel = channel ?? defaultChannel;

  static const String channelName = 'top.clickfling.window_focus';
  static const MethodChannel defaultChannel = MethodChannel(channelName);
  static final WindowFocus instance = WindowFocus();

  final MethodChannel _channel;

  /// Override for tests; `null` resolves from [defaultTargetPlatform].
  final TargetPlatform? platform;

  Stream<void>? _stream;

  bool get _isSupported {
    if (kIsWeb) return false;
    final target = platform ?? defaultTargetPlatform;
    return target == TargetPlatform.android;
  }

  /// Emits whenever the host Android window regains focus.
  ///
  /// Returns an empty stream on non-Android platforms.
  Stream<void> get onFocusGained {
    if (!_isSupported) {
      return const Stream<void>.empty();
    }
    final existing = _stream;
    if (existing != null) return existing;
    final controller = StreamController<void>.broadcast();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'windowFocusGained' && !controller.isClosed) {
        controller.add(null);
      }
      return null;
    });
    return _stream = controller.stream;
  }
}
