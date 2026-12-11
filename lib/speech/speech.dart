import 'dart:typed_data';

/// Turns the robot's microphone audio into text, on the phone itself
/// whenever the phone can do that for the language.
abstract class SpeechToText {
  /// Begins a new utterance.
  Future<void> start();

  /// Adds microphone audio: 16 kHz mono.
  void addPcm(Int16List pcm16k);

  /// Ends the utterance. Returns what was understood, '' if nothing was.
  Future<String> finish();

  /// Ends the utterance and throws away what was heard.
  Future<void> cancel();
}

enum VoiceQuality { premium, enhanced, compact }

/// Where speech in a language would be recognised.
enum Recognition {
  /// On the phone itself: nothing leaves it.
  onDevice,

  /// Only by sending the speech to Apple.
  server,

  /// Not at all.
  none,
}

/// What the phone can do in one language.
class LanguageSupport {
  const LanguageSupport({required this.recognition, required this.voice});
  final Recognition recognition;

  /// The best installed voice; null when there is none.
  final VoiceQuality? voice;
}

/// Turns text into speech for the robot's speaker. No sound leaves the phone.
abstract class TextToSpeech {
  /// The best voice of the current language installed on the phone.
  Future<VoiceQuality> voiceQuality();

  /// Speaks [text]: 24 kHz mono audio that ends when the text has been said.
  Stream<Int16List> speak(String text);

  /// Ends whatever is being spoken.
  Future<void> stop();
}
