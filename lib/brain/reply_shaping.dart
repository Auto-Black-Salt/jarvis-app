import 'prompt.dart';

export 'prompt.dart' show emotions, systemPrompt;

/// The robot's firmware knows XiaoZhi's emotion names. Most of ours are the
/// same; these four differ.
const _robotEmotion = {
  'curious': 'thinking',
  'wink': 'winking',
  'love': 'loving',
  'scared': 'shocked',
};

String robotEmotionFor(String emotion) => _robotEmotion[emotion] ?? emotion;

/// Turns the model's streamed reply into things the robot can use: one
/// emotion for the face, and clean sentences for the voice, each handed over
/// as soon as it is complete.
///
/// The model is asked to begin with a tag such as `[happy]`. Whatever it
/// actually sends, the tag, markdown marks and emoji never reach the voice.
class ReplyShaper {
  /// Sentences shorter than this are spoken together with the next one, so
  /// the voice does not stop after "Yes.".
  static const int minSentenceLength = 12;
  static const int _maxTagLength = 24;

  /// The face for this reply. Null until the start of the reply has been
  /// seen; 'neutral' when the tag is missing or unknown.
  String? emotion;

  String _pending = '';
  String _carry = '';

  /// Adds the next piece of the reply. Returns the sentences it completed.
  List<String> add(String delta) {
    _pending += delta;
    if (emotion == null && !_resolveTag(atEnd: false)) return const [];
    return _takeSentences();
  }

  /// Call when the reply is over. Returns whatever is left to say.
  List<String> finish() {
    if (emotion == null) _resolveTag(atEnd: true);
    final out = _takeSentences();
    final rest = _clean(_pending);
    _pending = '';
    final last = [_carry, rest].where((s) => s.isNotEmpty).join(' ');
    _carry = '';
    if (last.isNotEmpty) out.add(last);
    return out;
  }

  /// Decides the emotion from the start of the reply. Returns false while
  /// more text is needed to decide.
  bool _resolveTag({required bool atEnd}) {
    final text = _pending.trimLeft();
    if (text.isEmpty) {
      if (atEnd) emotion = 'neutral';
      return atEnd;
    }
    if (!text.startsWith('[')) {
      emotion = 'neutral';
      return true;
    }
    final close = text.indexOf(']');
    if (close < 0) {
      if (!atEnd && text.length <= _maxTagLength) return false;
      emotion = 'neutral';
      return true;
    }
    // "[words](address)" is a link, not a tag: wait for the next character to tell.
    if (close + 1 >= text.length && !atEnd) return false;
    if (close + 1 < text.length && text[close + 1] == '(') {
      emotion = 'neutral';
      return true;
    }
    final name = text.substring(1, close).trim().toLowerCase();
    emotion = emotions.contains(name) ? name : 'neutral';
    _pending = text.substring(close + 1);
    return true;
  }

  List<String> _takeSentences() {
    final out = <String>[];
    var start = 0;
    for (var i = 0; i < _pending.length - 1; i++) {
      final c = _pending[i];
      if (c != '.' && c != '!' && c != '?') continue;
      if (!_isSpace(_pending[i + 1])) continue;
      if (c == '.' && _isAbbreviation(_pending, start, i)) continue;
      final sentence = _clean(_pending.substring(start, i + 1));
      start = i + 1;
      if (sentence.isEmpty) continue;
      final whole = _carry.isEmpty ? sentence : '$_carry $sentence';
      if (whole.length < minSentenceLength) {
        _carry = whole;
      } else {
        _carry = '';
        out.add(whole);
      }
    }
    _pending = _pending.substring(start);
    return out;
  }

  static bool _isSpace(String c) => c == ' ' || c == '\n' || c == '\t' || c == '\r';

  /// True when the word before the full stop at [dot] is a single letter
  /// ("J. Smith") or only digits ("1. first"), which do not end a sentence.
  static bool _isAbbreviation(String text, int from, int dot) {
    var wordStart = dot;
    while (wordStart > from && !_isSpace(text[wordStart - 1])) {
      wordStart--;
    }
    final word = text.substring(wordStart, dot);
    if (word.isEmpty) return false;
    return RegExp(r'^[A-Za-z]$').hasMatch(word) || RegExp(r'^\d+$').hasMatch(word);
  }

  static final _link = RegExp(r'\[([^\]]+)\]\([^)]*\)');
  static final _listMark = RegExp(r'(^|\n)\s*([-*•]|\d+\.)\s+');
  static final _heading = RegExp(r'(^|\n)\s*#+\s*');
  static final _marks = RegExp(r'[*`]|(?<![A-Za-z0-9])_|_(?![A-Za-z0-9])');
  static final _emoji = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}]',
    unicode: true,
  );
  static final _spaces = RegExp(r'\s+');

  /// Removes everything that should not be read aloud.
  static String _clean(String text) => text
      .replaceAllMapped(_link, (m) => m[1]!)
      .replaceAll(_listMark, ' ')
      .replaceAll(_heading, ' ')
      .replaceAll(_marks, '')
      .replaceAll(_emoji, '')
      .replaceAll(_spaces, ' ')
      .trim();
}
