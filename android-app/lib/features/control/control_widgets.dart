import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/lan_client.dart';

String _diagnosticsText(Map<String, Object?> values) {
  String number(String key) => values[key]?.toString() ?? '—';
  String milliseconds(String key) =>
      '${(values[key] as num?)?.toStringAsFixed(1) ?? '—'} ms';
  return 'Transport: ${number('transport')}\n'
      'Status: ${values['connected'] == true ? 'Connected' : 'Disconnected'}\n'
      'Pointer samples: ${number('pointerGenerated')}\n'
      'Movement frames submitted: ${number('pointerSent')}\n'
      'Movement coalesced: ${number('pointerCoalesced')}\n'
      'Movement dropped: ${number('pointerDropped')}\n'
      'Windows events accepted: ${number('serverReceived')}\n'
      'Windows movement events accepted: ${number('serverMovesReceived')}\n'
      'Heartbeat RTT median: ${milliseconds('rttMedianMs')} · '
      'P95: ${milliseconds('rttP95Ms')} · max: ${milliseconds('rttMaxMs')}\n'
      '16 ms flush schedule excess median: ${milliseconds('frameDelayMedianMs')} · '
      'P95: ${milliseconds('frameDelayP95Ms')} · max: ${milliseconds('frameDelayMaxMs')}\n'
      'Last Windows input apply: ${milliseconds('serverApplyMs')}\n'
      'Pending movement is coalesced · WebSocket send buffer: not exposed by Dart API\n'
      'Network send queue depth: not available from Dart WebSocket API\n'
      'Unexpected disconnects: ${number('interruptions')}\n'
      'RTT is heartbeat round trip, not visible cursor latency.';
}

class ConnectionStatusBanner extends StatelessWidget {
  const ConnectionStatusBanner({
    required this.status,
    required this.connected,
    required this.busy,
  });

  final String status;
  final bool connected;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tint = connected
        ? colors.primary
        : busy
        ? colors.tertiary
        : colors.onSurfaceVariant;
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .5)),
      ),
      child: Row(
        children: [
          if (busy)
            SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: tint,
              ),
            )
          else
            Icon(
              connected ? Icons.check_circle_outline : Icons.circle_outlined,
              color: tint,
              size: 19,
            ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              status,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class DesktopPreviewPanel extends StatelessWidget {
  const DesktopPreviewPanel({required this.client, super.key});

  final RemoteLinkInputClient client;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.desktop_windows_outlined, color: colors.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Desktop preview',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: client.screenShareActive,
                  builder: (context, sharing, _) => Chip(
                    avatar: Icon(
                      sharing ? Icons.circle : Icons.circle_outlined,
                      size: 10,
                      color: sharing ? colors.primary : colors.onSurfaceVariant,
                    ),
                    label: Text(
                      sharing
                          ? 'LIVE'
                          : client.supportsScreenShare
                          ? 'READY'
                          : 'CONTROL ONLY',
                      style: const TextStyle(fontSize: 10),
                    ),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ValueListenableBuilder<bool>(
                  valueListenable: client.screenShareActive,
                  builder: (context, sharing, _) {
                    final renderer = client.screenRenderer;
                    if (sharing && renderer != null) {
                      return ColoredBox(
                        color: Colors.black,
                        child: RTCVideoView(
                          renderer,
                          objectFit:
                              RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                        ),
                      );
                    }
                    return ColoredBox(
                      color: colors.surfaceContainerLow,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.desktop_windows_outlined,
                            size: 30,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(height: 7),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              client.supportsScreenShare
                                  ? 'Request a live view, then approve it on your PC.'
                                  : 'Live view is unavailable on this connection type.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 8),
            ValueListenableBuilder<bool>(
              valueListenable: client.screenShareActive,
              builder: (context, sharing, _) => OutlinedButton.icon(
                onPressed: !client.supportsScreenShare
                    ? null
                    : () {
                        final ok = sharing
                            ? client.stopScreenShare()
                            : client.requestScreenShare();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(ok
                                ? sharing
                                    ? 'Stop request sent.'
                                    : 'Request sent. Approve screen sharing on the PC.'
                                : 'Could not send the screen-sharing request.'),
                            duration: const Duration(seconds: 3),
                          ),
                        );
                      },
                icon: Icon(
                  !client.supportsScreenShare
                      ? Icons.block_outlined
                      : sharing
                      ? Icons.stop_screen_share
                      : Icons.cast,
                ),
                label: Text(
                  !client.supportsScreenShare
                      ? 'Screen sharing unavailable'
                      : sharing
                      ? 'Stop live screen'
                      : 'Request live screen',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PowerMenu extends StatefulWidget {
  const PowerMenu({required this.client, required this.onSleepAccepted});

  final RemoteLinkInputClient? client;
  final VoidCallback onSleepAccepted;

  @override
  State<PowerMenu> createState() => _PowerMenuState();
}

class _PowerMenuState extends State<PowerMenu> {
  bool _sending = false;

  Future<void> _sleep() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Put this PC to sleep?'),
        content: const Text(
          'RemoteLink will disconnect. You can wake the PC using its power button or a supported wake feature. Windows sign-in must be completed on the PC.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sleep PC'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _sending = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final accepted = await widget.client?.requestSleep() ?? false;
    if (!mounted) return;
    setState(() => _sending = false);
    if (accepted) {
      widget.onSleepAccepted();
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('Sleep request accepted. Disconnecting…')),
      );
    } else {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('The PC did not accept the sleep request. It may be locked or disconnected.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final canSleep = widget.client?.supportsSleep == true &&
        widget.client?.connected == true;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(8, 8, 8, 12),
              child: Text(
                'PC power',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
            ),
            ListTile(
              enabled: canSleep && !_sending,
              onTap: canSleep && !_sending ? _sleep : null,
              leading: Icon(Icons.bedtime_outlined, color: colors.primary),
              title: const Text('Sleep PC'),
              subtitle: Text(
                _sending
                    ? 'Waiting for the PC…'
                    : canSleep
                    ? 'Ask Windows to sleep after confirmation.'
                    : 'Available on the local control connection only.',
              ),
              trailing: _sending
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : canSleep
                  ? const Icon(Icons.chevron_right)
                  : const Icon(Icons.lock_outline),
            ),
            ListTile(
              enabled: false,
              leading: const Icon(Icons.power_settings_new),
              title: const Text('Wake PC'),
              subtitle: const Text(
                'Not configured. Wake needs supported PC hardware and a local wake relay for mobile data.',
              ),
              trailing: const Icon(Icons.lock_outline),
            ),
            const Divider(height: 12),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.shield_outlined, color: colors.primary, size: 20),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Windows sign-in stays on your PC. RemoteLink will not collect or send your password.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ConnectionDiagnostics extends StatefulWidget {
  const ConnectionDiagnostics({required this.client, super.key});

  final RemoteLinkInputClient client;

  @override
  State<ConnectionDiagnostics> createState() => _ConnectionDiagnosticsState();
}

class _ConnectionDiagnosticsState extends State<ConnectionDiagnostics> {
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(_diagnosticsText(widget.client.diagnostics));
}

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan pairing QR')),
    body: MobileScanner(
      onDetect: (capture) {
        if (_handled) return;
        for (final barcode in capture.barcodes) {
          if (barcode.rawValue case final String value) {
            _handled = true;
            Navigator.of(context).pop(value);
            return;
          }
        }
      },
    ),
  );
}

class Touchpad extends StatefulWidget {
  const Touchpad({required this.client, required this.sensitivity, super.key});

  final RemoteLinkInputClient client;
  final double sensitivity;

  @override
  State<Touchpad> createState() => _TouchpadState();
}

class _TouchpadState extends State<Touchpad> {
  final Map<int, Offset> _pointers = {};
  Timer? _frame;
  DateTime? _downAt;
  Offset? _downPosition;
  bool _tapCandidate = false;
  int _samplesSinceFlush = 0;
  final Stopwatch _frameClock = Stopwatch();
  int _lastFrameMicros = 0;
  double _moveX = 0, _moveY = 0, _wheelX = 0, _wheelY = 0;

  @override
  void initState() {
    super.initState();
    _frameClock.start();
    _frame = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final elapsed = _frameClock.elapsedMicroseconds;
      final intervalMs = (elapsed - _lastFrameMicros) / 1000;
      _lastFrameMicros = elapsed;
      widget.client.recordFrameDelay(intervalMs > 16 ? intervalMs - 16 : 0);
      _flush();
    });
  }

  @override
  void dispose() {
    _frame?.cancel();
    super.dispose();
  }

  void _flush() {
    if (!widget.client.connected) {
      if (_moveX != 0 || _moveY != 0) {
        widget.client.recordPointerFrame(
          coalesced: (_samplesSinceFlush - 1).clamp(0, 1 << 30).toInt(),
          sent: false,
        );
      }
      _moveX = _moveY = _wheelX = _wheelY = 0;
      _samplesSinceFlush = 0;
      return;
    }
    final dx = _moveX.truncate().clamp(-512, 512);
    final dy = _moveY.truncate().clamp(-512, 512);
    if (dx != 0 || dy != 0) {
      final sent = widget.client.send('move', {'dx': dx, 'dy': dy});
      widget.client.recordPointerFrame(
        coalesced: (_samplesSinceFlush - 1).clamp(0, 1 << 30).toInt(),
        sent: sent,
      );
      _samplesSinceFlush = 0;
      if (sent) {
        _moveX -= dx;
        _moveY -= dy;
      } else {
        _moveX = _moveY = 0;
      }
    }
    final x = (_wheelX / 24).truncate().clamp(-16, 16);
    final y = (_wheelY / 24).truncate().clamp(-16, 16);
    if (x != 0 || y != 0) {
      if (widget.client.send('scroll', {'x': x, 'y': y})) {
        _wheelX -= x * 24;
        _wheelY -= y * 24;
      } else {
        _wheelX = _wheelY = 0;
      }
    }
  }

  void _down(PointerDownEvent event) {
    if (_pointers.isEmpty) {
      _tapCandidate = true;
      _downAt = DateTime.now();
      _downPosition = event.localPosition;
    } else {
      _tapCandidate = false;
      _moveX = _moveY = 0;
    }
    _pointers[event.pointer] = event.localPosition;
  }

  void _move(PointerMoveEvent event) {
    final previous = _pointers[event.pointer];
    if (previous == null) return;
    final delta = event.localPosition - previous;
    _pointers[event.pointer] = event.localPosition;
    if (_downPosition != null &&
        (event.localPosition - _downPosition!).distance > 8) {
      _tapCandidate = false;
    }
    if (_pointers.length == 2) {
      _wheelX -= delta.dx / 2;
      _wheelY += delta.dy / 2;
    } else if (!_tapCandidate) {
      widget.client.recordPointerSample();
      _samplesSinceFlush++;
      _moveX += delta.dx * widget.sensitivity;
      _moveY += delta.dy * widget.sensitivity;
    }
  }

  void _up(PointerUpEvent event) {
    _flush();
    _pointers.remove(event.pointer);
    if (_tapCandidate &&
        _downAt != null &&
        DateTime.now().difference(_downAt!) <
            const Duration(milliseconds: 350)) {
      widget.client.send('click', {'button': 'left'});
    }
    _tapCandidate = false;
  }

  void _cancel(PointerCancelEvent event) {
    _pointers.remove(event.pointer);
    _tapCandidate = false;
    _moveX = _moveY = _wheelX = _wheelY = 0;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: _cancel,
    child: Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Theme.of(context).colorScheme.surfaceContainerHigh,
            Theme.of(context).colorScheme.surfaceContainerLow,
          ],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: .6),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.touch_app_outlined,
            size: 30,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 6),
          Text(
            'Touchpad',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Move · Tap to click · Two fingers to scroll',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
}
