// lib/screens/permission_onboarding_screen.dart
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/permission_settings_service.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

/// Which of the 12 native capabilities need a grant, and the permission each
/// maps to. 5 groups cover the 8 voice/alert/auto-reply capabilities.
///
///   Capability                    → Permission group
///   ──────────────────────────────→─────────────────────────────
///   Wake word / Voice commands    → Microphone
///   Barge-in & ducking            → Microphone
///   Music by voice                → Microphone
///   Alert notifications           → Notifications
///   Notification speak            → Notification access
///   Locked-screen replies         → Notification access
///   Clipboard read                → Notification access / Accessibility
///   Accessibility read            → Accessibility
///   Auto-reply (WhatsApp/Gmail)   → Overlay + Notification access
///
/// TTS, media control, app launcher and device status/battery need NO grant.
class PermissionOnboardingScreen extends StatefulWidget {
  const PermissionOnboardingScreen({super.key, required this.onComplete});
  final VoidCallback onComplete;
  @override
  State<PermissionOnboardingScreen> createState() =>
      _PermissionOnboardingScreenState();
}

class _PermissionOnboardingScreenState
    extends State<PermissionOnboardingScreen> {
  Future<void> _request(Permission p) async {
    await p.request();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const TermHeader('PERMISSIONS',
                kicker: 'grant vigil the 5 it needs'),
            const Text(
              'Vigil uses your voice, your screen, and your inbox. '
              'Grant the 5 permission groups below so it can listen, '
              'read alerts, and auto-reply for you.',
              style: TextStyle(color: AppTheme.dim, fontSize: 12),
            ),
            const SizedBox(height: 18),
            _PermissionRow(
              icon: Icons.mic,
              title: 'Microphone',
              reason:
                  'Say "VIGIL" then a command — search, reply, and control '
                  'hands-free (wake word, voice commands, barge-in, music by voice).',
              action: TextButton(
                onPressed: () => _request(Permission.microphone),
                child: const Text('grant',
                    style: TextStyle(color: AppTheme.amber)),
              ),
            ),
            _PermissionRow(
              icon: Icons.notifications,
              title: 'Notifications',
              reason:
                  'Vigil posts alert notifications when a high-importance '
                  'message arrives.',
              action: TextButton(
                onPressed: () => _request(Permission.notification),
                child: const Text('grant',
                    style: TextStyle(color: AppTheme.amber)),
              ),
            ),
            _PermissionRow(
              icon: Icons.notifications_active,
              title: 'Notification access',
              reason:
                  'Vigil reads incoming WhatsApp/Gmail/Telegram messages so it '
                  'can speak them aloud and reply on your behalf.',
              action: _settingsLink('notification_access'),
            ),
            _PermissionRow(
              icon: Icons.picture_in_picture_alt,
              title: 'Display over apps',
              reason:
                  'Vigil requires display over apps to help you auto-reply to '
                  'WhatsApp messages — it shows quick-reply buttons above any app.',
              action: _settingsLink('overlay'),
            ),
            _PermissionRow(
              icon: Icons.accessible,
              title: 'Accessibility',
              reason:
                  'Vigil reads the current screen so it can answer '
                  '"what\'s on screen?" and read your clipboard aloud.',
              action: _settingsLink('accessibility'),
            ),
            const SizedBox(height: 8),
            const Text(
              'TTS, media control, app launcher and battery status need no '
              'permission.',
              style: TextStyle(color: AppTheme.border, fontSize: 11),
            ),
            const SizedBox(height: 18),
            TermButton(
                label: '[ proceed ]',
                variant: 'primary',
                full: true,
                onPressed: widget.onComplete),
          ],
        ),
      ),
    );
  }

  Widget _settingsLink(String kind) => TextButton(
        onPressed: () => PermissionSettingsService().open(kind),
        child: const Text('open settings',
            style: TextStyle(color: AppTheme.amber)),
      );
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.title,
    required this.reason,
    required this.action,
  });
  final IconData icon;
  final String title;
  final String reason;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border.all(color: AppTheme.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppTheme.accentDim,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(icon, color: AppTheme.accent, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        color: AppTheme.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(reason,
                    style: const TextStyle(
                        color: AppTheme.dim, fontSize: 11, height: 1.4)),
              ],
            ),
          ),
          const SizedBox(width: 6),
          action,
        ],
      ),
    );
  }
}

