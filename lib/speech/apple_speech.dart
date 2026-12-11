import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'speech.dart';

/// Apple's on-device speech recognition and synthesis, through the Swift code
/// in ios/Runner/AppleSpeechPlugin.swift. This is the only file in lib/ that
/// talks to the phone's own system.
class AppleSpeech {
  AppleSpeech._() {
    _channel.setMethodCallHandler(_fromPhone);
  }

  static final AppleSpeech instance = AppleSpeech._();
  static const _channel = MethodChannel('jarvis/speech');

  late final SpeechToText stt = _AppleSpeechToText(this);
  late final TextToSpeech tts = _AppleTextToSpeech(this);

  /// What this phone can do in a language (a locale such as 'hu-HU').
  Future<LanguageSupport> languageSupport(String locale) async {
    final data =
        await _channel.invokeMapMethod<String, String>('languageSupport', {'locale': locale});
    return LanguageSupport(
      recognition: Recognition.values.firstWhere(
        (r) => r.name == data?['recognition'],
        orElse: () => Recognition.none,
      ),
      voice: VoiceQuality.values.where((q) => q.name == data?['voice']).firstOrNull,
    );
  }

  /// Switches hearing and speaking to a language. [allowServer] lets speech
  /// go to Apple when the phone cannot recognise the language by itself.
  Future<void> setLanguage(String locale, {required bool allowServer}) => _channel
      .invokeMethod<void>('setLanguage', {'locale': locale, 'allowServer': allowServer});

  int _nextId = 1;
  final Map<int, StreamController<Int16List>> _speaking = {};

  Future<dynamic> _fromPhone(MethodCall call) async {
    final args = (call.arguments as Map?) ?? const {};
    final speaking = _speaking[args['id']];
    switch (call.method) {
      case 'ttsAudio':
        final bytes = args['pcm'];
        if (speaking != null && bytes is Uint8List && bytes.length >= 2) {
          // Copied, so that the samples are aligned whatever the channel gave us.
          final copy = Uint8List.fromList(bytes.sublist(0, bytes.length & ~1));
          speaking.add(copy.buffer.asInt16List());
        }
      case 'ttsDone':
        _speaking.remove(args['id']);
        unawaited(speaking?.close());
    }
  }

  void _endAllSpeech() {
    final all = _speaking.values.toList();
    _speaking.clear();
    for (final c in all) {
      unawaited(c.close());
    }
  }
}

class _AppleSpeechToText implements SpeechToText {
  _AppleSpeechToText(this._apple);
  // ignore: unused_field
  final AppleSpeech _apple;

  @override
  Future<void> start() => AppleSpeech._channel.invokeMethod<void>('sttStart');

  @override
  void addPcm(Int16List pcm16k) {
    final bytes = Uint8List.fromList(
        pcm16k.buffer.asUint8List(pcm16k.offsetInBytes, pcm16k.lengthInBytes));
    unawaited(AppleSpeech._channel.invokeMethod<void>('sttAddPcm', bytes).catchError((Object e) {
      debugPrint('speech: could not pass audio on: $e');
    }));
  }

  @override
  Future<String> finish() async =>
      await AppleSpeech._channel.invokeMethod<String>('sttFinish') ?? '';

  @override
  Future<void> cancel() => AppleSpeech._channel.invokeMethod<void>('sttCancel');
}

class _AppleTextToSpeech implements TextToSpeech {
  _AppleTextToSpeech(this._apple);
  final AppleSpeech _apple;

  @override
  Future<VoiceQuality> voiceQuality() async {
    final name = await AppleSpeech._channel.invokeMethod<String>('ttsVoiceQuality');
    return VoiceQuality.values.firstWhere((q) => q.name == name, orElse: () => VoiceQuality.compact);
  }

  @override
  Stream<Int16List> speak(String text) {
    final id = _apple._nextId++;
    final controller = StreamController<Int16List>();
    _apple._speaking[id] = controller;
    AppleSpeech._channel.invokeMethod<void>('ttsSpeak', {'id': id, 'text': text}).catchError((Object e) {
      debugPrint('speech: could not speak: $e');
      _apple._speaking.remove(id);
      unawaited(controller.close());
    });
    return controller.stream;
  }

  @override
  Future<void> stop() async {
    await AppleSpeech._channel.invokeMethod<void>('ttsStop');
    _apple._endAllSpeech();
  }
}
