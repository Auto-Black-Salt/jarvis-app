import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/link/pairing.dart';

const key = '000102030405060708090a0b0c0d0e0f';
const nonce = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
// The same numbers are in the robot's own test (tests/host/pairing_crypto_test.cc).
const phoneProof = 'a4b31dd6437041ff2835424140c2f2ed1c0c91ef9eaea4a30bcea777d0826821';
const robotProof = '1accf19cdd870b128c53003650e72297afe349824345bed3fe0f215da3621bb0';

void main() {
  group('the code on the robot', () {
    test('is read into the robot name and the key', () {
      final p = parsePairingCode('jarvis://pair?v=1&id=AB12CD&k=$key');
      expect(p?.id, 'AB12CD');
      expect(p?.key, key);
      expect(p?.robotName, 'Jarvis AB12CD');
    });

    test('anything else is not a pairing code', () {
      for (final text in [
        '',
        'https://example.test/pair?id=AB12CD&k=$key',
        'jarvis://pair?v=1&id=AB12CD', // no key
        'jarvis://pair?v=1&k=$key', // no name
        'jarvis://pair?v=1&id=AB12CD&k=1234', // key too short
        'jarvis://pair?v=1&id=AB12CD&k=${'z' * 32}', // not hex
        'jarvis://pair?v=1&id=AB 12&k=$key',
        'jarvis://pair?v=2&id=AB12CD&k=$key', // a newer kind of code
      ]) {
        expect(parsePairingCode(text), isNull, reason: text);
      }
    });

    test('survives being written down and read back', () {
      final p = RobotPairing(id: 'AB12CD', key: key);
      final again = RobotPairing.fromStored(p.toStored());
      expect(again?.id, 'AB12CD');
      expect(again?.key, key);
      expect(RobotPairing.fromStored(null), isNull);
      expect(RobotPairing.fromStored('rubbish'), isNull);
    });
  });

  test('the proofs are the ones the robot computes', () {
    expect(proof('phone', key, nonce), phoneProof);
    expect(proof('robot', key, nonce), robotProof);
  });

  group('proving who is who', () {
    PairingHandshake handshake() => PairingHandshake(
      RobotPairing(id: 'AB12CD', key: key),
      newNonce: () => nonce,
    );

    test('the robot\'s question gets our proof and a number of our own', () {
      final answer = handshake().answer({'type': 'pair', 'id': 'AB12CD', 'nonce': nonce});
      expect(answer, {'type': 'pair', 'auth': phoneProof, 'nonce': nonce});
    });

    test('a question from another robot is not answered', () {
      expect(handshake().answer({'type': 'pair', 'id': 'FFFFFF', 'nonce': nonce}), isNull);
      expect(handshake().answer({'type': 'pair', 'id': 'AB12CD'}), isNull);
      expect(handshake().answer({'type': 'pair', 'id': 'AB12CD', 'nonce': 'short'}), isNull);
    });

    test('the robot is accepted when it proves that it knows the key too', () {
      final h = handshake()..answer({'type': 'pair', 'id': 'AB12CD', 'nonce': nonce});
      expect(h.verdict({'type': 'pair', 'ok': true, 'auth': robotProof}), PairResult.accepted);
    });

    test('a robot that says yes without the right proof is an impostor', () {
      final h = handshake()..answer({'type': 'pair', 'id': 'AB12CD', 'nonce': nonce});
      expect(h.verdict({'type': 'pair', 'ok': true, 'auth': phoneProof}), PairResult.impostor);
      expect(h.verdict({'type': 'pair', 'ok': true}), PairResult.impostor);
    });

    test('a yes before any question was answered is an impostor', () {
      expect(
        handshake().verdict({'type': 'pair', 'ok': true, 'auth': robotProof}),
        PairResult.impostor,
      );
    });

    test('the robot saying no means this phone is not its phone', () {
      final h = handshake()..answer({'type': 'pair', 'id': 'AB12CD', 'nonce': nonce});
      expect(h.verdict({'type': 'pair', 'ok': false}), PairResult.refused);
    });

    test('our own numbers are random and differ', () {
      final h = PairingHandshake(RobotPairing(id: 'AB12CD', key: key));
      final a = h.answer({'type': 'pair', 'id': 'AB12CD', 'nonce': nonce})!['nonce'] as String;
      final b = h.answer({'type': 'pair', 'id': 'AB12CD', 'nonce': nonce})!['nonce'] as String;
      expect(a, hasLength(32));
      expect(a, isNot(b));
    });
  });
}
