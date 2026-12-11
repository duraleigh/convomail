import 'package:flutter_riverpod/flutter_riverpod.dart';

/// True in the running app on Windows, where the system title bar is gone
/// and the app's own top row holds Windows' three buttons and moves the
/// window. Tests leave it off.
final windowChromeProvider = Provider<bool>((ref) => false);
