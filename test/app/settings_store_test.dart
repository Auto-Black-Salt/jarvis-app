import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/app/settings_store.dart';
import 'package:jarvis/brain/language.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();


  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('a new phone speaks English and keeps speech on the phone', () async {
    final s = await SettingsStore().loadSpeech();
    expect(s.language, Language.english);
    expect(s.allowServerRecognition, isFalse);
  });

  test('the chosen language is remembered', () async {
    await SettingsStore()
        .saveSpeech(const SpeechSettings(language: Language.hungarian, allowServerRecognition: true));
    final s = await SettingsStore().loadSpeech();
    expect(s.language, Language.hungarian);
    expect(s.allowServerRecognition, isTrue);
  });

  test('a new phone gets the defaults', () async {
    final s = await SettingsStore().load();
    expect(s.baseUrl, Uri.parse('http://192.168.0.26:1234'));
    expect(s.model, 'openai/gpt-oss-20b');
    expect(s.apiKey, isNull);
  });

  test('what is saved is what is loaded', () async {
    final store = SettingsStore();
    await store.save(BrainSettings(
      baseUrl: Uri.parse('https://api.example.test/v1'),
      model: 'some-model',
      apiKey: 'k-secret-123',
    ));
    final s = await SettingsStore().load();
    expect(s.baseUrl, Uri.parse('https://api.example.test/v1'));
    expect(s.model, 'some-model');
    expect(s.apiKey, 'k-secret-123');
  });

  test('the key is kept in the Keychain and nowhere else', () async {
    await SettingsStore().save(BrainSettings(
      baseUrl: Uri.parse('https://api.example.test'),
      model: 'm',
      apiKey: 'k-secret-123',
    ));
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys()) {
      expect('${prefs.get(key)}', isNot(contains('k-secret-123')));
    }
    expect(await const FlutterSecureStorage().readAll(), containsValue('k-secret-123'));
  });

  test('saving without a key removes the old one', () async {
    final store = SettingsStore();
    await store.save(BrainSettings(baseUrl: Uri.parse('http://a.test'), model: 'm', apiKey: 'old'));
    await store.save(BrainSettings(baseUrl: Uri.parse('http://a.test'), model: 'm', apiKey: ''));
    expect((await store.load()).apiKey, isNull);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  });

  test('an address typed without http gets it, and nonsense is refused', () {
    expect(BrainSettings.parseAddress('192.168.0.26:1234'), Uri.parse('http://192.168.0.26:1234'));
    expect(BrainSettings.parseAddress(' https://api.example.test/v1/ '),
        Uri.parse('https://api.example.test/v1/'));
    expect(BrainSettings.parseAddress(''), isNull);
    expect(BrainSettings.parseAddress('not an address'), isNull);
    expect(BrainSettings.parseAddress('ftp://x.test'), isNull);
  });

  test('a damaged saved address falls back to the default', () async {
    SharedPreferences.setMockInitialValues({'brain.address': '::::', 'brain.model': ''});
    final s = await SettingsStore().load();
    expect(s.baseUrl, Uri.parse('http://192.168.0.26:1234'));
    expect(s.model, 'openai/gpt-oss-20b');
  });
}
