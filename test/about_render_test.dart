import 'package:dialer/features/settings/about_screen.dart';
import 'package:dialer/l10n/app_localizations.dart';
import 'package:dialer/theme/one_ui_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Renders Settings › About at the phone's size so the attribution can be read, not just searched
/// for. Run with `flutter test test/about_render_test.dart --update-goldens` to rewrite the image.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('com.syedarhamraza.dialer/telecom'), (call) async => null);
  });

  testWidgets('About at 1264x2780, 450 dpi', (tester) async {
    // Real glyphs rather than the test placeholder font: the whole point is that a person can
    // read the attribution. The bundled Roboto is the only font in the repo.
    final loader = FontLoader('Roboto')..addFont(rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
    await loader.load();

    tester.view.physicalSize = const Size(1264, 2780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final base = OneUITheme.darkTheme;
    final theme = base.copyWith(textTheme: base.textTheme.apply(fontFamily: 'Roboto'));

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme,
        home: const DefaultTextStyle(
          style: TextStyle(fontFamily: 'Roboto', color: Color(0xE6FFFFFF), fontSize: 15),
          child: Scaffold(body: AboutScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(find.byType(AboutScreen), matchesGoldenFile('goldens/about.png'));
  });
}
