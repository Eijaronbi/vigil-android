import 'dart:async';
import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../state/settings_store.dart';
import '../theme/app_theme.dart';
import 'admin_screen.dart';
import 'alerts_screen.dart';
import 'connectors_screen.dart';
import 'dashboard_screen.dart';
import 'messages_screen.dart';
import 'music_screen.dart';
import 'notifications_screen.dart';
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

class _ShellScreenState extends State<ShellScreen>
    with WidgetsBindingObserver {
  bool _loggedIn = false;
  bool _permissionsDone = false;
  bool _booting = true;
  String? _freeError;
  int _index = 0;

  static const _labels = [
    'Home',
    'Links',
    'Alerts',
    'Inbox',
    'Music',
    'Chat',
    'Voice',
    'Settings',
  ];

  static const _icons = [
    Icons.dashboard_outlined,
    Icons.link,
    Icons.notifications_active_outlined,
    Icons.mark_email_unread_outlined,
    Icons.music_note_outlined,
    Icons.chat_bubble_outline,
    Icons.mic_none,
    Icons.settings_outlined,
  ];

  late final List<Widget> _screens = [
    DashboardScreen(state: widget.state),
    ConnectorsScreen(state: widget.state),
    AlertsScreen(state: widget.state),
    NotificationsScreen(state: widget.state),
    MusicScreen(state: widget.state),
    MessagesScreen(state: widget.state),
    VoiceScreen(state: widget.state),
    SettingsScreen(
      state: widget.state,
      store: widget.store,
      onOperatorSpace: () => _promptAdminPassword(context, _askAdminPassword),
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.state.isAuthenticated) {
      _loggedIn = true;
      _booting = false;
    } else {
      _startFree();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.state.permissions.refresh());
      unawaited(widget.state.ensureOverlay());
    }
  }

  /// Free access is the default: no account and no external sign-in. The
  /// backend answers with a token for the local operator account.
  Future<void> _startFree() async {
    if (mounted) {
      setState(() {
        _booting = true;
        _freeError = null;
      });
    }
    try {
      await widget.state.loginFree();
      if (!mounted) return;
      setState(() {
        _loggedIn = true;
        _booting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _booting = false;
        _freeError = e.toString();
      });
    }
  }

  Future<void> _signIn() async {
    var email = '';
    var password = '';
    final submit = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Sign in'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email'),
              onChanged: (value) => email = value.trim()),
          TextField(obscureText: true, autocorrect: false, enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Password'),
              onChanged: (value) => password = value),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Sign in')),
        ],
      ),
    );
    if (!mounted || submit != true || widget.state.auth == null) return;
    setState(() => _booting = true);
    try {
      await widget.state.login(email, password);
      if (mounted) setState(() => _loggedIn = true);
    } catch (_) {
      if (mounted) setState(() => _freeError = 'Sign-in failed. Check your account and server.');
    } finally {
      if (mounted) setState(() => _booting = false);
    }
  }

  /// The operator space opens with the admin password.
  Future<void> _askAdminPassword(String password) async {
    await widget.state.loginAdmin(password);
    if (!mounted) return;
    setState(() {
      _loggedIn = true;
    });
    _openAdmin();
  }

  void _openAdmin() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AdminScreen(state: widget.state),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (!_loggedIn) {
      return _FreeGate(
        booting: _booting,
        error: _freeError,
        onStart: _startFree,
        onSignIn: _signIn,
      );
    }
    if (!_permissionsDone) {
      return PermissionOnboardingScreen(
          onComplete: () {
            unawaited(widget.state.permissions.refresh());
            setState(() => _permissionsDone = true);
          });
    }
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Column(
        children: [
          SafeArea(
            bottom: false,
            child: _BrandBar(
              offline: widget.state.offlineMode,
              identity: widget.state.identityLabel,
            ),
          ),
          Expanded(child: IndexedStack(index: _index, children: _screens)),
          _BottomNav(
            index: _index,
            labels: _labels,
            icons: _icons,
            onSelect: (i) => setState(() => _index = i),
          ),
        ],
      ),
    );
  }
}

/// The free access gate: Vigil opens without an account. A sign-in is only
/// offered when someone asks for it.
class _FreeGate extends StatelessWidget {
  const _FreeGate({
    required this.booting,
    required this.error,
    required this.onStart,
    required this.onSignIn,
  });

  final bool booting;
  final String? error;
  final Future<void> Function() onStart;
  final Future<void> Function() onSignIn;

  @override
  Widget build(BuildContext context) {
    final mono = TextStyle(
      color: AppTheme.dim,
      fontFamily: AppTheme.mono,
      fontSize: 12,
    );
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'VIGIL',
                style: TextStyle(
                  color: AppTheme.accent,
                  fontFamily: AppTheme.mono,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 3,
                  fontSize: 22,
                ),
              ),
              const SizedBox(height: 10),
              Text(error == null ? 'FREE ACCESS' : 'SERVER ACCESS', style: mono.copyWith(color: AppTheme.accent)),
              const SizedBox(height: 14),
              Text(
                'Free access is for local use. Production servers require an account.',
                textAlign: TextAlign.center,
                style: mono,
              ),
              const SizedBox(height: 26),
              SizedBox(
                width: 220,
                child: FilledButton(
                  key: const Key('free-start'),
                  onPressed: booting ? null : () => onStart(),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.accent,
                    foregroundColor: AppTheme.bg,
                  ),
                  child: Text(booting ? '[ starting ]' : '[ start free ]'),
                ),
              ),
              if (error != null) ...[
                TextButton(onPressed: booting ? null : onSignIn, child: const Text('Sign in with email')),
                const SizedBox(height: 16),
                Text(
                  error!,
                  key: const Key('free-error'),
                  textAlign: TextAlign.center,
                  style: mono.copyWith(color: AppTheme.red),
                ),
              ],
              const SizedBox(height: 22),
              Text(
                'Local mode needs no account. The operator space is in '
                'the settings.',
                textAlign: TextAlign.center,
                style: mono.copyWith(color: AppTheme.dim, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks for the admin password and hands it to the operator space.
Future<void> _promptAdminPassword(
    BuildContext context, Future<void> Function(String password) onAdmin) async {
  final controller = TextEditingController();
  final password = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: AppTheme.surface,
      title: Text('operator space',
          style: TextStyle(
              fontFamily: AppTheme.mono, color: AppTheme.accent, fontSize: 16)),
      content: TextField(
        key: const Key('admin-password'),
        controller: controller,
        obscureText: true,
        style: TextStyle(fontFamily: AppTheme.mono, color: AppTheme.text),
        decoration: const InputDecoration(labelText: 'password'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('cancel'),
        ),
        FilledButton(
          key: const Key('admin-submit'),
          onPressed: () =>
              Navigator.of(dialogContext).pop(controller.text.trim()),
          child: const Text('open'),
        ),
      ],
    ),
  );
  controller.dispose();
  if (password == null || password.isEmpty) return;
  try {
    await onAdmin(password);
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(e.toString(),
          style: TextStyle(fontFamily: AppTheme.mono)),
    ));
  }
}

/// Slim terminal bar: the product mark and the operator badge.
class _BrandBar extends StatelessWidget {
  const _BrandBar({this.offline = false, this.identity = 'operator'});

  final bool offline;
  final String identity;

  static final TextStyle _bracketStyle = TextStyle(
      color: AppTheme.dim, fontFamily: AppTheme.mono, fontSize: 10);

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      child: Row(
        children: [
          Text('> ', style: _bracketStyle),
          Text('VIGIL',
              style: TextStyle(
                  color: AppTheme.accent,
                  fontFamily: AppTheme.mono,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.2,
                  fontSize: 13)),
          if (offline) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                border: Border.all(color: AppTheme.amber),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text('OFFLINE',
                  style: TextStyle(
                      color: AppTheme.amber,
                      fontFamily: AppTheme.mono,
                      fontSize: 9,
                      letterSpacing: 1)),
            ),
            const SizedBox(width: 10),
          ],
          const Spacer(),
          Flexible(child: _NavUser(identity: identity)),
        ],
      ),
    );
  }
}

/// Bottom navigation: six equal columns, icon plus short bold label, one row.
class _BottomNav extends StatelessWidget {
  const _BottomNav(
      {required this.index,
      required this.labels,
      required this.icons,
      required this.onSelect});
  final int index;
  final List<String> labels;
  final List<IconData> icons;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final compact = labels.length > 6;
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        border: Border(top: BorderSide(color: AppTheme.border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          // Taller bar so the icons and labels stay legible and each column
          // clears the 48dp minimum touch target.
          height: compact ? 74 : 72,
          child: Row(
            children: [
              for (var i = 0; i < labels.length; i++)
                Expanded(
                  child: _NavItem(
                    icon: icons[i],
                    label: labels[i],
                    active: i == index,
                    compact: compact,
                    onTap: () => onSelect(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem(
      {required this.icon,
      required this.label,
      required this.active,
      this.compact = false,
      required this.onTap});
  final IconData icon;
  final String label;
  final bool active;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? AppTheme.accent : AppTheme.dim;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: Container(
          // One decoration only: a Container cannot take both `color` and
          // `decoration`, and passing both throws and drops the whole nav row.
          decoration: BoxDecoration(
            color: active ? AppTheme.accentDim : Colors.transparent,
            // Active tab gets a top accent rule so the current page is obvious
            // at a glance instead of relying on colour alone.
            border: active
                ? const Border(top: BorderSide(color: AppTheme.accent, width: 3))
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                // Larger icons: 24dp normal, 22dp when six labels crowd the row.
                size: compact ? 22 : 24,
                color: color,
              ),
              SizedBox(height: compact ? 3 : 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color: color,
                      fontFamily: AppTheme.mono,
                      // Was 8.5-10px, which is unreadable on a phone.
                      fontSize: compact ? 11 : 12.5,
                      fontWeight: FontWeight.bold,
                      letterSpacing: compact ? 0.2 : 0.5,
                      height: 1.1,
                    ),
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

class _NavUser extends StatelessWidget {
  const _NavUser({required this.identity});

  final String identity;

  @override
  Widget build(BuildContext context) {
    final style =
        TextStyle(color: AppTheme.dim, fontFamily: AppTheme.mono, fontSize: 11);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: 'user: ', style: style),
          TextSpan(
            text: identity,
            style: TextStyle(
              color: AppTheme.accent,
              fontFamily: AppTheme.mono,
              fontSize: 11,
            ),
          ),
          TextSpan(text: ' · \$', style: style),
        ],
      ),
      overflow: TextOverflow.ellipsis,
      maxLines: 1,
    );
  }
}
