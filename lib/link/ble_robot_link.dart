import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'frame_codec.dart';
import 'robot_link.dart';

/// [RobotLink] over Bluetooth LE. Scans for the robot, connects, and keeps
/// reconnecting for as long as the app lives.
class BleRobotLink implements RobotLink {
  static final Guid serviceUuid = Guid('6a760001-2c4b-4b5e-9d1a-4a5256495301');
  static final Guid robotToPhoneUuid = Guid('6a760002-2c4b-4b5e-9d1a-4a5256495301');
  static final Guid phoneToRobotUuid = Guid('6a760003-2c4b-4b5e-9d1a-4a5256495301');

  final _connected = StreamController<bool>.broadcast();
  final _audioIn = StreamController<Uint8List>.broadcast();
  final _messages = StreamController<Map<String, dynamic>>.broadcast();

  BluetoothDevice? _device;
  BluetoothCharacteristic? _toRobot;
  FrameCodec _codec = FrameCodec(maxPacket: 20);
  StreamSubscription? _scanSub, _notifySub, _connSub;
  bool _started = false;

  @override
  Stream<bool> get connected => _connected.stream;
  @override
  Stream<Uint8List> get audioIn => _audioIn.stream;
  @override
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    await FlutterBluePlus.adapterState.where((s) => s == BluetoothAdapterState.on).first;
    _scan();
  }

  void _scan() {
    _scanSub?.cancel();
    _scanSub = FlutterBluePlus.onScanResults.listen((results) {
      if (results.isEmpty || _device != null) return;
      _device = results.first.device;
      FlutterBluePlus.stopScan();
      _connect(_device!);
    });
    FlutterBluePlus.startScan(withServices: [serviceUuid]);
  }

  Future<void> _connect(BluetoothDevice device) async {
    try {
      await device.connect(license: License.nonprofit, mtu: null);
      _connSub = device.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected) _onLost();
      });
      final services = await device.discoverServices();
      final service = services.firstWhere((s) => s.uuid == serviceUuid);
      final fromRobot = service.characteristics.firstWhere((c) => c.uuid == robotToPhoneUuid);
      _toRobot = service.characteristics.firstWhere((c) => c.uuid == phoneToRobotUuid);
      // ATT carries MTU - 3 bytes per packet; stay one under to be safe.
      _codec = FrameCodec(maxPacket: (device.mtuNow - 4).clamp(20, 508));
      _notifySub = fromRobot.onValueReceived.listen(_onPacket);
      await fromRobot.setNotifyValue(true);
      _connected.add(true);
    } catch (e) {
      debugPrint('robot link: connect failed: $e');
      _onLost();
    }
  }

  void _onLost() {
    final wasReady = _toRobot != null;
    _notifySub?.cancel();
    _connSub?.cancel();
    _notifySub = _connSub = null;
    _toRobot = null;
    _device = null;
    _codec.reset();
    if (wasReady) _connected.add(false);
    Future.delayed(const Duration(seconds: 1), _scan);
  }

  void _onPacket(List<int> data) {
    final frame = _codec.addPacket(data is Uint8List ? data : Uint8List.fromList(data));
    if (frame == null) return;
    switch (frame.type) {
      case FrameType.audio:
        _audioIn.add(frame.payload);
      case FrameType.json:
        final message = decodeMessage(frame.payload);
        if (message != null) {
          _messages.add(message);
        } else {
          debugPrint('robot link: unreadable message dropped');
        }
      case FrameType.ping:
        break;
    }
  }

  /// Writes go out one after another, in the order they were asked for, so
  /// that the pieces of a long message are never mixed with voice frames.
  Future<void> _writes = Future.value();

  Future<void> _write(Uint8List packet) {
    return _writes = _writes.then((_) async {
      final c = _toRobot;
      if (c == null) return;
      try {
        await c.write(packet, withoutResponse: true);
      } catch (e) {
        debugPrint('robot link: write failed: ');
      }
    });
  }

  @override
  Future<void> sendJson(Map<String, dynamic> message) async {
    final data = Uint8List.fromList(utf8.encode(jsonEncode(message)));
    // All pieces are queued before anything else can be.
    Future<void> last = Future.value();
    for (final packet in _codec.encode(FrameType.json, data)) {
      last = _write(packet);
    }
    await last;
  }

  @override
  Future<void> sendAudio(Uint8List opusFrame) async {
    if (opusFrame.length > _codec.maxPacket - 1) return; // never fragmented; drop
    await _write(_codec.encode(FrameType.audio, opusFrame)[0]);
  }
}
