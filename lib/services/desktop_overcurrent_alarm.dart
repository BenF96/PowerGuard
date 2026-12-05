import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

import '../models/channel_reading.dart';
import '../models/device.dart';
import 'desktop_window.dart';
import 'overcurrent_detector.dart';

class OvercurrentEvent {
  const OvercurrentEvent(this.channel, this.current, this.limitA);

  final int channel;
  final double current;
  final double limitA;
}

/// Desktop counterpart to the Android foreground-service watch
/// (OvercurrentTaskHandler): desktop has no background service, so this
/// runs in the app itself for as long as it's signed in (owned by
/// RootShell). When a channel crosses the threshold it loops the alarm
/// sound, flashes / raises the window, and emits an [OvercurrentEvent] for
/// the UI to show the acknowledgement dialog. The sound stops on
/// [acknowledge] or once every channel is back under the limit.
///
/// The window must stay open (it can be minimized) -- closing it stops
/// the watch.
class DesktopOvercurrentAlarm {
  DesktopOvercurrentAlarm(
    Stream<List<ChannelReading>> channels,
    Stream<List<Device>> devices,
  ) {
    // Single-device app: the first row's limit applies, same as the UI.
    _deviceSubscription = devices.listen((list) {
      if (list.isNotEmpty) _detector.thresholdA = list.first.currentLimitA;
    }, onError: (_) {});
    _subscription = channels.listen(_onReadings, onError: (_) {});
  }

  final _detector = OvercurrentDetector();
  final _player = AudioPlayer();
  final _events = StreamController<OvercurrentEvent>.broadcast();
  StreamSubscription<List<ChannelReading>>? _subscription;
  StreamSubscription<List<Device>>? _deviceSubscription;
  bool _sounding = false;

  Stream<OvercurrentEvent> get events => _events.stream;

  void _onReadings(List<ChannelReading> readings) {
    final newlyBreached = _detector.update(readings);
    if (!_detector.anyBreached) {
      _stopSound();
      return;
    }
    if (newlyBreached.isEmpty) return;

    final reading = newlyBreached.first;
    _startSound();
    DesktopWindow.requestAttention();
    _events.add(OvercurrentEvent(reading.channelNumber, reading.current, _detector.thresholdA));
  }

  /// The user acknowledged the dialog: silence the alarm now rather than
  /// waiting for the current to drop.
  void acknowledge() {
    _stopSound();
    DesktopWindow.stopAttention();
  }

  Future<void> _startSound() async {
    _sounding = true;
    try {
      await _player.stop();
      await _player.setReleaseMode(ReleaseMode.loop);
      await _player.play(AssetSource('sounds/navy_overpressure_al.mp3'));
    } catch (_) {
      // Best-effort: no audio device shouldn't block the dialog.
    }
  }

  Future<void> _stopSound() async {
    if (!_sounding) return;
    _sounding = false;
    try {
      await _player.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    await _deviceSubscription?.cancel();
    await _events.close();
    try {
      await _player.stop();
      await _player.dispose();
    } catch (_) {}
  }
}
