import 'dart:async';

import 'package:flutter/material.dart';
import '../services/device_capability_service.dart';
import '../services/voice_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key, required this.state});
  final AppState state;
  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> with WidgetsBindingObserver {
  bool _needsMusic = false;
  int _loadGeneration = 0;
  late final DeviceCapabilityService _caps = widget.state.capabilities;
  late final SpeechToTextRecognizer _mic = SpeechToTextRecognizer();
  StreamSubscription<String>? _sub;
  Timer? _poll;
  bool _ready = false;
  bool _listening = false;
  bool _playing = false;
  String _heard = '';
  String _action = 'tap the mic and say "play <song>", "next" or "volume up"';
  String _nowTitle = '';
  String _nowArtist = '';
  String _position = '';
  String _libraryError = '';
  List<Map<String, dynamic>> _library = const [];
  final TextEditingController _typed = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = _mic.transcripts.listen(_onHeard);
    _loadLibrary();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _readStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _poll?.cancel();
    _mic.stopListening();
    _typed.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadLibrary();
  }

  Future<void> _loadLibrary() async {
    final generation = ++_loadGeneration;
    final allowed = await _caps.checkSetting('media_audio');
    final rows = allowed ? await _caps.mediaLibraryList() : <Map<String, dynamic>>[];
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _needsMusic = !allowed;
      _library = rows;
      if (!allowed) {
        _libraryError =
            'Allow Music and audio (Files and media on older phones). If blocked, tap again and choose Permissions.';
      } else if (rows.isEmpty) {
        _libraryError = 'No audio files found on this phone yet.';
      } else {
        _libraryError = '';
      }
    });
    _readStatus();
  }

  Future<void> _readStatus() async {
    final status = await _caps.mediaLibraryStatus();
    if (!mounted || status.isEmpty) return;
    setState(() {
      _playing = status['playing'] == true;
      _nowTitle = (status['title'] ?? '').toString();
      _nowArtist = (status['artist'] ?? '').toString();
      final pos = (status['position_ms'] as num?)?.toInt() ?? 0;
      final dur = (status['duration_ms'] as num?)?.toInt() ?? 0;
      _position = dur > 0 ? '${_fmt(pos)} / ${_fmt(dur)}' : _fmt(pos);
    });
  }

  String _fmt(int ms) {
    final total = ms ~/ 1000;
    final minutes = total ~/ 60;
    final seconds = total % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  Future<void> _toggleMic() async {
    if (_listening) {
      await _mic.stopListening();
      if (mounted) setState(() => _listening = false);
      return;
    }
    if (!await _caps.checkSetting('microphone')) {
      if (!mounted) return;
      await widget.state.permissions.request('microphone');
      if (!mounted || !widget.state.permissions.granted('microphone')) return;
    }
    if (!_ready) {
      _ready = await _mic.initialize();
    }
    if (!_ready) {
      if (!mounted) return;
      setState(() => _action = 'microphone unavailable — allow mic access');
      return;
    }
    await _mic.startListening();
    if (!mounted) return;
    setState(() => _listening = true);
  }

  void _onHeard(String text) {
    if (!mounted) return;
    setState(() => _heard = text);
    _run(text);
  }

  Future<void> _run(String raw) async {
    final text = raw.toLowerCase().trim();
    if (text.isEmpty) return;
    String note;

    final seek = RegExp(r'(forward|skip|advance)\s+(\d+)\s+second').firstMatch(text) ??
        RegExp(r'(\d+)\s+seconds?\s+forward').firstMatch(text);
    final back = RegExp(r'(back|rewind)\s+(\d+)\s+second').firstMatch(text);

    if (seek != null) {
      final n = int.tryParse(seek.group(2) ?? seek.group(1) ?? '15') ?? 15;
      await _caps.mediaLibrarySeek(n);
      note = 'seek +${n}s';
    } else if (back != null) {
      final n = int.tryParse(back.group(2) ?? back.group(1) ?? '15') ?? 15;
      await _caps.mediaLibrarySeek(-n);
      note = 'seek -${n}s';
    } else if (RegExp(r'\bvolume (up|down)\b|\b(louder|quieter)\b').hasMatch(text)) {
      final down = RegExp(r'\bvolume down\b|\bquieter\b').hasMatch(text);
      final level = down ? await _caps.volumeDown() : await _caps.volumeUp();
      note = 'volume $level';
    } else if (RegExp(r'\b(next|skip)\b').hasMatch(text)) {
      final ok = await _caps.mediaLibraryNext();
      note = ok ? 'next track' : 'nothing is queued';
    } else if (RegExp(r'\b(previous|last|back)\b').hasMatch(text) &&
        !RegExp(r'\b(pause|stop)\b').hasMatch(text)) {
      final ok = await _caps.mediaLibraryPrevious();
      note = ok ? 'previous track' : 'nothing is queued';
    } else if (RegExp(r'\b(pause|stop|hold)\b').hasMatch(text)) {
      final ok = await _caps.mediaLibraryPause();
      note = ok ? 'paused' : 'nothing was playing';
    } else if (RegExp(r'\b(resume|continue)\b').hasMatch(text)) {
      final ok = await _caps.mediaLibraryResume();
      note = ok ? 'playing' : 'nothing is queued';
    } else if (RegExp(r'\bplay\b').hasMatch(text)) {
      final wanted = text
          .replaceAll(RegExp(r'^\s*(please\s+)?'), '')
          .replaceAll(RegExp(r'\b(play|please|the song|song|music|track)\b'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (wanted.isEmpty) {
        final ok = await _caps.mediaLibraryResume();
        note = ok ? 'playing' : 'nothing is queued';
      } else {
        final result = await _playTitle(wanted);
        note = result;
      }
    } else {
      note = 'not a music command — try "play <song>", "next" or "volume up"';
    }

    if (!mounted) return;
    setState(() => _action = note);
    await _readStatus();
  }

  Future<String> _playTitle(String wanted) async {
    final match = _match(wanted);
    if (match != null) {
      final index = _library.indexOf(match);
      final ok = await _caps.mediaLibraryQueue(_library, index);
      if (ok) {
        return 'playing ${(match['title'] ?? '').toString()}';
      }
    }
    final fallback = await _caps.mediaLibraryPlayTitle(wanted);
    final ok = fallback['ok'] == true;
    if (ok) {
      return 'playing ${(fallback['title'] ?? wanted).toString()}';
    }
    return (fallback['reason'] ?? 'no song called $wanted is on this phone')
        .toString();
  }

  Map<String, dynamic>? _match(String wanted) {
    final q = wanted.toLowerCase();
    for (final row in _library) {
      final title = (row['title'] ?? '').toString().toLowerCase();
      final artist = (row['artist'] ?? '').toString().toLowerCase();
      if (title == q || title.contains(q) || artist.contains(q)) return row;
    }
    return null;
  }

  Future<void> _act(Future<void> Function() fn, String note) async {
    await fn();
    if (!mounted) return;
    setState(() => _action = note);
    await _readStatus();
  }

  Widget _control(IconData icon, String note, Future<void> Function() fn,
      {bool big = false}) {
    return InkWell(
      onTap: () => _act(fn, note),
      borderRadius: BorderRadius.circular(40),
      child: Container(
        width: big ? 64 : 48,
        height: big ? 64 : 48,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: big ? AppTheme.accentDim : AppTheme.surface,
          border: Border.all(color: big ? AppTheme.accent : AppTheme.border),
        ),
        child: Icon(icon,
            color: big ? AppTheme.accent : AppTheme.text, size: big ? 30 : 22),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mono = TextStyle(
        fontFamily: AppTheme.mono, color: AppTheme.dim, fontSize: 11, height: 1.5);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const TermHeader('music',
                  kicker: 'your phone library — play it by voice'),
              const SizedBox(height: 18),
              Center(
                child: Column(
                  children: [
                    InkWell(
                      onTap: _toggleMic,
                      borderRadius: BorderRadius.circular(70),
                      child: Container(
                        width: 132,
                        height: 132,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _listening
                              ? AppTheme.accentDim
                              : AppTheme.surface,
                          border: Border.all(
                            color:
                                _listening ? AppTheme.accent : AppTheme.border,
                            width: 2,
                          ),
                        ),
                        child: Icon(
                          _listening ? Icons.graphic_eq : Icons.mic,
                          color: _listening ? AppTheme.accent : AppTheme.dim,
                          size: 52,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _listening ? 'listening…' : 'tap to talk to your music',
                      style: TextStyle(
                        fontFamily: AppTheme.mono,
                        color: _listening ? AppTheme.accent : AppTheme.dim,
                        fontSize: 11,
                        letterSpacing: 1,
                      ),
                    ),
                    if (_heard.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text('“$_heard”',
                          textAlign: TextAlign.center,
                          style: mono.copyWith(
                              color: AppTheme.text, fontSize: 12)),
                    ],
                    const SizedBox(height: 6),
                    Text(_action, textAlign: TextAlign.center, style: mono),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              TermPanel(
                title: 'now playing',
                status: _playing ? 'playing' : 'idle',
                statusLive: _playing,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _nowTitle.isEmpty ? 'nothing playing' : _nowTitle,
                      style: TextStyle(
                        fontFamily: AppTheme.mono,
                        fontSize: 14,
                        color: _nowTitle.isEmpty ? AppTheme.dim : AppTheme.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _nowArtist.isEmpty ? '' : _nowArtist,
                      style: mono,
                    ),
                    if (_position.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(_position, style: mono),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _control(Icons.skip_previous, 'previous track',
                      () async => _caps.mediaLibraryPrevious()),
                  const SizedBox(width: 14),
                  _control(Icons.replay_10, 'rewind 15s',
                      () async => _caps.mediaLibrarySeek(-15)),
                  const SizedBox(width: 14),
                  _control(
                      _playing ? Icons.pause : Icons.play_arrow,
                      _playing ? 'paused' : 'playing', () async {
                    if (_playing) {
                      await _caps.mediaLibraryPause();
                    } else {
                      await _caps.mediaLibraryResume();
                    }
                  },
                      big: true),
                  const SizedBox(width: 14),
                  _control(Icons.forward_10, 'forward 15s',
                      () async => _caps.mediaLibrarySeek(15)),
                  const SizedBox(width: 14),
                  _control(Icons.skip_next, 'next track',
                      () async => _caps.mediaLibraryNext()),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TermButton(
                    label: 'volume −',
                    variant: 'ghost',
                    small: true,
                    onPressed: () => _act(
                        () async => _caps.volumeDown(), 'volume down'),
                  ),
                  const SizedBox(width: 12),
                  TermButton(
                    label: 'volume +',
                    variant: 'ghost',
                    small: true,
                    onPressed: () =>
                        _act(() async => _caps.volumeUp(), 'volume up'),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              TermPanel(
                title: 'type a music command',
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _typed,
                      style: TextStyle(
                          fontFamily: AppTheme.mono, color: AppTheme.text),
                      decoration: const InputDecoration(
                          hintText: 'play <song> · next · volume up'),
                      onSubmitted: (v) {
                        _run(v);
                        _typed.clear();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  TermButton(
                    label: 'run',
                    variant: 'primary',
                    small: true,
                    onPressed: () {
                      _run(_typed.text);
                      _typed.clear();
                    },
                  ),
                ]),
              ),
              const SizedBox(height: 18),
              TermPanel(
                title: 'phone library',
                status: '${_library.length} songs',
                child: _libraryError.isNotEmpty
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_libraryError, style: mono),
                        if (_needsMusic)
                          TermButton(label: '[ allow music ]', variant: 'ghost',
                            onPressed: () async {
                              await widget.state.permissions.request('media_audio');
                              if (mounted) await _loadLibrary();
                            }),
                      ])
                    : Column(
                        children: [
                          for (final row in _library.take(40))
                            InkWell(
                              onTap: () async {
                                final index = _library.indexOf(row);
                                final ok = await _caps.mediaLibraryQueue(_library, index);
                                if (!mounted) return;
                                if (!ok) setState(() => _action = 'Playback failed. Check music access and audio focus.');
                                await _readStatus();
                              },
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 6),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            (row['title'] ?? '')
                                                .toString(),
                                            style: TextStyle(
                                                fontFamily: AppTheme.mono,
                                                fontSize: 12,
                                                color: AppTheme.text),
                                          ),
                                          Text(
                                            (row['artist'] ?? '')
                                                .toString(),
                                            style: mono.copyWith(
                                                fontSize: 10.5),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      _fmt((row['duration_ms'] as num?)?.toInt() ??
                                          0),
                                      style: mono.copyWith(fontSize: 10.5),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 14),
              Text(
                'Vigil plays the songs stored on this phone. Say "play <song>", '
                '"next", "previous", "pause", "forward 20 seconds", "volume up" '
                'or "volume down".',
                style: mono,
              ),
            ],
          );
        },
      ),
    );
  }
}
