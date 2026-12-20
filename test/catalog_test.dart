import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/catalog.dart';
import 'package:robox_tv/live.dart';
import 'package:robox_tv/qr.dart';
import 'mock_library.dart';

Json card(
  String id,
  String title, {
  String? type,
  String? area,
  String? year,
}) => {
  'vod_id': id,
  'vod_name': title,
  if (type != null) 'type_name': type,
  if (area != null) 'vod_area': area,
  if (year != null) 'vod_year': year,
};

Json detailRow(String id, String title, String flag, String stream) => {
  'list': [
    {...card(id, title), 'vod_play_from': flag, 'vod_play_url': '第1集\$$stream'},
  ],
};

Json site(String name, {String? api, bool searchable = true}) => {
  'key': name,
  'name': name,
  'type': 3,
  'api': api ?? 'csp_${name}Guard',
  'searchable': searchable ? 1 : 0,
};

class FakeSource extends Source {
  final Future<Json> Function(String op, String arg, String flag) request;
  FakeSource(this.request, {int type = 4})
    : super('片源', 'https://test.invalid/', type: type);
  @override
  Future<Json> run(String op, [String arg = '', String flag = '']) =>
      request(op, arg, flag);
}

FakeSource pausableSource(List<String> calls, {Completer<Json>? first}) =>
    FakeSource((op, arg, flag) async {
      if (op == 'home') {
        return {
          'list': [card('home', '首页')],
          'class': [
            {'type_id': 'a', 'type_name': '剧集'},
            {'type_id': 'b', 'type_name': '电影'},
          ],
        };
      }
      calls.add('$arg-$flag');
      if (arg == 'a' && flag == '1' && first != null) return first.future;
      return {
        'pagecount': 2,
        'list': [card('$arg-$flag', '$arg 第$flag页')],
      };
    });

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(tv, null));

  test(
    'recommendations do not suppress classes, regional filters or paging',
    () async {
      final calls = <(String, String, String)>[];
      final s = FakeSource((op, arg, flag) async {
        calls.add((op, arg, flag));
        if (op == 'home')
          return {
            'list': [card('0', '推荐')],
            'class': [
              {'type_id': 1, 'type_name': '电影'},
              {'type_id': 2, 'type_name': '热播韩剧'},
              {'type_id': 3, 'type_name': '动漫'},
              {'type_id': 4, 'type_name': '空分类'},
              {'type_id': 5, 'type_name': '失败分类'},
              {'type_id': 6, 'type_name': '经典港片'},
            ],
            'filters': {
              '1': [
                {
                  'key': 'area',
                  'name': '地区',
                  'value': [
                    {'n': '全部', 'v': ''},
                    {'n': '香港', 'v': '%E9%A6%99%E6%B8%AF'},
                  ],
                },
              ],
            },
          };
        if (op == 'categoryFilter') {
          return {
            'list': [card('7', '回声', year: '1998', area: '香港')],
            'pagecount': 1,
          };
        }
        if (arg == '4') return {'list': []};
        if (arg == '5') throw Issue('分类失败');
        return {
          'pagecount': 2,
          'list': [card('$arg-$flag', '影片-$arg-$flag')],
        };
      });
      final start = await s.home();
      expect(start.single.name, '推荐');
      expect(calls.length, 1);
      var refreshes = 0;
      final loading = s.expandCatalog(() => refreshes++);
      expect(s.catalogLoading, isTrue);
      await loading;
      expect(s.catalogLoading, isFalse);
      expect(refreshes, greaterThan(2));
      expect(s.rowsFor(1).first.items.first.name, '推荐');
      expect(s.rowsFor(1).map((r) => r.label), [
        '正在热播',
        '电影',
        '热播韩剧',
        '动漫',
        '经典港片',
        '香港',
      ]);
      expect(s.rowsFor(1).map((r) => r.label), isNot(contains('空分类')));
      expect(s.rowsFor(2).map((r) => r.label), ['全部', '热播韩剧', '动漫']);
      expect(s.rowsFor(3).map((r) => r.label), ['全部', '电影', '经典港片', '香港']);
      expect(
        s.rowsFor(2).first.items.map((f) => f.name),
        isNot(contains('回声')),
      );
      final wire = calls.singleWhere((c) => c.$1 == 'categoryFilter');
      expect(wire.$2, '1');
      expect(jsonDecode(wire.$3), {
        'filters': {'area': '%E9%A6%99%E6%B8%AF'},
        'page': '1',
      });
      await s.more(2, '动漫');
      await s.more(2, '动漫');
      expect(
        s
            .rowsFor(2)
            .singleWhere((row) => row.label == '动漫')
            .items
            .map((f) => f.item.id),
        ['3-1', '3-2'],
      );
      expect(calls.where((v) => v.$2 == '3').length, 2);
    },
  );

  test('item metadata only fills All and never invents new rails', () async {
    final s = FakeSource(
      (op, arg, flag) async => {
        'list': [
          card('1', '测试影片', type: '动作片', year: '1987', area: '香港'),
          card('2', '测试剧集', type: '电视剧', area: '韩国'),
          card('3', '测试动画', type: '动漫'),
        ],
      },
    );
    await s.home();
    await s.expandCatalog(() {});
    expect(s.rowsFor(1).single.label, '正在热播');
    expect(s.rowsFor(2).single.label, '全部');
    expect(s.rowsFor(2).single.items.map((f) => f.item.id), ['2', '3']);
    expect(s.rowsFor(3).single.label, '全部');
    expect(s.rowsFor(3).single.items.single.item.id, '1');
  });

  test(
    'All, home and the named shelf rotate sites with a shared cursor',
    () async {
      final s = mockLibrary('https://test.invalid/', {
        'sites': [site('A'), site('B')],
      }).preferred;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(tv, (call) async {
        final a = call.arguments;
        if (a['op'] == 'home') {
          return jsonEncode({
            'class': [
              {'type_id': 'tv', 'type_name': '国产剧'},
            ],
          });
        }
        final id = "${a['key']}${a['flag']}";
        calls.add(id);
        if (id == 'A2' && calls.length == 3) return null;
        return jsonEncode({
          'pagecount': 3,
          'list': [
            if (a['flag'] == '1')
              {...card(id, '共同首播'), 'vod_douban_id': '123456'}
            else
              card(id, id),
          ],
        });
      });
      await s.home();
      await s.expandCatalog(() {});
      await s.more(2, '全部');
      await s.more(2, '国产剧');
      await s.more(1, '国产剧');
      for (var i = 0; i < 3; i++) {
        await s.more(2, '全部');
      }
      expect(calls, ['A1', 'B1', 'A2', 'B2', 'A2', 'B3', 'A3']);
      for (final row in [...s.rowsFor(1), ...s.rowsFor(2)]) {
        expect(row.items.map((f) => f.name), ['共同首播', 'B2', 'A2', 'B3', 'A3']);
      }
    },
  );

  test(
    'original child labels and server filters retain stable source order',
    () async {
      final requests = <(String, String)>[];
      final s = FakeSource((op, id, flag) async {
        if (op == 'home')
          return {
            'list': [card('0', '测试推荐', type: '电视剧')],
            'class': [
              {'type_id': 'b', 'type_name': '幕后·手记', 'type_pid': 'parent'},
              {'type_id': 'parent', 'type_name': '电影'},
              {'type_id': 'd', 'type_name': '影展┃放映', 'pid': 'b'},
              {'type_id': 't', 'type_name': '剧集'},
              {'type_id': 'k', 'type_name': '夜场', 'parent_id': 't'},
            ],
            'filters': {
              'parent': [
                {
                  'key': 'custom',
                  'name': '展映',
                  'value': [
                    {'n': '幕后·手记', 'v': 'duplicate'},
                    {'n': '拉美', 'v': '%2Fcine'},
                    {'n': '长镜头', 'v': 'slow'},
                  ],
                },
              ],
              't': [
                {
                  'key': 'custom',
                  'name': '展映',
                  'value': [
                    {'n': '拉美', 'v': 'tv'},
                  ],
                },
              ],
            },
          };
        final choice = op == 'categoryFilter'
            ? jsonDecode(flag)['filters']['custom'] as String
            : '';
        requests.add((id, choice));
        return {
          'list': [card('$id-$choice', '测试$id')],
          'pagecount': choice == 'tv' ? 2 : 1,
        };
      });
      await s.home();
      final updates = <List<String>>[];
      await s.expandCatalog(() {
        updates.add(s.rowsFor(1).map((r) => r.label).toList());
      });
      expect(requests, [
        ('b', ''),
        ('parent', ''),
        ('d', ''),
        ('t', ''),
        ('k', ''),
        ('parent', '%2Fcine'),
        ('parent', 'slow'),
        ('t', 'tv'),
      ]);
      final home = ['正在热播', '幕后·手记', '电影', '影展┃放映', '剧集', '夜场', '拉美', '长镜头'];
      expect(updates.last, home);
      for (final labels in updates) {
        expect(labels, home.take(labels.length));
      }
      expect(s.rowsFor(2).map((r) => r.label), ['全部', '剧集', '夜场', '拉美']);
      expect(s.rowsFor(3).map((r) => r.label), [
        '全部',
        '幕后·手记',
        '电影',
        '影展┃放映',
        '拉美',
        '长镜头',
      ]);
      final before = requests.length;
      await s.more(3, '拉美');
      expect(requests, hasLength(before));
      await s.more(2, '拉美');
      expect(requests, hasLength(before + 1));
      expect(requests.last, ('t', 'tv'));
    },
  );

  test(
    'site categories select real IDs in configured order and retain children',
    () async {
      final s = Source.parse({
        ...site('Custom'),
        'categories': ['剧集', 2, '过期名字', '剧集'],
      });
      final requested = <String>[];
      messenger.setMockMethodCallHandler(tv, (call) async {
        final args = call.arguments;
        if (args['op'] == 'home')
          return jsonEncode({
            'class': [
              {'type_id': 1, 'type_name': '不展示'},
              {'type_id': 2, 'type_name': '电影'},
              {'type_id': 3, 'type_name': '剧集'},
              {'type_id': 4, 'type_name': '新声', 'type_pid': 3},
            ],
          });
        final id = args['arg'] as String;
        requested.add(id);
        return jsonEncode({
          'list': [card(id, '测试$id')],
        });
      });
      await s.home();
      await s.expandCatalog(() {});
      expect(requested, ['3', '4', '2']);
      expect(s.rowsFor(1).map((r) => r.label), ['剧集', '新声', '电影']);
      expect(s.rowsFor(2).map((r) => r.label), ['全部', '剧集', '新声']);
    },
  );

  test(
    'explicit category records supply IDs when the site omits class',
    () async {
      final s = Source.parse({
        ...site('Custom'),
        'categories': [
          '只有名字',
          {'type_id': 'm-17', 'type_name': '短篇电影'},
        ],
      });
      final requests = <String>[];
      messenger.setMockMethodCallHandler(tv, (call) async {
        final args = call.arguments;
        if (args['op'] == 'home')
          return jsonEncode({
            'list': [card('0', '推荐')],
          });
        requests.add(args['arg'] as String);
        return jsonEncode({
          'list': [card('1', '测试作品')],
        });
      });
      await s.home();
      await s.expandCatalog(() {});
      expect(requests, ['m-17']);
      expect(s.rowsFor(3).map((row) => row.label), ['全部', '短篇电影']);
    },
  );

  test(
    'large filter sets stay bounded and resume without re-fetching',
    () async {
      final requests = <String>[];
      final s = FakeSource((op, id, flag) async {
        if (op == 'home')
          return {
            'list': [card('0', '推荐')],
            'class': [
              {'type_id': 'm', 'type_name': '电影'},
            ],
            'filters': {
              'm': {
                'key': 'collection',
                'value': [
                  for (int i = 1; i <= 68; i++) {'n': '单元$i', 'v': '$i'},
                ],
              },
            },
          };
        final value = op == 'category'
            ? id
            : jsonDecode(flag)['filters']['collection'] as String;
        requests.add(value);
        return {
          'list': [card('test$value', '测试$value')],
        };
      });
      await s.home();
      await s.expandCatalog(() {});
      expect(requests, hasLength(64));
      await s.continueCatalog();
      await s.continueCatalog();
      expect(requests, ['m', for (int i = 1; i <= 68; i++) '$i']);
      expect(s.rowsFor(3).last.label, '单元68');
    },
  );

  test(
    'aggregate follows subscription order and exhausts classes before shortcuts',
    () async {
      final s = mockLibrary('https://test.invalid/', {
        'sites': [
          site('First'),
          site('MyDrive'),
          site('Push'),
          site('Alllive'),
          site('Hanquan'),
          site('Bttwoo'),
          site('DouDou', searchable: false),
        ],
      }).preferred;
      final calls = <(String, String)>[];
      messenger.setMockMethodCallHandler(tv, (call) async {
        final a = call.arguments;
        final key = a['key'] as String, op = a['op'] as String;
        calls.add((key, op));
        if (op == 'home')
          return jsonEncode({
            'list': [card('0', '推荐$key')],
            'class': [
              {'type_id': '1', 'type_name': '$key 电影'},
            ],
            if (key == 'First')
              'filters': {
                '1': {
                  'key': 'tag',
                  'value': [
                    {'n': '特别企划', 'v': 'special'},
                  ],
                },
              },
          });
        return jsonEncode({
          'list': [card(op, '片单$key')],
        });
      });
      await s.home();
      await s.expandCatalog(() {});
      expect(calls.where((c) => c.$2 == 'home').map((c) => c.$1), [
        'First',
        'Hanquan',
        'Bttwoo',
        'DouDou',
      ]);
      expect(s.rowsFor(1).map((r) => r.label), [
        '正在热播',
        'First 电影',
        'Hanquan 电影',
        'Bttwoo 电影',
        'DouDou 电影',
        '特别企划',
      ]);
      calls.clear();
      await s.find('测试');
      expect(calls, [
        ('First', 'search'),
        ('Hanquan', 'search'),
        ('Bttwoo', 'search'),
      ]);
    },
  );

  test(
    'pause is idempotent and a rapid re-pause keeps the queue intact',
    () async {
      final calls = <String>[];
      final s = pausableSource(calls);
      await s.home();
      final original = s.rowsFor(1);
      s.setCatalogPaused(true);
      final pending = s.expandCatalog(() {});
      s.setCatalogPaused(true);
      s.setCatalogPaused(false);
      s.setCatalogPaused(true);
      await Future<void>.delayed(Duration.zero);
      expect(calls, isEmpty);
      expect(s.catalogLoading, isTrue);
      expect(s.rowsFor(1), same(original));
      s.setCatalogPaused(false);
      s.setCatalogPaused(false);
      await pending.timeout(const Duration(seconds: 2));
      expect(calls, ['a-1', 'b-1']);
      expect(s.catalogLoading, isFalse);
      expect(s.rowsFor(1), isNot(same(original)));
    },
  );

  test('pause lets in-flight results and explicit more through', () async {
    final calls = <String>[];
    final first = Completer<Json>();
    final s = pausableSource(calls, first: first);
    await s.home();
    final pending = s.expandCatalog(() {});
    expect(calls, ['a-1']);
    s.setCatalogPaused(true);
    first.complete({
      'pagecount': 2,
      'list': [card('a-1', '首条')],
    });
    await Future<void>.delayed(Duration.zero);
    expect(calls, ['a-1']);
    expect(s.rowsFor(2).first.items.single.name, '首条');
    await s.more(2, '剧集').timeout(const Duration(seconds: 2));
    expect(calls, ['a-1', 'a-2']);
    expect(s.rowsFor(2).first.items, hasLength(2));
    s.setCatalogPaused(false);
    await pending;
    expect(calls, ['a-1', 'a-2', 'b-1']);
  });

  test(
    'cancel and reload release a paused worker without stale callbacks',
    () async {
      final calls = <String>[];
      final s = pausableSource(calls);
      var changes = 0;
      await s.home();
      s.setCatalogPaused(true);
      final canceled = s.expandCatalog(() => changes++);
      s.cancelCatalog();
      await canceled.timeout(const Duration(seconds: 2));
      expect(s.catalogLoading, isFalse);
      await s.home();
      s.setCatalogPaused(true);
      final old = s.expandCatalog(() => changes++);
      await s.home();
      await old.timeout(const Duration(seconds: 2));
      expect(changes, 0);
      expect(calls, isEmpty);
      await s.expandCatalog(() {}).timeout(const Duration(seconds: 2));
      expect(calls, ['a-1', 'b-1']);
    },
  );

  test('deferred MacCMS class lookups wait for resume', () async {
    final calls = <String>[];
    final s = FakeSource((op, arg, flag) async {
      calls.add(op);
      if (op == 'classes') {
        return {
          'class': [
            {'type_id': 'movie', 'type_name': '电影'},
          ],
        };
      }
      return {
        'list': [card(op, op)],
      };
    }, type: 1);
    await s.home();
    s.setCatalogPaused(true);
    final pending = s.expandCatalog(() {});
    await Future<void>.delayed(Duration.zero);
    expect(calls, ['home']);
    s.setCatalogPaused(false);
    await pending;
    expect(calls, ['home', 'classes', 'category']);
  });

  test('late category result does not mutate abandoned rows', () async {
    final late = Completer<Json>();
    final s = FakeSource(
      (op, arg, flag) async => op == 'home'
          ? {
              'list': [card('1', '原推荐')],
              'class': [
                {'type_id': 'tv', 'type_name': '国剧'},
              ],
            }
          : late.future,
    );
    await s.home();
    int changes = 0;
    final pending = s.expandCatalog(() => changes++);
    s.cancelCatalog();
    late.complete({
      'list': [card('2', '不应出现')],
    });
    await pending;
    expect(s.catalogItems.single.name, '原推荐');
    expect(changes, 0);
  });

  test(
    'search keeps origin, isolates errors, never auto-queries personal drives',
    () async {
      final sites = [
        site('A'),
        site('B'),
        site('C'),
        site('D', searchable: false),
        site('MyDrive'),
      ];
      final lib = mockLibrary('https://test.invalid/', {'sites': sites});
      final s = lib.preferred;
      expect(s.aggregate, isTrue);
      expect(lib.sources, hasLength(6));
      final calls = <(String, String)>[];
      messenger.setMockMethodCallHandler(tv, (call) async {
        final a = call.arguments;
        final key = a['key'] as String, op = a['op'] as String;
        calls.add((key, op));
        if (key == 'C') throw Issue('当前站失败');
        if (op == 'home' || op == 'search')
          return jsonEncode({
            'list': [card('42', '回声', year: key == 'A' ? '2020' : '2021')],
          });
        if (op == 'detail')
          return jsonEncode(detailRow('42', '回声', '主线', 'episode-$key'));
        if (op == 'play') {
          expect(a['arg'], 'episode-B');
          expect(a['flag'], '主线');
          return jsonEncode({'url': 'https://example.invalid/$key.m3u8'});
        }
        throw StateError('unexpected $op');
      });
      await s.home();
      await s.expandCatalog(() {});
      expect(s.catalogItems.map((v) => v.item.siteName), ['A', 'B']);
      calls.clear();
      final lengths = <int>[];
      final hits = await s.find(
        '回声',
        onBatch: (all) => lengths.add(all.length),
      );
      expect(lengths, [1, 2]);
      expect(calls, [('A', 'search'), ('B', 'search'), ('C', 'search')]);
      expect(hits.first.id, isNot(hits.last.id));
      final d = await s.detail(hits.last);
      expect(s.lineOwner(d.sources.single).name, 'B');
      final media = await s.resolve(d.sources.single, 0);
      expect(media.url, 'https://example.invalid/B.m3u8');
      expect(calls.last, ('B', 'play'));
    },
  );

  test(
    'playlist delegates to independently matched sources and preserves native flags',
    () async {
      final s = mockLibrary('https://test.invalid/', {
        'sites': [
          site('DouDou', searchable: false),
          site('A'),
          site('B'),
          site('C'),
        ],
      }).preferred;
      final played = <String>[];
      messenger.setMockMethodCallHandler(tv, (call) async {
        final a = call.arguments;
        final k = a['key'] as String, op = a['op'] as String;
        if (op == 'home')
          return jsonEncode({
            'list': [card('title-1', '回声', year: '2020')],
          });
        if (op == 'search')
          return jsonEncode({
            'list': [card('id-$k', '回声', year: k == 'C' ? '2023' : '2020')],
          });
        if (op == 'detail')
          return jsonEncode(detailRow('id-$k', '回声', '高清', 'seg-$k'));
        if (op == 'play') {
          played.add('$k:${a['flag']}:${a['arg']}');
          return jsonEncode({'url': 'https://example.invalid/movie.m3u8'});
        }
        throw StateError('unexpected $op');
      });
      final f = (await s.home()).single;
      expect(f.byName, isTrue);
      final d = await s.detail(f);
      expect(d.sources.map((v) => v.name), ['A · 高清', 'B · 高清']);
      for (final line in d.sources) {
        await s.resolve(line, 0);
      }
      expect(played, ['A:高清:seg-A', 'B:高清:seg-B']);
    },
  );

  test(
    'folder, safe action, QR challenge and independent live source',
    () async {
      final s = FakeSource((op, arg, flag) async {
        if (op == 'home')
          return {
            'list': [
              {...card('a', '扫码'), 'vod_action': 'scan'},
              {...card('b', '退出'), 'action': 'logout'},
              {...card('c', '目录'), 'vod_tag': 'folder'},
            ],
          };
        if (op == 'category' && arg == 'c')
          return {
            'list': [card('d', '内容')],
          };
        return {'msg': '请先登录'};
      });
      final rows = await s.home();
      expect(rows.map((v) => v.name), ['扫码', '目录']);
      expect(rows.first.item.action, 'scan');
      final leaf = (await s.folder(rows.last)).single;
      expect(leaf.name, '内容');
      await expectLater(s.detail(leaf), throwsA(isA<QrRequired>()));
      final lib = Library.fromJson(
        'https://test.invalid/',
        {},
        liveSources: const [LiveSource('测试', 'https://test.invalid/live')],
      );
      expect(lib.sources, isEmpty);
      expect(lib.liveSources.single.name, '测试');
    },
  );
}
