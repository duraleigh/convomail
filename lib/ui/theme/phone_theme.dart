import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/layout.dart';
import '../../platform/android_bridge.dart';

/// Whether the app wears the phone's look: colors from the wallpaper,
/// Google Sans, Google's outlined pictures, and the shapes of Gmail for
/// Android. The PC keeps its own look. Replaceable in tests.
final phoneLookProvider = Provider<bool>((ref) => ref.watch(forceCompactProvider) ?? Platform.isAndroid);

/// The colors the phone made from its wallpaper, by Android's own names;
/// null until they are read, and on a phone too old to have them.
final wallColorsProvider = NotifierProvider<WallColors, Map<String, int>?>(WallColors.new);

class WallColors extends Notifier<Map<String, int>?> {
  @override
  Map<String, int>? build() => null;

  /// Reads them again (at start, and whenever the app comes back to the
  /// front: the wallpaper may have changed meanwhile).
  Future<void> load() async {
    if (!Platform.isAndroid) return;
    try {
      final next = await ref.read(androidBridgeProvider).wallColors();
      if (!ref.mounted || next == null) return;
      final now = state;
      if (now != null && now.length == next.length && next.entries.every((e) => now[e.key] == e.value)) return;
      state = next;
    } catch (_) {
      // An older build of the phone side: the standard colors stay.
    }
  }

  void set(Map<String, int>? colors) => state = colors;
}

/// The surfaces of the phone's look that are not plain Material roles: the
/// tinted page, the rows that sit on it, the search bar and the bottom bar.
@immutable
class PhoneLook extends ThemeExtension<PhoneLook> {
  const PhoneLook({
    required this.page,
    required this.row,
    required this.rowRead,
    required this.search,
    required this.bar,
    required this.menu,
    this.pc = false,
    this.glass = false,
    this.chrome = const Color(0x00000000),
    this.panel = const Color(0x00000000),
    this.card = const Color(0x00000000),
    this.tone = const Color(0x00000000),
    this.line = const Color(0x00000000),
    this.inset = const Color(0x00000000),
    this.cover = const Color(0x00000000),
  });

  /// The PC wears this look too, in a wide window: search on top, the pages
  /// down the left, a list beside the open email. The fields below are the
  /// PC's own.
  final bool pc;

  /// Windows' "Transparency effects" is on: the top row and the left list
  /// are see-through (acrylic), the pages sit on a nearly solid panel (as
  /// Mica), and boxes on it are thin see-through layers.
  final bool glass;

  /// The tint over the top row and the left list.
  final Color chrome;

  /// The panel every page sits on.
  final Color panel;

  /// A solid box: pop-ups and the writing window.
  final Color card;

  /// A soft fill: a line under the pointer, a tonal button.
  final Color tone;

  /// A hairline.
  final Color line;

  /// The open email inside a conversation.
  final Color inset;

  /// A solid color close to the panel's, for the few things that must hide
  /// what scrolls under them.
  final Color cover;

  /// The page behind every list.
  final Color page;

  /// A row holding something new or unread, and one already read (a shade
  /// darker in the light look, the same in the dark one).
  final Color row;
  final Color rowRead;

  /// The search bar at the top.
  final Color search;

  /// The bar along the bottom.
  final Color bar;

  /// Menus and pop-ups.
  final Color menu;

  static PhoneLook? of(BuildContext context) => Theme.of(context).extension<PhoneLook>();

  factory PhoneLook.from(ColorScheme s) {
    final dark = s.brightness == Brightness.dark;
    return PhoneLook(
      page: s.surfaceContainer,
      row: s.surface,
      rowRead: dark ? s.surface : s.surfaceContainerLow,
      search: dark ? s.surfaceContainerHighest : s.surface,
      bar: s.surfaceContainerHigh,
      menu: dark ? s.surfaceContainerHighest : s.surfaceContainerLow,
    );
  }

  @override
  PhoneLook copyWith() => this;

  @override
  PhoneLook lerp(ThemeExtension<PhoneLook>? other, double t) => other is PhoneLook && t >= 0.5 ? other : this;
}

/// The Material theme of the phone's look.
abstract final class PhoneTheme {
  static const String fontFamily = 'Google Sans';
  static const List<String> _fallback = ['Roboto', 'sans-serif'];

  /// The blue Gmail wears on a phone with no wallpaper colors.
  static const Color _standard = Color(0xFF0B57D0);

  static ThemeData light(Map<String, int>? wall) => build(scheme(wall, Brightness.light));
  static ThemeData dark(Map<String, int>? wall) => build(scheme(wall, Brightness.dark));

  /// The color roles for [brightness]: the phone's own when it gives them
  /// (Android 14 and later), picked from its five color ranges when it
  /// gives only those (Android 12 and 13), else made from the standard blue.
  static ColorScheme scheme(Map<String, int>? wall, Brightness brightness) {
    final base = ColorScheme.fromSeed(seedColor: _standard, brightness: brightness);
    if (wall == null || wall.isEmpty) return base;
    final dark = brightness == Brightness.dark;
    final side = dark ? 'dark' : 'light';
    Color? role(String name) {
      final v = wall['system_${name}_$side'];
      return v == null ? null : Color(v);
    }

    if (role('primary') != null && role('surface_container') != null) {
      return base.copyWith(
        primary: role('primary'),
        onPrimary: role('on_primary'),
        primaryContainer: role('primary_container'),
        onPrimaryContainer: role('on_primary_container'),
        secondary: role('secondary'),
        onSecondary: role('on_secondary'),
        secondaryContainer: role('secondary_container'),
        onSecondaryContainer: role('on_secondary_container'),
        tertiary: role('tertiary'),
        onTertiary: role('on_tertiary'),
        tertiaryContainer: role('tertiary_container'),
        onTertiaryContainer: role('on_tertiary_container'),
        error: role('error'),
        onError: role('on_error'),
        errorContainer: role('error_container'),
        onErrorContainer: role('on_error_container'),
        surface: role('surface'),
        onSurface: role('on_surface'),
        surfaceDim: role('surface_dim'),
        surfaceBright: role('surface_bright'),
        surfaceContainerLowest: role('surface_container_lowest'),
        surfaceContainerLow: role('surface_container_low'),
        surfaceContainer: role('surface_container'),
        surfaceContainerHigh: role('surface_container_high'),
        surfaceContainerHighest: role('surface_container_highest'),
        onSurfaceVariant: role('on_surface_variant'),
        outline: role('outline'),
        outlineVariant: role('outline_variant'),
        inverseSurface: Color(wall['system_surface_${dark ? 'light' : 'dark'}'] ?? base.inverseSurface.toARGB32()),
        onInverseSurface: Color(wall['system_on_surface_${dark ? 'light' : 'dark'}'] ?? base.onInverseSurface.toARGB32()),
        inversePrimary: Color(wall['system_primary_${dark ? 'light' : 'dark'}'] ?? base.inversePrimary.toARGB32()),
        surfaceTint: role('primary'),
      );
    }

    // Android 12 and 13: each range runs from white (0) to black (1000);
    // a role is a place along its range.
    const steps = [0, 10, 50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 1000];
    const tones = [100.0, 99.0, 95.0, 90.0, 80.0, 70.0, 60.0, 50.0, 40.0, 30.0, 20.0, 10.0, 0.0];
    if (wall['system_accent1_500'] == null || wall['system_neutral1_500'] == null) return base;
    Color tone(String range, double t) {
      for (var i = 0; i < steps.length - 1; i++) {
        if (t <= tones[i] && t >= tones[i + 1]) {
          final a = wall['system_${range}_${steps[i]}'], b = wall['system_${range}_${steps[i + 1]}'];
          if (a == null || b == null) break;
          return Color.lerp(Color(a), Color(b), (tones[i] - t) / (tones[i] - tones[i + 1]))!;
        }
      }
      return Color(wall['system_${range}_500']!);
    }

    Color p(double l, double d) => tone('accent1', dark ? d : l);
    Color s(double l, double d) => tone('accent2', dark ? d : l);
    Color t(double l, double d) => tone('accent3', dark ? d : l);
    Color n(double l, double d) => tone('neutral1', dark ? d : l);
    Color nv(double l, double d) => tone('neutral2', dark ? d : l);
    return base.copyWith(
      primary: p(40, 80),
      onPrimary: p(100, 20),
      primaryContainer: p(90, 30),
      onPrimaryContainer: p(10, 90),
      secondary: s(40, 80),
      onSecondary: s(100, 20),
      secondaryContainer: s(90, 30),
      onSecondaryContainer: s(10, 90),
      tertiary: t(40, 80),
      onTertiary: t(100, 20),
      tertiaryContainer: t(90, 30),
      onTertiaryContainer: t(10, 90),
      surface: n(98, 6),
      onSurface: n(10, 90),
      surfaceDim: n(87, 6),
      surfaceBright: n(98, 24),
      surfaceContainerLowest: n(100, 4),
      surfaceContainerLow: n(96, 10),
      surfaceContainer: n(94, 12),
      surfaceContainerHigh: n(92, 17),
      surfaceContainerHighest: n(90, 22),
      onSurfaceVariant: nv(30, 80),
      outline: nv(50, 60),
      outlineVariant: nv(80, 30),
      inverseSurface: n(20, 90),
      onInverseSurface: n(95, 20),
      inversePrimary: p(80, 40),
      surfaceTint: p(40, 80),
    );
  }

  static ThemeData build(ColorScheme s, {PhoneLook? pc}) {
    final look = pc ?? PhoneLook.from(s);
    final dark = s.brightness == Brightness.dark;
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: s,
      brightness: s.brightness,
      fontFamily: fontFamily,
      fontFamilyFallback: _fallback,
      scaffoldBackgroundColor: look.page,
      canvasColor: look.page,
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
      extensions: [look],
    );
    final text = _type(base.textTheme, s);
    final bars = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: s.brightness,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );
    const pill = StadiumBorder();
    RoundedRectangleBorder round(double r) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));

    return base.copyWith(
      textTheme: text,
      iconTheme: IconThemeData(color: s.onSurfaceVariant, size: 24),
      // ---- Top bar: flat, the page's own color, a 22 title ----
      appBarTheme: AppBarTheme(
        backgroundColor: look.page,
        foregroundColor: s.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 64,
        titleSpacing: 4,
        titleTextStyle: text.titleLarge,
        iconTheme: IconThemeData(color: s.onSurfaceVariant, size: 24),
        actionsIconTheme: IconThemeData(color: s.onSurfaceVariant, size: 24),
        systemOverlayStyle: bars,
      ),
      // ---- Bottom bar: pictures only, the chosen one in a 56 by 32 pill ----
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: look.bar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 64,
        indicatorColor: s.secondaryContainer,
        indicatorShape: pill,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
        iconTheme: WidgetStateProperty.resolveWith((st) => IconThemeData(size: 24, color: st.contains(WidgetState.selected) ? s.onSecondaryContainer : s.onSurfaceVariant)),
      ),
      // ---- Side menu: 48 rows, the chosen one in a full pill ----
      drawerTheme: DrawerThemeData(
        backgroundColor: s.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        scrimColor: s.scrim.withValues(alpha: dark ? 0.6 : 0.4),
        width: 320,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(16))),
      ),
      // ---- Compose: 56 tall, 16 corners ----
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: s.primaryContainer,
        foregroundColor: s.onPrimaryContainer,
        elevation: 3,
        focusElevation: 3,
        hoverElevation: 4,
        highlightElevation: 3,
        shape: round(16),
        extendedPadding: const EdgeInsets.symmetric(horizontal: 16),
        extendedIconLabelSpacing: 8,
        extendedTextStyle: text.labelLarge!.copyWith(fontSize: 16, fontWeight: FontWeight.w500, letterSpacing: 0.1),
      ),
      // ---- Chips: 32 tall, 8 corners, outlined; filled when chosen ----
      chipTheme: ChipThemeData(
        shape: round(8),
        side: BorderSide(color: s.outlineVariant),
        backgroundColor: Colors.transparent,
        selectedColor: s.secondaryContainer,
        checkmarkColor: s.onSecondaryContainer,
        labelStyle: text.labelLarge!.copyWith(color: s.onSurfaceVariant),
        secondaryLabelStyle: text.labelLarge!.copyWith(color: s.onSecondaryContainer),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        showCheckmark: true,
      ),
      cardTheme: CardThemeData(color: look.row, elevation: 0, margin: EdgeInsets.zero, shape: round(16)),
      searchBarTheme: SearchBarThemeData(
        backgroundColor: WidgetStatePropertyAll(look.search),
        elevation: const WidgetStatePropertyAll(0),
        shape: const WidgetStatePropertyAll(pill),
        constraints: const BoxConstraints(minHeight: 56, maxHeight: 56),
        hintStyle: WidgetStatePropertyAll(text.bodyLarge!.copyWith(color: s.onSurfaceVariant)),
        textStyle: WidgetStatePropertyAll(text.bodyLarge),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
      ),
      // ---- Switch: a check in the knob when on ----
      switchTheme: SwitchThemeData(
        thumbIcon: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? const Icon(Icons.check_rounded, size: 16) : null),
      ),
      // ---- Text boxes: outlined, the label in the line ----
      inputDecorationTheme: InputDecorationTheme(
        filled: false,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: s.outline)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: s.outline)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: s.primary, width: 2)),
        errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: s.error)),
        focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: s.error, width: 2)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        labelStyle: text.bodyLarge!.copyWith(color: s.onSurfaceVariant),
        floatingLabelStyle: text.bodySmall!.copyWith(color: s.primary),
        hintStyle: text.bodyLarge!.copyWith(color: s.onSurfaceVariant),
        helperStyle: text.bodySmall,
      ),
      // ---- Buttons: full pills ----
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: pill, textStyle: text.labelLarge, minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 24)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(shape: pill, textStyle: text.labelLarge, minimumSize: const Size(0, 40), side: BorderSide(color: s.outline), padding: const EdgeInsets.symmetric(horizontal: 24)),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: pill, textStyle: text.labelLarge, minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 12)),
      ),
      iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: s.onSurfaceVariant)),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: s.secondaryContainer,
          selectedForegroundColor: s.onSecondaryContainer,
          foregroundColor: s.onSurface,
          side: BorderSide(color: s.outline),
          textStyle: text.labelLarge,
          visualDensity: VisualDensity.standard,
        ),
      ),
      dividerTheme: DividerThemeData(color: s.outlineVariant, space: 1, thickness: 1),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        iconColor: s.onSurfaceVariant,
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodyMedium!.copyWith(color: s.onSurfaceVariant),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: s.inverseSurface, borderRadius: BorderRadius.circular(8)),
        textStyle: text.bodySmall!.copyWith(color: s.onInverseSurface),
      ),
      // ---- Menus and pop-ups ----
      popupMenuTheme: PopupMenuThemeData(
        color: look.menu,
        surfaceTintColor: Colors.transparent,
        shape: round(16),
        elevation: 3,
        textStyle: text.bodyLarge,
        labelTextStyle: WidgetStatePropertyAll(text.bodyLarge),
        iconColor: s.onSurfaceVariant,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(backgroundColor: WidgetStatePropertyAll(look.menu), surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent), shape: WidgetStatePropertyAll(round(16)), elevation: const WidgetStatePropertyAll(3)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: pc?.card ?? s.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: round(28),
        titleTextStyle: text.headlineSmall,
        contentTextStyle: text.bodyMedium!.copyWith(color: s.onSurfaceVariant),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: s.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: s.surfaceContainerLow,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: s.inverseSurface,
        contentTextStyle: text.bodyMedium!.copyWith(color: s.onInverseSurface),
        actionTextColor: s.inversePrimary,
        shape: round(8),
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: s.primary, linearTrackColor: s.secondaryContainer, circularTrackColor: Colors.transparent),
      badgeTheme: BadgeThemeData(backgroundColor: s.error, textColor: s.onError, smallSize: 6, largeSize: 16, textStyle: text.labelSmall!.copyWith(fontSize: 11, letterSpacing: 0)),
      checkboxTheme: CheckboxThemeData(shape: round(2)),
      timePickerTheme: TimePickerThemeData(backgroundColor: s.surfaceContainerHigh),
      datePickerTheme: DatePickerThemeData(backgroundColor: s.surfaceContainerHigh, surfaceTintColor: Colors.transparent),
    );
  }

  /// Material's type scale in Google Sans: regular for reading, medium for
  /// names and labels. Bold is kept for what is unread.
  static TextTheme _type(TextTheme t, ColorScheme s) {
    TextStyle on(TextStyle? base, {double? size, FontWeight w = FontWeight.w400, double? h, double ls = 0, Color? c}) =>
        base!.copyWith(fontSize: size, fontWeight: w, height: h, letterSpacing: ls, color: c ?? s.onSurface, fontFamily: fontFamily, fontFamilyFallback: _fallback);
    return t.copyWith(
      displaySmall: on(t.displaySmall, size: 36, h: 44 / 36),
      headlineLarge: on(t.headlineLarge, size: 32, h: 40 / 32),
      headlineMedium: on(t.headlineMedium, size: 28, h: 36 / 28),
      headlineSmall: on(t.headlineSmall, size: 24, h: 32 / 24),
      titleLarge: on(t.titleLarge, size: 22, h: 28 / 22),
      titleMedium: on(t.titleMedium, size: 16, w: FontWeight.w500, h: 24 / 16, ls: 0.1),
      titleSmall: on(t.titleSmall, size: 14, w: FontWeight.w500, h: 20 / 14, ls: 0.1),
      bodyLarge: on(t.bodyLarge, size: 16, h: 24 / 16, ls: 0.1),
      bodyMedium: on(t.bodyMedium, size: 14, h: 20 / 14, ls: 0.1),
      bodySmall: on(t.bodySmall, size: 12, h: 16 / 12, ls: 0.2, c: s.onSurfaceVariant),
      labelLarge: on(t.labelLarge, size: 14, w: FontWeight.w500, h: 20 / 14, ls: 0.1),
      labelMedium: on(t.labelMedium, size: 12, w: FontWeight.w500, h: 16 / 12, ls: 0.3, c: s.onSurfaceVariant),
      labelSmall: on(t.labelSmall, size: 11, w: FontWeight.w500, h: 16 / 11, ls: 0.3, c: s.onSurfaceVariant),
    );
  }
}
