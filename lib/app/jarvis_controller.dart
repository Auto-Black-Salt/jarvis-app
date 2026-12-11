import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:opus_flutter/opus_flutter.dart' as opus_flutter;
import 'package:path_provider/path_provider.dart';

import '../audio/voice_codec.dart';
import '../brain/agent.dart';
import '../brain/chat_model.dart';
import '../brain/language.dart';
import '../brain/long_term_memory.dart';
import '../brain/openai_style_model.dart';
import '../brain/prompt.dart';
import '../conversation/conversation.dart';
import '../link/ble_robot_link.dart';
import '../link/pairing.dart';
import '../speech/apple_speech.dart';
import '../speech/speech.dart';
import 'chat_log.dart';
import 'cloud_notes.dart';
import 'conversation_archive.dart';
import 'diagnostics.dart';
import 'memory_file.dart';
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

  /// The robot this phone belongs to; null until its code was scanned.
  final ValueNotifier<RobotPairing?> pairing = ValueNotifier(null);

  /// The language Jarvis hears and speaks, and how the phone recognises it.
  final ValueNotifier<Language> language = ValueNotifier(Language.english);
  final ValueNotifier<LanguageSupport?> languageSupport = ValueNotifier(null);
  bool _allowServer = false;

  late final Conversation conversation;
  late BrainSettings settings;
  final MemoryFile _memory = MemoryFile();

  /// Ended conversations. They are put away, never deleted.
  final ConversationArchive archive = ConversationArchive(getApplicationDocumentsDirectory);

  /// The real brain. It stays (with what it remembers) while the speech
  /// test borrows the conversation.
  late Agent _brainAgent;

  /// What Jarvis remembers for good. Shown in the settings.
  final ValueNotifier<String> notes = ValueNotifier('');
  final CloudNotes _cloud = CloudNotes();
  late final LongTermMemory _longTerm;
  DateTime? _notesAt;
  bool _compressing = false;
  late final TextToSpeech _tts;
  int _requestId = 100;

  Future<void> start() async {
    try {
      await rounds.open();
      settings = await store.load();
      final speech = await store.loadSpeech();
      language.value = speech.language;
      _allowServer = speech.allowServerRecognition;
      final memory = await _memory.load();
      chat.restore(memory.chat);
      final kept = newerNotes((memory.notes, memory.notesAt), await _cloud.read());
      notes.value = kept.$1;
      _notesAt = kept.$2;
      _brainAgent = _brain(memory.history);
      _longTerm = LongTermMemory(model: _brainAgent.model, notes: kept.$1);
      final codec = OpusVoiceCodec.open(await opus_flutter.load() as dynamic);
      _tts = TimedTextToSpeech(AppleSpeech.instance.tts, rounds);
      conversation = Conversation(
        link: link,
        codec: codec,
        stt: TimedSpeechToText(AppleSpeech.instance.stt, rounds),
        tts: _tts,
        agent: _brainAgent,
      )
        ..onNote = rounds.note
        ..start();
      conversation.transcript.listen((spoken) {
        chat.add(spoken);
        if (!echoTest.value) _remember();
      });
      // The brain adds the answer to what it remembers just after the last
      // sentence is spoken.
      conversation.exchanges.listen((_) async {
        await _remember();
        await _compress();
      });
      link.connected.listen((up) {
        robotConnected.value = up;
        rounds.note(up ? 'robot connected' : 'robot lost');
      });
      await _applyLanguage();
      pairing.value = await store.loadPairing();
      await link.setPairing(pairing.value);
      ready.value = true;
      unawaited(link.start());
    } catch (e) {
      problem.value = 'Jarvis could not start: $e';
    }
  }

  Agent _brain(List<ChatMessage> history) => Agent(
        history: history,
        model: OpenAiStyleModel(
          baseUrl: settings.baseUrl,
          apiKey: settings.apiKey,
          model: settings.model,
        ),
        systemPrompt: systemPromptFor(language.value),
      )..notes = notes.value;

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

  /// Makes this phone the phone of the robot whose code was scanned.
  Future<void> pairWith(RobotPairing scanned) async {
    await store.savePairing(scanned);
    pairing.value = scanned;
    rounds.note('paired with ${scanned.robotName}');
    await link.setPairing(scanned);
  }

  /// What the phone can do in [candidate], to decide before switching.
  Future<LanguageSupport> supportFor(Language candidate) =>
      AppleSpeech.instance.languageSupport(candidate.locale);

  /// Switches the language. The conversation carries on. [allowServer]
  /// must only be true when the person agreed to send speech to Apple.
  Future<void> setLanguage(Language next, {required bool allowServer}) async {
    language.value = next;
    _allowServer = allowServer;
    await store.saveSpeech(SpeechSettings(language: next, allowServerRecognition: allowServer));
    await _applyLanguage();
    rounds.note('language: ${next.name}, recognition ${languageSupport.value?.recognition.name}');
  }

  Future<void> _applyLanguage() async {
    final now = language.value;
    _brainAgent.systemPrompt = systemPromptFor(now);
    _longTerm.language = now;
    conversation.apology = now.apology;
    try {
      await AppleSpeech.instance.setLanguage(now.locale, allowServer: _allowServer);
      languageSupport.value = await supportFor(now);
    } catch (e) {
      debugPrint('controller: could not set the language: $e');
    }
    await refreshVoice();
  }

  Future<void> saveSettings(BrainSettings next) async {
    await store.save(next);
    settings = await store.load();
    // A new address or model carries on the same conversation.
    _brainAgent = _brain(_brainAgent.history);
    _longTerm.model = _brainAgent.model;
    if (!echoTest.value) conversation.agent = _brainAgent;
  }

  /// Forgets the conversation and empties the chat. Nothing else ever does.
  /// Starts a new conversation: the one so far is put away under past
  /// conversations (nothing is deleted) and worked into the long-term
  /// notes; then the chat starts empty.
  Future<void> newConversation() async {
    _brainAgent.cancel();
    await archive.add(_brainAgent.history, chat.value, endedAt: DateTime.now());
    await _compress(everything: true);
    _brainAgent.reset();
    chat.clear();
    rounds.note('new conversation');
    await _remember();
  }

  /// Erases the long-term notes, on the phone and in iCloud.
  Future<void> eraseNotes() async {
    _longTerm.erase(_brainAgent);
    await _notesChanged();
    rounds.note('long-term memory erased');
  }

  /// Moves the older part of a long conversation into the notes.
  Future<void> _compress({bool everything = false}) async {
    if (_compressing || echoTest.value) return;
    _compressing = true;
    try {
      final before = _brainAgent.history.length;
      if (await _longTerm.compress(_brainAgent, everything: everything)) {
        rounds.note('long-term memory updated from ${before - _brainAgent.history.length} messages');
        await _notesChanged();
      }
    } finally {
      _compressing = false;
    }
  }

  Future<void> _notesChanged() async {
    final at = _notesAt = DateTime.now();
    notes.value = _longTerm.notes;
    await _remember();
    await _cloud.write(_longTerm.notes, at);
  }

  Future<void> _remember() =>
      _memory.save(_brainAgent.history, chat.value, notes: notes.value, notesAt: _notesAt);

  /// Swaps the brain for one that repeats what it hears, with a long enough
  /// patience for its 30 second wait.
  void setEchoTest(bool on) {
    echoTest.value = on;
    rounds.mode = on ? 'echo' : 'brain';
    conversation.thinkingTimeout = Duration(seconds: on ? 45 : 20);
    conversation.agent = on ? Agent(model: EchoModel(), systemPrompt: '') : _brainAgent;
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
