import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/device_identity.dart';
import 'package:remotelink_android/core/host_proof.dart';

String _nonce([String fill = 'A']) => fill * 64;

void main() {
  group('HostProofGate', () {
    test('rejects an unsigned ready before any challenge', () {
      final gate = HostProofGate();
      expect(gate.acceptReady(_nonce(), DateTime.utc(2026, 11, 22)), isFalse);
      expect(gate.isReady, isFalse);
    });

    test('accepts only the verified nonce', () {
      final gate = HostProofGate();
      final now = DateTime.utc(2026, 11, 22, 12);
      expect(gate.offerChallenge(_nonce('A'), now), isTrue);
      expect(gate.acceptReady(_nonce('A'), now), isFalse);
      expect(gate.markVerified(_nonce('B'), now), isFalse);
      expect(gate.markVerified(_nonce('A'), now), isTrue);
      expect(gate.acceptReady(_nonce('B'), now), isFalse);
      expect(gate.acceptReady(_nonce('A'), now), isTrue);
    });

    test('rejects a replayed ready frame', () {
      final gate = HostProofGate();
      final now = DateTime.utc(2026, 11, 22, 12);
      gate.offerChallenge(_nonce(), now);
      gate.markVerified(_nonce(), now);
      expect(gate.acceptReady(_nonce(), now), isTrue);
      expect(gate.acceptReady(_nonce(), now), isFalse);
    });

    test('rejects an expired challenge', () {
      final gate = HostProofGate(
        challengeLifetime: const Duration(seconds: 30),
      );
      final now = DateTime.utc(2026, 11, 22, 12);
      gate.offerChallenge(_nonce(), now);
      expect(
        gate.markVerified(_nonce(), now.add(const Duration(seconds: 31))),
        isFalse,
      );
    });

    test('rejects malformed or stale nonces', () {
      final gate = HostProofGate();
      final now = DateTime.utc(2026, 11, 22, 12);
      expect(gate.offerChallenge('A' * 63, now), isFalse);
      expect(gate.offerChallenge('Z' * 64, now), isFalse);
      gate.offerChallenge(_nonce(), now);
      gate.reset();
      expect(gate.markVerified(_nonce(), now), isFalse);
      expect(gate.acceptReady(_nonce(), now), isFalse);
    });

    test('rejects a ready after the verification window', () {
      final gate = HostProofGate();
      final now = DateTime.utc(2026, 11, 22, 12);
      gate.offerChallenge(_nonce(), now);
      gate.markVerified(_nonce(), now);
      expect(
        gate.acceptReady(_nonce(), now.add(const Duration(seconds: 11))),
        isFalse,
      );
    });
  });

  group('HostProofVerifier', () {
    test('accepts the pinned host signature and rejects another key', () async {
      final host = PhoneDeviceIdentity.create();
      final attacker = PhoneDeviceIdentity.create();
      const transcript =
          'remotelink-host-v1\nroom-1\nAB12-CD34\n'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
      final signature = await PhoneDeviceIdentity.signChallenge(
        host.privateScalarHex,
        transcript,
      );

      expect(
        HostProofVerifier.verify(
          publicKey: host.publicKey,
          transcript: transcript,
          signature: signature,
        ),
        isTrue,
      );
      expect(
        HostProofVerifier.verify(
          publicKey: attacker.publicKey,
          transcript: transcript,
          signature: signature,
        ),
        isFalse,
      );
      expect(
        HostProofVerifier.verify(
          publicKey: host.publicKey,
          transcript: '$transcript-tampered',
          signature: signature,
        ),
        isFalse,
      );
    });

    test('rejects malformed keys and signatures without throwing', () {
      expect(
        HostProofVerifier.verify(
          publicKey: base64Encode(const [1, 2, 3]),
          transcript: 'message',
          signature: base64Encode(List<int>.filled(64, 0)),
        ),
        isFalse,
      );
      expect(
        HostProofVerifier.verify(
          publicKey: PhoneDeviceIdentity.create().publicKey,
          transcript: 'message',
          signature: 'not base64!',
        ),
        isFalse,
      );
      expect(HostProofVerifier.looksLikeSignature('not base64!'), isFalse);
      expect(HostProofVerifier.decodeSpki('not base64!'), isNull);
    });
  });
}
