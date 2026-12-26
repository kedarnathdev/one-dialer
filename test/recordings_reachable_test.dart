import 'package:dialer/features/recordings/recordings_screen.dart';
import 'package:dialer/features/settings/call_recording_screen.dart';
import 'package:dialer/l10n/app_localizations.dart';
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// The recordings list must be reachable on a phone with no companion recorder installed. It was
/// not: the settings row lived inside a branch that only opened when the companion answered, so
/// the feature existed and could not be found.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('com.syedarhamraza.dialer/telecom'), (call) async {
      // A phone with no companion: every recorder method answers nothing at all.
      if (call.method == 'getCallSettings') {
        return <String, Object?>{'recordingConsent': true, 'autoRecordMode': 'off'};
      }
      return null;
    });
    for (final channel in const [
      'plugins.flutter.io/path_provider',
      'prism/recorder',
      'prism/playback',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), (call) async => null);
    }
  });

  testWidgets('Settings › Call recording offers the list with no companion installed', (tester) async {
    final base = OneUITheme.darkTheme;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: base,
        home: const CallRecordingScreen(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final row = find.text('Recordings');
    expect(row, findsOneWidget, reason: 'the recordings row must not wait on the companion');

    await tester.ensureVisible(row);
    await tester.pump();
    await tester.tap(row);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.byType(RecordingsScreen), findsOneWidget);

    // And it explains itself rather than showing a blank list: the empty state names what to do.
    expect(find.text('No recordings yet'), findsOneWidget);
    expect(
      find.textContaining('tap Record on the call screen'),
      findsOneWidget,
      reason: 'an empty list has to tell him how a recording gets there',
    );
  });
}
