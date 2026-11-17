import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/pairing_link.dart';

void main() {
  const invitation = 'A1B2C3D4A1B2C3D4A1B2C3D4A1B2C3D4A1B2C3D4A1B2C3D4A1B2C3D4A1B2C3D4';

  test('parses the Windows HTTPS invitation link', () {
    final link = PairingLink.parse(
      'https://192.168.1.3:5078/#pair=$invitation',
    );

    expect(link.origin.toString(), 'https://192.168.1.3:5078');
    expect(link.invitation, invitation);
  });

  test('rejects unencrypted links and loopback addresses', () {
    expect(
      () => PairingLink.parse('http://192.168.1.3:5078/#pair=$invitation'),
      throwsFormatException,
    );
    expect(
      () => PairingLink.parse('https://127.0.0.1:5078/#pair=$invitation'),
      throwsFormatException,
    );
  });

  test('rejects malformed or non-pairing QR content', () {
    expect(() => PairingLink.parse('https://remotelink.example/'), throwsFormatException);
    expect(
      () => PairingLink.parse('https://192.168.1.3:5078/#pair=short'),
      throwsFormatException,
    );
    expect(
      () => PairingLink.parse('https://user@192.168.1.3:5078/#pair=$invitation'),
      throwsFormatException,
    );
  });
}
