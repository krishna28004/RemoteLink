import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

class PhoneDeviceIdentity {
  const PhoneDeviceIdentity({
    required this.privateScalarHex,
    required this.publicKey,
  });

  final String privateScalarHex;
  final String publicKey;

  static PhoneDeviceIdentity create() {
    final domain = ECDomainParameters('prime256v1');
    final random = _secureRandom();
    final generator = ECKeyGenerator()
      ..init(ParametersWithRandom(ECKeyGeneratorParameters(domain), random));
    final pair = generator.generateKeyPair();
    final privateKey = pair.privateKey as ECPrivateKey;
    final publicKey = pair.publicKey as ECPublicKey;
    final point = publicKey.Q!.getEncoded(false);
    if (point.length != 65 || point.first != 4) {
      throw StateError('Could not create a P-256 phone identity.');
    }

    // SubjectPublicKeyInfo: id-ecPublicKey / prime256v1 / uncompressed point.
    const spkiPrefix = <int>[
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
    ];
    final spki = Uint8List.fromList([...spkiPrefix, ...point]);
    return PhoneDeviceIdentity(
      privateScalarHex: _bigIntHex(privateKey.d!),
      publicKey: base64Encode(spki),
    );
  }

  static Future<String> signChallenge(
    String privateScalarHex,
    String message,
  ) async {
    final domain = ECDomainParameters('prime256v1');
    final privateKey = ECPrivateKey(
      BigInt.parse(privateScalarHex, radix: 16),
      domain,
    );
    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64));
    signer.init(
      true,
      ParametersWithRandom(
        PrivateKeyParameter<ECPrivateKey>(privateKey),
        _secureRandom(),
      ),
    );
    final signature =
        signer.generateSignature(utf8.encode(message)) as ECSignature;
    // .NET ECDsa.VerifyData defaults to IEEE P1363: fixed-width r || s.
    return base64Encode([
      ..._bigIntBytes(signature.r),
      ..._bigIntBytes(signature.s),
    ]);
  }

  static SecureRandom _secureRandom() {
    final source = Random.secure();
    final random = FortunaRandom();
    random.seed(
      KeyParameter(
        Uint8List.fromList(List<int>.generate(32, (_) => source.nextInt(256))),
      ),
    );
    return random;
  }

  static String _bigIntHex(BigInt value) {
    final hex = value.toRadixString(16);
    return hex.padLeft(64, '0');
  }

  static List<int> _bigIntBytes(BigInt value) {
    final hex = _bigIntHex(value);
    return List<int>.generate(
      32,
      (index) => int.parse(hex.substring(index * 2, index * 2 + 2), radix: 16),
    );
  }
}
