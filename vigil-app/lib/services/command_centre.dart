// lib/services/command_centre.dart
import 'dart:math';

import 'agent_loop_service.dart';
import 'agent_turn.dart';
import 'device_capability_service.dart';

enum CommandMode { auto, device, music, agent, vigil }

enum CommandOutcome { executed, needsConfirm, answered, unknown }

class CommandResult {
  const CommandResult({
    required this.outcome,
    required this.spoken,
    required this.mode,
    this.detail = const {},
    this.needsConfirm = false,
    this.confirmLabel,
  });

  const CommandResult.unknown(String spoken)
      : this(outcome: CommandOutcome.unknown, spoken: spoken, mode: 'none');

  final CommandOutcome outcome;
  final String spoken;
  final String mode;
  final Map<String, dynamic> detail;
  final bool needsConfirm;
  final String? confirmLabel;

  bool get handled => outcome != CommandOutcome.unknown;
}

class Interpretation {
  const Interpretation({
    required this.intent,
    required this.confidence,
    this.slots = const {},
    this.reply,
  });

  final String intent;
  final double confidence;
  final Map<String, dynamic> slots;
  final String? reply;

  factory Interpretation.fromJson(Map<String, dynamic> json) {
    final slots = json['slots'];
    return Interpretation(
      intent: (json['intent'] ?? '').toString(),
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0,
      slots: slots is Map
          ? slots.map((k, v) => MapEntry(k.toString(), v))
          : const <String, dynamic>{},
      reply: json['reply']?.toString(),
    );
  }
}

abstract class CommandBridge {
  Future<String> statusLine();
  Future<String> digest();
  Future<String> searchMessages(String query);
  Future<String> agentTask(String connectorId, String task);
  Future<bool> setAlertsPaused(bool paused);
  Future<Interpretation?> interpret(String transcript,
      {required List<String> capabilities, required Map<String, dynamic> context});
  Future<AgentTurn?> agentTurn(AgentTurnRequest request) async => null;
}

class SongMatch {
  const SongMatch({
    required this.id,
    required this.title,
    required this.artist,
    this.alternatives = const [],
    this.source = '',
  });

  final int id;
  final String title;
  final String artist;
  final List<String> alternatives;
  final String source;
}

typedef SongMatcher = Future<SongMatch?> Function(
  String query,
  List<Map<String, dynamic>> library,
);

class CommandCentre {
  CommandCentre({
    DeviceCapabilityService? capabilities,
    CommandBridge? bridge,
    AgentLoopService? agentLoop,
    SongMatcher? songMatcher,
  })  : _capabilities = capabilities ?? DeviceCapabilityService(),
        _bridge = bridge,
        _agentLoop = agentLoop,
        _songMatcher = songMatcher;

  final DeviceCapabilityService _capabilities;
  final CommandBridge? _bridge;
  final AgentLoopService? _agentLoop;
  final SongMatcher? _songMatcher;

  static const Map<String, String> _numberWords = <String, String>{
    'zero': '0',
    'one': '1',
    'two': '2',
    'three': '3',
    'four': '4',
    'five': '5',
    'six': '6',
    'seven': '7',
    'eight': '8',
    'nine': '9',
    'ten': '10',
    'eleven': '11',
    'twelve': '12',
    'thirteen': '13',
    'fourteen': '14',
    'fifteen': '15',
    'sixteen': '16',
    'seventeen': '17',
    'eighteen': '18',
    'nineteen': '19',
    'twenty': '20',
    'thirty': '30',
    'forty': '40',
    'fifty': '50',
    'sixty': '60',
  };

  static String normalize(String raw) {
    var text = raw.toLowerCase().trim();
    text = text.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
    text = text.replaceAll(RegExp(r'\s+'), ' ');
    for (final entry in _numberWords.entries) {
      text = text.replaceAll(
          RegExp('\\b${entry.key}\\b'), entry.value);
    }
    text = text.replaceAllMapped(RegExp(r'\b(\d+) (minute|second)s?\b'),
        (m) => '${m[1]} ${m[2]}');
    return text.trim();
  }

  Future<CommandResult> run(
    String transcript, {
    CommandMode mode = CommandMode.auto,
    bool interactive = false,
    bool allowLlm = true,
  }) async {
    final text = normalize(transcript);
    if (text.isEmpty) {
      return const CommandResult.unknown('I did not catch that.');
    }

    // Do not let fallbacks turn unsupported financial requests into UI steps.
    if (RegExp(r'\b(opay|p2p|buy|sell|swap|withdraw|transfer|pay|payment|airtime)\b').hasMatch(text)) {
      return const CommandResult(outcome: CommandOutcome.answered, mode: 'vigil',
          spoken: 'No verified payment or exchange connection. No transaction was made.');
    }

    if (RegExp(r'^(control|connect to|mirror) (my )?(windows pc|pc|computer)$').hasMatch(text)) {
      final opened = await _capabilities.launchApp('com.carriez.flutter_hbb');
      return CommandResult(outcome: opened ? CommandOutcome.executed : CommandOutcome.answered,
          mode: 'device', spoken: opened
              ? 'Opening RustDesk. Verify the PC and approve the session there.'
              : 'Could not open RustDesk. Install the trusted client first.');
    }
    final named = RegExp(r'^(?:ask |tell )?(opencode|open code|claude code|claude|codex|agent|openclaw|open claw|n8n|whatsapp|telegram|slack)\s+(.+)$',
        caseSensitive: false).firstMatch(transcript.trim());
    if (named != null && _bridge != null) {
      final id = named[1]!.toLowerCase().replaceAll(' ', '');
      final target = const {'opencode': 'agent_opencode', 'claudecode': 'claude', 'agent': ''}[id] ?? id;
      final task = named[2]!.trim().replaceFirst(RegExp(r'^to\s+', caseSensitive: false), '');
      final operation = normalize(task);
      if (operation == 'status' || {'openclaw', 'n8n'}.contains(target) ||
          !{'whatsapp', 'telegram', 'slack'}.contains(target)) {
        final answer = await _bridge.agentTask(target, task);
        return CommandResult(outcome: CommandOutcome.answered, mode: 'vigil',
            spoken: answer, detail: {'action': 'connector', 'target': target});
      }
    }

    // Compound launches must not silently drop every action after the label.
    if (RegExp(r'^(open|launch) facebook (and|then) ').hasMatch(text)) {
      if (!interactive) {
        return const CommandResult(outcome: CommandOutcome.answered,
            spoken: 'Enable interactive mode to navigate Facebook.', mode: 'agent');
      }
      final actions = text.split(RegExp(r' (?:and then|and|then) ')).skip(1)
          .map((part) => part.replaceFirst(RegExp(r'^(?:tap|open|go to|swipe|scroll) '), ''))
          .toList();
      const allowed = {'home', 'friends', 'notifications', 'menu', 'reels', 'up', 'down'};
      if (actions.isEmpty || actions.length > 4 || !actions.every(allowed.contains)) {
        return const CommandResult(outcome: CommandOutcome.answered,
            spoken: 'I can navigate Facebook tabs and scroll, not submit or post.', mode: 'agent');
      }
      if (!await _capabilities.checkSetting('accessibility')) {
        await _capabilities.openSetting('accessibility');
        return const CommandResult.unknown('Enable Vigil voice navigation in Accessibility, then repeat the request.');
      }
      if (!await _capabilities.launchApp('com.facebook.katana')) {
        return const CommandResult.unknown('Could not open Facebook.');
      }
      for (final action in actions) {
        var moved = false;
        for (var attempt = 0; attempt < 5; attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          if (await _capabilities.navigateFacebook(action)) {
            moved = true;
            break;
          }
        }
        if (!moved) return CommandResult.unknown('Stopped at $action. Check Facebook and accessibility access.');
      }
      return const CommandResult(outcome: CommandOutcome.executed,
          spoken: 'Facebook accepted the navigation actions.', mode: 'agent');
    }

    CommandResult? missed;

    void keep(CommandResult? result) {
      if (result == null) return;
      if (result.handled) {
        missed = null;
        return;
      }
      missed ??= result;
    }

    final call = await _routeCall(text);
    if (call != null) return call;

    final app = await _routeApp(text);
    if (app != null && app.handled) return app;
    keep(app);

    if (mode == CommandMode.music) {
      final music = await _routeMusic(text);
      if (music != null && music.handled) return music;
      keep(music);
    }

    if (mode == CommandMode.agent || (mode == CommandMode.auto && interactive)) {
      final agent = await _routeAgent(text);
      if (agent != null && agent.handled) return agent;
      keep(agent);
    }

    if (mode == CommandMode.vigil) {
      final vigil = await _routeVigil(text);
      if (vigil != null && vigil.handled) return vigil;
      keep(vigil);
    }

    final music = await _routeMusic(text);
    if (music != null && music.handled) return music;
    keep(music);

    final device = await _routeDevice(text);
    if (device != null && device.handled) return device;
    keep(device);

    final vigil = await _routeVigil(text);
    if (vigil != null && vigil.handled) return vigil;
    keep(vigil);

    if (allowLlm) {
      final agentPlan = await _routeAgentPlan(text, interactive: interactive);
      if (agentPlan != null) return agentPlan;
    }

    if (!allowLlm) {
      return missed ??
          CommandResult.unknown(
              'I do not know that command yet. Try torch on, volume up, or play music.');
    }

    final llm = await _routeLlm(text, interactive: interactive);
    if (llm.handled) return llm;

    final fallback = await _routeAgentPlan(text, interactive: interactive, force: true);
    if (fallback != null) return fallback;

    final missedResult = missed;
    if (missedResult != null) return missedResult;
    return llm;
  }

  /// True when the utterance reads as more than one action, or as an action
  /// that needs a plan rather than a single deterministic step.
  static bool looksCompound(String text) {
    final t = normalize(text);
    if (t.isEmpty) return false;
    if (RegExp(r'\b(and then|then|after that|afterwards|also|plus)\b').hasMatch(t)) {
      return true;
    }
    final verbs = RegExp(
      r'\b(open|launch|send|tell|message|text|call|dial|search|find|tap|type|scroll|swipe|play|read|set|schedule|remind)\b',
    ).allMatches(t).map((m) => m.group(0)).toSet();
    if (verbs.length >= 2) return true;
    if (RegExp(r'\b(send|tell|message|text|schedule|remind)\b').hasMatch(t)) {
      return true;
    }
    return false;
  }

  static const _vigilTargets = {
    'group', 'groups', 'inbox', 'feed', 'feeds', 'messages', 'message', 'chat',
    'chats', 'alerts', 'alert', 'digest', 'summary', 'music', 'song', 'songs',
    'track', 'tracks', 'email', 'emails', 'notifications', 'notification',
  };

  /// Opens an installed app by the name the person said. The package manager
  /// is asked first because it works without the accessibility service; the
  /// accessibility path is the fallback. When neither knows the name the
  /// command falls through to the model instead of failing.
  Future<CommandResult?> _routeApp(String text) async {
    final match = RegExp(
      r'^(?:open|launch|start|go to|run|switch to)\s+(?:the\s+)?(?:app\s+|application\s+)?(.+)$',
    ).firstMatch(text);
    if (match == null) return null;
    var label = match.group(1)!.trim();
    label = label.replaceAll(RegExp(r'\s+(on|on my phone|in my phone)\s*$'), '');
    if (label.isEmpty) return null;
    if (_vigilTargets.contains(label.toLowerCase())) return null;

    final byLabel = await _capabilities.launchAppByLabel(label);
    if (byLabel) {
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: 'Opening $label.',
        mode: 'device',
        detail: {'action': 'launch_app_label', 'label': label, 'ok': true},
      );
    }

    final byAgent = await _capabilities.agentOpenApp(label);
    if (byAgent) {
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: 'Opening $label.',
        mode: 'agent',
        detail: {'action': 'agent_open_app', 'label': label, 'ok': true},
      );
    }
    return null;
  }

  /// Asks the model which track on this phone is closest to what was said.
  /// The library on the phone is the only source of truth, so the model picks
  /// from that list instead of inventing a song.
  Future<CommandResult?> _matchSongWithModel(String query) async {
    final matcher = _songMatcher;
    if (matcher == null) return null;
    final library = await _capabilities.mediaLibraryList();
    if (library.isEmpty) return null;
    SongMatch? match;
    try {
      match = await matcher(query, library);
    } catch (_) {
      return null;
    }
    if (match == null) return null;
    final played = await _capabilities.mediaLibraryPlayId(match.id);
    final started = played['ok'] == true;
    if (!started) {
      final reason = (played['reason'] ?? '').toString();
      return CommandResult(
        outcome: CommandOutcome.unknown,
        spoken: reason.isEmpty
            ? 'I found ${match.title} but the phone would not play it.'
            : 'I found ${match.title} but $reason.',
        mode: 'music',
        detail: {
          'action': 'media_library_match',
          'query': query,
          'title': match.title,
          'ok': false,
        },
      );
    }
    final alternatives = match.alternatives
        .where((a) => a.toLowerCase() != match!.title.toLowerCase())
        .take(2)
        .toList();
    final spoken = alternatives.isEmpty
        ? 'Playing ${match.title}, the closest match I found.'
        : 'Playing ${match.title}. ${alternatives.join(' and ')} also sound close.';
    return CommandResult(
      outcome: CommandOutcome.executed,
      spoken: spoken,
      mode: 'music',
      detail: {
        'action': 'media_library_match',
        'query': query,
        'title': match.title,
        'artist': match.artist,
        'source': match.source,
        'ok': true,
      },
    );
  }

  Future<CommandResult?> _routeMusic(String text) async {
    final named = RegExp(
      r'\bplay\s+(?!music\b|song\b|track\b|playlist\b)(.+)$',
    ).firstMatch(text);
    if (named != null) {
      final title = named.group(1)!.trim();
      final result = await _capabilities.mediaLibraryPlayTitle(title);
      final ok = result['ok'] == true;
      final played = (result['title'] ?? title).toString();
      final reason = (result['reason'] ?? '').toString();
      if (ok) {
        return CommandResult(
          outcome: CommandOutcome.executed,
          spoken: 'Playing $played.',
          mode: 'music',
          detail: {'action': 'media_library_play', 'title': title, 'ok': ok},
        );
      }
      if (result['permission'] == true) {
        return CommandResult(outcome: CommandOutcome.answered, spoken: reason, mode: 'music');
      }
      final fuzzy = await _matchSongWithModel(title);
      if (fuzzy != null) return fuzzy;
      return CommandResult(
        outcome: CommandOutcome.unknown,
        spoken: reason.isEmpty
            ? 'I could not find that song on this phone.'
            : reason,
        mode: 'music',
        detail: {'action': 'media_library_play', 'title': title, 'ok': ok},
      );
    }
    if (RegExp(r'\b(play|resume|start)\b.*\b(music|song|track|playlist)\b')
        .hasMatch(text)) {
      final resumed = await _capabilities.mediaLibraryResume();
      final ok = resumed || await _capabilities.mediaPlay();
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: ok ? 'Music resumed.' : 'I could not find a media session to resume.',
        mode: 'music',
        detail: {'action': 'media_play', 'ok': ok},
      );
    }
    if (RegExp(r'\bpause\b.*\b(music|song|track|playback)\b')
            .hasMatch(text) ||
        RegExp(r'\b(pause|stop)\b\s+(the\s+)?(music|song|track)\b').hasMatch(text)) {
      final ok = await _capabilities.mediaPause();
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: ok ? 'Music paused.' : 'Nothing was playing.',
        mode: 'music',
        detail: {'action': 'media_pause', 'ok': ok},
      );
    }
    if (RegExp(r'\bnext\b.*\b(song|track)\b').hasMatch(text) ||
        RegExp(r'\bskip\b.*\b(track|song)\b').hasMatch(text)) {
      final libraryNext = await _capabilities.mediaLibraryNext();
      final ok = libraryNext || await _invokeMedia('media_next');
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: ok ? 'Next track.' : 'No media session to skip.',
        mode: 'music',
        detail: {'action': 'media_next', 'ok': ok},
      );
    }
    if (RegExp(r'\b(previous|last)\b.*\b(song|track)\b').hasMatch(text) ||
        RegExp(r'\bgo back\b.*\btrack\b').hasMatch(text)) {
      final libraryPrevious = await _capabilities.mediaLibraryPrevious();
      final ok = libraryPrevious || await _invokeMedia('media_previous');
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: ok ? 'Previous track.' : 'No media session to go back.',
        mode: 'music',
        detail: {'action': 'media_previous', 'ok': ok},
      );
    }
    final seek = RegExp(
      r'\b(forward|skip ahead|jump ahead|back|rewind|seek)\s+(?:(to|by)\s+)?(\d+) (minute|second)\b',
    ).firstMatch(text);
    if (seek != null) {
      final amount = int.tryParse(seek[3]!);
      if (amount == null || amount > 86400) {
        return const CommandResult.unknown('Choose a shorter seek time.');
      }
      final seconds = amount * (seek[4] == 'minute' ? 60 : 1);
      final absolute = seek[2] == 'to' || seek[1] == 'seek';
      final position = absolute ? await _capabilities.mediaPosition() : 0;
      if (position == null) {
        return const CommandResult(outcome: CommandOutcome.answered,
            spoken: 'The player did not report its position.', mode: 'music');
      }
      final backwards = seek[1] == 'back' || seek[1] == 'rewind';
      final delta = absolute ? seconds - position ~/ 1000 : (backwards ? -seconds : seconds);
      final ok = await _capabilities.mediaSeek(delta);
      return CommandResult(
        outcome: ok ? CommandOutcome.executed : CommandOutcome.answered,
        spoken: ok ? 'Playback position changed.' : 'The player does not expose seeking.',
        mode: 'music',
        detail: {'action': 'media_seek', 'seconds': delta, 'ok': ok},
      );
    }
    if (RegExp(r'\bwhere (is|are)\b.*\b(song|track|playback)\b').hasMatch(text)) {
      final pos = await _capabilities.mediaPosition();
      return CommandResult(
        outcome: CommandOutcome.answered,
        spoken: pos == null
            ? 'I cannot see the player position.'
            : 'The track is at ${_fmtDuration(pos)}.',
        mode: 'music',
        detail: {'action': 'media_position', 'position_ms': pos},
      );
    }
    if (RegExp(r'\b(turn down|lower|reduce|decrease)\b.*\bvolume\b').hasMatch(text) ||
        RegExp(r'\bvolume down\b').hasMatch(text)) {
      final level = await _capabilities.volumeDown();
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: 'Volume at $level.',
        mode: 'music',
        detail: {'action': 'volume_down', 'level': level},
      );
    }
    if (RegExp(r'\b(turn up|raise|increase)\b.*\bvolume\b').hasMatch(text) ||
        RegExp(r'\bvolume up\b').hasMatch(text)) {
      final level = await _capabilities.volumeUp();
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: 'Volume at $level.',
        mode: 'music',
        detail: {'action': 'volume_up', 'level': level},
      );
    }
    return null;
  }

  Future<CommandResult?> _routeDevice(String text) async {
    if (RegExp(r'\b(torch|flashlight|flash)\b').hasMatch(text)) {
      final on = !RegExp(r'\b(off|stop|disable)\b').hasMatch(text);
      final available = await _capabilities.torchAvailable();
      if (!available) {
        return const CommandResult(
          outcome: CommandOutcome.unknown,
          spoken: 'This device has no torch I can drive.',
          mode: 'device',
        );
      }
      final ok = await _capabilities.torchSet(on);
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: ok ? 'Torch ${on ? 'on' : 'off'}.' : 'Torch did not respond.',
        mode: 'device',
        detail: {'action': 'torch_set', 'on': on, 'ok': ok},
      );
    }
    if (RegExp(r'\b(mute|silence)\b').hasMatch(text)) {
      final level = await _capabilities.volumeSet(0);
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: level == 0 ? 'Muted.' : 'Volume is at $level.',
        mode: 'device',
        detail: {'action': 'mute', 'level': level},
      );
    }
    final setLevel = RegExp(r'\bvolume\b.*?\bto\s+(\d+)').firstMatch(text);
    if (setLevel != null) {
      final wanted = int.tryParse(setLevel.group(1) ?? '') ?? 0;
      final level = await _capabilities.volumeSet(wanted);
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: 'Volume at $level.',
        mode: 'device',
        detail: {'action': 'volume_set', 'level': level, 'requested': wanted},
      );
    }
    if (RegExp(r'\bbattery\b').hasMatch(text)) {
      final level = await _capabilities.batteryLevel();
      return CommandResult(
        outcome: CommandOutcome.answered,
        spoken: 'Battery is at $level percent.',
        mode: 'device',
        detail: {'action': 'battery_level', 'level': level},
      );
    }
    if (RegExp(r'\b(read|what.s on|what is on)\b.*\bscreen\b').hasMatch(text) ||
        RegExp(r'\bscreen\b.*\b(read|say|tell me)\b').hasMatch(text)) {
      final content = await _capabilities.screenText();
      return CommandResult(
        outcome: CommandOutcome.answered,
        spoken: (content == null || content.trim().isEmpty)
            ? 'I could not read the screen.'
            : 'On screen: $content',
        mode: 'device',
        detail: {'action': 'screen_text', 'text': content},
      );
    }
    final copy = RegExp(r'\bcopy\b\s+(.+)$').firstMatch(text);
    if (copy != null) {
      final value = copy.group(1)!.trim();
      final ok = await _capabilities.clipboardWrite(value);
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: ok ? 'Copied.' : 'Could not write to the clipboard.',
        mode: 'device',
        detail: {'action': 'clipboard_write', 'ok': ok},
      );
    }
    if (RegExp(r'\bclipboard\b').hasMatch(text)) {
      final value = await _capabilities.clipboardRead();
      return CommandResult(
        outcome: CommandOutcome.answered,
        spoken: (value == null || value.isEmpty)
            ? 'The clipboard is empty.'
            : 'Clipboard: $value',
        mode: 'device',
        detail: {'action': 'clipboard_read', 'text': value},
      );
    }
    return null;
  }

  /// Phone calls stay deterministic and offline: answering a ringing call and
  /// dialling a contact never reach the model.
  Future<CommandResult?> _routeCall(String text) async {
    if (RegExp(r'\b(answer|pick up|accept)\b.*\b(call|phone)\b').hasMatch(text) ||
        RegExp(r'\b(answer|pick up|accept)\s+(the\s+)?(incoming\s+)?call\b')
            .hasMatch(text)) {
      final outcome = await _capabilities.answerCall();
      final ok = outcome['ok'] == true;
      final reason = (outcome['reason'] ?? '').toString();
      final spoken = ok
          ? 'Answering.'
          : reason == 'not_ringing'
              ? 'There is no call ringing right now.'
              : reason == 'needs_default_dialer'
                  ? 'I need to be your default phone app before I can answer calls.'
                  : 'I could not answer that call.';
      return CommandResult(
        outcome: ok ? CommandOutcome.executed : CommandOutcome.unknown,
        spoken: spoken,
        mode: 'device',
        detail: {'action': 'call_answer', 'ok': ok, 'reason': reason},
      );
    }
    final call = RegExp(r'\b(call|dial|ring)\b\s+([a-z0-9 ]+)$').firstMatch(text);
    if (call != null) {
      final who = call.group(2)!.trim();
      final contacts = await _capabilities.searchContacts(who);
      if (contacts.isEmpty) {
        return CommandResult(
          outcome: CommandOutcome.unknown,
          spoken: 'I could not find $who in your contacts.',
          mode: 'device',
          detail: {'action': 'contact_search', 'query': who},
        );
      }

      // Rank by the matcher score, and when the top two are close the caller is
      // asked which one they meant rather than guessing at a wrong number.
      double scoreOf(Map<String, dynamic> c) {
        final raw = c['score'];
        if (raw is num) return raw.toDouble();
        return 0;
      }

      final ranked = [...contacts]..sort((a, b) => scoreOf(b).compareTo(scoreOf(a)));
      final top = ranked.first;
      final ambiguous = ranked.length > 1 &&
          (scoreOf(ranked[1]) - scoreOf(top)).abs() < 0.75;

      if (ambiguous) {
        final names = ranked
            .take(3)
            .map((c) => (c['name'] ?? '').toString())
            .where((n) => n.isNotEmpty)
            .toList();
        // Ask once which contact was meant instead of dialling a guess.
        return CommandResult(
          outcome: CommandOutcome.needsConfirm,
          spoken: 'Which ${names.join(", ")}?',
          mode: 'device',
          needsConfirm: true,
          confirmLabel: 'Pick a contact',
          detail: {
            'action': 'contact_candidates',
            'query': who,
            'candidates': names,
          },
        );
      }

      final match = top;
      final number = (match['number'] ?? '').toString();
      final name = (match['name'] ?? who).toString();
      return CommandResult(
        outcome: CommandOutcome.needsConfirm,
        spoken: 'Call $name?',
        mode: 'device',
        needsConfirm: true,
        confirmLabel: 'Call $name',
        detail: {'action': 'call_place', 'number': number, 'name': name},
      );
    }
    return null;
  }

  Future<CommandResult?> _routeAgent(String text) async {
    // "stop swiping" halts the continuous swipe loop.
    if (RegExp(r'\bstop\b.*\b(swiping|scrolling)\b').hasMatch(text)) {
      final ok = await _capabilities.agentSwipeStop();
      return CommandResult(
        outcome: ok ? CommandOutcome.executed : CommandOutcome.unknown,
        spoken: ok ? 'Stopped swiping.' : 'Nothing was swiping.',
        mode: 'agent',
        detail: {'action': 'agent_swipe_stop', 'ok': ok},
      );
    }

    // "show the overlay" — talk to Vigil from inside another app.
    if (RegExp(r'\b(show|open|turn on)\b.*\boverlay\b').hasMatch(text)) {
      final ok = await _capabilities.overlayStart();
      return CommandResult(
        outcome: ok ? CommandOutcome.executed : CommandOutcome.unknown,
        spoken: ok
            ? 'Overlay is on.'
            : 'I cannot draw over apps yet. Grant display over other apps first.',
        mode: 'agent',
        detail: {'action': 'overlay_start', 'ok': ok},
      );
    }

    // "swipe speed 3x" / "at three times the speed"
    if (RegExp(r'\bspeed\b').hasMatch(text) &&
        RegExp(r'\b(swipe|swiping|scroll|scrolling)\b').hasMatch(text)) {
      final wordToNum = <String, int>{
        'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5,
      };
      String? found = RegExp(r'\b(\d)\s*(?:x|times)\b').firstMatch(text)?.group(1);
      found ??= RegExp(r'\b(one|two|three|four|five)\b').firstMatch(text)?.group(1);
      final wanted = int.tryParse(found ?? '') ??
          wordToNum[RegExp(r'\b(one|two|three|four|five)\b').firstMatch(text)?.group(1) ?? ''] ??
          1;
      final applied = await _capabilities.agentSwipeSpeed(wanted);
      return CommandResult(
        outcome: applied > 0 ? CommandOutcome.executed : CommandOutcome.unknown,
        spoken: 'Swiping at $applied times speed.',
        mode: 'agent',
        detail: {'action': 'agent_swipe_speed', 'multiplier': applied},
      );
    }

    // "keep swiping down" — repeat until told to stop.
    if (RegExp(r'\b(keep|continue|start)\b.*\b(swipe|swiping|scroll|scrolling)\b')
        .hasMatch(text)) {
      final direction = RegExp(r'\b(up|down|left|right)\b').firstMatch(text)?.group(1) ?? 'down';
      final slow = RegExp(r'\b(slowly|slow)\b').hasMatch(text);
      final ok = await _capabilities.agentSwipeContinuous(
        direction,
        multiplier: slow ? 1 : 2,
      );
      return CommandResult(
        outcome: ok ? CommandOutcome.executed : CommandOutcome.unknown,
        spoken: ok
            ? 'Still swiping $direction. Say stop swiping to halt.'
            : 'I cannot swipe right now.',
        mode: 'agent',
        detail: {'action': 'agent_swipe_continuous', 'direction': direction, 'ok': ok},
      );
    }

    if (RegExp(r'\b(keep\s+)?swiping?\s+(\w+)\s+(slowly|slow)\b').hasMatch(text) ||
        RegExp(r'\bkeep\s+scrolling?\s+(\w+)\s+(slowly|slow)\b').hasMatch(text)) {
      final match = RegExp(r'\b(swiping?|scrolling?)\s+(up|down)\s+(slowly|slow)\b')
          .firstMatch(text);
      final direction = match?.group(2) ?? 'down';
      final ok = await _capabilities.agentScroll(direction, slow: true);
      return CommandResult(
        outcome: ok ? CommandOutcome.executed : CommandOutcome.unknown,
        spoken: ok ? 'Scrolling $direction slowly.' : 'I cannot scroll right now.',
        mode: 'agent',
        detail: {'action': 'agent_scroll', 'direction': direction, 'slow': true, 'ok': ok},
      );
    }
    if (RegExp(r'\b(swipe|scroll)\b\s+(up|down)\b').hasMatch(text)) {
      final match = RegExp(r'\b(swipe|scroll)\b\s+(up|down)\b').firstMatch(text);
      final direction = match?.group(2) ?? 'down';
      // Real gesture first (works in feeds); coarse scroll action as fallback.
      var ok = await _capabilities.agentSwipe(direction);
      if (!ok) ok = await _capabilities.agentScroll(direction);
      return CommandResult(
        outcome: ok ? CommandOutcome.executed : CommandOutcome.unknown,
        spoken: ok ? 'Swiping $direction.' : 'I cannot swipe right now.',
        mode: 'agent',
        detail: {'action': 'agent_swipe', 'direction': direction, 'ok': ok},
      );
    }
    if (RegExp(r'\btap\b\s+(.+)$').hasMatch(text)) {
      final target = RegExp(r'\btap\b\s+(.+)$').firstMatch(text)!.group(1)!.trim();
      final ok = await _capabilities.agentTap(target);
      return CommandResult(
        outcome: ok ? CommandOutcome.executed : CommandOutcome.unknown,
        spoken: ok ? 'Tapped $target.' : 'I could not find $target on screen.',
        mode: 'agent',
        detail: {'action': 'agent_tap', 'target': target, 'ok': ok},
      );
    }
    if (RegExp(r'\btype\b\s+(.+)$').hasMatch(text)) {
      final value = RegExp(r'\btype\b\s+(.+)$').firstMatch(text)!.group(1)!.trim();
      final ok = await _capabilities.agentType(value);
      return CommandResult(
        outcome: ok ? CommandOutcome.executed : CommandOutcome.unknown,
        spoken: ok ? 'Typed it.' : 'I could not type that.',
        mode: 'agent',
        detail: {'action': 'agent_type', 'text': value, 'ok': ok},
      );
    }
    final open = RegExp(r'\bopen\b\s+(.+)$').firstMatch(text);
    if (open != null) {
      final label = open.group(1)!.trim();
      final ok = await _capabilities.agentOpenApp(label);
      final launched = ok || await _capabilities.launchAppByLabel(label);
      return CommandResult(
        outcome: launched ? CommandOutcome.executed : CommandOutcome.unknown,
        spoken: launched ? 'Opening $label.' : 'I could not find an app called $label.',
        mode: 'agent',
        detail: {'action': 'agent_open_app', 'label': label, 'ok': ok},
      );
    }
    return null;
  }

  Future<CommandResult?> _routeVigil(String text) async {
    final bridge = _bridge;
    if (bridge == null) return null;
    if (RegExp(r'\b(pause|hold|suspend)\b.*\balerts?\b').hasMatch(text) ||
        RegExp(r'\bstop\b.*\balerts?\b').hasMatch(text)) {
      final ok = await bridge.setAlertsPaused(true);
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: ok ? 'Alerts paused.' : 'Could not pause alerts.',
        mode: 'vigil',
        detail: {'action': 'alerts_pause', 'ok': ok},
      );
    }
    if (RegExp(r'\b(resume|unpause|start)\b.*\balerts?\b').hasMatch(text)) {
      final ok = await bridge.setAlertsPaused(false);
      return CommandResult(
        outcome: CommandOutcome.executed,
        spoken: ok ? 'Alerts resumed.' : 'Could not resume alerts.',
        mode: 'vigil',
        detail: {'action': 'alerts_resume', 'ok': ok},
      );
    }
    if (RegExp(r'\b(digest|brief me|summary)\b').hasMatch(text)) {
      final text2 = await bridge.digest();
      return CommandResult(
        outcome: CommandOutcome.answered,
        spoken: text2,
        mode: 'vigil',
        detail: {'action': 'digest'},
      );
    }
    if (RegExp(r'\bsearch\b\s+(.+)$').hasMatch(text)) {
      final query = RegExp(r'\bsearch\b\s+(.+)$').firstMatch(text)!.group(1)!.trim();
      final found = await bridge.searchMessages(query);
      return CommandResult(
        outcome: CommandOutcome.answered,
        spoken: found,
        mode: 'vigil',
        detail: {'action': 'search', 'query': query},
      );
    }
    if (RegExp(r'\bstatus\b').hasMatch(text)) {
      final line = await bridge.statusLine();
      return CommandResult(
        outcome: CommandOutcome.answered,
        spoken: line,
        mode: 'vigil',
        detail: {'action': 'status'},
      );
    }
    return null;
  }

  /// Runs the LLM agent loop for compound or ambiguous requests. The backend
  /// decides the plan; the phone executes it locally, one step at a time.
  Future<CommandResult?> _routeAgentPlan(
    String text, {
    required bool interactive,
    bool force = false,
  }) async {
    final bridge = _bridge;
    final loop = _agentLoop;
    if (bridge == null || loop == null) return null;
    if (!force && !interactive && !looksCompound(text)) return null;

    final result = await loop.handle(text);
    if (result.spoken.trim().isEmpty) return null;
    if (result.confirm) {
      return CommandResult(
        outcome: CommandOutcome.needsConfirm,
        spoken: result.spoken,
        mode: 'agent_plan',
        needsConfirm: true,
        confirmLabel: result.confirmLabel,
        detail: {'action': 'agent_plan_confirm', 'goal': result.goal},
      );
    }
    if (result.clarify) {
      return CommandResult(
        outcome: CommandOutcome.answered,
        spoken: result.spoken,
        mode: 'agent_plan',
        detail: {'action': 'agent_plan_clarify', 'question': result.question},
      );
    }
    return CommandResult(
      outcome: CommandOutcome.executed,
      spoken: result.spoken,
      mode: 'agent_plan',
      detail: {
        'action': 'agent_plan',
        'goal': result.goal,
        'steps': result.executed.length,
      },
    );
  }

  Future<CommandResult> _routeLlm(String text, {required bool interactive}) async {
    final bridge = _bridge;
    if (bridge == null) {
      return CommandResult.unknown(
          'I do not know that command yet. Try torch on, volume up, or play music.');
    }
    final context = <String, dynamic>{
      'interactive': interactive,
      'screen': await _capabilities.screenText(),
      'call_state': await _capabilities.callState(),
    };
    final interpretation = await bridge.interpret(
      text,
      capabilities: const [
        'torch',
        'volume',
        'media_play',
        'media_pause',
        'media_next',
        'media_previous',
        'media_seek',
        'screen_text',
        'clipboard',
        'battery',
        'contact_call',
        'agent_scroll',
        'agent_swipe',
        'agent_swipe_continuous',
        'agent_swipe_stop',
        'agent_swipe_speed',
        'overlay_start',
        'agent_tap',
        'agent_type',
        'agent_open_app',
        'alerts_pause',
        'search',
        'digest',
        'opencode',
      ],
      context: context,
    );
    if (interpretation == null) {
      return CommandResult.unknown(
          'I could not reach the assistant. Try again in a moment.');
    }
    final reply = interpretation.reply;
    if (reply != null && reply.trim().isNotEmpty) {
      return CommandResult(
        outcome: CommandOutcome.answered,
        spoken: reply,
        mode: 'llm',
        detail: {'intent': interpretation.intent, 'slots': interpretation.slots},
      );
    }
    if (interpretation.confidence < 0.55) {
      return CommandResult.unknown(
          'I do not know that command yet. Try torch on, volume up, or play music.');
    }
    final replay = await run(_replayText(interpretation.intent, interpretation.slots),
        mode: CommandMode.auto, interactive: interactive, allowLlm: false);
    if (replay.handled) {
      return CommandResult(
        outcome: replay.outcome,
        spoken: replay.spoken,
        mode: 'llm',
        detail: {...replay.detail, 'intent': interpretation.intent},
        needsConfirm: replay.needsConfirm,
        confirmLabel: replay.confirmLabel,
      );
    }
    return CommandResult.unknown(replay.spoken);
  }

  /// Fills the placeholders in an intent with the slots the model filled in,
  /// so "open APP" with label "whatsapp" replays as "open whatsapp".
  /// Maps an LLM intent onto the deterministic command text the routers
  /// understand. Without this the model's decision has nothing to replay and
  /// the utterance dead-ends in "I do not know that command".
  static String _replayText(String intent, Map<String, dynamic> slots) {
    final verb = intent.trim().toLowerCase();
    String slot(String key, [String fallback = '']) =>
        (slots[key]?.toString().trim().isNotEmpty ?? false)
            ? slots[key].toString().trim()
            : fallback;

    // Swipe family — the LLM chooses direction and speed.
    if (verb.contains('swipe_stop') || verb.contains('stop_swip')) {
      return 'stop swiping';
    }
    if (verb.contains('swipe_continuous') ||
        verb.contains('keep_swiping') ||
        verb.contains('continue_swip')) {
      final direction = slot('direction', 'down');
      return 'keep swiping $direction';
    }
    if (verb.contains('swipe_speed') || verb.contains('set_speed')) {
      final multiplier = slot('multiplier', slot('speed', '2'));
      return 'swipe speed $multiplier x';
    }
    if (verb.contains('swipe') || verb.contains('scroll')) {
      final direction = slot('direction', 'down');
      final multiplier = slot('multiplier');
      return multiplier.isEmpty
          ? 'swipe $direction'
          : 'swipe speed $multiplier x';
    }

    // Overlay — speak to Vigil from inside another app.
    if (verb.contains('overlay_start') || verb.contains('show_overlay')) {
      return 'show overlay';
    }
    if (verb.contains('overlay_stop') || verb.contains('hide_overlay')) {
      return 'hide overlay';
    }

    var text = intent;
    const textSlots = <String, String>{
      'APP': 'label',
      'LABEL': 'target',
      'NAME': 'name',
      'TEXT': 'text',
      'DIRECTION': 'direction',
      'MULTIPLIER': 'multiplier',
    };
    textSlots.forEach((placeholder, key) {
      final value = slots[key]?.toString() ?? '';
      if (value.isNotEmpty) text = text.replaceAll(placeholder, value);
    });
    if (slots['level'] != null) {
      text = text.replaceAll('N', slots['level'].toString());
    }
    if (slots['seconds'] != null) {
      text = text.replaceAll('N', slots['seconds'].toString());
    }
    return text.trim();
  }

  Future<bool> _invokeMedia(String action) async {
    switch (action) {
      case 'media_next':
        return _capabilities.mediaNext();
      case 'media_previous':
        return _capabilities.mediaPrevious();
      default:
        return false;
    }
  }

  static String _fmtDuration(int milliseconds) {
    final total = max(0, milliseconds) ~/ 1000;
    final minutes = total ~/ 60;
    final seconds = total % 60;
    return '${minutes}m ${seconds}s';
  }
}
