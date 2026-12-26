import 'package:flutter/services.dart';

/// Playing a recording back, through the phone's own player.
///
/// Returns how long the recording is, in milliseconds, so the screen can show progress if it ever
/// wants to. A file that cannot be played throws [PlatformException] with the reason; callers turn
/// that into a sentence rather than a silent nothing.
class RecordingPlayback {
  static const _channel = MethodChannel('prism/playback');

  static Future<int> play(String path) async =>
      await _channel.invokeMethod<int>('play', {'path': path}) ?? 0;

  static Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // Stopping a player that is already gone is not a failure worth telling anyone about.
    }
  }
}
