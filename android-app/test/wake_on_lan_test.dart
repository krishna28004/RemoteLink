import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/wake_on_lan.dart';

void main() {
  test('builds a standard magic packet', () {
    final packet = WakeOnLan.packet('00:11:22:33:44:55');
    expect(packet.length, 102);
    expect(packet.take(6), everyElement(255));
    expect(packet.skip(6).take(6), [0, 17, 34, 51, 68, 85]);
    expect(packet.sublist(96), [0, 17, 34, 51, 68, 85]);
  });
  test('rejects invalid or multicast addresses', () {
    for (final mac in ['bad', '00:00:00:00:00:00', 'FF:FF:FF:FF:FF:FF']) {
      expect(() => WakeOnLan.packet(mac), throwsFormatException);
    }
  });
}
