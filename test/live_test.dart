import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/catalog.dart';
import 'package:robox_tv/live.dart';
import 'package:robox_tv/main.dart';

const _base = 'https://example.test/sub/catalog';
const _list = '''#EXTM3U
#EXTINF:-1 group-title="列表更新时间",2026-12-01
https://example.test/a.mp4
#EXTINF:-1 tvg-name="news,1" group-title="新闻",新闻一台
#EXTVLCOPT:http-user-agent=robox
../ch1
#EXTINF:-1 group-title="新闻",新闻二台
/ch2.m3u8|Referer=https%3A%2F%2Fexample.test%2F
#EXTINF:-1,体育一台
#EXTGRP:体育
https://example.test/sport#https://example.test/backup.m3u8
''';

class _TestSource extends LiveSource {
  final Completer<LiveGroups> response = Completer();
  _TestSource(String name) : super(name, 'https://example.test/$name');
  @override
  Future<LiveGroups> load() => response.future;
}

class _InterruptedSource extends LiveSource {
  int calls = 0;
  _InterruptedSource() : super('live', _base);
  @override
  Future<LiveGroups> load() async {
    if (++calls == 1) throw const SocketException('reset');
    return parseLivePlaylist(_list, _base);
  }
}

// 完全使用内存响应，记录清单下载次数，不实际访问频道。
class _Client extends Fake implements HttpClient {
  final Map<String, List<int>> data;
  final requests = <String>[];
  _Client(this.data);
  @override
  Duration? connectionTimeout;
  @override
  String? userAgent;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests.add(url.toString());
    return _Request(data[url.toString()]!);
  }

  @override
  void close({bool force = false}) {}
}

class _Headers extends Fake implements HttpHeaders {}

class _Request extends Fake implements HttpClientRequest {
  final List<int> data;
  _Request(this.data);
  @override
  HttpHeaders get headers => _Headers();
  @override
  Future<HttpClientResponse> close() async => _Response(data);
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(List<int> data) : super(Stream.value(data));
  @override
  int get statusCode => 200;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  test(
    'large direct and linked playlists keep Chinese text and fetch once',
    () async {
      final txt = utf8.encode(
        '\uFEFF中文分类，#genre#\n' +
            List.generate(
              2200,
              (i) => '频道$i，https://example.test/$i',
            ).join('\n'),
      );
      final m3u = utf8.encode(
        '#EXTM3U\n' +
            List.generate(
              1800,
              (i) => '#EXTINF:-1 group-title="港剧",剧集$i\n../$i',
            ).join('\n'),
      );
      expect(txt.length, greaterThan(65536));
      expect(m3u.length, greaterThan(65536));
      final client = _Client({_base: txt, '$_base/list': m3u});
      await HttpOverrides.runZoned(() async {
        final doc = await readSubscription(_base);
        final direct = doc.liveSources.single;
        expect(direct.groups['中文分类']!.last.name, '频道2199');
        expect(identical(await direct.load(), direct.groups), isTrue);
        final state = LiveState()
          ..bind([
            direct,
            const LiveSource('二', '$_base/list'),
          ], standalone: true);
        await state.ensure(() {});
        await state.ensure(() {});
        expect(state.groups['港剧']!.last.name, '剧集1799');
        expect(
          state.groups['港剧']!.last.lines.single.url,
          'https://example.test/sub/1799',
        );
        expect(client.requests, [_base, '$_base/list']);
      }, createHttpClient: (_) => client);
    },
  );

  test('mixed TVBox keeps sites, relative live lists, UA and inline lines', () {
    final config = {
      'sites': [
        {'name': '片库', 'api': _base, 'type': 1},
      ],
      'lives': [
        {'name': '列表', 'url': '../channels.txt', 'ua': 'okHttp/Mod-1.5.0.0'},
        {'name': '同一清单', 'url': 'https://example.test/channels.txt'},
        {'name': '不支持', 'url': 'file:///tmp/no'},
        {
          'name': '测试',
          'channels': [
            {
              'name': '测试频道',
              'urls': [
                '../news',
                'https://example.test/news',
                'https://example.test/news2',
              ],
            },
          ],
        },
      ],
    };
    final encoded = base64Encode(utf8.encode(jsonEncode(config)));
    final doc = decodeSubscription([
      0xff,
      0xd8,
      ...utf8.encode('Af234XYZ**$encoded'),
    ], _base);
    expect(doc.config['sites'], config['sites']);
    expect(doc.liveSources.length, 2);
    expect(doc.liveSources.first.groups['测试']!.single.lines.length, 2);
    expect(doc.liveSources.last.url, 'https://example.test/channels.txt');
    expect(doc.liveSources.last.headers['User-Agent'], 'okHttp/Mod-1.5.0.0');
  });

  test(
    'source groups, inline channels and explicit lines inherit metadata',
    () {
      final sources = parseLiveSources({
        'lives': [
          {
            'ua': 'TV',
            'groups': [
              {
                'name': '体育',
                'channel': [
                  {
                    'type': 0,
                    'channel': '一台',
                    'lines': [
                      {'url': '../one'},
                      {'url': '../two'},
                    ],
                  },
                ],
              },
            ],
          },
          {'url': '../stream.m3u8', 'groupName': '音乐', 'name': '演唱会'},
        ],
      }, _base);
      final inline = sources.single.groups;
      expect(inline.keys, ['体育', '音乐']);
      expect(inline['体育']!.single.lines.length, 2);
      expect(inline['体育']!.single.lines.last.headers['User-Agent'], 'TV');
      expect(
        inline['音乐']!.single.lines.single.url,
        'https://example.test/stream.m3u8',
      );
    },
  );

  test('M3U preserves group, relative address and per-channel headers', () {
    final doc = decodeSubscription(utf8.encode(_list), _base);
    expect(doc.config, isEmpty);
    final groups = doc.liveSources.single.groups;
    expect(groups.keys, ['新闻', '体育']);
    final news = groups['新闻']!;
    expect(news.first.name, '新闻一台');
    expect(news.first.lines.single.url, 'https://example.test/ch1');
    expect(news.first.lines.single.headers['User-Agent'], 'robox');
    expect(news.last.lines.single.headers, {
      'Referer': 'https://example.test/',
    });
    expect(groups['体育']!.single.name, '体育一台');
  });

  test(
    'TXT merges explicit lines, excludes invalid protocols and unsafe headers',
    () {
      final groups = parseLivePlaylist('''
电视,#genre#
测试频道,https://example.test/a#https://example.test/b
同名,https://example.test/one|Cookie=no&User-Agent=ok%0D%0AOther%3Ayes
同名,https://example.test/two
坏地址,https://user:password@example.test/secret
本地,file:///tmp/test
''', _base);
      expect(groups.keys.single, '电视');
      final channels = groups['电视']!;
      expect(channels.length, 3);
      expect(channels.first.lines.length, 2);
      expect(channels[1].lines.single.headers, isEmpty);
      expect(channels[2].lines.single.url, endsWith('/two'));
      expect(
        () => decodeSubscription(utf8.encode('<html>错误</html>'), _base),
        throwsA(isA<Issue>()),
      );
    },
  );

  test('APTV metadata preserves the CCTV group and each channel URL', () {
    final groups = parseLivePlaylist('''#EXTM3U
#EXT-X-APP APTV
#EXT-X-APTV-TYPE remote
#EXT-X-SUB-URL https://example.test/list
#EXT-X-APTV-LATENCY: FALSE
#EXTINF:-1 tvg-id="CCTV1" http-user-agent="AptvPlayer-UA" group-title="央视IPV4",CCTV1
/one.m3u8
#EXTINF:-1 group-title="央视IPV4",CCTV2
/two
#EXTINF:-1 group-title="卫视IPV4",卫视
/third
''', _base);
    expect(groups.keys, ['央视IPV4', '卫视IPV4']);
    final news = groups['央视IPV4']!;
    expect(news.map((c) => c.name), ['CCTV1', 'CCTV2']);
    expect(news.first.lines.single.headers['User-Agent'], 'AptvPlayer-UA');
    expect(news.last.lines.single.url, 'https://example.test/two');
  });

  test(
    'a reset live listing recovers once without refreshing other sources',
    () async {
      final source = _InterruptedSource();
      final state = LiveState()..bind([source], standalone: false);
      await state.ensure(() {});
      expect(source.calls, 2);
      expect(state.available, 1);
      expect(state.groupName, '新闻');
    },
  );

  test(
    'HLS master and media point to the playlist itself, not its segments',
    () {
      for (final part in [
        '#EXT-X-STREAM-INF:BANDWIDTH=9000\nhigh.m3u8',
        '#EXT-X-TARGETDURATION:10\n#EXTINF:10,\n0001.ts',
      ]) {
        final groups = parseLivePlaylist('#EXTM3U\n$part', _base);
        expect(groups.values.single.single.lines.single.url, _base);
      }
    },
  );

  test(
    'fallback waits for a working source, ignores stale and late responses',
    () async {
      final a = _TestSource('a'), b = _TestSource('b'), c = _TestSource('c');
      final state = LiveState()..bind([a, b, c], standalone: false);
      final channels = parseLivePlaylist(_list, _base);
      var changes = 0;
      final ready = state.ensure(() => changes++);
      a.response.completeError(Issue('失败'));
      b.response.complete(channels);
      await Future<void>.delayed(Duration.zero);
      expect(state.aggregate, isTrue);
      expect(state.hasChannelsFor([a, c]), isFalse);
      expect(state.hasChannelsFor([b]), isTrue);
      expect(state.origin, 'b');
      expect(state.groupName, '新闻');
      state.selectSource(1);
      expect(state.error, '失败');
      state.bind([], standalone: false);
      expect(state.hasChannelsFor([b]), isFalse);
      c.response.complete(channels);
      await ready;
      expect(state.sources, isEmpty);
      expect(state.groups, isEmpty);
      expect(changes, 2);
    },
  );

  test(
    'aggregate keeps focus and source identity as later sources arrive',
    () async {
      final first = _TestSource('first'), lateSource = _TestSource('late');
      final state = LiveState()..bind([lateSource, first], standalone: false);
      final ready = state.ensure(() {});
      first.response.complete(parseLivePlaylist(_list, _base));
      await Future<void>.delayed(Duration.zero);
      state.channel = 1;
      final picked = state.current;
      lateSource.response.complete(
        parseLivePlaylist(
          '新闻,#genre#\n新闻一台,https://example.test/ch1\n独家,https://example.test/new',
          _base,
        ),
      );
      await ready;
      expect(state.current, picked);
      expect(state.origin, 'first');
      expect(state.channels.length, 3);
      state.channel = 2;
      expect(state.origin, 'late');
      state.selectSource(1);
      expect(state.origin, 'late');
      expect(state.channels.length, 2);
      expect(state.channel, 0);
    },
  );

  test('live fallback stays in the same group and channel, once per URL', () {
    LiveSource source(String name, String text) =>
        LiveSource(name, name, groups: parseLivePlaylist(text, _base));
    final state = LiveState()
      ..bind([
        source('甲', '新闻,#genre#\n一台,./a#https://example.test/sub/b\n二台,./c'),
        source(
          '乙',
          '新闻,#genre#\n一台,./b#https://example.test/sub/d\n体育,#genre#\n一台,./e',
        ),
      ], standalone: false)
      ..startLine(0);
    expect(state.nextLine(), isTrue);
    expect((state.origin, state.line), ('甲', 1));
    expect(state.nextLine(), isTrue);
    expect((state.origin, state.line), ('乙', 1));
    expect(state.nextLine(), isFalse);
    expect(state.current.name, '一台');
  });

  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final log = <MethodCall>[];
  Future<TvState> start(WidgetTester w) async {
    log.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(tv, (call) async {
      log.add(call);
      return call.method == 'read' ? '{}' : null;
    });
    w.view.physicalSize = const Size(1920, 1080);
    w.view.devicePixelRatio = 2;
    addTearDown(() {
      w.view.resetPhysicalSize();
      w.view.resetDevicePixelRatio();
    });
    await w.pumpWidget(const MaterialApp(home: Television()));
    await w.pump();
    return w.state<TvState>(find.byType(Television));
  }

  testWidgets('empty live screen provides subscription input from the remote', (
    w,
  ) async {
    final s = await start(w);
    s.go(livePage);
    s.refresh();
    await w.pump();
    expect(find.text('添加订阅'), findsOneWidget);
    s.press('ok');
    await w.pump();
    expect(s.screen, Screen.source);
    expect(log.where((e) => e.method == 'address'), hasLength(1));
    await w.pumpWidget(const SizedBox());
  });

  testWidgets('playlist retry is focused only below the top bar', (w) async {
    final s = await start(w);
    final source = _TestSource('A');
    s.setLiveSources([source], standalone: true);
    source.response.completeError(Issue('清单加载失败'));
    await w.pump();
    expect(find.text('重试'), findsOneWidget);
    s.press('up');
    await w.pump();
    expect(find.text('重试'), findsNothing);
    await w.pumpWidget(const SizedBox());
  });

  testWidgets('a PHP endpoint can return HLS and is retried exactly once', (
    w,
  ) async {
    final s = await start(w);
    final doc = decodeSubscription(
      utf8.encode('央视,#genre#\nCCTV1,https://example.test/live.php?id=1'),
      _base,
    );
    s.setLiveSources(doc.liveSources, standalone: true);
    for (final key in ['down', 'down', 'right', 'ok']) {
      s.press(key);
    }
    for (var i = 0; i < 2; i++) {
      await s.event(
        MethodCall('failed', [
          s.token,
          'ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED',
        ]),
      );
      await w.pump();
    }
    final opens = log.where((e) => e.method == 'open');
    expect(opens.map((e) => e.arguments['hls']), [false, true]);
    expect(opens.last.arguments['url'], 'https://example.test/live.php?id=1');
    expect(s.warning, isNotEmpty);
    await w.pumpWidget(const SizedBox());
  });

  testWidgets('only active playback times out and changes live lines', (
    w,
  ) async {
    final s = await start(w);
    s.setLiveSources(
      decodeSubscription(utf8.encode(_list), _base).liveSources,
      standalone: true,
    );
    for (final key in ['down', 'down', 'right', 'ok']) {
      s.press(key);
    }
    final first = s.token;
    s.press('pause');
    await w.pump(const Duration(seconds: 19));
    expect(s.token, first);
    s.press('play');
    await w.pump(const Duration(seconds: 18));
    expect(s.live.line, 1);
    await s.event(MethodCall('failed', first));
    expect(s.warning, isEmpty);
    await s.event(MethodCall('render', s.token));
    expect(s.opening, isTrue);
    await s.event(MethodCall('ready', [s.token, -2, 960, 540, 0]));
    expect(s.nativeVideo, isTrue);
    expect(s.opening, isFalse);
    await s.event(MethodCall('render', s.token));
    expect(s.opening, isFalse);
    await w.pump(const Duration(seconds: 19));
    expect(s.live.line, 1);
    await s.event(MethodCall('failed', [s.token, 'PLAYBACK_STALLED']));
    expect(s.warning, isNotEmpty);
    s.press('ok');
    await s.event(const MethodCall('active', false));
    await w.pump(const Duration(seconds: 19));
    expect(s.live.line, 1);
    await s.event(const MethodCall('active', true));
    s.press('play');
    s.modal = true;
    await s.event(MethodCall('failed', s.token));
    expect(s.live.line, 1);
    await w.pumpWidget(const SizedBox());
  });

  testWidgets(
    'independent playlist preserves VOD and supports remote zapping',
    (w) async {
      final s = await start(w);
      final library = Library([Source('保留片库', _base)], 1, _base);
      s.library = library;
      final doc = decodeSubscription(utf8.encode(_list), _base);
      await s.acceptLibrary(
        Library([], 0, _base, liveSources: doc.liveSources),
      );
      await w.pump();
      expect(s.library, same(library));
      expect(s.page, livePage);
      expect(find.text('新闻一台'), findsOneWidget);
      void press(String keys) {
        for (final key in keys.split(' ')) {
          s.press(key);
        }
      }

      MethodCall lastOpen() => log.lastWhere((e) => e.method == 'open');
      press('down down');
      await w.pump();
      expect(find.text('体育一台'), findsOneWidget);
      press('right ok down');
      await w.pump();
      final backup = s.token;
      press('left rightDown rightUp right prev next');
      expect(s.token, backup);
      expect(s.live.line, 1);
      await s.event(MethodCall('failed', backup));
      await w.pump();
      expect(lastOpen().arguments['url'], 'https://example.test/sport');
      await s.event(
        MethodCall('failed', [s.token, 'ERROR_CODE_IO_BAD_HTTP_STATUS']),
      );
      await w.pump();
      expect(find.text('重试'), findsOneWidget);
      press('ok');
      await w.pump();
      expect(lastOpen().arguments['url'], 'https://example.test/sport');
      press('back left up right ok');
      await w.pump();
      expect(s.live.playing, isTrue);
      expect(s.screen, Screen.player);
      expect(lastOpen().arguments['url'], 'https://example.test/ch1');
      expect(lastOpen().arguments['live'], true);
      expect(lastOpen().arguments['hls'], false);
      await s.event(MethodCall('failed', s.token));
      await w.pump();
      expect(lastOpen().arguments['hls'], true);
      final old = s.token;
      press('rightDown rightUp');
      await w.pump();
      expect(s.live.current.name, '新闻二台');
      expect(lastOpen().arguments['url'], 'https://example.test/ch2.m3u8');
      await s.event(MethodCall('failed', old));
      expect(s.warning, isEmpty);
      await s.event(MethodCall('time', [s.token, 1200]));
      expect(s.positions, isEmpty);
      press('back');
      await w.pump();
      expect(s.screen, Screen.browse);
      expect(s.live.zone, LiveZone.channels);
      expect(s.live.channel, 1);
      press('back left');
      expect(s.topFocus, isTrue);
      expect(s.page, livePage - 1);
      await w.pumpWidget(const SizedBox());
    },
  );
}
