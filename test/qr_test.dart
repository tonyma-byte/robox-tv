import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/catalog.dart';
import 'package:robox_tv/qr.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];
  final drive = Source('我的云盘', 'csp_MyDriveGuard', type: 3, key: 'drive');
  bool confirmed = false;
  Object? reply;
  setUp(() {
    calls.clear();
    confirmed = false;
    reply = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(tv, (call) async {
      calls.add(call);
      if (call.method == 'qr') return confirmed;
      if (call.method == 'csp') return jsonEncode(reply);
      throw MissingPluginException();
    });
  });
  tearDown(
    () => binding.defaultBinaryMessenger.setMockMethodCallHandler(tv, null),
  );

  QrRequired challenge(Map<String, dynamic> data) {
    try {
      checkQrResponse(data);
    } on QrRequired catch (e) {
      return e;
    }
    fail('Expected an interactive authorization challenge');
  }

  test('QR payloads are recognized without starting a background login', () {
    final e = challenge({
      'data': {
        'qr_code': {'url': 'https://example.invalid/login?mock=only'},
      },
    });
    expect(e.kind, 'link');
    expect(e.value, 'https://example.invalid/login?mock=only');
    expect(e.toString(), isNot(contains('mock')));
    expect(friendly(e), isNot(contains('mock')));
    expect(
      challenge({'qrUrl': 'https://example.invalid/a.png?x=1'}).kind,
      'image',
    );
    expect(
      challenge({'qrImage': 'https://example.invalid/picture'}).kind,
      'image',
    );
    expect(challenge({'qr': 'data:image/png;base64,AA=='}).kind, 'base64');
    expect(
      challenge({
        'list': [
          {'vod_name': '请扫码登录', 'vod_pic': 'https://example.invalid/mock.png'},
        ],
      }).kind,
      'image',
    );
    expect(
      challenge({
        'msg': '请扫码登录',
        'url': 'https://example.invalid/normal_video.mp4',
      }).kind,
      'picker',
    );
    expect(calls, isEmpty);
  });

  test('ordinary playback, share and unsafe URLs are not QR codes', () {
    for (final raw in [
      'javascript:foo()',
      'file:///tmp/demo',
      'http://example.invalid/',
      'https://name:secret@example.invalid/abc',
      'data:text/html;base64,AA==',
    ]) {
      checkQrResponse({'qrcode': raw});
    }
    checkQrResponse({'url': 'https://example.invalid/video.mp4'});
    checkQrResponse({
      'web': {'url': 'https://example.invalid/config'},
    });
    checkQrResponse({
      'list': [
        {'vod_name': '扫码', 'vod_pic': 'a.png'},
      ],
    });
    expect(calls, isEmpty);
  });

  test(
    'only subscription scan actions are selectable, never cookie imports',
    () async {
      final actions = drive.list({
        'list': [
          {'vod_name': 'A', 'action': 'quark_scan'},
          {'vod_name': 'B', 'vod_action': 'drive_uc_scan'},
          {'vod_name': '登入自己网盘', 'action': 'LoginShow'},
          {'vod_name': '清除', 'action': 'quarkClean'},
          {'vod_name': 'C', 'action': 'quark_import'},
          {'vod_name': 'D', 'action': 'quark_logout'},
        ],
      });
      expect(actions.map((f) => f.item.action), [
        'quark_scan',
        'drive_uc_scan',
        'LoginShow',
      ]);
      await runScanAction(drive, 'drive_import');
      await runScanAction(drive, 'clear_scan');
      await runScanAction(drive, 'scan_logout');
      expect(calls, isEmpty);
      await runScanAction(drive, actions.first.item.action!);
      expect(calls.single.method, 'qr');
      expect(calls.single.arguments['action'], 'quark_scan');
      expect(calls.single.arguments['key'], 'drive');
    },
  );

  test(
    'player login response uses only current subscription, retry is opt-in',
    () async {
      final line = PlayFrom(
        name: '网盘',
        episodes: [VodEpisode(name: '1', url: 'clip')],
      );
      reply = {'url': '', 'parse': 1, 'msg': '还没有配置百度网盘 Cookie'};
      await expectLater(drive.resolve(line, 0), throwsA(isA<QrRequired>()));
      expect(calls.map((e) => e.method), ['csp']);
      final e = challenge({'msg': '登录已过期，请扫码'});
      expect(await showQr(e), isFalse);
      expect(calls.length, 1);
      expect(await showQr(e, [drive]), isFalse);
      expect(calls.last.arguments['kind'], 'picker');
      expect(calls.last.arguments['site'], 'csp_MyDriveGuard');
      confirmed = true;
      expect(await showQr(e, [drive]), isTrue);
    },
  );

  test('direct QR is forwarded only on explicit interaction', () async {
    final e = challenge({'login_url': 'https://example.invalid/mock'});
    expect(calls, isEmpty);
    expect(await showQr(e), isFalse);
    expect(calls.single.arguments, {'kind': 'link', 'value': e.value});
  });

  test(
    'drive playback uses the foreground first and matches numbered files',
    () {
      final s = Source('站点', 'csp_WoGGGuard', type: 3);
      const driveLine = PlayFrom(
        name: '夸父原1',
        episodes: [VodEpisode(name: '[1.63GB] 更15 【字幕】E01.mkv', url: 'id1')],
      );
      const direct = PlayFrom(
        name: '专线',
        episodes: [
          VodEpisode(name: '第2集', url: '2'),
          VodEpisode(name: '第1集', url: '1'),
        ],
      );
      expect(s.drivePlayback(driveLine, 0)?.flag, '夸父原1');
      expect(s.drivePlayback(direct, 0), isNull);
      expect(matchingEpisode(driveLine, 0, direct), 1);
      expect(calls, isEmpty);
    },
  );

  test(
    'a native drive challenge retries the exact site, flag and episode',
    () async {
      final site = Source('影片', 'csp_WoGGGuard', type: 3, key: 'vod');
      const line = PlayFrom(
        name: '夸父原',
        episodes: [VodEpisode(name: '正片', url: 'clip')],
      );
      reply = {'parse': 0, 'url': '', 'msg': '', 'errMsg': '未扫码登录无法观看'};
      try {
        await site.resolve(line, 0);
        fail('login required');
      } on QrRequired catch (e) {
        expect(calls.map((c) => c.method), ['csp']);
        expect(e.toString(), isNot(contains('clip')));
        await showQr(e, [site, drive]);
        expect(calls.last.arguments, {
          'kind': 'play',
          'site': site.api,
          'key': 'vod',
          'ext': '',
          'action': '夸父原',
          'value': 'clip',
          'driveKey': 'drive',
          'driveExt': '',
        });
      }
    },
  );
}
