/// The language Jarvis hears, thinks and speaks in.
enum Language {
  english(
    code: 'en',
    locale: 'en-US',
    name: 'English',
    apology: "Sorry, I can't reach my brain right now.",
  ),
  hungarian(
    code: 'hu',
    locale: 'hu-HU',
    name: 'Hungarian',
    apology: 'Bocsánat, most nem érem el az agyamat.',
  );

  const Language({
    required this.code,
    required this.locale,
    required this.name,
    required this.apology,
  });

  /// What is kept in the settings.
  final String code;

  /// What the phone's speech recognition and voices call it.
  final String locale;

  /// Its English name, as used in the instructions to the model.
  final String name;

  /// Said when the brain gives no answer.
  final String apology;

  static Language fromCode(String? code) =>
      values.firstWhere((l) => l.code == code, orElse: () => english);
}
