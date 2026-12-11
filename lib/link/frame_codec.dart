import 'dart:convert';
import 'dart:typed_data';

/// Decodes the payload of a JSON frame. Returns null for anything that is not
/// a JSON object; a bad message from the robot must never throw.
Map<String, dynamic>? decodeMessage(Uint8List payload) {
  try {
    final decoded = jsonDecode(utf8.decode(payload));
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

/// Packet framing for the Bluetooth LE voice link. Mirrors the robot's
/// `main/protocols/ble_framing.h`.
///
/// Every packet starts with one header byte: bits 0..1 are the type
/// (0 Opus frame, 1 JSON, 2 ping), bit 7 means more fragments follow.
/// Only JSON is ever fragmented.
enum FrameType { audio, json, ping }

class Frame {
  const Frame(this.type, this.payload);
  final FrameType type;
  final Uint8List payload;
}

class FrameCodec {
  FrameCodec({required this.maxPacket}) : assert(maxPacket >= 2);

  static const int maxJsonBytes = 16 * 1024;
  static const int _typeMask = 0x03;
  static const int _moreFlag = 0x80;

  /// Largest packet the link carries, header byte included.
  final int maxPacket;

  final BytesBuilder _json = BytesBuilder(copy: false);
  bool _dropping = false;

  /// Splits one message into packets. Throws [ArgumentError] when a
  /// non-JSON payload does not fit a single packet.
  List<Uint8List> encode(FrameType type, Uint8List payload) {
    final maxChunk = maxPacket - 1;
    if (type != FrameType.json && payload.length > maxChunk) {
      throw ArgumentError('${type.name} payload of ${payload.length} bytes does not fit one packet');
    }
    final packets = <Uint8List>[];
    var offset = 0;
    do {
      final n = (payload.length - offset) < maxChunk ? payload.length - offset : maxChunk;
      final more = offset + n < payload.length;
      final packet = Uint8List(n + 1);
      packet[0] = type.index | (more ? _moreFlag : 0);
      packet.setRange(1, n + 1, payload, offset);
      packets.add(packet);
      offset += n;
    } while (offset < payload.length);
    return packets;
  }

  /// Feeds one received packet. Returns a frame when a message is complete.
  Frame? addPacket(Uint8List packet) {
    if (packet.isEmpty) return null;
    final type = packet[0] & _typeMask;
    final more = packet[0] & _moreFlag != 0;
    final payload = Uint8List.sublistView(packet, 1);
    if (type == FrameType.audio.index) return Frame(FrameType.audio, Uint8List.fromList(payload));
    if (type == FrameType.ping.index) return Frame(FrameType.ping, Uint8List(0));
    if (type != FrameType.json.index) return null;

    if (!_dropping) {
      if (_json.length + payload.length > maxJsonBytes) {
        _dropping = true;
        _json.clear();
      } else {
        _json.add(Uint8List.fromList(payload));
      }
    }
    if (more) return null;
    if (_dropping) {
      _dropping = false;
      return null;
    }
    return Frame(FrameType.json, _json.takeBytes());
  }

  void reset() {
    _json.clear();
    _dropping = false;
  }
}
