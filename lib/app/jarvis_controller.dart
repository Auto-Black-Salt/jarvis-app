import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:opus_flutter/opus_flutter.dart' as opus_flutter;

import '../audio/voice_codec.dart';
import '../brain/agent.dart';
import '../brain/openai_style_model.dart';
import '../brain/reply_shaping.dart';
import '../conversation/conversation.dart';
import '../link/ble_robot_link.dart';
import '../speech/apple_speech.dart';
import '../speech/speech.dart';
import 'chat_log.dart';
import 'diagnostics.dart';
import 'settings_store.dart';

/// Builds the parts of the app, holds them together, and is what the screens
/// talk to.
class JarvisController {
  final BleRobotLink link = BleRobotLink();
  final SettingsStore store = SettingsStore();
  final RoundLog rounds = RoundLog();

  final ValueNotifier<bool> ready = ValueNotifier(false);
  final ValueNotifier<String?> problem = ValueNotifier(null);
  final ValueNotifier<bool> robotConnected = ValueNotifier(false);
  final ChatLog chat = ChatLog();
  final ValueNotifier<VoiceQuality?> voice = ValueNotifier(null);
  final ValueNotifier<bool> echoTest = ValueNotifier(false);

  late final Conversation conversation;
  late BrainSettings settings;
  late final TextToSpeech _tts;
  int _requestId = 100;

  Future<void> start() async {
    try {
      await rounds.open();
      settings = await store.load();
      final codec = OpusVoiceCodec.open(await opus_flutter.load() as dynamic);
      _tts = TimedTextToSpeech(AppleSpeech.instance.tts, rounds);
      conversation = Conversation(
        link: link,
        codec: codec,
        stt: TimedSpeechToText(AppleSpeech.instance.stt, rounds),
        tts: _tts,
        agent: _brain(),
      )
        ..onNote = rounds.note
        ..start();
      conversation.transcript.listen(chat.add);
      link.connected.listen((up) {
        robotConnected.value = up;
        rounds.note(up ? 'robot connected' : 'robot lost');
      });
      await refreshVoice();
      ready.value = true;
      unawaited(link.start());
    } catch (e) {
      problem.value = 'Jarvis could not start: $e';
    }
  }

  Agent _brain() => Agent(
        model: OpenAiStyleModel(
          baseUrl: settings.baseUrl,
          apiKey: settings.apiKey,
          model: settings.model,
        ),
        systemPrompt: systemPrompt,
      );

  /// Looks again at which voices are installed (after a visit to iOS Settings).
  Future<void> refreshVoice() async {
    try {
      final q = await _tts.voiceQuality();
      voice.value = q;
      rounds.voice = q.name;
    } catch (e) {
      debugPrint('controller: voice quality unknown: $e');
    }
  }

  Future<void> saveSettings(BrainSettings next) async {
    await store.save(next);
    settings = await store.load();
    if (!echoTest.value) conversation.agent = _brain();
  }

  /// Swaps the brain for one that repeats what it hears, with a long enough
  /// patience for its 30 second wait.
  void setEchoTest(bool on) {
    echoTest.value = on;
    rounds.mode = on ? 'echo' : 'brain';
    conversation.thinkingTimeout = Duration(seconds: on ? 45 : 20);
    conversation.agent = on ? Agent(model: EchoModel(), systemPrompt: '') : _brain();
    rounds.note(on ? 'speech test on' : 'speech test off');
  }

  // ---- robot volume (the robot's own "mcp" tools) ----

  Future<Map<String, dynamic>?> _robotTool(String name, Map<String, dynamic> arguments) async {
    if (!robotConnected.value) return null;
    final id = _requestId++;
    final reply = link.messages
        .where((m) => m['type'] == 'mcp' && m['payload'] is Map && m['payload']['id'] == id)
        .first
        .timeout(const Duration(seconds: 3));
    try {
      await link.sendJson({
        'type': 'mcp',
        'payload': {
          'jsonrpc': '2.0',
          'id': id,
          'method': 'tools/call',
          'params': {'name': name, 'arguments': arguments},
        },
      });
      return (await reply)['payload'] as Map<String, dynamic>;
    } catch (e) {
      debugPrint('controller: robot tool $name got no answer: $e');
      return null;
    }
  }

  Future<bool> setVolume(int percent) async {
    final reply = await _robotTool('self.audio_speaker.set_volume', {'volume': percent.clamp(0, 100)});
    return reply != null && reply['error'] == null;
  }

  /// The robot's volume, 0 to 100, or null if it did not say.
  Future<int?> readVolume() async {
    final reply = await _robotTool('self.get_device_status', const {});
    try {
      final text = reply?['result']?['content']?[0]?['text'];
      if (text is! String) return null;
      final volume = (jsonDecode(text) as Map)['audio_speaker']?['volume'];
      return volume is num ? volume.round() : null;
    } catch (_) {
      return null;
    }
  }
}
