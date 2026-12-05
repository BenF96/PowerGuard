import 'package:flutter_test/flutter_test.dart';
import 'package:powerguard_iot/models/channel_reading.dart';
import 'package:powerguard_iot/services/overcurrent_detector.dart';

ChannelReading _r(int channel, double current) => ChannelReading(
      id: 'r$channel',
      deviceId: 'd1',
      channelNumber: channel,
      voltage: 220,
      current: current,
      power: 220 * current,
      energy: 1,
      frequency: 60,
      powerFactor: 1,
      breakerStatus: 'ON',
      updatedAt: DateTime.utc(2026, 11, 29),
    );

void main() {
  test('fires once per breach, again only after recovering', () {
    final d = OvercurrentDetector();
    expect(d.update([_r(1, 0.5), _r(2, 0.4)]), isEmpty);
    expect(d.anyBreached, isFalse);

    expect(d.update([_r(1, 1.4), _r(2, 0.4)]).map((r) => r.channelNumber), [1]);
    expect(d.anyBreached, isTrue);
    expect(d.update([_r(1, 1.6), _r(2, 0.4)]), isEmpty, reason: 'still the same breach');

    expect(d.update([_r(1, 0.2), _r(2, 0.4)]), isEmpty);
    expect(d.anyBreached, isFalse);
    expect(d.update([_r(1, 1.2), _r(2, 0.4)]).map((r) => r.channelNumber), [1]);
  });

  test('a second channel breaching while the first still is fires for it', () {
    final d = OvercurrentDetector();
    d.update([_r(1, 1.5), _r(2, 0.1)]);
    expect(d.update([_r(1, 1.5), _r(2, 1.1)]).map((r) => r.channelNumber), [2]);
  });

  test('exactly at the limit is not a breach', () {
    final d = OvercurrentDetector();
    expect(d.update([_r(1, d.thresholdA)]), isEmpty);
  });

  test('follows a changed limit', () {
    final d = OvercurrentDetector()..thresholdA = 5;
    expect(d.update([_r(1, 4.9)]), isEmpty);
    expect(d.update([_r(1, 5.1)]).map((r) => r.channelNumber), [1]);

    d.thresholdA = 10;
    expect(d.update([_r(1, 5.1)]), isEmpty);
    expect(d.anyBreached, isFalse, reason: 'raising the limit clears the breach');
  });
}
