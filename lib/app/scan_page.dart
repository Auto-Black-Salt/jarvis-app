import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../link/pairing.dart';
import 'home_page.dart' show jarvisDark, jarvisGlow;

/// Scans the code on the robot's screen. Pops with the [RobotPairing] it
/// read, or with nothing when the person goes back.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  bool _done = false;
  String _note = 'Point the camera at the code on the robot.';

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final code in capture.barcodes) {
      final text = code.rawValue;
      if (text == null) continue;
      final pairing = parsePairingCode(text);
      if (pairing != null) {
        _done = true;
        Navigator.of(context).pop(pairing);
        return;
      }
      setState(() => _note = 'That is not a Jarvis code.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: jarvisDark,
    appBar: AppBar(
      backgroundColor: jarvisDark,
      foregroundColor: Colors.white,
      title: const Text('Scan the robot'),
    ),
    body: Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: MobileScanner(
                onDetect: _onDetect,
                errorBuilder: (context, error) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'The camera cannot be used (${error.errorCode.name}). '
                      'Allow the camera for Jarvis in iOS Settings.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
          child: Column(
            children: [
              Text(
                _note,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
              const SizedBox(height: 8),
              const Text(
                'A new robot shows its code by itself. Otherwise, on the robot: '
                'swipe left, then "Pair a phone".',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 14),
              ),
              const SizedBox(height: 4),
              const Icon(Icons.qr_code_scanner, color: jarvisGlow),
            ],
          ),
        ),
      ],
    ),
  );
}
