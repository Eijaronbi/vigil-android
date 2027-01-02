import 'package:flutter/material.dart';
import '../services/device_capability_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

class _Probe {
  const _Probe(this.label, this.detail, this.ready);
  final String label;
  final String detail;
  final bool ready;
}

/// What this phone can really do right now. Every row is measured on the
/// device, never assumed.
class CapabilitiesScreen extends StatefulWidget {
  const CapabilitiesScreen({super.key, required this.state});
  final AppState state;

  @override
  State<CapabilitiesScreen> createState() => _CapabilitiesScreenState();
}

class _CapabilitiesScreenState extends State<CapabilitiesScreen> {
  final DeviceCapabilityService _capabilities = DeviceCapabilityService();
  List<_Probe> _probes = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _probe();
  }

  Future<void> _probe() async {
    setState(() => _loading = true);
    final checks = <Future<_Probe>>[];
    final access = _capabilities.checkSetting('accessibility');

    Future<_Probe> check(
        String label, Future<({String detail, bool ready})> Function() probe) async {
      try {
        final result = await probe();
        return _Probe(label, result.detail, result.ready);
      } catch (e) {
        return _Probe(label, 'could not be checked: $e', false);
      }
    }

    void add(String label, Future<({String detail, bool ready})> Function() probe) {
      checks.add(check(label, probe));
    }

    add('Torch', () async {
      final torch = await _capabilities.torchAvailable();
      return (
        detail: torch
            ? 'flashlight is on this device'
            : 'no flashlight on this device',
        ready: torch,
      );
    });

    add('Microphone', () async {
      final mic = await _capabilities.checkSetting('microphone');
      return (
        detail: mic
            ? 'granted - Vigil can hear you'
            : 'not granted - voice commands stay off',
        ready: mic,
      );
    });

    add('Notifications', () async {
      final on = await _capabilities.checkSetting('notifications');
      return (
        detail: on ? 'alerts reach you' : 'blocked - alerts stay silent',
        ready: on,
      );
    });

    add('Notification access', () async {
      final on = await _capabilities.checkSetting('notification_access');
      return (
        detail: on
            ? 'Vigil can read and reply to notifications'
            : 'off - Vigil cannot read notifications',
        ready: on,
      );
    });


    add('Accessibility', () async {
      return (
        detail: await access
            ? 'screen reading and tapping are on'
            : 'off - interactive mode stays off',
        ready: await access,
      );
    });

    add('Contacts', () async {
      final on = await _capabilities.checkSetting('contacts');
      return (
        detail: on
            ? 'names and numbers are readable'
            : 'not granted - call commands need a number',
        ready: on,
      );
    });

    add('Calling', () async {
      final on = await _capabilities.checkSetting('call_phone');
      return (
        detail: on
            ? 'Vigil may place calls'
            : 'not granted - Vigil may only answer',
        ready: on,
      );
    });

    add('Battery', () async {
      final battery = await _capabilities.batteryLevel();
      return (detail: '$battery percent', ready: battery > 0);
    });

    add('Volume', () async {
      final levels = await Future.wait([_capabilities.volumeGet(), _capabilities.volumeMax()]);
      final volume = levels.first;
      final volumeMax = levels.last;
      return (
        detail: volumeMax > 0
            ? '$volume of $volumeMax'
            : 'the system did not report a level',
        ready: volumeMax > 0,
      );
    });

    add('Media control', () async {
      final playing = await _capabilities.mediaPosition() != null;
      return (
        detail: playing
            ? 'a media session answered'
            : 'no media session is active right now',
        ready: playing,
      );
    });

    add('Call state', () async {
      final callState = await _capabilities.callState();
      return (detail: callState, ready: callState != 'unknown');
    });

    add('Clipboard', () async {
      // Probing must not read private clipboard contents.
      return (detail: 'checked only when requested', ready: false);
    });

    add('App launcher', () async {
      final apps = await _capabilities.appList();
      return (
        detail: '${apps.length} apps visible',
        ready: apps.isNotEmpty,
      );
    });

    add('Screen reading', () async {
      final screen = await _capabilities.screenText();
      return (
        detail: screen == null || screen.trim().isEmpty
            ? 'no text on screen right now'
            : 'reading the screen works',
        ready: await access && screen != null && screen.trim().isNotEmpty,
      );
    });

    add('Command overlay', () async {
      final overlay = await _capabilities.checkSetting('overlay');
      return (
        detail: overlay ? 'allowed' : 'not allowed',
        ready: overlay,
      );
    });

    final probes = await Future.wait(checks);
    if (!mounted) return;
    setState(() {
      _probes = probes;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _capabilities.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TermHeader('capabilities', kicker: 'measured on this phone'),
        Row(
          children: [
            TermButton(
              label: _loading ? 'checking...' : '[ check again ]',
              variant: 'ghost',
              small: true,
              onPressed: _loading ? null : _probe,
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading && _probes.isEmpty)
          Text(
            'asking the phone what it can do...',
            style: TextStyle(
                fontFamily: AppTheme.mono, fontSize: 11.5, color: AppTheme.dim),
          ),
        for (final p in _probes)
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    p.ready ? Icons.check_circle_outline : Icons.remove_circle_outline,
                    size: 18,
                    color: p.ready ? AppTheme.accent : AppTheme.dim,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.label,
                          style: TextStyle(
                            fontFamily: AppTheme.mono,
                            fontSize: 12.5,
                            color: AppTheme.text,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          p.detail,
                          style: const TextStyle(fontSize: 11.5, color: AppTheme.dim),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    p.ready ? 'ready' : 'off',
                    style: TextStyle(
                      fontFamily: AppTheme.mono,
                      fontSize: 11,
                      color: p.ready ? AppTheme.accent : AppTheme.dim,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
