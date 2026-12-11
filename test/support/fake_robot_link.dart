import 'dart:async';
import 'dart:typed_data';

import 'package:jarvis/link/robot_link.dart';

/// A [RobotLink] for tests: records everything sent, and lets the test play
/// the robot's part.
class FakeRobotLink implements RobotLink {
  final _connected = StreamController<bool>.broadcast(sync: true);
  final _audioIn = StreamController<Uint8List>.broadcast(sync: true);
  final _messages = StreamController<Map<String, dynamic>>.broadcast(sync: true);

  /// Everything sent to the robot, in order: a `Map` for JSON, a `Uint8List`
  /// for an audio frame.
  final List<Object> sent = [];

  List<Map<String, dynamic>> get sentJson => sent.whereType<Map<String, dynamic>>().toList();
  int get sentAudioCount => sent.whereType<Uint8List>().length;

  @override
  Stream<bool> get connected => _connected.stream;
  @override
  Stream<Uint8List> get audioIn => _audioIn.stream;
  @override
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  void robotConnects() => _connected.add(true);
  void robotDisconnects() => _connected.add(false);
  void robotSays(Map<String, dynamic> message) => _messages.add(message);
  void robotAudio(Uint8List opusFrame) => _audioIn.add(opusFrame);

  @override
  Future<void> sendJson(Map<String, dynamic> message) async => sent.add(message);
  @override
  Future<void> sendAudio(Uint8List opusFrame) async => sent.add(opusFrame);
}
