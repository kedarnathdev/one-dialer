import 'dart:io';
import 'dart:typed_data';

import 'package:dialer/core/recorder/recordings_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real WAV files on disk, because the bug that broke his recording lived in the header rather
/// than in the model: a file with 848 KB of audio claimed to be empty, so it would not play and
/// the row read 0:00.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('prism-wav');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Uint8List le32(int v) => Uint8List.fromList([v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff]);
  Uint8List le16(int v) => Uint8List.fromList([v & 0xff, (v >> 8) & 0xff]);

  /// A 44-byte header for 16-bit mono, with whatever sizes the caller wants to claim.
  Uint8List header({required int dataBytes, required int riffBytes, int sampleRate = 48000}) => Uint8List.fromList([
    ...'RIFF'.codeUnits, ...le32(riffBytes), ...'WAVEfmt '.codeUnits, ...le32(16), ...le16(1), ...le16(1),
    ...le32(sampleRate), ...le32(sampleRate * 2), ...le16(2), ...le16(16), ...'data'.codeUnits, ...le32(dataBytes),
  ]);

  Uint8List tone(int bytes) => Uint8List.fromList(List<int>.generate(bytes, (i) => (i * 37) & 0xff));

  Future<File> write(String name, Uint8List bytes) async {
    final file = File('${dir.path}/$name.wav');
    await file.writeAsBytes(bytes);
    return file;
  }

  test('a valid header reports its real length', () async {
    const data = 96000; // one second at 48 kHz, 16-bit mono
    final file = await write('1_111', Uint8List.fromList([...header(dataBytes: data, riffBytes: data + 36), ...tone(data)]));
    final r = await RecordingsRepository.instance.read(file);
    expect(r.seconds, 1);
    expect(r.playable, isTrue);
  });

  test('a header claiming zero bytes over real audio is repaired and plays', () async {
    const data = 192000; // two seconds
    final file = await write('2_222', Uint8List.fromList([...header(dataBytes: 0, riffBytes: 0), ...tone(data)]));
    final r = await RecordingsRepository.instance.read(file);
    expect(r.seconds, 2, reason: 'length comes from the file, not from the lying header');
    expect(r.playable, isTrue);

    // The header on disk was repaired, so an ordinary player accepts it too.
    final raf = await file.open();
    try {
      await raf.setPosition(40);
      final dataBytes = ByteData.sublistView(Uint8List.fromList(await raf.read(4))).getUint32(0, Endian.little);
      expect(dataBytes, data);
    } finally {
      await raf.close();
    }
  });

  test('a header-only file is empty, not playable', () async {
    final file = await write('3_333', header(dataBytes: 0, riffBytes: 36));
    final r = await RecordingsRepository.instance.read(file);
    expect(r.seconds, 0);
    expect(r.problem, contains('empty'));
    expect(r.playable, isFalse);
  });

  test('a wrong RIFF size does not hide real audio', () async {
    const data = 96000;
    final file = await write('4_444', Uint8List.fromList([...header(dataBytes: data, riffBytes: 12), ...tone(data)]));
    final r = await RecordingsRepository.instance.read(file);
    expect(r.seconds, 1);
    expect(r.playable, isTrue);
  });

  test('a file of zeros is called silence even with a valid header', () async {
    const data = 96000;
    final file = await write('5_555', Uint8List.fromList([...header(dataBytes: data, riffBytes: data + 36), ...Uint8List(data)]));
    final r = await RecordingsRepository.instance.read(file);
    expect(r.playable, isFalse);
    expect(r.problem, contains('silence'));
  });
}
