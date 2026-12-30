import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/settings.dart';
import '../../../platform/windows_look.dart';
import '../../theme/tokens.dart';
import '../../widgets/connected_button_group.dart';
import 'set_parts.dart';

/// The ready colors for the PC: tap one, or make your own with Custom.
const pcReadyColors = <(String, Color)>[
  ('Orange', Color(0xFFF57C00)),
  ('Red', Color(0xFFD32F2F)),
  ('Pink', Color(0xFFD81B60)),
  ('Purple', Color(0xFF8E24AA)),
  ('Deep purple', Color(0xFF5E35B1)),
  ('Indigo', Color(0xFF3949AB)),
  ('Blue', Color(0xFF1E88E5)),
  ('Teal', Color(0xFF00897B)),
  ('Green', Color(0xFF43A047)),
  ('Amber', Color(0xFFFFB300)),
  ('Brown', Color(0xFF6D4C41)),
  ('Slate', Color(0xFF546E7A)),
];

/// Settings, Appearance, on the PC: Windows' accent color (the usual one,
/// and what Précis goes back to), or one color of the owner's own.
class PcColorSection extends ConsumerWidget {
  const PcColorSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picked = ref.watch(settingsProvider.select((s) => s.pcColor));
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final notifier = ref.read(settingsProvider.notifier);
    final mine = picked != null;
    final current = picked == null ? null : Color(picked);
    final ready = current != null && pcReadyColors.any((c) => c.$2.toARGB32() == current.toARGB32());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SetLabel('Color'),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          width: 420,
          child: ConnectedButtonGroup<bool>(
            key: const ValueKey('pc-color-choice'),
            selected: mine,
            // "My color" starts from Windows' accent, so nothing jumps until a color is picked.
            onSelected: (own) => notifier.setPcColor(own ? (current ?? ref.read(winLookProvider).accent) : null),
            items: const [
              ButtonGroupItem(value: false, label: 'Windows accent color', icon: Icons.desktop_windows_outlined),
              ButtonGroupItem(value: true, label: 'My color', icon: Icons.palette_outlined),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        Text(
          mine ? 'Précis uses this one color everywhere. Pick “Windows accent color” to go back to the color set in Windows.' : 'Précis uses the accent color set in Windows. Pick “My color” to choose your own.',
          style: text.bodySmall!.copyWith(color: scheme.onSurfaceVariant),
        ),
        if (mine) ...[
          const SizedBox(height: AppSpace.md),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final (name, color) in pcReadyColors)
                _Swatch(
                  key: ValueKey('pc-color-${name.toLowerCase().replaceAll(' ', '-')}'),
                  name: name,
                  color: color,
                  chosen: current?.toARGB32() == color.toARGB32(),
                  onTap: () => notifier.setPcColor(color),
                ),
              _CustomButton(
                chosen: !ready,
                color: ready ? null : current,
                onTap: () async {
                  final made = await showDialog<Color>(context: context, builder: (_) => PcColorPicker(start: current ?? pcReadyColors.first.$2));
                  if (made != null) await notifier.setPcColor(made);
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({super.key, required this.name, required this.color, required this.chosen, required this.onTap});
  final String name;
  final Color color;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: name,
      child: Semantics(
        button: true,
        selected: chosen,
        label: name,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: chosen ? scheme.onSurface : scheme.outlineVariant, width: chosen ? 3 : 1),
            ),
            child: chosen ? Icon(Icons.check_rounded, size: 20, color: color.computeLuminance() > 0.5 ? Colors.black : Colors.white) : null,
          ),
        ),
      ),
    );
  }
}

class _CustomButton extends StatelessWidget {
  const _CustomButton({required this.chosen, required this.color, required this.onTap});
  final bool chosen;
  final Color? color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      key: const ValueKey('pc-color-custom'),
      onPressed: onTap,
      icon: color == null
          ? const Icon(Icons.colorize_outlined, size: 18)
          : Container(width: 18, height: 18, decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: Theme.of(context).colorScheme.outline))),
      label: Text(chosen && color != null ? 'Custom' : 'Custom…'),
    );
  }
}

/// Make any color: shade, strength and lightness, or type its #RRGGBB code.
class PcColorPicker extends StatefulWidget {
  const PcColorPicker({super.key, required this.start});
  final Color start;

  @override
  State<PcColorPicker> createState() => _PcColorPickerState();
}

class _PcColorPickerState extends State<PcColorPicker> {
  late HSLColor _hsl = HSLColor.fromColor(widget.start);
  late final TextEditingController _code = TextEditingController(text: _hex(widget.start));

  static String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  void _set(HSLColor hsl) {
    setState(() => _hsl = hsl);
    _code.text = _hex(hsl.toColor());
  }

  void _typed(String value) {
    final v = value.trim().replaceFirst('#', '');
    if (v.length != 6) return;
    final n = int.tryParse(v, radix: 16);
    if (n == null) return;
    setState(() => _hsl = HSLColor.fromColor(Color(0xFF000000 | n)));
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = _hsl.toColor();
    final text = Theme.of(context).textTheme;
    Widget bar(String label, double value, double max, ValueChanged<double> onChanged, List<Color> colors, String key) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: text.labelLarge),
            Stack(
              alignment: Alignment.center,
              children: [
                Container(height: 12, margin: const EdgeInsets.symmetric(horizontal: 24), decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), gradient: LinearGradient(colors: colors))),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(activeTrackColor: Colors.transparent, inactiveTrackColor: Colors.transparent, trackHeight: 12, thumbColor: Colors.white),
                  child: Slider(key: ValueKey(key), value: value, max: max, onChanged: onChanged),
                ),
              ],
            ),
          ],
        );
    return AlertDialog(
      title: const Text('Your color'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(key: const ValueKey('pc-color-preview'), height: 56, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14))),
            const SizedBox(height: AppSpace.md),
            bar('Shade', _hsl.hue, 360, (v) => _set(_hsl.withHue(v)), [for (var h = 0; h <= 360; h += 60) HSLColor.fromAHSL(1, h.toDouble() % 360, 1, 0.5).toColor()], 'pc-color-shade'),
            bar('Strength', _hsl.saturation, 1, (v) => _set(_hsl.withSaturation(v)), [_hsl.withSaturation(0).toColor(), _hsl.withSaturation(1).toColor()], 'pc-color-strength'),
            bar('Lightness', _hsl.lightness, 1, (v) => _set(_hsl.withLightness(v)), [Colors.black, _hsl.withLightness(0.5).toColor(), Colors.white], 'pc-color-lightness'),
            const SizedBox(height: AppSpace.sm),
            TextField(
              key: const ValueKey('pc-color-code'),
              controller: _code,
              decoration: const InputDecoration(labelText: 'Color code', hintText: '#RRGGBB'),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[#0-9a-fA-F]')), LengthLimitingTextInputFormatter(7)],
              onChanged: _typed,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(key: const ValueKey('pc-color-use'), onPressed: () => Navigator.of(context).pop(color), child: const Text('Use this color')),
      ],
    );
  }
}
