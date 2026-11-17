import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class TrustedPc {
  const TrustedPc({
    required this.id,
    required this.name,
    required this.origin,
    required this.certificatePem,
    required this.privateScalarHex,
  });

  final String id;
  final String name;
  final String origin;
  final String? certificatePem;
  final String privateScalarHex;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'origin': origin,
    'certificatePem': certificatePem,
    'privateScalarHex': privateScalarHex,
  };

  factory TrustedPc.fromJson(Map<String, dynamic> json) => TrustedPc(
    id: json['id'] as String,
    name: json['name'] as String,
    origin: json['origin'] as String,
    certificatePem: json['certificatePem'] as String?,
    privateScalarHex: json['privateScalarHex'] as String,
  );
}

class TrustedPcStore {
  TrustedPcStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'trusted_pcs_v1';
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

  Future<void> forget(String id) async {
    final devices = await load();
    await save(devices.where((device) => device.id != id).toList());
  }
}
