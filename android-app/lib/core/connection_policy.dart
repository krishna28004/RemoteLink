import 'dart:io';

enum ConnectionRoute { local, remote, savedController }

// Older signaling deployments only supply one STUN endpoint. Keep the
// provider-supplied TURN entries and never mix in STUN for forced relay QA.
List<dynamic> remoteIceServers(
  List<dynamic> servers, {
  required bool relayOnly,
}) {
  const alternate = 'stun:stun.cloudflare.com:3478';
  if (relayOnly ||
      servers.whereType<Map>().any((entry) {
        final urls = entry['urls'];
        return urls == alternate || (urls is List && urls.contains(alternate));
      })) {
    return servers;
  }
  return [
    ...servers,
    {
      'urls': [alternate],
    },
  ];
}

bool shouldLeaveLan({
  required String network,
  required bool lan,
  required bool hasRemote,
}) => lan && hasRemote && network.startsWith('Cellular:');

/// Socket state can remain open while Android suspends timers and networking.
/// Only a recent authenticated ready/pong response proves usable control.
bool hasRecentControlResponse(DateTime now, DateTime? lastResponse) {
  if (lastResponse == null) return false;
  final age = now.difference(lastResponse);
  return !age.isNegative && age <= const Duration(seconds: 12);
}

/// Prefer the pinned LAN route on Wi-Fi, and remote signaling on cellular.
/// An unknown network defaults to remote when a remote identity is available.
List<ConnectionRoute> connectionRoutes(
  Uri controller, {
  required bool hasPrivateCertificate,
  required bool hasRemoteIdentity,
  required bool preferScreenView,
  bool onWifi = false,
  bool onCellular = false,
}) {
  final privateLan = hasPrivateCertificate && _isPrivateAddress(controller);
  final direct = privateLan
      ? ConnectionRoute.local
      : ConnectionRoute.savedController;
  if (onCellular && _isPrivateAddress(controller)) {
    return hasRemoteIdentity ? [ConnectionRoute.remote] : [];
  }
  if (!hasRemoteIdentity) return [direct];
  if (privateLan && onWifi && !preferScreenView) {
    return [ConnectionRoute.local, ConnectionRoute.remote];
  }
  return [ConnectionRoute.remote, direct];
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

/// Returns a jittered retry delay that never gives up while the app remains
/// active. The interval grows quickly, then stays capped to avoid hammering
/// the signaling service while the PC is offline or waking after a reboot.
Duration reconnectDelay(int attempt, double jitter) {
  const seconds = [2, 4, 8, 16, 30, 60];
  final index = attempt.clamp(0, seconds.length - 1);
  final delay = seconds[index] * (0.8 + jitter * 0.4) * 1000;
  return Duration(milliseconds: delay.round().clamp(0, 60000));
}

int? connectionHttpStatus(Object error) {
  if (error is! HttpException) return null;
  final match = RegExp(r'(?: returned (?:HTTP )?|^HTTP )(\d{3})\b')
      .firstMatch(error.message);
  return match == null ? null : int.parse(match.group(1)!);
}

// Authentication failures are terminal on every route. A revoked or paused
// phone must not be able to downgrade from remote WebRTC to the local LAN path.
bool stopConnectionFallback(ConnectionRoute route, Object error) {
  final status = connectionHttpStatus(error);
  return status == 401 || status == 403 || status == 423;
}
