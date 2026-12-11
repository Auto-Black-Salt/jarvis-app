import 'dart:async';

import 'package:flutter/material.dart';

import 'home_page.dart' show jarvisDark, jarvisGlow, scanRobot;
import 'jarvis_controller.dart';
import '../brain/language.dart';
import '../speech/speech.dart';
import 'settings_store.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});
  final JarvisController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final _address = TextEditingController(text: widget.controller.settings.baseUrl.toString());
  late final _model = TextEditingController(text: widget.controller.settings.model);
  late final _key = TextEditingController(text: widget.controller.settings.apiKey ?? '');
  String? _addressError;
  String? _saved;
  String? _languageNote;
  double? _volume;
  Timer? _volumeDebounce;

  @override
  void initState() {
    super.initState();
    widget.controller.readVolume().then((v) {
      if (mounted && v != null) setState(() => _volume = v.toDouble());
    });
  }

  @override
  void dispose() {
    _volumeDebounce?.cancel();
    _address.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final address = BrainSettings.parseAddress(_address.text);
    if (address == null) {
      setState(() => _addressError = 'This is not an address, for example http://192.168.0.26:1234');
      return;
    }
    final model = _model.text.trim();
    try {
      await widget.controller.saveSettings(BrainSettings(
        baseUrl: address,
        model: model.isEmpty ? BrainSettings.defaultModel : model,
        apiKey: _key.text.trim(),
      ));
      if (mounted) {
        setState(() {
          _addressError = null;
          _saved = 'Saved. Jarvis uses it from the next question.';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _saved = 'Could not save: $e');
    }
  }

  Future<void> _chooseLanguage(Language next) async {
    final c = widget.controller;
    if (next == c.language.value) return;
    final LanguageSupport support;
    try {
      support = await c.supportFor(next);
    } catch (e) {
      if (mounted) setState(() => _languageNote = 'Could not ask the phone: $e');
      return;
    }
    if (!mounted) return;
    if (support.recognition == Recognition.none) {
      setState(() => _languageNote = 'This phone cannot recognise ${next.name} speech.');
      return;
    }
    var allowServer = false;
    if (support.recognition == Recognition.server) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: const Color(0xFF0C1320),
          title: Text('Send ${next.name} speech to Apple?',
              style: const TextStyle(color: Colors.white)),
          content: Text(
              'This phone cannot recognise ${next.name} by itself. What you say to Jarvis '
              'would be sent to Apple to be turned into text.',
              style: const TextStyle(color: Colors.white70)),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Allow and switch')),
          ],
        ),
      );
      if (yes != true) return;
      allowServer = true;
    }
    await c.setLanguage(next, allowServer: allowServer);
    if (mounted) setState(() => _languageNote = null);
  }

  static String _supportText(Language language, LanguageSupport? support) {
    if (support == null) return '';
    final hearing = switch (support.recognition) {
      Recognition.onDevice => 'Speech is recognised on this phone; nothing is sent away.',
      Recognition.server => 'Speech is sent to Apple to be recognised.',
      Recognition.none => 'This phone cannot recognise ${language.name} speech.',
    };
    final voice = switch (support.voice) {
      null => 'No ${language.name} voice is installed.',
      VoiceQuality.compact => 'Voice: basic. A better one can be downloaded in iOS Settings.',
      VoiceQuality.enhanced => 'Voice: Enhanced.',
      VoiceQuality.premium => 'Voice: Premium.',
    };
    return '$hearing\n$voice';
  }

  void _volumeChanged(double v) {
    setState(() => _volume = v);
    _volumeDebounce?.cancel();
    _volumeDebounce = Timer(const Duration(milliseconds: 250), () {
      widget.controller.setVolume(v.round());
    });
  }

  InputDecoration _field(String label, {String? error, String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        errorText: error,
        errorMaxLines: 2,
        labelStyle: const TextStyle(color: Colors.white60),
        hintStyle: const TextStyle(color: Colors.white30),
        enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
        focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: jarvisGlow)),
      );

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    const text = TextStyle(color: Colors.white, fontSize: 16);
    return Scaffold(
      backgroundColor: jarvisDark,
      appBar: AppBar(
        backgroundColor: jarvisDark,
        foregroundColor: Colors.white,
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
        children: [
          const _Heading('Brain'),
          TextField(
            controller: _address,
            style: text,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: _field('Address', error: _addressError, hint: 'http://192.168.0.26:1234'),
          ),
          TextField(
            controller: _model,
            style: text,
            autocorrect: false,
            decoration: _field('Model', hint: BrainSettings.defaultModel),
          ),
          TextField(
            controller: _key,
            style: text,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: _field('Key (leave empty if the server needs none)'),
          ),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: jarvisGlow, foregroundColor: jarvisDark),
            onPressed: _save,
            child: const Text('Save'),
          ),
          if (_saved != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_saved!, style: const TextStyle(color: Colors.white60)),
            ),
          const _Heading('Robot'),
          ValueListenableBuilder(
            valueListenable: c.pairing,
            builder: (context, pairing, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pairing == null
                      ? 'No robot is paired with this phone.'
                      : 'Paired with ${pairing.robotName}.',
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.qr_code_scanner, color: jarvisGlow),
                  label: Text(pairing == null ? "Scan the robot's code" : 'Scan a new code',
                      style: const TextStyle(color: jarvisGlow)),
                  onPressed: () => scanRobot(context, c),
                ),
              ],
            ),
          ),
          const _Heading('Language'),
          ListenableBuilder(
            listenable: Listenable.merge([c.language, c.languageSupport]),
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<Language>(
                  style: SegmentedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    selectedForegroundColor: jarvisDark,
                    selectedBackgroundColor: jarvisGlow,
                    side: const BorderSide(color: Colors.white24),
                  ),
                  showSelectedIcon: false,
                  segments: [
                    for (final l in Language.values) ButtonSegment(value: l, label: Text(l.name)),
                  ],
                  selected: {c.language.value},
                  onSelectionChanged: (chosen) => _chooseLanguage(chosen.first),
                ),
                const SizedBox(height: 8),
                Text(
                  _languageNote ?? _supportText(c.language.value, c.languageSupport.value),
                  style: const TextStyle(color: Colors.white54, fontSize: 13, height: 1.35),
                ),
              ],
            ),
          ),
          const _Heading('Robot volume'),
          ValueListenableBuilder(
            valueListenable: c.robotConnected,
            builder: (context, connected, _) => connected
                ? Row(
                    children: [
                      const Icon(Icons.volume_down, color: Colors.white54),
                      Expanded(
                        child: Slider(
                          value: _volume ?? 70,
                          max: 100,
                          divisions: 20,
                          activeColor: jarvisGlow,
                          label: '${(_volume ?? 70).round()}',
                          onChanged: _volumeChanged,
                        ),
                      ),
                      const Icon(Icons.volume_up, color: Colors.white54),
                    ],
                  )
                : const Text('The robot is not connected.',
                    style: TextStyle(color: Colors.white54)),
          ),
          const _Heading('Memory'),
          ValueListenableBuilder(
            valueListenable: c.notes,
            builder: (context, notes, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  notes.isEmpty
                      ? 'Nothing yet. Jarvis writes notes here when a conversation gets long '
                          'or when you start a new one. They are kept on this phone and in your iCloud.'
                      : notes,
                  style: const TextStyle(color: Colors.white70, fontSize: 14, height: 1.35),
                ),
                if (notes.isNotEmpty)
                  TextButton(
                    onPressed: c.eraseNotes,
                    child: const Text('Erase memory', style: TextStyle(color: Color(0xFFFF8A80))),
                  ),
              ],
            ),
          ),
          const _Heading('Speech test'),
          ValueListenableBuilder(
            valueListenable: c.echoTest,
            builder: (context, on, _) => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: jarvisGlow,
              title: const Text('Repeat what I say', style: text),
              subtitle: const Text(
                'Without the brain. Every fourth answer waits 30 seconds.',
                style: TextStyle(color: Colors.white54),
              ),
              value: on,
              onChanged: c.setEchoTest,
            ),
          ),
          const _Heading('Last rounds'),
          ValueListenableBuilder(
            valueListenable: c.rounds.lines,
            builder: (context, lines, _) => Text(
              lines.isEmpty ? 'Nothing yet.' : lines.reversed.take(30).join('\n\n'),
              style: const TextStyle(color: Colors.white60, fontSize: 12, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 28, bottom: 8),
        child: Text(text.toUpperCase(),
            style: const TextStyle(color: jarvisGlow, fontSize: 12, letterSpacing: 2.5)),
      );
}
