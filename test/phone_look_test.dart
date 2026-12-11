import 'dart:io';
import 'dart:ui' as ui;

import 'package:convomail/ui/theme/phone_theme.dart';
import 'package:convomail/ui/theme/symbols.dart';
import 'package:convomail/ui/widgets/app_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _loadFonts() async {
  final sans = FontLoader('Google Sans')..addFont(Future.value(ByteData.sublistView(File('assets/fonts/GoogleSans.ttf').readAsBytesSync())));
  await sans.load();
  final sym = FontLoader('MaterialSymbolsOutlined')..addFont(Future.value(ByteData.sublistView(File('assets/fonts/MaterialSymbolsOutlined.ttf').readAsBytesSync())));
  await sym.load();
}

double _width(String words, FontWeight w) {
  final p = TextPainter(text: TextSpan(text: words, style: TextStyle(fontFamily: 'Google Sans', fontSize: 40, fontWeight: w)), textDirection: TextDirection.ltr)..layout();
  return p.width;
}

void main() {
  test('the phone takes its colors from the wallpaper: the roles the phone gives are used as given', () {
    final wall = {
      for (final side in ['light', 'dark'])
        for (final (i, r) in ['primary', 'on_primary', 'primary_container', 'on_primary_container', 'secondary', 'on_secondary', 'secondary_container', 'on_secondary_container', 'surface', 'on_surface', 'surface_container', 'surface_container_high', 'surface_container_highest', 'surface_container_low', 'surface_container_lowest', 'on_surface_variant', 'outline', 'outline_variant'].indexed)
          'system_${r}_$side': 0xFF000000 | ((side == 'dark' ? 0x10 : 0xE0) << 16) | (i * 9),
    };
    final dark = PhoneTheme.scheme(wall, Brightness.dark);
    final light = PhoneTheme.scheme(wall, Brightness.light);
    expect(dark.primary, const Color(0xFF100000));
    expect(light.primary, const Color(0xFFE00000));
    expect(dark.surfaceContainer, Color(0xFF100000 | (10 * 9)));
    // The page is the tinted container; a row is the plain surface.
    final look = PhoneTheme.dark(wall).extension<PhoneLook>()!;
    expect(look.page, dark.surfaceContainer);
    expect(look.row, dark.surface);
  });

  test('a phone that gives only its five color ranges (Android 12 and 13) still gets its own colors', () {
    final wall = <String, int>{};
    const steps = [0, 10, 50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 1000];
    for (final r in ['accent1', 'accent2', 'accent3', 'neutral1', 'neutral2']) {
      for (final (i, s) in steps.indexed) {
        final v = 255 - (i * 255 ~/ 12);
        wall['system_${r}_$s'] = 0xFF000000 | (r == 'accent1' ? (v << 8) : (v << 16) | (v << 8) | v);
      }
    }
    final light = PhoneTheme.scheme(wall, Brightness.light);
    final standard = PhoneTheme.scheme(null, Brightness.light);
    expect(light.primary, isNot(standard.primary));
    // Primary sits at the 600 step of the first range in the light look.
    expect(light.primary, Color(wall['system_accent1_600']!));
    expect(PhoneTheme.scheme(wall, Brightness.dark).primary, Color(wall['system_accent1_200']!));
  });

  test('with no wallpaper colors the standard blue look is used', () {
    expect(PhoneTheme.scheme(null, Brightness.dark).brightness, Brightness.dark);
    expect(PhoneTheme.light(null).textTheme.bodyLarge!.fontFamily, 'Google Sans');
  });

  testWidgets('in the phone look a picture is drawn from Google\'s outlined set, and bold words are bolder', (tester) async {
    await tester.runAsync(_loadFonts);
    await tester.pumpWidget(MaterialApp(
      theme: PhoneTheme.dark(null),
      home: const Row(children: [AppIcon(Icons.star_rounded, key: ValueKey('on')), AppIcon(Icons.star_outline_rounded, key: ValueKey('off')), AppIcon(Icons.archive_outlined, key: ValueKey('a'))]),
    ));
    Icon inner(String k) => tester.widget<Icon>(find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(Icon)));
    expect(inner('on').icon!.fontFamily, 'MaterialSymbolsOutlined');
    expect(inner('on').icon, Sym.star);
    expect(inner('on').fill, 1);
    expect(inner('off').fill, 0);
    expect(inner('a').icon, Sym.archive);
    // The one font file holds every weight: bold must come out wider than regular.
    expect(_width('Dana Whitfield', FontWeight.w700), greaterThan(_width('Dana Whitfield', FontWeight.w400) + 4));
    expect(_width('Dana Whitfield', FontWeight.w500), greaterThan(_width('Dana Whitfield', FontWeight.w400)));
    expect(ui.PlatformDispatcher.instance, isNotNull);
  });

  testWidgets('on the PC the same picture stays the Material one', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: ThemeData(), home: const AppIcon(Icons.archive_outlined, key: ValueKey('a'))));
    expect(tester.widget<Icon>(find.byType(Icon)).icon, Icons.archive_outlined);
  });
}
