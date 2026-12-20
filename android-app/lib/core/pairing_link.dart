import 'dart:convert';
import 'dart:io';

class PairingLink {
  PairingLink._(
    this.origin,
    this.invitation,
    this.trustedCertificatePem, {
    this.remoteOrigin,
    this.remotePcId,
    this.remotePcKey,
  });

  factory PairingLink.trusted({
    required Uri origin,
    required List<int>? trustedCertificatePem,
  }) => PairingLink._(origin, '', trustedCertificatePem);

  final Uri origin;
  final String invitation;
  final List<int>? trustedCertificatePem;
  final String? remoteOrigin;
  final String? remotePcId;
  final String? remotePcKey;

  static final RegExp _invitationPattern = RegExp(r'^pair=([0-9a-fA-F]{48})$');

  static PairingLink parse(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.path != '/' ||
        uri.hasQuery ||
        uri.host == 'localhost' ||
        uri.host == '127.0.0.1' ||
        uri.host == '0.0.0.0') {
      throw const FormatException(
        'Scan the secure pairing QR shown on the PC.',
      );
    }
    Map<String, String> fragment;
    try {
      fragment = Uri.splitQueryString(uri.fragment);
    } on FormatException {
      throw const FormatException(
        'The PC pairing QR is malformed. Show a fresh QR.',
      );
    }
    if (fragment.containsKey('room') || fragment.containsKey('invite')) {
      throw const FormatException(
        'That is a browser view link, not a pairing QR. In the Windows tray choose Pair Device and scan the QR shown there.',
      );
    }
    if (fragment.keys.any(
      (key) => !const {'v', 'pair', 'ca', 'remote', 'pcid', 'pc'}.contains(key),
    )) {
      throw const FormatException(
        'The PC pairing QR contains unsupported data.',
      );
    }
    final version = fragment['v'];
    if (version != null && version != '1') {
      throw const FormatException(
        'This PC pairing QR uses an unsupported format. Update RemoteLink on both devices.',
      );
    }
    final match = _invitationPattern.firstMatch(
      'pair=${fragment['pair'] ?? ''}',
    );
    if (match == null) {
      throw const FormatException('This is not a RemoteLink pairing link.');
    }

    final ca = fragment['ca'];
    List<int>? certificatePem;
    if (ca != null) {
      if (ca.length > 4096 || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(ca)) {
        throw const FormatException(
          'The PC certificate data in this QR is invalid.',
        );
      }
      try {
        final der = base64Url.decode(base64Url.normalize(ca));
        if (der.length < 256 || der.length > 3072) {
          throw const FormatException(
            'The PC certificate data in this QR is invalid.',
          );
        }
        final encoded = base64.encode(der);
        final lines = RegExp(r'.{1,64}')
            .allMatches(encoded)
            .map((m) => m[0])
            .join('\n');
        certificatePem = utf8.encode(
          '-----BEGIN CERTIFICATE-----\n$lines\n-----END CERTIFICATE-----\n',
        );
      } on FormatException {
        throw const FormatException(
          'The PC certificate data in this QR is invalid.',
        );
      }
    } else if (_isPrivateIpv4(uri.host)) {
      throw const FormatException(
        'This Windows pairing QR is outdated. Update RemoteLink on the PC, then create a fresh QR.',
      );
    }

    final remote = fragment['remote'];
    final pcId = fragment['pcid'];
    final pcKey = fragment['pc'];
    if ((remote == null) != (pcId == null) ||
        (remote == null) != (pcKey == null)) {
      throw const FormatException(
        'Remote PC information in this QR is incomplete.',
      );
    }
    if (remote != null) {
      final remoteUri = Uri.tryParse(remote);
      if (remoteUri == null ||
          remoteUri.scheme != 'https' ||
          remoteUri.host.isEmpty ||
          (remoteUri.path.isNotEmpty && remoteUri.path != '/') ||
          remoteUri.hasQuery ||
          remoteUri.hasFragment ||
          remoteUri.userInfo.isNotEmpty ||
          !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(pcId!) ||
          pcKey!.length > 512) {
        throw const FormatException(
          'Remote PC information in this QR is invalid.',
        );
      }
    }
    return PairingLink._(
      Uri.parse(uri.origin),
      match.group(1)!,
      certificatePem,
      remoteOrigin: remote,
      remotePcId: pcId,
      remotePcKey: pcKey,
    );
  }

  static bool _isPrivateIpv4(String host) {
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final bytes = address.rawAddress;
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        (bytes[0] == 169 && bytes[1] == 254);
  }
}
