import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:win32/win32.dart';
import 'package:win32_registry/win32_registry.dart';

/// What Windows says about how apps should look: the accent color the user
/// picked (with the lighter and darker shades Windows makes from it),
/// whether "Transparency effects" is on, and the colors of a contrast theme
/// when one is on. Light or dark is not here: Flutter already follows it.
@immutable
class WinLook {
  const WinLook({required this.accent, required this.accentOnDark, required this.accentOnLight, required this.transparency, this.contrast});

  /// The accent color as picked in Windows Settings.
  final Color accent;

  /// The shade Windows uses for the accent on a dark page (lighter) and on
  /// a light page (darker).
  final Color accentOnDark;
  final Color accentOnLight;

  /// "Transparency effects" is on, and nothing has turned it off for now
  /// (battery saver does).
  final bool transparency;

  /// The colors of the contrast theme that is on, or null.
  final WinContrast? contrast;

  /// Windows' own blue, with nothing see-through: what tests get, and a PC
  /// whose settings cannot be read.
  static const standard = WinLook(accent: Color(0xFF0078D4), accentOnDark: Color(0xFF60CDFF), accentOnLight: Color(0xFF005FB8), transparency: false);

  /// The same, with [color] in place of Windows' accent color: a lighter
  /// shade of it for a dark page and a darker one for a light page, so
  /// words in it stay easy to read.
  WinLook withColor(Color color) {
    final hsl = HSLColor.fromColor(color);
    return copyWith(
      accent: color,
      accentOnDark: hsl.withLightness(hsl.lightness.clamp(0.66, 0.85)).toColor(),
      accentOnLight: hsl.withLightness(hsl.lightness.clamp(0.22, 0.40)).toColor(),
    );
  }

  WinLook copyWith({Color? accent, Color? accentOnDark, Color? accentOnLight, bool? transparency, WinContrast? contrast, bool noContrast = false}) => WinLook(
        accent: accent ?? this.accent,
        accentOnDark: accentOnDark ?? this.accentOnDark,
        accentOnLight: accentOnLight ?? this.accentOnLight,
        transparency: transparency ?? this.transparency,
        contrast: noContrast ? null : (contrast ?? this.contrast),
      );

  @override
  bool operator ==(Object other) =>
      other is WinLook && other.accent == accent && other.accentOnDark == accentOnDark && other.accentOnLight == accentOnLight && other.transparency == transparency && other.contrast == contrast;

  @override
  int get hashCode => Object.hash(accent, accentOnDark, accentOnLight, transparency, contrast);
}

/// A Windows contrast theme's colors, by Windows' own names for them.
@immutable
class WinContrast {
  const WinContrast({required this.window, required this.text, required this.highlight, required this.highlightText, required this.link, required this.button, required this.buttonText, required this.gray});
  final Color window, text, highlight, highlightText, link, button, buttonText, gray;

  bool get dark => window.computeLuminance() < 0.5;

  @override
  bool operator ==(Object other) =>
      other is WinContrast &&
      other.window == window &&
      other.text == text &&
      other.highlight == highlight &&
      other.highlightText == highlightText &&
      other.link == link &&
      other.button == button &&
      other.buttonText == buttonText &&
      other.gray == gray;

  @override
  int get hashCode => Object.hash(window, text, highlight, highlightText, link, button, buttonText, gray);
}

/// Windows' look settings, kept up to date while the app runs. Until
/// [WinLookNotifier.start] is called (the running app on Windows calls it)
/// it holds [WinLook.standard].
final winLookProvider = NotifierProvider<WinLookNotifier, WinLook>(WinLookNotifier.new);

class WinLookNotifier extends Notifier<WinLook> {
  WinLookNotifier({WinLook? initial}) : _initial = initial ?? WinLook.standard;
  final WinLook _initial;
  Timer? _timer;

  @override
  WinLook build() {
    ref.onDispose(() => _timer?.cancel());
    return _initial;
  }

  /// Reads Windows' settings now, and again every two seconds: a change
  /// made in Windows Settings shows in Précis without a restart.
  void start() {
    if (!Platform.isWindows) return;
    _read();
    _timer ??= Timer.periodic(const Duration(seconds: 2), (_) => _read());
  }

  void set(WinLook look) => state = look;

  void _read() {
    try {
      final next = readWinLook();
      if (next != state) state = next;
    } catch (_) {
      // Settings that cannot be read leave the look as it is.
    }
  }
}

Color _fromAbgr(int v) => Color.fromARGB(255, v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF);
Color _fromColorRef(int v) => Color.fromARGB(255, v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF);

/// Reads the settings from Windows. Only reads; changes nothing.
WinLook readWinLook() {
  var accent = WinLook.standard.accent;
  Color? onDark, onLight;
  var transparency = true;

  RegistryKey? open(String path) {
    try {
      return Registry.openPath(RegistryHive.currentUser, path: path);
    } catch (_) {
      return null;
    }
  }

  final explorer = open(r'Software\Microsoft\Windows\CurrentVersion\Explorer\Accent');
  if (explorer != null) {
    try {
      // Eight colors, four bytes each (red, green, blue, unused): three
      // lighter shades, the accent itself, three darker ones.
      final palette = explorer.getBinaryValue('AccentPalette');
      if (palette != null && palette.length >= 28) {
        Color at(int i) => Color.fromARGB(255, palette[i * 4], palette[i * 4 + 1], palette[i * 4 + 2]);
        onDark = at(1);
        accent = at(3);
        onLight = at(4);
      } else {
        final menu = explorer.getIntValue('AccentColorMenu');
        if (menu != null) accent = _fromAbgr(menu);
      }
    } finally {
      explorer.close();
    }
  } else {
    final dwm = open(r'Software\Microsoft\Windows\DWM');
    if (dwm != null) {
      try {
        final v = dwm.getIntValue('AccentColor');
        if (v != null) accent = _fromAbgr(v);
      } finally {
        dwm.close();
      }
    }
  }

  final personalize = open(r'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize');
  if (personalize != null) {
    try {
      transparency = (personalize.getIntValue('EnableTransparency') ?? 1) != 0;
    } finally {
      personalize.close();
    }
  }

  // Battery saver: Windows turns acrylic off, so Précis does too.
  if (transparency) {
    using((arena) {
      final power = arena<SYSTEM_POWER_STATUS>();
      if (GetSystemPowerStatus(power) != 0 && power.ref.SystemStatusFlag == 1) transparency = false;
    });
  }

  // A contrast theme: Windows' own colors, nothing see-through.
  WinContrast? contrast;
  final hc = open(r'Control Panel\Accessibility\HighContrast');
  if (hc != null) {
    try {
      final flags = int.tryParse(hc.getStringValue('Flags') ?? '') ?? 0;
      if (flags & 1 == 1) {
        contrast = WinContrast(
          window: _fromColorRef(GetSysColor(COLOR_WINDOW)),
          text: _fromColorRef(GetSysColor(COLOR_WINDOWTEXT)),
          highlight: _fromColorRef(GetSysColor(COLOR_HIGHLIGHT)),
          highlightText: _fromColorRef(GetSysColor(COLOR_HIGHLIGHTTEXT)),
          link: _fromColorRef(GetSysColor(26 /* COLOR_HOTLIGHT */)),
          button: _fromColorRef(GetSysColor(COLOR_BTNFACE)),
          buttonText: _fromColorRef(GetSysColor(COLOR_BTNTEXT)),
          gray: _fromColorRef(GetSysColor(COLOR_GRAYTEXT)),
        );
        transparency = false;
      }
    } finally {
      hc.close();
    }
  }

  return WinLook(
    accent: accent,
    accentOnDark: onDark ?? Color.lerp(accent, Colors.white, 0.42)!,
    accentOnLight: onLight ?? Color.lerp(accent, Colors.black, 0.2)!,
    transparency: transparency,
    contrast: contrast,
  );
}

/// Asks Windows to draw the desktop behind the window, blurred (acrylic),
/// wherever Précis leaves the window see-through; or to stop doing so.
/// [tint] is a faint color Windows lays over the blur (Précis lays its own,
/// stronger one on top where it wants one).
void setWindowAcrylic(int hwnd, {required bool on, required Color tint}) {
  if (!Platform.isWindows || hwnd == 0) return;
  using((arena) {
    final policy = arena<ACCENT_POLICY>();
    // 4: blur what is behind, as acrylic. 2: see-through, no blur (nothing
    // shows, because Précis then paints every part of the window itself).
    policy.ref.AccentState = on ? 4 : 2;
    policy.ref.AccentFlags = 2;
    // Alpha, blue, green, red. The alpha must not be zero or Windows draws
    // no blur at all.
    final c = tint.toARGB32();
    policy.ref.GradientColor = on ? ((0x01 << 24) | ((c & 0xFF) << 16) | (c & 0xFF00) | ((c >> 16) & 0xFF)) : 0;
    policy.ref.AnimationId = 0;
    final data = arena<WINDOWCOMPOSITIONATTRIBDATA>();
    data.ref.Attrib = 19; // WCA_ACCENT_POLICY
    data.ref.pvData = policy.cast();
    data.ref.cbData = sizeOf<ACCENT_POLICY>();
    SetWindowCompositionAttribute(hwnd, data);
    // The window's own edge and shadow follow light or dark.
    final dark = arena<Int32>()..value = tint.computeLuminance() < 0.5 ? 1 : 0;
    DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, dark.cast(), sizeOf<Int32>());
  });
}
