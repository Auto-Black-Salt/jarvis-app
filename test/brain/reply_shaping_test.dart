import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/brain/reply_shaping.dart';

/// Feeds [text] in pieces of [step] characters and returns every sentence.
(String emotion, List<String> sentences) shape(String text, {int step = 1}) {
  final shaper = ReplyShaper();
  final out = <String>[];
  for (var i = 0; i < text.length; i += step) {
    out.addAll(shaper.add(text.substring(i, i + step > text.length ? text.length : i + step)));
  }
  out.addAll(shaper.finish());
  return (shaper.emotion ?? 'neutral', out);
}

void main() {
  test('tag and two sentences, one character at a time', () {
    final (emotion, sentences) = shape('[happy] Paris is the capital. It is in France.');
    expect(emotion, 'happy');
    expect(sentences, ['Paris is the capital.', 'It is in France.']);
  });

  test('sentences come out as soon as they are complete', () {
    final shaper = ReplyShaper();
    expect(shaper.add('[sad] The first sentence is done. And the sec'), ['The first sentence is done.']);
    expect(shaper.emotion, 'sad');
  });

  test('no tag means neutral and the text is intact', () {
    final (emotion, sentences) = shape('Paris is the capital.');
    expect(emotion, 'neutral');
    expect(sentences, ['Paris is the capital.']);
  });

  test('an unknown tag means neutral and is not spoken', () {
    final (emotion, sentences) = shape('[grumpy] No, that is not right.');
    expect(emotion, 'neutral');
    expect(sentences, ['No, that is not right.']);
  });

  test('a tag split across pieces is still found', () {
    final shaper = ReplyShaper();
    expect(shaper.add('[hap'), isEmpty);
    expect(shaper.emotion, isNull);
    shaper.add('py] Hello there, friend.');
    expect(shaper.emotion, 'happy');
    expect(shaper.finish(), ['Hello there, friend.']);
  });

  test('the tag is matched whatever its case', () {
    expect(shape('[Happy] Good to see you.').$1, 'happy');
  });

  test('a number with a decimal point is not split', () {
    final (_, sentences) = shape('Pi is 3.14 roughly speaking. Yes it is.');
    expect(sentences, ['Pi is 3.14 roughly speaking.', 'Yes it is.']);
  });

  test('markdown marks and emoji are removed', () {
    final (_, sentences) = shape('**Bold** and `code` 😀 are done now.', step: 3);
    expect(sentences, ['Bold and code are done now.']);
  });

  test('a link keeps its text only', () {
    final (_, sentences) = shape('See [the docs](http://x.y/z) for more now.');
    expect(sentences, ['See the docs for more now.']);
  });

  test('text without final punctuation comes out of finish', () {
    final shaper = ReplyShaper();
    expect(shaper.add('[neutral] It is noon'), isEmpty);
    expect(shaper.finish(), ['It is noon']);
  });

  test('a reply that is only a tag yields no sentences', () {
    final (emotion, sentences) = shape('[love]');
    expect(emotion, 'love');
    expect(sentences, isEmpty);
  });

  test('a very short sentence is merged into the next one', () {
    final (_, sentences) = shape('Yes. It is open until nine tonight.');
    expect(sentences, ['Yes. It is open until nine tonight.']);
  });

  test('question and exclamation marks end sentences', () {
    final (_, sentences) = shape('Is that really so? It certainly is! Thank you very much.');
    expect(sentences, ['Is that really so?', 'It certainly is!', 'Thank you very much.']);
  });

  test('line breaks and list marks do not reach the voice', () {
    final (_, sentences) = shape('Here you go:\n- first thing here\n- second thing here.');
    expect(sentences.join(' '), isNot(contains('-')));
    expect(sentences.join(' '), isNot(contains('\n')));
  });

  test('robot names for emotions', () {
    expect(robotEmotionFor('curious'), 'thinking');
    expect(robotEmotionFor('wink'), 'winking');
    expect(robotEmotionFor('love'), 'loving');
    expect(robotEmotionFor('scared'), 'shocked');
    expect(robotEmotionFor('happy'), 'happy');
  });

  test('the prompt names every emotion', () {
    for (final e in emotions) {
      expect(systemPrompt, contains(e));
    }
  });
}
