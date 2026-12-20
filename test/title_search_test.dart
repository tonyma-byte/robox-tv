import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/catalog.dart';
import 'package:robox_tv/main.dart';
import 'package:robox_tv/title_search.dart';
import 'fixture.dart';

void main() {
  Film card(String name, String id) =>
      Film(VodItem(id: id, name: name, pic: ''));
  test(
    'Chinese, Pinyin, initials, full-width text, different editions and ambiguous input',
    () {
      final index = TitleIndex()
        ..add(card('善意的竞争 第二季', '0'))
        ..add(card('善意的竞争', '1'))
        ..add(card('善意的竞争', '2'))
        ..add(card('花样年华', '3'))
        ..add(card('花样年华 外传', '4'));
      expect(index.lookup('善意的竞争').map((f) => f.item.id), ['1', '2', '0']);
      expect(index.lookup('ＳＹＤＪＺ', suggest: true).map((f) => f.item.id), [
        '1',
        '0',
      ]);
      expect(index.resolve('syDjz'), '善意的竞争');
      expect(index.resolve('shanyidejingzheng'), '善意的竞争');
      expect(index.lookup('竞争').length, 3);
      expect(index.resolve('hynh'), '花样年华');
      index.add(card('花样男孩', '5'));
      expect(index.resolve('hynh'), 'hynh');
      expect(index.resolve('2026'), '2026');
      expect(index.lookup('陌生片名'), isEmpty);
    },
  );
  test(
    'remote can page through Hanzi, commit a character and compose the next one',
    () {
      final p = SearchPad('SHAN');
      p.move(0, -1);
      expect(p.y, -1);
      final position = p.candidates.indexOf('善');
      expect(position, greaterThanOrEqualTo(0));
      for (var i = 0; i < position; i++) {
        p.move(1, 0);
      }
      p.commitCharacter();
      expect(p.text, '善');
      p.edit('善YI');
      p.move(0, -1);
      for (var i = 0; i < p.candidates.indexOf('意'); i++) {
        p.move(1, 0);
      }
      p.commitCharacter();
      expect(p.text, '善意');
      p.edit('shi');
      p.move(0, -1);
      for (var i = 0; i < 14; i++) {
        p.move(1, 0);
      }
      expect(p.first, 14);
      expect(p.candidate, 14);
    },
  );
  test('language changes preserve input and control pinyin matching', () {
    final p = SearchPad('');
    p.index.add(card('花样年华', '1'));
    p.edit('HyNh');
    expect(p.query(p.text), '花样年华');
    expect(p.suggestions.single.name, '花样年华');
    p.toggleLanguage();
    expect(p.text, 'HyNh');
    expect(p.query(p.text), 'HyNh');
    expect(p.suggestions, isEmpty);
    p.edit('hua');
    expect(p.candidates, isEmpty);
    p.toggleLanguage();
    expect(p.text, 'hua');
    expect(p.suggestions.single.name, '花样年华');
    p.edit('huaHUA');
    expect(p.syllable, 'hua');
    expect(p.candidates, contains('花'));
    p.commitCharacter();
    expect(p.text, startsWith('hua'));
  });
  test('the field skips absent candidates in both directions', () {
    final p = SearchPad('');
    p.move(0, -1);
    expect(p.y, SearchPad.field);
    p.move(0, 1);
    expect(p.y, 0);
    p.edit('hua');
    p.move(0, -1);
    expect(p.y, SearchPad.hanzi);
    p.move(0, -1);
    expect(p.y, SearchPad.field);
    p.move(0, 1);
    expect(p.y, SearchPad.hanzi);
    p.move(0, 1);
    expect(p.y, 0);
    p.toggleLanguage();
    p.move(0, -1);
    expect(p.y, SearchPad.field);
  });
  test(
    'two-row suggestions keep their column, including partial last rows',
    () {
      final p = SearchPad('');
      for (int i = 0; i < 7; i++) {
        p.index.add(card('片名$i', '$i'));
      }
      p.suggest();
      expect(p.columns, 4);
      for (int i = 0; i < 6; i++) {
        p.move(1, 0);
      }
      expect(p.pick, 0);
      p.move(1, 0);
      p.move(1, 0);
      p.move(1, 0);
      expect(p.pick, 3);
      p.move(0, 1);
      expect(p.pick, 6);
      p.move(0, -1);
      expect(p.pick, 2);
      p.move(-1, 0);
      p.move(-1, 0);
      p.move(-1, 0);
      expect(p.choosing, isFalse);
      expect(p.x, 5);
      p.edit('不匹配');
      expect(p.suggestions, isEmpty);
      p.move(1, 0);
      expect(p.choosing, isFalse);
    },
  );
  test(
    'single and paired matches enter at a valid index from the bottom of the keyboard',
    () {
      final p = SearchPad('')..y = 6;
      for (final word in ['一', '二']) {
        p.index.add(card(word, word));
        p.suggest();
        p.enterGrid();
        expect(p.pick, 0);
        p.move(1, 0);
        expect(p.pick, p.suggestions.length - 1);
        p.move(0, 1);
        expect(p.pick, p.suggestions.length - 1);
        p.edit('');
      }
    },
  );
  Future<TvState> setup(
    WidgetTester w,
    FixtureSource provider, [
    List<String>? dialogs,
  ]) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(tv, (call) async {
          if (call.method == 'search') dialogs?.add(call.arguments as String);
          return switch (call.method) {
            'read' => '{"preview":false,"sound":false}',
            'saveSubscriptions' => true,
            _ => null,
          };
        });
    await w.pumpWidget(const MaterialApp(home: Television()));
    await w.pump();
    final s = w.state<TvState>(find.byType(Television));
    await s.acceptLibrary(provider.library);
    return s;
  }

  testWidgets('field opens the IME, English submits literal text', (w) async {
    final dialogs = <String>[];
    final provider = FixtureSource();
    final s = await setup(w, provider, dialogs);
    void press(String keys) => keys.split(' ').forEach(s.press);
    press('search ok up ok');
    await w.pump();
    expect(dialogs, ['']);
    expect(find.text('中文'), findsOneWidget);
    expect(find.text('测试星盘'), findsWidgets);
    expect(find.text('片名联想'), findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    press('down down down down down down down right right ok');
    expect(s.pad!.chinese, isFalse);
    press('type:c type:s type:x');
    expect(s.pad!.text, 'csx');
    press('ok');
    expect(s.pad!.chinese, isTrue);
    expect(s.pad!.text, 'csx');
    expect(s.pad!.suggestions.single.name, '测试星盘');
    press('ok right ok');
    await w.pump();
    expect(provider.searches, ['csx']);
    await w.pumpWidget(const SizedBox());
  });
  testWidgets(
    'open unique selection directly, back preserves the keyboard and draft',
    (w) async {
      final provider = FixtureSource();
      final s = await setup(w, provider);
      void press(String keys) => keys.split(' ').forEach(s.press);
      press('search ok type:c type:s type:x');
      await w.pump();
      expect(provider.searches, isEmpty);
      expect(s.pad!.suggestions.single.name, '测试星盘');
      press('right right right right right right back');
      expect(s.pad!.text, 'CSX');
      expect(s.pad!.choosing, isFalse);
      press('right ok');
      await w.pump();
      expect(s.screen, Screen.detail);
      expect(s.target!.name, '测试星盘');
      press('back back');
      expect(s.pad!.text, 'CSX');
      press('back');
      expect(s.pad, isNull);
      press('ok down down down down down down right ok');
      expect(s.pad!.text, '');
      press('up up up up up up right ok left left left ok');
      expect(s.pad!.text, 'DA');
      expect(s.pad!.candidates, contains('大'));
      press('up ok');
      expect(s.pad!.text, matches(RegExp('[一-龥]')));
      expect(provider.searches, isEmpty);
      await w.pumpWidget(const SizedBox());
    },
  );
}
