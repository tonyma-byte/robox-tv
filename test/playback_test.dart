import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/main.dart';
import 'package:robox_tv/catalog.dart';
import 'package:robox_tv/playback.dart';
import 'mock_library.dart';

const movie = VodItem(
  id: '1',
  name: '盗梦空间',
  year: '2010',
  pic: '',
  typeName: '剧情片',
);
const file =
    '[65.29GB] 《盗梦空间》4K（2010） Inception.2010.ULTRAHD.Blu-ray.REMUX.2160p.HEVC.DTS-HD.MA.5.1.mkv';
PlayFrom track(String label, String episode, [String? url]) => PlayFrom(
  name: label,
  episodes: [
    VodEpisode(name: episode, url: url ?? 'https://media.invalid/$label'),
  ],
);

void main() {
  test(
    'single movie releases bridge the actual drive and direct site naming styles',
    () {
      for (final name in ['英语中字', '立即播放 (盗梦空间)', '正片', 'HD国语']) {
        expect(
          matchingEpisode(track('盘', file), 0, track('专线', name), title: movie),
          0,
        );
      }
      const les = VodItem(id: '2', name: '悲惨世界', pic: '', year: '2012');
      final dv = track(
        '盘',
        '[28.61GB] (2012)4KHDRDv Les.Miserables.2012.4K.HDR.DV.2160p.BDRip Ita Eng x265-NAHOM.mkv',
      );
      expect(matchingEpisode(dv, 0, track('直连', '正片'), title: les), 0);
      const undated = VodItem(id: '2', name: '悲惨世界', pic: '');
      expect(playbackTitle(undated, undated, dv).year, '2012');
      expect(playbackTitle(movie, undated, dv).year, '2010');
      for (final bad in [
        '《盗梦空间2》.2010.4K.mkv',
        '《盗梦空间》.1998.mkv',
        '盗梦空间.预告.mkv',
        '第2集',
        '英语中字花絮',
      ]) {
        expect(
          matchingEpisode(track('盘', bad), 0, track('直连', '正片'), title: movie),
          -1,
          reason: bad,
        );
      }
      final avengers = track(
        '盘',
        '[56.27GB] 复仇Z联盟2：奥创纪元(2015) Avengers： Age of Ultron (2015) - 2160p UHD BluRay HEVC.mkv',
      );
      expect(
        matchingEpisode(
          avengers,
          0,
          track('正片', 'HD'),
          title: const VodItem(id: '5', name: '复仇者联盟5', pic: ''),
        ),
        -1,
      );
      expect(
        matchingEpisode(
          track('1', 'S02E01.1080.mkv'),
          0,
          track('2', 'S01E01.1080.mkv'),
        ),
        -1,
      );
    },
  );

  test(
    'route memory is bounded, expires and keeps addresses out of storage',
    () {
      final history = PlaybackHistory(),
          site = Source('站点', 'https://private.invalid');
      final a = track('原画', '4K HEVC'), b = track('备用', '1080p');
      history.failedFormat('video/hevc', 3840, 2160);
      history.record(site, b, 500);
      final restored = PlaybackHistory()
        ..restore(jsonDecode(jsonEncode(history.data)));
      expect(restored.score(site, a, 0), lessThan(0));
      expect(restored.score(site, b, 0), greaterThan(0));
      expect(restored.score(site, track('原画', '1080p HEVC'), 0), 0);
      restored.record(site, b, -1);
      expect(restored.score(site, b, 0), lessThan(0));
      for (var i = 0; i < 80; i++) {
        restored.record(site, track('secret$i', '正片'), 1200);
      }
      expect(restored.data.length, 64);
      expect(jsonEncode(restored.data), isNot(contains('secret')));
      expect(
        (PlaybackHistory()..restore({
              'r1': [1, 2],
            }))
            .data,
        isEmpty,
      );
    },
  );

  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final opens = <Map>[];
  final calls = <String>[];
  String saved = '{}';
  Completer<String>? pending;
  final sites = mockLibrary('https://feed.invalid', {
    'sites': [
      for (final name in ['网盘', '不匹配', '厂长', '瓜子'])
        {'name': name, 'key': name, 'type': 3, 'api': 'csp_TestGuard'},
    ],
  });
  setUp(() {
    opens.clear();
    calls.clear();
    pending = null;
    saved = '{}';
    binding.defaultBinaryMessenger.setMockMethodCallHandler(tv, (c) async {
      calls.add(c.method);
      if (c.method == 'read') return saved;
      if (c.method == 'save') saved = c.arguments;
      if (c.method == 'open') opens.add(c.arguments);
      if (c.method == 'qr') return true;
      if (c.method == 'csp') {
        final site = c.arguments['key'], op = c.arguments['op'];
        calls.add('$site.$op');
        if (op == 'play')
          return jsonEncode({
            'url': 'https://media.invalid/$site.mp4',
            'parse': 0,
          });
        if (op == 'detail' && pending != null) return pending!.future;
        final row = {
          'vod_id': '1',
          'vod_name': '盗梦空间',
          'vod_year': site == '不匹配' ? '1988' : '2010',
          'vod_play_from': site == '网盘' ? '夸父原1' : '专线',
          'vod_play_url':
              '${site == '网盘'
                  ? file
                  : site == '厂长'
                  ? '立即播放 (盗梦空间)'
                  : '英语中字'}\$clip',
        };
        return jsonEncode({
          'list': [row],
        });
      }
      return null;
    });
  });

  Future<TvState> setup(WidgetTester w, List<PlayFrom> choices) async {
    await w.pumpWidget(const MaterialApp(home: Television()));
    await w.pump();
    final s = w.state<TvState>(find.byType(Television));
    s.source = Source('测试', 'https://media.invalid');
    s.target = Film(movie);
    s.detail = VodDetail(item: movie, sources: choices);
    s.screen = Screen.detail;
    return s;
  }

  Future<void> failure(TvState s, int height, {int? id}) => s.event(
    MethodCall('failed', [
      id ?? s.token,
      'ERROR_CODE_DECODING_FAILED',
      height,
      'video/hevc',
      3840,
      2160,
    ]),
  );

  testWidgets(
    'same manifest tries advertised lower variants once with progress and stale event guard',
    (w) async {
      final s = await setup(w, [track('master', '正片')]);
      s.start(0);
      await w.pump();
      final old = s.token;
      await s.event(MethodCall('time', [old, 35800]));
      await failure(s, 1080);
      await failure(s, 1080, id: old);
      await failure(s, 720);
      expect(opens.map((v) => v['maxHeight']), [null, 1080, 720]);
      expect(opens.map((v) => v['sameMedia']), [null, true, true]);
      expect(opens.map((v) => v['at']), [0, 35800, 35800]);
      expect(opens.map((v) => v['url']).toSet(), hasLength(1));
      await failure(s, 720);
      expect(opens, hasLength(3));
      expect(s.running, isFalse);
      expect(s.warning, isNotEmpty);
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'single files never retry a failed URL, use 1080 AVC before 720, save stable success',
    (w) async {
      final s = await setup(w, [
        track('原画', file),
        track('720p', '正片'),
        track('1080p AVC', '正片', 'https://media.invalid/原画'),
        track('1080p H264', '正片'),
      ]);
      s.start(0);
      await w.pump();
      await failure(s, 0);
      await w.pump();
      expect(s.line, 3);
      expect(opens, hasLength(2));
      expect(s.hint, isEmpty);
      await failure(s, 0);
      await w.pump();
      expect(s.line, 1);
      expect(opens, hasLength(3));
      await s.event(MethodCall('quality', [s.token, 900]));
      await s.event(MethodCall('render', s.token));
      expect(s.lastLine[s.target!.id], '720p');
      expect(jsonDecode(saved)['quality'], isNotEmpty);
      await w.pumpWidget(const SizedBox());
    },
  );

  Future<TvState> drive(WidgetTester w) async {
    final s = await setup(w, []);
    s.library = sites;
    s.source = sites.preferred;
    final cards = sites.sources
        .skip(1)
        .map((site) => Film(movie.copyWith(siteKey: site.identity)))
        .toList();
    s.results = cards;
    s.choose(cards.first);
    await w.pump();
    s.start(0);
    await w.pump();
    expect(opens.single['url'], 'https://media.invalid/网盘.mp4');
    return s;
  }

  testWidgets(
    'drive failure recovers via the same subscription search results with no second QR',
    (w) async {
      final s = await drive(w);
      await s.event(MethodCall('time', [s.token, 35000]));
      await failure(s, 0);
      await w.pump();
      expect(opens.last['url'], 'https://media.invalid/厂长.mp4');
      expect(calls, isNot(contains('瓜子.detail')));
      expect(opens.last['at'], 35000);
      expect(calls.where((c) => c == 'qr'), hasLength(1));
      expect(calls.where((c) => c.endsWith('.search')), isEmpty);
      await s.event(
        MethodCall('failed', [s.token, 'ERROR_CODE_IO_BAD_HTTP_STATUS']),
      );
      await w.pump();
      expect(opens.last['url'], 'https://media.invalid/瓜子.mp4');
      expect(opens.last['at'], 35000);
      expect(opens, hasLength(3));
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a slow station does not block a usable 720p route forever', (
    w,
  ) async {
    final s = await drive(w);
    // Simulate an already resolved, lower-quality route from the subscription.
    final other = sites.sources.last;
    final low = await s.source!.detail(
      Film(movie.copyWith(siteKey: other.identity)),
    );
    s.detail!.sources.addAll(low.sources);
    final line = low.sources.single;
    line.episodes[0] = const VodEpisode(name: '720p', url: 'hd');
    pending = Completer<String>();
    final work = failure(s, 0);
    await w.pump();
    await w.pump(const Duration(seconds: 13));
    await work;
    expect(opens.last['url'], 'https://media.invalid/瓜子.mp4');
    pending!.complete('{"list":[]}');
    await w.pump();
    expect(opens, hasLength(2));
    await w.pumpWidget(const SizedBox());
  });

  testWidgets(
    'home without cached search skips wrong years and switches sites',
    (w) async {
      final s = await drive(w);
      s.results = [];
      await s.event(
        MethodCall('failed', [
          s.token,
          'ERROR_CODE_DECODING_FORMAT_UNSUPPORTED',
          0,
          'video/dolby-vision',
          3832,
          2072,
        ]),
      );
      await w.pump();
      expect(calls, contains('厂长.search'));
      expect(calls, isNot(contains('不匹配.play')));
      expect(opens.last['url'], 'https://media.invalid/厂长.mp4');
      expect(opens.last['maxHeight'], 1080);
      expect(opens.last['sameMedia'], isNull);
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'late quality callbacks do not overwrite the current route and playback stays bounded',
    (w) async {
      final choices = List.generate(9, (i) => track('line$i', '正片'));
      final s = await setup(w, choices);
      s.start(0);
      await w.pump();
      final previous = s.token;
      for (var i = 0; i < 6; i++) {
        await failure(s, 0);
        await w.pump();
      }
      expect(opens, hasLength(6));
      expect(s.running, isFalse);
      final before = saved;
      await s.event(MethodCall('quality', [previous, 512]));
      expect(saved, before);
      s.press('ok');
      await w.pump();
      expect(opens, hasLength(7));
      expect(opens.last['maxHeight'], isNull);
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets('back cancels late cross-site responses', (w) async {
    final s = await drive(w);
    pending = Completer<String>();
    final work = failure(s, 0);
    await w.pump();
    s.press('back');
    pending!.complete('{"list":[]}');
    await work;
    await w.pump();
    expect(s.screen, Screen.detail);
    expect(opens, hasLength(1));
    expect(s.warning, isEmpty);
    await w.pumpWidget(const SizedBox());
  });
}
