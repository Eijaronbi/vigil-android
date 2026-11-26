import 'package:flutter/material.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key, required this.state});
  final AppState state;
  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  String _filter = 'all';

  List<Message> get _filtered {
    final all = widget.state.messages;
    return switch (_filter) {
      'high' => all.where((m) => m.badge == 'high').toList(),
      'medium' => all.where((m) => m.badge == 'med').toList(),
      'low' => all.where((m) => m.badge == 'low').toList(),
      _ => all,
    };
  }

  @override
  Widget build(BuildContext context) {
    final shown = _filtered;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const TermHeader('messages', kicker: 'classified 0-10'),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in const ['all', 'high', 'medium', 'low'])
                TermChip(
                  label: f,
                  selected: _filter == f,
                  onTap: () => setState(() => _filter = f),
                ),
            ],
          ),
          const SizedBox(height: 14),
          TermPanel(
            title: 'message log',
            status: '${shown.length} messages',
            statusLive: true,
            child: Column(
              children: [
                for (final m in shown)
                  _MessageRow(message: m),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageRow extends StatelessWidget {
  const _MessageRow({required this.message});
  final Message message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('--:--',
              style: TextStyle(color: AppTheme.dim, fontSize: 11)),
          const SizedBox(width: 8),
          Text(
            message.source.name.toUpperCase(),
            style: const TextStyle(color: AppTheme.amber, fontSize: 11),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: 1,
            child: Text(
              message.senderName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppTheme.dim, fontSize: 11),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Text(
              message.text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppTheme.text, fontSize: 11),
            ),
          ),
          const SizedBox(width: 8),
          TermBadge(level: message.badge, score: '${message.score}'),
        ],
      ),
    );
  }
}

