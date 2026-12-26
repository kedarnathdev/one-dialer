import 'dart:io';

import 'package:dialer/core/recorder/recordings_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Three files can look the same in a list and sound the same when played: a good recording, one
/// that holds nothing but zeros, and one that is only a header. The list must tell them apart,
/// because hearing silence and concluding the feature is broken is the worst outcome here.
void main() {
  PrismRecording file({
    required int bytes,
    bool silent = false,
    String? failedReason,
    String? farEnd,
    String? source,
  }) => PrismRecording(
    file: File('/storage/emulated/0/Android/data/com.kedarnathdev.prism/files/recorder/1_98765.wav'),
    startedAt: DateTime(2026, 12, 26, 21, 45),
    number: '98765',
    bytes: bytes,
    seconds: bytes > 44 ? (bytes - 44) ~/ 32000 : 0,
    silent: silent,
    failedReason: failedReason,
    farEnd: farEnd,
  );

  test('a recording with audio is playable and says nothing', () {
    final r = file(bytes: 480000);
    expect(r.problem, isNull);
    expect(r.playable, isTrue);
    expect(r.size, '469 KB');
  });

  test('a file that is only a header is called empty, not playable', () {
    final r = file(bytes: 44);
    expect(r.problem, contains('empty'));
    expect(r.playable, isFalse);
  });

  test('a file full of zeros is called silence, and is distinguishable from a good one', () {
    final r = file(bytes: 480000, silent: true);
    expect(r.problem, contains('silence'));
    expect(r.playable, isFalse);
    expect(r.problem, isNot(equals(file(bytes: 480000).problem)));
  });

  test('a recording that stopped early names the error', () {
    final r = file(bytes: 480000, failedReason: 'IOException');
    expect(r.problem, contains('IOException'));
    expect(r.playable, isFalse);
  });

  test('the source is spelled out the way a person reads it', () {
    expect(file(bytes: 480000).sourceLabel, isNull);
  });

  test('a file that holds only his side still plays, but says the far end never arrived', () {
    final oneSided = file(bytes: 480000, farEnd: 'no');
    expect(oneSided.problem, isNull, reason: 'it is playable, just incomplete');
    expect(oneSided.playable, isTrue);
    expect(oneSided.warning, contains('only your side'));
  });

  test('a recording whose far end arrived carries no warning', () {
    expect(file(bytes: 480000, farEnd: 'yes').warning, isNull);
  });
}
