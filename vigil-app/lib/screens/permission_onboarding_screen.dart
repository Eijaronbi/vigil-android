// lib/screens/permission_onboarding_screen.dart
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/device_capability_service.dart';
import '../services/permission_state_service.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

/// Permission groups Vigil needs, with a live check for each one.
///
/// The tick reflects the real system state: the row flips to granted as soon
/// as the user returns from Settings, and it goes back to pending if the grant
/// is revoked. Nothing here is a local toggle.
class PermissionOnboardingScreen extends StatefulWidget {
  const PermissionOnboardingScreen({super.key, required this.onComplete});
  final VoidCallback onComplete;
  @override
  State<PermissionOnboardingScreen> createState() =>
      _PermissionOnboardingScreenState();
}

class _PermissionOnboardingScreenState
    extends State<PermissionOnboardingScreen> with WidgetsBindingObserver {
  final PermissionStateService _permissions =
      PermissionStateService(capabilities: DeviceCapabilityService());
  bool _loaded = false;

  static const _runtimeRequests = <String, Permission>{
    'microphone': Permission.microphone,
    'notifications': Permission.notification,
    'contacts': Permission.contacts,
    'phone_state': Permission.phone,
    'call_phone': Permission.phone,
    'camera': Permission.camera,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _permissions.addListener(_onChange);
    _permissions.startWatching();
    _permissions.refresh().then((_) {
      if (mounted) setState(() => _loaded = true);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _permissions.removeListener(_onChange);
    _permissions.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _permissions.refresh();
    }
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _grant(PermissionState entry) async {
    final runtime = _runtimeRequests[entry.kind];
    if (runtime != null) {
      await runtime.request();
      await _permissions.refresh();
      return;
    }
    await _permissions.openSettings(entry.kind);
  }

  @override
  Widget build(BuildContext context) {
    final entries = _permissions.states;
    final granted = _permissions.grantedCount;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            TermHeader('PERMISSIONS',
                kicker: 'grant vigil what it needs'),
            Text(
              'Vigil uses your voice, your screen and your phone. Each row below '
              'shows the real system state and flips to granted the moment you '
              'allow it.',
              style: const TextStyle(color: AppTheme.dim, fontSize: 12, height: 1.5),
            ),
            const SizedBox(height: 10),
            Text(
              _loaded
                  ? '$granted of ${_permissions.totalCount} granted'
                  : 'checking permissions...',
              style: TextStyle(
                fontFamily: AppTheme.mono,
                fontSize: 11,
                letterSpacing: 1,
                color: granted == _permissions.totalCount
                    ? AppTheme.accent
                    : AppTheme.amber,
              ),
            ),
            const SizedBox(height: 16),
            for (final entry in entries)
              _PermissionRow(
                entry: entry,
                onGrant: () => _grant(entry),
                onOpen: () => _permissions.openSettings(entry.kind),
              ),
            const SizedBox(height: 10),
            TermButton(
              label: '[ proceed ]',
              variant: 'primary',
              full: true,
              onPressed: widget.onComplete,
            ),
            const SizedBox(height: 10),
            TermButton(
              label: '[ recheck ]',
              variant: 'ghost',
              full: true,
              onPressed: _permissions.refresh,
            ),
          ],
        ),
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.entry,
    required this.onGrant,
    required this.onOpen,
  });
  final PermissionState entry;
  final VoidCallback onGrant;
  final VoidCallback onOpen;

  IconData get _icon {
    switch (entry.kind) {
      case 'microphone':
        return Icons.mic;
      case 'notifications':
        return Icons.notifications;
      case 'notification_access':
        return Icons.notifications_active;
      case 'overlay':
        return Icons.picture_in_picture_alt;
      case 'accessibility':
        return Icons.accessible;
      case 'contacts':
        return Icons.contacts;
      case 'phone_state':
      case 'call_phone':
        return Icons.call;
      case 'camera':
        return Icons.photo_camera;
      default:
        return Icons.shield_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final granted = entry.granted;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border.all(
            color: granted ? AppTheme.accent : AppTheme.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: granted ? AppTheme.accentDim : AppTheme.surface2,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(_icon,
                color: granted ? AppTheme.accent : AppTheme.dim, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(entry.label,
                          style: const TextStyle(
                              color: AppTheme.text,
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                    ),
                    TermStatusDot(
                        label: granted ? 'granted' : 'needed', on: granted),
                  ],
                ),
                const SizedBox(height: 3),
                Text(entry.why,
                    style: const TextStyle(
                        color: AppTheme.dim, fontSize: 11, height: 1.4)),
                if (!granted) ...[
                  const SizedBox(height: 4),
                  Text(entry.hint,
                      style: const TextStyle(
                          color: AppTheme.border, fontSize: 10.5, height: 1.35)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          if (!granted)
            TextButton(
              onPressed: onGrant,
              child: const Text('grant',
                  style: TextStyle(color: AppTheme.amber)),
            ),
        ],
      ),
    );
  }
}
