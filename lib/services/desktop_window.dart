import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform checks plus the Windows runner's `powerguard/window` channel
/// (windows/runner/flutter_window.cpp).
class DesktopWindow {
  DesktopWindow._();

  static const _channel = MethodChannel('powerguard/window');

  /// Windows, macOS or Linux: no foreground service, so the overcurrent
  /// watch runs inside the app instead (DesktopOvercurrentAlarm).
  static bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static bool get isAndroid => !kIsWeb && Platform.isAndroid;

  /// Restores the window if minimized, tries to bring it to the front, and
  /// flashes its taskbar button until it's focused. Windows only; a no-op
  /// elsewhere.
  static Future<void> requestAttention() => _invoke('requestAttention');

  static Future<void> stopAttention() => _invoke('stopAttention');

  static Future<void> _invoke(String method) async {
    if (kIsWeb || !Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>(method);
    } on PlatformException catch (_) {
    } on MissingPluginException catch (_) {}
  }
}
