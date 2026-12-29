import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/lan_client.dart';
import 'pad_style.dart';

int wifiBars(int dbm) => dbm <= -127 || dbm >= 0
    ? 0
    : dbm >= -55
    ? 4
    : dbm >= -67
    ? 3
    : dbm >= -75
    ? 2
    : 1;

class SignalBadge extends StatefulWidget {
  const SignalBadge({super.key, required this.client});
  final RemoteLinkInputClient client;
  @override
  State<SignalBadge> createState() => _SignalBadgeState();
}

class _SignalBadgeState extends State<SignalBadge> with WidgetsBindingObserver {
  static const _channel = MethodChannel('remotelink/network');
  final tip = GlobalKey<TooltipState>();
  Timer? timer;
  Object? signal;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  void _start() {
    timer?.cancel();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _start();
    } else {
      timer?.cancel();
    }
  }

  Future<void> _refresh() async {
    final request = ++generation;
    Object? next;
    try {
      next = await _channel.invokeMethod<Object>('signal');
    } on MissingPluginException {
      next = null;
    } on PlatformException {
      next = null;
    }
    if (mounted && timer?.isActive == true && request == generation) {
      setState(() => signal = next);
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = signal;
    final bars = value is int ? wifiBars(value) : 0;
    final timing = widget.client is PointerTiming
        ? widget.client as PointerTiming
        : null;
    final pending = timing?.pendingPingMs ?? 0;
    final rtt = timing?.lastRtt?.round();
    final quality = const ['Unknown', 'Weak', 'Fair', 'Good', 'Strong'][bars];
    final description = bars > 0
        ? 'Wi-Fi · $quality ($value dBm)'
        : value == 'Wi-Fi'
        ? 'Wi-Fi · Level unavailable'
        : value is String
        ? value
        : 'Signal unavailable';
    final delay = pending >= 1000
        ? 'Waiting for PC · $pending ms'
        : rtt == null
        ? 'Measuring PC response…'
        : 'Last PC round trip · $rtt ms';
    final color = bars == 1 ? const Color(0xffff756b) : amber;
    return GestureDetector(
      onTap: () => tip.currentState?.ensureTooltipVisible(),
      behavior: HitTestBehavior.opaque,
      child: Tooltip(
        key: tip,
        message: '$description\n$delay',
        triggerMode: TooltipTriggerMode.manual,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (bars > 0)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (int i = 0; i < 4; i++)
                      Container(
                        width: 3,
                        height: 5 + i * 3,
                        margin: const EdgeInsets.only(right: 2),
                        decoration: BoxDecoration(
                          color: i < bars ? color : Colors.white24,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                  ],
                )
              else
                Icon(
                  value == 'Mobile data'
                      ? Icons.cell_tower
                      : value == 'Offline'
                      ? Icons.signal_wifi_off
                      : value == 'Wi-Fi'
                      ? Icons.wifi
                      : Icons.link,
                  size: 18,
                  color: amber,
                ),
              const SizedBox(width: 6),
              Text(
                pending >= 1000 ? 'Slow reply' : 'Connected',
                style: TextStyle(
                  fontSize: 13,
                  color: pending >= 1000 ? amber : frost,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
