import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import '../models/models.dart';
import '../services/deep_link_service.dart';
import '../services/agent_server_service.dart';
import '../services/connector_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/connector_brand.dart';
import '../theme/terminal_widgets.dart';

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
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Try “Slack status”, “Telegram status”, “WhatsApp status”, '
                    '“n8n list workflows”, “OpenClaw list workflows”, “Ask Codex …” '
                    'or “Ask Claude Code …”. OpenClaw requires a workflow gateway. '
                    '“Control my PC” opens RustDesk for manual pairing.'),
                const SizedBox(height: 12),
                _AgentServersSection(state: widget.state),
                const SizedBox(height: 16),
                TermPanel(
                  child: Material(
                    color: Colors.transparent,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TermToggle(
                          title: 'Interactive mode',
                          subtitle:
                              'Enable supported local navigation. General screen reading and typing are restricted.',
                          value: widget.state.interactiveMode,
                          onChanged: widget.state.setInteractiveMode,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'channels',
                  style: TextStyle(
                    fontFamily: AppTheme.mono,
                    fontSize: 11,
                    letterSpacing: 1.5,
                    color: AppTheme.dim,
                  ),
                ),
                const SizedBox(height: 8),
                if (widget.state.channels.isEmpty)
                  Text(
                    'the backend did not report any channel yet',
                    style: TextStyle(
                        fontFamily: AppTheme.mono,
                        fontSize: 11.5,
                        color: AppTheme.dim),
                  ),
                for (final c in widget.state.channels.where((c) => c.kind == 'channel')) ...[
                  _ChannelCard(
                    channel: c,
                    onConnect: () => _openWizard(c),
                    onDisconnect: () => widget.state.disconnectChannel(c.id),
                    onWatch: c.modes.contains('watch')
                        ? () => _openWizard(c, mode: 'watch')
                        : null,
                  ),
                  const SizedBox(height: 10),
                ],
                const SizedBox(height: 18),
                Text(
                  'agents & integrations',
                  style: TextStyle(
                    fontFamily: AppTheme.mono,
                    fontSize: 11,
                    letterSpacing: 1.5,
                    color: AppTheme.dim,
                  ),
                ),
                const SizedBox(height: 8),
                for (final c in widget.state.channels.where((c) => c.kind != 'channel')) ...[
                  _ChannelCard(
                    channel: c,
                    onConnect: () => _openIntegrationSheet(c),
                    onDisconnect: () => widget.state.disconnectIntegration(c.id),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// An agent server or API integration is attached with the credentials the
  /// backend asks for.
  void _openIntegrationSheet(Channel c) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _IntegrationSheet(
        connector: Connector(
          id: c.id,
          name: c.name,
          iconName: c.id,
          description: c.description,
          authFields: c.authFields,
          configFields: c.configFields,
        ),
        state: widget.state,
      ),
    );
  }

  void _openWizard(Channel c, {String mode = ''}) {
    if (c.modes.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ConnectorWizard(
        channel: c,
        state: widget.state,
        initialMode: mode,
      ),
    );
  }
}

/// Attaches an integration with the credentials the backend asks for.
class _IntegrationSheet extends StatefulWidget {
  const _IntegrationSheet({required this.connector, required this.state});
  final Connector connector;
  final AppState state;

  @override
  State<_IntegrationSheet> createState() => _IntegrationSheetState();
}

class _IntegrationSheetState extends State<_IntegrationSheet> {
  final Map<String, TextEditingController> _controllers = {};
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _connect() async {
    final secrets = <String, String>{
      for (final field in widget.connector.authFields)
        field: (_controllers[field]?.text ?? '').trim(),
    };
    final missing = widget.connector.authFields
        .where((f) => (secrets[f] ?? '').isEmpty)
        .toList();
    if (missing.isNotEmpty) {
      setState(() => _error = 'fill in ${missing.join(', ')}');
      return;
    }
    final config = <String, String>{
      for (final entry in widget.connector.configFields.entries)
        entry.key: (_controllers[entry.key]?.text ?? '').trim(),
    };
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.state.connectIntegration(
      widget.connector.id,
      secrets: secrets,
      config: config,
    );
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = widget.state.channelError.isEmpty
            ? 'The backend refused this connection.'
            : widget.state.channelError;
      });
      return;
    }
    Navigator.pop(context);
  }

  Widget _field(String label, String key, String hint, {bool obscure = false}) {
    final controller = _controllers.putIfAbsent(key, TextEditingController.new);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontFamily: AppTheme.mono,
            fontSize: 10,
            letterSpacing: 1.2,
            color: AppTheme.dim,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: obscure,
          style: TextStyle(fontFamily: AppTheme.mono, fontSize: 13, color: AppTheme.text),
          decoration: InputDecoration(
            hintText: hint,
            isDense: true,
            fillColor: AppTheme.bg,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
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
              if (widget.connector.description.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  widget.connector.description,
                  style: const TextStyle(fontSize: 12, color: AppTheme.dim, height: 1.5),
                ),
              ],
              const SizedBox(height: 14),
              for (final field in widget.connector.authFields) ...[
                _field(
                  field.toUpperCase(),
                  field,
                  field,
                  obscure: true,
                ),
              ],
              for (final entry in widget.connector.configFields.entries) ...[
                _field(
                  entry.key.toUpperCase(),
                  entry.key,
                  entry.value,
                ),
              ],
              if (_error != null)
                Text(
                  _error!,
                  style: const TextStyle(color: AppTheme.red, fontSize: 12),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  TermButton(
                    label: _busy ? 'connecting...' : 'connect',
                    variant: 'primary',
                    small: true,
                    onPressed: _busy ? null : _connect,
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


/// One connector, one card. The state and the connect button both come from
/// the backend, so every app shows the truth about that connector.
class _ChannelCard extends StatelessWidget {
  const _ChannelCard({
    required this.channel,
    this.onConnect,
    this.onDisconnect,
    this.onWatch,
  });

  final Channel channel;
  final VoidCallback? onConnect;
  final VoidCallback? onDisconnect;
  final VoidCallback? onWatch;

  String get _kindLabel {
    if (channel.kind == 'integration') return 'api';
    if (channel.supportsChats) return 'chat';
    return 'feed';
  }

  String get _connectLabel {
    if (channel.botUrl.isNotEmpty) return '[ open bot ]';
    if (channel.id == 'whatsapp' && channel.modes.contains('device')) {
      return '[ scan QR ]';
    }
    if (channel.modes.contains('token')) return '[ add token ]';
    if (channel.modes.contains('url')) return '[ add url ]';
    if (channel.modes.contains('public')) return '[ add handle ]';
    if (channel.modes.contains('oauth')) return '[ connect ]';
    if (channel.kind == 'integration') return '[ connect ]';
    return '[ connect ]';
  }

  @override
  Widget build(BuildContext context) {
    final brand = ConnectorBrand.forConnector(
      Connector(
        id: channel.id,
        name: channel.name,
        iconName: channel.id,
        isConnected: channel.linked,
      ),
    );
    final live = channel.linked;
    final broken = channel.state == 'unreachable' || channel.state == 'error';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border.all(
          color: live ? AppTheme.accentDim : AppTheme.border,
        ),
        borderRadius: const BorderRadius.all(Radius.circular(6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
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
                            channel.name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppTheme.mono,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                              color: AppTheme.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _kindLabel,
                          style: TextStyle(
                            fontFamily: AppTheme.mono,
                            fontSize: 9.5,
                            letterSpacing: 1,
                            color: AppTheme.dim,
                          ),
                        ),
                        const SizedBox(width: 10),
                        TermStatusDot(
                          label:
                              live ? 'live' : channel.state.replaceAll('_', ' '),
                          on: live,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      channel.detail.isEmpty
                          ? (live ? 'linked' : 'not linked')
                          : channel.detail,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: broken ? AppTheme.amber : AppTheme.dim,
                        height: 1.5,
                      ),
                    ),
                    if (channel.chatCount > 0)
                      Text(
                        '${channel.chatCount} chats',
                        style: const TextStyle(fontSize: 11, color: AppTheme.dim),
                      ),
                    if (channel.botUrl.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(Icons.link, size: 13, color: AppTheme.accent),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              channel.botUrl,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AppTheme.mono,
                                fontSize: 11.5,
                                color: AppTheme.accent,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () =>
                                DeepLinkService.openUrl(channel.botUrl),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 0),
                              minimumSize: const Size(0, 28),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              'OPEN',
                              style: TextStyle(
                                fontFamily: AppTheme.mono,
                                fontSize: 10.5,
                                letterSpacing: 1,
                                color: AppTheme.accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (live && onWatch != null)
                TermButton(
                  label: '[ watch ]',
                  variant: 'ghost',
                  small: true,
                  onPressed: onWatch,
                ),
              if (live)
                TermButton(
                  label: '[ disconnect ]',
                  variant: 'ghost',
                  small: true,
                  onPressed: onDisconnect,
                )
              else
                TermButton(
                  label: _connectLabel,
                  variant: 'ghost',
                  small: true,
                  onPressed: onConnect == null
                      ? () => DeepLinkService.openUrl(channel.botUrl)
                      : onConnect,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ConnectorWizard extends StatefulWidget {
  const _ConnectorWizard({
    required this.channel,
    required this.state,
    this.initialMode = '',
  });
  final Channel channel;
  final AppState state;
  final String initialMode;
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
    _modeKey = widget.initialMode.isNotEmpty &&
            widget.channel.modes.contains(widget.initialMode)
        ? widget.initialMode
        : (widget.channel.modes.isEmpty ? '' : widget.channel.modes.first);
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

  List<ConnectorField> get _fields => widget.channel.modeFields[_modeKey] ?? const [];

  List<String> get _steps => widget.channel.steps[_modeKey] ?? const [];

  String _modeLabel(String mode) => widget.channel.modeLabels[mode] ?? mode;

  bool _busy = false;

  Future<void> _save() async {
    if (_modeKey == 'device' && widget.channel.id == 'whatsapp') {
      Navigator.pop(context);
      showModalBottomSheet(
        context: context,
        backgroundColor: AppTheme.surface,
        isScrollControlled: true,
        builder: (_) => _WhatsAppLinkSheet(state: widget.state),
      );
      return;
    }
    final isTarget = _modeKey == 'watch' || _modeKey == 'public';
    final fields = _fields;
    final values = <String, String>{
      for (final f in fields) f.key: (_controllers[f.key]?.text ?? '').trim(),
    };
    if (isTarget) {
      final target = values['target'] ?? '';
      if (target.isEmpty) {
        setState(() => _error = 'enter a target first');
        return;
      }
    } else {
      final missing = fields
          .where((f) => f.key != 'verify_token' && (values[f.key] ?? '').isEmpty)
          .map((f) => f.label)
          .toList();
      if (missing.isNotEmpty) {
        setState(() => _error = 'fill in ${missing.join(', ')}');
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.state.connectChannel(
      widget.channel.id,
      mode: _modeKey,
      fields: values,
    );
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = widget.state.channelError.isEmpty
            ? 'The backend refused this connection.'
            : widget.state.channelError;
      });
      return;
    }
    if (isTarget) {
      final target = values['target'] ?? '';
      widget.state.addAlert(Alert(
        platform: widget.channel.id,
        title:
            '${_modeKey == 'public' ? 'Public posts' : 'Contact watch'} · $target',
        target: target,
        kind: _modeKey,
        alertType: 'Speech (TTS)',
      ));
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
                'connect ${widget.channel.name.toLowerCase()}',
                style: TextStyle(
                  fontFamily: AppTheme.mono,
                  fontSize: 12,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.amber,
                ),
              ),
              const SizedBox(height: 14),
              for (var i = 0; i < _steps.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 20,
                        child: Text(
                          '${i + 1}.',
                          style: TextStyle(
                            fontFamily: AppTheme.mono,
                            fontSize: 12.5,
                            color: AppTheme.accent,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          _steps[i],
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
              if (widget.channel.modes.length > 1)
                for (final m in widget.channel.modes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _ModeButton(
                      label: _modeLabel(m),
                      selected: m == _modeKey,
                      onTap: () => setState(() => _modeKey = m),
                    ),
                  ),
              const SizedBox(height: 4),
              for (final f in _fields) ...[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.label.toUpperCase(),
                      style: TextStyle(
                        fontFamily: AppTheme.mono,
                        fontSize: 10,
                        letterSpacing: 1.2,
                        color: AppTheme.dim,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _controllerFor(f.key),
                      obscureText: f.key == 'token' || f.key == 'client_secret',
                      style: TextStyle(
                        fontFamily: AppTheme.mono,
                        fontSize: 13,
                        color: AppTheme.text,
                      ),
                      decoration: InputDecoration(
                        hintText: f.hint.isEmpty ? f.label : f.hint,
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
                    label: _busy ? 'connecting...' : 'connect',
                    variant: 'primary',
                    small: true,
                    onPressed: _busy ? null : _save,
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


class _AgentServersSection extends StatelessWidget {
  const _AgentServersSection({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final servers = state.agentServers;
    return TermPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'agent servers',
                  style: TextStyle(
                    fontFamily: AppTheme.mono,
                    fontSize: 12,
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.amber,
                  ),
                ),
              ),
              TermButton(
                label: '[ refresh ]',
                variant: 'ghost',
                small: true,
                onPressed: state.loadAgentServers,
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Vigil does not host coding agents. Connect the server you already '
            'run (opencode, an ACP server for Claude Code or Codex, or an '
            'OpenAI-compatible gateway). Vigil syncs its sessions, sends your '
            'voice prompts and reads the answer back.',
            style: TextStyle(fontSize: 12, color: AppTheme.dim, height: 1.5),
          ),
          const SizedBox(height: 10),
          if (servers.isEmpty)
            Text(
              'loading agent server types...',
              style: TextStyle(fontFamily: AppTheme.mono, fontSize: 11.5, color: AppTheme.dim),
            ),
          for (final server in servers) ...[
            _AgentServerCard(
              server: server,
              state: state,
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

class _AgentServerCard extends StatelessWidget {
  const _AgentServerCard({required this.server, required this.state});
  final AgentServer server;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface2,
        border: Border.all(color: AppTheme.border),
        borderRadius: const BorderRadius.all(Radius.circular(5)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        server.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppTheme.mono,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TermStatusDot(
                      label: server.connected ? 'live' : 'off',
                      on: server.connected,
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  server.description,
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.dim, height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          TermButton(
            label: server.connected ? '[ sessions ]' : '[ add ]',
            variant: server.connected ? 'connected' : 'ghost',
            small: true,
            onPressed: () => server.connected
                ? _showSessions(context, server)
                : _openSheet(context, server),
          ),
          if (server.connected) ...[
            const SizedBox(width: 6),
            TermButton(
              label: '[ remove ]',
              variant: 'ghost',
              small: true,
              onPressed: () => state.disconnectAgentServer(server.connectorId),
            ),
          ],
        ],
      ),
    );
  }

  void _openSheet(BuildContext context, AgentServer server) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AgentServerSheet(server: server, state: state),
    );
  }

  void _showSessions(BuildContext context, AgentServer server) {
    state.loadAgentSessions(server.connectorId);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AgentSessionsSheet(server: server, state: state),
    );
  }
}

class _AgentServerSheet extends StatefulWidget {
  const _AgentServerSheet({required this.server, required this.state});
  final AgentServer server;
  final AppState state;

  @override
  State<_AgentServerSheet> createState() => _AgentServerSheetState();
}

class _AgentServerSheetState extends State<_AgentServerSheet> {
  final _url = TextEditingController();
  final _token = TextEditingController();
  final _model = TextEditingController();
  final _workspace = TextEditingController();
  String _authStyle = 'none';
  bool _allowPrivate = true;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    _model.dispose();
    _workspace.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final url = _url.text.trim();
    if (url.isEmpty) {
      setState(() => _error = 'enter the base URL of the server you run');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    await widget.state.connectAgentServer(
      connectorId: widget.server.connectorId,
      serverUrl: url,
      authStyle: _authStyle,
      token: _token.text.trim(),
      model: _model.text.trim(),
      workspace: _workspace.text.trim(),
      allowPrivateNetwork: _allowPrivate,
    );
    if (!mounted) return;
    setState(() => _saving = false);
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
                'add ${widget.server.name}',
                style: TextStyle(
                  fontFamily: AppTheme.mono,
                  fontSize: 12,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.amber,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'You bring the server. Vigil connects to it, syncs its '
                'sessions and sends your voice prompts there.',
                style: TextStyle(fontSize: 12, color: AppTheme.dim, height: 1.45),
              ),
              const SizedBox(height: 14),
              _field('server url', _url, 'http://127.0.0.1:4096'),
              _field('access token (optional)', _token, 'password or bearer token'),
              _field('model (openai-compatible only)', _model, 'model id'),
              _field('workspace (optional)', _workspace, '/home/you/project'),
              const SizedBox(height: 4),
              Text(
                'AUTH STYLE',
                style: TextStyle(
                  fontFamily: AppTheme.mono,
                  fontSize: 10,
                  letterSpacing: 1.2,
                  color: AppTheme.dim,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final style in const ['none', 'bearer', 'basic', 'header'])
                    _ModeButton(
                      label: style,
                      selected: _authStyle == style,
                      onTap: () => setState(() => _authStyle = style),
                    ),
                ],
              ),
              Material(
                color: Colors.transparent,
                child: TermToggle(
                  title: 'Private network address',
                  subtitle:
                      'Allow http and private addresses. Only for a server on your own machine or LAN.',
                  value: _allowPrivate,
                  onChanged: (v) => setState(() => _allowPrivate = v),
                ),
              ),
              if (_error != null) ...[
                Text(
                  '! $_error',
                  style: TextStyle(
                    fontFamily: AppTheme.mono,
                    fontSize: 11,
                    color: AppTheme.amber,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  TermButton(
                    label: _saving ? 'connecting...' : 'connect',
                    variant: 'primary',
                    small: true,
                    onPressed: _saving ? null : _save,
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

  Widget _field(String label, TextEditingController controller, String hint) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: TextStyle(
            fontFamily: AppTheme.mono,
            fontSize: 10,
            letterSpacing: 1.2,
            color: AppTheme.dim,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          style: TextStyle(fontFamily: AppTheme.mono, fontSize: 13, color: AppTheme.text),
          decoration: InputDecoration(
            hintText: hint,
            isDense: true,
            fillColor: AppTheme.bg,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _AgentSessionsSheet extends StatelessWidget {
  const _AgentSessionsSheet({required this.server, required this.state});
  final AgentServer server;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
        border: Border(top: BorderSide(color: AppTheme.border)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'sessions on ${server.name}',
            style: TextStyle(
              fontFamily: AppTheme.mono,
              fontSize: 12,
              letterSpacing: 1.5,
              fontWeight: FontWeight.w600,
              color: AppTheme.amber,
            ),
          ),
          const SizedBox(height: 12),
          if (state.agentSessions.isEmpty)
            Text(
              'no sessions found on this server',
              style: TextStyle(fontFamily: AppTheme.mono, fontSize: 11.5, color: AppTheme.dim),
            ),
          for (final session in state.agentSessions)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '${session.id}  ${session.title}',
                style: TextStyle(fontFamily: AppTheme.mono, fontSize: 12, color: AppTheme.text),
              ),
            ),
          const SizedBox(height: 8),
          TermButton(
            label: 'close',
            variant: 'ghost',
            small: true,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}

class _WhatsAppLinkSheet extends StatefulWidget {
  const _WhatsAppLinkSheet({required this.state});
  final AppState state;

  @override
  State<_WhatsAppLinkSheet> createState() => _WhatsAppLinkSheetState();
}

class _WhatsAppLinkSheetState extends State<_WhatsAppLinkSheet> {
  Timer? _timer;
  String _qr = '';
  String _pairing = '';
  String _status = 'connecting';
  bool _linked = false;
  String? _error;

  static const _linkSteps = [
    'Open WhatsApp on this phone',
    'Tap your profile picture, then Settings',
    'Tap Linked devices, then Link a device',
    'Scan the QR code below with a second phone, or use the pairing code',
    'Wait until WhatsApp says Linked',
  ];

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    final service = widget.state.connectorService;
    if (service == null) {
      setState(() => _error = 'The backend is not reachable yet.');
      return;
    }
    await _poll(service, qr: true);
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _poll(service));
  }

  Future<void> _refreshQr() async {
    final service = widget.state.connectorService;
    if (service == null) {
      setState(() => _error = 'The backend is not reachable yet.');
      return;
    }
    setState(() {
      _error = null;
      _status = 'connecting';
    });
    await _poll(service, qr: true);
  }

  Future<void> _poll(ConnectorService service, {bool qr = false}) async {
    try {
      final data = qr
          ? await service.whatsappQr()
          : await service.whatsappStatus();
      if (!mounted) return;
      setState(() {
        _qr = (data['qr_data_url'] ?? _qr).toString();
        _pairing = (data['pairing_code'] ?? _pairing).toString();
        _status = (data['state'] ?? data['status'] ?? _status).toString();
        _linked = data['linked'] == true;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  Image? _qrImage() {
    final raw = _qr;
    if (raw.isEmpty) return null;
    final comma = raw.indexOf(',');
    final payload = comma >= 0 ? raw.substring(comma + 1) : raw;
    try {
      return Image.memory(
        base64Decode(payload),
        width: 220,
        height: 220,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Container(
          width: 220,
          height: 220,
          alignment: Alignment.center,
          color: Colors.white,
          child: const Text(
            'QR image could not be drawn',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Colors.black87),
          ),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final qr = _qrImage();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'link whatsapp',
              style: TextStyle(
                fontFamily: AppTheme.mono,
                fontSize: 12,
                letterSpacing: 1.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.amber,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _linked
                  ? 'Linked. Vigil can read and send your WhatsApp chats by voice.'
                  : 'Scan this code with WhatsApp on this phone to link it to Vigil.',
              style: const TextStyle(fontSize: 12.5, color: AppTheme.text, height: 1.4),
            ),
            const SizedBox(height: 14),
            for (var i = 0; i < _linkSteps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${i + 1}. ',
                      style: TextStyle(
                        fontFamily: AppTheme.mono,
                        fontSize: 12,
                        color: AppTheme.accent,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        _linkSteps[i],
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
            const SizedBox(height: 16),
            if (qr != null)
              Center(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  color: Colors.white,
                  child: qr,
                ),
              ),
            if (qr == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _error != null
                          ? 'The QR code is not available: $_error'
                          : 'Waiting for the QR code from the WhatsApp bridge...',
                      style: TextStyle(
                        fontFamily: AppTheme.mono,
                        fontSize: 11.5,
                        color: _error != null ? AppTheme.amber : AppTheme.dim,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TermButton(
                      label: 'fetch the QR code again',
                      variant: 'ghost',
                      small: true,
                      onPressed: _refreshQr,
                    ),
                  ],
                ),
              ),
            if (_pairing.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                'PAIRING CODE',
                style: TextStyle(
                  fontFamily: AppTheme.mono,
                  fontSize: 10,
                  letterSpacing: 1.2,
                  color: AppTheme.dim,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _pairing,
                style: TextStyle(
                  fontFamily: AppTheme.mono,
                  fontSize: 24,
                  letterSpacing: 4,
                  color: AppTheme.accent,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Or: WhatsApp → Linked devices → Link with phone number.',
                style: const TextStyle(fontSize: 11.5, color: AppTheme.dim),
              ),
            ],
            const SizedBox(height: 14),
            Text(
              'status: $_status',
              style: TextStyle(
                fontFamily: AppTheme.mono,
                fontSize: 11,
                color: AppTheme.dim,
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '$_error',
                  style: TextStyle(
                    fontFamily: AppTheme.mono,
                    fontSize: 11,
                    color: AppTheme.amber,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            TermButton(
              label: 'close',
              variant: 'ghost',
              small: true,
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
  }
}
