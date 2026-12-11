import 'dart:typed_data';

/// Turns the robot's microphone audio into text. English, and on the phone
/// itself: nothing is sent to a speech service.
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

/// Turns text into speech for the robot's speaker. No sound leaves the phone.
abstract class TextToSpeech {
  /// The best English voice installed on the phone.
  Future<VoiceQuality> voiceQuality();

  /// Speaks [text]: 24 kHz mono audio that ends when the text has been said.
  Stream<Int16List> speak(String text);

  /// Ends whatever is being spoken.
  Future<void> stop();
}
