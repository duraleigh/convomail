import 'package:convomail/platform/windows_look.dart';
import 'package:convomail/ui/shell/pc_shell.dart';
import 'package:convomail/ui/shell/window_bar.dart';
import 'package:convomail/ui/theme/pc_theme.dart';
import 'package:convomail/ui/theme/phone_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the three window buttons ask Windows to minimize, maximize and close', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('window_manager');
    final asked = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      asked.add(call.method);
      return call.method == 'isMaximized' ? false : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(ProviderScope(
      overrides: [windowChromeProvider.overrideWith((ref) => true)],
      child: MaterialApp(theme: PcTheme.dark(WinLook.standard), home: const Scaffold(body: Align(alignment: Alignment.topRight, child: WindowButtons()))),
    ));
    await tester.pumpAndSettle();

    for (final name in ['window-minimize', 'window-maximize', 'window-close']) {
      await tester.tap(find.byKey(ValueKey(name)));
      await tester.pump();
    }
    expect(asked, containsAllInOrder(['minimize', 'maximize', 'close']));
    // The buttons sit at the window's top right corner.
    expect(tester.getTopRight(find.byKey(const ValueKey('window-close'))), tester.getTopRight(find.byType(Scaffold)));
  });

  test('the PC theme takes its one color from Windows and is see-through only when Windows is', () {
    const blue = WinLook(accent: Color(0xFF0078D4), accentOnDark: Color(0xFF60CDFF), accentOnLight: Color(0xFF005FB8), transparency: true);
    final dark = PcTheme.dark(blue);
    expect(dark.colorScheme.primary, const Color(0xFF60CDFF));
    expect(PcTheme.light(blue).colorScheme.primary, const Color(0xFF005FB8));
    final glass = dark.extension<PhoneLook>()!;
    expect(glass.pc, isTrue);
    expect(glass.glass, isTrue);
    expect(glass.chrome.a, closeTo(PcTheme.chromeOpacity, 0.01));
    const plain = WinLook(accent: Color(0xFF0078D4), accentOnDark: Color(0xFF60CDFF), accentOnLight: Color(0xFF005FB8), transparency: false);
    final solid = PcTheme.dark(plain).extension<PhoneLook>()!;
    expect(solid.glass, isFalse);
    expect(solid.chrome.a, 1);
    expect(solid.panel.a, 1);
  });

  test('light mode is see-through too, a little more than dark; both more than before', () {
    const blue = WinLook(accent: Color(0xFF0078D4), accentOnDark: Color(0xFF60CDFF), accentOnLight: Color(0xFF005FB8), transparency: true);
    final light = PcTheme.light(blue).extension<PhoneLook>()!;
    final dark = PcTheme.dark(blue).extension<PhoneLook>()!;
    expect(light.glass, isTrue);
    expect(light.chrome.a, closeTo(PcTheme.chromeOpacityLight, 0.01));
    expect(light.chrome.a, lessThan(dark.chrome.a));
    expect(dark.chrome.a, lessThan(0.8));
  });

  test('my own color takes the place of Windows\' accent; easy-to-read shades of it for words', () {
    const blue = WinLook(accent: Color(0xFF0078D4), accentOnDark: Color(0xFF60CDFF), accentOnLight: Color(0xFF005FB8), transparency: true);
    const green = Color(0xFF43A047);
    final mine = blue.withColor(green);
    expect(mine.accent, green);
    expect(mine.transparency, isTrue, reason: 'the see-through look stays as Windows has it');
    expect(HSLColor.fromColor(mine.accentOnDark).lightness, greaterThanOrEqualTo(0.65));
    expect(HSLColor.fromColor(mine.accentOnLight).lightness, lessThanOrEqualTo(0.41));
    expect(PcTheme.dark(mine).colorScheme.primary, mine.accentOnDark);
    expect(PcTheme.light(mine).colorScheme.primary, mine.accentOnLight);
  });
}
