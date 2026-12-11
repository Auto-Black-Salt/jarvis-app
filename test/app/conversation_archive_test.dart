import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/app/chat_log.dart';
import 'package:jarvis/app/conversation_archive.dart';
import 'package:jarvis/brain/chat_model.dart';

void main() {
  late Directory dir;
  late ConversationArchive archive;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('jarvis_archive');
    archive = ConversationArchive(() async => dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  const chat = [
    ChatEntry(byJarvis: false, text: 'what is the capital of France'),
    ChatEntry(byJarvis: true, text: 'It is Paris.'),
  ];
  const history = [
    ChatMessage(role: 'user', content: 'what is the capital of France'),
    ChatMessage(role: 'assistant', content: '[happy] It is Paris.'),
  ];

  test('a put-away conversation can be read again, whole', () async {
    await archive.add(history, chat, endedAt: DateTime(2026, 12, 11, 14, 30));

    final past = await archive.list();
    expect(past, hasLength(1));
    expect(past.single.endedAt, DateTime(2026, 12, 11, 14, 30));
    expect(past.single.title, 'what is the capital of France');
    expect(past.single.chat.map((e) => e.text), ['what is the capital of France', 'It is Paris.']);
    expect(past.single.history.map((m) => m.content), [
      'what is the capital of France',
      '[happy] It is Paris.',
    ]);
  });

  test('the newest conversation is listed first, and none replaces another', () async {
    await archive.add(history, chat, endedAt: DateTime(2026, 12, 10, 9));
    await archive.add(history, const [
      ChatEntry(byJarvis: false, text: 'second'),
    ], endedAt: DateTime(2026, 12, 11, 9));
    // Two conversations ended in the same second are both kept.
    await archive.add(history, const [
      ChatEntry(byJarvis: false, text: 'third'),
    ], endedAt: DateTime(2026, 12, 11, 9));

    final past = await archive.list();
    expect(past, hasLength(3));
    expect(past.last.title, 'what is the capital of France');
    expect(past.take(2).map((p) => p.title).toSet(), {'second', 'third'});
  });

  test('an empty chat is not put away', () async {
    await archive.add(const [], const [], endedAt: DateTime(2026, 12, 11));
    expect(await archive.list(), isEmpty);
  });

  test('a damaged file is skipped, the others are still listed', () async {
    await archive.add(history, chat, endedAt: DateTime(2026, 12, 11));
    File('${dir.path}/conversations/broken.json').writeAsStringSync('not json');
    expect(await archive.list(), hasLength(1));
  });

  test('a title is cut to a readable length', () async {
    await archive.add(history, [
      ChatEntry(byJarvis: false, text: 'word ' * 60),
    ], endedAt: DateTime(2026, 12, 11));
    expect((await archive.list()).single.title.length, lessThanOrEqualTo(60));
  });
}
