import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'app/app_log.dart';
import 'app/bench.dart';
import 'app/compose_state.dart';
import 'app/destinations.dart';
import 'app/diag.dart';
import 'app/onboarding.dart';
import 'app/people_state.dart';
import 'app/settings.dart';
import 'app/settings_navigation.dart';
import 'app/time_format.dart';
import 'app/version.dart';
import 'helper/device_join.dart';
import 'helper/helper_sync.dart';
import 'helper/sending_sync.dart';
import 'platform/android_bridge.dart';
import 'platform/mailto_registration.dart';
import 'platform/phone_alerts.dart';
import 'platform/phone_share.dart';
import 'platform/single_instance.dart';
import 'platform/windows_integration.dart';
import 'platform/windows_look.dart';
import 'sync/notification_center.dart';
import 'sync/schedule_service.dart';
import 'sync/sync_controller.dart';
import 'sync/waiting_sends.dart';
import 'ui/shell/app_shell.dart';
import 'ui/shell/window_bar.dart';
import 'ui/theme/pc_theme.dart';
import 'ui/theme/phone_theme.dart';
import 'ui/theme/tokens.dart';

/// Startup arguments. `--destination=<today|focus|chats|feed|noise|settings>`
/// and `--inbox=<people|feed|noise>` pick the initial screen; the `mailto:` handler
/// (milestone 10) builds on the same mechanism.
class StartupArgs {
  const StartupArgs({this.destination, this.addAccount = false});
  final Destination? destination;

  /// `--add-account` opens Settings → Accounts with the add panel expanded.
  final bool addAccount;

  /// `--open-first` selects the first People row and expands its newest
  /// thread. Used to verify rendering from a script.
  bool get openFirst => _openFirst;
  static bool _openFirst = false;

  /// `--compose` opens the new-message pane; `--reply` (with `--open-first`)
  /// opens the inline reply on the first row.
  static bool _compose = false;
  static bool _reply = false;
  static bool _files = false;

  /// `--minimized`: start hidden in the tray (launch at login uses it).
  static bool minimized = false;

  /// `--search=<text>` starts in search-results mode (screenshots).
  static String? _search;

  /// A `mailto:` argument (Windows passes the clicked link as argv[1]).
  static MailtoLink? _mailto;

  static StartupArgs parse(List<String> args) {
    Destination? destination;
    var addAccount = false;
    for (final a in args) {
      if (a.startsWith('--destination=')) {
        final v = a.substring('--destination='.length);
        destination = Destination.values.where((d) => d.name == v).firstOrNull;
      } else if (a.startsWith('--inbox=')) {
        final v = a.substring('--inbox='.length);
        destination = InboxMode.values.where((m) => m.name == v).firstOrNull?.destination ?? destination;
      } else if (a == '--add-account') {
        addAccount = true;
        destination = Destination.settings;
      } else if (a == '--open-first') {
        _openFirst = true;
      } else if (a == '--compose') {
        _compose = true;
      } else if (a == '--reply') {
        _reply = true;
        _openFirst = true;
      } else if (a == '--files') {
        _files = true;
        _openFirst = true;
      } else if (a.startsWith('--search=')) {
        _search = a.substring('--search='.length);
      } else if (a == '--minimized') {
        minimized = true;
      } else if (a.toLowerCase().startsWith('mailto:')) {
        _mailto = MailtoLink.parse(a);
        destination = Destination.chats;
      }
    }
    return StartupArgs(destination: destination, addAccount: addAccount);
  }

  /// The screen the app opens on: Today, unless the arguments ask for
  /// another one or for something that lives in Chats.
  Destination get opensOn => destination ?? (_openFirst || _compose || _search != null ? Destination.chats : Destination.today);

  List<Override> get overrides => [
        destinationProvider.overrideWith(() => DestinationNotifier(initial: opensOn)),
        if (addAccount) settingsAddAccountRequestProvider.overrideWith(() => AddAccountRequestNotifier(initial: true)),
        if (_openFirst) autoOpenFirstProvider.overrideWith((ref) => true),
        if (_compose) autoComposeProvider.overrideWith((ref) => true),
        if (_reply) autoReplyProvider.overrideWith((ref) => true),
        if (_files) autoFilesProvider.overrideWith((ref) => true),
        if (_search != null) peopleSearchProvider.overrideWith(() => PeopleSearchNotifier(initial: _search!)),
        if (_mailto != null) ...[
          autoComposeProvider.overrideWith((ref) => true),
          autoComposeRequestProvider.overrideWith((ref) => ComposeRequest.newMessage(to: [..._mailto!.to, ..._mailto!.cc], subject: _mailto!.subject, body: _mailto!.body)),
        ],
      ];
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.contains('--bench-people')) {
    final sizeArg = args.where((a) => a.startsWith('--bench-size=')).map((a) => int.tryParse(a.substring('--bench-size='.length))).whereType<int>().firstOrNull;
    await runPeopleBench(count: sizeArg ?? 50000);
    exit(0);
  }
  if (args.contains('--bench-search')) {
    await runSearchBench();
    exit(0);
  }
  if (args.contains('--diag-signals') || args.contains('--diag-classify')) {
    await runDiag(classify: args.contains('--diag-classify'));
    exit(0);
  }
  final startup = StartupArgs.parse(args);

  // Local-only diagnostics (plan M12): framework and uncaught errors go to
  // <support>/logs, pruned to a week. Nothing leaves the machine.
  AppLog? log;
  if (Platform.isWindows || Platform.isAndroid) {
    log = AppLog(Directory(p.join((await getApplicationSupportDirectory()).path, 'logs')), echo: Platform.isAndroid);
    await log.init();
    AppLog.install(log);
    log.info('start v$appVersion+$appBuild args=${args.length}');
  }

  // Single instance: hand our arguments (a mailto: link, usually) to the
  // running app and exit; otherwise become the primary and listen.
  SingleInstance? instance;
  if (Platform.isWindows) {
    instance = SingleInstance(await getApplicationSupportDirectory());
    if (await instance.forwardToRunning(args)) exit(0);
  }

  final integration = Platform.isWindows
      ? WindowsIntegration(
          onOpen: () => _showWindow(),
          onCompose: () => _requestCompose(),
          onQuit: () async {
            await instance?.close();
            await windowManager.destroy();
            exit(0);
          },
        )
      : null;

  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      size: Size(1280, 800),
      minimumSize: AppLayout.minWindowSize,
      center: true,
      title: 'Précis',
      // No title bar: the app's own top row takes its place, with Windows'
      // three buttons at its right end. The window keeps Windows' own edge,
      // round corners and shadow. It is see-through where Précis paints
      // nothing solid, so Windows can draw acrylic there.
      titleBarStyle: TitleBarStyle.hidden,
      backgroundColor: Colors.transparent,
    );
    // Asked for before anything is drawn, so the first page already has
    // Windows' acrylic behind it.
    windowHandle = await windowManager.getId();
    await windowManager.waitUntilReadyToShow(options, () async {
      if (!StartupArgs.minimized) await openWindowMaximized();
    });
  }
  final container = ProviderContainer(overrides: [
    ...startup.overrides,
    if (integration != null) windowsIntegrationProvider.overrideWith((ref) => integration),
    if (Platform.isWindows) windowChromeProvider.overrideWith((ref) => true),
    if (Platform.isWindows) notificationSinkProvider.overrideWith((ref) => WindowsNotificationSink(ref)),
    if (log != null) appLogProvider.overrideWith((ref) => log),
    showOnboardingProvider.overrideWith((ref) => true),
    // A device that joined by code wipes its copy when it is signed out.
    signedOutHandlerProvider.overrideWith((ref) => () async {
          final wiped = await ref.read(deviceJoinProvider).signedOut();
          if (wiped) await ref.read(phoneAlertsProvider).forget();
          return wiped;
        }),
  ]);
  _container = container;
  if (Platform.isWindows) container.read(winLookProvider.notifier).start();
  if (Platform.isAndroid) {
    // The page runs under the phone's own bars, as Gmail's does, and wears
    // the wallpaper's colors from the first frame.
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    await container.read(wallColorsProvider.notifier).load().timeout(const Duration(milliseconds: 600), onTimeout: () {});
  }
  if (instance != null) {
    await instance.becomePrimary((forwarded) {
      final link = forwarded.where((a) => a.toLowerCase().startsWith('mailto:')).map(MailtoLink.parse).whereType<MailtoLink>().firstOrNull;
      if (link != null) {
        container.read(composeProvider.notifier).open(ComposeRequest.newMessage(to: [...link.to, ...link.cc], subject: link.subject, body: link.body));
        container.read(destinationProvider.notifier).select(Destination.chats);
      }
      _showWindow();
    });
  }
  runApp(UncontrolledProviderScope(container: container, child: const PrecisApp()));
}

ProviderContainer? _container;

/// The window, as Windows knows it (0 until it exists).
int windowHandle = 0;

Future<void> _showWindow() async {
  if (!Platform.isWindows) return;
  await openWindowMaximized();
}

void _requestCompose() {
  final c = _container;
  if (c == null) return;
  c.read(destinationProvider.notifier).select(Destination.chats);
  c.read(composeProvider.notifier).open();
  _showWindow();
}

class PrecisApp extends ConsumerStatefulWidget {
  const PrecisApp({super.key, this.startSync = true});

  /// Whether to start the background sync controller. Widget tests pass
  /// false so no mail server is contacted.
  final bool startSync;

  @override
  ConsumerState<PrecisApp> createState() => _PrecisAppState();
}

class _PrecisAppState extends ConsumerState<PrecisApp> {
  Timer? _pulse;
  DateTime _lastPulse = DateTime.now();
  AppLifecycleListener? _life;

  /// Called every few seconds, and when the app comes back to the front.
  /// A long gap since the last call means the computer slept or the phone
  /// held the app still: mail connections are made fresh, and everything
  /// is brought up to date.
  void _beat() {
    final now = DateTime.now();
    final gap = now.difference(_lastPulse);
    _lastPulse = now;
    if (gap < const Duration(seconds: 75)) return;
    unawaited(ref.read(syncControllerProvider).wake().catchError((Object _) {}));
    unawaited(ref.read(helperProvider.notifier).syncNow().catchError((Object _) {}));
    unawaited(ref.read(waitingSendsProvider).sendNow());
  }

  @override
  void dispose() {
    _pulse?.cancel();
    _life?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.startSync) {
      _pulse = Timer.periodic(const Duration(seconds: 15), (_) => _beat());
      _life = AppLifecycleListener(onResume: () {
        _beat();
        // The wallpaper may have changed while Précis was out of sight.
        unawaited(ref.read(wallColorsProvider.notifier).load());
      });
      ref.read(syncControllerProvider).start();
      ref.read(scheduleServiceProvider).start();
      // Keeping in step with the helper, when this device follows one.
      unawaited(ref.read(helperProvider.notifier).start().then((_) => ref.read(deviceJoinProvider).start()));
      // The addresses you send from, the same on every device.
      ref.read(sendingSyncProvider).start();
      // On a phone: alerts for what needs you.
      ref.read(phoneAlertsProvider).start();
      // On a phone: something shared to Précis from another app.
      ref.read(phoneShareProvider).start();
      // Messages written with no signal go out when it returns.
      ref.read(waitingSendsProvider).start();
    }
  }

  /// Every widget on screen is drawn again: a time written anywhere follows
  /// the clock setting the moment it changes.
  static void _drawAgain(Element e) {
    e.markNeedsBuild();
    e.visitChildren(_drawAgain);
  }

  void _clockChanged(bool h24) {
    if (use24Hour == h24) return;
    use24Hour = h24;
    if (Platform.isAndroid) unawaited(ref.read(androidBridgeProvider).setClock24(h24).catchError((Object _) {}));
    if (mounted) context.visitChildElements(_drawAgain);
  }

  (bool, bool)? _dressed;

  /// Asks Windows for acrylic behind the window (or to stop), whenever
  /// light or dark, or Windows' "Transparency effects", changes.
  void _dressWindow(bool dark, WinLook win) {
    final now = (dark, win.transparency);
    if (_dressed == now || windowHandle == 0) return;
    _dressed = now;
    setWindowAcrylic(windowHandle, on: win.transparency, tint: dark ? const Color(0xFF202020) : const Color(0xFFF3F3F3));
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    ref.listen(clock24Provider, (_, next) => _clockChanged(next.value ?? false));
    final h24 = ref.watch(clock24Provider).value ?? false;
    // The phone wears its own look; the PC keeps the one it has.
    final phone = ref.watch(phoneLookProvider);
    final wall = phone ? ref.watch(wallColorsProvider) : null;
    // The PC takes its colors from Windows, or its one color from the owner's
    // own pick in Settings.
    final windows = phone ? WinLook.standard : ref.watch(winLookProvider);
    final picked = phone ? null : settings.pcColor;
    final win = picked == null ? windows : windows.withColor(Color(picked));
    final contrast = !phone && win.contrast != null;
    return MaterialApp(
      title: 'Précis',
      debugShowCheckedModeBanner: false,
      theme: phone ? PhoneTheme.light(wall) : PcTheme.light(win),
      darkTheme: phone ? PhoneTheme.dark(wall) : PcTheme.dark(win),
      // A Windows contrast theme decides for itself.
      themeMode: contrast ? ThemeMode.light : settings.themeMode,
      home: const AppShell(),
      builder: (context, child) {
        if (!phone && ref.watch(windowChromeProvider)) _dressWindow(Theme.of(context).brightness == Brightness.dark, win);
        Widget page = child!;
        if (!phone) {
          // On the PC a short message sits at the bottom left, never across
          // the whole window.
          final theme = Theme.of(context);
          final width = MediaQuery.sizeOf(context).width;
          final right = width > 504 ? width - 24 - 456 : 24.0;
          page = Theme(data: theme.copyWith(snackBarTheme: theme.snackBarTheme.copyWith(insetPadding: EdgeInsets.fromLTRB(24, 0, right, 24))), child: page);
        }
        return MediaQuery(
          // Time pickers follow the same clock setting.
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: h24),
          child: page,
        );
      },
    );
  }
}
