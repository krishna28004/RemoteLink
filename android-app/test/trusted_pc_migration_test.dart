import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/device_identity.dart';
import 'package:remotelink_android/core/trusted_pc_store.dart';

void main() {
  final key = PhoneDeviceIdentity.create().publicKey;
  final phone = PhoneDeviceIdentity.create();
  final legacy = TrustedPc(
    id: 'phone',
    name: 'PC',
    origin: 'https://192.168.1.2',
    certificatePem: 'pinned',
    privateScalarHex: phone.privateScalarHex,
  );
  final data = {
    'version': 1,
    'origin': 'https://remote.example',
    'pcId': '0123456789abcdef0123456789abcdef',
    'publicKey': key,
  };
  test(
    'upgrade preserves the existing phone identity and survives serialization',
    () {
      final upgraded = legacy.withLanVerifiedRemote(data);
      final restored = TrustedPc.fromJson(upgraded.toJson());
      expect(restored.id, legacy.id);
      expect(restored.privateScalarHex, legacy.privateScalarHex);
      expect(restored.remotePcKey, key);
      expect(
        restored.withLanVerifiedRemote(data).remotePcId,
        restored.remotePcId,
      );
    },
  );
  test('rejects conflicts, unpinned and malformed keys', () {
    final upgraded = legacy.withLanVerifiedRemote(data);
    expect(
      () => upgraded.withLanVerifiedRemote({
        ...data,
        'publicKey': PhoneDeviceIdentity.create().publicKey,
      }),
      throwsFormatException,
    );
    expect(
      () => legacy.withLanVerifiedRemote({...data, 'publicKey': 'bad'}),
      throwsFormatException,
    );
    final unpinned = TrustedPc(
      id: legacy.id,
      name: legacy.name,
      origin: legacy.origin,
      certificatePem: null,
      privateScalarHex: legacy.privateScalarHex,
    );
    expect(() => unpinned.withLanVerifiedRemote(data), throwsFormatException);
  });
}
