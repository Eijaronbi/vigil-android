import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/connector_brand.dart';
import '../theme/terminal_widgets.dart';

typedef _Mode = (String, String, List<(String, String)>);
typedef _Cfg = ({List<String> steps, List<_Mode> modes});

const _wizardCfg = <String, _Cfg>{
  'telegram': (
    steps: [
      '1. Open Telegram and message @BotFather',
      '2. Run /newbot and copy the bot token',
      '3. Add the bot to the groups you want to monitor',
      '4. Paste the token below — done',
    ],
    modes: [
      ('token', 'Connect bot token', [('token', 'bot token')]),
      (
        'watch',
        'Watch a group / channel / person',
        [('target', 'target (name/@handle)')]
      ),
    ],
  ),
  'whatsapp': (
    steps: [
      '1. Meta Business Suite → WhatsApp API',
      '2. Get a phone number ID + access token',
      '3. Generate a permanent token',
      '4. Paste credentials below',
    ],
    modes: [
      (
        'api',
        'Connect Cloud API',
        [
          ('token', 'access token'),
          ('phone', 'phone number ID'),
        ]
      ),
      (
        'watch',
        'Watch a number / name / group',
        [('target', 'number or contact name')]
      ),
    ],
  ),
  'gmail': (
    steps: [
      '1. Google Cloud Console → enable Gmail API',
      '2. Create OAuth client (Web app)',
      '3. Sign in with your Google account',
      '4. Grant read access to inbox',
    ],
    modes: [
      ('oauth', 'Connect with Google (OAuth)', []),
    ],
  ),
  'instagram': (
    steps: [
      '1. Use a public page handle',
      '2. Or connect a Meta business inbox',
      '3. Enter the handle below',
    ],
    modes: [
      (
        'public',
        'Public page — Jina pulls posts',
        [('target', 'instagram handle')]
      ),
      ('watch', 'Watch a person / page', [('target', 'name or @handle')]),
    ],
  ),
  'facebook': (
    steps: [
      '1. Use a public page name',
      '2. Or connect a Meta page for replies',
      '3. Enter the page / profile below',
    ],
    modes: [
      ('public', 'Public page — Jina pulls posts', [('target', 'page name')]),
      ('watch', 'Watch a person / page / group', [('target', 'name')]),
    ],
  ),
  'rss': (
    steps: [
      '1. Find an RSS/Atom feed URL',
      '2. Paste it below',
      '3. Vigil polls every 15 min',
      '4. New items flow into your feed',
    ],
    modes: [
      ('url', 'Add feed URL', [('target', 'feed url')]),
    ],
  ),
  'discord': (
    steps: [
      '1. Developer Portal → New Application',
      '2. Create a Bot and copy the token',
      '3. Invite the bot to your server',
      '4. Paste token below',
    ],
    modes: [
      ('token', 'Connect bot token', [('token', 'bot token')]),
    ],
  ),
  'slack': (
    steps: [
      '1. api.slack.com → Create App',
      '2. Add a Bot Token scope',
      '3. Install to workspace',
      '4. Paste token below',
    ],
    modes: [
      ('token', 'Connect bot token', [('token', 'bot token')]),
      ('watch', 'Watch a channel / person', [('target', 'channel or name')]),
    ],
  ),
  'x': (
    steps: [
      '1. Use a public X handle',
      '2. Optionally watch a profile for mentions',
      '3. Enter the handle below',
    ],
    modes: [
      ('public', 'Public profile — Jina pulls posts', [('target', 'x handle')]),
      ('watch', 'Watch a person', [('target', 'name or @handle')]),
    ],
  ),
};

class ConnectorsScreen extends StatefulWidget {
  const ConnectorsScreen({super.key, required this.state});
  final AppState state;
  @override
  State<ConnectorsScreen> createState() => _ConnectorsScreenState();
}

class _ConnectorsScreenState extends State<ConnectorsScreen> {
  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onState);
  }

  void _onState() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.state.removeListener(_onState);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const TermHeader('connectors', kicker: 'attach your channels'),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              children: [
                for (final c in widget.state.connectors) ...[
                  _ConnectorCard(c: c, onConnect: () => _openWizard(c)),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _openWizard(Connector c) {
    final cfg = _wizardCfg[c.id];
    if (cfg == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ConnectorWizard(
        connector: c,
        cfg: cfg,
        state: widget.state,
      ),
    );
  }
}

class _ConnectorCard extends StatelessWidget {
  const _ConnectorCard({required this.c, this.onConnect});
  final Connector c;
  final VoidCallback? onConnect;

  @override
  Widget build(BuildContext context) {
    final brand = ConnectorBrand.forConnector(c);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border.all(color: AppTheme.border),
        borderRadius: const BorderRadius.all(Radius.circular(6)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppTheme.surface2,
              border: Border.all(color: AppTheme.border),
              borderRadius: const BorderRadius.all(Radius.circular(6)),
            ),
            child: FaIcon(brand.icon, color: brand.color, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        c.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppTheme.mono,
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: AppTheme.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    TermStatusDot(
                      label: c.isConnected ? 'live' : 'off',
                      on: c.isConnected,
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  c.description,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.dim,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TermButton(
            label: c.isConnected ? '[ connected ]' : '[ connect ]',
            variant: c.isConnected ? 'connected' : 'ghost',
            small: true,
            onPressed: c.isConnected ? null : onConnect,
          ),
        ],
      ),
    );
  }
}

class _ConnectorWizard extends StatefulWidget {
  const _ConnectorWizard({
    required this.connector,
    required this.cfg,
    required this.state,
  });
  final Connector connector;
  final _Cfg cfg;
  final AppState state;
  @override
  State<_ConnectorWizard> createState() => _ConnectorWizardState();
}

class _ConnectorWizardState extends State<_ConnectorWizard> {
  final Map<String, TextEditingController> _controllers = {};
  late String _modeKey;
  String? _error;

  @override
  void initState() {
    super.initState();
    _modeKey = widget.cfg.modes.first.$1;
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(String key) =>
      _controllers.putIfAbsent(key, () => TextEditingController());

  List<(String, String)> get _fields {
    for (final m in widget.cfg.modes) {
      if (m.$1 == _modeKey) return m.$3;
    }
    return const [];
  }

  void _save() {
    final isTarget = _modeKey == 'watch' || _modeKey == 'public';
    final fields = _fields;
    final values = <String, String>{
      for (final f in fields) f.$1: (_controllers[f.$1]?.text ?? '').trim(),
    };
    if (isTarget) {
      final target = values['target'] ?? '';
      if (target.isEmpty) {
        setState(() => _error = 'enter a target first');
        return;
      }
      widget.state.connectConnector(widget.connector.id, mode: _modeKey);
      widget.state.addAlert(Alert(
        platform: widget.connector.id,
        title:
            '${_modeKey == 'public' ? 'Public posts' : 'Contact watch'} · $target',
        target: target,
        kind: _modeKey,
        alertType: 'Speech (TTS)',
      ));
    } else {
      final missing = fields.any((f) => (values[f.$1] ?? '').isEmpty);
      if (missing) {
        setState(() => _error = 'fill in the credentials above');
        return;
      }
      widget.state.connectConnector(widget.connector.id, mode: _modeKey);
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).viewInsets.bottom;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 200),
      padding: EdgeInsets.only(bottom: inset),
      child: Container(
        decoration: const BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
          border: Border(top: BorderSide(color: AppTheme.border)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'connect ${widget.connector.name.toLowerCase()}',
                style: TextStyle(
                  fontFamily: AppTheme.mono,
                  fontSize: 12,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.amber,
                ),
              ),
              const SizedBox(height: 14),
              for (final s in widget.cfg.steps)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 20,
                        child: Text(
                          '${s.split('.').first}.',
                          style: TextStyle(
                            fontFamily: AppTheme.mono,
                            fontSize: 12.5,
                            color: AppTheme.accent,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          s.substring(s.indexOf('.') + 1).trimLeft(),
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.text,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              for (final m in widget.cfg.modes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _ModeButton(
                    label: m.$2,
                    selected: m.$1 == _modeKey,
                    onTap: () => setState(() => _modeKey = m.$1),
                  ),
                ),
              const SizedBox(height: 4),
              for (final f in _fields) ...[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.$2.toUpperCase(),
                      style: TextStyle(
                        fontFamily: AppTheme.mono,
                        fontSize: 10,
                        letterSpacing: 1.2,
                        color: AppTheme.dim,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _controllerFor(f.$1),
                      style: TextStyle(
                        fontFamily: AppTheme.mono,
                        fontSize: 13,
                        color: AppTheme.text,
                      ),
                      decoration: InputDecoration(
                        hintText: f.$2,
                        isDense: true,
                        fillColor: AppTheme.bg,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                ),
              ],
              if (_error != null) ...[
                Text(
                  '⚠ $_error',
                  style: TextStyle(
                    fontFamily: AppTheme.mono,
                    fontSize: 11,
                    color: AppTheme.amber,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 6),
              Row(
                children: [
                  TermButton(
                    label: 'save',
                    variant: 'primary',
                    small: true,
                    onPressed: _save,
                  ),
                  const SizedBox(width: 10),
                  TermButton(
                    label: 'cancel',
                    variant: 'ghost',
                    small: true,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({required this.label, required this.selected, this.onTap});
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppTheme.accentDim : AppTheme.bg,
          border:
              Border.all(color: selected ? AppTheme.accent : AppTheme.border),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AppTheme.mono,
            fontSize: 12.5,
            color: selected ? AppTheme.accent : AppTheme.text,
          ),
        ),
      ),
    );
  }
}
