import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(
              resetOnError: false,
              migrateWithBackup: true,
            ),
          );

  static const _key = 'trusted_pcs_v1';
  static const _lastSelectedKey = 'last_selected_pc_v1';
  static const _recoveryMarker = 'recovery_storage_active';
  final FlutterSecureStorage _recoveryStorage = const FlutterSecureStorage(
    aOptions: AndroidOptions(
      storageNamespace: 'remotelink_recovery_v1',
      resetOnError: false,
    ),
  );
  FlutterSecureStorage _storage;

  Future<void> open() async {
    if (await _recoveryStorage.read(key: _recoveryMarker) == '1') {
      _storage = _recoveryStorage;
    }
  }

  Future<void> startFreshAfterConfirmation() async {
    await _recoveryStorage.write(key: _recoveryMarker, value: '1');
    if (await _recoveryStorage.read(key: _recoveryMarker) != '1') {
      throw StateError('New secure storage could not be verified.');
    }
    _storage = _recoveryStorage;
  }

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
      throw const FormatException('Saved device data could not be decoded.');
    } on TypeError {
      throw const FormatException('Saved device data has an invalid format.');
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
