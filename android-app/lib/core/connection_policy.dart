import 'dart:io';

enum ConnectionRoute { local, remote, savedController }

/// Socket state can remain open while Android suspends timers and networking.
/// Only a recent authenticated ready/pong response proves usable control.
bool hasRecentControlResponse(DateTime now, DateTime? lastResponse) {
  if (lastResponse == null) return false;
  final age = now.difference(lastResponse);
  return !age.isNegative && age <= const Duration(seconds: 12);
}

/// Prefer a certificate-pinned private address for ordinary input. A public
/// temporary Quick Tunnel already supports input. Prefer WebRTC for permanent
/// service routes and explicit video requests.
List<ConnectionRoute> connectionRoutes(
  Uri controller, {
  required bool hasPrivateCertificate,
  required bool hasRemoteIdentity,
  required bool preferScreenView,
}) {
  final privateLan = hasPrivateCertificate && _isPrivateAddress(controller);
  final direct = privateLan
      ? ConnectionRoute.local
      : ConnectionRoute.savedController;
  if (!hasRemoteIdentity) return [direct];
  final temporaryController = controller.host.endsWith('.trycloudflare.com');
  return (privateLan || temporaryController) && !preferScreenView
      ? [direct, ConnectionRoute.remote]
      : [ConnectionRoute.remote, direct];
}

bool _isPrivateAddress(Uri uri) {
  final address = InternetAddress.tryParse(uri.host);
  if (address?.type != InternetAddressType.IPv4) return false;
  final bytes = address!.rawAddress;
  return bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168) ||
      (bytes[0] == 169 && bytes[1] == 254);
}

Duration? reconnectDelay(int attempt, double jitter) {
  const seconds = [2, 4, 8, 16, 30];
  if (attempt >= seconds.length) return null;
  final delay = seconds[attempt] * (0.8 + jitter * 0.4) * 1000;
  return Duration(milliseconds: delay.round().clamp(0, 30000));
}

int? connectionHttpStatus(Object error) {
  if (error is! HttpException) return null;
  final match = RegExp(r' returned (?:HTTP )?(\d{3})\b')
      .firstMatch(error.message);
  return match == null ? null : int.parse(match.group(1)!);
}

/// Quick Tunnel hostnames are temporary. When Cloudflare retires a tunnel,
/// its hostname can stop resolving while cloudflared is still running.
bool isExpiredQuickTunnelLookup(Object error, Uri controller) {
  if (!controller.host.toLowerCase().endsWith('.trycloudflare.com')) {
    return false;
  }
  final message = error.toString().toLowerCase();
  return message.contains('failed host lookup') ||
      message.contains('failed to lookup host') ||
      message.contains('name or service not known') ||
      message.contains('no address associated with hostname');
}

String quickTunnelRecoveryMessage() =>
    'This temporary PC link has expired. On Windows, open “Start RemoteLink”, '
    'choose Pair Device, then scan its new QR. Your phone identity is kept; '
    'Windows may ask you to approve the reconnection.';

// The local companion owns approval. A verified rejection there should stop
// ordinary route switching. Remote registry rejection can also mean the
// companion has not synced yet. The local route still authenticates separately.
bool stopConnectionFallback(ConnectionRoute route, Object error) {
  final status = connectionHttpStatus(error);
  return status == 423 || (status == 401 && route != ConnectionRoute.remote);
}
