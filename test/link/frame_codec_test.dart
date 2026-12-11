import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/link/frame_codec.dart';

Uint8List bytes(int n) => Uint8List.fromList(List.generate(n, (i) => (i * 7 + 3) & 0xff));

void main() {
  test('a JSON object payload decodes to a map', () {
    expect(decodeMessage(Uint8List.fromList('{"type":"hello"}'.codeUnits)), {'type': 'hello'});
  });

  test('an unreadable payload yields no message and no exception', () {
    expect(decodeMessage(Uint8List.fromList('{"type":'.codeUnits)), isNull);
    expect(decodeMessage(Uint8List.fromList([0xff, 0xfe, 0x00])), isNull);
    expect(decodeMessage(Uint8List.fromList('[1,2]'.codeUnits)), isNull);
  });

  test('audio that fits is one packet with header 0x00', () {
    final packets = FrameCodec(maxPacket: 509).encode(FrameType.audio, bytes(150));
    expect(packets, hasLength(1));
    expect(packets[0][0], 0x00);
    expect(packets[0], hasLength(151));
  });

  test('audio that does not fit is refused', () {
    expect(() => FrameCodec(maxPacket: 509).encode(FrameType.audio, bytes(600)), throwsArgumentError);
  });

  test('JSON is fragmented with headers 0x81 0x81 0x01 and reassembled', () {
    final codec = FrameCodec(maxPacket: 509);
    final data = bytes(1200);
    final packets = codec.encode(FrameType.json, data);
    expect(packets.map((p) => p[0]).toList(), [0x81, 0x81, 0x01]);
    expect(packets.every((p) => p.length <= 509), isTrue);
    expect(codec.addPacket(packets[0]), isNull);
    expect(codec.addPacket(packets[1]), isNull);
    final frame = codec.addPacket(packets[2])!;
    expect(frame.type, FrameType.json);
    expect(frame.payload, data);
  });

  test('ping is the single byte 0x02', () {
    final codec = FrameCodec(maxPacket: 509);
    final packets = codec.encode(FrameType.ping, Uint8List(0));
    expect(packets, [
      Uint8List.fromList([0x02])
    ]);
    final frame = codec.addPacket(packets[0])!;
    expect(frame.type, FrameType.ping);
    expect(frame.payload, isEmpty);
  });

  test('an audio packet comes back whole', () {
    final codec = FrameCodec(maxPacket: 509);
    final data = bytes(150);
    final frame = codec.addPacket(codec.encode(FrameType.audio, data)[0])!;
    expect(frame.type, FrameType.audio);
    expect(frame.payload, data);
  });

  test('oversized JSON is dropped and the codec recovers', () {
    final codec = FrameCodec(maxPacket: 509);
    final packets = codec.encode(FrameType.json, bytes(FrameCodec.maxJsonBytes + 100));
    expect(packets.map(codec.addPacket).whereType<Frame>(), isEmpty);
    final small = bytes(40);
    expect(codec.addPacket(codec.encode(FrameType.json, small)[0])!.payload, small);
  });

  test('empty packets and unknown types are ignored', () {
    final codec = FrameCodec(maxPacket: 509);
    expect(codec.addPacket(Uint8List(0)), isNull);
    expect(codec.addPacket(Uint8List.fromList([0x03, 1, 2, 3])), isNull);
  });

  test('reset forgets pending fragments', () {
    final codec = FrameCodec(maxPacket: 509);
    codec.addPacket(codec.encode(FrameType.json, bytes(1200))[0]);
    codec.reset();
    final small = bytes(10);
    expect(codec.addPacket(codec.encode(FrameType.json, small)[0])!.payload, small);
  });
}
