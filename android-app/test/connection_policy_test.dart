import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/connection_policy.dart';

void main() {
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
  test('certificate-pinned private route wins for ordinary control', () {
    expect(
      connectionRoutes(
        Uri.parse('https://192.168.1.4:5078'),
        hasPrivateCertificate: true,
        hasRemoteIdentity: true,
        preferScreenView: false,
      ),
      [ConnectionRoute.local, ConnectionRoute.remote],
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

  test(
    'Quick Tunnel input starts on the saved controller without a video wait',
    () {
      final endpoint = Uri.parse('https://preview.trycloudflare.com');
      for (final video in [false, true]) {
        expect(
          connectionRoutes(
            endpoint,
            hasPrivateCertificate: false,
            hasRemoteIdentity: true,
            preferScreenView: video,
          ),
          video
              ? [ConnectionRoute.remote, ConnectionRoute.savedController]
              : [ConnectionRoute.savedController, ConnectionRoute.remote],
        );
      }
    },
  );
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

  test('retry is jittered, bounded and finite', () {
    expect(reconnectDelay(0, 0), const Duration(milliseconds: 1600));
    expect(reconnectDelay(0, 1), const Duration(milliseconds: 2400));
    expect(reconnectDelay(4, 1), const Duration(seconds: 30));
    expect(reconnectDelay(5, .5), isNull);
  });

  test('classifies retired Quick Tunnel DNS failures without retrying other errors', () {
    final controller = Uri.parse('https://old-link.trycloudflare.com/');
    expect(
      isExpiredQuickTunnelLookup(
        const SocketException("Failed host lookup: 'old-link.trycloudflare.com'"),
        controller,
      ),
      isTrue,
    );
    expect(
      isExpiredQuickTunnelLookup(
        const SocketException('Connection timed out'),
        controller,
      ),
      isFalse,
    );
    expect(
      isExpiredQuickTunnelLookup(
        const SocketException("Failed host lookup: 'pc.example.com'"),
        Uri.parse('https://pc.example.com/'),
      ),
      isFalse,
    );
  });

  test('local rejection or pause stops fallback', () {
    final rejected = HttpException('/api/v1/device/session returned 401.');
    expect(stopConnectionFallback(ConnectionRoute.local, rejected), isTrue);
    expect(stopConnectionFallback(ConnectionRoute.remote, rejected), isFalse);
    expect(
      stopConnectionFallback(
        ConnectionRoute.remote,
        HttpException('/v1/connections/id returned HTTP 423.'),
      ),
      isTrue,
    );
  });
}
