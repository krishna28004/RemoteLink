class PairingLink {
  PairingLink._(this.origin, this.invitation);

  final Uri origin;
  final String invitation;

  static final RegExp _invitationPattern = RegExp(
    r'^pair=([0-9a-fA-F]{64})$',
  );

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
      throw const FormatException('Scan the secure pairing QR shown on the PC.');
    }
    final match = _invitationPattern.firstMatch(uri.fragment);
    if (match == null) {
      throw const FormatException('This is not a RemoteLink pairing link.');
    }
    return PairingLink._(Uri.parse(uri.origin), match.group(1)!);
  }
}
