// lib/screens/voice_screen.dart
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import '../services/cloud_tts.dart';
import '../services/tts_service.dart';
import '../services/voice_service.dart';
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

  static const _waveHeights = [
    8.0, 16.0, 24.0, 30.0, 22.0, 14.0, 10.0, 18.0,
    26.0, 30.0, 20.0, 12.0, 8.0, 16.0, 24.0, 10.0,
  ];

  final WakeWordService _wakeWord = WakeWordService();
  final SpeechToTextRecognizer _recognizer = SpeechToTextRecognizer();
  StreamSubscription<String>? _micSub;
  StreamSubscription<bool>? _statusSub;
  final TextEditingController _wakeController = TextEditingController();
  final TextEditingController _agentPrompt = TextEditingController();
  final TextEditingController _streamPrompt = TextEditingController();
  final TextEditingController _streamOutput = TextEditingController();
  bool _streaming = false;
  StreamSubscription<String>? _streamSub;
  bool _agentBusy = false;
  String _agentAnswer = '';

  TTSService? _tts;
  StreamSubscription<String>? _wakeSub;

  String _wake = 'VIGIL';
  bool _wakeEnabled = false;
  bool _listening = false;
  bool _micReady = false;
  bool _busy = false;
  bool _handsFree = true;
  bool _speaking = false;
  /// Set only when the user explicitly turns the mic off, so the
  /// automatic re-arm does not fight a deliberate stop.
  bool _micClosedByUser = false;
  int _recordingId = 0;
  bool _recording = false;
  String _transcript = '';
  String _reply = '';
  String _sttEngine = 'device';
  bool _assemblyaiReady = false;

  List<Map<String, dynamic>> _voices = const [];
  String? _selectedVoice;
  String _voiceDetail = '';

  TTSService get _ttsSvc => _tts ??= TTSService(cloud: CloudTts());

  String get _status {
    if (_busy) return 'working';
    if (_listening) return 'listening';
    return _transcript.isEmpty ? 'standby' : 'ready';
  }

  @override
  void initState() {
    super.initState();
    _wake = widget.state.wakePhrase;
    _wakeSub = _wakeWord.transcripts.listen(_onWakeTranscript);
    _micSub = _recognizer.transcripts.listen(_onHeard);
    _statusSub = _recognizer.status.listen(_onRecognizerStatus);
    // Re-arm after every command by default so the next utterance can be
    // spoken at once. Speech suppresses the restart (echo guard).
    _recognizer.setAutoRestart(true);
    _loadVoices();
    _loadEngines();
  }

  @override
  void dispose() {
    _recordingId++;
    if (_recording) unawaited(widget.state.capabilities.audioRecordStop());
    _wakeSub?.cancel();
    _micSub?.cancel();
    _statusSub?.cancel();
    _recognizer.stopListening();
    _wakeController.dispose();
    _streamPrompt.dispose();
    _streamOutput.dispose();
    super.dispose();
  }

  void _onRecognizerStatus(bool listening) {
    if (!mounted) return;
    setState(() {
      _listening = listening && !_speaking;
    });
  }

  Future<void> _loadEngines() async {
    final service = widget.state.cloudVoice;
    if (service == null) return;
    final engines = await service.engines();
    if (!mounted) return;
    setState(() {
      _assemblyaiReady = engines['assemblyai_configured'] == true;
    });
  }

  void _onWakeTranscript(String text) {
    // AppState owns final wake commands even while this tab is off-screen.
    // The UI stream also contains partials; never dispatch from it.
    if (!mounted) return;
    setState(() => _transcript = text);
  }

  void _onHeard(String text) {
    if (!mounted) return;
    setState(() => _transcript = text);
    _runCommand(text);
  }

  Future<void> _loadVoices() async {
    List<Map<String, dynamic>> voices = const [];
    try {
      final raw = await _ttsSvc.getVoices();
      voices = raw.where((v) {
        final locale = (v['locale'] ?? '').toString().toLowerCase();
        return locale.startsWith('en');
      }).toList();
      voices.sort((a, b) {
        final qa = (a['quality'] ?? '').toString().toLowerCase();
        final qb = (b['quality'] ?? '').toString().toLowerCase();
        if (qa == qb) return 0;
        if (qa.contains('neural')) return -1;
        if (qb.contains('neural')) return 1;
        return 0;
      });
      if (voices.length > 10) voices = voices.sublist(0, 10);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _voices = voices;
      if (voices.isNotEmpty) {
        _selectedVoice = (voices.first['name'] ?? '').toString();
        _voiceDetail = (voices.first['detail'] ?? '').toString();
      }
    });
  }

  Future<void> _toggleMic() async {
    if (_recording) {
      await _setHandsFree(false);
      return;
    }
    if (_listening) {
      if (_handsFree) {
        await _setHandsFree(false);
        return;
      }
      await _recognizer.stopListening();
      if (mounted) setState(() => _listening = false);
      return;
    }
    if (_sttEngine == 'assemblyai') {
      await _recordCloud();
      return;
    }
    if (!_micReady) {
      _micReady = await _recognizer.initialize();
    }
    if (!_micReady) {
      if (!mounted) return;
      setState(() => _reply = 'The microphone is not available. Allow mic access in Settings.');
      return;
    }
    await _recognizer.startListening();
    if (!mounted) return;
    setState(() {
      _listening = true;
      _transcript = '';
      _reply = '';
    });
  }

  /// Hands-free keeps the microphone open between commands. A command gives
  /// way the moment it finishes, so the next one can be spoken at once.
  Future<void> _setHandsFree(bool on) async {
    if (on) _micClosedByUser = false;
    await _recognizer.setAutoRestart(on);
    if (!mounted) return;
    setState(() => _handsFree = on);
    if (on) {
      if (!_micReady) {
        _micReady = await _recognizer.initialize();
      }
      if (_micReady && !_recognizer.listening && !_speaking) {
        await _recognizer.startListening();
      }
      if (mounted) setState(() => _listening = _recognizer.listening);
    } else {
      _micClosedByUser = true;
      _recordingId++;
      if (_recording) await widget.state.capabilities.audioRecordStop();
      _recording = false;
      _busy = false;
      await _recognizer.stopListening();
      if (mounted) setState(() => _listening = false);
    }
  }

  Future<void> _recordCloud() async {
    if (_recording || !mounted) return;
    final id = ++_recordingId;
    final caps = widget.state.capabilities;
    _recording = true;
    final path = await caps.audioRecordStart();
    try {
      await _finishCloud(id, path);
    } finally {
      // Only remove the temporary audio file created for this recording.
      if (RegExp(r'/vigil_clip_\d+\.m4a$').hasMatch(path)) {
        try {
          await File(path).delete();
        } on FileSystemException {
          // Already evicted or unavailable.
        }
      }
    }
  }

  Future<void> _finishCloud(int id, String path) async {
    if (!mounted || id != _recordingId) return;
    final caps = widget.state.capabilities;
    if (path.isEmpty) {
      _recording = false;
      if (!mounted) return;
      setState(() => _reply = 'The recorder could not start. Allow mic access in Settings.');
      return;
    }
    if (mounted) {
      setState(() {
        _listening = true;
        _busy = true;
        _transcript = '';
        _reply = '';
      });
    }
    await Future<void>.delayed(const Duration(seconds: 4));
    if (!mounted || id != _recordingId) return;
    final clip = await caps.audioRecordStop();
    if (!mounted || id != _recordingId) return;
    _recording = false;
    setState(() {
      _listening = false;
      _busy = false;
    });
    if (clip.isEmpty) return;
    final service = widget.state.cloudVoice;
    if (service == null) {
      if (mounted) setState(() => _reply = 'The backend is not reachable, so cloud ASR cannot run.');
      return;
    }
    String text;
    try {
      text = await service.transcribeFile(clip);
    } catch (e) {
      if (!mounted) return;
      setState(() => _reply = 'Cloud ASR failed: $e');
      return;
    }
    if (!mounted || id != _recordingId) return;
    if (text.isEmpty) {
      if (_handsFree) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (mounted && _handsFree && id == _recordingId) unawaited(_recordCloud());
        return;
      }
      setState(() => _reply = 'AssemblyAI heard nothing in that clip.');
      return;
    }
    setState(() => _transcript = text);
    await _runCommand(text);
  }

  Future<void> _runCommand(String text) async {
    if (text.trim().isEmpty) return;
    if (mounted) setState(() => _busy = true);
    final spoken = await widget.state.handleVoiceCommand(text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _reply = (spoken == null || spoken.isEmpty)
          ? 'No answer yet. The command centre did not understand that.'
          : spoken;
    });
    if (spoken != null && spoken.isNotEmpty) {
      await _speakAndReopen(spoken);
    } else {
      await _reopenMic();
    }
  }

  /// The mic is closed while Vigil speaks so it does not hear itself, then it
  /// opens again straight away so the next command can be spoken at once.
  Future<void> _speakAndReopen(String spoken) async {
    if (mounted) setState(() => _speaking = true);
    if (_sttEngine != 'assemblyai' && _recognizer.listening) {
      await _recognizer.stopListening();
    }
    // Hold the mic shut for the duration of the reply.
    await _recognizer.setRestartSuppression(true);
    try {
      await _ttsSvc.speak(spoken).timeout(const Duration(seconds: 8));
      await _ttsSvc.waitUntilDone(timeout: const Duration(seconds: 20));
    } catch (_) {}
    if (mounted) setState(() => _speaking = false);
    await _recognizer.setRestartSuppression(false);
    await _reopenMic();
  }

  Future<void> _reopenMic() async {
    // Re-arm unconditionally: the next command should be speakable straight
    // away. Hands-free only controls whether the mic stays open while idle.
    if (!_handsFree && _micClosedByUser) return;
    if (_sttEngine == 'assemblyai') {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (mounted && _handsFree) unawaited(_recordCloud());
      return;
    }
    if (!_micReady) {
      _micReady = await _recognizer.initialize();
      if (!_micReady) return;
    }
    if (_recognizer.listening) {
      if (mounted) setState(() => _listening = true);
      return;
    }
    await _recognizer.startListening();
    if (mounted) setState(() => _listening = true);
  }

  Future<void> _toggleWake() async {
    final wasEnabled = _wakeEnabled;
    var enabled = false;
    try {
      enabled = await _wakeWord.toggle();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _wakeEnabled = enabled);
    if (!enabled && !wasEnabled) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Microphone not available. Allow mic access in Settings, then try again.'),
        ),
      );
    }
  }

  void _pickPreset(String word) {
    widget.state.setWakePhrase(word);
    setState(() => _wake = word);
  }

  void _setCustomWake() {
    final word = _wakeController.text.trim();
    if (word.isEmpty) return;
    _pickPreset(word);
    _wakeController.clear();
  }

  Future<void> _selectVoice(String? name) async {
    if (name == null) return;
    setState(() {
      _selectedVoice = name;
      _voiceDetail = _voices
          .firstWhere(
            (v) => (v['name'] ?? '').toString() == name,
            orElse: () => const {},
          )['detail']
          ?.toString() ??
          '';
    });
    final tts = _ttsSvc;
    try {
      await tts.init();
      await tts.setVoice(name);
      await tts.speak('This is the Vigil voice. Never miss what matters.');
    } catch (_) {}
  }

  Future<void> _testVoice() async {
    final tts = _ttsSvc;
    try {
      await tts.init();
      if (_selectedVoice != null) await tts.setVoice(_selectedVoice!);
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
          const SizedBox(height: 18),
          _streamPanel(),
          const SizedBox(height: 18),
          _agentPanel(),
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
            _micButton(),
            const SizedBox(height: 10),
            _handsFreeSwitch(),
            const SizedBox(height: 16),
            _voiceTitle(),
            const SizedBox(height: 4),
            Text(
              _listening
                  ? (_sttEngine == 'assemblyai'
                      ? 'recording 4 seconds for AssemblyAI...'
                      : 'listening — say your command')
                  : (_handsFree ? 'hands-free is on, tap the mic to pause' : 'tap the mic to talk'),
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

  Widget _handsFreeSwitch() {
    return GestureDetector(
      onTap: () => _setHandsFree(!_handsFree),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _handsFree ? Icons.hearing : Icons.hearing_disabled,
            color: _handsFree ? AppTheme.accent : AppTheme.dim,
            size: 16,
          ),
          const SizedBox(width: 8),
          Text(
            _handsFree ? 'hands-free: on' : 'hands-free: off',
            style: TextStyle(
              fontFamily: AppTheme.mono,
              fontSize: 11,
              color: _handsFree ? AppTheme.accent : AppTheme.dim,
            ),
          ),
        ],
      ),
    );
  }

  Widget _micButton() {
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
    if (!_wakeEnabled) {
      return Text(
        'tap to talk to Vigil',
        style: TextStyle(
            fontFamily: AppTheme.mono, color: AppTheme.text, fontSize: 13),
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'wake word "'),
          TextSpan(
            text: _wake,
            style: const TextStyle(
                color: AppTheme.accent, fontWeight: FontWeight.w600),
          ),
          const TextSpan(text: '" is on'),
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
          _fieldLabel('speech to text'),
          DropdownButton<String>(
            value: _sttEngine,
            isExpanded: true,
            dropdownColor: AppTheme.surface,
            style: const TextStyle(color: AppTheme.text, fontSize: 12),
            items: [
              const DropdownMenuItem(
                value: 'device',
                child: Text(
                  'On-device (Google Speech)',
                  style: TextStyle(color: AppTheme.text, fontSize: 12),
                ),
              ),
              DropdownMenuItem(
                value: 'assemblyai',
                child: Text(
                  _assemblyaiReady
                      ? 'AssemblyAI Cloud'
                      : 'AssemblyAI Cloud (not configured)',
                  style: TextStyle(
                    color: _assemblyaiReady ? AppTheme.text : AppTheme.dim,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() => _sttEngine = value);
            },
          ),
          const SizedBox(height: 6),
          Text(
            _sttEngine == 'assemblyai'
                ? 'Records 4 seconds on the phone, sends the clip to the backend and returns the transcript from AssemblyAI.'
                : 'Speech is recognised on this phone, with no network needed.',
            style: const TextStyle(fontSize: 11, color: AppTheme.dim, height: 1.4),
          ),
          const SizedBox(height: 14),
          _fieldLabel('text to speech'),
          if (_voices.isEmpty)
            const Text(
              'No English voice is installed on this phone. Install the Google Speech Services voice pack and reopen this screen.',
              style: TextStyle(fontSize: 11.5, color: AppTheme.amber, height: 1.4),
            )
          else ...[
            DropdownButton<String>(
              value: _selectedVoice,
              isExpanded: true,
              dropdownColor: AppTheme.surface,
              style: const TextStyle(color: AppTheme.text, fontSize: 12),
              items: [
                for (final v in _voices)
                  DropdownMenuItem(
                    value: (v['name'] ?? '').toString(),
                    child: Text(
                      (v['name'] ?? '').toString(),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppTheme.text, fontSize: 12),
                    ),
                  ),
              ],
              onChanged: _selectVoice,
            ),
            const SizedBox(height: 6),
            Text(
              _voiceDetail.isEmpty
                  ? '${_voices.length} English voices installed on this phone.'
                  : _voiceDetail,
              style: const TextStyle(fontSize: 11, color: AppTheme.dim, height: 1.4),
            ),
          ],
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

  Widget _agentPanel() {
    final state = widget.state;
    final connected = state.agentServers.where((s) => s.connected).toList();
    return TermPanel(
      title: 'agent servers',
      status: connected.isEmpty ? 'none connected' : '${connected.length} live',
      statusLive: connected.isNotEmpty,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              connected.isEmpty
                  ? 'Bring your own agent server: opencode, an ACP server for '
                      'Claude Code or Codex, or an OpenAI-compatible gateway. '
                      'Add it in Connectors and Vigil will sync its sessions, '
                      'take voice prompts and read the answer back.'
                  : 'Say "ask ${connected.first.name} to ..." and Vigil sends it '
                      'to your server, then summarises the answer out loud.',
              style: const TextStyle(fontSize: 12, color: AppTheme.dim, height: 1.5),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _agentPrompt,
              style: TextStyle(
                  fontFamily: AppTheme.mono, fontSize: 13, color: AppTheme.text),
              decoration: InputDecoration(
                hintText: 'ask your agent to ...',
                isDense: true,
                fillColor: AppTheme.bg,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TermButton(
                  label: _agentBusy ? 'asking...' : 'ask',
                  variant: 'primary',
                  small: true,
                  onPressed: _agentBusy ? null : _askAgent,
                ),
                const SizedBox(width: 10),
                TermButton(
                  label: 'sessions',
                  variant: 'ghost',
                  small: true,
                  onPressed: connected.isEmpty
                      ? null
                      : () => state.loadAgentSessions(connected.first.connectorId),
                ),
              ],
            ),
            if (_agentAnswer.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.surface2,
                  border: Border.all(color: AppTheme.border),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  _agentAnswer,
                  style: const TextStyle(fontSize: 12.5, color: AppTheme.text, height: 1.45),
                ),
              ),
            ],
            if (state.agentSessions.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final session in state.agentSessions.take(6))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${session.id}  ${session.title}',
                    style: TextStyle(
                        fontFamily: AppTheme.mono, fontSize: 11.5, color: AppTheme.dim),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _askAgent() async {
    final text = _agentPrompt.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _agentBusy = true;
      _agentAnswer = '';
    });
    final answer = await widget.state.askAgent(text);
    if (!mounted) return;
    setState(() {
      _agentBusy = false;
      _agentAnswer = answer?.spoken ?? 'The agent server did not answer.';
    });
    if (answer != null && answer.spoken.isNotEmpty) {
      await _tts?.speak(answer.spoken);
    }
  }

  Widget _commandsPanel() {
    final commands = widget.state.voiceCommands;
    return TermPanel(
      title: 'voice commands',
      status: commands.isEmpty ? 'no catalogue' : '${commands.length} ready',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (commands.isEmpty)
            const Text(
              'the backend has not sent a command list yet',
              style: TextStyle(color: AppTheme.dim, fontSize: 11.5),
            ),
          for (var i = 0; i < commands.length; i++) ...[
            if (i > 0) const Divider(color: AppTheme.border, height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '"${commands[i].phrase}"',
                    style: TextStyle(
                        fontFamily: AppTheme.mono,
                        color: commands[i].ready ? AppTheme.accent : AppTheme.dim,
                        fontSize: 11),
                  ),
                  Text(
                    ' — ${commands[i].does}',
                    style: const TextStyle(color: AppTheme.dim, fontSize: 11),
                  ),
                  if (!commands[i].ready && commands[i].hint.isNotEmpty)
                    Text(
                      ' (${commands[i].hint})',
                      style: const TextStyle(color: AppTheme.amber, fontSize: 10.5),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The live answer panel: the backend streams the reply token by token.
  Widget _streamPanel() {
    return TermPanel(
      title: 'ask vigil',
      status: _streaming ? 'streaming' : 'idle',
      statusLive: _streaming,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _streamPrompt,
              style: TextStyle(
                  fontFamily: AppTheme.mono, fontSize: 13, color: AppTheme.text),
              decoration: InputDecoration(
                hintText: 'ask something...',
                isDense: true,
                fillColor: AppTheme.bg,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                TermButton(
                  label: _streaming ? '[ streaming... ]' : '[ ask ]',
                  variant: 'primary',
                  small: true,
                  onPressed: _streaming ? null : _askStreaming,
                ),
                const SizedBox(width: 10),
                TermButton(
                  label: '[ clear ]',
                  variant: 'ghost',
                  small: true,
                  onPressed: _streaming
                      ? null
                      : () => setState(() => _streamOutput.clear()),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 70),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.bg,
                border: Border.all(color: AppTheme.border),
                borderRadius: BorderRadius.circular(4),
              ),
              child: SingleChildScrollView(
                reverse: true,
                child: Text(
                  _streamOutput.text.isEmpty ? 'the answer appears here, token by token' : _streamOutput.text,
                  style: TextStyle(
                      fontFamily: AppTheme.mono,
                      fontSize: 12,
                      height: 1.5,
                      color: AppTheme.text),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _askStreaming() async {
    final prompt = _streamPrompt.text.trim();
    if (prompt.isEmpty) return;
    setState(() {
      _streaming = true;
      _streamOutput.clear();
    });
    await _streamSub?.cancel();
    _streamSub = widget.state.streamAnswer(prompt).listen(
      (token) {
        if (!mounted) return;
        setState(() => _streamOutput.text += token);
      },
      onDone: () {
        if (!mounted) return;
        setState(() => _streaming = false);
      },
      onError: (e) {
        if (!mounted) return;
        setState(() {
          _streaming = false;
          _streamOutput.text += '\nerror: $e';
        });
      },
    );
  }

}

