import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/lan_client.dart';
import 'pad_style.dart';
import 'live_desktop.dart';
import 'scroll_wheel.dart';
import 'signal_badge.dart';

Future<void> _wheelTick() async {
  try {
    await const MethodChannel('remotelink/wheel').invokeMethod<void>('tick');
  } on MissingPluginException {
    // Native wheel feedback is optional.
  } on PlatformException {
    // Audio failure must never interrupt scrolling.
  }
}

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

class FirstPcSetup extends StatelessWidget {
  const FirstPcSetup({super.key, required this.onScan});

  final VoidCallback? onScan;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Pair your phone with your PC',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 12),
          const Text('1. Connect your phone and PC to the same Wi-Fi.'),
          const SizedBox(height: 8),
          const Text(
            '2. On Windows, right-click RemoteLink by the clock and choose Pair Device.',
          ),
          const SizedBox(height: 8),
          const Text(
            '3. Scan the QR code. Match the code on both devices and approve on Windows.',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onScan,
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Scan PC QR code'),
          ),
        ],
      ),
    ),
  );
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
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class ControlSurface extends StatefulWidget {
  const ControlSurface({
    required this.client,
    required this.pcName,
    required this.sensitivity,
    required this.onLeftClick,
    required this.onRightClick,
    required this.onKeyboard,
    this.onSelectPc,
    this.connectionHeader,
    this.onConnectForScreen,
    super.key,
  });

  final RemoteLinkInputClient? client;
  final Widget? connectionHeader;
  final String pcName;
  final double sensitivity;
  final VoidCallback onLeftClick, onRightClick, onKeyboard;
  final VoidCallback? onSelectPc;
  final VoidCallback? onConnectForScreen;

  @override
  State<ControlSurface> createState() => _ControlSurfaceState();
}

class _ControlSurfaceState extends State<ControlSurface> {
  bool _showDesktopStream = false;
  bool _showWheel = false;

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final enabled = client != null && client.connected;
    final pc =
        widget.connectionHeader ??
        (enabled
            ? ListTile(
                onTap: widget.onSelectPc,
                dense: true,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: const Icon(
                  Icons.laptop_mac_outlined,
                  color: frost,
                  size: 26,
                ),
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        widget.pcName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (widget.onSelectPc != null)
                      const Icon(Icons.expand_more, size: 20),
                  ],
                ),
                trailing: SignalBadge(key: ObjectKey(client), client: client),
              )
            : const SizedBox.shrink());
    final preview = !enabled
        ? null
        : DesktopPreviewPanel(
            onKeyboard: widget.onKeyboard,
            key: ObjectKey(client),
            client: client,
            onConnectForScreen: widget.onConnectForScreen,
          );
    final pad = !enabled
        ? Semantics(
            enabled: false,
            label: 'Touchpad unavailable. Connect to a PC to use controls.',
            excludeSemantics: true,
            child: const PadFace(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock_outline, color: frost, size: 26),
                        SizedBox(height: 10),
                        Text(
                          'Connect to a PC to use controls',
                          style: TextStyle(color: frost),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          )
        : Touchpad(
            key: ObjectKey(client),
            client: client,
            showWheel: _showWheel,
            sensitivity: widget.sensitivity,
          );
    Widget controls(Widget child) =>
        enabled ? child : Opacity(opacity: .72, child: child);
    final actions = controls(
      Row(
        children: [
          Expanded(
            flex: 4,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Row(
                children: [
                  Expanded(
                    child: _MouseKey(
                      left: true,
                      onPressed: enabled ? widget.onLeftClick : null,
                    ),
                  ),
                  const SizedBox(width: 1),
                  Expanded(
                    child: _MouseKey(
                      left: false,
                      onPressed: enabled ? widget.onRightClick : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              label: 'Keyboard',
              enabled: enabled,
              child: Tooltip(
                message: 'Keyboard',
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 56),
                    padding: EdgeInsets.zero,
                    backgroundColor: amber,
                    foregroundColor: graphite,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: enabled ? widget.onKeyboard : null,
                  child: const Icon(Icons.keyboard_outlined, size: 22),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    final streamToggle = controls(
      Row(
        children: [
          Expanded(
            child: _CompactSwitch(
              icon: Icons.desktop_windows_outlined,
              label: 'Screen',
              value: enabled && _showDesktopStream,
              // This toggle only opens the panel. The panel separately gates capture.
              onChanged: !enabled
                  ? null
                  : (value) => setState(() => _showDesktopStream = value),
            ),
          ),
          const SizedBox(height: 24, child: VerticalDivider(width: 12)),
          Expanded(
            child: _CompactSwitch(
              icon: Icons.swap_vert_rounded,
              label: 'Scroll',
              value: enabled && _showWheel,
              onChanged: !enabled
                  ? null
                  : (value) => setState(() => _showWheel = value),
            ),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final streamSection = _showDesktopStream ? preview : null;

        if (constraints.maxHeight < 370 && constraints.maxWidth > 530) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  children: [
                    pc,
                    const SizedBox(height: 10),
                    streamToggle,
                    if (streamSection != null) ...[
                      const SizedBox(height: 10),
                      Expanded(child: streamSection),
                    ],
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
            streamToggle,
            const SizedBox(height: 4),
            if (streamSection != null) ...[
              Expanded(flex: 3, child: streamSection),
              const SizedBox(height: 10),
            ],
            Expanded(flex: 5, child: pad),
            const SizedBox(height: 10),
            actions,
          ],
        );
      },
    );
  }
}

class _MouseKey extends StatelessWidget {
  const _MouseKey({required this.left, required this.onPressed});
  final bool left;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => Semantics(
    enabled: onPressed != null,
    button: true,
    child: Tooltip(
      message: left ? 'Left click' : 'Right click',
      child: Material(
        color: left ? const Color(0xffd9d9dc) : charcoal,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            height: 56,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomPaint(
                    size: const Size(19, 24),
                    painter: _MouseGlyph(
                      left: left,
                      color: left ? graphite : frost,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    left ? 'Left' : 'Right',
                    style: TextStyle(
                      color: left ? graphite : frost,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _MouseGlyph extends CustomPainter {
  const _MouseGlyph({required this.left, required this.color});
  final bool left;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final outline = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final shape = RRect.fromRectAndRadius(
      rect.deflate(1),
      Radius.circular(size.width / 2),
    );
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRect(
      Rect.fromLTRB(
        left ? 0 : size.width / 2,
        0,
        left ? size.width / 2 : size.width,
        size.height * .44,
      ),
      Paint()..color = color,
    );
    canvas.restore();
    canvas.drawRRect(shape, outline);
    canvas.drawLine(
      Offset(size.width / 2, 1),
      Offset(size.width / 2, size.height * .44),
      outline,
    );
    canvas.drawLine(
      Offset(1, size.height * .44),
      Offset(size.width - 1, size.height * .44),
      outline,
    );
  }

  @override
  bool shouldRepaint(_MouseGlyph old) => old.left != left || old.color != color;
}

class _Reticle extends CustomPainter {
  const _Reticle();
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final line = Paint()
      ..color = amber
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final ring = Rect.fromCircle(center: center, radius: size.width * .27);
    for (var i = 0; i < 4; i++) {
      canvas.drawArc(ring, i * 1.570796 + .20, 1.570796 - .40, false, line);
      final direction = Offset(
        [1.0, 0.0, -1.0, 0.0][i],
        [0.0, 1.0, 0.0, -1.0][i],
      );
      canvas.drawLine(center + direction * 10, center + direction * 16, line);
    }
    canvas.drawCircle(center, 1.7, Paint()..color = amber);
  }

  @override
  bool shouldRepaint(_Reticle oldDelegate) => false;
}

class _CompactSwitch extends StatelessWidget {
  const _CompactSwitch({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
  });
  final IconData icon;
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    toggled: value,
    enabled: onChanged != null,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 20, color: frost),
        const SizedBox(width: 5),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label, style: const TextStyle(color: frost)),
          ),
        ),
        Transform.scale(
          scale: .8,
          child: Switch(
            value: value,
            onChanged: onChanged,
            activeTrackColor: amber,
          ),
        ),
      ],
    ),
  );
}

class DesktopPreviewPanel extends StatelessWidget {
  final VoidCallback? onKeyboard;
  const DesktopPreviewPanel({
    this.onKeyboard,
    required this.client,
    this.onConnectForScreen,
    super.key,
  });

  final RemoteLinkInputClient client;
  final VoidCallback? onConnectForScreen;

  void _feedback(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: client.screenStatus,
    builder: (context, status, _) {
      final sharing = client.connected && client.screenShareActive.value;
      final requested =
          client is ScreenRequestState &&
          (client as ScreenRequestState).screenRequested;
      final colors = Theme.of(context).colorScheme;
      final renderer = client.screenRenderer;
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: ColoredBox(
          color: sharing ? Colors.black : colors.surfaceContainer,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (sharing && renderer != null) RTCVideoView(renderer),
              if (sharing && renderer != null)
                Positioned(
                  top: 4,
                  left: 4,
                  child: IconButton.filledTonal(
                    tooltip: 'Open full screen',
                    icon: const Icon(Icons.fullscreen),
                    onPressed: () {
                      if (!client.connected ||
                          !client.screenShareActive.value) {
                        return;
                      }
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => LiveDesktop(
                            client: client,
                            renderer: renderer,
                            keyboard: onKeyboard,
                          ),
                        ),
                      );
                    },
                  ),
                )
              else
                Center(
                  child: TextButton.icon(
                    icon: Icon(
                      client.supportsScreenShare
                          ? Icons.cast
                          : Icons.monitor_outlined,
                    ),
                    label: Text(
                      !client.supportsScreenShare && onConnectForScreen != null
                          ? 'Connect for screen sharing'
                          : status,
                    ),
                    onPressed:
                        !client.connected ||
                            (!client.supportsScreenShare &&
                                onConnectForScreen == null) ||
                            requested
                        ? null
                        : () {
                            if (!client.supportsScreenShare) {
                              final connect = onConnectForScreen;
                              if (connect != null) {
                                connect();
                              } else {
                                _feedback(
                                  context,
                                  'Set up remote access on Windows to share the screen.',
                                );
                              }
                            } else {
                              _feedback(
                                context,
                                client.requestScreenShare()
                                    ? 'On your PC, choose Share entire desktop, then Entire Screen for touch.'
                                    : 'Could not reach the PC. Refresh the connection and try again.',
                              );
                            }
                          },
                  ),
                ),
              if (sharing || requested)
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
    required this.onWake,
    super.key,
  });

  final RemoteLinkInputClient? client;
  final VoidCallback onSleepAccepted;
  final VoidCallback onWake;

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
    if (confirmed != true ||
        !mounted ||
        widget.client?.connected != true ||
        widget.client?.supportsSleep != true) {
      return;
    }

    setState(() => _sending = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final accepted = await widget.client?.requestSleep() ?? false;
    if (!mounted) return;
    setState(() => _sending = false);
    if (accepted) {
      navigator.pop();
      widget.onSleepAccepted();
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
              leading: const Icon(Icons.power_settings_new),
              title: const Text('Wake PC'),
              subtitle: const Text(
                'Wake over the local network using the PC’s MAC address.',
              ),
              onTap: () {
                Navigator.pop(context);
                widget.onWake();
              },
              trailing: const Icon(Icons.chevron_right),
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
    this.showWheel = false,
    super.key,
  });

  final bool showWheel;

  final RemoteLinkInputClient client;
  final double sensitivity;

  @override
  State<Touchpad> createState() => _TouchpadState();
}

class _TouchpadState extends State<Touchpad> {
  double _span = 0;
  Offset _center = Offset.zero;
  bool? _pinching;
  Offset _startA = Offset.zero, _startB = Offset.zero;
  bool _multi = false;
  int _lastZoom = -100;

  final Map<int, Offset> _pointers = {};
  Timer? _frame;
  Timer? _holdTimer;
  bool _dragging = false, _dragSent = false;
  int _lastDragHeartbeat = 0;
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
  }

  void _startFrames() {
    _lastFrameMicros = _frameClock.elapsedMicroseconds;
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
    _pointers.clear();
    _holdTimer?.cancel();
    _endDrag();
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
      _dragSent = false;
      return;
    }
    final dx = _moveX.truncate().clamp(-512, 512);
    final dy = _moveY.truncate().clamp(-512, 512);
    if (dx != 0 || dy != 0) {
      // Drag and its end must share the reliable, ordered control channel.
      final sent = widget.client.send(_dragging ? 'drag' : 'move', {
        'dx': dx,
        'dy': dy,
      });
      if (_dragging && sent) {
        _dragSent = true;
        _lastDragHeartbeat = _frameClock.elapsedMilliseconds;
      }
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
    if (_dragging &&
        _dragSent &&
        _frameClock.elapsedMilliseconds - _lastDragHeartbeat >= 2000) {
      if (widget.client.send('drag', {'dx': 0, 'dy': 0})) {
        _lastDragHeartbeat = _frameClock.elapsedMilliseconds;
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
      _startFrames();
      _multi = false;
      _tapCandidate = true;
      _downAt = DateTime.now();
      _downPosition = event.localPosition;
      _holdTimer?.cancel();
      final client = widget.client;
      if (client is DragInputCapability && client.supportsDrag) {
        _holdTimer = Timer(const Duration(milliseconds: 500), () {
          if (!mounted || _pointers.length != 1 || !_tapCandidate) return;
          setState(() {
            _dragging = true;
            _tapCandidate = false;
          });
        });
      }
    } else {
      _holdTimer?.cancel();
      if (_dragging) {
        _flush();
        _endDrag();
        setState(() {});
      }
      _tapCandidate = false;
      _moveX = _moveY = 0;
    }
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 2) {
      _multi = true;
      _pinching = null;
      _startA = _pointers.values.first;
      _startB = _pointers.values.last;
      _wheelX = _wheelY = 0;
      _center = (_pointers.values.first + _pointers.values.last) / 2;
      _span = (_pointers.values.first - _pointers.values.last).distance;
    }
  }

  void _move(PointerMoveEvent event) {
    final previous = _pointers[event.pointer];
    if (previous == null) return;
    var delta = event.localPosition - previous;
    _pointers[event.pointer] = event.localPosition;
    final startMove =
        _tapCandidate &&
        _downPosition != null &&
        (event.localPosition - _downPosition!).distance > 5;
    if (startMove) {
      // Preserve the small samples used to distinguish a tap from a swipe.
      delta = event.localPosition - _downPosition!;
      _tapCandidate = false;
      _holdTimer?.cancel();
    }
    if (_pointers.length == 2) {
      final a = _pointers.values.first;
      final b = _pointers.values.last;
      final span = (a - b).distance;
      final center = (a + b) / 2;
      final drift = center - _center;
      final spread = span - _span;
      // Lock once per gesture so a pinch cannot also scroll the document.
      if (_pinching == null) {
        if (drift.distance < 7 && spread.abs() < 14) return;
        if ((a == _startA || b == _startB) &&
            spread.abs() < 32 &&
            drift.distance < 20) {
          return;
        }
        _pinching = spread.abs() > drift.distance * 1.4;
      }
      if (_pinching!) {
        final now = _frameClock.elapsedMilliseconds;
        if (spread.abs() >= max(14, _span * .12) && now - _lastZoom >= 100) {
          widget.client.send('key', {
            'key': spread > 0 ? 'Ctrl+Plus' : 'Ctrl+Minus',
          });
          _span = span;
          _lastZoom = now;
        }
      } else {
        _wheelX -= drift.dx;
        _wheelY += drift.dy;
        _center = center;
      }
    } else if (_pointers.length == 1 && !_tapCandidate && !_multi) {
      widget.client.recordPointerSample();
      _samplesSinceFlush++;
      _moveX += delta.dx * widget.sensitivity;
      _moveY += delta.dy * widget.sensitivity;
      if (startMove) _flush();
    }
  }

  void _up(PointerUpEvent event) {
    if (!mounted || !_pointers.containsKey(event.pointer)) return;
    _holdTimer?.cancel();
    _flush();
    _pointers.remove(event.pointer);
    if (_pointers.isEmpty) _frame?.cancel();
    if (_dragging) {
      _endDrag();
      setState(() {});
    }
    if (_tapCandidate &&
        _downAt != null &&
        DateTime.now().difference(_downAt!) <
            const Duration(milliseconds: 350)) {
      widget.client.send('click', {'button': 'left'});
    }
    _tapCandidate = false;
  }

  void _cancel(PointerCancelEvent event) {
    _holdTimer?.cancel();
    if (_dragging) {
      _endDrag();
      setState(() {});
    }
    _pointers.remove(event.pointer);
    if (_pointers.isEmpty) _frame?.cancel();
    _tapCandidate = false;
    _moveX = _moveY = _wheelX = _wheelY = 0;
    _samplesSinceFlush = 0;
  }

  void _endDrag() {
    if (_dragSent && widget.client.connected) {
      widget.client.send('drag-end');
    }
    _dragging = false;
    _dragSent = false;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _cancel,
          child: PadFace(
            child: LayoutBuilder(
              builder: (_, box) => Stack(
                fit: StackFit.expand,
                children: [
                  if (box.maxHeight > 110)
                    const Center(
                      child: CustomPaint(
                        size: Size.square(34),
                        painter: _Reticle(),
                      ),
                    ),
                  if (box.maxHeight > 180 && !widget.showWheel)
                    Positioned(
                      bottom: 18,
                      left: 10,
                      right: 10,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _dragging
                              ? 'Dragging'
                              : widget.client is DragInputCapability &&
                                    (widget.client as DragInputCapability)
                                        .supportsDrag
                              ? 'Hold to drag · Two fingers to scroll'
                              : 'Two fingers to scroll',
                          style: const TextStyle(
                            color: frost,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (widget.showWheel)
          Positioned.fill(
            left: 8,
            child: Align(
              alignment: Alignment.centerLeft,
              child: ScrollWheel(
                onScroll: (steps) {
                  if (widget.client.connected &&
                      widget.client.send('scroll', {'x': 0, 'y': steps})) {
                    unawaited(_wheelTick());
                  }
                },
              ),
            ),
          ),
      ],
    );
  }
}
