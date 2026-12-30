import 'package:convomail/app/settings.dart';
import 'package:convomail/platform/windows_look.dart';
import 'package:convomail/store/settings_store.dart';
import 'package:convomail/ui/screens/settings/pc_color_section.dart';
import 'package:convomail/ui/theme/pc_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<(ProviderContainer, InMemorySettingsStore)> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = InMemorySettingsStore();
    final container = ProviderContainer(overrides: [settingsStoreProvider.overrideWith((ref) => store)]);
    addTearDown(container.dispose);
    const win = WinLook(accent: Color(0xFF0078D4), accentOnDark: Color(0xFF60CDFF), accentOnLight: Color(0xFF005FB8), transparency: true);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: PcTheme.light(win), home: const Scaffold(body: Padding(padding: EdgeInsets.all(16), child: PcColorSection()))),
    ));
    await tester.pumpAndSettle();
    return (container, store);
  }

  testWidgets('Windows accent color is the usual; My color shows 12 ready colors and Custom; back again clears it', (tester) async {
    final (container, store) = await pump(tester);
    expect(container.read(settingsProvider).pcColor, isNull);
    expect(find.byKey(const ValueKey('pc-color-custom')), findsNothing, reason: 'nothing to pick while Windows decides');

    await tester.tap(find.text('My color'));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).pcColor, WinLook.standard.accent.toARGB32(), reason: 'starts from the Windows color, so nothing jumps');
    for (final (name, _) in pcReadyColors) {
      expect(find.byKey(ValueKey('pc-color-${name.toLowerCase().replaceAll(' ', '-')}')), findsOneWidget);
    }
    expect(pcReadyColors, hasLength(12));

    await tester.tap(find.byKey(const ValueKey('pc-color-green')));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).pcColor, const Color(0xFF43A047).toARGB32());
    expect(await store.getSetting('appearance.pcColor'), 'ff43a047', reason: 'kept for next time');

    await tester.tap(find.text('Windows accent color'));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).pcColor, isNull);
    expect(await store.getSetting('appearance.pcColor'), '');
  });

  testWidgets('Custom: a typed color code is used', (tester) async {
    final (container, _) = await pump(tester);
    await tester.tap(find.text('My color'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pc-color-custom')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('pc-color-code')), '#123ABC');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pc-color-use')));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).pcColor, 0xFF123ABC);
  });

  testWidgets('a picked color is read back when Précis starts again', (tester) async {
    final store = InMemorySettingsStore();
    await store.putSetting('appearance.pcColor', 'ff8e24aa');
    final container = ProviderContainer(overrides: [settingsStoreProvider.overrideWith((ref) => store)]);
    addTearDown(container.dispose);
    container.read(settingsProvider);
    await tester.pump(const Duration(milliseconds: 10));
    expect(container.read(settingsProvider).pcColor, 0xFF8E24AA);
  });
}
