import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Which robot this phone belongs to: the robot's short name and the secret
/// key both of them know. It comes from the QR code on the robot's screen.
class RobotPairing {
  const RobotPairing({required this.id, required this.key});

  /// The robot's short name, for example "AB12CD".
  final String id;

  /// The shared key, as hex. A secret: it is kept in the Keychain only.
  final String key;

  /// The name the robot shows to Bluetooth.
  String get robotName => 'Jarvis $id';

  String toStored() => jsonEncode({'id': id, 'key': key});

  static RobotPairing? fromStored(String? stored) {
    if (stored == null) return null;
    try {
      final data = jsonDecode(stored) as Map<String, dynamic>;
      return _checked(data['id'] as String?, data['key'] as String?);
    } catch (_) {
      return null;
    }
  }
}

final _idShape = RegExp(r'^[0-9A-Fa-f]{6}$');
final _keyShape = RegExp(r'^[0-9a-fA-F]{32}$');
final _nonceShape = RegExp(r'^[0-9a-fA-F]{16,64}$');

RobotPairing? _checked(String? id, String? key) {
  if (id == null || key == null) return null;
  if (!_idShape.hasMatch(id) || !_keyShape.hasMatch(key)) return null;
  return RobotPairing(id: id.toUpperCase(), key: key.toLowerCase());
}

/// Reads the text of the QR code on the robot. Null when it is not one.
RobotPairing? parsePairingCode(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null || uri.scheme != 'jarvis' || uri.host != 'pair') return null;
  if (uri.queryParameters['v'] != '1') return null;
  return _checked(uri.queryParameters['id'], uri.queryParameters['k']);
}

List<int> _bytes(String hex) => [
  for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
];

/// What [role] ('phone' or 'robot') answers to the other side's random
/// number: HMAC-SHA-256 of "role:number" with the shared key.
String proof(String role, String keyHex, String nonce) =>
    Hmac(sha256, _bytes(keyHex)).convert(utf8.encode('$role:$nonce')).toString();

bool _sameText(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

enum PairResult {
  /// Both sides know the key.
  accepted,

  /// The robot does not know this phone (it was paired anew).
  refused,

  /// The other side claims to be our robot but cannot prove it.
  impostor,
}

/// The phone's part of proving who is who, each time it connects:
///
///     robot: {type: pair, id, nonce: N1}
///     phone: {type: pair, auth: proof('phone', N1), nonce: N2}
///     robot: {type: pair, ok: true, auth: proof('robot', N2)}   or   {ok: false}
class PairingHandshake {
  PairingHandshake(this.pairing, {String Function()? newNonce}) : _newNonce = newNonce ?? _random;

  final RobotPairing pairing;
  final String Function() _newNonce;
  String? _ourNonce;

  static String _random() {
    final r = Random.secure();
    return [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  /// Our answer to the robot's question; null when it is not a question
  /// from our robot.
  Map<String, dynamic>? answer(Map<String, dynamic> message) {
    final id = message['id'], nonce = message['nonce'];
    if (id is! String || id.toUpperCase() != pairing.id) return null;
    if (nonce is! String || !_nonceShape.hasMatch(nonce)) return null;
    final ours = _ourNonce = _newNonce();
    return {'type': 'pair', 'auth': proof('phone', pairing.key, nonce), 'nonce': ours};
  }

  /// What the robot's reply to our answer means.
  PairResult verdict(Map<String, dynamic> message) {
    if (message['ok'] != true) return PairResult.refused;
    final ours = _ourNonce;
    final auth = message['auth'];
    _ourNonce = null; // one reply per number
    if (ours == null || auth is! String) return PairResult.impostor;
    return _sameText(auth, proof('robot', pairing.key, ours))
        ? PairResult.accepted
        : PairResult.impostor;
  }
}
