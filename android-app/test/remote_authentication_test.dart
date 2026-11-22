import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/device_identity.dart';
import 'package:remotelink_android/core/pairing_link.dart';
import 'package:remotelink_android/core/trusted_pc_store.dart';

void main() {
  test('phone authentication uses phone key, never paired PC key', () {
    const pc = TrustedPc(
      id: 'phone-id',
      name: 'PC',
      origin: 'https://controller.example',
      certificatePem: null,
      privateScalarHex: 'unused',
      remotePcId: 'pc-id',
      remotePcKey: 'PC-public-key',
      phonePublicKey: 'phone-public-key',
    );
    expect(pc.phoneChallengeBody(), {
      'pcId': 'pc-id',
      'deviceId': 'phone-id',
      'publicKey': 'phone-public-key',
    });
  });
  test('missing phone key is recovered from the saved private scalar', () {
    final identity = PhoneDeviceIdentity.create();
    final pc = TrustedPc(
      id: 'phone-id',
      name: 'PC',
      origin: 'https://controller.example',
      certificatePem: null,
      privateScalarHex: identity.privateScalarHex,
      remotePcId: 'pc-id',
      remotePcKey: 'PC-public-key',
    );
    expect(pc.effectivePhonePublicKey, identity.publicKey);
    expect(pc.phoneChallengeBody()['publicKey'], identity.publicKey);
  });
  test('invalid private scalar cannot authenticate using the PC key', () {
    const pc = TrustedPc(
      id: 'phone-id',
      name: 'PC',
      origin: 'https://controller.example',
      certificatePem: null,
      privateScalarHex: 'unused',
      remotePcId: 'pc-id',
      remotePcKey: 'PC-public-key',
    );
    expect(pc.phoneChallengeBody, throwsStateError);
  });

  test('fresh tunnel QR matches the saved PC identity, not its old URL', () {
    const invitation = '1234567890abcdef1234567890abcdef1234567890abcdef';
    const pcId = '0123456789abcdef0123456789abcdef';
    final saved = TrustedPc(
      id: 'phone-id',
      name: 'PC',
      origin: 'https://old-tunnel.trycloudflare.com/',
      certificatePem: null,
      privateScalarHex: 'unused',
      remotePcId: pcId,
      remotePcKey: 'stable-pc-key',
    );
    final refreshed = PairingLink.parse(
      'https://new-tunnel.trycloudflare.com/#pair=$invitation&remote=https%3A%2F%2Fsignal.example&pcid=$pcId&pc=stable-pc-key',
    );
    expect(saved.matchesPairing(refreshed), isTrue);
  });

  test('same PC id with a different key is not silently trusted', () {
    const invitation = '1234567890abcdef1234567890abcdef1234567890abcdef';
    const pcId = '0123456789abcdef0123456789abcdef';
    final saved = TrustedPc(
      id: 'phone-id',
      name: 'PC',
      origin: 'https://old-tunnel.trycloudflare.com/',
      certificatePem: null,
      privateScalarHex: 'unused',
      remotePcId: pcId,
      remotePcKey: 'old-pc-key',
    );
    final refreshed = PairingLink.parse(
      'https://new-tunnel.trycloudflare.com/#pair=$invitation&remote=https%3A%2F%2Fsignal.example&pcid=$pcId&pc=new-pc-key',
    );
    expect(saved.matchesPairing(refreshed), isFalse);
  });
}
