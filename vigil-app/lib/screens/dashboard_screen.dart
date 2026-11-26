import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final liveCount = state.connectors.where((c) => c.isConnected).length;
    final highCount =
        state.messages.where((m) => (m.score ?? 0) >= 7).length;
    final liveConnectors =
        state.connectors.where((c) => c.isConnected).toList();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const TermHeader('overview', kicker: 'all channels · streaming'),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(
              child: TermStatCard(
                label: 'status',
                value: liveCount > 0 ? 'ONLINE' : 'STANDBY',
                valueColor: liveCount > 0 ? AppTheme.accent : AppTheme.dim,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TermStatCard(
                label: 'messages / hr',
                value: '${state.messages.length}',
              ),
            ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TermStatCard(
                label: 'high importance',
                value: '$highCount',
                valueColor: AppTheme.amber,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TermStatCard(
                label: 'sources live',
                value: '$liveCount/9',
              ),
            ),
          ]),
          const SizedBox(height: 16),
          TermPanel(
            title: 'LIVE FEED',
            status: 'streaming',
            statusLive: true,
            child: state.feed.isEmpty
                ? const Text('—',
                    style: TextStyle(color: AppTheme.dim))
                : Column(
                    children: [
                      for (final f in state.feed)
                        TermLogRow(
                          time: _fmtTime(f.ts),
                          source: f.source?.name.toUpperCase(),
                          badge: f.badge == 'amber' || f.badge == 'ALERT'
                              ? 'high'
                              : f.badge,
                          text: f.text,
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          const TermPanel(
            title: 'LAST COMMAND',
            child: Row(children: [
              Text('\$ ', style: TextStyle(color: AppTheme.accent)),
              Expanded(
                child: Text('check sales group --today',
                    style: AppTheme.textStyle),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          TermPanel(
            title: 'SOURCES',
            child: liveConnectors.isEmpty
                ? const Text('no live sources',
                    style: TextStyle(color: AppTheme.dim))
                : Column(
                    children: [
                      for (final c in liveConnectors)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            mainAxisAlignment:
                                MainAxisAlignment.spaceBetween,
                            children: [
                              Text(c.name, style: AppTheme.textStyle),
                              const TermStatusDot(label: 'live', on: true),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  String _fmtTime(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

