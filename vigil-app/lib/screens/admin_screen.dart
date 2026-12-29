import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

/// The operator space: what this installation is doing right now, who is
/// using it, and how much of the shared model pool is in use.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, required this.state});
  final AppState state;

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  Map<String, dynamic> _overview = const {};
  List<Map<String, dynamic>> _users = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final overview = await widget.state.adminOverview();
      final users = await widget.state.adminUsers();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _users = users;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  String _text(dynamic value) => value == null ? '-' : value.toString();

  @override
  Widget build(BuildContext context) {
    final pool = _overview['model_pool'];
    final poolMap = pool is Map
        ? pool.map((key, value) => MapEntry(key.toString(), value))
        : const <String, dynamic>{};

    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        title: Text('admin',
            style: TextStyle(
                fontFamily: AppTheme.mono, color: AppTheme.accent, fontSize: 18)),
        actions: [
          IconButton(
            key: const Key('admin-refresh'),
            onPressed: _load,
            icon: const Icon(Icons.refresh, color: AppTheme.dim),
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: Text('loading...',
                  style: TextStyle(
                      fontFamily: AppTheme.mono, color: AppTheme.dim)))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Text(_error!,
                      key: const Key('admin-error'),
                      style: TextStyle(
                          fontFamily: AppTheme.mono, color: AppTheme.red)),
                Text('INSTALLATION',
                    style: TextStyle(
                        fontFamily: AppTheme.mono,
                        color: AppTheme.dim,
                        fontSize: 11,
                        letterSpacing: 1.5)),
                const SizedBox(height: 10),
                TermPanel(
                  title: 'COUNTERS',
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      TermStatCard(
                          label: 'users', value: _text(_overview['users'])),
                      TermStatCard(
                          label: 'groups', value: _text(_overview['groups'])),
                      TermStatCard(
                          label: 'messages',
                          value: _text(_overview['messages'])),
                      TermStatCard(
                          label: 'alerts', value: _text(_overview['alerts'])),
                      TermStatCard(
                          label: 'rules', value: _text(_overview['rules'])),
                      TermStatCard(
                          label: 'targets',
                          value: _text(_overview['targets'])),
                      TermStatCard(
                          label: 'connectors',
                          value: _text(_overview['connectors'])),
                      TermStatCard(
                          label: 'calls',
                          value: _text(_overview['call_messages'])),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TermPanel(
                  title: 'SHARED MODEL POOL',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'one allowance for everybody',
                        style: TextStyle(
                            fontFamily: AppTheme.mono,
                            color: AppTheme.dim,
                            fontSize: 11),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          TermStatCard(
                              label: 'in flight',
                              value: _text(poolMap['in_flight'])),
                          TermStatCard(
                              label: 'limit',
                              value: _text(poolMap['limit'])),
                          TermStatCard(
                              label: 'per person',
                              value: _text(poolMap['per_user'])),
                          TermStatCard(
                              label: 'window',
                              value: '${_text(poolMap['window'])}s'),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TermPanel(
                  title: 'PEOPLE',
                  child: _users.isEmpty
                      ? Text('no accounts yet',
                          style: TextStyle(
                              fontFamily: AppTheme.mono, color: AppTheme.dim))
                      : Column(
                          children: _users
                              .map((user) => TermLogRow(
                                    text: _text(user['name'] ?? user['email']),
                                    badge: user['is_admin'] == true
                                        ? 'admin'
                                        : _text(user['auth_method']),
                                  ))
                              .toList(),
                        ),
                ),
              ],
            ),
    );
  }
}
