import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/wake_on_lan.dart';

Future<void> wakePc(
  BuildContext context,
  String pcId, {
  required bool Function() allowed,
}) async {
  const storage = FlutterSecureStorage();
  final key = 'wake-mac-$pcId';
  final saved = await storage.read(key: key);
  if (!context.mounted || !allowed()) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => _WakeDialog(
      storage: storage,
      storageKey: key,
      saved: saved,
      allowed: allowed,
    ),
  );
}

class _WakeDialog extends StatefulWidget {
  const _WakeDialog({
    required this.storage,
    required this.storageKey,
    this.saved,
    required this.allowed,
  });
  final bool Function() allowed;
  final FlutterSecureStorage storage;
  final String storageKey;
  final String? saved;
  @override
  State<_WakeDialog> createState() => _WakeDialogState();
}

class _WakeDialogState extends State<_WakeDialog> {
  late final controller = TextEditingController(text: widget.saved);
  String? message;
  bool busy = false;

  Future<void> send() async {
    if (!widget.allowed()) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final mac = controller.text.trim();
      await WakeOnLan.wake(mac, allowed: widget.allowed);
      if (!mounted || !widget.allowed()) return;
      await widget.storage.write(key: widget.storageKey, value: mac);
      if (mounted) {
        setState(
          () => message =
              'Wake packet sent. Wait for Windows to start, then connect.',
        );
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => message = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => message =
              'Could not send. Connect your phone to the PC’s local network.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Wake PC'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Connect to the PC’s local network. Enable Wake-on-LAN in the PC firmware and network adapter settings.',
        ),
        TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'PC Ethernet MAC address',
            hintText: '00:11:22:33:44:55',
          ),
        ),
        if (message != null) Text(message!),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      FilledButton(
        onPressed: busy ? null : send,
        child: const Text('Send wake packet'),
      ),
    ],
  );
}
