import 'package:flutter/material.dart';

import '../phone/phone_parts.dart';
import '../theme/phone_theme.dart';
import '../theme/tokens.dart';
import 'app_icon.dart';

/// Friendly empty state: icon in a tonal container plus a short line (spec 5.4).
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final look = PhoneLook.of(context);
    // On the PC it sits in the middle of its pane.
    if (look != null && look.pc) return Center(child: PhoneQuiet(icon: icon, title: title, message: message, action: action, top: 24));
    if (look != null) return PhoneQuiet(icon: icon, title: title, message: message, action: action);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(AppShapes.xl)),
              alignment: Alignment.center,
              child: AppIcon(icon, size: 44, color: scheme.onPrimaryContainer),
            ),
            const SizedBox(height: AppSpace.xl),
            Text(title, style: text.titleLarge, textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: AppSpace.sm),
              Text(message!, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant), textAlign: TextAlign.center),
            ],
            if (action != null) ...[const SizedBox(height: AppSpace.xl), action!],
          ],
        ),
      ),
    );
  }
}
