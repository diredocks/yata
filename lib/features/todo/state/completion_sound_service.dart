import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:yata/features/settings/state/todo_settings_provider.dart';

part 'completion_sound_service.g.dart';

/// Plays `assets/sounds/wl_completion_sound.mp3` when a task is completed
/// and `playCompletionSound` (`sound_checkoff_enabled`) is enabled, matching
/// `PlaySoundUseCase.java` (`yp/s1.java`).
class CompletionSoundService {
  CompletionSoundService({
    this.isEnabled = true,
    AudioPlayer Function()? playerFactory,
  }) : _playerFactory = playerFactory ?? AudioPlayer.new;

  final bool isEnabled;
  final AudioPlayer Function() _playerFactory;
  AudioPlayer? _player;

  static final AudioContext _audioContext = AudioContext(
    android: const AudioContextAndroid(
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.assistanceSonification,
      audioFocus: AndroidAudioFocus.none,
    ),
  );

  Future<void> playIfEnabled() async {
    if (!isEnabled) return;
    try {
      final player = _player ??= _playerFactory();
      await player.stop();
      await player.play(
        AssetSource('sounds/wl_completion_sound.mp3'),
        ctx: _audioContext,
      );
    } on MissingPluginException {
      // Headless / widget test environments without platform audio plugin.
    } catch (_) {
      // Ignore audio backend errors so task completion never fails.
    }
  }

  Future<void> dispose() async {
    final player = _player;
    _player = null;
    await player?.dispose();
  }
}

@Riverpod(keepAlive: true)
CompletionSoundService completionSoundService(Ref ref) {
  final isEnabled = ref.watch(
    todoSettingsProvider.select((s) => s.playCompletionSound),
  );
  final service = CompletionSoundService(isEnabled: isEnabled);
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
}
