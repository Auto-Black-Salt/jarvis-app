import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/app/chat_log.dart';
import 'package:jarvis/app/chat_log_view.dart';
import 'package:jarvis/conversation/conversation.dart';

void main() {
  test('sentences of one answer become one bubble', () {
    final log = ChatLog();
    log.add(const Spoken(byJarvis: false, text: 'what time is it'));
    log.add(const Spoken(byJarvis: true, text: 'It is noon now.'));
    log.add(const Spoken(byJarvis: true, text: 'Have a nice day.'));

    expect(log.value.map((e) => '${e.byJarvis ? 'J' : 'Y'}:${e.text}'),
        ['Y:what time is it', 'J:It is noon now. Have a nice day.']);
  });

  test('a new question starts a new bubble for the next answer', () {
    final log = ChatLog();
    log.add(const Spoken(byJarvis: false, text: 'one'));
    log.add(const Spoken(byJarvis: true, text: 'First answer here.'));
    log.add(const Spoken(byJarvis: false, text: 'two'));
    log.add(const Spoken(byJarvis: true, text: 'Second answer here.'));

    expect(log.value.map((e) => e.text),
        ['one', 'First answer here.', 'two', 'Second answer here.']);
  });

  test('listeners hear about every addition, also a grown bubble', () {
    final log = ChatLog();
    var changes = 0;
    log.addListener(() => changes++);
    log.add(const Spoken(byJarvis: true, text: 'A.'));
    log.add(const Spoken(byJarvis: true, text: 'B.'));
    expect(changes, 2);
  });

  test('keeps only the newest entries', () {
    final log = ChatLog(keep: 3);
    for (var i = 0; i < 5; i++) {
      log.add(Spoken(byJarvis: false, text: 'q$i'));
    }
    expect(log.value.map((e) => e.text), ['q2', 'q3', 'q4']);
  });

  test('clear empties the chat; restore brings entries back', () {
    final log = ChatLog();
    log.add(const Spoken(byJarvis: false, text: 'one'));
    log.clear();
    expect(log.value, isEmpty);
    log.restore(const [ChatEntry(byJarvis: true, text: 'Hello again.')]);
    expect(log.value.single.text, 'Hello again.');
  });

  testWidgets('the view shows both sides of the chat', (tester) async {
    final log = ChatLog();
    log.add(const Spoken(byJarvis: false, text: 'what time is it'));
    log.add(const Spoken(byJarvis: true, text: 'It is noon now.'));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ChatLogView(log: log))));

    expect(find.text('what time is it'), findsOneWidget);
    expect(find.text('It is noon now.'), findsOneWidget);

    log.add(const Spoken(byJarvis: false, text: 'and tomorrow'));
    await tester.pumpAndSettle();
    expect(find.text('and tomorrow'), findsOneWidget);
  });
}
