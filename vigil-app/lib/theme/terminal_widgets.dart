import 'package:flutter/material.dart';
import 'app_theme.dart';

/// Terminal-style screen header: a `$` prompt followed by the title and an
/// optional kicker line, matching `.view-header h1` in vigil-terminal-app.html.
class TermHeader extends StatelessWidget {
  const TermHeader(this.title, {super.key, this.kicker});
  final String title;
  final String? kicker;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            const Text('\$ ',
                style: TextStyle(color: AppTheme.accent, fontSize: 18)),
            Flexible(
              child: Text(
                title,
                style: const TextStyle(
                    color: AppTheme.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        if (kicker != null) ...[
          const SizedBox(height: 4),
          Text(
            kicker!.toUpperCase(),
            style: TextStyle(
                fontFamily: AppTheme.mono,
                color: AppTheme.dim,
                fontSize: 10,
                letterSpacing: 1.5),
          ),
        ],
        const SizedBox(height: 18),
      ],
    );
  }
}

/// Bordered panel with an optional title header, matching `.panel` and
/// `.terminal-block` in the template.
class TermPanel extends StatelessWidget {
  const TermPanel(
      {super.key,
      this.title,
      this.status,
      this.statusLive = false,
      this.accent = AppTheme.dim,
      required this.child});
  final String? title;
  final String? status;
  final bool statusLive;
  final Color accent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border.all(color: AppTheme.border),
        borderRadius: const BorderRadius.all(Radius.circular(6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null || status != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: const BoxDecoration(
                color: AppTheme.surface2,
                border: Border(bottom: BorderSide(color: AppTheme.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title ?? '',
                      style: TextStyle(
                        fontFamily: AppTheme.mono,
                        color: accent,
                        fontSize: 11,
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (status != null)
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      if (statusLive) ...[
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppTheme.accent,
                            boxShadow: [
                              BoxShadow(
                                  color: AppTheme.accent.withOpacity(.6),
                                  blurRadius: 6)
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        status!,
                        style: TextStyle(
                          fontFamily: AppTheme.mono,
                          color: statusLive ? AppTheme.accent : AppTheme.dim,
                          fontSize: 11,
                          letterSpacing: 1,
                        ),
                      ),
                    ]),
                ],
              ),
            ),
          Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: child),
        ],
      ),
    );
  }
}

/// Stat card used in the dashboard grid, matching `.stat-card`.
class TermStatCard extends StatelessWidget {
  const TermStatCard(
      {super.key,
      required this.value,
      required this.label,
      this.valueColor = AppTheme.text});
  final String value;
  final String label;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        border: Border.all(color: AppTheme.border),
        borderRadius: const BorderRadius.all(Radius.circular(6)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: TextStyle(
                fontFamily: AppTheme.mono,
                color: AppTheme.dim,
                fontSize: 10,
                letterSpacing: 1.2),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
                fontFamily: AppTheme.mono,
                color: valueColor,
                fontSize: 22,
                fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

/// A small live/off dot + uppercase label, matching `.status-dot`.
class TermStatusDot extends StatelessWidget {
  const TermStatusDot({super.key, this.label = 'live', this.on = true});
  final String label;
  final bool on;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on ? AppTheme.accent : AppTheme.dim,
            boxShadow: on
                ? [BoxShadow(color: AppTheme.accent.withOpacity(.6), blurRadius: 6)]
                : null,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label.toUpperCase(),
          style: TextStyle(
            fontFamily: AppTheme.mono,
            color: on ? AppTheme.accent : AppTheme.dim,
            fontSize: 10,
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }
}

/// A toggle row (label + sub + HTML-style switch), matching `.toggle-row`.
class TermToggle extends StatelessWidget {
  const TermToggle(
      {super.key,
      required this.title,
      required this.subtitle,
      required this.value,
      required this.onChanged});
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(color: AppTheme.text, fontSize: 12)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: const TextStyle(
                        color: AppTheme.dim, fontSize: 10)),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

/// Filter/status chip matching `.chip` / `.wake-chip`.
class TermChip extends StatelessWidget {
  const TermChip(
      {super.key,
      required this.label,
      this.selected = false,
      this.onTap,
      this.pill = false});
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final bool pill;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(pill ? 20 : 3),
      child: Container(
        padding: EdgeInsets.symmetric(
            horizontal: pill ? 12 : 14, vertical: pill ? 5 : 6),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          border: Border.all(
              color: selected ? AppTheme.accent : AppTheme.border),
          borderRadius: BorderRadius.circular(pill ? 20 : 3),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AppTheme.mono,
            fontSize: 10,
            letterSpacing: 1,
            color: selected ? AppTheme.accent : AppTheme.dim,
          ),
        ),
      ),
    );
  }
}

/// Importance badge matching `.badge` (high/med/low).
class TermBadge extends StatelessWidget {
  const TermBadge({super.key, required this.level, this.score});
  final String level; // high | med | low
  final String? score;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (level) {
      'high' => (AppTheme.red, Colors.black),
      'med' => (AppTheme.amber, Colors.black),
      _ => (AppTheme.accentDim, AppTheme.accent),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
          color: bg, borderRadius: BorderRadius.circular(3)),
      child: Text(
        score == null ? level.toUpperCase() : '$level $score',
        style: TextStyle(
            fontFamily: AppTheme.mono,
            color: fg,
            fontSize: 10,
            letterSpacing: 0.5,
            fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// One live-feed / message log row, matching `.log-entry`.
class TermLogRow extends StatelessWidget {
  const TermLogRow({
    super.key,
    this.time,
    required this.text,
    this.source,
    this.badge,
    this.score,
  });
  final String? time;
  final String text;
  final String? source;
  final String? badge;
  final String? score;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (time != null) ...[
            Text(time!,
                style: const TextStyle(color: AppTheme.dim, fontSize: 11)),
            const SizedBox(width: 8),
          ],
          if (source != null) ...[
            Text(source!,
                style: const TextStyle(color: AppTheme.amber, fontSize: 11)),
            const SizedBox(width: 8),
          ],
          if (badge != null) ...[
            TermBadge(level: badge!, score: score),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(text,
                style: const TextStyle(color: AppTheme.text, fontSize: 11)),
          ),
        ],
      ),
    );
  }
}

/// Terminal-style text button matching `.btn` ghost/primary variants.
class TermButton extends StatelessWidget {
  const TermButton(
      {super.key,
      required this.label,
      this.onPressed,
      this.variant = 'ghost',
      this.full = false,
      this.small = false});
  final String label;
  final VoidCallback? onPressed;
  final String variant; // ghost | primary | connected
  final bool full;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = switch (variant) {
      'primary' => (AppTheme.accent, AppTheme.bg, AppTheme.accent),
      'connected' => (Colors.transparent, AppTheme.dim, AppTheme.border),
      _ => (Colors.transparent, AppTheme.accent, AppTheme.accent),
    };
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(4),
        child: Container(
          width: full ? double.infinity : null,
          padding: EdgeInsets.symmetric(
              horizontal: small ? 10 : 18, vertical: small ? 6 : 10),
          decoration: BoxDecoration(
              color: bg,
              border: Border.all(color: border),
              borderRadius: BorderRadius.circular(4)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment:
                full ? MainAxisAlignment.center : MainAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontFamily: AppTheme.mono,
                  color: fg,
                  fontSize: small ? 10 : 11,
                  letterSpacing: 1,
                  fontWeight: variant == 'primary' ? FontWeight.w600 : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

