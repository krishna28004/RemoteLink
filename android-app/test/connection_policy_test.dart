import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/connection_policy.dart';
import 'package:remotelink_android/core/connection_diagnostics.dart';

void main() {
  test('relay availability is independent of the selected path', () {
    final log = ConnectionDiagnosticReport();
    log.update('relay_available', 'ok', null);
    expect(log.report.value, contains('Selected route: not reached'));
    log.update('selected_route', 'direct', null);
    expect(log.report.value, contains('Selected route: direct'));
    log.update('selected_route', 'relay', null);
    expect(log.report.value, contains('Selected route: relay'));
    log.update('selected_route', 'untrusted input', null);
    expect(log.report.value, isNot(contains('untrusted input')));
    log.report.dispose();
  });
  test('STUN redundancy preserves TURN and stays out of forced relay mode', () {
    final input = [
      {'urls': 'turns:relay.invalid:443', 'username': 'fixture'},
    ];
    final servers = remoteIceServers(input, relayOnly: false);
    expect(servers.first, same(input.first));
    expect(servers.length, 2);
    expect(remoteIceServers(servers, relayOnly: false).length, 2);
    expect(remoteIceServers(input, relayOnly: true), same(input));
  });
  test(
    'cellular handoff requires a LAN client and a saved remote identity',
    () {
      for (final lan in [false, true]) {
        for (final remote in [false, true]) {
          for (final network in [
            'Cellular: internet validated',
            'Wi-Fi: internet validated',
            'No active network',
          ]) {
            expect(
              shouldLeaveLan(network: network, lan: lan, hasRemote: remote),
              lan && remote && network.startsWith('Cellular'),
            );
          }
        }
      }
    },
  );
  test(
    'cellular skips a private LAN address and uses the saved remote identity',
    () {
      final uri = Uri.parse('https://192.168.1.4:5078');
      expect(
        connectionRoutes(
          uri,
          hasPrivateCertificate: true,
          hasRemoteIdentity: true,
          preferScreenView: false,
          onCellular: true,
        ),
        [ConnectionRoute.remote],
      );
      expect(
        connectionRoutes(
          uri,
          hasPrivateCertificate: true,
          hasRemoteIdentity: false,
          preferScreenView: false,
          onCellular: true,
        ),
        isEmpty,
      );
    },
  );

  test('an authorization rejection from LAN stops fallback', () {
    expect(
      stopConnectionFallback(
        ConnectionRoute.local,
        const HttpException('HTTP 401 from RemoteLink.'),
      ),
      isTrue,
    );
  });
  test('resume rejects stale control after one hour and twenty-four hours', () {
    final ready = DateTime.utc(2026, 1, 1);
    expect(hasRecentControlResponse(ready, null), isFalse);
    expect(
      hasRecentControlResponse(ready.add(const Duration(seconds: 10)), ready),
      isTrue,
    );
    for (final age in [const Duration(hours: 1), const Duration(hours: 24)]) {
      final resumed = ready.add(age);
      expect(hasRecentControlResponse(resumed, ready), isFalse);
      expect(hasRecentControlResponse(resumed, resumed), isTrue);
    }
    expect(
      hasRecentControlResponse(
        ready.subtract(const Duration(seconds: 1)),
        ready,
      ),
      isFalse,
    );
  });
  test('saved remote identity is tried before the private LAN address', () {
    expect(
      connectionRoutes(
        Uri.parse('https://192.168.1.4:5078'),
        hasPrivateCertificate: true,
        hasRemoteIdentity: true,
        preferScreenView: false,
      ),
      [ConnectionRoute.remote, ConnectionRoute.local],
    );
  });

  test('Wi-Fi tries the pinned LAN first while cellular tries remote', () {
    final address = Uri.parse('https://192.168.1.4:5078');
    expect(
      connectionRoutes(
        address,
        hasPrivateCertificate: true,
        hasRemoteIdentity: true,
        preferScreenView: false,
        onWifi: true,
      ),
      [ConnectionRoute.local, ConnectionRoute.remote],
    );
    expect(
      connectionRoutes(
        address,
        hasPrivateCertificate: true,
        hasRemoteIdentity: true,
        preferScreenView: false,
      ),
      [ConnectionRoute.remote, ConnectionRoute.local],
    );
  });

  test('video requests and public controllers prefer WebRTC', () {
    expect(
      connectionRoutes(
        Uri.parse('https://192.168.1.4:5078'),
        hasPrivateCertificate: true,
        hasRemoteIdentity: true,
        preferScreenView: true,
      ),
      [ConnectionRoute.remote, ConnectionRoute.local],
    );
    expect(
      connectionRoutes(
        Uri.parse('https://controller.example'),
        hasPrivateCertificate: true,
        hasRemoteIdentity: true,
        preferScreenView: false,
      ),
      [ConnectionRoute.remote, ConnectionRoute.savedController],
    );
  });

  test('stale Quick Tunnel URL cannot block stable remote reconnect', () {
    final endpoint = Uri.parse('https://preview.trycloudflare.com');
    expect(
      connectionRoutes(
        endpoint,
        hasPrivateCertificate: false,
        hasRemoteIdentity: true,
        preferScreenView: false,
      ),
      [ConnectionRoute.remote, ConnectionRoute.savedController],
    );
    expect(
      connectionRoutes(
        endpoint,
        hasPrivateCertificate: false,
        hasRemoteIdentity: true,
        preferScreenView: true,
      ),
      [ConnectionRoute.remote, ConnectionRoute.savedController],
    );
  });
  test('existing LAN-only entries still connect locally', () {
    expect(
      connectionRoutes(
        Uri.parse('https://10.1.2.3'),
        hasPrivateCertificate: true,
        hasRemoteIdentity: false,
        preferScreenView: false,
      ),
      [ConnectionRoute.local],
    );
  });

  test('retry keeps running with jitter and a capped interval', () {
    expect(reconnectDelay(0, 0), const Duration(milliseconds: 1600));
    expect(reconnectDelay(0, 1), const Duration(milliseconds: 2400));
    expect(reconnectDelay(4, 1), const Duration(seconds: 36));
    expect(reconnectDelay(5, .5), const Duration(seconds: 60));
    expect(reconnectDelay(6, .5), const Duration(seconds: 60));
    expect(reconnectDelay(100, 1), const Duration(seconds: 60));
  });

  test('authentication rejection or pause stops fallback on every route', () {
    final rejected = HttpException('/api/v1/device/session returned 401.');
    expect(stopConnectionFallback(ConnectionRoute.local, rejected), isTrue);
    expect(stopConnectionFallback(ConnectionRoute.remote, rejected), isTrue);
    expect(
      stopConnectionFallback(
        ConnectionRoute.remote,
        HttpException('/v1/connections/id returned HTTP 403.'),
      ),
      isTrue,
    );
    expect(
      stopConnectionFallback(
        ConnectionRoute.remote,
        HttpException('/v1/connections/id returned HTTP 423.'),
      ),
      isTrue,
    );
    expect(
      stopConnectionFallback(
        ConnectionRoute.remote,
        const SocketException('network unreachable'),
      ),
      isFalse,
    );
  });

  test(
    'extracts terminal and transient HTTP statuses for reconnect policy',
    () {
      expect(
        connectionHttpStatus(
          HttpException('/v1/connections/pc returned HTTP 401.'),
        ),
        401,
      );
      expect(
        connectionHttpStatus(
          HttpException('/v1/connections/pc returned HTTP 503.'),
        ),
        503,
      );
      expect(
        connectionHttpStatus(const SocketException('network offline')),
        isNull,
      );
    },
  );
}
