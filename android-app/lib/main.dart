import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'core/connection_diagnostics.dart';
import 'core/bluetooth.dart';
import 'core/device_identity.dart';
import 'core/connection_policy.dart';
import 'core/lan_client.dart';
import 'core/pairing_link.dart';
import 'core/remote_webrtc_client.dart';
import 'core/trusted_pc_store.dart';
import 'features/control/control_widgets.dart';
import 'features/control/air_mouse_page.dart';
import 'features/control/pad_style.dart';
import 'features/control/keyboard_sheet.dart';
import 'features/control/presentation_page.dart';
import 'features/control/wake_pc.dart';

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
      scaffoldBackgroundColor: graphite,
      appBarTheme: const AppBarTheme(
        backgroundColor: graphite,
        foregroundColor: frost,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -.5,
          color: frost,
        ),
      ),
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: amber,
            brightness: Brightness.dark,
          ).copyWith(
            primary: amber,
            onPrimary: graphite,
            surface: graphite,
            onSurface: frost,
            surfaceContainer: const Color(0xff252526),
            surfaceContainerHigh: charcoal,
            secondaryContainer: amber,
            onSecondaryContainer: graphite,
            surfaceContainerLow: const Color(0xff212122),
            surfaceContainerHighest: const Color(0xff404043),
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
  String _status = '';
  bool _connected = false;
  bool _busy = false;
  bool _connectingSaved = false;
  bool _manual = false;
  bool _loadingDevices = true;
  bool _autoReconnectEnabled = true;
  bool _foreground = true;
  String? _selectedPcId;
  Timer? _reconnectTimer;
  static const _networkChannel = MethodChannel('remotelink/network');
  int _reconnectAttempt = 0;
  double _sensitivity = 1;
  int _connectionGeneration = 0;
  final _diagnostics = ConnectionDiagnosticReport();

  void _updateDiagnostic(String stage, String value) =>
      _diagnostics.update(stage, value, _selectedPc);

  Future<void> _showConnectionDiagnostics() async {
    final network = await ConnectionDiagnosticReport.readNetwork();
    if (!mounted) return;
    _diagnostics.network = network;
    _updateDiagnostic('refresh', '');
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Connection diagnostics'),
        content: SingleChildScrollView(
          child: ValueListenableBuilder<String>(
            valueListenable: _diagnostics.report,
            builder: (_, report, _) => SelectableText(report),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: _diagnostics.report.value),
              );
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Diagnostics copied')),
                );
              }
            },
            child: const Text('Copy results'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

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
    _networkChannel.setMethodCallHandler((call) async {
      if (call.method == 'networkAvailable') _checkNetwork();
    });
    unawaited(_loadTrustedPcs());
  }

  Timer? _networkTimer;
  void _checkNetwork() {
    _networkTimer?.cancel();
    final generation = _connectionGeneration;
    _networkTimer = Timer(const Duration(milliseconds: 650), () async {
      final network = await ConnectionDiagnosticReport.readNetwork();
      final pc = _selectedPc;
      if (!mounted ||
          !_foreground ||
          !_autoReconnectEnabled ||
          generation != _connectionGeneration ||
          pc == null ||
          (_busy && !_connectingSaved)) {
        return;
      }
      final leaveLan = shouldLeaveLan(
        network: network,
        lan: _client is RemoteLinkLanClient,
        hasRemote:
            pc.remoteOrigin != null &&
            pc.remotePcId != null &&
            pc.remotePcKey != null,
      );
      if (leaveLan && _connectingSaved) {
        // The cellular default route cannot complete the old private LAN login.
        final stale = _client;
        final cancelled = ++_connectionGeneration;
        _client = null;
        await stale?.close();
        if (!mounted || cancelled != _connectionGeneration) return;
        setState(() {
          _busy = false;
          _connectingSaved = false;
          _connected = false;
        });
        if (!_foreground || !_autoReconnectEnabled) return;
      }
      if (_busy || (!leaveLan && _connected && _client?.connected == true)) {
        return;
      }
      await _connectTrusted(pc, automatic: true, refresh: true);
    });
  }

  Future<void> _loadTrustedPcs() async {
    try {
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _foreground = false;
      _reconnectTimer?.cancel();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      _checkNetwork();
    }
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
    ++_connectionGeneration;
    WidgetsBinding.instance.removeObserver(this);
    _networkChannel.setMethodCallHandler(null);
    _networkTimer?.cancel();
    _reconnectTimer?.cancel();
    _linkInput.dispose();
    _textInput.dispose();
    _diagnostics.report.dispose();
    final client = _client;
    if (client != null) unawaited(client.close());
    super.dispose();
  }

  Future<void> _scan() async {
    _pauseReconnect();
    final value = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const ScanPage()));
    if (value != null && mounted) unawaited(_pair(value));
  }

  void _pauseReconnect() {
    _autoReconnectEnabled = false;
    _reconnectTimer?.cancel();
  }

  Future<void> _pair(String value) async {
    if (_busy) return;
    _pauseReconnect();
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
          name: client.pcName ?? link.origin.host,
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
        pairedDevice = record;
        _autoReconnectEnabled = true;
        _reconnectAttempt = 0;
        _networkTimer?.cancel();
        await _trustedPcStore.select(deviceId);
        if (mounted) {
          setState(() {
            _trustedPcs = devices;
            _selectedPcId = deviceId;
          });
        }
        remembered = true;
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'This connection may not be remembered. Check My PCs before pairing again.',
              ),
            ),
          );
        }
      }
      await client.connect();
      if (!client.connected) {
        throw const SocketException('Control link closed.');
      }
      if (mounted && generation == _connectionGeneration) {
        setState(() {
          _connected = true;
          _status = remembered
              ? 'Connected to ${client.pcName ?? link.origin.host}.'
              : 'Connected for this session. Pair this phone again to save it.';
        });
      }
    } catch (error) {
      await client.close();
      if (mounted && generation == _connectionGeneration) {
        setState(() {
          _client = null;
          _status = _pairingErrorMessage(error);
        });
      }
    } finally {
      if (mounted && generation == _connectionGeneration) {
        setState(() => _busy = false);
      }
    }
    // The approved LAN session is already ready for control.
  }

  String _pairingErrorMessage(Object error) {
    if (error is TimeoutException) {
      return 'The PC did not answer the pairing request. Keep RemoteLink open on Windows and try again.';
    }
    if (error is SocketException) {
      final detail = error.message.toLowerCase();
      if (detail.contains('failed host lookup') ||
          detail.contains('no address associated')) {
        return 'The pairing address cannot be found. The PC may be offline or this QR uses an expired temporary link.';
      }
      return 'For first setup, join the same Wi-Fi router as the PC. The PC can also use Ethernet. Then scan again.';
    }
    if (error is HandshakeException ||
        error.toString().contains('CERTIFICATE_VERIFY_FAILED')) {
      return 'The PC certificate could not be verified. Restart RemoteLink on Windows and scan a fresh QR.';
    }
    if (error is HttpException) {
      final status = RegExp(r'HTTP (\d{3})')
          .firstMatch(error.message)
          ?.group(1);
      return switch (status) {
        '400' => 'This pairing QR is expired or already used. Generate a fresh QR on Windows.',
        '403' => 'The pairing request was rejected by Windows. Scan the current QR shown by the RemoteLink tray.',
        '429' => 'Too many pairing attempts. Wait a minute, then scan the current QR again.',
        '500' || '502' || '503' || '504' => 'The RemoteLink pairing service is temporarily unavailable. Keep the PC online and retry.',
        _ =>
          'RemoteLink rejected the pairing request (HTTP ${status ?? 'error'}). Check the QR and Windows status.',
      };
    }
    return 'Pairing could not finish. Keep RemoteLink open on Windows and retry with its current QR.';
  }

  Future<void> _connectTrusted(
    TrustedPc device, {
    bool automatic = false,
    bool refresh = false,
    bool preferScreenView = false,
  }) async {
    if (_busy || (_connected && !refresh)) return;
    final generation = ++_connectionGeneration;
    _reconnectTimer?.cancel();
    setState(() {
      _busy = true;
      _connectingSaved = true;
      _status = 'Looking for ${device.name}…';
    });
    _diagnostics.start(device);
    final network = await ConnectionDiagnosticReport.readNetwork();
    if (!mounted || generation != _connectionGeneration) return;
    if (!automatic) {
      _autoReconnectEnabled = true;
      _reconnectAttempt = 0;
      _selectedPcId = device.id;
      unawaited(_trustedPcStore.select(device.id));
    }
    _diagnostics.network = network;
    _diagnostics.update('refresh', '', device);
    final origin = Uri.tryParse(device.origin);
    if (origin == null || origin.scheme != 'https') {
      _diagnostics.update(
        'failure',
        'The saved PC address is invalid.',
        device,
      );
      setState(() {
        _busy = false;
        _connectingSaved = false;
        _status = 'Saved PC details are invalid. Open connection diagnostics.';
      });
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

    final hasRemote =
        device.remoteOrigin != null &&
        device.remotePcId != null &&
        device.remotePcKey != null;
    final routes = connectionRoutes(
      origin,
      hasPrivateCertificate: device.certificatePem != null,
      hasRemoteIdentity: hasRemote,
      preferScreenView: preferScreenView,
      onWifi: network.startsWith('Wi-Fi:'),
      onCellular: network.startsWith('Cellular:'),
    );
    RemoteLinkInputClient? candidate;
    try {
      if (previous != null) await previous.close();
      if (!mounted || generation != _connectionGeneration) return;
      if (routes.isEmpty) {
        if (!mounted || generation != _connectionGeneration) return;
        _updateDiagnostic(
          'failure',
          'Remote identity is missing for the saved PC.',
        );
        setState(
          () => _status =
              'Connect once on the PC’s Wi-Fi to set up remote access.',
        );
        return;
      }
      Object? lastError;
      for (final route in routes) {
        if (!mounted || generation != _connectionGeneration) return;
        final client = route == ConnectionRoute.remote
            ? RemoteLinkRemoteClient(
                device,
                onStatus: onStatus,
                onDiagnostic: (stage, value) {
                  if (mounted && generation == _connectionGeneration) {
                    _updateDiagnostic(stage, value);
                  }
                },
              )
            : RemoteLinkLanClient(link, onStatus: onStatus);
        candidate = client;
        try {
          _client = client;
          if (client is RemoteLinkRemoteClient) {
            await client.connect();
          } else if (client is RemoteLinkLanClient) {
            await client.authenticateDevice(
              id: device.id,
              signChallenge: (nonce) => PhoneDeviceIdentity.signChallenge(
                device.privateScalarHex,
                '${device.id}:$nonce',
              ),
            );
            var upgraded = device.withComputerName(client.pcName);
            if (!hasRemote && device.certificatePem != null) {
              try {
                upgraded = upgraded.withLanVerifiedRemote(
                  await client.remoteIdentity(),
                );
              } catch (_) {
                // Older companions can still provide local control.
              }
            }
            if (!identical(upgraded, device)) {
              try {
                if (!mounted || generation != _connectionGeneration) {
                  throw StateError('Connection changed.');
                }
                final updated = _trustedPcs
                    .map((d) => d.id == device.id ? upgraded : d)
                    .toList();
                await _trustedPcStore.save(updated);
                if (!mounted || generation != _connectionGeneration) {
                  throw StateError('Connection changed.');
                }
                setState(() => _trustedPcs = updated);
                device = upgraded;
                _updateDiagnostic('refresh', '');
              } catch (_) {
                // An older companion or a conflicting identity must not break LAN control.
              }
            }
            await client.connect();
          }
          if (!mounted || generation != _connectionGeneration) {
            await client.close();
            return;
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
            if (preferScreenView && !client.supportsScreenShare) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Screen sharing could not connect. PC controls are available.',
                  ),
                ),
              );
            }
          }
          return;
        } catch (error) {
          lastError = error;
          await client.close();
          if (!mounted || generation != _connectionGeneration) return;
          // Never downgrade to another transport after a 401/403/423. A revoked
          // or paused identity is terminal until the owner re-approves it.
          if (stopConnectionFallback(route, error)) rethrow;
        }
      }
      if (lastError != null) throw lastError;
    } catch (error) {
      if (!mounted || generation != _connectionGeneration) {
        await candidate?.close();
        return;
      }
      await (_client ?? candidate)?.close();
      if (!mounted || generation != _connectionGeneration) return;
      final statusCode = connectionHttpStatus(error);
      final terminalAuthorizationFailure =
          statusCode == 401 || statusCode == 403 || statusCode == 423;
      if (terminalAuthorizationFailure) {
        _autoReconnectEnabled = false;
        _reconnectTimer?.cancel();
      }
      if (mounted) {
        setState(() {
          _client = null;
          _status = statusCode == 401 || statusCode == 403
              ? 'Approval was rejected. Check this phone in Approved Devices on Windows.'
              : statusCode == 423
              ? '${device.name} is paused. Resume RemoteLink on Windows and try again.'
              : switch (error) {
                  RemoteConnectFailure.offline => 'PC offline. Keep Windows awake and RemoteLink open, then retry.',
                  RemoteConnectFailure.relayStarting => 'The backup connection is starting. Retrying automatically. No need to scan again.',
                  RemoteConnectFailure.noRelay => 'Your PC answered, but the direct connection failed and no relay is available. Use the PC’s Wi-Fi for now.',
                  RemoteConnectFailure.peerPath => 'The PC answered, but this network could not connect. Try another network.',
                  _ => 'Could not connect. Check that RemoteLink is open on the PC and retry.',
                };
        });
      }
      if (!terminalAuthorizationFailure) {
        _scheduleReconnect(device);
      }
    } finally {
      if (mounted && generation == _connectionGeneration) {
        setState(() {
          _busy = false;
          _connectingSaved = false;
        });
      }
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
    if (!_foreground ||
        !_autoReconnectEnabled ||
        _selectedPcId != device.id ||
        _trustedPcs.every((saved) => saved.id != device.id)) {
      return;
    }
    if (immediate) _reconnectTimer?.cancel();
    if (_reconnectTimer?.isActive == true) return;
    if (immediate) _reconnectAttempt = 0;
    final delay = immediate
        ? Duration.zero
        : reconnectDelay(_reconnectAttempt++, Random().nextDouble());
    _reconnectTimer = Timer(delay, () async {
      _reconnectTimer = null;
      if (!mounted || !_autoReconnectEnabled || _connected) return;
      if (_busy) {
        _scheduleReconnect(device);
        return;
      }
      final current = _selectedPc;
      if (current != null && current.id == device.id) {
        await _connectTrusted(current, automatic: true);
      }
    });
  }

  Future<void> _forget(TrustedPc device) async {
    _pauseReconnect();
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

  Future<void> _chooseConnectedPc() async {
    if (_busy) return;
    final selected = await showModalBottomSheet<TrustedPc>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('My PCs')),
            for (final pc in _trustedPcs)
              ListTile(
                leading: const Icon(Icons.laptop_mac_outlined),
                title: Text(pc.name),
                trailing: pc.id == _selectedPcId
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.pop(context, pc),
              ),
          ],
        ),
      ),
    );
    if (!mounted || selected == null || selected.id == _selectedPcId) return;
    await _disconnect();
    if (mounted) await _connectTrusted(selected);
  }

  Future<void> _disconnect() async {
    if (_busy && !_connectingSaved) return;
    _connectingSaved = false;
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

  void _openPowerMenu() {
    final client = _client;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => PowerMenu(
        client: client,
        onWake: () {
          final pc = _selectedPc;
          if (mounted && pc != null) unawaited(wakePc(this.context, pc.id));
        },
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

  Future<void> _openPresentationMode() async {
    final active = _client;
    if (active == null) return;
    if (active.presentationLaser.value) {
      await active.sendPresentation('pointer-off');
      if (!mounted || active != _client) return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => PresentationPage(
          pcName: _selectedPc?.name ?? 'Paired PC',
          sendAction: (action) async {
            final current = _client;
            if (current == null) {
              throw StateError(
                'The connection changed. Return to the control screen and reconnect.',
              );
            }
            return current.sendPresentation(action);
          },
          sendLaserPosition: (x, y) => _client?.sendLaserPosition(x, y),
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
              leading: const Icon(Icons.screen_rotation),
              title: const Text('Air Mouse'),
              subtitle: const Text('Move your phone and click with volume buttons'),
              onTap: () {
                navigator.pop();
                final client = _client;
                if (client == null || !client.connected || !mounted) return;
                unawaited(Navigator.of(this.context).push<void>(
                  MaterialPageRoute(builder: (_) => AirMousePage(client: client)),
                ));
              },
            ),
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
              leading: const Icon(Icons.slideshow),
              title: const Text('Presentation mode'),
              subtitle: const Text('PowerPoint, PDF and laser pointer'),
              onTap: () {
                navigator.pop();
                _openPresentationMode();
              },
            ),
            ListTile(
              leading: const Icon(Icons.power_settings_new),
              title: const Text('PC power'),
              onTap: () {
                navigator.pop();
                _openPowerMenu();
              },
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
    final client = _client;
    if (client == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => KeyboardSheet(
        draft: _textInput,
        send: (type, fields) =>
            mounted && identical(client, _client) && client.send(type, fields),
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
      title: const FittedBox(fit: BoxFit.scaleDown, child: Text('RemoteLink')),
      actions: [
        if (!_connected) const BluetoothButton(),
        if (!_connected)
          IconButton(
            tooltip: 'Connection diagnostics',
            onPressed: _showConnectionDiagnostics,
            icon: const Icon(Icons.monitor_heart_outlined),
          ),
        if (_connected)
          IconButton(
            tooltip: 'Presentation mode',
            onPressed: _openPresentationMode,
            icon: const Icon(Icons.slideshow),
          ),
        if (_selectedPc != null && !_connected)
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
            if (!_connected && _status.isNotEmpty)
              ConnectionStatusBanner(
                status: _status,
                connected: _connected,
                busy: _busy,
              ),
            if (!_connected &&
                (_connectingSaved || _reconnectTimer?.isActive == true))
              TextButton.icon(
                onPressed: _disconnect,
                icon: const Icon(Icons.close),
                label: const Text('Stop connecting'),
              ),
            if (!_connected && _status.isNotEmpty) const SizedBox(height: 12),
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
                              subtitle: Text(
                                device.remoteOrigin != null &&
                                        device.remotePcId != null &&
                                        device.remotePcKey != null
                                    ? 'Tap to connect'
                                    : 'Tap to connect on the PC’s Wi-Fi',
                              ),
                              onTap: _busy
                                  ? null
                                  : () => unawaited(_connectTrusted(device)),
                              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(
                                tooltip: 'Wake PC',
                                onPressed: () => unawaited(wakePc(context, device.id)),
                                icon: const Icon(Icons.power_settings_new),
                              ),
                              IconButton(
                                tooltip: 'Forget this PC',
                                onPressed: _busy
                                    ? null
                                    : () => unawaited(_forget(device)),
                                icon: const Icon(Icons.delete_outline),
                              )]),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (!_loadingDevices && _trustedPcs.isEmpty)
                        FirstPcSetup(onScan: _busy ? null : _scan),
                      if (_trustedPcs.isNotEmpty)
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _scan,
                          icon: const Icon(Icons.qr_code_scanner),
                          label: const Text('Scan a QR for another PC'),
                        ),
                      if (!_loadingDevices)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _pauseReconnect();
                                  _manual = !_manual;
                                }),
                          child: Text(
                            _manual
                                ? 'Hide link entry'
                                : 'Use a pairing link instead',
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
                          child: const Text('Pair with this PC'),
                        ),
                      ],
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
                  onConnectForScreen: _selectedPc?.remotePcKey != null && !_busy
                      ? () {
                          final pc = _selectedPc;
                          if (pc != null) {
                            unawaited(
                              _connectTrusted(
                                pc,
                                refresh: true,
                                preferScreenView: true,
                              ),
                            );
                          }
                        }
                      : null,
                  onLeftClick: () => _send('click', {'button': 'left'}),
                  onRightClick: () => _send('click', {'button': 'right'}),
                  onKeyboard: _openKeyboard,
                  onSelectPc: _chooseConnectedPc,
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
