import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/catalog.dart';
import 'package:robox_tv/main.dart';

import 'fixture.dart';

const _url = 'https://catalog.invalid/shelves';
const _home = ['正在热播', '热播韩剧', '动漫', '经典港片'];

class _Site extends FixtureSource {
  final String id;
  final Completer<void>? delay;
  _Site(this.id, [this.delay]) : super(categories: true);

  @override
  String get key => id;

  @override
  Future<Json> run(String op, [String arg = '', String flag = '']) async {
    if (op == 'category' && delay != null) await delay!.future;
    return super.run(op, arg, flag);
  }
}

class _Session {
  _Session(this.tester);
  final WidgetTester tester;
  String? saved;
  late TvState state;
  Completer<void>? delayed;
  Library load(String url) =>
      Library([_Site('a', delayed), _Site('b')], 2, url);

  Future<dynamic> mock(MethodCall call) async {
    switch (call.method) {
      case 'read':
        return '{}';
      case 'observeFrames':
        return false;
      case 'readSubscriptions':
        return saved;
      case 'saveSubscriptions':
        saved = call.arguments as String;
        return true;
      default:
        return null;
    }
  }

  Future<void> boot() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(home: Television(loadLibrary: (url) async => load(url))),
    );
    await tester.pump();
    state = tester.state<TvState>(find.byType(Television));
    if (saved == null) {
      await state.acceptLibrary(load(_url));
      await tester.pump();
    }
  }

  Future<void> keys(String sequence) async {
    for (final key in sequence.split(' ')) {
      state.press(key);
    }
    await tester.pump();
  }

  Future<void> manage() async {
    state.go(settingsPage);
    await keys('down down down down ok');
    expect(state.screen, Screen.shelves);
    expect(find.text('片单管理'), findsOneWidget);
    expect(find.text('跟随订阅'), findsOneWidget);
  }

  List<Shelf> rows(int tab) =>
      state.configuredShelves(tab, state.source!.rowsFor(tab));
  List<String> labels(int tab) => rows(tab).map((row) => row.label).toList();
  Map get stored => jsonDecode(saved!) as Map;
}

void _scenario(String name, Future<void> Function(_Session) run) {
  testWidgets(name, (tester) async {
    final t = _Session(tester);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tv, t.mock);
    try {
      await t.boot();
      await run(t);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      messenger.setMockMethodCallHandler(tv, null);
    }
  });
}

void main() {
  test('older or malformed optional rules leave subscriptions intact', () {
    final prefs = SubscriptionPrefs();
    for (final raw in [
      {'vod': _url},
      {
        'vod': _url,
        'shelves': {
          'bad': true,
          'other': {
            'order': [null, 7],
          },
        },
      },
    ]) {
      prefs.read(jsonEncode(raw));
      expect(prefs.primary, _url);
      expect(jsonDecode(prefs.encode()), isNot(contains('shelves')));
    }
  });

  _scenario(
    'remote controls, original order, immediate save, restart and reset',
    (t) async {
      expect(t.rows(1), same(t.state.source!.rowsFor(1)));
      expect(t.stored.containsKey('shelves'), isFalse);
      await t.manage();
      await t.keys('right down ok');
      expect(t.labels(1), ['正在热播', '动漫', '经典港片']);
      expect(find.text('已显示  3 / 4'), findsOneWidget);
      await t.keys('down right ok ok');
      expect(t.labels(1), ['动漫', '正在热播', '经典港片']);
      await t.keys('right ok');
      expect(t.labels(1), ['正在热播', '动漫', '经典港片']);
      await t.keys('left ok back back');
      expect(t.state.screen, Screen.browse);
      expect(t.state.setting, 4);
      expect(t.labels(1), ['动漫', '正在热播', '经典港片']);
      expect(t.rows(1), same(t.rows(1)));
      expect(t.state.source!.rowsFor(1).map((r) => r.label), _home);
      expect(t.stored['shelves'], isNotEmpty);

      await t.boot();
      expect(t.labels(1), ['动漫', '正在热播', '经典港片']);
      expect(t.state.row, 0);
      expect(t.state.current!.id, t.rows(1).first.items.first.id);
      final appended = [
        ...t.state.source!.rowsFor(1),
        (label: '新栏目', items: t.state.items),
      ];
      expect(t.state.configuredShelves(1, appended).map((r) => r.label), [
        '动漫',
        '正在热播',
        '经典港片',
        '新栏目',
      ]);
      await t.manage();
      await t.keys('right up ok');
      expect(t.labels(1), _home);
      expect(t.stored.containsKey('shelves'), isFalse);
      await t.boot();
      expect(t.labels(1), _home);
    },
  );

  _scenario('settings belong to a page and site until the VOD URL changes', (
    t,
  ) async {
    final s = t.state;
    await t.manage();
    await t.keys('down right ok back back');
    expect(t.labels(1), _home);
    expect(t.labels(2), ['热播韩剧', '动漫']);
    expect(t.labels(3), ['全部', '经典港片']);
    await s.changeSource(s.library!.sources.last);
    await t.tester.pump();
    expect(t.labels(2), ['全部', '热播韩剧', '动漫']);
    await t.manage();
    await t.keys('right ok back back');
    expect(t.labels(1), _home.skip(1));
    await s.changeSource(s.library!.sources.first);
    await t.tester.pump();
    expect(t.labels(1), _home);
    expect(t.labels(2), ['热播韩剧', '动漫']);
    expect(t.stored['shelves'], hasLength(2));
    await s.acceptLibrary(Library([], 0, 'https://invalid.invalid/missing'));
    expect(t.stored['shelves'], hasLength(2));
    await s.acceptLibrary(t.load('https://catalog.invalid/new'));
    await t.tester.pump();
    expect(t.labels(2), ['全部', '热播韩剧', '动漫']);
    expect(t.stored.containsKey('shelves'), isFalse);
  });

  _scenario('hidden first result stays empty until another row arrives', (
    t,
  ) async {
    await t.manage();
    await t.keys('right ok');
    t.delayed = Completer<void>();
    await t.boot();
    expect(t.state.shelves.single.items, isEmpty);
    expect(t.state.current, isNull);
    expect(t.state.source!.catalogLoading, isTrue);
    t.delayed!.complete();
    await t.tester.pump();
    expect(t.labels(1), _home.skip(1));
    expect(t.state.current, isNotNull);
    expect(t.state.row, 0);
  });

  _scenario('late sorted rows preserve the focused item and column', (t) async {
    await t.manage();
    await t.keys('right down down right ok ok');
    t.delayed = Completer<void>();
    await t.boot();
    if (t.state.topFocus) await t.keys('down');
    await t.keys('down right');
    expect(t.state.homeRows, isTrue);
    final item = t.state.current;
    expect(t.state.col, 1);
    t.delayed!.complete();
    await t.tester.pump();
    expect(t.labels(1), ['动漫', '正在热播', '热播韩剧', '经典港片']);
    expect(t.state.current, same(item));
    expect(t.state.row, 1);
    expect(t.state.col, 1);
  });

  _scenario('all rows can be hidden and revealed again from management', (
    t,
  ) async {
    await t.manage();
    await t.keys('down down right ok down ok');
    expect(t.rows(3).single.items, isEmpty);
    expect(find.text('已显示  0 / 2'), findsOneWidget);
    await t.keys('back back');
    t.state.go(3, focusNav: true);
    expect(t.state.allShelvesHidden, isTrue);
    await t.keys('down ok');
    expect(t.state.shelfSettings.focus, (3, 0, -1));
    await t.keys('right down ok');
    expect(t.labels(3), ['经典港片']);
    await t.keys('up ok');
    expect(t.labels(3), ['全部', '经典港片']);
    expect(t.stored.containsKey('shelves'), isFalse);
    await t.keys('back back');
    expect(t.state.screen, Screen.browse);
    expect(t.state.page, 3);
    expect(t.state.current, isNotNull);
    expect(t.state.allShelvesHidden, isFalse);
  });

  _scenario('focus skips disabled moves on the first and last row', (t) async {
    await t.manage();
    final ui = t.state.shelfSettings;
    await t.keys('down down right right');
    expect(ui.focus, (3, 0, 2));
    await t.keys('left');
    expect(ui.focus, (3, 0, 0));
    await t.keys('right down');
    expect(ui.focus, (3, 1, 0));
    await t.keys('right right');
    expect(ui.focus, (3, 1, 1));
    await t.keys('ok');
    expect(ui.focus, (3, 0, 0));
    expect(t.labels(3), ['经典港片', '全部']);
    await t.keys('right ok');
    expect(ui.focus, (3, 1, 0));
    expect(t.labels(3), ['全部', '经典港片']);
  });
}
