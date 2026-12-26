import 'package:dialer/core/recorder/recorder_bridge.dart';
import 'package:dialer/core/recorder/recorder_state.dart';
import 'package:dialer/core/telecom/call_info.dart';
import 'package:dialer/features/in_call/call_control_panel.dart';
import 'package:dialer/l10n/app_localizations.dart';
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The call panel at the phone's own size, in the two states the record button has: idle before
/// recording, and recording. The images are the check, because the difference between them is a
/// colour and a label, which no assertion reads as well as a person does.
/// Rewrite with `flutter test test/call_panel_recorder_test.dart --update-goldens`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in const [
      'com.syedarhamraza.dialer/telecom',
      'plugins.flutter.io/path_provider',
      'dev.flutter.pigeon.path_provider_android.PathProviderApi.getExternalStorageDirectory',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), (call) async => null);
    }
  });

  Future<void> render(WidgetTester tester, RecorderStatus status, String name) async {
    // Real glyphs, not the test placeholder: the label is half of what this harness checks.
    final loader = FontLoader('Roboto')..addFont(rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
    await loader.load();
    tester.view.physicalSize = const Size(1264, 2780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final call = CallInfo(
      id: 'golden',
      state: CallState.active,
      number: '+917989222102',
      connectTime: DateTime(2026, 12, 26, 21, 3),
    );
    final base = OneUITheme.darkTheme;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: base.copyWith(textTheme: base.textTheme.apply(fontFamily: 'Roboto')),
        home: Scaffold(
          backgroundColor: const Color(0xFF0B0B0C),
          body: Align(
            alignment: Alignment.bottomCenter,
            child: CallControlPanel(
              call: call,
              audio: const AudioInfo(),
              callCount: 1,
              progress: 1,
              animating: false,
              keypadOpen: false,
              width: 411,
              compact: false,
              landscape: false,
              onDigit: (_) {},
              onToggle: () {},
              recorderOverride: status,
            ),
          ),
        ),
      ),
    );
    // Not pumpAndSettle: the panel polls the recorder on a timer that never settles.
    await tester.pump(const Duration(milliseconds: 600));
    // The hang-up handset is an asset image, and an undecoded asset paints as nothing: without
    // this the first golden in the file showed an End pill with no glyph at all. Decode it, then
    // assert it is there in every state so a missing glyph cannot pass as a golden again.
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/icons/handset.png'),
        tester.element(find.byType(CallControlPanel)),
      ),
    );
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is ImageIcon &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName == 'assets/icons/handset.png',
      ),
      findsOneWidget,
      reason: 'the End pill must carry its hang-up glyph in every state',
    );
    await expectLater(find.byType(CallControlPanel), matchesGoldenFile('goldens/$name'));
  }

  testWidgets('record button before recording', (tester) async {
    await render(
      tester,
      const RecorderStatus(state: RecorderState.armed, helperAlive: true),
      'call_panel_idle.png',
    );
  });

  testWidgets('record button while recording', (tester) async {
    await render(
      tester,
      const RecorderStatus(state: RecorderState.recording, helperAlive: true),
      'call_panel_recording.png',
    );
  });
}
