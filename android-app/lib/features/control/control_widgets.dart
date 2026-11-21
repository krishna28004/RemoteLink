import 'dart:async';
import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/lan_client.dart';

String _diagnosticsText(Map<String, Object?> values) {
  String number(String key) => values[key]?.toString() ?? '—';
  String milliseconds(String key) =>
      '${(values[key] as num?)?.toStringAsFixed(1) ?? '—'} ms';
  return 'Video: ${number('video')}\n'
      'ICE: ${number('ice')} · SDP: ${number('sdp')}\n'
      'Remote ICE candidates: ${number('remoteCandidates')} · Motion channel: ${number('motionChannel')}\n'
      'Video track: ${number('videoTrack')} · Renderer ready: ${number('rendererReady')}\n'
      'Codec: ${number('codec')} · First rendered frame: ${number('firstFrameMs')} ms\n'
      'Video frames received: ${number('framesReceived')} · decoded: ${number('framesDecoded')} · dropped: ${number('framesDropped')}\n'
      'Video bytes received: ${number('bytesReceived')} · FPS: ${number('framesPerSecond')}\n'
      'WebRTC fallback reason: ${values['remoteFailure'] ?? 'none'}\n'
      'Transport: ${number('transport')}\n'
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
    super.key,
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
              child: CircularProgressIndicator(strokeWidth: 2, color: tint),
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

class ControlSurface extends StatelessWidget {
  const ControlSurface({
    required this.client,
    required this.pcName,
    required this.sensitivity,
    required this.onPower,
    required this.onLeftClick,
    required this.onRightClick,
    required this.onKeyboard,
    super.key,
  });

  final RemoteLinkInputClient client;
  final String pcName;
  final double sensitivity;
  final VoidCallback onPower, onLeftClick, onRightClick, onKeyboard;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pc = ListTile(
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      tileColor: colors.surfaceContainer,
      leading: Icon(Icons.desktop_windows_outlined, color: colors.primary),
      title: Text(pcName, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Tooltip(
        message: 'Connected',
        child: Icon(
          Icons.circle,
          color: colors.primary,
          size: 12,
          semanticLabel: 'Connected',
        ),
      ),
    );
    final preview = DesktopPreviewPanel(key: ObjectKey(client), client: client);
    final pad = Touchpad(
      key: ObjectKey(client),
      client: client,
      sensitivity: sensitivity,
      onPower: onPower,
    );
    final actions = Row(
      children: [
        Expanded(
          child: _ControlButton(
            icon: Icons.mouse_outlined,
            label: 'Left click',
            onPressed: onLeftClick,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ControlButton(
            icon: Icons.ads_click_outlined,
            label: 'Right click',
            onPressed: onRightClick,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ControlButton(
            icon: Icons.keyboard_outlined,
            label: 'Keyboard',
            onPressed: onKeyboard,
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < 370 && constraints.maxWidth > 530) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  children: [
                    pc,
                    const SizedBox(height: 10),
                    Expanded(child: preview),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  children: [
                    Expanded(child: pad),
                    const SizedBox(height: 10),
                    actions,
                  ],
                ),
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            pc,
            const SizedBox(height: 10),
            Expanded(flex: 4, child: preview),
            const SizedBox(height: 10),
            Expanded(flex: 5, child: pad),
            const SizedBox(height: 10),
            actions,
          ],
        );
      },
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.tonal(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 52),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
    ),
    onPressed: onPressed,
    child: Semantics(
      label: label,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 19),
          const SizedBox(height: 2),
          SizedBox(
            width: double.infinity,
            child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
          ),
        ],
      ),
    ),
  );
}

class DesktopPreviewPanel extends StatelessWidget {
  const DesktopPreviewPanel({required this.client, super.key});

  final RemoteLinkInputClient client;

  void _feedback(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: client.screenStatus,
    builder: (context, status, _) {
      final sharing = client.screenShareActive.value;
      final colors = Theme.of(context).colorScheme;
      final renderer = client.screenRenderer;
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: ColoredBox(
          color: sharing ? Colors.black : colors.surfaceContainer,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (sharing && renderer != null)
                RTCVideoView(renderer)
              else
                Center(
                  child: TextButton.icon(
                    icon: Icon(
                      client.supportsScreenShare
                          ? Icons.cast
                          : Icons.monitor_outlined,
                    ),
                    label: Text(status),
                    onPressed: status.endsWith("…")
                        ? null
                        : () {
                            if (!client.supportsScreenShare) {
                              _feedback(
                                context,
                                'Video setup: ${client.diagnostics['remoteFailure'] ?? 'This PC is connected over WebSocket.'}',
                              );
                            } else {
                              _feedback(
                                context,
                                client.requestScreenShare()
                                    ? 'Approve screen sharing in the RemoteLink window on your PC.'
                                    : 'Could not reach the PC. Refresh the connection and try again.',
                              );
                            }
                          },
                  ),
                ),
              if (sharing)
                Positioned(
                  top: 4,
                  right: 4,
                  child: IconButton.filledTonal(
                    tooltip: 'Stop live screen',
                    onPressed: () {
                      if (!client.stopScreenShare()) {
                        _feedback(
                          context,
                          'Could not send the stop request. Stop sharing on the PC.',
                        );
                      }
                    },
                    icon: const Icon(Icons.stop_screen_share_outlined),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class PowerMenu extends StatefulWidget {
  const PowerMenu({
    required this.client,
    required this.onSleepAccepted,
    super.key,
  });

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
          content: Text(
            'The PC did not accept the sleep request. It may be locked or disconnected.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final canSleep =
        widget.client?.supportsSleep == true &&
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

class PresentationPanel extends StatefulWidget {
  const PresentationPanel({required this.client, super.key});

  final RemoteLinkInputClient client;

  @override
  State<PresentationPanel> createState() => _PresentationPanelState();
}

class _PresentationPanelState extends State<PresentationPanel> {
  bool _sending = false;

  void _send(String action) {
    if (_sending) return;
    setState(() => _sending = true);
    final id = List<int>.generate(
      16,
      (_) => Random.secure().nextInt(256),
    ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    final sent = widget.client.send('present', {
      'action': action,
      'requestId': id,
    });
    if (!sent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not send the presentation command. Check the connection.',
          ),
        ),
      );
    }
    Future<void>.delayed(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _sending = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Presentation mode',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          Text(
            'Controls the PowerPoint slide show running on your PC. Keep the show open on Windows.',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: _PresentationButton(
                    icon: Icons.arrow_back,
                    label: 'Previous',
                    onPressed: _sending ? null : () => _send('previous'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _PresentationButton(
                    icon: Icons.arrow_forward,
                    label: 'Next',
                    onPressed: _sending ? null : () => _send('next'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<bool>(
            valueListenable: widget.client.presentationLaser,
            builder: (context, laser, _) => FilledButton.tonalIcon(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 64)),
              onPressed: _sending ? null : () => _send('laser'),
              icon: Icon(laser ? Icons.highlight : Icons.highlight_alt),
              label: Text(laser ? 'Laser pointer: On' : 'Laser pointer: Off'),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _sending ? null : () => _send('start'),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Start show'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _sending ? null : () => _send('stop'),
                  icon: const Icon(Icons.stop),
                  label: const Text('End show'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PresentationButton extends StatelessWidget {
  const _PresentationButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(minimumSize: const Size(0, 72)),
    onPressed: onPressed,
    icon: Icon(icon, size: 30),
    label: Text(label, style: const TextStyle(fontSize: 18)),
  );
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
  const Touchpad({
    required this.client,
    required this.sensitivity,
    required this.onPower,
    super.key,
  });

  final RemoteLinkInputClient client;
  final double sensitivity;
  final VoidCallback onPower;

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
    } else if (_pointers.length == 1 && !_tapCandidate) {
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
    _samplesSinceFlush = 0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _cancel,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [colors.surfaceContainerHigh, colors.surface],
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.primary.withValues(alpha: .65)),
            ),
            child: Stack(
              children: [
                Positioned(
                  left: 14,
                  top: 12,
                  child: Text('Touchpad', style: theme.textTheme.titleMedium),
                ),
                Center(
                  child: Icon(
                    Icons.add,
                    color: colors.onSurfaceVariant,
                    size: 30,
                  ),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          right: 4,
          top: 4,
          child: IconButton.filledTonal(
            tooltip: 'PC power controls',
            onPressed: widget.onPower,
            icon: const Icon(Icons.power_settings_new),
          ),
        ),
      ],
    );
  }
}
