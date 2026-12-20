import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'device_identity.dart';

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

  TrustedPc withComputerName(String? value) {
    if (value == null || value == name || name != Uri.tryParse(origin)?.host) {
      return this;
    }
    return TrustedPc.fromJson({...toJson(), 'name': value});
  }

  /// Applies public remote metadata only to a certificate-pinned LAN record.
  /// Existing remote identity fields must match; conflicts require review.
  TrustedPc withLanVerifiedRemote(Map<String, dynamic> data) {
    final origin = data['origin'];
    final pcId = data['pcId'];
    final key = data['publicKey'];
    if (certificatePem == null ||
        data['version'] != 1 ||
        origin is! String ||
        pcId is! String ||
        key is! String) {
      throw const FormatException('Remote identity is unavailable.');
    }
    final uri = Uri.tryParse(origin);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(pcId)) {
      throw const FormatException('Remote identity is invalid.');
    }
    final bytes = base64Decode(key);
    const prefix = [
      0x30,
      0x59,
      0x30,
      0x13,
      0x06,
      0x07,
      0x2a,
      0x86,
      0x48,
      0xce,
      0x3d,
      0x02,
      0x01,
      0x06,
      0x08,
      0x2a,
      0x86,
      0x48,
      0xce,
      0x3d,
      0x03,
      0x01,
      0x07,
      0x03,
      0x42,
      0x00,
      0x04,
    ];
    if (bytes.length != 91 ||
        !List.generate(
          prefix.length,
          (i) => bytes[i] == prefix[i],
        ).every((v) => v)) {
      throw const FormatException('Remote PC key is invalid.');
    }
    if ((remoteOrigin != null && remoteOrigin != origin) ||
        (remotePcId != null &&
            remotePcId!.toLowerCase() != pcId.toLowerCase()) ||
        (remotePcKey != null && remotePcKey != key)) {
      throw const FormatException(
        'Remote identity conflicts with saved trust.',
      );
    }
    return TrustedPc(
      id: id,
      name: name,
      origin: this.origin,
      certificatePem: certificatePem,
      privateScalarHex: privateScalarHex,
      phonePublicKey: phonePublicKey,
      remoteOrigin: origin,
      remotePcId: pcId,
      remotePcKey: key,
    );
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

  Future<(List<TrustedPc>, List<Object?>)> _read() async {
    final data = await _storage.read(key: _key);
    if (data == null || data.isEmpty) return (<TrustedPc>[], <Object?>[]);
    final decoded = jsonDecode(data);
    if (decoded is! List) throw const FormatException();
    final available = <TrustedPc>[];
    final unreadable = <Object?>[];
    for (final entry in decoded) {
      try {
        available.add(TrustedPc.fromJson(entry as Map<String, dynamic>));
      } on TypeError {
        unreadable.add(entry);
      }
    }
    return (available, unreadable);
  }

  Future<List<TrustedPc>> load() async => (await _read()).$1;

  Future<void> save(List<TrustedPc> devices) async {
    // Never overwrite an unreadable store or discard recoverable records.
    final unreadable = (await _read()).$2;
    await _storage.write(
      key: _key,
      value: jsonEncode([...devices.map((d) => d.toJson()), ...unreadable]),
    );
  }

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
