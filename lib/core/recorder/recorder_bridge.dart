import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'recorder_state.dart';

/// Everything Prism knows about the recorder, and the only place that knows it.
///
/// The privileged half ([ShellMain] in Kotlin, run as the shell user) and this app talk through
/// files in the app's own external directory, because a socket would need the INTERNET permission
/// and Prism asks for no network permission at all. Both uids can reach:
///
///   /sdcard/Android/data/com.kedarnathdev.prism/files/recorder/
///
/// Nothing here throws at the caller: every failure comes back as a [RecorderStatus] with a reason
/// a person can read, because a missing helper must never look like a crash.
class RecorderBridge {
  RecorderBridge._();
  static final instance = RecorderBridge._();

  static const _folder = 'recorder';
  static const _helperChannel = MethodChannel('prism/recorder');

  /// The package the command starts the helper out of; the Kotlin namespace is not the app id.
  static const _package = 'com.kedarnathdev.prism';
  static const _helperClass = 'com.syedarhamraza.dialer.recorder.ShellMain';

  Directory? _cachedDir;
  String? _token;

  Future<Directory?> _dir() async {
    if (_cachedDir != null) return _cachedDir;
    try {
      final base = await getExternalStorageDirectory();
      if (base == null) return null;
      final dir = Directory('${base.path}/$_folder');
      if (!await dir.exists()) await dir.create(recursive: true);
      return _cachedDir = dir;
    } on Object {
      return null;
    }
  }

  /// Creates the recorder folder if it is missing, and says whether it is there. The Call
  /// recording screen calls this on open, so the command it prints always has somewhere to write.
  Future<bool> ensureFolder() async => await _dir() != null;

  /// The token the helper was armed with. Written once, kept for the life of the install, and
  /// printed in the arming command, so the app and the helper agree without the user copying it.
  Future<String?> armToken() async {
    if (_token != null) return _token;
    final dir = await _dir();
    if (dir == null) return null;
    final file = File('${dir.path}/token');
    try {
      if (await file.exists()) {
        final saved = (await file.readAsString()).trim();
        if (saved.isNotEmpty) return _token = saved;
      }
      final fresh = _randomToken();
      await file.writeAsString(fresh);
      return _token = fresh;
    } on Object {
      return null;
    }
  }

  String _randomToken() {
    const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final random = Random.secure();
    return List.generate(12, (_) => alphabet[random.nextInt(alphabet.length)]).join();
  }

  /// The one line he pastes into a terminal on his computer. Complete: the APK path, the folder
  /// and the token are all already in it, so nothing is copied from one screen to another.
  ///
  /// Two things here are load-bearing and were both wrong once:
  ///  * single quotes around the device command, so the computer's shell passes it through
  ///    untouched and the phone is the only thing that expands anything;
  ///  * the APK path written out literally, so there is nothing to expand in the first place.
  ///  * output goes to boot.log in the recorder folder, never to /dev/null: a helper that dies must
  ///    leave a reason behind, because the app shows it and he should never need a cat command.
  Future<String> armingCommand() async {
    await _loadApkPath();
    final dir = await _dir();
    final token = await armToken();
    if (dir == null || token == null) return '';
    return "adb shell '${deviceCommand(dir.path, token)}'";
  }

  /// The same command without the computer: what a terminal app on the phone runs (Termux).
  Future<String> phoneCommand() async {
    await _loadApkPath();
    final dir = await _dir();
    final token = await armToken();
    if (dir == null || token == null) return '';
    return deviceCommand(dir.path, token);
  }

  String deviceCommand(String dir, String token) {
    // The folder first: the app creates it, but a command that assumes it exists fails with
    // nowhere to write its own log, which is exactly how the first attempt died silently.
    final prepare = 'mkdir -p $dir; ';
    final run = 'setsid app_process /system/bin $_helperClass $dir $token > $dir/boot.log 2>&1 &';
    final apk = _apkPath;
    if (apk != null && apk.isNotEmpty) {
      return '$prepare' 'CLASSPATH=$apk $run';
    }
    // No path from Android (the channel is missing): ask the phone. `cmd package`, never `pm`:
    // his phone's pm wrapper is broken and answers nothing, which reads as an empty classpath.
    // Deliberately free of single quotes, because the whole command is wrapped in them for the
    // computer's shell; a quote in here would end the wrapper and hand the rest to the laptop.
    return '${prepare}APK=\$(cmd package path $_package | head -1); '
        'CLASSPATH=\${APK#package:} $run';
  }

  String? _apkPath;

  Future<void> _loadApkPath() async {
    try {
      _apkPath = await _helperChannel.invokeMethod<String>('apkPath');
    } on Object {
      _apkPath = null;
    }
  }

  /// The last lines the helper wrote when it started, if it left any. Null when there is no log.
  Future<String?> bootLog() async {
    final dir = await _dir();
    if (dir == null) return null;
    try {
      final log = File('${dir.path}/boot.log');
      if (!await log.exists()) return null;
      final text = (await log.readAsString()).trim();
      if (text.isEmpty) return null;
      final lines = text.split('\n').where((l) => l.trim().isNotEmpty).toList();
      return lines.skip(lines.length > 4 ? lines.length - 4 : 0).join('\n');
    } on Object {
      return null;
    }
  }

  /// Reads the helper's heartbeat and the last recording's result. Never throws.
  Future<RecorderStatus> status() async {
    final dir = await _dir();
    if (dir == null) {
      return const RecorderStatus(
        state: RecorderState.unavailable,
        reason: 'Prism could not create its recordings folder, so the recorder has nowhere to '
            'write. Reinstalling the app usually gives it a fresh one.',
      );
    }
    final armed = File('${dir.path}/armed');
    final ctl = File('${dir.path}/ctl');
    try {
      final armedText = await armed.exists() ? await armed.readAsString() : '';
      final pid = RegExp(r'pid=(\d+)').firstMatch(armedText)?.group(1);
      final fileToken = RegExp(r'token=(\S+)').firstMatch(armedText)?.group(1);
      final helperAlive = await _helperAlive(armed, pid, fileToken);
      final ctlText = await ctl.exists() ? (await ctl.readAsString()).trim() : '';
      if (ctlText.startsWith('recording')) {
        return RecorderStatus(state: RecorderState.recording, helperAlive: true);
      }
      if (!helperAlive) {
        final log = await bootLog();
        return RecorderStatus(
          state: RecorderState.notArmed,
          helperAlive: false,
          // When the helper tried to start and died, its own last words are the explanation. A
          // generic "not running" on top of a real error is the silent failure we already shipped once.
          reason: log == null
              ? 'The recorder is not running and left no log, so either it was never started or '
                    'it had nowhere to write. If you just turned developer options off, that is '
                    'what stopped it: turn them back on, run the command again, and leave them on '
                    'while you record.'
              : 'The recorder started and stopped. It said: ${log.split('\n').last}',
          detail: log,
        );
      }
      return const RecorderStatus(state: RecorderState.armed, helperAlive: true);
    } on Object catch (e) {
      return RecorderStatus(
        state: RecorderState.unavailable,
        reason: 'The recorder folder could not be read ($e).',
      );
    }
  }

  /// How long a heartbeat stays good for: three of the helper's 20-second beats.
  static const _heartbeatWindow = Duration(seconds: 65);

  /// Is the helper running?
  ///
  /// Not by asking /proc: the helper runs as the shell user, and Android does not let an ordinary
  /// app look inside another uid's process, so that check answers "dead" for a perfectly healthy
  /// helper. It did exactly that on his phone while the process was demonstrably alive.
  ///
  /// The truth is the heartbeat: the helper rewrites `armed` every twenty seconds, so a recent
  /// mtime means alive. The token must match ours, so a leftover file from an earlier install
  /// cannot look like a running helper. /proc is only ever corroboration: readable and gone means
  /// dead, unreadable means we learn nothing and the heartbeat decides.
  Future<bool> _helperAlive(File armed, String? pid, String? fileToken) async {
    final DateTime modified;
    try {
      modified = (await armed.stat()).modified;
    } on Object {
      return false;
    }
    // null = we could not look, which is the normal case for another user's process.
    bool? procExists;
    final number = int.tryParse(pid ?? '');
    if (number != null) {
      try {
        procExists = await Directory('/proc/$number').exists();
      } on Object {
        procExists = null;
      }
    }
    return heartbeatSaysAlive(
      now: DateTime.now(),
      modified: modified,
      fileToken: fileToken,
      token: await armToken(),
      procExists: procExists,
    );
  }

  /// The liveness decision on its own, so it can be tested without a phone.
  ///
  /// [procExists] is null when /proc could not be read, which is what happens for a process owned
  /// by another user and must never count as death.
  static bool heartbeatSaysAlive({
    required DateTime now,
    required DateTime modified,
    required String? fileToken,
    required String? token,
    required bool? procExists,
    Duration window = _heartbeatWindow,
  }) {
    if (token == null || fileToken == null || fileToken != token) return false;
    if (now.difference(modified) > window) return false;
    if (procExists == false) return false;
    return true;
  }

  /// Asks the helper to start writing [name].wav. False when it could not be asked.
  Future<bool> start(String name) async {
    final dir = await _dir();
    final token = await armToken();
    if (dir == null || token == null) return false;
    try {
      await File('${dir.path}/ctl').writeAsString('start $token $name');
      return true;
    } on Object {
      return false;
    }
  }

  Future<bool> stop() async {
    final dir = await _dir();
    final token = await armToken();
    if (dir == null || token == null) return false;
    try {
      await File('${dir.path}/ctl').writeAsString('stop $token');
      return true;
    } on Object {
      return false;
    }
  }
}

/// What the recorder is doing right now, and — when it cannot record — why, in words a person can
/// act on. The call screen and the recordings page both read this and nothing else.
class RecorderStatus {
  const RecorderStatus({required this.state, this.helperAlive = false, this.reason, this.detail});

  final RecorderState state;
  final bool helperAlive;

  /// Null when nothing is wrong. Otherwise one sentence naming the problem and the fix.
  final String? reason;

  /// The helper's own last words, when it left any. Shown under [reason], never instead of it.
  final String? detail;

  bool get canStart => state == RecorderState.armed;
}
