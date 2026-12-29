import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/connector_brand.dart';
import '../theme/terminal_widgets.dart';

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key, required this.state});
  final AppState state;
  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  static const _newPlatforms = [
    'WhatsApp',
    'Telegram',
    'Slack',
    'Facebook',
    'Instagram',
    'X / Web',
    'Gmail',
    'RSS feed',
  ];
  static const _advancedPlatforms = [
    'Telegram',
    'WhatsApp',
    'Facebook',
    'Instagram',
    'X / Web',
    'Slack',
    'Discord',
    'Gmail',
    'RSS feed',
  ];
  static const _alertTypes = [
    'Speech (TTS)',
    'Push notification',
    'Both',
  ];

  String _platform = 'WhatsApp';
  String _watchKind = 'public';
  String _target = '';
  String _alertType = 'Speech (TTS)';
  int _repeat = 1;
  String _armStatus = '';
  bool _armStatusError = false;
  bool _showNew = false;
  bool _showAdvanced = false;

  String _advPlatform = 'Telegram';
  String _advKind = 'link';
  String _advTarget = '';
  final List<({String platform, String kind, String target})> _watchList = [];

  String _platformId(String label) {
    if (label == 'X / Web') return 'x';
    if (label == 'RSS feed') return 'rss';
    return label.toLowerCase();
  }

  Connector? _connectorFor(Alert a) {
    for (final c in widget.state.connectors) {
      if (a.platform == c.id) return c;
    }
    return null;
  }

  void _armAlert() {
    final target = _target.trim();
    if (target.isEmpty) {
      setState(() {
        _armStatus = 'enter a target first';
        _armStatusError = true;
      });
      return;
    }
    final label = _watchKind == 'public'
        ? 'Public posts · $target'
        : 'Contact watch · $target';
    widget.state.addAlert(Alert(
      platform: _platformId(_platform),
      title: label,
      target: target,
      kind: _watchKind,
      alertType: _alertType,
      repeatMinutes: _repeat,
    ));
    setState(() {
      _showNew = false;
      _target = '';
      _armStatus = '✓ armed';
      _armStatusError = false;
    });
  }

  void _addWatchEntry() {
    final target = _advTarget.trim();
    if (target.isEmpty) return;
    setState(() {
      _watchList.add((platform: _advPlatform, kind: _advKind, target: target));
      _advTarget = '';
    });
  }

  void _removeWatchEntry(int index) {
    setState(() => _watchList.removeAt(index));
  }

  void _armAll() {
    for (final e in _watchList) {
      widget.state.addAlert(Alert(
        platform: _platformId(e.platform),
        title: 'Watch ${e.kind} · ${e.target}',
        target: e.target,
        kind: 'watch',
        alertType: 'Speech (TTS)',
        repeatMinutes: 1,
      ));
    }
    setState(() => _watchList.clear());
  }

  void _simulate() {
    final armed = widget.state.alerts.where((a) => a.enabled).toList();
    if (armed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('no armed alerts'),
        backgroundColor: AppTheme.surface2,
      ));
      return;
    }
    widget.state.fireAlert(armed.first.id);
  }

  Widget _dropdown<T>({
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return DropdownButtonFormField<T>(
      value: value,
      dropdownColor: AppTheme.surface,
      style: const TextStyle(color: AppTheme.text, fontSize: 12),
      items: items,
      onChanged: onChanged,
    );
  }

  Widget _chip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(.12),
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: AppTheme.mono,
          color: color,
          fontSize: 9,
          letterSpacing: .5,
        ),
      ),
    );
  }

  Widget _rep(Alert a) {
    final text = a.fired ? '● firing' : (a.enabled ? '● on' : '○ off');
    final color =
        a.fired ? AppTheme.red : (a.enabled ? AppTheme.accent : AppTheme.dim);
    if (a.fired) return _BlinkingText(text, color: color);
    return Text(
      text,
      style: TextStyle(
        fontFamily: AppTheme.mono,
        color: color,
        fontSize: 10,
        letterSpacing: 1,
      ),
    );
  }

  Widget _dangerButton(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.transparent,
          border: Border.all(color: AppTheme.red),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AppTheme.mono,
            color: AppTheme.red,
            fontSize: 10,
            letterSpacing: 1,
          ),
        ),
      ),
    );
  }

  Widget _alertCard(Alert a) {
    final connector = _connectorFor(a);
    final brand =
        connector != null ? ConnectorBrand.forConnector(connector) : null;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (brand != null)
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: brand.color.withOpacity(.15),
                      border: Border.all(color: brand.color),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: FaIcon(brand.icon, color: brand.color, size: 18),
                  )
                else
                  const Icon(Icons.notifications,
                      color: AppTheme.dim, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        connector?.name ?? a.platform,
                        style: TextStyle(
                          fontFamily: AppTheme.mono,
                          color: AppTheme.text,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          _chip(a.kind == 'public' ? 'public page' : 'watch',
                              AppTheme.accent),
                          _chip(a.alertType, AppTheme.amber),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${a.title} · repeat ${a.repeatMinutes} min',
                        style:
                            const TextStyle(color: AppTheme.dim, fontSize: 10),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _rep(a),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 6, children: [
              if (a.fired)
                TermButton(
                  label: 'acknowledge',
                  variant: 'ghost',
                  small: true,
                  onPressed: () => widget.state.acknowledgeAlert(a.id),
                ),
              TermButton(
                label: a.enabled ? 'disable' : 'enable',
                variant: 'ghost',
                small: true,
                onPressed: () => widget.state.toggleAlert(a.id),
              ),
              _dangerButton('delete', () => widget.state.deleteAlert(a.id)),
            ]),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const TermHeader(
                'alerts',
                kicker: 'watch targets across platforms',
              ),
              const SizedBox(height: 14),
              Wrap(spacing: 8, runSpacing: 8, children: [
                TermButton(
                  label: '+ new alert',
                  variant: 'ghost',
                  small: true,
                  onPressed: () => setState(() => _showNew = !_showNew),
                ),
                TermButton(
                  label: 'advanced setup',
                  variant: 'ghost',
                  small: true,
                  onPressed: () =>
                      setState(() => _showAdvanced = !_showAdvanced),
                ),
                TermButton(
                  label: 'simulate alert',
                  variant: 'ghost',
                  small: true,
                  onPressed: _simulate,
                ),
              ]),
              const SizedBox(height: 10),
              Text(
                '${widget.state.alerts.length} armed',
                style: TextStyle(
                  fontFamily: AppTheme.mono,
                  color: AppTheme.dim,
                  fontSize: 10,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 12),
              if (_showNew) ...[
                TermPanel(
                  title: 'new alert',
                  accent: AppTheme.accent,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _dropdown<String>(
                        value: _platform,
                        items: [
                          for (final p in _newPlatforms)
                            DropdownMenuItem(value: p, child: Text(p)),
                        ],
                        onChanged: (v) =>
                            setState(() => _platform = v ?? _platform),
                      ),
                      const SizedBox(height: 12),
                      _dropdown<String>(
                        value: _watchKind,
                        items: const [
                          DropdownMenuItem(
                            value: 'public',
                            child: Text('Public page — Jina pulls posts'),
                          ),
                          DropdownMenuItem(
                            value: 'watch',
                            child: Text('Contact / number / group / channel'),
                          ),
                        ],
                        onChanged: (v) =>
                            setState(() => _watchKind = v ?? _watchKind),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        decoration: const InputDecoration(
                          labelText: 'target',
                          hintText: 'page / number / group / channel',
                        ),
                        onChanged: (v) => setState(() {
                          _target = v;
                          if (_armStatusError) {
                            _armStatus = '';
                            _armStatusError = false;
                          }
                        }),
                      ),
                      const SizedBox(height: 12),
                      _dropdown<String>(
                        value: _alertType,
                        items: [
                          for (final t in _alertTypes)
                            DropdownMenuItem(value: t, child: Text(t)),
                        ],
                        onChanged: (v) =>
                            setState(() => _alertType = v ?? _alertType),
                      ),
                      const SizedBox(height: 12),
                      _dropdown<int>(
                        value: _repeat,
                        items: [
                          for (var i = 1; i <= 5; i++)
                            DropdownMenuItem(value: i, child: Text('$i min')),
                        ],
                        onChanged: (v) =>
                            setState(() => _repeat = v ?? _repeat),
                      ),
                      const SizedBox(height: 16),
                      Row(children: [
                        TermButton(
                          label: 'arm alert',
                          variant: 'primary',
                          onPressed: _armAlert,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _armStatus.isNotEmpty
                              ? (_armStatusError
                                  ? _BlinkingText(
                                      _armStatus,
                                      color: AppTheme.amber,
                                    )
                                  : Text(
                                      _armStatus,
                                      style: TextStyle(
                                        fontFamily: AppTheme.mono,
                                        color: AppTheme.accent,
                                        fontSize: 10,
                                        letterSpacing: 1,
                                      ),
                                    ))
                              : const SizedBox.shrink(),
                        ),
                      ]),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (_showAdvanced) ...[
                TermPanel(
                  title: 'advanced setup — monitor across platforms',
                  accent: AppTheme.accent,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _dropdown<String>(
                        value: _advPlatform,
                        items: [
                          for (final p in _advancedPlatforms)
                            DropdownMenuItem(value: p, child: Text(p)),
                        ],
                        onChanged: (v) =>
                            setState(() => _advPlatform = v ?? _advPlatform),
                      ),
                      const SizedBox(height: 12),
                      _dropdown<String>(
                        value: _advKind,
                        items: const [
                          DropdownMenuItem(value: 'link', child: Text('Link')),
                          DropdownMenuItem(
                              value: 'group', child: Text('Group')),
                          DropdownMenuItem(
                            value: 'person',
                            child: Text('Person'),
                          ),
                        ],
                        onChanged: (v) =>
                            setState(() => _advKind = v ?? _advKind),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        decoration: const InputDecoration(labelText: 'target'),
                        onChanged: (v) => setState(() => _advTarget = v),
                      ),
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TermButton(
                          label: '+ add to watch list',
                          variant: 'ghost',
                          small: true,
                          onPressed: _addWatchEntry,
                        ),
                      ),
                      if (_watchList.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        for (var i = 0; i < _watchList.length; i++)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(children: [
                              Expanded(
                                child: Text(
                                  '${_watchList[i].platform} · ${_watchList[i].kind} · ${_watchList[i].target}',
                                  style: TextStyle(
                                    fontFamily: AppTheme.mono,
                                    color: AppTheme.text,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                              InkWell(
                                onTap: () => _removeWatchEntry(i),
                                child: const Padding(
                                  padding: EdgeInsets.all(4),
                                  child: Text(
                                    '×',
                                    style: TextStyle(
                                      color: AppTheme.red,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                              ),
                            ]),
                          ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TermButton(
                            label: 'arm all as alerts',
                            variant: 'primary',
                            onPressed: _armAll,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              for (final a in widget.state.alerts) _alertCard(a),
            ],
          );
        },
      ),
    );
  }
}

class _BlinkingText extends StatefulWidget {
  const _BlinkingText(this.text, {this.color = AppTheme.red});
  final String text;
  final Color color;

  @override
  State<_BlinkingText> createState() => _BlinkingTextState();
}

class _BlinkingTextState extends State<_BlinkingText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 1.0, end: 0.2).animate(_controller),
      child: Text(
        widget.text,
        style: TextStyle(
          fontFamily: AppTheme.mono,
          color: widget.color,
          fontSize: 10,
          letterSpacing: 1,
        ),
      ),
    );
  }
}
