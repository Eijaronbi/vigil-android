import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import '../theme/app_theme.dart';

class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key, required this.onEnter, this.onEmailPassword});
  final VoidCallback onEnter;

  /// Test-only email/password sign-in. Supplied only by builds compiled with
  /// ``--dart-define=VIGIL_DEV_LOGIN=true``; production builds never show it.
  final Future<void> Function(String email, String password)? onEmailPassword;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
            width: 420,
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              border: Border.all(color: AppTheme.border),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('> VIGIL',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontFamily: AppTheme.mono,
                        color: AppTheme.accent,
                        fontSize: 17.6,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.9)),
                const SizedBox(height: 4),
                Text('never miss what matters — terminal edition',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontFamily: AppTheme.mono,
                        color: AppTheme.dim,
                        fontSize: 11.5)),
                const SizedBox(height: 24),
                InkWell(
                  onTap: onEnter,
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      border: Border.all(color: AppTheme.accent),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text('FREE ACCESS',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontFamily: AppTheme.mono,
                            color: AppTheme.accent,
                            fontSize: 16.8,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 3.7,
                            shadows: const [
                              Shadow(color: Color(0x5900FF41), blurRadius: 12)
                            ])),
                  ),
                ),
                const SizedBox(height: 8),
                Text('enjoy it while it lasts',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontFamily: AppTheme.mono,
                        color: AppTheme.dim,
                        fontSize: 11.5)),
                const SizedBox(height: 4),
                const SizedBox(height: 20),
                if (onEmailPassword != null) ...[
                  _DevSignIn(onSubmit: onEmailPassword!),
                  const SizedBox(height: 20),
                ],
                Row(children: [
                  const Expanded(
                      child: Divider(
                          height: 1, thickness: 1, color: AppTheme.border)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text('or continue with',
                        style: TextStyle(
                            fontFamily: AppTheme.mono,
                            color: AppTheme.dim,
                            fontSize: 10.9)),
                  ),
                  const Expanded(
                      child: Divider(
                          height: 1, thickness: 1, color: AppTheme.border)),
                ]),
                const SizedBox(height: 20),
                Row(children: [
                  Expanded(
                    child: _SocialButton(
                      icon: Text('G ',
                          style: TextStyle(
                              fontFamily: AppTheme.mono,
                              color: AppTheme.accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600)),
                      label: 'Google',
                      onTap: onEnter,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SocialButton(
                      icon: const FaIcon(FontAwesomeIcons.github, size: 13),
                      label: 'GitHub',
                      onTap: onEnter,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SocialButton(
                      icon: const Icon(Icons.mail_outline, size: 13),
                      label: 'Email me a link',
                      onTap: onEnter,
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                _SocialButton(
                  icon: const FaIcon(FontAwesomeIcons.wallet, size: 13),
                  label: 'Wallet',
                  onTap: onEnter,
                ),
                const SizedBox(height: 12),
                Text('free access — pick any provider above, no account needed',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontFamily: AppTheme.mono,
                        color: AppTheme.amber,
                        fontSize: 10.9)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SocialButton extends StatefulWidget {
  const _SocialButton(
      {required this.icon, required this.label, required this.onTap});
  final Widget icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_SocialButton> createState() => _SocialButtonState();
}

class _SocialButtonState extends State<_SocialButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final fg = _hovered ? AppTheme.accent : AppTheme.text;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.bg,
            border:
                Border.all(color: _hovered ? AppTheme.accent : AppTheme.border),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              IconTheme(
                  data: IconThemeData(color: fg, size: 13), child: widget.icon),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  widget.label,
                  style: TextStyle(
                      fontFamily: AppTheme.mono, color: fg, fontSize: 11.5),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _DevSignIn extends StatefulWidget {
  const _DevSignIn({required this.onSubmit});
  final Future<void> Function(String email, String password) onSubmit;

  @override
  State<_DevSignIn> createState() => _DevSignInState();
}

class _DevSignInState extends State<_DevSignIn> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(_email.text.trim(), _password.text);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('TEST SIGN-IN',
            style: TextStyle(
                fontFamily: AppTheme.mono,
                color: AppTheme.dim,
                fontSize: 10.5,
                letterSpacing: 1.6)),
        const SizedBox(height: 8),
        TextField(
          key: const Key('dev-login-email'),
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          style: TextStyle(fontFamily: AppTheme.mono, color: AppTheme.text),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'email',
            hintStyle: TextStyle(fontFamily: AppTheme.mono, color: AppTheme.dim),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('dev-login-password'),
          controller: _password,
          obscureText: true,
          style: TextStyle(fontFamily: AppTheme.mono, color: AppTheme.text),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'password',
            hintStyle: TextStyle(fontFamily: AppTheme.mono, color: AppTheme.dim),
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 10),
        InkWell(
          key: const Key('dev-login-submit'),
          onTap: _busy ? null : _submit,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: AppTheme.accent),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(_busy ? 'SIGNING IN...' : 'SIGN IN',
                style: TextStyle(
                    fontFamily: AppTheme.mono,
                    color: AppTheme.accent,
                    fontSize: 13,
                    letterSpacing: 2.4)),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!,
                style: TextStyle(
                    fontFamily: AppTheme.mono, color: AppTheme.red, fontSize: 11)),
          ),
      ],
    );
  }
}
