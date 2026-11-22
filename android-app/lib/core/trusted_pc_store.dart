import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'device_identity.dart';
import 'pairing_link.dart';

class TrustedPc {
  const TrustedPc({
    required this.id,
    required this.name,
    required this.origin,
    required this.certificatePem,
    required this.privateScalarHex,
    this.remoteOrigin,
    this.remotePcId,
    this.remotePcKey,
    this.phonePublicKey,
  });

  final String id;
  final String name;
  final String origin;
  final String? certificatePem;
  final String privateScalarHex;
  final String? remoteOrigin;
  final String? remotePcId;
  final String? remotePcKey;
  final String? phonePublicKey;

  bool matchesPairing(PairingLink link) {
    final scannedPcId = link.remotePcId;
    final scannedPcKey = link.remotePcKey;
    if (scannedPcId != null && scannedPcKey != null) {
      return remotePcId == scannedPcId && remotePcKey == scannedPcKey;
    }
    return scannedPcId == null &&
        remotePcId == null &&
        origin == link.origin.toString();
  }

  /// Older records may not have persisted [phonePublicKey]. Recover it from
  /// the saved private scalar so the phone can still authenticate remotely.
  String get effectivePhonePublicKey {
    final saved = phonePublicKey;
    if (saved != null && saved.isNotEmpty) return saved;
    return PhoneDeviceIdentity.publicKeyFor(privateScalarHex);
  }

  Map<String, String> phoneChallengeBody() {
    final pcId = remotePcId;
    if (pcId == null || pcId.isEmpty) {
      throw StateError('Saved phone identity is incomplete.');
    }
    return {'pcId': pcId, 'deviceId': id, 'publicKey': effectivePhonePublicKey};
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'origin': origin,
    'certificatePem': certificatePem,
    'privateScalarHex': privateScalarHex,
    'remoteOrigin': remoteOrigin,
    'remotePcId': remotePcId,
    'remotePcKey': remotePcKey,
    'phonePublicKey': phonePublicKey,
  };

  factory TrustedPc.fromJson(Map<String, dynamic> json) => TrustedPc(
    id: json['id'] as String,
    name: json['name'] as String,
    origin: json['origin'] as String,
    certificatePem: json['certificatePem'] as String?,
    privateScalarHex: json['privateScalarHex'] as String,
    remoteOrigin: json['remoteOrigin'] as String?,
    remotePcId: json['remotePcId'] as String?,
    remotePcKey: json['remotePcKey'] as String?,
    phonePublicKey: json['phonePublicKey'] as String?,
  );
}

class TrustedPcStore {
  TrustedPcStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'trusted_pcs_v1';
  static const _lastSelectedKey = 'last_selected_pc_v1';
  final FlutterSecureStorage _storage;

  Future<List<TrustedPc>> load() async {
    final data = await _storage.read(key: _key);
    if (data == null || data.isEmpty) return [];
    try {
      final decoded = jsonDecode(data);
      if (decoded is! List) throw const FormatException();
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(TrustedPc.fromJson)
          .toList(growable: false);
    } on FormatException {
      await _storage.delete(key: _key);
      return [];
    } on TypeError {
      await _storage.delete(key: _key);
      return [];
    }
  }

  Future<void> save(List<TrustedPc> devices) => _storage.write(
    key: _key,
    value: jsonEncode(devices.map((d) => d.toJson()).toList()),
  );

  Future<String?> lastSelectedId() => _storage.read(key: _lastSelectedKey);

  Future<void> select(String id) =>
      _storage.write(key: _lastSelectedKey, value: id);

  Future<void> forget(String id) async {
    final devices = await load();
    await save(devices.where((device) => device.id != id).toList());
    if (await lastSelectedId() == id) {
      await _storage.delete(key: _lastSelectedKey);
    }
  }
}
