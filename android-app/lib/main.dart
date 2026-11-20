import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/device_identity.dart';
import 'core/lan_client.dart';
import 'core/pairing_link.dart';
import 'core/remote_webrtc_client.dart';
import 'core/trusted_pc_store.dart';
import 'features/control/control_widgets.dart';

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
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: const Color(0xFF69E5DA),
            brightness: Brightness.dark,
          ).copyWith(
            surface: const Color(0xFF10151D),
            surfaceContainer: const Color(0xFF1A222E),
            surfaceContainerHigh: const Color(0xFF242F3D),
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

class _RemoteLinkHomeState extends State<RemoteLinkHome>
    with WidgetsBindingObserver {
  final _linkInput = TextEditingController();
  final _textInput = TextEditingController();
  final _trustedPcStore = TrustedPcStore();
  RemoteLinkInputClient? _client;
  List<TrustedPc> _trustedPcs = [];
  String _status = 'Scan the temporary pairing QR shown on your PC.';
  bool _connected = false;
  bool _busy = false;
  bool _manual = false;
  bool _loadingDevices = true;
  String? _storageError;
  bool _autoReconnectEnabled = true;
  String? _selectedPcId;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  double _sensitivity = 1;
  int _connectionGeneration = 0;

  TrustedPc? get _selectedPc {
    for (final device in _trustedPcs) {
      if (device.id == _selectedPcId) return device;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadTrustedPcs());
  }

  Future<void> _loadTrustedPcs() async {
    if (mounted) setState(() => _loadingDevices = true);
    try {
      await _trustedPcStore.open();
      final devices = await _trustedPcStore.load();
      final savedSelection = await _trustedPcStore.lastSelectedId();
      final selectedId = devices.any((device) => device.id == savedSelection)
          ? savedSelection
          : devices.length == 1
          ? devices.single.id
          : null;
      if (selectedId != null && selectedId != savedSelection) {
        await _trustedPcStore.select(selectedId);
      }
      if (mounted) {
        setState(() {
          _trustedPcs = devices;
          _selectedPcId = selectedId;
          _loadingDevices = false;
          _storageError = null;
        });
        final selected = devices.where((device) => device.id == selectedId);
        if (selected.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _autoReconnectEnabled) {
              unawaited(_connectTrusted(selected.first, automatic: true));
            }
          });
        }
      }
    } catch (error) {
      if (mounted) {
        final rawCode = error is PlatformException
            ? error.code
            : error.runtimeType.toString();
        final safeCode = rawCode.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
        setState(() {
          _loadingDevices = false;
          _storageError = safeCode.length > 40
              ? safeCode.substring(0, 40)
              : safeCode;
          _status = 'Could not open saved devices. Your pairing has been kept.';
        });
      }
    }
  }

  Future<void> _startFreshPairing() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Set up this phone again?'),
        content: const Text(
          'RemoteLink cannot read the previous phone identity. This will create new secure storage and require a fresh QR and Windows approval. The old encrypted record will be kept on this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Set up again'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _trustedPcStore.startFreshAfterConfirmation();
      if (!mounted) return;
      setState(() {
        _trustedPcs = [];
        _selectedPcId = null;
        _storageError = null;
        _status = 'Secure storage is ready. Scan a fresh PC pairing QR.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _status = 'New secure storage could not be opened. Check your phone security settings.',
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed ||
        !_autoReconnectEnabled ||
        _selectedPcId == null) {
      return;
    }
    final selected = _trustedPcs.where((device) => device.id == _selectedPcId);
    if (selected.isNotEmpty &&
        !_busy &&
        (!_connected || _client?.connected != true)) {
      if (_connected && mounted) setState(() => _connected = false);
      _scheduleReconnect(selected.first, immediate: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reconnectTimer?.cancel();
    _linkInput.dispose();
    _textInput.dispose();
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
    final generation = ++_connectionGeneration;
    TrustedPc? pairedDevice;
    final client = RemoteLinkLanClient(
      link,
      onStatus: (message) {
        if (!mounted || generation != _connectionGeneration) return;
        final disconnected = _looksDisconnected(message);
        setState(() {
          if (disconnected) _connected = false;
          _status = disconnected && _autoReconnectEnabled
              ? 'Connection interrupted · reconnecting automatically'
              : message;
        });
        if (disconnected && pairedDevice != null) {
          _scheduleReconnect(pairedDevice);
        }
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
        pairedDevice = record;
        final devices = [..._trustedPcs.where((d) => d.id != deviceId), record];
        await _trustedPcStore.save(devices);
        await _trustedPcStore.select(deviceId);
        if (mounted) {
          setState(() {
            _trustedPcs = devices;
            _selectedPcId = deviceId;
          });
        }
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

  Future<void> _connectTrusted(
    TrustedPc device, {
    bool automatic = false,
    bool refresh = false,
  }) async {
    if (_busy || (_connected && !refresh)) return;
    final generation = ++_connectionGeneration;
    _reconnectTimer?.cancel();
    if (!automatic) {
      _autoReconnectEnabled = true;
      _reconnectAttempt = 0;
      _selectedPcId = device.id;
      unawaited(_trustedPcStore.select(device.id));
    }
    final origin = Uri.tryParse(device.origin);
    if (origin == null || origin.scheme != 'https') {
      setState(
        () =>
            _status = 'Saved PC details are invalid. Forget it and pair again.',
      );
      return;
    }
    final previous = _client;
    setState(() {
      _client = null;
      _connected = false;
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
      if (!mounted || generation != _connectionGeneration) return;
      if (message.startsWith('Desktop sharing')) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
        return;
      }
      final disconnected = _looksDisconnected(message);
      setState(() {
        if (disconnected) _connected = false;
        _status = disconnected && _autoReconnectEnabled
            ? 'Connection interrupted · reconnecting automatically'
            : message;
      });
      if (disconnected) _scheduleReconnect(device);
    }

    final RemoteLinkInputClient client =
        device.remoteOrigin != null &&
            device.remotePcId != null &&
            device.remotePcKey != null
        ? RemoteLinkRemoteClient(device, onStatus: onStatus)
        : RemoteLinkLanClient(link, onStatus: onStatus);
    try {
      if (previous != null) await previous.close();
      if (!mounted) return;
      _client = client;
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
      if (_client?.connected != true) {
        throw const SocketException(
          'The control session closed during connection.',
        );
      }
      if (mounted) {
        setState(() {
          _connected = true;
          _selectedPcId = device.id;
          _status = 'Connected to ${device.name}.';
        });
        _reconnectAttempt = 0;
        unawaited(_trustedPcStore.select(device.id));
      }
    } catch (error) {
      await (_client ?? client).close();
      final errorText = error.toString();
      final unauthorized =
          error is HttpException && error.message.contains('401');
      if (mounted) {
        setState(() {
          _client = null;
          _status = unauthorized
              ? 'Approval was rejected. Check this phone in Approved Devices on Windows.'
              : errorText.contains('423')
              ? '${device.name} is paused. Resume RemoteLink on Windows and try again.'
              : 'Could not connect to ${device.name}: $error';
        });
      }
      if (!unauthorized && !errorText.contains('423')) {
        _scheduleReconnect(device);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _looksDisconnected(String message) =>
      message.contains('stopped responding') ||
      message.contains('connection was interrupted') ||
      message.contains('channel closed') ||
      message.contains('signaling connection failed') ||
      message.contains('Disconnected from PC') ||
      message.contains('Control link timed out') ||
      message.contains('Control link failed');

  void _scheduleReconnect(TrustedPc device, {bool immediate = false}) {
    if (!_autoReconnectEnabled ||
        _selectedPcId != device.id ||
        _trustedPcs.every((saved) => saved.id != device.id)) {
      return;
    }
    if (_reconnectTimer?.isActive == true) return;
    const delays = [2, 4, 8, 15, 30];
    final seconds = immediate
        ? 0
        : delays[_reconnectAttempt.clamp(0, delays.length - 1).toInt()];
    if (!immediate && _reconnectAttempt < delays.length - 1) {
      _reconnectAttempt++;
    }
    if (mounted && seconds > 0) {
      setState(() => _status = 'PC unavailable · retrying in ${seconds}s');
    }
    _reconnectTimer = Timer(Duration(seconds: seconds), () async {
      _reconnectTimer = null;
      if (!mounted || !_autoReconnectEnabled || _connected) return;
      if (_busy) {
        _scheduleReconnect(device);
        return;
      }
      await _connectTrusted(device, automatic: true);
    });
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
      if (_selectedPcId == device.id) {
        _selectedPcId = null;
        _autoReconnectEnabled = false;
        _reconnectTimer?.cancel();
      }
      setState(() {
        _trustedPcs = _trustedPcs.where((d) => d.id != device.id).toList();
        _status = 'Removed from this phone. Revoke phone access on Windows to block it there.';
      });
    }
  }

  Future<void> _disconnect() async {
    if (_busy) return;
    ++_connectionGeneration;
    _autoReconnectEnabled = false;
    _reconnectTimer?.cancel();
    final client = _client;
    setState(() {
      _client = null;
      _connected = false;
      _busy = true;
    });
    try {
      await client?.close();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = _trustedPcs.isEmpty
              ? 'Disconnected. Scan a fresh pairing QR to reconnect.'
              : 'Disconnected. Select a saved PC to reconnect.';
        });
      }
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
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => PowerMenu(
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

  void _refreshConnection() {
    final device = _selectedPc;
    if (device == null || _busy) return;
    unawaited(_connectTrusted(device, refresh: true));
  }

  Future<void> _openDetails() async {
    final client = _client;
    if (client == null) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: .76,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              Text(
                'Connection details',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              ConnectionDiagnostics(key: ObjectKey(client), client: client),
            ],
          ),
        ),
      ),
    );
  }

  void _openControlsMenu() {
    final navigator = Navigator.of(context);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Pointer sensitivity'),
              subtitle: StatefulBuilder(
                builder: (context, updateSheet) => Slider(
                  label: _sensitivity.toStringAsFixed(1),
                  value: _sensitivity,
                  min: .5,
                  max: 2.5,
                  onChanged: (value) {
                    setState(() => _sensitivity = value);
                    updateSheet(() {});
                  },
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Connection details'),
              onTap: () {
                navigator.pop();
                unawaited(_openDetails());
              },
            ),
            ListTile(
              leading: const Icon(Icons.link_off),
              title: const Text('Disconnect'),
              onTap: () {
                navigator.pop();
                unawaited(_disconnect());
              },
            ),
          ],
        ),
      ),
    );
  }

  void _openKeyboard() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: FractionallySizedBox(
            heightFactor: .55,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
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
                      tooltip: 'Send text',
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
                      for (var number = 1; number <= 12; number++) 'F$number',
                    ])
                      TextButton(
                        onPressed: () => _send('key', {'key': key}),
                        child: Text(key),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: _connected
          ? IconButton(
              tooltip: 'Controls menu',
              onPressed: _openControlsMenu,
              icon: const Icon(Icons.menu),
            )
          : null,
      title: const Row(
        children: [
          Icon(Icons.link, color: Color(0xFF69E5DA)),
          SizedBox(width: 8),
          Flexible(child: Text('RemoteLink', overflow: TextOverflow.ellipsis)),
        ],
      ),
      actions: [
        if (_selectedPc != null)
          IconButton(
            tooltip: 'Refresh connection',
            onPressed: _busy ? null : _refreshConnection,
            icon: const Icon(Icons.refresh),
          ),
      ],
    ),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_connected)
              ConnectionStatusBanner(
                status: _status,
                connected: _connected,
                busy: _busy,
              ),
            if (!_connected) const SizedBox(height: 12),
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
                      if (_storageError != null) ...[
                        Text('Secure storage error: $_storageError'),
                        OutlinedButton.icon(
                          onPressed: _loadingDevices
                              ? null
                              : () => unawaited(_loadTrustedPcs()),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry saved devices'),
                        ),
                        TextButton(
                          onPressed: _startFreshPairing,
                          child: const Text('Set up this phone again'),
                        ),
                      ],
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
                              subtitle: const Text(
                                'Saved securely on this phone',
                              ),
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
                child: ControlSurface(
                  client: _client!,
                  pcName: _selectedPc?.name ?? 'Paired PC',
                  sensitivity: _sensitivity,
                  onPower: _openPowerMenu,
                  onLeftClick: () => _send('click', {'button': 'left'}),
                  onRightClick: () => _send('click', {'button': 'right'}),
                  onKeyboard: _openKeyboard,
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
