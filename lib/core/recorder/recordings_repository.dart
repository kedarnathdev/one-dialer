import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Bytes of WAV header the helper writes before any audio.
const _wavHeaderBytes = 44;

/// One recording on disk, as the recorder wrote it.
///
/// The helper names each file `<millis>_<number>.wav` and writes a sibling `.log` with what it
/// heard (source, seconds, bytes). Everything the list shows comes from the file itself or that
/// log, so a file is listed even if the app never saw the call that produced it.
class PrismRecording {
  const PrismRecording({
    required this.file,
    required this.startedAt,
    required this.number,
    required this.bytes,
    required this.seconds,
    this.source,
    this.title,
    this.starred = false,
    this.silent = false,
    this.blocked = const [],
    this.failedReason,
    this.farEnd,
  });

  final File file;

  /// File name without the extension; the list's stable id.
  String get name => file.uri.pathSegments.last.replaceAll(RegExp(r'\.wav$'), '');

  final DateTime startedAt;
  final String? number;
  final int bytes;

  /// Length in seconds: from the WAV header, which is exact for a finished file.
  final int seconds;

  /// "voice call", "uplink+downlink" or "mic": which source the helper actually recorded.
  final String? source;
  final String? title;
  final bool starred;

  /// The helper heard nothing: the phone gave it no call audio, so the file holds silence.
  final bool silent;

  /// Sources the helper tried and found blocked before it settled on [source].
  final List<String> blocked;

  /// Set when the helper could not finish the file (an error mid-capture).
  final String? failedReason;

  /// Whether the other person's audio arrived: "yes", "no" or "unknown", as the helper logged it.
  final String? farEnd;

  /// Whether this file is worth listening to, and if not, why. Null when it is fine.
  ///
  /// These are the cases that would otherwise look identical in a list and sound identical when
  /// played: a file with only a header, a file full of zeros, and a good recording.
  String? get problem {
    if (failedReason != null) return 'the recorder stopped early ($failedReason)';
    if (bytes <= _wavHeaderBytes) return 'the file is empty: no audio was written';
    if (silent) return 'it holds only silence: the phone gave the recorder no call audio';
    return null;
  }

  /// True when there is audio in the file and it is not just zeros.
  bool get playable => problem == null;

  /// Plays, but does not hold what it should: only this side of the call was captured. Separate
  /// from [problem] because it is not a failure to play, it is a failure to hear the other person,
  /// and hearing only yourself with no explanation reads as a broken recorder.
  String? get warning {
    if (farEnd == 'no' || source == 'mic') {
      return "only your side was recorded: the other person's audio never arrived";
    }
    return null;
  }

  /// Where the audio came from, in words: "voice call", "voice communication" or "mic".
  String? get sourceLabel => switch (source) {
    // Short on purpose: this label sits in a one-line row and is how we tell which tier ran, so a
    // clipped "voice c…" would be worse than no label at all.
    'voice-call' => 'both sides',
    'uplink+downlink' => 'both sides (mixed)',
    'voice-communication' => 'call audio',
    'mic' => 'your side only',
    _ => source,
  };

  String get displayName => (title != null && title!.isNotEmpty) ? title! : (number ?? name);

  String get size {
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// A recording that never became a file: the helper could not get audio from any source, so it
/// wrote only its log. This is the case that used to leave him with an empty list and no reason.
class FailedAttempt {
  const FailedAttempt({required this.startedAt, required this.blocked, this.reason});

  final DateTime startedAt;

  /// Every source the helper tried, in order. Empty when it failed before trying one.
  final List<String> blocked;
  final String? reason;

  /// "voice call, uplink+downlink" — the sources, said the way the log says them.
  String get tried => blocked.isEmpty ? 'no source' : blocked.join(', ');
}

/// Prism's own recordings, in the folder the helper writes to.
///
/// A file that cannot be read is not hidden and not guessed at: it is left out of the list and
/// counted in [unreadable], so the screen can say "3 files could not be read" instead of quietly
/// showing fewer recordings than exist.
class RecordingsRepository {
  RecordingsRepository._();
  static final instance = RecordingsRepository._();

  static const _folder = 'recorder';



  int unreadable = 0;

  /// Attempts that produced no file at all. The screen says these out loud.
  List<FailedAttempt> failures = const [];

  Future<Directory?> _dir() async {
    try {
      final base = await getExternalStorageDirectory();
      if (base == null) return null;
      final dir = Directory('${base.path}/$_folder');
      return await dir.exists() ? dir : null;
    } on Object {
      return null;
    }
  }

  /// Newest first. Never throws: an unreadable folder is an empty list, which the screen explains.
  Future<List<PrismRecording>> list() async {
    unreadable = 0;
    failures = const [];
    final dir = await _dir();
    if (dir == null) return const [];
    final out = <PrismRecording>[];
    final wavs = <String>{};
    final logs = <File>[];
    try {
      await for (final entry in dir.list()) {
        if (entry is! File) continue;
        if (entry.path.endsWith('.wav')) wavs.add(entry.path);
        if (entry.path.endsWith('.log')) logs.add(entry);
      }
      for (final path in wavs) {
        try {
          out.add(await read(File(path)));
        } on Object {
          unreadable++;
        }
      }
      // A log with no recording beside it is a failed attempt, not noise: it is the only evidence
      // of what the phone did with the audio.
      final failed = <FailedAttempt>[];
      for (final log in logs) {
        if (wavs.contains('${log.path.substring(0, log.path.length - 4)}.wav')) continue;
        final fields = await _logFields(log);
        if (fields['state'] != 'failed') continue;
        failed.add(
          FailedAttempt(
            startedAt: _startedFromLog(log) ?? DateTime.now(),
            blocked: (fields['blockedAll'] ?? fields['blocked'] ?? '')
                .split(',')
                .where((s) => s.isNotEmpty)
                .toList(),
            reason: fields['reason'],
          ),
        );
      }
      failed.sort((a, b) => b.startedAt.compareTo(a.startedAt));
      failures = failed;
    } on Object {
      return const [];
    }
    out.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return out;
  }

  DateTime? _startedFromLog(File log) => _startedFromName(log);

  /// Reads a slice of the audio and asks whether it is all zeros. The helper logs `silent=true`
  /// when it knows, but a recording whose log is gone still has to be judged, and a file of zeros
  /// played back sounds exactly like a broken feature.
  Future<bool> _isSilentData(File file, int bytes) async {
    if (bytes <= _wavHeaderBytes) return false; // emptiness is its own problem, reported separately
    final raf = await file.open();
    try {
      await raf.setPosition(_wavHeaderBytes);
      final sample = await raf.read(128 * 1024);
      if (sample.isEmpty) return false;
      return sample.every((b) => b == 0);
    } on Object {
      return false;
    } finally {
      await raf.close();
    }
  }

  /// The helper's log is `key=value` lines; the last value of a key wins.
  Future<Map<String, String>> _logFields(File log) async {
    try {
      if (!await log.exists()) return const {};
      final out = <String, String>{};
      for (final line in (await log.readAsString()).split('\n')) {
        final i = line.indexOf('=');
        if (i <= 0) continue;
        out[line.substring(0, i).trim()] = line.substring(i + 1).trim();
      }
      return out;
    } on Object {
      return const {};
    }
  }

  /// Reads one recording. Public so the tests can point it at real WAV files.
  Future<PrismRecording> read(File file) async {
    final stat = await file.stat();
    final base = file.path.substring(0, file.path.length - 4);
    final meta = await _meta(base);
    final log = await _logFields(File('$base.log'));
    // A helper that was killed mid-call used to leave a header claiming zero bytes. Judge the file
    // by its real length, and repair the header so a player accepts it too.
    final header = await _wavHeader(file);
    final realData = stat.size - _wavHeaderBytes;
    final headerLies = realData > 0 && (header.dataBytes <= 0 || header.dataBytes > realData);
    if (headerLies) await _repairHeader(file, realData, header.sampleRate);
    final byteRate = header.byteRate > 0 ? header.byteRate : 96_000;
    final seconds = realData > 0 ? realData ~/ byteRate : 0;
    return PrismRecording(
      file: file,
      startedAt: meta['startedAt'] != null
          ? DateTime.fromMillisecondsSinceEpoch(meta['startedAt'] as int)
          : _startedFromName(file) ?? stat.modified,
      number: meta['number'] as String? ?? _numberFromName(file),
      bytes: stat.size,
      seconds: seconds,
      source: meta['source'] as String? ?? log['source'],
      title: meta['title'] as String?,
      starred: meta['starred'] == true,
      silent: log['silent'] == 'true' || await _isSilentData(file, stat.size),
      blocked: (log['blocked'] ?? '').split(',').where((s) => s.isNotEmpty).toList(),
      failedReason: log['state'] == 'failed' ? log['reason'] : null,
      farEnd: log['farEnd'],
    );
  }

  /// The helper's own name carries when it started and who it was with.
  DateTime? _startedFromName(File file) {
    final stem = file.uri.pathSegments.last.replaceAll(RegExp(r'\.wav$'), '');
    final millis = int.tryParse(stem.split('_').first);
    return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
  }

  String? _numberFromName(File file) {
    final stem = file.uri.pathSegments.last.replaceAll(RegExp(r'\.wav$'), '');
    final parts = stem.split('_');
    return parts.length < 2 || parts[1].isEmpty ? null : parts[1];
  }

  /// What the WAV header claims. Never trusted on its own: a killed helper leaves it at zero.
  Future<({int seconds, int sampleRate, int byteRate, int dataBytes})> _wavHeader(File file) async {
    final raf = await file.open();
    try {
      final head = await raf.read(44);
      if (head.length < 44) return (seconds: 0, sampleRate: 0, byteRate: 0, dataBytes: 0);
      final data = ByteData.sublistView(Uint8List.fromList(head));
      final byteRate = data.getUint32(28, Endian.little);
      final dataBytes = data.getUint32(40, Endian.little);
      final sampleRate = data.getUint32(24, Endian.little);
      return (
        seconds: byteRate == 0 ? 0 : dataBytes ~/ byteRate,
        sampleRate: sampleRate == 0 ? 48_000 : sampleRate,
        byteRate: byteRate,
        dataBytes: dataBytes,
      );
    } finally {
      await raf.close();
    }
  }

  /// Writes a correct 44-byte WAV header in place, leaving the audio untouched. This is what makes
  /// a recording from an older, killed helper playable without recording it again.
  Future<void> _repairHeader(File file, int dataBytes, int sampleRate) async {
    final byteRate = sampleRate * 2;
    Uint8List le32(int v) => Uint8List.fromList([
      v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff,
    ]);
    Uint8List le16(int v) => Uint8List.fromList([v & 0xff, (v >> 8) & 0xff]);
    final header = <int>[
      ...'RIFF'.codeUnits,
      ...le32(dataBytes + 36),
      ...'WAVEfmt '.codeUnits,
      ...le32(16),
      ...le16(1),
      ...le16(1),
      ...le32(sampleRate),
      ...le32(byteRate),
      ...le16(2),
      ...le16(16),
      ...'data'.codeUnits,
      ...le32(dataBytes),
    ];
    final raf = await file.open(mode: FileMode.append);
    try {
      await raf.setPosition(0);
      await raf.writeFrom(header);
    } on Object {
      // A file we cannot repair is still listed; the player will simply refuse it.
    } finally {
      await raf.close();
    }
  }

  Future<Map<String, Object?>> _meta(String base) async {
    try {
      final file = File('$base.json');
      if (!await file.exists()) return const {};
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, Object?> ? decoded : const {};
    } on Object {
      return const {};
    }
  }

  Future<void> _writeMeta(String base, Map<String, Object?> meta) async {
    await File('$base.json').writeAsString(jsonEncode(meta));
  }

  Future<void> rename(PrismRecording r, String title) async {
    final base = r.file.path.substring(0, r.file.path.length - 4);
    await _writeMeta(base, {
      ...await _meta(base),
      'title': title,
      'startedAt': r.startedAt.millisecondsSinceEpoch,
      'number': r.number,
    });
  }

  Future<void> star(PrismRecording r, bool starred) async {
    final base = r.file.path.substring(0, r.file.path.length - 4);
    await _writeMeta(base, {
      ...await _meta(base),
      'starred': starred,
      'startedAt': r.startedAt.millisecondsSinceEpoch,
      'number': r.number,
    });
  }

  /// Deletes recordings older than [days], and returns how many went. Zero days means keep
  /// everything, which is what "Never" means in the setting.
  Future<int> prune(int days) async {
    if (days <= 0) return 0;
    final cutoff = DateTime.now().subtract(Duration(days: days));
    var removed = 0;
    for (final recording in await list()) {
      if (recording.startedAt.isBefore(cutoff)) {
        await delete(recording);
        removed++;
      }
    }
    return removed;
  }

  /// Deletes the recording and the two sidecars that belong to it.
  Future<void> delete(PrismRecording r) async {
    final base = r.file.path.substring(0, r.file.path.length - 4);
    for (final path in [r.file.path, '$base.log', '$base.json']) {
      final f = File(path);
      try {
        if (await f.exists()) await f.delete();
      } on Object {
        // One sidecar failing must not stop the recording itself from being deleted.
      }
    }
  }
}
