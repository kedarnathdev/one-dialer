import 'package:dialer/core/recorder/recorder_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

/// Liveness is the heartbeat, not /proc. The app cannot read another user's process, and treating
/// that refusal as death told him his running helper was stopped.
void main() {
  final now = DateTime(2026, 12, 26, 21, 50);

  bool alive({
    Duration age = Duration.zero,
    String? fileToken = 'tok',
    String? token = 'tok',
    bool? procExists,
  }) =>
      RecorderBridge.heartbeatSaysAlive(
        now: now,
        modified: now.subtract(age),
        fileToken: fileToken,
        token: token,
        procExists: procExists,
      );

  test('a fresh heartbeat is alive even when /proc cannot be read', () {
    expect(alive(age: const Duration(seconds: 10), procExists: null), isTrue);
  });

  test('a fresh heartbeat with a readable, live pid is alive', () {
    expect(alive(age: const Duration(seconds: 10), procExists: true), isTrue);
  });

  test('a readable pid that is gone is dead', () {
    expect(alive(age: const Duration(seconds: 5), procExists: false), isFalse);
  });

  test('a stale heartbeat is dead, however readable /proc is', () {
    expect(alive(age: const Duration(minutes: 5), procExists: true), isFalse);
  });

  test("another install's leftover heartbeat is dead: the token must match", () {
    expect(alive(fileToken: 'someone-else'), isFalse);
    expect(alive(fileToken: null), isFalse);
    expect(alive(token: null), isFalse);
  });
}
