import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../brain/language.dart';
import '../link/pairing.dart';

/// Where the brain's language model lives.
class BrainSettings {
  const BrainSettings({required this.baseUrl, required this.model, this.apiKey});

  static final Uri defaultBaseUrl = Uri.parse('http://192.168.0.26:1234');
  static const String defaultModel = 'openai/gpt-oss-20b';

  final Uri baseUrl;
  final String model;

  /// Null when the server needs none.
  final String? apiKey;

  /// Reads an address as a person types it. Null if it is not one.
  static Uri? parseAddress(String typed) {
    var text = typed.trim();
    if (text.isEmpty || text.contains(' ')) return null;
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    return uri;
  }
}

/// How Jarvis hears and speaks.
class SpeechSettings {
  const SpeechSettings({this.language = Language.english, this.allowServerRecognition = false});
  final Language language;

  /// Whether speech may be sent to Apple to be recognised, for a language
  /// the phone cannot recognise by itself. Off unless the person agreed.
  final bool allowServerRecognition;
}

/// Keeps the settings between launches. The address and the model name are
/// ordinary preferences; the key is a secret and lives only in the Keychain.
class SettingsStore {
  static const _address = 'brain.address';
  static const _model = 'brain.model';
  static const _key = 'brain.api_key';

  static const _keychain = FlutterSecureStorage(
    // Readable while the phone is locked (after the first unlock since it was
    // switched on), because Jarvis answers with the phone in a pocket. Never
    // copied to another device or into a backup.
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  static const _pairing = 'robot.pairing';

  /// The robot this phone belongs to; null before a code was scanned. The
  /// key in it is a secret, so it lives in the Keychain like the API key.
  Future<RobotPairing?> loadPairing() async {
    try {
      return RobotPairing.fromStored(await _keychain.read(key: _pairing));
    } catch (_) {
      return null;
    }
  }

  Future<void> savePairing(RobotPairing pairing) =>
      _keychain.write(key: _pairing, value: pairing.toStored());

  static const _language = 'speech.language';
  static const _allowServer = 'speech.allow_server';

  Future<SpeechSettings> loadSpeech() async {
    final prefs = await SharedPreferences.getInstance();
    return SpeechSettings(
      language: Language.fromCode(prefs.getString(_language)),
      allowServerRecognition: prefs.getBool(_allowServer) ?? false,
    );
  }

  Future<void> saveSpeech(SpeechSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_language, settings.language.code);
    await prefs.setBool(_allowServer, settings.allowServerRecognition);
  }

  Future<BrainSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final model = prefs.getString(_model)?.trim() ?? '';
    String? key;
    try {
      key = await _keychain.read(key: _key);
    } catch (_) {
      key = null; // an unreadable Keychain entry is the same as none
    }
    return BrainSettings(
      baseUrl: BrainSettings.parseAddress(prefs.getString(_address) ?? '') ??
          BrainSettings.defaultBaseUrl,
      model: model.isEmpty ? BrainSettings.defaultModel : model,
      apiKey: key == null || key.isEmpty ? null : key,
    );
  }

  Future<void> save(BrainSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_address, settings.baseUrl.toString());
    await prefs.setString(_model, settings.model);
    final key = settings.apiKey?.trim() ?? '';
    if (key.isEmpty) {
      await _keychain.delete(key: _key);
    } else {
      await _keychain.write(key: _key, value: key);
    }
  }
}
