import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/device_identity.dart';

void main() {
  test('creates a P-256 SPKI identity and P1363 challenge signature', () async {
    final identity = PhoneDeviceIdentity.create();
    final publicKey = base64Decode(identity.publicKey);
    expect(publicKey.length, 91);
    expect(publicKey.take(26), [
      0x30,
      0x59,
      0x30,
      0x13,
      0x06,
      0x07,
      0x2A,
      0x86,
      0x48,
      0xCE,
      0x3D,
      0x02,
      0x01,
      0x06,
      0x08,
      0x2A,
      0x86,
      0x48,
      0xCE,
      0x3D,
      0x03,
      0x01,
      0x07,
      0x03,
      0x42,
      0x00,
    ]);

    const message = '1234567890abcdef1234567890abcdef:single-use-nonce';
    final first = await PhoneDeviceIdentity.signChallenge(
      identity.privateScalarHex,
      message,
    );
    final second = await PhoneDeviceIdentity.signChallenge(
      identity.privateScalarHex,
      message,
    );
    expect(base64Decode(first), hasLength(64));
    expect(
      first,
      second,
      reason: 'challenge signatures should be deterministic',
    );
  });
}
