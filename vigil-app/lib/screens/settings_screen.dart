import 'package:flutter/material.dart';
import 'permission_onboarding_screen.dart';
import '../state/app_state.dart';
import '../state/settings_store.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.state,
    this.store,
    this.onOperatorSpace,
  });
  final AppState state;
  final SettingsStore? store;

  /// Optional sign-in, offered here because Vigil itself never needs it.

  /// Opens the operator space with the admin password.
  final VoidCallback? onOperatorSpace;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _urlController;
  bool _autoReply = true;
  bool _paused = false;
  bool _overlayOn = false;
  String? _serverHint;

  static const _caps = <(IconData, String, String)>[
    (Icons.mic, 'Wake word', 'voice-triggered commands'),
    (Icons.record_voice_over, 'Voice commands', 'hands-free control'),
    (Icons.volume_up, 'Text-to-speech', 'alerts read aloud'),
    (Icons.forward, 'Barge-in', 'interrupt while speaking'),
    (Icons.notifications_active, 'Notification speak', 'alerts + inline reply'),
    (Icons.lock_open, 'Locked-screen replies', 'answer without unlocking'),
    (Icons.play_circle_outline, 'Media control', 'play / pause / next'),
    (Icons.music_note, 'Music by voice', 'play a song by name'),
    (Icons.apps, 'App launcher', 'open any app'),
    (Icons.accessible, 'Accessibility read', 'read the screen'),
    (Icons.battery_std, 'Device status', 'battery & health'),
    (Icons.content_paste, 'Clipboard', 'copy / read text'),
  ];

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(
        text: widget.store?.getBaseUrl() ?? 'http://localhost:8002');
    _overlayOn = widget.state.overlayActive;
    widget.state.addListener(_onStateChanged);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    _urlController.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted) return;
    setState(() {
      _overlayOn = widget.state.overlayActive;
    });
  }

  Future<void> _onOverlayChanged(bool value) async {
    if (value) {
      final ok = await widget.state.setOverlayEnabled(true);
      if (!mounted) return;
      setState(() => _overlayOn = ok);
      if (!ok) {
        await widget.state.permissions.request('overlay');
      }
      return;
    }
    await widget.state.setOverlayEnabled(false);
    if (mounted) setState(() => _overlayOn = false);
  }

  void _saveUrl(String value) {
    final trimmed = value.trim();
    final valid = SettingsStore.accepts(trimmed);
    if (valid) widget.store?.setBaseUrl(trimmed);
    setState(() => _serverHint = valid
        ? 'Restart Vigil to use this server.'
        : 'Enter an HTTPS server URL without credentials, query or fragment.');
  }

  void _onLiveChanged(bool value) {
    widget.state.setLiveEnabled(value);
  }

  void _onPauseChanged(bool value) {
    setState(() => _paused = value);
    widget.state.setLiveEnabled(!value);
  }

  Widget _panel({required String title, required Widget child}) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: TermPanel(title: title, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.bg,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              const Text('\$ ',
                  style: TextStyle(color: AppTheme.accent, fontSize: 21)),
              Text('settings',
                  style: TextStyle(
                      fontFamily: AppTheme.mono,
                      color: AppTheme.text,
                      fontSize: 21,
                      fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 4),
          Text('BEHAVIOR & ALERTS',
              style: TextStyle(
                  fontFamily: AppTheme.mono,
                  color: AppTheme.dim,
                  fontSize: 11,
                  letterSpacing: 1.5)),
          const SizedBox(height: 22),
          _panel(
            title: 'MONITORING',
            child: Column(
              children: [
                TermToggle(
                  title: 'Auto-reply',
                  subtitle: 'reply to messages scored ≥ 7',
                  value: _autoReply,
                  onChanged: (v) => setState(() => _autoReply = v),
                ),
                TermToggle(
                  title: 'Voice alerts (TTS)',
                  subtitle: 'read alerts aloud',
                  value: widget.state.speakNewMessages,
                  onChanged: widget.state.setSpeakNewMessages,
                ),
                TermToggle(
                  title: 'Pause all',
                  subtitle: 'stop alerts & auto-reply',
                  value: _paused,
                  onChanged: _onPauseChanged,
                ),
              ],
            ),
          ),
          if (widget.onOperatorSpace != null) ...[
            const SizedBox(height: 14),
            _panel(
              title: 'ACCOUNT',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Vigil runs free with no account. Open the operator space '
                    'to manage the connectors and the alerts.',
                    style: const TextStyle(fontSize: 12, color: AppTheme.dim, height: 1.5),
                  ),
                  const SizedBox(height: 12),
                  TermButton(
                    key: const Key('settings-operator'),
                    label: '[ operator space ]',
                    variant: 'ghost',
                    small: true,
                    onPressed: widget.onOperatorSpace,
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          _panel(
            title: 'SERVER',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _urlController,
                  decoration: const InputDecoration(labelText: 'Server URL'),
                  onSubmitted: _saveUrl,
                ),
                const SizedBox(height: 6),
                TermToggle(
                  key: const ValueKey('live-mode-toggle'),
                  title: 'Live mode',
                  subtitle: 'connect to backend',
                  value: widget.state.liveEnabled,
                  onChanged: _onLiveChanged,
                ),
                if (_serverHint != null) Text(_serverHint!),
                TermToggle(
                  title: 'Always-on overlay',
                  subtitle: 'talk to Vigil from any app',
                  value: _overlayOn,
                  onChanged: _onOverlayChanged,
                ),
                const Divider(color: AppTheme.border),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('mode',
                        style: TextStyle(color: AppTheme.dim, fontSize: 12)),
                    Flexible(
                      child: Text(
                        widget.state.isLive
                            ? 'LIVE (FastAPI connected)'
                            : 'MOCK (offline demo)',
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style:
                            const TextStyle(color: AppTheme.amber, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _panel(
            title: 'CAPABILITIES',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (icon, name, sub) in _caps)
                  _CapRow(icon: icon, name: name, sub: sub),
                TermButton(
                  label: '[ permissions ]', variant: 'ghost',
                  onPressed: () async {
                    await Navigator.of(context).push<void>(MaterialPageRoute(
                      builder: (page) => PermissionOnboardingScreen(
                        onComplete: () => Navigator.of(page).pop(),
                      ),
                    ));
                    if (mounted) await widget.state.permissions.refresh();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CapRow extends StatelessWidget {
  const _CapRow({required this.icon, required this.name, required this.sub});
  final IconData icon;
  final String name;
  final String sub;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border.all(color: AppTheme.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: AppTheme.accentDim,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(icon, size: 16, color: AppTheme.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    style: const TextStyle(
                        color: AppTheme.text,
                        fontSize: 12,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(sub,
                    style: const TextStyle(color: AppTheme.dim, fontSize: 10)),
              ],
            ),
          ),
          const Text('ready',
              style: TextStyle(color: AppTheme.accent, fontSize: 10)),
        ],
      ),
    );
  }
}

