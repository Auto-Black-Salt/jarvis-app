import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../audio/end_of_speech.dart';
import '../audio/voice_codec.dart';
import '../brain/agent.dart';
import '../brain/reply_shaping.dart';
import '../link/robot_link.dart';
import '../speech/speech.dart';
import 'speech_sender.dart';

enum ConversationState { disconnected, idle, listening, thinking, speaking }

/// One question and its answer.
class Exchange {
  const Exchange({required this.heard, required this.said, required this.emotion});
  final String heard;
  final String said;
  final String emotion;
}

/// Something that was just said, by the person or by Jarvis (one sentence).
class Spoken {
  const Spoken({required this.byJarvis, required this.text});
  final bool byJarvis;
  final String text;
}

/// The phone's side of talking with the robot: hears the question, asks the
/// brain, and speaks the answer, while telling the robot what face to make.
///
/// The robot decides when a conversation starts (wake word) and when it
/// listens; the phone decides when the person has finished talking and when
/// the conversation is over.
class Conversation {
  Conversation({
    required this.link,
    required this.codec,
    required this.stt,
    required this.tts,
    required this.agent,
    DateTime Function() now = DateTime.now,
  })  : _now = now,
        _sender = SpeechSender(link: link, codec: codec, now: now);

  static const String apology = "Sorry, I can't reach my brain right now.";

  /// How long the brain may take before the first sentence.
  Duration thinkingTimeout = const Duration(seconds: 20);

  /// A pause this long makes the next question a new conversation.
  static const Duration forgetAfter = Duration(minutes: 10);

  final RobotLink link;
  final VoiceCodec codec;
  final SpeechToText stt;
  final TextToSpeech tts;
  /// The brain. May be replaced between turns (new settings).
  Agent agent;
  final DateTime Function() _now;
  final SpeechSender _sender;

  final _state = ValueNotifier(ConversationState.disconnected);
  final _exchanges = StreamController<Exchange>.broadcast();
  final _transcript = StreamController<Spoken>.broadcast();
  final _detector = EndOfSpeechDetector();
  final _subscriptions = <StreamSubscription<Object?>>[];

  /// Goes up whenever what was going on is over; work that was started
  /// before then notices and stops.
  int _turn = 0;

  /// True while the microphone audio belongs to an utterance.
  bool _hearing = false;
  Future<void>? _sttStarted;
  bool _sttReady = false;
  final List<Int16List> _early = [];
  Timer? _thinkingTimer;
  DateTime? _lastTurnAt;

  /// Told what happens while listening (for the diagnostics log).
  void Function(String note)? onNote;
  int _framesHeard = 0;

  void _noteLevels(String what) {
    final levels = _detector.takeLevels()..sort();
    if (levels.isEmpty) {
      onNote?.call('$what: no sound arrived from the robot');
      return;
    }
    onNote?.call('$what: ${levels.length} frames, loudness quietest ${levels.first}, '
        'middle ${levels[levels.length ~/ 2]}, loudest ${levels.last}');
  }

  ValueListenable<ConversationState> get state => _state;
  Stream<Exchange> get exchanges => _exchanges.stream;

  /// Everything said, as it is said: the question when it is understood,
  /// then each sentence of the answer when Jarvis starts saying it.
  Stream<Spoken> get transcript => _transcript.stream;

  void start() {
    if (_subscriptions.isNotEmpty) return;
    _subscriptions
      ..add(link.connected.listen(_onConnected))
      ..add(link.messages.listen(_onMessage))
      ..add(link.audioIn.listen(_onAudio));
  }

  Future<void> dispose() async {
    _stopEverything();
    for (final s in _subscriptions) {
      await s.cancel();
    }
    _subscriptions.clear();
    await _exchanges.close();
    await _transcript.close();
  }

  // ---- from the robot ----

  void _onConnected(bool up) {
    if (up) {
      if (_state.value == ConversationState.disconnected) _state.value = ConversationState.idle;
    } else {
      _stopEverything();
      _state.value = ConversationState.disconnected;
    }
  }

  void _onMessage(Map<String, dynamic> message) {
    switch (message['type']) {
      case 'hello':
        if (_state.value == ConversationState.disconnected) _state.value = ConversationState.idle;
        _send({
          'type': 'hello',
          'transport': 'ble',
          'session_id': _newSessionId(),
          'audio_params': {
            'format': 'opus',
            'sample_rate': VoiceCodec.outRate,
            'channels': 1,
            'frame_duration': 60,
          },
        });
      case 'listen':
        switch (message['state']) {
          case 'start':
            _beginListening();
          case 'stop':
            if (_hearing) _utteranceEnded();
        }
      case 'abort':
        _interrupted();
      case 'goodbye':
        _stopEverything();
        if (_state.value != ConversationState.disconnected) _state.value = ConversationState.idle;
    }
  }

  void _onAudio(Uint8List packet) {
    if (!_hearing) return;
    final pcm = codec.decode(packet);
    if (++_framesHeard % 50 == 0) _noteLevels('listening');
    if (_sttReady) {
      stt.addPcm(pcm);
    } else {
      _early.add(pcm);
    }
    switch (_detector.add(pcm)) {
      case SpeechEvent.ended:
        _noteLevels('speech ended');
        _utteranceEnded();
      case SpeechEvent.noSpeech:
        _noteLevels('nobody spoke');
        _nobodySpoke();
      case SpeechEvent.none:
        break;
    }
  }

  // ---- a turn ----

  void _beginListening() {
    _stopEverything();
    final last = _lastTurnAt;
    if (last != null && _now().difference(last) > forgetAfter) agent.reset();
    _state.value = ConversationState.listening;
    _hear();
  }

  /// Starts a new utterance.
  void _hear() {
    final turn = _turn;
    _detector.reset();
    _early.clear();
    _sttReady = false;
    _hearing = true;
    _framesHeard = 0;
    onNote?.call('listening started');
    _sttStarted = stt.start().then((_) {
      onNote?.call('speech recognition ready');
      if (turn != _turn || !_hearing) return;
      _flushEarly();
    });
  }

  void _flushEarly() {
    _sttReady = true;
    for (final pcm in _early) {
      stt.addPcm(pcm);
    }
    _early.clear();
  }

  Future<void> _utteranceEnded() async {
    final turn = _turn;
    _hearing = false;
    var text = '';
    try {
      await _sttStarted;
      if (turn != _turn) return;
      if (!_sttReady) _flushEarly();
      text = (await stt.finish()).trim();
    } catch (e) {
      debugPrint('conversation: speech recognition failed: $e');
    }
    if (turn != _turn) return;
    if (text.isEmpty) {
      _hear(); // nothing understood: keep listening
      return;
    }
    _lastTurnAt = _now();
    await _send({'type': 'stt', 'text': text});
    await _send({'type': 'jarvis', 'state': 'thinking'});
    if (turn != _turn) return;
    _state.value = ConversationState.thinking;
    unawaited(_answer(text, turn));
  }

  /// Nobody said anything for a long time: the conversation is over.
  void _nobodySpoke() {
    _stopEverything();
    _send({'type': 'goodbye'});
    _state.value = ConversationState.idle;
  }

  Future<void> _answer(String heard, int turn) async {
    final shaper = ReplyShaper();
    final sentences = StreamController<String>();
    final said = <String>[];
    var emotion = 'neutral';
    var emotionSent = false;
    var speaking = false;
    var failed = false;
    _transcript.add(Spoken(byJarvis: false, text: heard));
    onNote?.call('asking the brain, with ${agent.remembered} earlier messages');

    _thinkingTimer = Timer(thinkingTimeout, () {
      if (turn != _turn || speaking) return;
      failed = true;
      agent.cancel(); // ends the reply stream below
    });

    // The brain's words become sentences as they arrive...
    unawaited(() async {
      try {
        await for (final delta in agent.reply(heard)) {
          if (turn != _turn) break;
          final ready = shaper.add(delta);
          final known = shaper.emotion;
          if (!emotionSent && known != null) {
            emotionSent = true;
            emotion = known;
            unawaited(_send({'type': 'llm', 'emotion': robotEmotionFor(known)}));
          }
          ready.forEach(sentences.add);
        }
        if (turn == _turn && !failed) shaper.finish().forEach(sentences.add);
      } catch (e) {
        debugPrint('conversation: the brain failed: $e');
        failed = true;
      } finally {
        unawaited(sentences.close());
      }
    }());

    // ...and each sentence is spoken while the brain is still writing.
    Future<void> say(String sentence) async {
      if (!speaking) {
        speaking = true;
        _thinkingTimer?.cancel();
        await _send({'type': 'tts', 'state': 'start'});
        if (turn != _turn) return;
        _state.value = ConversationState.speaking;
      }
      await _send({'type': 'tts', 'state': 'sentence_start', 'text': sentence});
      said.add(sentence);
      _transcript.add(Spoken(byJarvis: true, text: sentence));
      await _sender.send(tts.speak(sentence));
    }

    await for (final sentence in sentences.stream) {
      if (turn != _turn) break;
      await say(sentence);
    }
    _thinkingTimer?.cancel();
    if (turn != _turn) return;

    if (!speaking) {
      // No answer at all: say so, rather than leave the person waiting.
      agent.cancel();
      emotion = 'sad';
      await _send({'type': 'llm', 'emotion': robotEmotionFor(emotion)});
      await say(apology);
      if (turn != _turn) return;
    }

    await _send({'type': 'tts', 'state': 'stop'});
    if (turn != _turn) return;
    _lastTurnAt = _now();
    onNote?.call('answered "${said.join(' ')}"');
    _exchanges.add(Exchange(heard: heard, said: said.join(' '), emotion: emotion));
    // The robot starts listening again by itself and says so.
    _state.value = ConversationState.listening;
  }

  /// The robot was told to stop (the wake word, or its button).
  void _interrupted() {
    final busy = _state.value == ConversationState.thinking ||
        _state.value == ConversationState.speaking;
    if (!busy) return;
    _stopEverything();
    _send({'type': 'tts', 'state': 'stop'});
    _state.value = ConversationState.listening;
  }

  /// Ends whatever is going on, without telling the robot anything.
  void _stopEverything() {
    _turn++;
    _thinkingTimer?.cancel();
    _thinkingTimer = null;
    final wasHearing = _hearing;
    _hearing = false;
    _sttReady = false;
    _early.clear();
    if (wasHearing) unawaited(stt.cancel().catchError((_) {}));
    agent.cancel();
    unawaited(tts.stop().catchError((_) {}));
    _sender.stop();
  }

  Future<void> _send(Map<String, dynamic> message) async {
    if (_state.value == ConversationState.disconnected) return;
    try {
      await link.sendJson(message);
    } catch (e) {
      debugPrint('conversation: could not send ${message['type']}: $e');
    }
  }

  static final _random = Random();
  static String _newSessionId() =>
      List.generate(8, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}
