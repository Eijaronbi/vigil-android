import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import '../models/models.dart';
import 'app_theme.dart';

/// Maps a connector's icon key to a real brand glyph + color. Fallback is a
/// link icon when a connector (e.g. from the backend) has an unknown key.
class ConnectorBrand {
  static const fallback = (icon: FontAwesomeIcons.link, color: AppTheme.dim);

  static const _brands = <String, ({FaIconData icon, Color color})>{
    'telegram': (icon: FontAwesomeIcons.telegram, color: Color(0xFF26A5E4)),
    'whatsapp': (icon: FontAwesomeIcons.whatsapp, color: Color(0xFF25D366)),
    'gmail': (icon: FontAwesomeIcons.envelope, color: Color(0xFFEA4335)),
    'instagram': (icon: FontAwesomeIcons.instagram, color: Color(0xFFE4405F)),
    'facebook': (icon: FontAwesomeIcons.facebook, color: Color(0xFF1877F2)),
    'rss': (icon: FontAwesomeIcons.rss, color: Color(0xFFFFA500)),
    'discord': (icon: FontAwesomeIcons.discord, color: Color(0xFF5865F2)),
    'slack': (icon: FontAwesomeIcons.slack, color: Color(0xFFE01E5A)),
    'x': (icon: FontAwesomeIcons.xTwitter, color: Color(0xFF1DA1F2)),
    'twitter': (icon: FontAwesomeIcons.xTwitter, color: Color(0xFF1DA1F2)),
  };

  static ({FaIconData icon, Color color}) forName(String iconName) =>
      _brands[iconName.toLowerCase()] ?? fallback;

  static ({FaIconData icon, Color color}) forConnector(Connector c) =>
      forName(c.iconName);
}
