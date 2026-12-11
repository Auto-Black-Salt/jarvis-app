import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'frame_codec.dart';
import 'pairing.dart';
import 'robot_link.dart';

/// Where the link to the robot stands.
enum LinkStatus {
  /// No robot's code has been scanned yet.
  unpaired,

  /// Looking for the paired robot, or connecting to it.
  searching,

  /// Connected, and both sides have proved that they know the key.
  connected,

  /// The robot was found but does not know this phone: its code has to be
  /// scanned again.
  refused,
}

/// [RobotLink] over Bluetooth LE. Looks for the one robot this phone is
/// paired with, connects, proves who is who, and keeps reconnecting for as
/// long as the app lives.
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

  final ValueNotifier<LinkStatus> status = ValueNotifier(LinkStatus.unpaired);
  RobotPairing? _pairing;
  PairingHandshake? _handshake;
  bool _accepted = false;
  Timer? _proofTimer;

  /// How long the robot may take to prove itself after connecting.
  static const Duration _proofTimeout = Duration(seconds: 10);

  /// Sets (or replaces) the robot this phone belongs to and connects to it.
  Future<void> setPairing(RobotPairing? pairing) async {
    _pairing = pairing;
    status.value = pairing == null ? LinkStatus.unpaired : LinkStatus.searching;
    final device = _device;
    if (device != null) {
      await device.disconnect().catchError((Object _) {}); // _onLost scans again
    } else if (_started) {
      _scan();
    }
  }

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
    final pairing = _pairing;
    if (pairing == null) {
      FlutterBluePlus.stopScan();
      status.value = LinkStatus.unpaired;
      return;
    }
    if (status.value != LinkStatus.refused) status.value = LinkStatus.searching;
    _scanSub = FlutterBluePlus.onScanResults.listen((results) {
      if (_device != null) return;
      // Only our own robot: other Jarvis robots nearby are left alone.
      final ours = results.where((r) =>
          r.advertisementData.advName == pairing.robotName ||
          r.device.platformName == pairing.robotName);
      if (ours.isEmpty) return;
      _device = ours.first.device;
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
      _accepted = false;
      _handshake = PairingHandshake(_pairing!);
      await fromRobot.setNotifyValue(true);
      // The robot now asks us to prove who we are; see _onPairMessage.
      _proofTimer?.cancel();
      _proofTimer = Timer(_proofTimeout, () {
        if (!_accepted) {
          debugPrint('robot link: the robot did not finish pairing in time');
          device.disconnect().catchError((Object _) {});
        }
      });
    } catch (e) {
      debugPrint('robot link: connect failed: $e');
      _onLost();
    }
  }

  void _onLost() {
    final wasReady = _accepted;
    _accepted = false;
    _handshake = null;
    _proofTimer?.cancel();
    _notifySub?.cancel();
    _connSub?.cancel();
    _notifySub = _connSub = null;
    _toRobot = null;
    _device = null;
    _codec.reset();
    if (wasReady) _connected.add(false);
    if (status.value == LinkStatus.connected) status.value = LinkStatus.searching;
    // A robot that refused us will refuse again: wait for a new code instead.
    if (status.value != LinkStatus.refused) {
      Future.delayed(const Duration(seconds: 1), _scan);
    }
  }

  void _onPacket(List<int> data) {
    final frame = _codec.addPacket(data is Uint8List ? data : Uint8List.fromList(data));
    if (frame == null) return;
    switch (frame.type) {
      case FrameType.audio:
        if (_accepted) _audioIn.add(frame.payload);
      case FrameType.json:
        final message = decodeMessage(frame.payload);
        if (message != null && message['type'] == 'pair') {
          _onPairMessage(message);
        } else if (message != null) {
          // Nothing is taken from a robot that has not proved itself.
          if (_accepted) _messages.add(message);
        } else {
          debugPrint('robot link: unreadable message dropped');
        }
      case FrameType.ping:
        break;
    }
  }

  void _onPairMessage(Map<String, dynamic> message) {
    final handshake = _handshake;
    if (handshake == null || _accepted) return;
    if (message.containsKey('nonce')) {
      final answer = handshake.answer(message);
      if (answer != null) sendJson(answer);
      return;
    }
    switch (handshake.verdict(message)) {
      case PairResult.accepted:
        _accepted = true;
        _proofTimer?.cancel();
        status.value = LinkStatus.connected;
        _connected.add(true);
      case PairResult.refused:
      case PairResult.impostor:
        debugPrint('robot link: pairing failed');
        status.value = LinkStatus.refused;
        _device?.disconnect().catchError((Object _) {});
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
