import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ui/screens/join_screen.dart';
import '../ui/theme/phone_theme.dart';
import '../ui/theme/tokens.dart';
import '../ui/widgets/app_icon.dart';
import 'destinations.dart';
import 'layout.dart';
import 'settings.dart';
import 'settings_navigation.dart';

/// First-run onboarding (plan M12) is shown only by the real app: main
/// overrides this to true. Tests and benches keep the shell as is.
final showOnboardingProvider = Provider<bool>((ref) => false);

/// Welcome screen shown while there are no accounts and onboarding has not
/// been dismissed. On a PC: add an account, join with a code from a PC
/// that already runs Précis, or explore the empty shell. On a phone: join
/// with a code (a phone has no Gmail sign-in of its own).
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  bool _joining = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final phone = ref.watch(isTouchDeviceProvider);
    final pcLook = PhoneLook.of(context);
    final pc = pcLook != null && pcLook.pc;
    // On the PC the page is one box in the middle of the window.
    Widget box(Widget child) => !pc
        ? child
        : Padding(
            padding: const EdgeInsets.all(24),
            child: Container(
              key: const ValueKey('first-start-box'),
              decoration: BoxDecoration(color: pcLook.row, borderRadius: BorderRadius.circular(28), border: Border.all(color: pcLook.line)),
              child: child,
            ),
          );
    if (phone || _joining) {
      return Scaffold(
        backgroundColor: PhoneLook.of(context)?.page ?? scheme.surface,
        body: SafeArea(
          child: Align(
            alignment: PhoneLook.of(context) != null && !pc ? Alignment.topCenter : Alignment.center,
            child: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: pc ? 568 : 560),
                child: box(Padding(
                  padding: pc ? const EdgeInsets.all(28) : (PhoneLook.of(context) != null ? const EdgeInsets.fromLTRB(24, 40, 24, 24) : const EdgeInsets.all(AppSpace.xl)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Image.asset('assets/logo.png', key: const ValueKey('app-logo'), width: 56, height: 56, filterQuality: FilterQuality.medium),
                      const SizedBox(height: AppSpace.lg),
                      if (phone || pc) ...[
                        Text('Welcome to Précis', style: PhoneLook.of(context) != null ? TextStyle(fontSize: pc ? 26 : 30, color: scheme.onSurface) : text.displaySmall),
                        const SizedBox(height: AppSpace.lg),
                      ],
                      JoinDeviceForm(onCancel: phone ? null : () => setState(() => _joining = false)),
                    ],
                  ),
                )),
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: pc ? Colors.transparent : scheme.surface,
      body: Center(
        // Scrolls when the window is too short to show it all.
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: pc ? 620 : 560),
            child: box(Padding(
              padding: const EdgeInsets.all(AppSpace.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Image.asset('assets/logo.png', key: const ValueKey('app-logo'), width: 64, height: 64, filterQuality: FilterQuality.medium),
                      const Spacer(),
                      // A second PC: no Gmail sign-in here, the helper hands it everything.
                      OutlinedButton.icon(key: const ValueKey('onboarding-join'), onPressed: () => setState(() => _joining = true), icon: const AppIcon(Icons.link_rounded), label: const Text('Join with a code')),
                    ],
                  ),
                  const SizedBox(height: AppSpace.xl),
                  Text('Welcome to Précis', style: text.displaySmall),
                  const SizedBox(height: AppSpace.sm),
                  Text('Mail organized by the people you talk to, not by folders.', style: text.titleMedium!.copyWith(color: scheme.onSurfaceVariant)),
                  const SizedBox(height: AppSpace.xl),
                  const _Point(icon: Icons.people_alt_outlined, title: 'One conversation per person', body: 'Everything you and a contact have sent each other, in one chat-style thread. Groups you define get their own row.'),
                  const _Point(
                    icon: Icons.rss_feed_rounded,
                    title: 'Receipts and promotions stay out of the way',
                    body: 'Mail that is not from a person lands in Feed when it is worth knowing and in Noise when it is not. Only people count toward your badge unless you say otherwise.',
                  ),
                  const _Point(icon: Icons.space_dashboard_outlined, title: 'Your day on one page', body: 'The Précis page shows your calendar, who you are still waiting on, and what you put off until later.'),
                  const _Point(icon: Icons.shield_outlined, title: 'Local first', body: 'Mail syncs straight from your provider over IMAP. Passwords live in Windows Credential Manager; nothing goes through a relay server.'),
                  const SizedBox(height: AppSpace.xl),
                  Row(
                    children: [
                      FilledButton.icon(
                        key: const ValueKey('onboarding-add-account'),
                        onPressed: () {
                          ref.read(settingsSectionProvider.notifier).select(SettingsSection.accounts);
                          ref.read(settingsAddAccountRequestProvider.notifier).set(true);
                          ref.read(destinationProvider.notifier).select(Destination.settings);
                          ref.read(settingsProvider.notifier).setOnboardingDone(true);
                        },
                        icon: const AppIcon(Icons.add_rounded),
                        label: const Text('Add your account'),
                      ),
                      const SizedBox(width: AppSpace.md),
                      TextButton(key: const ValueKey('onboarding-skip'), onPressed: () => ref.read(settingsProvider.notifier).setOnboardingDone(true), child: const Text('Explore first')),
                    ],
                  ),
                ],
              ),
            )),
          ),
        ),
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon(icon, color: scheme.primary),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleMedium),
                Text(body, style: text.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
