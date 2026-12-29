import 'dart:io';
import 'dart:typed_data';

/// Sends a standard Wake-on-LAN magic packet on the phone's local network.
class WakeOnLan {
  static Uint8List packet(String mac) {
    final hex = mac.replaceAll(RegExp(r'[:-]'), '').trim();
    if (!RegExp(r'^[0-9a-fA-F]{12}$').hasMatch(hex)) {
      throw const FormatException('Enter a valid six-byte MAC address.');
    }
    final bytes = List<int>.generate(
      6, (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16),
    );
    if (bytes.every((b) => b == 0) || (bytes.first & 1) != 0) {
      throw const FormatException('Enter the PC network adapter MAC address.');
    }
    return Uint8List.fromList([
      ...List<int>.filled(6, 255),
      for (int i = 0; i < 16; i++) ...bytes,
    ]);
  }

  static Future<void> wake(String mac, {required bool Function() allowed}) async {
    if (!allowed()) return;
    final data = packet(mac);
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      if (!allowed()) return;
      socket.broadcastEnabled = true;
      if (socket.send(data, InternetAddress('255.255.255.255'), 9) != data.length) {
        throw const SocketException('Could not send wake packet.');
      }
    } finally {
      socket.close();
    }
  }
}
