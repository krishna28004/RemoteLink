import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// A small, transport-independent state machine for the authenticated Windows
/// host handshake used by the remote WebRTC client.
///
/// The host sends a fresh 32-byte nonce and a signature over:
///   `remotelink-host-v1\n<roomId>\n<approvalCode>\n<nonce>`
///
/// The phone verifies that signature with the Windows identity pinned in the
/// pairing QR. Only then may a `ready` frame with the same nonce authorize
/// input. A bare `ready`, an old nonce, or a replayed ready fails closed.
class HostProofGate {
  HostProofGate({
    this.challengeLifetime = const Duration(seconds: 30),
    this.readyLifetime = const Duration(seconds: 10),
  });

  static final RegExp _noncePattern = RegExp(r'^[A-Fa-f0-9]{64}$');

  final Duration challengeLifetime;
  final Duration readyLifetime;

  String? _challengeNonce;
  DateTime? _challengeAt;
  String? _verifiedNonce;
  DateTime? _verifiedAt;
  bool _ready = false;

  bool get isVerified => _verifiedNonce != null && !_ready;
  bool get isReady => _ready;

  /// Records a challenge before its signature is checked. Returns false for a
  /// malformed nonce or if this session was already authorized.
  bool offerChallenge(String nonce, DateTime now) {
    if (_ready || !_noncePattern.hasMatch(nonce)) return false;
    _challengeNonce = nonce.toUpperCase();
    _challengeAt = now;
    _verifiedNonce = null;
    _verifiedAt = null;
    return true;
  }

  /// Marks the current challenge verified after the host signature and the
  /// transport fingerprints have been checked. The challenge must still be
  /// fresh and must be the one most recently offered.
  bool markVerified(String nonce, DateTime now) {
    if (_ready) return false;
    final normalized = nonce.toUpperCase();
    if (_challengeNonce != normalized || _challengeAt == null) return false;
    final age = now.difference(_challengeAt!);
    if (age.isNegative || age > challengeLifetime) return false;
    _verifiedNonce = normalized;
    _verifiedAt = now;
    return true;
  }

  /// Accepts the `ready` transition only for the verified, unexpired nonce.
  /// A second ready in the same session is rejected as a replay.
  bool acceptReady(String nonce, DateTime now) {
    if (_ready) return false;
    final normalized = nonce.toUpperCase();
    if (_verifiedNonce != normalized || _verifiedAt == null) return false;
    final age = now.difference(_verifiedAt!);
    if (age.isNegative || age > readyLifetime) return false;
    _ready = true;
    return true;
  }

  void reset() {
    _challengeNonce = null;
    _challengeAt = null;
    _verifiedNonce = null;
    _verifiedAt = null;
    _ready = false;
  }
}

/// Verifies a P-256 SPKI public key and IEEE P1363 signature. Kept pure so the
/// negative authentication cases can be regression-tested without WebRTC.
class HostProofVerifier {
  const HostProofVerifier._();

  static const List<int> _spkiPrefix = <int>[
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

  static bool verify({
    required String publicKey,
    required String transcript,
    required String signature,
  }) {
    try {
      final spki = base64Decode(publicKey);
      if (spki.length != _spkiPrefix.length + 65) return false;
      for (var i = 0; i < _spkiPrefix.length; i++) {
        if (spki[i] != _spkiPrefix[i]) return false;
      }
      final bytes = base64Decode(signature);
      if (bytes.length != 64) return false;

      final domain = ECDomainParameters('prime256v1');
      final point = domain.curve.decodePoint(spki.sublist(_spkiPrefix.length));
      final signer = ECDSASigner(SHA256Digest())
        ..init(
          false,
          PublicKeyParameter<ECPublicKey>(ECPublicKey(point, domain)),
        );
      final r = BigInt.parse(
        bytes
            .sublist(0, 32)
            .map((value) => value.toRadixString(16).padLeft(2, '0'))
            .join(),
        radix: 16,
      );
      final s = BigInt.parse(
        bytes
            .sublist(32, 64)
            .map((value) => value.toRadixString(16).padLeft(2, '0'))
            .join(),
        radix: 16,
      );
      return signer.verifySignature(utf8.encode(transcript), ECSignature(r, s));
    } catch (_) {
      return false;
    }
  }

  /// Rejects malformed signatures before the point/signature math runs.
  static bool looksLikeSignature(String value) =>
      value.isNotEmpty &&
      value.length <= 128 &&
      RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(value);

  static Uint8List? decodeSpki(String value) {
    try {
      final bytes = base64Decode(value);
      return bytes.length == 91 ? bytes : null;
    } catch (_) {
      return null;
    }
  }
}
