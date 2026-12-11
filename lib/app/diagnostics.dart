import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../brain/chat_model.dart';
import '../speech/speech.dart';

/// Measures every round of talking: how long recognition took, and how long
/// the person waited for the first sound of the answer. Kept in memory for
/// the settings page and in Documents/rounds.log.
class RoundLog {
  final ValueNotifier<List<String>> lines = ValueNotifier(const []);

  /// 'brain' or 'echo'.
  String mode = 'brain';
  String voice = '?';

  DateTime? _speechEnded;
  String _transcript = '';
  int _recognitionMs = 0;
  bool _waitingForSound = false;
  File? _file;

  Future<void> open() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      _file = File('${dir.path}/rounds.log');
    } catch (e) {
      debugPrint('round log: no file: $e');
    }
  }

  void speechEnded() => _speechEnded = DateTime.now();

  void transcript(String text) {
    final ended = _speechEnded;
    if (ended == null) return;
    _transcript = text;
    _recognitionMs = DateTime.now().difference(ended).inMilliseconds;
    _waitingForSound = text.isNotEmpty;
    if (text.isEmpty) _write('heard nothing, recognition $_recognitionMs ms');
  }

  void firstSound() {
    final ended = _speechEnded;
    if (!_waitingForSound || ended == null) return;
    _waitingForSound = false;
    final total = DateTime.now().difference(ended).inMilliseconds;
    _write('heard "$_transcript", recognition $_recognitionMs ms, first sound $total ms');
  }

  void note(String text) => _write(text);

  void _write(String text) {
    final where = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.resumed => 'in front',
      null => 'unknown',
      _ => 'locked or in background',
    };
    final line = '${DateTime.now().toIso8601String().substring(0, 19)} [$mode, $where, voice $voice] $text';
    lines.value = [...lines.value.length > 200 ? lines.value.skip(50) : lines.value, line];
    unawaited(_file?.writeAsString('$line\n', mode: FileMode.append).catchError((Object e) {
      debugPrint('round log: $e');
      return File('');
    }));
  }
}

class TimedSpeechToText implements SpeechToText {
  TimedSpeechToText(this._inner, this._log);
  final SpeechToText _inner;
  final RoundLog _log;

  @override
  Future<void> start() async {
    try {
      await _inner.start();
    } catch (e) {
      _log.note('speech recognition could not start: $e');
      rethrow;
    }
  }

  @override
  void addPcm(Int16List pcm16k) => _inner.addPcm(pcm16k);

  @override
  Future<String> finish() async {
    _log.speechEnded();
    try {
      final text = await _inner.finish();
      _log.transcript(text);
      return text;
    } catch (e) {
      _log.note('speech recognition failed: $e');
      rethrow;
    }
  }

  @override
  Future<void> cancel() => _inner.cancel();
}

class TimedTextToSpeech implements TextToSpeech {
  TimedTextToSpeech(this._inner, this._log);
  final TextToSpeech _inner;
  final RoundLog _log;

  @override
  Future<VoiceQuality> voiceQuality() => _inner.voiceQuality();

  @override
  Stream<Int16List> speak(String text) {
    var first = true;
    var samples = 0;
    return _inner.speak(text).transform(StreamTransformer.fromHandlers(
      handleData: (pcm, sink) {
        if (first) {
          first = false;
          _log.firstSound();
        }
        samples += pcm.length;
        sink.add(pcm);
      },
      handleDone: (sink) {
        if (samples == 0) _log.note('the voice produced no sound for "$text"');
        sink.close();
      },
    ));
  }

  @override
  Future<void> stop() => _inner.stop();
}

/// A stand-in brain for testing speech without a language model: it says
/// back what it heard. Every fourth answer comes after a 30 second wait, to
/// show that the phone keeps working through a long silence.
class EchoModel implements ChatModel {
  int _round = 0;

  @override
  Stream<ModelEvent> send(List<ChatMessage> messages,
      {List<ToolSpec> tools = const [], int maxTokens = 400}) async* {
    _round++;
    if (_round % 4 == 0) await Future<void>.delayed(const Duration(seconds: 30));
    final heard = messages.lastWhere((m) => m.role == 'user').content;
    yield TextDelta('[happy] You said: $heard');
    yield const ModelDone();
  }
}
