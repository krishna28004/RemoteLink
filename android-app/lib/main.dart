import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'core/device_identity.dart';
import 'core/lan_client.dart';
import 'core/pairing_link.dart';
import 'core/remote_webrtc_client.dart';
import 'core/trusted_pc_store.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RemoteLinkApp());
}

class RemoteLinkApp extends StatelessWidget {
  const RemoteLinkApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'RemoteLink',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF80D6B4),
        brightness: Brightness.dark,
      ),
    ),
    home: const RemoteLinkHome(),
  );
}

class RemoteLinkHome extends StatefulWidget {
  const RemoteLinkHome({super.key});

  @override
  State<RemoteLinkHome> createState() => _RemoteLinkHomeState();
}

class _RemoteLinkHomeState extends State<RemoteLinkHome> {
  final _linkInput = TextEditingController();
  final _textInput = TextEditingController();
  final _keyboardKey = GlobalKey();
  final _keyboardController = ExpansibleController();
  final _trustedPcStore = TrustedPcStore();
  RemoteLinkInputClient? _client;
  List<TrustedPc> _trustedPcs = [];
  String _status = 'Scan the temporary pairing QR shown on your PC.';
  bool _connected = false;
  bool _busy = false;
  bool _manual = false;
  bool _loadingDevices = true;
  double _sensitivity = 1;

  @override
  void initState() {
    super.initState();
    unawaited(_loadTrustedPcs());
  }

  Future<void> _loadTrustedPcs() async {
    try {
      final devices = await _trustedPcStore.load();
      if (mounted) {
        setState(() {
          _trustedPcs = devices;
          _loadingDevices = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingDevices = false;
          _status = 'Could not open the phone’s secure device storage.';
        });
      }
    }
  }

  @override
  void dispose() {
    _linkInput.dispose();
    _textInput.dispose();
    _keyboardController.dispose();
    final client = _client;
    if (client != null) unawaited(client.close());
    super.dispose();
  }

  Future<void> _scan() async {
    final value = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const ScanPage()));
    if (value != null && mounted) unawaited(_pair(value));
  }

  Future<void> _pair(String value) async {
    if (_busy) return;
    PairingLink link;
    try {
      link = PairingLink.parse(value);
    } on FormatException catch (error) {
      setState(() => _status = error.message);
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Connecting to ${link.origin.host}…';
    });
    final client = RemoteLinkLanClient(
      link,
      onStatus: (message) {
        if (mounted) setState(() => _status = message);
      },
    );
    _client = client;
    try {
      await client.pair();
      var remembered = false;
      try {
        final identity = PhoneDeviceIdentity.create();
        final deviceId = await client.registerPhone(
          name: 'RemoteLink phone',
          publicKey: identity.publicKey,
        );
        final certificatePem = link.trustedCertificatePem;
        final record = TrustedPc(
          id: deviceId,
          name: link.origin.host,
          origin: link.origin.toString(),
          certificatePem: certificatePem == null
              ? null
              : utf8.decode(certificatePem),
          privateScalarHex: identity.privateScalarHex,
          remoteOrigin: link.remoteOrigin,
          remotePcId: link.remotePcId,
          remotePcKey: link.remotePcKey,
          phonePublicKey: identity.publicKey,
        );
        final devices = [..._trustedPcs.where((d) => d.id != deviceId), record];
        await _trustedPcStore.save(devices);
        if (mounted) setState(() => _trustedPcs = devices);
        remembered = true;
      } catch (error) {
        if (mounted) {
          setState(
            () => _status =
                'Pairing approved, but this PC could not be saved securely: $error',
          );
        }
      }
      await client.connect();
      if (mounted) {
        setState(() {
          _connected = true;
          _status = remembered
              ? 'Connected to ${link.origin.host}.'
              : 'Connected for this session. Pair this phone again to save it.';
        });
      }
    } catch (error) {
      await client.close();
      if (mounted) {
        setState(() {
          _client = null;
          _status = error.toString().contains('CERTIFICATE_VERIFY_FAILED')
              ? (link.trustedCertificatePem != null
                    ? 'The PC certificate did not match this QR. Restart the latest RemoteLink tray on Windows and scan a fresh pairing QR.'
                    : 'Secure certificate validation failed. Check the PC address and scan a fresh pairing QR.')
              : 'Connection failed: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectTrusted(TrustedPc device) async {
    if (_busy || _connected) return;
    final origin = Uri.tryParse(device.origin);
    if (origin == null || origin.scheme != 'https') {
      setState(
        () =>
            _status = 'Saved PC details are invalid. Forget it and pair again.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Signing in to ${device.name}…';
    });
    final link = PairingLink.trusted(
      origin: origin,
      trustedCertificatePem: device.certificatePem == null
          ? null
          : utf8.encode(device.certificatePem!),
    );
    void onStatus(String message) {
      if (mounted) setState(() => _status = message);
    }

    final RemoteLinkInputClient client =
        device.remoteOrigin != null &&
            device.remotePcId != null &&
            device.remotePcKey != null
        ? RemoteLinkRemoteClient(device, onStatus: onStatus)
        : RemoteLinkLanClient(link, onStatus: onStatus);
    _client = client;
    try {
      if (client is RemoteLinkRemoteClient) {
        try {
          await client.connect();
        } on SocketException {
          await client.close();
          await _connectLanFallback(device, link, onStatus);
        } on TimeoutException {
          await client.close();
          await _connectLanFallback(device, link, onStatus);
        } on HttpException {
          await client.close();
          await _connectLanFallback(device, link, onStatus);
        }
      } else if (client is RemoteLinkLanClient) {
        await client.authenticateDevice(
          id: device.id,
          signChallenge: (nonce) => PhoneDeviceIdentity.signChallenge(
            device.privateScalarHex,
            '${device.id}:$nonce',
          ),
        );
        await client.connect();
      }
      if (mounted) {
        setState(() {
          _connected = true;
          _status = 'Connected to ${device.name}.';
        });
      }
    } catch (error) {
      await client.close();
      final errorText = error.toString();
      final revoked = errorText.contains('401');
      if (revoked) {
        await _trustedPcStore.forget(device.id);
      }
      if (mounted) {
        setState(() {
          _client = null;
          if (revoked) {
            _trustedPcs = _trustedPcs.where((d) => d.id != device.id).toList();
          }
          _status = revoked
              ? 'This phone is no longer approved on ${device.name}. Approve it again from Windows.'
              : errorText.contains('423')
              ? '${device.name} is paused. Resume RemoteLink on Windows and try again.'
              : 'Could not connect to ${device.name}: $error';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectLanFallback(
    TrustedPc device,
    PairingLink link,
    void Function(String) onStatus,
  ) async {
    onStatus('Remote connection unavailable; trying the saved LAN connection…');
    final lan = RemoteLinkLanClient(link, onStatus: onStatus);
    _client = lan;
    try {
      await lan.authenticateDevice(
        id: device.id,
        signChallenge: (nonce) => PhoneDeviceIdentity.signChallenge(
          device.privateScalarHex,
          '${device.id}:$nonce',
        ),
      );
      await lan.connect();
    } catch (_) {
      await lan.close();
      rethrow;
    }
  }

  Future<void> _forget(TrustedPc device) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Forget this PC?'),
        content: Text(
          'Remove ${device.name} and its saved phone credential from this Android app? Access approval on Windows must be revoked separately from the RemoteLink tray.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await _trustedPcStore.forget(device.id);
    if (mounted) {
      setState(() {
        _trustedPcs = _trustedPcs.where((d) => d.id != device.id).toList();
        _status = 'Removed from this phone. Revoke phone access on Windows to block it there.';
      });
    }
  }

  Future<void> _disconnect() async {
    final client = _client;
    _client = null;
    if (client != null) await client.close();
    if (mounted) {
      setState(() {
        _connected = false;
        _status = _trustedPcs.isEmpty
            ? 'Disconnected. Scan a fresh pairing QR to reconnect.'
            : 'Disconnected. Select a saved PC to reconnect.';
      });
    }
  }

  void _send(String type, Map<String, Object?> fields) {
    if (_client?.send(type, fields) != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Input was not sent. Check the connection.'),
        ),
      );
    }
  }

  void _sendText() {
    final value = _textInput.text;
    if (value.isEmpty) return;
    if (value.length > 256 || value.runes.any((r) => r < 32 || r == 127)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Use up to 256 characters without line breaks.'),
        ),
      );
      return;
    }
    if (_client?.send('text', {'text': value}) == true) _textInput.clear();
  }

  void _openPowerMenu() {
    final client = _client;
    if (client == null) return;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => _PowerMenu(
        client: client,
        onSleepAccepted: () {
          if (!mounted) return;
          setState(() {
            _connected = false;
            _status = 'Sleep request accepted. PC is going to sleep…';
          });
        },
      ),
    );
  }

  void _openKeyboard() {
    _keyboardController.expand();
    final tileContext = _keyboardKey.currentContext;
    if (tileContext != null) {
      unawaited(
        Scrollable.ensureVisible(
          tileContext,
          duration: const Duration(milliseconds: 180),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('RemoteLink'),
      actions: [
        if (_connected)
          IconButton(
            tooltip: 'PC power controls',
            onPressed: _openPowerMenu,
            icon: const Icon(Icons.power_settings_new),
          ),
      ],
    ),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_status, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            if (!_connected) ...[
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_loadingDevices)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      if (_trustedPcs.isNotEmpty) ...[
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'My PCs',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ..._trustedPcs.map(
                          (device) => Card(
                            child: ListTile(
                              leading: const Icon(Icons.computer),
                              title: Text(device.name),
                              subtitle: Text(device.origin),
                              onTap: _busy
                                  ? null
                                  : () => unawaited(_connectTrusted(device)),
                              trailing: IconButton(
                                tooltip: 'Forget this PC',
                                onPressed: _busy
                                    ? null
                                    : () => unawaited(_forget(device)),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      const SizedBox(height: 16),
                      const Icon(Icons.mouse_outlined, size: 72),
                      const SizedBox(height: 16),
                      const Text(
                        'Your phone. Your PC.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: _busy ? null : _scan,
                        icon: const Icon(Icons.qr_code_scanner),
                        label: const Text('Scan PC pairing QR'),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() => _manual = !_manual),
                        child: Text(
                          _manual ? 'Hide link entry' : 'Enter link manually',
                        ),
                      ),
                      if (_manual) ...[
                        TextField(
                          controller: _linkInput,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'Full pairing link',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => unawaited(_pair(_linkInput.text)),
                          child: const Text('Connect'),
                        ),
                      ],
                      const SizedBox(height: 16),
                      const Text(
                        'First pairing requires approval on your awake PC.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ] else ...[
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 16),
                  children: [
                    DesktopPreviewPanel(client: _client!),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 210,
                      child: Touchpad(
                        client: _client!,
                        sensitivity: _sensitivity,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonal(
                            onPressed: () => _send('click', {'button': 'left'}),
                            child: const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.mouse_outlined),
                                SizedBox(height: 4),
                                Text('Left click'),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.tonal(
                            onPressed: () =>
                                _send('click', {'button': 'right'}),
                            child: const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.ads_click_outlined),
                                SizedBox(height: 4),
                                Text('Right click'),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.tonal(
                            onPressed: _openKeyboard,
                            child: const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.keyboard_outlined),
                                SizedBox(height: 4),
                                Text('Keyboard'),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('Sensitivity'),
                        Expanded(
                          child: Slider(
                            value: _sensitivity,
                            min: 0.5,
                            max: 2.5,
                            onChanged: (value) =>
                                setState(() => _sensitivity = value),
                          ),
                        ),
                      ],
                    ),
                    ExpansionTile(
                      title: const Text('Connection diagnostics'),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: ConnectionDiagnostics(client: _client!),
                        ),
                      ],
                    ),
                    ExpansionTile(
                      key: _keyboardKey,
                      controller: _keyboardController,
                      title: const Text('Keyboard'),
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _textInput,
                                decoration: const InputDecoration(
                                  hintText: 'Text to send',
                                ),
                                onSubmitted: (_) => _sendText(),
                              ),
                            ),
                            IconButton(
                              onPressed: _sendText,
                              icon: const Icon(Icons.send),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final key in [
                              'Enter',
                              'Backspace',
                              'Escape',
                              'Tab',
                              'Delete',
                              'ArrowLeft',
                              'ArrowRight',
                              'ArrowUp',
                              'ArrowDown',
                              'Home',
                              'End',
                              'PageUp',
                              'PageDown',
                              for (var number = 1; number <= 12; number++)
                                'F$number',
                            ])
                              TextButton(
                                onPressed: () => _send('key', {'key': key}),
                                child: Text(key),
                              ),
                          ],
                        ),
                      ],
                    ),
                    TextButton.icon(
                      onPressed: () => unawaited(_disconnect()),
                      icon: const Icon(Icons.link_off),
                      label: const Text('Disconnect'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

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

class DesktopPreviewPanel extends StatelessWidget {
  const DesktopPreviewPanel({required this.client, super.key});

  final RemoteLinkInputClient client;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [colors.surfaceContainerHigh, colors.surfaceContainerLow],
          ),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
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
                    builder: (context, sharing, _) => DecoratedBox(
                      decoration: BoxDecoration(
                        color: sharing
                            ? colors.primaryContainer
                            : colors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Text(
                          sharing
                              ? 'LIVE'
                              : client.supportsScreenShare
                              ? 'READY'
                              : 'UNAVAILABLE',
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: ValueListenableBuilder<bool>(
                    valueListenable: client.screenShareActive,
                    builder: (context, sharing, _) {
                      final renderer = client.screenRenderer;
                      if (sharing && renderer != null) {
                        return RTCVideoView(renderer);
                      }
                      return Container(
                        width: double.infinity,
                        color: colors.surfaceContainerLow,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.desktop_windows_outlined,
                                size: 30, color: colors.onSurfaceVariant),
                            const SizedBox(height: 7),
                            Text(
                              client.supportsScreenShare
                                  ? 'Live desktop appears here'
                                  : 'Live view requires a RemoteLink WebRTC session',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 12,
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
                builder: (context, sharing, _) => SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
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
                    icon: Icon(sharing ? Icons.stop_screen_share : Icons.cast),
                    label: Text(sharing ? 'Stop screen sharing' : 'Request live screen'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PowerMenu extends StatefulWidget {
  const _PowerMenu({required this.client, required this.onSleepAccepted});

  final RemoteLinkInputClient client;
  final VoidCallback onSleepAccepted;

  @override
  State<_PowerMenu> createState() => _PowerMenuState();
}

class _PowerMenuState extends State<_PowerMenu> {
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
    final accepted = await widget.client.requestSleep();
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
              enabled: widget.client.supportsSleep && !_sending,
              onTap: widget.client.supportsSleep && !_sending ? _sleep : null,
              leading: Icon(Icons.bedtime_outlined, color: colors.primary),
              title: const Text('Sleep PC'),
              subtitle: Text(
                _sending
                    ? 'Waiting for the PC…'
                    : widget.client.supportsSleep
                    ? 'Ask Windows to sleep after confirmation.'
                    : 'Available on the local control connection only.',
              ),
              trailing: _sending
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : widget.client.supportsSleep
                  ? const Icon(Icons.chevron_right)
                  : const Icon(Icons.lock_outline),
            ),
            ListTile(
              enabled: false,
              leading: const Icon(Icons.power_settings_new),
              title: const Text('Wake PC'),
              subtitle: const Text('Wake-on-LAN is not configured.'),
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
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Theme.of(context).colorScheme.outline),
      ),
      child: const Text(
        'Touchpad\n\nMove • Tap to click • Two fingers to scroll',
        textAlign: TextAlign.center,
      ),
    ),
  );
}
