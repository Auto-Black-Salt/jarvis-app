import 'dart:typed_data';

/// The voice link to the robot, independent of how it is carried.
abstract class RobotLink {
  /// Emits true when the robot is connected and ready, false when it is lost.
  Stream<bool> get connected;

  /// Opus frames from the robot's microphone (16 kHz mono, 60 ms).
  Stream<Uint8List> get audioIn;

  /// JSON messages from the robot. Pings are swallowed.
  Stream<Map<String, dynamic>> get messages;

  Future<void> sendJson(Map<String, dynamic> message);

  /// Sends one Opus frame (24 kHz mono, 60 ms) for the robot to play.
  Future<void> sendAudio(Uint8List opusFrame);
}
