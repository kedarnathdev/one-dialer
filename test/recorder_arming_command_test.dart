import 'package:dialer/core/recorder/recorder_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

/// The arming command is the one interaction this design costs him, and it has been broken once:
/// the computer expanded the phone's `$(pm path …)` and the helper exited with an empty classpath,
/// silently, because everything went to /dev/null. These assertions are the guard.
void main() {
  final bridge = RecorderBridge.instance;
  const dir = '/storage/emulated/0/Android/data/com.kedarnathdev.prism/files/recorder';
  const token = 'tok3n';

  test('the device command survives being wrapped in single quotes', () {
    final command = bridge.deviceCommand(dir, token);
    // The computer wraps this in '…', so a quote of its own would end the wrapper early.
    expect(command.contains("'"), isFalse, reason: 'a single quote would break the wrapper');
    expect(command.contains('"'), isFalse, reason: 'double quotes invite host-side expansion');
  });

  test('nothing is thrown away: failures land in boot.log', () {
    final command = bridge.deviceCommand(dir, token);
    expect(command.contains('/dev/null'), isFalse);
    expect(command.contains('> $dir/boot.log 2>&1'), isTrue);
  });

  test('the fallback asks the phone with cmd package, never with the broken pm', () {
    final command = bridge.deviceCommand(dir, token);
    // His phone's pm wrapper answers nothing ("pm list" -> "list: inaccessible or not found"),
    // which reads as an empty classpath and kills the helper before it writes a byte.
    expect(command.contains('cmd package path'), isTrue);
    expect(command.contains('pm path'), isFalse);
    expect(command.contains('sed'), isFalse);
    expect(command.contains(r'${APK#package:}'), isTrue);
  });

  test('it makes its own folder first, so a failed start has somewhere to write', () {
    final command = bridge.deviceCommand(dir, token);
    expect(command.startsWith('mkdir -p $dir;'), isTrue);
    // The log redirection must come after the folder exists, or the shell fails before anything runs.
    expect(command.indexOf('mkdir -p'), lessThan(command.indexOf('boot.log')));
  });

  test('it starts the helper detached, by its real class name, with folder and token', () {
    final command = bridge.deviceCommand(dir, token);
    expect(command.contains('setsid app_process /system/bin'), isTrue);
    expect(command.contains('com.syedarhamraza.dialer.recorder.ShellMain'), isTrue);
    expect(command.contains(dir), isTrue);
    expect(command.contains(token), isTrue);
  });
}
