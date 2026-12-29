import 'package:flutter/material.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, required this.state});
  final AppState state;
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
  }

  bool get _access => widget.state.permissions.granted('notification_access');

  Future<void> _refresh() async {
    await widget.state.loadNotifications();
  }

  String _ago(DateTime ts) {
    final d = DateTime.now().difference(ts);
    if (d.inMinutes < 1) return 'now';
    if (d.inMinutes < 60) return '${d.inMinutes}m';
    if (d.inHours < 24) return '${d.inHours}h';
    return '${d.inDays}d';
  }

  Future<void> _reply(NotificationEntry n) async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text(
          'reply to ${n.title.isEmpty ? n.appLabel : n.title}',
          style: TextStyle(
              fontFamily: AppTheme.mono, color: AppTheme.accent, fontSize: 14),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 1,
          maxLines: 4,
          style: TextStyle(fontFamily: AppTheme.mono, color: AppTheme.text),
          decoration: const InputDecoration(hintText: 'type your reply'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('send'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text == null || text.isEmpty) return;
    final ok = await widget.state.replyToNotification(n.key, text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'reply sent via ${n.appLabel}' : 'could not reply',
          style: TextStyle(fontFamily: AppTheme.mono)),
      backgroundColor: AppTheme.surface2,
    ));
  }

  Widget _card(NotificationEntry n) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppTheme.accent.withOpacity(.12),
                    border: Border.all(color: AppTheme.accent),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Icon(Icons.notifications_active_outlined,
                      color: AppTheme.accent, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        n.appLabel.toUpperCase(),
                        style: TextStyle(
                          fontFamily: AppTheme.mono,
                          color: AppTheme.accent,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          letterSpacing: .6,
                        ),
                      ),
                      if (n.title.isNotEmpty)
                        Text(
                          n.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AppTheme.mono,
                            color: AppTheme.text,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(_ago(n.postedAt),
                    style: const TextStyle(
                        color: AppTheme.dim, fontSize: 10)),
              ],
            ),
            if (n.body.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                n.body,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: AppTheme.text.withOpacity(.88), fontSize: 12),
              ),
            ],
            if (n.canReply) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: TermButton(
                  label: 'reply',
                  variant: 'ghost',
                  small: true,
                  onPressed: () => _reply(n),
                ),
              ),
            ],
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
        listenable: Listenable.merge([widget.state, widget.state.permissions]),
        builder: (context, _) {
          final items = widget.state.notifications;
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const TermHeader('inbox',
                    kicker: 'notifications you can answer from here'),
                const SizedBox(height: 14),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  TermButton(
                    label: '↻ refresh',
                    variant: 'ghost',
                    small: true,
                    onPressed: _refresh,
                  ),
                  if (!_access)
                    TermButton(
                      label: 'enable notification access',
                      variant: 'primary',
                      small: true,
                      onPressed: () =>
                          widget.state.permissions.openSettings(
                              'notification_access'),
                    ),
                ]),
                const SizedBox(height: 14),
                if (!_access)
                  TermPanel(
                    title: 'notification access is off',
                    accent: AppTheme.amber,
                    child: Text(
                      'Vigil cannot see notifications until "VIGIL notification '
                      'reader" is enabled in Android notification access. Turn it '
                      'on, then refresh.',
                      style: TextStyle(
                          color: AppTheme.dim,
                          fontFamily: AppTheme.mono,
                          fontSize: 11,
                          height: 1.5),
                    ),
                  ),
                if (items.isEmpty && _access)
                  TermPanel(
                    title: 'no notifications yet',
                    child: Text(
                      'When WhatsApp, Telegram, SMS or any app posts a '
                      'notification it appears here, streamed live, with a reply '
                      'button when the app allows it.',
                      style: TextStyle(
                          color: AppTheme.dim,
                          fontFamily: AppTheme.mono,
                          fontSize: 11,
                          height: 1.5),
                    ),
                  ),
                for (final n in items) _card(n),
              ],
            ),
          );
        },
      ),
    );
  }
}
