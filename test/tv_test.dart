import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/main.dart';
import 'package:robox_tv/catalog.dart';
import 'package:robox_tv/artwork.dart';
import 'package:robox_tv/poster.dart';

import 'fixture.dart';

void main() {
  const cdn = 'https://img9.doubanio.com/view/photo';
  const headers = '@Referer=https://m.douban.com/@User-Agent=tv';
  String thumb(int i) => '$cdn/s_ratio_poster/public/p$i.jpg$headers';
  String large(int i) => '$cdn/l_ratio_poster/public/p$i.jpg';
  test('resize only direct small copies of the same public poster', () {
    expect(largerPoster(thumb(123)), '${large(123)}$headers');
    expect(largerPoster('$cdn/m_ratio_poster/public/p1.jpg'), large(1));
    for (final pic in [
      large(1),
      '${thumb(1).split('@').first}?sign=abc',
      thumb(1).replaceFirst('.com/', '.com.example/'),
      thumb(1).replaceFirst('public/', 'private/'),
      'https://example.org/relay?url=${thumb(1)}',
      'https://example.org/portrait.jpg',
    ]) {
      expect(largerPoster(pic), isNull);
    }
  });
  test(
    'posters require exact match, date, season, HTTPS and unique result',
    () {
      final title = artTitle('回声 第二季', '2024')!;
      expect(title.season, 2);
      expect(title.name, '回声');
      expect(artTitle('https://private.invalid/personal', '2024'), isNull);
      expect(tvArtUrl('https://other.invalid/uploads/images/p.jpg'), '');
      expect(
        showId([
          {
            'show': {'id': 1},
          },
          {
            'show': {'id': 2},
          },
        ], title),
        isNull,
      );
      const url = 'https://static.tvmaze.com/uploads/images/example.jpg';
      final data = {
        'name': 'Echo',
        '_embedded': {
          'akas': [
            {'name': '回声'},
          ],
          'seasons': [
            {
              'number': 2,
              'premiereDate': '2024-03-10',
              'image': {'original': url},
            },
          ],
          'images': [
            {
              'type': 'background',
              'resolutions': {
                'original': {'width': 1920, 'height': 1080, 'url': url},
              },
            },
          ],
        },
      };
      expect(matchArtwork(data, title)?.poster, url);
      expect(matchArtwork(data, title)?.wide, url);
      expect(matchArtwork(data, artTitle('回声 第三季', '2024')!), isNull);
      expect(matchArtwork(data, artTitle('回声 第二季', '1998')!), isNull);
      expect(matchArtwork(data, artTitle('回去 第二季', '2024')!), isNull);
    },
  );
  test('detail never selects a different ID', () {
    final rows = [
      {'vod_id': '1', 'vod_name': 'a'},
      {'vod_id': '2', 'vod_name': 'a'},
    ];
    expect(selectDetail(rows, '2').item.id, '2');
    expect(() => selectDetail(rows, '3'), throwsA(isA<Issue>()));
    expect(() => selectDetail([rows.first], '2'), throwsA(isA<Issue>()));
  });
  test('IDN and image marker encoding, no external calls', () {
    expect(cleanUrl('http://例子.测试/tv'), startsWith('http://xn--'));
    expect(() => cleanUrl('file:///x'), throwsA(isA<Issue>()));
    final raw = [
      255,
      216,
      0,
      50,
      ...utf8.encode(
        'AlpHA001**' + base64Encode(utf8.encode('{"sites":[{"name":"试验"}]}')),
      ),
    ];
    expect(decodeFeed(raw)['sites'][0]['name'], '试验');
  });
  test('standard multi-line parsing', () {
    final d = VodDetail.fromJson({
      'vod_name': '示例',
      'vod_play_from': r'A$$$B',
      'vod_play_url': r'一$a#二$b$$$正片$c',
    });
    expect(d.sources.length, 2);
    expect(d.sources.first.episodes.last.url, 'b');
  });
  test('reject year, season, commentary, ID conflicts and ambiguity', () {
    Film f(String s, String year, String db, String id) =>
        Film(VodItem(name: s, id: id, pic: '', year: year, doubanId: db));
    final src = f('回声（第二季）', '2024', '721', '');
    final bad = [
      f('回声（第一季）', '2024', '721', 'n'),
      f('回声（第二季）', '1999', '721', 'a'),
      f('回声（第二季）', '2024', '99', 'd'),
      f('回声（第二季）[解说]', '2024', '721', 'x'),
    ];
    expect(matchingEdition(src, bad), isNull);
    final right = f('回声（第二季）', '2024', '721', 'b');
    expect(matchingEdition(src, [...bad, right]), right);
    expect(
      matchingEdition(src, [right, f('回声（第二季）', '2024', '721', 'z')]),
      isNull,
    );
  });
  test(
    'one match with invalid external ID is allowed, same-site ID mismatch rejected',
    () {
      final a = Film(
        const VodItem(
          id: '1',
          name: '归途',
          pic: '',
          siteKey: 'fixture',
          doubanId: '0',
        ),
      );
      final b = Film(
        const VodItem(id: '2', name: '归途', pic: '', siteKey: 'fixture'),
      );
      expect(matchingEdition(a, [b]), isNull);
      expect(
        matchingEdition(a, [Film(b.item.copyWith(siteKey: 'other'))]),
        isNotNull,
      );
    },
  );
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final log = <MethodCall>[];
  Completer<Uint8List?>? pending;
  bool lowRam = false;
  String? text;
  setUp(() {
    log.clear();
    lowRam = false;
    pending = null;
    text = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(tv, (call) async {
      log.add(call);
      if (call.method == 'lowRam') return lowRam;
      if (call.method == 'poster' && call.arguments['upgrade'] == true) {
        return pending?.future;
      }
      if (call.method == 'read') return '{}';
      if (call.method == 'readSubscriptions') return null;
      if (call.method == 'saveSubscriptions') return true;
      if (call.method == 'observeFrames') return false;
      if (call.method == 'search') return text;
      return null;
    });
  });
  Future<TvState> start(WidgetTester w, {FixtureSource? source}) async {
    w.view.physicalSize = const Size(1920, 1080);
    w.view.devicePixelRatio = 2;
    addTearDown(() {
      w.view.resetPhysicalSize();
      w.view.resetDevicePixelRatio();
    });
    await w.pumpWidget(const MaterialApp(home: Television()));
    await w.pump();
    final s = w.state<TvState>(find.byType(Television));
    expect(s.screen, Screen.source);
    expect(s.items, isEmpty);
    expect(s.source, isNull);
    expect(s.hd, isFalse);
    s.hd = true; // Exercise opt-in high resolution artwork.
    final feed = source ?? FixtureSource();
    await s.acceptLibrary(feed.library);
    await w.pump();
    expect(s.screen, Screen.browse);
    expect(s.source, same(feed));
    expect(s.topFocus, isTrue);
    s.press("down");
    await w.pump();
    return s;
  }

  testWidgets(
    'only cancel the last visible poster and retry a transient miss once',
    (w) async {
      CachedPoster.paused = false;
      final pending = Completer<Uint8List?>();
      final requests = <MethodCall>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(tv, (call) async {
        if (call.method == 'cancelPoster') log.add(call);
        if (call.method != 'poster') return null;
        requests.add(call);
        if (call.arguments['url'].endsWith('shared')) return pending.future;
        return Uint8List(0);
      });
      Widget poster(String id) {
        final provider = PosterImage(
          CachedPoster('https://example.invalid/$id', {}),
          PosterBudget(),
          width: 120,
          height: 180,
          hero: false,
          front: false,
        );
        return Image(
          image: provider,
          frameBuilder: (_, child, frame, _) =>
              frame == null ? provider.waiting(child) : child,
          errorBuilder: (_, _, _) => provider.waiting(const SizedBox()),
        );
      }

      await w.pumpWidget(
        Row(
          textDirection: TextDirection.ltr,
          children: [poster('shared'), poster('shared')],
        ),
      );
      await w.pumpWidget(
        Row(textDirection: TextDirection.ltr, children: [poster('shared')]),
      );
      expect(requests.length, 1);
      expect(log, isEmpty);
      await w.pumpWidget(const SizedBox());
      expect(log.single.arguments, requests.single.arguments['id']);
      // Returning before the platform replies reuses the pending image stream.
      await w.pumpWidget(poster('shared'));
      expect(requests.length, 1);
      pending.complete(null);
      await w.pump();
      await w.pump(const Duration(milliseconds: 180));
      expect(requests.length, 2);
      await w.pumpWidget(poster('transient'));
      await w.pump(const Duration(milliseconds: 180));
      await w.pump(const Duration(seconds: 1));
      expect(requests.length, 4);
      await w.pumpWidget(poster('gone'));
      await w.pumpWidget(const SizedBox());
      await w.pump(const Duration(seconds: 1));
      expect(requests.length, 5);
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'only upgrade settled focus, cancel stale work and pause for playback',
    (w) async {
      final s = await start(w, source: FixtureSource(poster: thumb));
      s.preview = false;
      final upgrades = log.where(
        (e) => e.method == 'poster' && e.arguments['upgrade'] == true,
      );
      for (final key in ['right', 'right', 'left']) {
        await w.pump(const Duration(milliseconds: 180));
        s.press(key);
        await w.pump();
      }
      await w.pump(const Duration(milliseconds: 399));
      expect(upgrades, isEmpty);
      pending = Completer();
      await w.pump(const Duration(milliseconds: 1));
      expect(upgrades.single.arguments, {
        'id': isA<int>(),
        'url': large(1),
        'ref': 'https://m.douban.com/',
        'agent': 'tv',
        'upgrade': true,
      });
      s.press('right');
      await w.pump();
      expect(
        log.where((e) => e.method == 'cancelPosters').last.arguments,
        false,
      );
      pending!.complete(null);
      await w.pump();
      await s.event(const MethodCall('active', false));
      await w.pump(const Duration(seconds: 1));
      expect(upgrades.length, 1);
      await s.event(const MethodCall('active', true));
      pending = Completer();
      await w.pump(const Duration(milliseconds: 400));
      expect(upgrades.last.arguments['url'], large(2));
      s.press('ok');
      await w.pump();
      s.press('ok');
      await w.pump();
      expect(s.screen, Screen.player);
      expect(
        log.where((e) => e.method == 'cancelPosters').last.arguments,
        true,
      );
      pending!.complete(null);
      await w.pump(const Duration(seconds: 1));
      expect(upgrades.length, 2);
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets('1080p cards reuse thumbnails and prefetch one past the row', (
    w,
  ) async {
    final s = await start(w, source: FixtureSource(count: 16, poster: thumb));
    expect(binding.imageCache.maximumSizeBytes, 48 << 20);
    s.press('search');
    s.press('down');
    await w.pump();
    s.press('right');
    await w.pump(const Duration(milliseconds: 500));
    final images = log.where((c) => c.method == 'poster');
    expect(images.any((c) => c.arguments['upgrade'] == true), isFalse);
    expect(
      images.any((c) => c.arguments['url'] == thumb(6).split('@').first),
      isTrue,
    );
    await w.pumpWidget(const SizedBox());
  });

  testWidgets('4K grid honors HD preference and reloads only after resume', (
    w,
  ) async {
    lowRam = true;
    final s = await start(w, source: FixtureSource(poster: thumb));
    expect(binding.imageCache.maximumSizeBytes, 28 << 20);
    w.view.physicalSize = const Size(3840, 2160);
    await w.pump();
    s.hd = false;
    s.press('search');
    s.press('down');
    s.press('right');
    await w.pump();
    final images = log.where((e) => e.method == 'poster');
    final upgrades = images.where((e) => e.arguments['upgrade'] == true);
    await w.pump(const Duration(milliseconds: 500));
    expect(upgrades, isEmpty);
    s.hd = true;
    final count = images.length;
    await s.event(const MethodCall('active', false));
    await w.pump();
    await w.pump(const Duration(seconds: 1));
    expect(images.length, count);
    await s.event(const MethodCall('active', true));
    await w.pump();
    expect(images.length, greaterThan(count));
    await w.pump(const Duration(milliseconds: 400));
    expect(upgrades.single.arguments['url'], large(1));
    await w.pumpWidget(const SizedBox());
  });

  testWidgets(
    'native landscape waits for focus, thumbnails warm past the visible cards',
    (w) async {
      String wide(int i) => 'https://images.invalid/wide/$i.jpg';
      final s = await start(
        w,
        source: FixtureSource(count: 14, poster: thumb, backdrop: wide),
      );
      final urls = log
          .where((e) => e.method == 'poster')
          .map((e) => e.arguments['url'] as String);
      expect(s.current!.backdrop, wide(0));
      s.press('right');
      await w.pump(const Duration(milliseconds: 200));
      s.press('right');
      await w.pump(const Duration(milliseconds: 399));
      expect(urls.where((u) => u.contains('/wide/')), isEmpty);
      await w.pump(const Duration(milliseconds: 1));
      expect(urls.where((u) => u.contains('/wide/')), [wide(2)]);
      expect(urls.any((u) => u.contains('l_ratio_poster')), isFalse);
      log.clear();
      s.press('down');
      await w.pump();
      expect(urls, contains(thumb(7).split('@').first));
      expect(urls, isNot(contains(thumb(8).split('@').first)));
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'preview cancels the pending poster and navigation resumes loading',
    (w) async {
      final s = await start(w, source: FixtureSource(poster: thumb));
      pending = Completer();
      await w.pump(const Duration(milliseconds: 400));
      await w.pump(const Duration(milliseconds: 950));
      expect(
        log.singleWhere((c) => c.method == 'open').arguments['preview'],
        true,
      );
      expect(log.lastWhere((c) => c.method == 'cancelPosters').arguments, true);
      expect(CachedPoster.paused, isTrue);
      pending!.complete(null);
      await w.pump();
      s.press('right');
      await w.pump();
      expect(CachedPoster.paused, isFalse);
      await w.pump(const Duration(milliseconds: 400));
      expect(
        log
            .lastWhere(
              (c) => c.method == 'poster' && c.arguments['upgrade'] == true,
            )
            .arguments['url'],
        large(1),
      );
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'full screen native output stays black until first frame and closes on back',
    (w) async {
      final s = await start(w);
      s.press('ok');
      await w.pump();
      s.press('ok');
      await w.pump();
      await s.event(MethodCall('ready', [s.token, -2, 1920, 1080, 35000]));
      await w.pump();
      expect(s.nativeVideo, false);
      expect(w.widget<Scaffold>(find.byType(Scaffold)).backgroundColor, ink);
      await s.event(MethodCall('render', s.token));
      await w.pump();
      expect(s.nativeVideo, true);
      expect(
        w.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        Colors.transparent,
      );
      expect(find.byType(Texture), findsNothing);
      log.clear();
      s.press('back');
      await w.pump();
      expect(s.chrome, false);
      expect(s.nativeVideo, true);
      expect(log.where((c) => c.method == 'close'), isEmpty);
      s.press('back');
      await w.pump();
      expect(log.where((c) => c.method == 'close').length, 1);
      expect(s.nativeVideo, false);
      expect(w.widget<Scaffold>(find.byType(Scaffold)).backgroundColor, ink);
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'native first-frame timeout can rebind the same session to a texture',
    (w) async {
      final s = await start(w);
      s.press('ok');
      await w.pump();
      s.press('ok');
      await w.pump();
      final id = s.token;
      await s.event(MethodCall('ready', [id, -2, 1920, 1080, 35000]));
      await w.pump(const Duration(seconds: 3));
      await s.event(MethodCall('ready', [id, 6, 1920, 1080, 35000]));
      await s.event(MethodCall('render', id));
      await w.pump();
      expect(s.nativeVideo, false);
      expect(w.widget<Texture>(find.byType(Texture)).textureId, 6);
      expect(log.where((c) => c.method == 'open').length, 1);
      s.press('stop');
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets('down and OK opens episodes with controls visible or hidden', (
    w,
  ) async {
    final s = await start(w);
    s.press('ok');
    await w.pump();
    for (final hidden in [false, true]) {
      s.press('ok');
      await w.pump();
      await s.event(MethodCall('ready', [s.token, 1, 960, 540, 35000]));
      await s.event(MethodCall('render', s.token));
      if (hidden) await w.pump(const Duration(seconds: 5));
      expect(s.chrome, !hidden);
      s.press('down');
      s.press('ok');
      expect(s.screen, Screen.detail);
    }
    await w.pumpWidget(const SizedBox());
  });

  testWidgets(
    'fallback keeps progress on the same episode, skips duplicates and stops',
    (w) async {
      final s = await start(w);
      s.press('ok');
      await w.pump();
      PlayFrom track(String name, List<String> names) => PlayFrom(
        name: name,
        episodes: [
          for (final ep in names)
            VodEpisode(name: ep, url: 'https://media.invalid/$name/$ep'),
        ],
      );
      s.detail = VodDetail(
        item: s.target!.item,
        sources: [
          track('a', ['第1集', '第2集']),
          track('b', ['第3集', '第4集']),
          track('c', ['02', 'EP2']),
          track('d', ['EP02', 'EP1']),
        ],
      );
      s.start(1);
      await w.pump();
      final old = s.token;
      await s.event(MethodCall('time', [old, 32000]));
      await s.event(MethodCall('failed', [old, 'PLAYBACK_STALLED']));
      await w.pump();
      expect((s.line, s.liveEp), (3, 0));
      expect(log.lastWhere((c) => c.method == 'open').arguments['at'], 32000);
      await s.event(MethodCall('failed', old));
      expect(s.warning, isEmpty);
      s.press('pause');
      await w.pump(const Duration(seconds: 22));
      expect(s.warning, isEmpty);
      s.press('play');
      await w.pump(const Duration(seconds: 19));
      expect(s.warning, isNotEmpty);
      expect(log.where((c) => c.method == 'open'), hasLength(2));
      await w.pumpWidget(const SizedBox());
    },
  );

  testWidgets('right key timing, cancel, audio focus and control navigation', (
    w,
  ) async {
    final s = await start(w);
    s.press('ok');
    await w.pump();
    s.press('ok');
    await w.pump();
    final id = s.token;
    await s.event(MethodCall('ready', [id, 1, 960, 540, 120000]));
    await s.event(MethodCall('render', id));
    s.press('rightDown');
    await w.pump(const Duration(milliseconds: 499));
    expect(s.speed, 1);
    s.press('rightUp');
    expect(s.time, 10000);
    s.press('rightDown');
    await w.pump(const Duration(milliseconds: 500));
    expect(s.speed, 2);
    await w.pump(const Duration(milliseconds: 1500));
    expect(s.speed, 4);
    await w.pump(const Duration(seconds: 3));
    expect(s.speed, 8);
    await w.pump(const Duration(seconds: 2));
    s.press('rightUp');
    expect(s.speed, 1);
    expect(s.time, 10000);
    expect(
      log.where((c) => c.method == 'speed').map((c) => c.arguments['rate']),
      [2, 4, 8, 1],
    );
    expect(log.where((c) => c.method == 'seek').length, 1);
    s.press('rightDown');
    await w.pump(const Duration(seconds: 1));
    s.press('pause');
    expect(s.speed, 1);
    s.press('rightUp');
    await w.pump(const Duration(seconds: 5));
    expect(s.speed, 1);
    expect(s.time, 10000);
    s.press('play');
    s.press('down');
    expect(s.controls, 1);
    s.press('rightDown');
    await w.pump(const Duration(seconds: 2));
    s.press('rightUp');
    expect(s.speed, 1);
    expect(s.time, 10000);
    s.press('up');
    s.press('rightDown');
    await s.event(const MethodCall('active', false));
    s.press('rightUp');
    await w.pump(const Duration(seconds: 6));
    expect(s.time, 10000);
    expect(s.speed, 1);
    s.press('stop');
    await w.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('no cue at boundaries, mute works and playback keys stay quiet', (
    w,
  ) async {
    final s = await start(w);
    log.clear();
    s.press('left');
    expect(log.where((c) => c.method == 'cue'), isEmpty);
    s.press('right');
    expect(log.last.arguments, 'slideRight');
    s.press('left');
    expect(log.last.arguments, 'slideLeft');
    for (final key
        in 'up right right right right right ok down down down ok'.split(' ')) {
      s.press(key);
    }
    expect(s.sound, false);
    log.clear();
    s.press('up');
    expect(log.where((c) => c.method == 'cue'), isEmpty);
    s.press('down');
    s.press('ok');
    expect(s.sound, true);
    s.screen = Screen.player;
    log.clear();
    s.press('right');
    expect(log.where((c) => c.method == 'cue'), isEmpty);
    await w.pumpWidget(const SizedBox());
  });
  testWidgets('shelf and page restoration, direct episodes, media, back', (
    w,
  ) async {
    final s = await start(w);
    void keys(String seq) => seq.split(' ').forEach(s.press);

    keys('right right down up');
    expect(s.col, 2);
    expect(s.row, 0);
    keys('back right ok');
    expect(s.page, 2);
    keys('back left ok');
    expect(s.page, 1);
    expect(s.col, 2);
    keys('ok');
    await w.pump();
    expect(s.screen, Screen.detail);
    expect(s.count, 2);
    expect(s.zone, 1);
    keys('right ok');
    await w.pump();
    expect(s.liveEp, 1);
    final open = log.lastWhere((event) => event.method == 'open');
    expect(open.arguments['url'], 'https://media.invalid/fixture-2/2.m3u8');
    expect(open.arguments['preview'], isFalse);
    final id = s.token;
    await s.event(MethodCall('ready', [id, 1, 960, 540, 35000]));
    await s.event(MethodCall('render', id));
    keys('pause right');
    expect(s.running, false);
    expect(s.time, 10000);
    keys('play rw');
    expect(s.running, true);
    expect(s.time, 0);
    keys('prev');
    await w.pump();
    expect(s.liveEp, 0);
    keys('next');
    await w.pump();
    expect(s.liveEp, 1);
    keys('stop');
    expect(s.ep, 1);
    keys('back');
    expect(s.col, 2);
    expect(s.screen, Screen.browse);
    await w.pumpWidget(const SizedBox());
  });
  testWidgets('arrows switch page and pill without leaving the bar', (w) async {
    final s = await start(w);
    final line = find.byKey(const ValueKey('nav-pill'));
    void checkTab(int page, String content) {
      expect(s.page, page);
      expect(s.topFocus, isTrue);
      expect(find.text(content), findsWidgets);
      expect(line, findsOneWidget);
      final rect = w.getRect(line);
      final tab = w.getRect(find.text(nav[page]).last);
      expect(rect.center.dx, closeTo(tab.center.dx, .1));
      expect(rect.contains(tab.center), isTrue);
      expect(rect.height, 39);
      expect(
        (w.widget<Container>(line).decoration as BoxDecoration).color,
        Colors.white,
      );
    }

    s.press('up');
    await w.pump();
    checkTab(1, '正在热播');
    log.clear();
    s.press('right');
    await w.pump();
    checkTab(2, '全部');
    expect(s.current!.item.typeName, '剧集');
    expect(find.text('正在热播'), findsNothing);
    s.press('right');
    await w.pump();
    checkTab(3, '全部');
    expect(s.current!.item.typeName, '电影');
    s.press('right');
    await w.pump();
    checkTab(4, '列表为空');
    expect(log.where((e) => e.method == 'cue').map((e) => e.arguments), [
      'tabRight',
      'tabRight',
      'tabRight',
    ]);
    s.press('left');
    await w.pump();
    checkTab(3, '全部');
    expect(log.last.arguments, 'tabLeft');
    s.press('down');
    await w.pump();
    expect(s.cardFocus, isTrue);
    expect(w.getCenter(line).dx, w.getCenter(find.text('电影').last).dx);
    s.press('right');
    expect(s.page, 3);
    expect(s.col, 1);
    await w.pumpWidget(const SizedBox());
  });
  testWidgets(
    'secondary categories are vertical poster rows, never a second navigation bar',
    (w) async {
      final s = await start(w, source: FixtureSource(categories: true));
      Future<void> keys(String keys) async {
        for (final k in keys.split(' ')) {
          s.press(k);
        }
        await w.pump();
        await w.pump();
        await w.pump(const Duration(milliseconds: 230));
      }

      expect(find.byKey(const ValueKey('home-feature')), findsOneWidget);
      expect(w.getRect(find.text('正在热播')).top, greaterThan(440));
      await keys('down');
      expect(w.getRect(find.text('热播韩剧')).top, greaterThan(280));
      await keys('up up right');
      expect(s.page, 2);
      expect(find.text('热播韩剧'), findsOneWidget);
      expect(w.getRect(find.text('热播韩剧')).top, greaterThan(440));
      await keys('down');
      expect(s.cardFocus, isTrue);
      expect(s.row, 0);
      await keys('right');
      expect(s.row, 0);
      expect(s.col, 1);
      await keys('down');
      expect(s.shelves[s.row].label, '热播韩剧');
      expect(s.current!.id, s.items[1].id);
      expect(w.getRect(find.text('全部')).top, greaterThan(68));
      expect(w.getRect(find.text('热播韩剧')).top, greaterThan(280));
      expect(w.getRect(find.text('热播韩剧')).bottom, lessThan(345));
      await keys('down');
      expect(s.shelves[s.row].label, '动漫');
      expect(s.current!.id, s.items[2].id);
      await keys('back right down down');
      expect(s.page, 3);
      expect(s.cardFocus, isTrue);
      expect(s.shelves[s.row].label, '经典港片');
      expect(find.text('经典港片'), findsOneWidget);
      expect(w.getRect(find.text('经典港片')).top, greaterThan(280));
      expect(s.current!.id, s.items[3].id);
      await keys('back left');
      expect(s.topFocus, isTrue);
      expect(s.current!.id, s.items[2].id);
      await keys('down up up up up');
      expect(s.topFocus, isTrue);
      expect(s.row, 0);
      await w.pumpWidget(const SizedBox());
    },
  );
  testWidgets('top tabs, horizontal bounds, restoration and no hidden video', (
    w,
  ) async {
    final s = await start(w);
    for (final key in 'left right right up right'.split(' ')) {
      s.press(key);
    }
    expect(s.page, 2);
    expect(s.shelves.single.label, '全部');
    expect(s.cards.every((card) => card.item.typeName == '剧集'), isTrue);
    expect(s.topFocus, true);
    await w.pump(const Duration(seconds: 2));
    expect(log.where((e) => e.method == 'open'), isEmpty);
    for (final key in 'left down'.split(' ')) {
      s.press(key);
    }
    expect(s.col, 2);
    expect(s.topFocus, false);
    for (final key in 'up left left'.split(' ')) {
      s.press(key);
    }
    await w.pump();
    expect(s.page, 0);
    expect(s.topFocus, isTrue);
    expect(find.text('搜索影片或剧集'), findsOneWidget);
    expect(log.any((e) => e.method == 'search'), isFalse);
    for (final key in 'down down down left'.split(' ')) {
      s.press(key);
    }
    expect(s.page, 0);
    expect(s.col, 6);
    expect(s.topFocus, false);
    await w.pumpWidget(const SizedBox());
  });
  testWidgets('one preview, cancel on focus and ignore late frames', (w) async {
    final s = await start(w);
    await w.pump(const Duration(milliseconds: 1100));
    s.press('right');
    await w.pump(const Duration(milliseconds: 900));
    expect(log.where((c) => c.method == 'open'), isEmpty);
    await w.pump(const Duration(milliseconds: 500));
    final c = log.singleWhere((c) => c.method == 'open');
    expect(c.arguments['preview'], true);
    int id = s.token;
    s.press('back');
    await w.pump();
    expect(log.where((call) => call.method != 'cue').last.method, 'close');
    expect(log.last.method, 'cue');
    await s.event(MethodCall('ready', [id, 5, 10, 10, 100]));
    expect(s.texture, -1);
    await w.pumpWidget(const SizedBox());
  });
  testWidgets(
    'search keyboard, bounded grid, invisible preview suppressed, return to result',
    (w) async {
      final s = await start(w);
      void keys(String seq) => seq.split(' ').forEach(s.press);

      keys('up left ok');
      await w.pump();
      expect(s.query, true);
      expect(log.any((c) => c.method == 'search'), false);
      keys('down right right right right right right');
      expect(s.col, 5);
      keys('left');
      expect(s.col, 4);
      expect(s.topFocus, false);
      keys('down');
      expect(s.col, 7);
      await w.pump(const Duration(seconds: 2));
      expect(log.where((e) => e.method == 'open'), isEmpty);
      keys('ok');
      await w.pump();
      keys('back');
      expect(s.col, 7);
      keys('up up ok');
      await w.pump();
      expect(s.query, true);
      expect(s.pad, isNotNull);
      keys('type:c type:s type:x type:p search');
      await w.pump();
      expect(s.pad, isNull);
      expect(s.current!.name, '测试星盘');
      expect((s.source! as FixtureSource).searches, ['测试星盘']);
      keys('back ok');
      await w.pump();
      text = '测试节目3';
      keys('up ok');
      await w.pump();
      expect(log.where((c) => c.method == 'search'), hasLength(1));
      expect(s.pad, isNull);
      expect(s.current!.name, '测试节目3');
      keys('back');
      expect(s.term, '');
      expect(s.query, true);
      await w.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'lower search row keeps visible titles and returns via search key',
    (w) async {
      final s = await start(w, source: FixtureSource(count: 24));
      s.press('search');
      await w.pump();
      s.press('down');
      s.press('down');
      await w.pump();
      await w.pump(const Duration(milliseconds: 240));
      await w.pump(const Duration(milliseconds: 200));
      final rect = w.getRect(find.byKey(const ValueKey('caption-6')));
      expect(rect.bottom, lessThan(512));
      expect(rect.top, greaterThan(400));
      s.press('down');
      expect(s.col, 12);
      s.press('search');
      expect(s.col, 0);
      expect(s.query, true);
      expect(log.any((e) => e.method == 'search'), false);
      await w.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'feature rotates only at rest, and the first shelf is just visible',
    (w) async {
      final s = await start(w, source: FixtureSource(categories: true));
      s.press('up');
      await w.pump();
      final hero = find.byKey(const ValueKey('home-feature'));
      expect(w.getRect(hero), const Rect.fromLTWH(33, 72, 894, 378));
      final peek = find.text('正在热播');
      expect(w.getRect(peek).top, greaterThan(450));
      expect(w.getRect(peek).bottom, lessThan(500));
      expect(s.col, 0);
      await w.pump(const Duration(seconds: 7));
      expect(s.col, 1);
      expect(log.where((e) => e.method == 'open'), isEmpty);
      s.press('down');
      s.press('down');
      await w.pump();
      await w.pump();
      await w.pump(const Duration(milliseconds: 250));
      expect(w.getRect(peek).top, lessThan(100));
      expect(s.homeRows, isTrue);
      expect(s.row, 0);
      expect(s.col, 1);
      await w.pump(const Duration(seconds: 8));
      expect(s.col, 1);
      expect(log.where((e) => e.method == 'open'), isEmpty);
      s.press('up');
      expect(s.onFeature, isTrue);
      await w.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'selected card expands, vertical travel and immediate reversal keep visual order',
    (w) async {
      final s = await start(w, source: FixtureSource(count: 30));
      for (final k in ['search', 'down', 'right']) {
        s.press(k);
      }
      await w.pump();
      await w.pump(const Duration(milliseconds: 200));
      Rect rect(int index) => w.getRect(find.byKey(ValueKey('poster-$index')));
      expect(rect(1).width, greaterThan(rect(0).width * 2.6));
      expect(rect(0).right, lessThan(rect(1).left));
      expect(find.byKey(const ValueKey('poster-focus')), findsOneWidget);
      final firstY = rect(7).top;
      Future<void> begin(String key) async {
        s.press(key);
        await w.pump();
        await w.pump();
      }

      await begin('down');
      await w.pump(const Duration(milliseconds: 50));
      final mid = rect(7).top;
      expect(mid, lessThan(firstY));
      await w.pump(const Duration(milliseconds: 180));
      final end = rect(7).top;
      expect(end, lessThan(mid));
      expect(rect(7).width, greaterThan(rect(6).width * 2.6));
      expect(s.col, 7);
      await begin('down');
      await w.pump(const Duration(milliseconds: 40));
      final rising = rect(7).top;
      expect(rising, lessThan(end));
      await begin('up');
      await w.pump(const Duration(milliseconds: 55));
      expect(rect(7).top, greaterThan(rising));
      await w.pump(const Duration(milliseconds: 160));
      expect(rect(7).top, closeTo(end, .1));
      await begin('up');
      await w.pump(const Duration(milliseconds: 195));
      expect(rect(7).top, closeTo(firstY, .1));
      expect(s.col, 1);
      expect(find.byKey(const ValueKey('poster-focus')), findsOneWidget);
      await w.pumpWidget(const SizedBox());
    },
  );
  testWidgets('long series, first column shortcut, change line and resume', (
    w,
  ) async {
    final s = await start(w);
    s.press('ok');
    await w.pump();
    final episodes = List.generate(
      207,
      (i) => VodEpisode(name: '第${i + 1}集', url: '1'),
    );
    s.detail = VodDetail(
      item: s.detail!.item,
      sources: [
        for (final name in ['A', 'B']) PlayFrom(name: name, episodes: episodes),
      ],
    );
    for (int j = 0; j < 50; j++) s.press('down');
    expect(s.ep, 200);
    s.press('left');
    expect(s.zone, 0);
    s.press('ok');
    expect(s.ep, 200);
    s.press('up');
    expect(s.ep, 196);
    s.press('left');
    s.press('right');
    expect(s.line, 1);
    expect(s.ep, 196);
    s.press('down');
    expect(s.zone, 1);
    await w.pumpWidget(const SizedBox());
  });
  testWidgets(
    'scrolling past the hero stops hidden previews, returning rearms them',
    (w) async {
      final s = await start(w);
      for (int i = 0; i < 3; i++) s.press('right');
      final before = s.current;
      await w.pump(const Duration(milliseconds: 1400));
      expect(log.last.method, 'open');
      s.press('down');
      await w.pump();
      expect(s.current, before);
      expect(log.where((call) => call.method != 'cue').last.method, 'close');
      expect(log.last.method, 'cue');
      await w.pump(const Duration(milliseconds: 1300));
      expect(log.where((e) => e.method == 'open').length, 1);
      await w.pump(const Duration(milliseconds: 100));
      expect(log.where((e) => e.method == 'open').length, 1);
      s.press('up');
      await w.pump(const Duration(milliseconds: 1400));
      expect(log.where((e) => e.method == 'open').length, 2);
      await w.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'last saved item removed from last shelf keeps navigation valid',
    (w) async {
      final s = await start(w);
      void keys(String seq) => seq.split(' ').forEach(s.press);

      keys('ok');
      await w.pump();
      keys('up up ok back up right right right down');
      expect(s.page, 4);
      expect(s.shelves[s.row].label, '我的列表');
      expect(s.cards, hasLength(1));
      keys('ok');
      await w.pump();
      keys('up up ok back');
      expect(s.saved, isEmpty);
      expect(s.row, lessThan(s.shelves.length));
      expect(s.current, isNull);
      await w.pump();
      expect(find.text('列表为空'), findsOneWidget);
      keys('up left left left down');
      expect(s.page, 1);
      expect(s.current, isNotNull);
      await w.pumpWidget(const SizedBox());
    },
  );
  testWidgets('background pause and autoplay obey settings', (w) async {
    final s = await start(w);
    s.press('ok');
    await w.pump();
    s.press('ok');
    await w.pump();
    await s.event(const MethodCall('active', false));
    expect(s.running, false);
    await s.event(const MethodCall('active', true));
    expect(s.running, false);
    s.press('play');
    await s.event(MethodCall('end', s.token));
    await w.pump();
    expect(s.liveEp, 1);
    s.auto = false;
    await s.event(MethodCall('end', s.token));
    await w.pump();
    expect(s.screen, Screen.detail);
    expect(s.ep, 1);
    await w.pumpWidget(const SizedBox());
  });
  testWidgets('settings opens source and cancels editing', (w) async {
    final s = await start(w);
    s.press('up');
    for (int i = 1; i < settingsPage; i++) s.press('right');
    s.press('ok');
    s.press('ok');
    await w.pump();
    expect(s.screen, Screen.source);
    s.press('ok');
    await w.pump();
    expect(s.modal, false);
    s.press('back');
    expect(s.page, settingsPage);
    await w.pumpWidget(const SizedBox());
  });
  testWidgets(
    'basic settings, no preview when disabled, only advanced info expands',
    (w) async {
      final s = await start(w);
      for (final k in 'up right right right right right ok down ok'.split(
        ' ',
      )) {
        s.press(k);
      }
      expect(s.page, settingsPage);
      expect(s.preview, false);
      for (final k in 'down down down down ok down ok'.split(' ')) {
        s.press(k);
      }
      await w.pump();
      expect(s.screen, Screen.about);
      await w.pumpWidget(const SizedBox());
    },
  );
}
