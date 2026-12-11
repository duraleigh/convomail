# local_notifier 0.1.6 (vendored)

Copied from pub.dev `local_notifier-0.1.6` (`lib/`, `windows/`, `linux/`,
`macos/`, `pubspec.yaml`, `LICENSE`, `README.md`, `CHANGELOG.md`; `example/`
and `screenshots/` were left out). Referenced from the app's `pubspec.yaml`
through `dependency_overrides`.

## Patches

Upstream ignores `silent` on Windows and cannot keep a toast from popping up
or give it a sound. Précis lets the user choose, for each kind of alert,
"with a sound", "silent" or "minimized".

1. `lib/src/local_notification.dart`: `suppressPopup` and `sound` added,
   and sent in `toJson`.
2. `windows/local_notifier_plugin.cpp` (`Notify`): reads `silent`, `sound`
   and `suppressPopup` and sets them on the toast.
3. `windows/wintoastlib.h`, `windows/wintoastlib.cpp`: `WinToastTemplate`
   gains `setSuppressPopup`; `showToast` sets `SuppressPopup` through
   `IToastNotification2`.

Everything else is unmodified upstream code under the upstream license.
