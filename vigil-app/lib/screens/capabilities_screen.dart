import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

class CapabilitiesScreen extends StatelessWidget {
  const CapabilitiesScreen({super.key, required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) {
    const rows = [
      'Media control', 'App launcher', 'Accessibility actions',
      'Device status', 'Clipboard', 'Locked-screen replies',
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const TermHeader('PHONE CAPABILITIES', kicker: 'what vigil can do'),
        const Text('Android-only preview', style: TextStyle(color: AppTheme.amber)),
        const SizedBox(height: 12),
        for (final r in rows)
          Card(
            child: ListTile(leading: const Icon(Icons.smartphone), title: Text(r),
                trailing: const Text('ready', style: TextStyle(color: AppTheme.accent))),
          ),
      ],
    );
  }
}

