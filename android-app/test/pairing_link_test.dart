import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/pairing_link.dart';

void main() {
  const invitation = 'A1B2C3D4A1B2C3D4A1B2C3D4A1B2C3D4A1B2C3D4A1B2C3D4';
  final publicCa = base64Url
      .encode(List<int>.generate(512, (index) => index % 256))
      .replaceAll('=', '');

  test('parses the Windows HTTPS invitation link', () {
    final link = PairingLink.parse(
      'https://192.168.1.3:5078/#pair=$invitation&v=1&ca=$publicCa',
    );

    expect(link.origin.toString(), 'https://192.168.1.3:5078');
    expect(link.invitation, invitation);
    expect(link.trustedCertificatePem, isNotNull);
  });

  test(
    'parses public RemoteLink PC identity without treating it as a secret',
    () {
      final link = PairingLink.parse(
        'https://192.168.1.3:5078/#pair=$invitation&ca=$publicCa'
        '&remote=https%3A%2F%2Fremote.example.com'
        '&pcid=0123456789abcdef0123456789abcdef'
        '&pc=U1BJX3B1YmxpY19rZXk',
      );
      expect(link.remoteOrigin, 'https://remote.example.com');
      expect(link.remotePcId, '0123456789abcdef0123456789abcdef');
      expect(link.remotePcKey, 'U1BJX3B1YmxpY19rZXk');
    },
  );

  test('rejects incomplete or insecure remote PC metadata', () {
    expect(
      () => PairingLink.parse(
        'https://192.168.1.3:5078/#pair=$invitation&ca=$publicCa&pcid=0123456789abcdef0123456789abcdef',
      ),
      throwsFormatException,
    );
    expect(
      () => PairingLink.parse(
        'https://192.168.1.3:5078/#pair=$invitation&ca=$publicCa'
        '&remote=http%3A%2F%2Fremote.example.com'
        '&pcid=0123456789abcdef0123456789abcdef&pc=U1BJX3B1YmxpY19rZXk',
      ),
      throwsFormatException,
    );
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
    expect(
      () => PairingLink.parse('https://remotelink.example/'),
      throwsFormatException,
    );
    expect(
      () => PairingLink.parse('https://192.168.1.3:5078/#pair=short'),
      throwsFormatException,
    );
    expect(
      () =>
          PairingLink.parse('https://user@192.168.1.3:5078/#pair=$invitation'),
      throwsFormatException,
    );
  });

  test('accepts legacy QR format and rejects unknown explicit versions', () {
    expect(
      PairingLink.parse(
        'https://192.168.1.3:5078/#pair=$invitation&ca=$publicCa',
      ).invitation,
      invitation,
    );
    expect(
      () => PairingLink.parse(
        'https://192.168.1.3:5078/#pair=$invitation&v=2&ca=$publicCa',
      ),
      throwsFormatException,
    );
  });

  test('requires a QR certificate for a private LAN address', () {
    expect(
      () => PairingLink.parse('https://192.168.1.3:5078/#pair=$invitation'),
      throwsFormatException,
    );
  });
}
