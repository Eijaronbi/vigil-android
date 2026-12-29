import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final liveCount = state.statInt('sources_live');
    final totalSources = state.statInt('sources_total');
    final connectorCount = state.connectors.length;
    final connectedConnectors =
        state.connectors.where((c) => c.isConnected).length;
    final messagesLastHour = state.statInt('messages_last_hour');
    final highLastHour = state.statInt('high_importance_last_hour');
    final liveConnectors =
        state.connectors.where((c) => c.isConnected).toList();
    final totalSourcesLabel = totalSources > 0 ? totalSources : connectorCount;
    final online = liveCount > 0 || connectedConnectors > 0;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TermHeader('overview',
              kicker: online ? 'connected · streaming' : 'not connected yet'),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(
              child: TermStatCard(
                label: 'status',
                value: online ? 'ONLINE' : 'STANDBY',
                valueColor: online ? AppTheme.accent : AppTheme.dim,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TermStatCard(
                label: 'messages / hr',
                value: '$messagesLastHour',
              ),
            ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TermStatCard(
                label: 'high importance',
                value: '$highLastHour',
                valueColor: AppTheme.amber,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TermStatCard(
                label: 'sources live',
                value: '$liveCount/$totalSourcesLabel',
              ),
            ),
          ]),
          const SizedBox(height: 16),
          TermPanel(
            title: 'LIVE FEED',
            status: state.isLive ? 'streaming' : 'idle',
            statusLive: state.isLive,
            child: state.feed.isEmpty
                ? Text(
                    state.isLive
                        ? 'Waiting for the first message.'
                        : 'Not connected to the backend yet.',
                    style: const TextStyle(color: AppTheme.dim, fontSize: 11.5),
                  )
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
          TermPanel(
            title: 'LAST COMMAND',
            child: state.lastCommand.isEmpty
                ? const Text(
                    'Nothing said yet. Use the Voice or Music tab.',
                    style: TextStyle(color: AppTheme.dim, fontSize: 11.5),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Text('\$ ', style: TextStyle(color: AppTheme.accent)),
                        Expanded(
                          child: Text(state.lastCommand,
                              style: AppTheme.textStyle),
                        ),
                      ]),
                      if (state.lastReply.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          '→ ${state.lastReply}',
                          style: TextStyle(
                              color: AppTheme.accent,
                              fontFamily: AppTheme.mono,
                              fontSize: 12),
                        ),
                      ],
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          TermPanel(
            title: 'SOURCES',
            status: liveConnectors.isEmpty
                ? 'none'
                : '${liveConnectors.length} live',
            child: liveConnectors.isEmpty
                ? Text(
                    totalSources > 0
                        ? 'No source has sent a message in the last hour.'
                        : 'No source is connected. Add one in the Links tab.',
                    style: const TextStyle(color: AppTheme.dim, fontSize: 11.5),
                  )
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
