import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../state/settings_store.dart';
import '../theme/app_theme.dart';
import 'alerts_screen.dart';
import 'connectors_screen.dart';
import 'dashboard_screen.dart';
import 'login_screen.dart';
import 'messages_screen.dart';
import 'permission_onboarding_screen.dart';
import 'settings_screen.dart';
import 'voice_screen.dart';

class ShellScreen extends StatefulWidget {
  const ShellScreen({super.key, required this.state, this.store});
  final AppState state;
  final SettingsStore? store;
  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  bool _loggedIn = false;
  bool _permissionsDone = false;
  int _index = 0;

  static const _labels = [
    'Dashboard',
    'Connectors',
    'Alerts',
    'Messages',
    'Voice',
    'Settings',
  ];

  late final List<Widget> _screens = [
    DashboardScreen(state: widget.state),
    ConnectorsScreen(state: widget.state),
    AlertsScreen(state: widget.state),
    MessagesScreen(state: widget.state),
    VoiceScreen(state: widget.state),
    SettingsScreen(state: widget.state, store: widget.store),
  ];

  static const bool _devLoginEnabled = bool.fromEnvironment('VIGIL_DEV_LOGIN');

  Future<void> _devLogin(String email, String password) async {
    await widget.state.login(email, password);
    if (mounted) setState(() => _loggedIn = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loggedIn) {
      return LoginScreen(
        onEnter: () => setState(() => _loggedIn = true),
        onEmailPassword:
            _devLoginEnabled ? (email, password) => _devLogin(email, password) : null,
      );
    }
    if (!_permissionsDone) {
      return PermissionOnboardingScreen(
          onComplete: () => setState(() => _permissionsDone = true));
    }
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Column(
        children: [
          _TopNav(
            index: _index,
            labels: _labels,
            onSelect: (i) => setState(() => _index = i),
          ),
          Expanded(child: IndexedStack(index: _index, children: _screens)),
        ],
      ),
    );
  }
}

/// Terminal-style top nav matching the reference HTML: `> VIGIL` logo, six
/// bracketed links, and the operator badge on the right (hidden on narrow).
class _TopNav extends StatelessWidget {
  const _TopNav(
      {required this.index, required this.labels, required this.onSelect});
  final int index;
  final List<String> labels;
  final ValueChanged<int> onSelect;

  static final TextStyle _bracketStyle = TextStyle(
      color: AppTheme.dim, fontFamily: AppTheme.mono, fontSize: 10);

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showUser = constraints.maxWidth >= 900;
          return Row(
            children: [
              Text('> ', style: _bracketStyle),
              Text('VIGIL',
                  style: TextStyle(
                      color: AppTheme.accent,
                      fontFamily: AppTheme.mono,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2)),
              const SizedBox(width: 18),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < labels.length; i++) ...[
                        if (i > 0) const SizedBox(width: 2),
                        _NavLink(
                          label: labels[i],
                          active: i == index,
                          onTap: () => onSelect(i),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (showUser) ...[
                const SizedBox(width: 12),
                const _NavUser(),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _NavLink extends StatelessWidget {
  const _NavLink(
      {required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('[ ', style: _TopNav._bracketStyle),
            Text(label,
                style: TextStyle(
                    color: active ? AppTheme.accent : AppTheme.dim,
                    fontFamily: AppTheme.mono,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2)),
            Text(' ]', style: _TopNav._bracketStyle),
          ],
        ),
      ),
    );
  }
}

class _NavUser extends StatelessWidget {
  const _NavUser();

  @override
  Widget build(BuildContext context) {
    final style =
        TextStyle(color: AppTheme.dim, fontFamily: AppTheme.mono, fontSize: 11);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: 'user: ', style: style),
          TextSpan(
            text: 'operator@vigil',
            style: TextStyle(
                color: AppTheme.accent,
                fontFamily: AppTheme.mono,
                fontSize: 11),
          ),
          TextSpan(text: ' · \$', style: style),
        ],
      ),
    );
  }
}
