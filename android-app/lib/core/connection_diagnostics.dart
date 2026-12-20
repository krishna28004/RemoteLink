import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'trusted_pc_store.dart';

/// Formats the sanitized connection stages shown in the app and support exports.
class ConnectionDiagnosticReport {
  final ValueNotifier<String> report = ValueNotifier(
    'No connection attempt yet.',
  );
  final Map<String, String> _diagnosticStages = {};
  String? _diagnosticAttemptId;
  String? _diagnosticRoomTrace;
  String? _diagnosticIceSummary;
  String _currentDiagnostic = '';
  String? _previousFailedDiagnostic;
  String? _firstDiagnosticFailure;
  String network = 'Not checked';
  DateTime? _diagnosticStarted;

  void update(String stage, String value, TrustedPc? pc) {
    const allowed = {
      'http_phone_challenge': 'Phone authentication',
      'http_phone_proof': 'Phone authentication',
      'phone_authenticated': 'Phone authentication',
      'presence_started': 'PC presence lookup',
      'presence_wait': 'PC presence lookup',
      'presence_online': 'PC presence lookup',
      'presence_offline': 'PC presence lookup',
      'http_connection_request': 'Remote connection request',
      'pc_request_created': 'Remote connection request',
      'pc_request_timeout': 'Remote connection request',
      'pc_room_ready': 'Signaling session',
      'room_join_complete': 'Signaling session',
      'websocket_connecting': 'Signaling WebSocket',
      'websocket_connected': 'Signaling WebSocket',
      'offer_create_started': 'SDP offer/answer',
      'offer_created': 'SDP offer/answer',
      'offer_sent': 'SDP offer/answer',
      'remote_description_answer': 'SDP offer/answer',
      'ice_state': 'ICE connection',
      'relay_available': 'Relay settings',
      'relay_pending': 'Relay settings',
      'direct_only': 'Relay settings',
      'control_channel_open': 'WebRTC DataChannel',
    };
    if (stage == 'attempt_id') {
      _diagnosticAttemptId = value;
    } else if (stage == 'room_trace') {
      _diagnosticRoomTrace = value;
    } else if (stage == 'ice_summary') {
      _diagnosticIceSummary = value;
    } else if (stage == 'selected_route') {
      _diagnosticStages['Selected route'] =
          const {'direct', 'relay'}.contains(value) ? value : 'unknown';
    } else if (stage == 'failure') {
      _firstDiagnosticFailure ??= value;
    } else if (allowed.containsKey(stage)) {
      final safe = stage == 'ice_state' ? value : stage.replaceAll('_', ' ');
      final started = _diagnosticStarted;
      final elapsed = started == null
          ? ''
          : ' (+${DateTime.now().difference(started).inMilliseconds} ms)';
      _diagnosticStages[allowed[stage]!] = '$safe$elapsed';
    }
    final hasRemote =
        pc?.remoteOrigin != null &&
        pc?.remotePcId != null &&
        pc?.remotePcKey != null;
    final lines = <String>[
      'RemoteLink connection diagnostics',
      'Attempt started UTC: ${_diagnosticStarted?.toUtc().toIso8601String() ?? 'not started'}',
      'Attempt ID: ${_diagnosticAttemptId ?? 'not assigned'}',
      'Room trace: ${_diagnosticRoomTrace ?? 'not assigned'}',
      'ICE statistics: ${_diagnosticIceSummary ?? 'not available'}',
      'Saved PC: ${pc == null ? 'none selected' : 'selected'}',
      'Remote identity and server: ${hasRemote ? 'configured' : 'missing or incomplete'}',
      'Active network: $network',
      for (final label in [
        'Phone authentication',
        'PC presence lookup',
        'Remote connection request',
        'Signaling session',
        'Signaling WebSocket',
        'SDP offer/answer',
        'ICE connection',
        'Relay settings',
        'Selected route',
        'WebRTC DataChannel',
      ])
        '$label: ${_diagnosticStages[label] ?? 'not reached'}',
      'First observed failure: ${_firstDiagnosticFailure ?? 'none reported'}',
      'No addresses, device IDs, tokens or keys included.',
    ];
    _currentDiagnostic = lines.join('\n');
    final previous = _previousFailedDiagnostic;
    report.value = previous == null
        ? _currentDiagnostic
        : 'Most recent previous failure\n$previous\n\nCurrent attempt\n$_currentDiagnostic';
  }

  void start(TrustedPc device) {
    if (_firstDiagnosticFailure != null && _diagnosticAttemptId != null) {
      _previousFailedDiagnostic = _currentDiagnostic;
    }
    _diagnosticStages.clear();
    _firstDiagnosticFailure = null;
    _diagnosticAttemptId = null;
    _diagnosticRoomTrace = null;
    _diagnosticIceSummary = null;
    _diagnosticStarted = DateTime.now();
    network = 'Checking';
    update('refresh', '', device);
  }

  static Future<String> readNetwork() async {
    try {
      return await const MethodChannel('remotelink/network')
              .invokeMethod<String>('network')
              .timeout(const Duration(seconds: 2)) ??
          'Unavailable';
    } catch (_) {
      return 'Unavailable';
    }
  }
}
