import 'package:flutter/material.dart';

import '../../platform/windows_look.dart';
import 'phone_theme.dart';

/// The PC's theme: the phone's look (its shapes, Google Sans, the outlined
/// pictures) in the colors Windows gives. Windows' light or dark mode sets
/// the grays; Windows' accent color is the one color; and with Windows'
/// "Transparency effects" on, the top row and the left list are acrylic and
/// the pages sit on a panel drawn as Mica.
abstract final class PcTheme {
  static ThemeData light(WinLook win) => _build(win, Brightness.light);
  static ThemeData dark(WinLook win) => _build(win, Brightness.dark);

  /// How much of the top row and the left list the tint covers; the rest is
  /// the blurred desktop. Lighter in light mode: a near-white tint hides
  /// what is behind far more than a dark one does, so at the same amount
  /// light mode looked plain.
  static const double chromeOpacity = 0.60;
  static const double chromeOpacityLight = 0.50;

  /// The same for the panel the pages sit on.
  static const double panelOpacity = 0.88;

  static ThemeData _build(WinLook win, Brightness brightness) {
    final contrast = win.contrast;
    if (contrast != null) return PhoneTheme.build(_contrastScheme(contrast), pc: _contrastLook(contrast));
    final s = scheme(win, brightness);
    final l = look(win, brightness);
    final base = PhoneTheme.build(s, pc: l);
    return base.copyWith(
      // Menus and pop-ups: Windows' own shapes, a hairline around them, and
      // words a size smaller than on a phone.
      popupMenuTheme: base.popupMenuTheme.copyWith(
        color: l.menu,
        elevation: 8,
        shadowColor: Colors.black,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: l.line)),
        textStyle: base.textTheme.bodyMedium,
        labelTextStyle: WidgetStatePropertyAll(base.textTheme.bodyMedium),
      ),
      dialogTheme: base.dialogTheme.copyWith(
        backgroundColor: l.card,
        elevation: 12,
        shadowColor: Colors.black,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28), side: BorderSide(color: l.line)),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 500),
        decoration: BoxDecoration(color: l.menu, borderRadius: BorderRadius.circular(6), border: Border.all(color: l.line)),
        textStyle: TextStyle(fontFamily: PhoneTheme.fontFamily, fontSize: 12, color: s.onSurface),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(3),
        thumbColor: WidgetStatePropertyAll(s.onSurface.withValues(alpha: 0.28)),
      ),
      // Compose is the accent itself, as Windows uses it for the one thing
      // that matters most.
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: s.primary,
        foregroundColor: s.onPrimary,
        elevation: 1,
        focusElevation: 1,
        hoverElevation: 2,
        highlightElevation: 1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        extendedPadding: const EdgeInsets.symmetric(horizontal: 18),
        extendedIconLabelSpacing: 12,
        extendedTextStyle: const TextStyle(fontFamily: PhoneTheme.fontFamily, fontSize: 15, fontWeight: FontWeight.w600),
      ),
    );
  }

  /// The page gray and the grays on it, plain (nothing see-through).
  static const _darkPage = Color(0xFF202020);
  static const _lightPage = Color(0xFFF3F3F3);

  static ColorScheme scheme(WinLook win, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final accent = win.accent;
    final pri = dark ? win.accentOnDark : win.accentOnLight;
    final page = dark ? _darkPage : _lightPage;
    // The pill for where you are, and the soft tint behind The Lede.
    final pill = win.transparency ? accent.withValues(alpha: dark ? 0.36 : 0.24) : Color.alphaBlend(accent.withValues(alpha: dark ? 0.36 : 0.24), page);
    final soft = win.transparency ? accent.withValues(alpha: dark ? 0.24 : 0.15) : Color.alphaBlend(accent.withValues(alpha: dark ? 0.24 : 0.15), page);
    final onPri = dark ? Color.lerp(accent, Colors.black, 0.88)! : Colors.white;
    final onTint = dark ? Color.lerp(win.accentOnDark, Colors.white, 0.72)! : Color.lerp(win.accentOnLight, Colors.black, 0.68)!;
    final base = ColorScheme.fromSeed(seedColor: accent, brightness: brightness);
    return base.copyWith(
      primary: pri,
      onPrimary: onPri,
      primaryContainer: soft,
      onPrimaryContainer: onTint,
      secondary: pri,
      onSecondary: onPri,
      secondaryContainer: pill,
      onSecondaryContainer: onTint,
      tertiary: pri,
      onTertiary: onPri,
      tertiaryContainer: soft,
      onTertiaryContainer: onTint,
      error: dark ? const Color(0xFFFF99A4) : const Color(0xFFC42B1C),
      onError: dark ? const Color(0xFF3B0A0F) : Colors.white,
      errorContainer: dark ? const Color(0xFF5A1D22) : const Color(0xFFFDE7E9),
      onErrorContainer: dark ? const Color(0xFFFFD9DC) : const Color(0xFF5A1D22),
      surface: dark ? const Color(0xFF2B2B2B) : Colors.white,
      onSurface: dark ? Colors.white : const Color(0xFF1B1B1B),
      surfaceDim: dark ? const Color(0xFF1C1C1C) : const Color(0xFFE5E5E5),
      surfaceBright: dark ? const Color(0xFF3A3A3A) : Colors.white,
      surfaceContainerLowest: dark ? const Color(0xFF1C1C1C) : Colors.white,
      surfaceContainerLow: dark ? const Color(0xFF262626) : const Color(0xFFF8F8F8),
      surfaceContainer: page,
      surfaceContainerHigh: dark ? const Color(0xFF2D2D2D) : const Color(0xFFEFEFEF),
      surfaceContainerHighest: dark ? const Color(0xFF353535) : const Color(0xFFEBEBEB),
      onSurfaceVariant: dark ? const Color(0xFFC8C8C8) : const Color(0xFF5D5D5D),
      outline: const Color(0xFF8A8A8A),
      outlineVariant: dark ? const Color(0xFF3A3A3A) : const Color(0xFFE2E2E2),
      inverseSurface: dark ? const Color(0xFFF3F3F3) : const Color(0xFF2B2B2B),
      onInverseSurface: dark ? const Color(0xFF1B1B1B) : const Color(0xFFF3F3F3),
      inversePrimary: dark ? win.accentOnLight : win.accentOnDark,
      surfaceTint: Colors.transparent,
      scrim: Colors.black,
      shadow: Colors.black,
    );
  }

  static PhoneLook look(WinLook win, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final page = dark ? _darkPage : _lightPage;
    Color w(double a) => Colors.white.withValues(alpha: a);
    Color k(double a) => Colors.black.withValues(alpha: a);
    if (!win.transparency) {
      return PhoneLook(
        pc: true,
        page: Colors.transparent,
        row: dark ? const Color(0xFF2B2B2B) : Colors.white,
        rowRead: dark ? const Color(0xFF262626) : const Color(0xFFF8F8F8),
        search: dark ? const Color(0xFF2D2D2D) : Colors.white,
        bar: dark ? const Color(0xFF2D2D2D) : Colors.white,
        menu: dark ? const Color(0xFF2C2C2C) : const Color(0xFFF9F9F9),
        chrome: dark ? const Color(0xFF191919) : const Color(0xFFE9E9E9),
        panel: page,
        card: dark ? const Color(0xFF2B2B2B) : Colors.white,
        tone: dark ? const Color(0xFF353535) : const Color(0xFFEBEBEB),
        line: dark ? const Color(0xFF3A3A3A) : const Color(0xFFE2E2E2),
        inset: page,
        cover: page,
      );
    }
    return PhoneLook(
      pc: true,
      glass: true,
      page: Colors.transparent,
      row: dark ? w(0.065) : w(0.8),
      rowRead: dark ? w(0.035) : w(0.5),
      search: dark ? w(0.1) : w(0.8),
      bar: dark ? w(0.08) : w(0.6),
      menu: dark ? const Color(0xFF2C2C2C) : const Color(0xFFF9F9F9),
      chrome: page.withValues(alpha: dark ? chromeOpacity : chromeOpacityLight),
      panel: page.withValues(alpha: panelOpacity),
      card: dark ? const Color(0xFF2B2B2B) : Colors.white,
      tone: dark ? w(0.11) : k(0.065),
      line: dark ? w(0.1) : k(0.1),
      inset: dark ? k(0.22) : k(0.04),
      cover: page,
    );
  }

  static ColorScheme _contrastScheme(WinContrast c) {
    final base = c.dark ? const ColorScheme.highContrastDark() : const ColorScheme.highContrastLight();
    return base.copyWith(
      primary: c.highlight,
      onPrimary: c.highlightText,
      primaryContainer: c.window,
      onPrimaryContainer: c.text,
      secondary: c.link,
      onSecondary: c.window,
      secondaryContainer: c.highlight,
      onSecondaryContainer: c.highlightText,
      tertiary: c.link,
      onTertiary: c.window,
      tertiaryContainer: c.window,
      onTertiaryContainer: c.text,
      surface: c.window,
      onSurface: c.text,
      surfaceDim: c.window,
      surfaceBright: c.window,
      surfaceContainerLowest: c.window,
      surfaceContainerLow: c.window,
      surfaceContainer: c.window,
      surfaceContainerHigh: c.button,
      surfaceContainerHighest: c.button,
      onSurfaceVariant: c.text,
      outline: c.text,
      outlineVariant: c.gray,
      inverseSurface: c.text,
      onInverseSurface: c.window,
      inversePrimary: c.highlight,
      surfaceTint: Colors.transparent,
    );
  }

  static PhoneLook _contrastLook(WinContrast c) => PhoneLook(
        pc: true,
        page: Colors.transparent,
        row: c.window,
        rowRead: c.window,
        search: c.window,
        bar: c.window,
        menu: c.window,
        chrome: c.window,
        panel: c.window,
        card: c.window,
        tone: c.button,
        line: c.text,
        inset: c.window,
        cover: c.window,
      );
}
