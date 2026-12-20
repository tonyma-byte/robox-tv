import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/catalog.dart';
import 'package:robox_tv/live.dart';
import 'package:robox_tv/main.dart';

import 'fixture.dart';

const _vod = 'https://catalog.invalid/vod';
const _other = 'https://catalog.invalid/replacement';
const _live = 'https://live.invalid/playlist';

// Use a real loopback socket only for the TV upload page. Subscription loads
// still go through _Session's in-memory fixtures.
class _Loopback extends HttpOverrides {}

Future<(int, String)> _send(Uri uri, [String? value, String? origin]) async {
  expect(uri.host, '127.0.0.1');
  final client = _Loopback().createHttpClient(null)
    ..findProxy = (_) => 'DIRECT';
  try {
    final req = await client.openUrl(value == null ? 'GET' : 'POST', uri);
    if (value != null) {
      final body = 'url=${Uri.encodeQueryComponent(value)}';
      req.headers.set('origin', origin ?? uri.origin);
      req.headers.set('content-type', 'application/x-www-form-urlencoded');
      req.contentLength = body.length;
      req.write(body);
    }
    final response = await req.close();
    return (response.statusCode, await response.transform(utf8.decoder).join());
  } finally {
    client.close(force: true);
  }
}

class _Station extends FixtureSource {
  final String code;
  _Station(this.code);

  @override
  String get key => code;
  @override
  String get name => '测试站$code';
}

class _DelayedStation extends FixtureSource {
  final ready = Completer<void>();

  @override
  Future<Json> run(String op, [String arg = '', String flag = '']) async {
    if (op == 'home') await ready.future;
    return super.run(op, arg, flag);
  }
}

LiveSource _channels(String name, String url) => LiveSource(
  name,
  url,
  groups: {
    '测试分组': [
      (
        name: name,
        lines: [
          (url: '$url/stream.m3u8', headers: {'Referer': 'fixture-header'}),
        ],
      ),
    ],
  },
);

Library _mixed(String url) => Library(
  [FixtureSource()],
  1,
  url,
  liveSources: [_channels('内置频道', '$url/bundled')],
);

Library _independent() =>
    Library([], 0, _live, liveSources: [_channels('独立频道', _live)]);

// Only this mock storage survives a new Television instance. Each load
// constructs fresh sources, including the simulated restart path.
class _Session {
  final WidgetTester tester;
  _Session(this.tester);

  String? stored, input;
  String? ip;
  late Uri link;
  String history = '{}';
  bool writable = true;
  final requests = <String>[];
  final writes = <String>[];
  final handlers = <String, FutureOr<Library> Function()>{
    _vod: () => _mixed(_vod),
    _live: _independent,
    _other: () => _mixed(_other),
  };

  Json get prefs => jsonDecode(stored!) as Json;

  Future<dynamic> platform(MethodCall call) async {
    switch (call.method) {
      case 'read':
        return history;
      case 'save':
        history = call.arguments as String;
        return null;
      case 'observeFrames':
        return false;
      case 'readSubscriptions':
        return stored;
      case 'saveSubscriptions':
        writes.add(call.arguments as String);
        if (writable) stored = writes.last;
        return writable;
      case 'address':
        return input;
      case 'lanAddress':
        return ip;
      case 'setupQr':
        link = Uri.parse(call.arguments as String);
        return base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        );
      default:
        return null;
    }
  }

  Future<Library> load(String url) async {
    requests.add(url);
    return handlers[url]!();
  }

  Future<TvState> boot() async {
    await tester.pumpWidget(const SizedBox.shrink());
    requests.clear();
    await tester.pumpWidget(MaterialApp(home: Television(loadLibrary: load)));
    await tester.pump();
    return tester.state<TvState>(find.byType(Television));
  }

  Future<void> keys(TvState s, String sequence) async {
    for (final key in sequence.split(' ')) {
      s.press(key);
    }
    await tester.pump();
  }

  Future<void> edit(TvState s, String? next) async {
    input = next;
    expect(s.screen, Screen.source);
    expect(s.siteRow, 0);
    await keys(s, 'ok');
  }
}

void scenario(String name, Future<void> Function(_Session) run) {
  testWidgets(name, (tester) async {
    final session = _Session(tester);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tv, session.platform);
    try {
      await run(session);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      messenger.setMockMethodCallHandler(tv, null);
    }
  });
}

void main() {
  scenario('no LAN leaves manual entry available on first launch', (t) async {
    final s = await t.boot();
    expect(find.text('扫码配置'), findsOneWidget);
    await t.keys(s, 'right ok');
    expect(find.text('未连接局域网'), findsOneWidget);
    expect(s.phone, isNull);
    await t.keys(s, 'left');
    await t.edit(s, _vod);
    expect(s.address, _vod);
  });

  scenario('first phone setup fills the QR area and restores VOD on restart', (
    t,
  ) async {
    final s = await t.boot();
    t.ip = '127.0.0.1';
    await t.tester.runAsync(s.startPhoneSetup);
    await t.tester.pump();
    final qr = find.byType(Image);
    expect(t.tester.widget<Image>(qr).fit, BoxFit.contain);
    expect(t.tester.getSize(qr), const Size.square(280));
    await t.tester.runAsync(() async {
      expect((await _send(t.link, _vod)).$2, contains('已发送到电视'));
    });
    expect(s.screen, Screen.browse);
    expect(s.items, isNotEmpty);
    expect((await t.boot()).address, _vod);
  });

  scenario('phone retry keeps the old VOD, saves live and closes the link', (
    t,
  ) async {
    final s = await t.boot();
    await t.edit(s, _vod);
    s.go(settingsPage);
    await t.keys(s, 'ok right');
    expect(s.phoneAction, isTrue);
    t.ip = '127.0.0.1';
    t.handlers[_other] = () => throw Issue('连接失败');
    await t.tester.runAsync(() async {
      await s.startPhoneSetup();
      final link = t.link;
      final html = (await _send(link)).$2;
      expect(html, contains('发送到电视'));
      expect(html, isNot(contains(_vod)));
      expect((await _send(link.replace(path: '/wrong'), _live)).$1, 404);
      expect((await _send(link, _live, 'https://other.invalid')).$1, 404);
      expect((await _send(link, 'file:///tmp/feed')).$1, 400);
      expect((await _send(link, '123456')).$1, 400);
      expect(t.requests, [_vod]);
      expect((await _send(link, _other)).$2, contains('请检查订阅地址'));
      expect(t.writes, hasLength(1));
      expect(s.address, _vod);
      expect((await _send(link, _live)).$2, contains('已发送到电视'));
      expect(s.phone, isNull);
      expect(s.page, livePage);
      expect(t.prefs['vod'], _vod);
      expect(t.prefs['live'], _live);
      await expectLater(_send(link), throwsA(isA<SocketException>()));
    });
    expect((await t.boot()).address, _live);
  });

  scenario(
    'only one submission at a time and back cancels pending validation',
    (t) async {
      final s = await t.boot();
      t.ip = '127.0.0.1';
      await t.tester.runAsync(() async {
        final loading = Completer<Library>(), started = Completer<void>();
        t.handlers[_vod] = () {
          started.complete();
          return loading.future;
        };
        await s.startPhoneSetup();
        final first = t.link;
        final pending = _send(
          first,
          _vod,
        ).then<void>((_) {}, onError: (Object _) {});
        await started.future.timeout(const Duration(seconds: 3));
        expect((await _send(first, _other)).$1, 409);
        s.press('back');
        loading.complete(_mixed(_vod));
        await pending;
        expect(s.address, isEmpty);
        expect(t.writes, isEmpty);
        await s.startPhoneSetup();
        expect(t.link.path, isNot(first.path));
        await s.event(const MethodCall('active', false));
        expect(s.phone, isNull);
        await expectLater(_send(t.link), throwsA(isA<SocketException>()));
      });
    },
  );

  scenario('first boot, canceled input, successful save and fresh restart', (
    t,
  ) async {
    final s = await t.boot();
    expect(s.screen, Screen.source);
    expect(find.text('输入订阅地址'), findsOneWidget);
    expect(s.items, isEmpty);
    await t.edit(s, null);
    expect(s.modal, isFalse);
    expect(t.requests, isEmpty);
    expect(t.writes, isEmpty);

    await t.edit(s, '  $_vod  ');
    expect(s.screen, Screen.browse);
    expect(s.page, 1);
    expect(s.source, isNotNull);
    expect(s.items, isNotEmpty);
    expect(t.requests, [_vod]);
    expect(t.prefs, {
      'vod': _vod,
      'site': 'name:测试订阅',
      'live': '',
      'startLive': false,
    });

    final restarted = await t.boot();
    expect(t.requests, [_vod]);
    expect(restarted.screen, Screen.browse);
    expect(restarted.current!.id, s.items.first.id);
    expect(restarted.source, isNot(same(s.source)));
    expect(t.writes, hasLength(1));
  });

  scenario('manual source selection survives a changed site order', (t) async {
    var keys = ['a', 'b'];
    t.handlers[_vod] = () =>
        Library(keys.map(_Station.new).toList(), keys.length, _vod);
    final s = await t.boot();
    await t.edit(s, _vod);
    expect(s.source!.key, 'a');
    s.go(settingsPage);
    await t.keys(s, 'ok down down down ok');
    expect(s.screen, Screen.browse);
    expect(s.source!.key, 'b');
    expect(t.prefs['site'], 'key:b');
    keys = ['c', 'a', 'b'];
    final restarted = await t.boot();
    expect(restarted.source!.key, 'b');
    expect(restarted.siteRow, restarted.siteOffset + 2);
    expect(t.writes, hasLength(2));
  });

  scenario(
    'failed document, empty catalog and empty live feed keep the working subscription',
    (t) async {
      final s = await t.boot();
      await t.edit(s, _vod);
      final prior = s.source;
      final stored = t.stored;
      s.go(settingsPage);
      await t.keys(s, 'ok');
      for (final load in <Library Function()>[
        () => throw Issue('连接失败'),
        () => Library([FixtureSource(count: 0)], 1, _other),
        () => Library([], 0, _other),
      ]) {
        t.handlers[_other] = load;
        await t.edit(s, _other);
        expect(s.warning, isNotEmpty);
        expect(s.busy, isFalse);
        expect(s.address, _vod);
        expect(s.source, same(prior));
        expect(t.stored, stored);
        expect(t.writes, hasLength(1));
      }
      expect(t.requests, [_vod, _other, _other, _other]);
      await t.keys(s, 'back');
      expect(s.screen, Screen.browse);
      final restarted = await t.boot();
      expect(restarted.address, _vod);
      expect(t.requests, [_vod]);
    },
  );

  scenario('search-only favorites survive restart within their own feed', (
    t,
  ) async {
    final s = await t.boot();
    await t.edit(s, _vod);
    s.go(0);
    s.term = '远程';
    s.results = [
      Film(
        const VodItem(
          id: 'fixture-99',
          name: '远程',
          pic: 'https://image.invalid/a@Cookie=private',
          siteKey: '测试订阅',
        ),
      ),
    ];
    await t.keys(s, 'down ok');
    await t.keys(s, 'up up ok back');
    expect(t.history, isNot(contains('private')));
    final again = await t.boot();
    again.go(4);
    expect(again.current?.name, '远程');
    await again.acceptLibrary(_mixed(_other));
    again.go(4);
    expect(again.cards, isEmpty);
  });

  scenario('offline restart keeps the saved address and OK retries it', (
    t,
  ) async {
    final s = await t.boot();
    await t.edit(s, _vod);
    final stored = t.stored;
    t.handlers[_vod] = () => throw Issue('断网');
    final offline = await t.boot();
    expect(offline.screen, Screen.source);
    expect(offline.busy, isFalse);
    expect(offline.warning, contains('地址已保留'));
    expect(find.text('重试'), findsOneWidget);
    expect(offline.siteRow, 1);
    expect(offline.address, _vod);
    expect(t.stored, stored);
    t.handlers[_vod] = () => _mixed(_vod);
    await t.keys(offline, 'ok');
    expect(t.requests, [_vod, _vod]);
    expect(offline.screen, Screen.browse);
    expect(offline.items, isNotEmpty);
    expect(offline.warning, isEmpty);
    expect(t.writes, hasLength(1));
  });

  scenario(
    'cancel at either document or home request does not attach a late source',
    (t) async {
      final s = await t.boot();
      final response = Completer<Library>();
      t.handlers[_other] = () => response.future;
      await t.edit(s, _other);
      expect(s.busy, isTrue);
      await t.keys(s, 'back');
      expect(s.busy, isFalse);
      response.complete(_mixed(_other));
      await t.tester.pump();
      expect(s.source, isNull);
      expect(t.stored, isNull);

      final delayed = _DelayedStation();
      t.handlers[_other] = () => Library([delayed], 1, _other);
      await t.edit(s, _other);
      expect(s.busy, isTrue);
      await t.keys(s, 'back');
      await t.edit(s, _vod);
      delayed.ready.complete();
      await t.tester.pump();
      expect(s.address, _vod);
      expect(s.source, isNot(same(delayed)));
      expect(t.prefs['vod'], _vod);
      expect(t.writes, hasLength(1));
    },
  );

  scenario('independent live and VOD restore lazily in both startup orders', (
    t,
  ) async {
    final s = await t.boot();
    await t.edit(s, _vod);
    final priorSite = s.source;
    await s.connect(_live);
    expect(s.source, same(priorSite));
    expect(s.page, livePage);
    expect(s.live.sourceCount, 2);
    expect(t.prefs, {
      'vod': _vod,
      'site': 'name:测试订阅',
      'live': _live,
      'startLive': true,
    });
    final first = await t.boot();
    expect(t.requests, [_live]);
    expect(first.page, livePage);
    expect(first.source, isNull);
    expect(first.live.current.name, '独立频道');
    first.go(1, focusNav: true);
    await t.tester.pump();
    expect(t.requests, [_live, _vod]);
    expect(first.source, isNotNull);
    expect(first.topFocus, isTrue);
    expect(first.live.sourceCount, 2);
    expect(first.address, _live);
    expect(t.writes, hasLength(2));

    await first.connect(_other);
    expect(first.live.sources.map((v) => v.url), contains(_live));
    expect(t.prefs['startLive'], false);
    expect(t.prefs['live'], _live);
    expect(t.prefs['vod'], _other);

    final second = await t.boot();
    expect(t.requests, [_other]);
    expect(second.page, 1);
    expect(second.live.sourceCount, 1);
    second.go(livePage, focusNav: true);
    await t.tester.pump();
    expect(t.requests, [_other, _live]);
    expect(second.page, livePage);
    expect(second.topFocus, isTrue);
    expect(
      second.live.channels.map((v) => v.name),
      containsAll(['内置频道', '独立频道']),
    );
    expect(second.address, _other);
    expect(t.writes, hasLength(3));
  });

  scenario('late VOD restore preserves a live channel already in focus', (
    t,
  ) async {
    final s = await t.boot();
    await t.edit(s, _vod);
    await s.connect(_live);
    final delayed = Completer<Library>();
    t.handlers[_vod] = () => delayed.future;
    final restored = await t.boot();
    await t.keys(restored, 'up left right down down right');
    expect(t.requests, [_live, _vod]);
    expect(restored.page, livePage);
    expect(restored.live.zone, LiveZone.channels);
    expect(restored.live.current.name, '独立频道');
    delayed.complete(_mixed(_vod));
    await t.tester.pump();
    expect(restored.page, livePage);
    expect(restored.live.zone, LiveZone.channels);
    expect(restored.live.current.name, '独立频道');
    expect(restored.address, _live);
    await t.keys(restored, 'back left');
    expect(restored.source, isNotNull);
    expect(restored.live.sourceCount, 2);
    expect(t.writes, hasLength(2));
  });

  scenario('late independent feed preserves the selected embedded channel', (
    t,
  ) async {
    final s = await t.boot();
    await t.edit(s, _live);
    await s.connect(_vod);
    final delayed = Completer<Library>();
    t.handlers[_live] = () => delayed.future;
    final restored = await t.boot();
    await t.keys(restored, 'up right right right right down down right');
    expect(t.requests, [_vod, _live]);
    expect(restored.page, livePage);
    expect(restored.live.zone, LiveZone.channels);
    expect(restored.live.current.name, '内置频道');
    delayed.complete(_independent());
    await t.tester.pump();
    expect(restored.page, livePage);
    expect(restored.live.zone, LiveZone.channels);
    expect(restored.live.current.name, '内置频道');
    expect(restored.address, _vod);
    await t.keys(restored, 'back left right');
    expect(restored.live.sourceCount, 2);
    expect(t.writes, hasLength(2));
  });

  scenario(
    'a rejected storage write leaves the last successful subscription on disk',
    (t) async {
      final s = await t.boot();
      await t.edit(s, _vod);
      t.writable = false;
      await s.connect(_other);
      expect(s.hint, contains('未能保存'));
      expect(t.prefs['vod'], _vod);
      final restarted = await t.boot();
      expect(t.requests, [_vod]);
      expect(restarted.address, _vod);
    },
  );
}
