// lib/screens/voice_screen.dart
import 'dart:async';

import 'package:flutter/material.dart';
import '../services/tts_service.dart';
import '../services/wake_word_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

class VoiceScreen extends StatefulWidget {
  const VoiceScreen({super.key, required this.state});
  final AppState state;
  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  static const _presets = [
    'VIGIL', 'Hey Vigil', 'Jarvis', 'Commander',
    'Dude', 'Computer', 'Boss', 'Morning Star',
  ];

  static const _fallbackVoices = [
    'Vigil (Neutral)', 'Vigil (Female)', 'Vigil (Deep)',
    'US · Avery (male)', 'US · Casey (female)', 'US · Drew (male)',
    'US · Jordy (female)', 'US · Kai (female)', 'US · Zuri (female)',
    'UK · Charlotte (female)', 'UK · James (male)', 'UK · Olivia (female)',
    'UK · William (male)',
    'DE · Hannah (female)', 'DE · Sebastian (male)', 'FR · Charlotte (female)',
    'FR · Léo (male)', 'ES · Sofia (female)', 'ES · Diego (male)',
    'IT · Giulia (female)', 'IT · Marco (male)', 'NL · Femke (female)',
    'NL · Daan (male)',
    'AR · Layla (female)', 'AR · Omar (male)', 'NG · Ade (male)',
    'NG · Chiamaka (female)',
    'HI · Priya (female)', 'HI · Arjun (male)', 'JA · Hana (female)',
    'JA · Riku (male)', 'KO · Minji (female)', 'ZH · Mei (female)',
  ];

  static const _commands = [
    ('"Vigil, pause alerts"', 'pauses TTS for 15 min'),
    ('"Vigil, resume"', 'resumes alerts'),
    ('"check the sales group"', 'summarizes group today'),
    ('"what\'s urgent?"', 'lists high-importance messages'),
    ('"reply to @priya"', 'drafts + sends via Cloud API'),
    ('"call the API for me"', 'hits Vigil Voice REST endpoints'),
  ];

  static const _waveHeights = [
    8.0, 16.0, 24.0, 30.0, 22.0, 14.0, 10.0, 18.0,
    26.0, 30.0, 20.0, 12.0, 8.0, 16.0, 24.0, 10.0,
  ];

  final WakeWordService _wakeWord = WakeWordService();
  final TextEditingController _sttController =
      TextEditingController(text: 'Google Speech');
  final TextEditingController _wakeController = TextEditingController();

  TTSService? _tts;
  StreamSubscription<String>? _wakeSub;

  String _wake = 'VIGIL';
  bool _wakeEnabled = false;
  bool _listening = false;
  bool _everListened = false;
  String _transcript = '';
  String _reply = '';

  List<String> _voices = List<String>.from(_fallbackVoices);
  String? _selectedVoice;

  TTSService get _ttsSvc => _tts ??= TTSService();

  String get _status {
    if (_listening) return 'listening';
    return _everListened ? 'idle' : 'standby';
  }

  @override
  void initState() {
    super.initState();
    _selectedVoice = _voices.first;
    _wakeSub = _wakeWord.transcripts.listen(_onTranscript);
    _loadVoices();
  }

  @override
  void dispose() {
    _wakeSub?.cancel();
    _sttController.dispose();
    _wakeController.dispose();
    super.dispose();
  }

  void _onTranscript(String t) {
    if (!mounted) return;
    setState(() {
      _transcript = t;
      _reply = 'command result';
    });
  }

  Future<void> _loadVoices() async {
    List<String> names = [];
    try {
      final voices = await _ttsSvc.getVoices();
      names = voices
          .map((v) => v['name']?.toString() ?? '')
          .where((n) => n.isNotEmpty)
          .toList();
    } catch (_) {}
    if (names.isEmpty) names = List<String>.from(_fallbackVoices);
    if (!mounted) return;
    setState(() {
      _voices = names;
      _selectedVoice = names.first;
    });
  }

  void _toggleMic() {
    setState(() {
      _listening = !_listening;
      if (_listening) {
        _everListened = true;
        _transcript = 'check the sales group, what happened today?';
        _reply = '9 messages, 2 high. @priya confirmed the deal.';
      } else {
        _transcript = '';
        _reply = '';
      }
    });
  }

  Future<void> _toggleWake() async {
    var enabled = !_wakeEnabled;
    try {
      enabled = await _wakeWord.toggle();
    } catch (_) {}
    if (mounted) setState(() => _wakeEnabled = enabled);
  }

  void _pickPreset(String word) => setState(() => _wake = word);

  void _setCustomWake() {
    final word = _wakeController.text.trim();
    if (word.isEmpty) return;
    setState(() => _wake = word);
    _wakeController.clear();
  }

  Future<void> _selectVoice(String? name) async {
    if (name == null) return;
    setState(() => _selectedVoice = name);
    final tts = _ttsSvc;
    try {
      await tts.init();
      await tts.setVoice(name);
      await tts.speak('Hello. This is the Vigil voice. Never miss what matters.');
    } catch (_) {}
  }

  Future<void> _testVoice() async {
    final tts = _ttsSvc;
    try {
      await tts.init();
      await tts.speak('Hello. This is the Vigil voice. Never miss what matters.');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const TermHeader('voice', kicker: 'hands-free vigil'),
          const SizedBox(height: 14),
          _wakeListenerPanel(),
          const SizedBox(height: 18),
          _voiceEnginePanel(),
          const SizedBox(height: 18),
          _commandsPanel(),
        ],
      ),
    );
  }

  Widget _wakeListenerPanel() {
    return TermPanel(
      title: 'wake word listener',
      status: _status,
      statusLive: _listening,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          children: [
            _mic(),
            const SizedBox(height: 16),
            _voiceTitle(),
            const SizedBox(height: 4),
            Text(
              _listening
                  ? 'wake word detected — say a command'
                  : 'tap the mic to talk',
              style: TextStyle(
                  fontFamily: AppTheme.mono, color: AppTheme.dim, fontSize: 11),
            ),
            const SizedBox(height: 14),
            _wave(),
            const SizedBox(height: 14),
            _transcriptBox(),
            const SizedBox(height: 8),
            _replyBox(),
          ],
        ),
      ),
    );
  }

  Widget _mic() {
    final active = _listening;
    final glow = active ? AppTheme.red : AppTheme.accent;
    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 1200),
      tween: Tween(begin: active ? 1.06 : 1.0, end: 1.0),
      curve: Curves.easeOut,
      builder: (context, value, child) =>
          Transform.scale(scale: value, child: child),
      child: GestureDetector(
        onTap: _toggleMic,
        child: Container(
          width: 92,
          height: 92,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: glow, width: 2),
            boxShadow: [
              BoxShadow(
                color: glow.withOpacity(active ? 0.35 : 0.15),
                blurRadius: active ? 26 : 18,
              ),
            ],
          ),
          child: Center(
            child: Container(
              width: 60,
              height: 60,
              decoration: const BoxDecoration(
                  shape: BoxShape.circle, color: AppTheme.accentDim),
              child: const Icon(Icons.mic, color: AppTheme.accent, size: 28),
            ),
          ),
        ),
      ),
    );
  }

  Widget _voiceTitle() {
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'listening for "'),
          TextSpan(
            text: _wake,
            style: const TextStyle(
                color: AppTheme.accent, fontWeight: FontWeight.w600),
          ),
          const TextSpan(text: '"'),
        ],
      ),
      style:
          TextStyle(fontFamily: AppTheme.mono, color: AppTheme.text, fontSize: 13),
    );
  }

  Widget _wave() {
    final active = _listening;
    return SizedBox(
      height: 34,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (final h in _waveHeights)
            Container(
              width: 3,
              height: h,
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              decoration: BoxDecoration(
                color: active ? AppTheme.accent : AppTheme.dim,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ),
    );
  }

  Widget _transcriptBox() {
    return Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.bg,
        border: Border.all(color: AppTheme.border),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        _transcript.isEmpty ? '' : '> "$_transcript"',
        style:
            TextStyle(fontFamily: AppTheme.mono, color: AppTheme.text, fontSize: 12),
      ),
    );
  }

  Widget _replyBox() {
    return Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.accentDim,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        _reply.isEmpty ? '' : '→ $_reply',
        style:
            TextStyle(fontFamily: AppTheme.mono, color: AppTheme.accent, fontSize: 12),
      ),
    );
  }

  Widget _voiceEnginePanel() {
    return TermPanel(
      title: 'voice engine',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _fieldLabel('stt engine'),
          TextField(controller: _sttController, readOnly: true),
          const SizedBox(height: 14),
          _fieldLabel('tts voice — 30 voices across 5 regions'),
          DropdownButton<String>(
            value: _selectedVoice,
            isExpanded: true,
            dropdownColor: AppTheme.surface,
            style: const TextStyle(color: AppTheme.text, fontSize: 12),
            items: [
              for (final v in _voices)
                DropdownMenuItem(
                  value: v,
                  child: Text(
                    v,
                    style: const TextStyle(color: AppTheme.text, fontSize: 12),
                  ),
                ),
            ],
            onChanged: _selectVoice,
          ),
          const SizedBox(height: 8),
          TermToggle(
            title: 'Voice alerts (TTS)',
            subtitle: 'read alerts aloud',
            value: widget.state.speakNewMessages,
            onChanged: (v) => setState(() => widget.state.setSpeakNewMessages(v)),
          ),
          TermToggle(
            title: 'Wake word',
            subtitle: 'trigger phrase — pick a preset or make your own',
            value: _wakeEnabled,
            onChanged: (_) => _toggleWake(),
          ),
          const SizedBox(height: 8),
          _wakeConfig(),
          const SizedBox(height: 12),
          TermButton(
              label: '[ test voice ]',
              variant: 'ghost',
              full: true,
              onPressed: _testVoice),
        ],
      ),
    );
  }

  Widget _fieldLabel(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            fontFamily: AppTheme.mono,
            color: AppTheme.dim,
            fontSize: 10,
            letterSpacing: 1.2,
          ),
        ),
      );

  Widget _wakeConfig() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final w in _presets)
              TermChip(
                label: w,
                selected: _wake == w,
                onTap: () => _pickPreset(w),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _wakeController,
                maxLength: 40,
                decoration: const InputDecoration(
                  hintText: 'or type your own wake word',
                  counterText: '',
                ),
                onSubmitted: (_) => _setCustomWake(),
              ),
            ),
            const SizedBox(width: 8),
            TermButton(label: '[ set ]', small: true, onPressed: _setCustomWake),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'current wake word: "$_wake"',
          style: TextStyle(
            fontFamily: AppTheme.mono,
            color: AppTheme.dim,
            fontSize: 11,
            letterSpacing: 1,
          ),
        ),
      ],
    );
  }

  Widget _commandsPanel() {
    return TermPanel(
      title: 'voice commands',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < _commands.length; i++) ...[
            if (i > 0) const Divider(color: AppTheme.border, height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _commands[i].$1,
                    style: TextStyle(
                        fontFamily: AppTheme.mono,
                        color: AppTheme.accent,
                        fontSize: 11),
                  ),
                  Text(
                    ' — ${_commands[i].$2}',
                    style: const TextStyle(color: AppTheme.dim, fontSize: 11),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

