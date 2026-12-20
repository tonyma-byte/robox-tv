import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/catalog.dart';
import 'package:robox_tv/main.dart';
import 'package:robox_tv/qr.dart';
import 'fixture.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final pill = find.byKey(const ValueKey('tv-toast'));
  setUp(() {
    messenger.setMockMethodCallHandler(
      tv,
      (call) async => switch (call.method) {
        'read' => '{"preview":false}',
        'saveSubscriptions' => true,
        'qr' => false,
        _ => null,
      },
    );
  });
  tearDown(() => messenger.setMockMethodCallHandler(tv, null));

  Future<TvState> boot(WidgetTester w) async {
    w.view.physicalSize = const Size(1920, 1080);
    w.view.devicePixelRatio = 2;
    addTearDown(w.view.resetPhysicalSize);
    addTearDown(w.view.resetDevicePixelRatio);
    await w.pumpWidget(const MaterialApp(home: Television()));
    await w.pump();
    final s = w.state<TvState>(find.byType(Television));
    await s.acceptLibrary(FixtureSource().library);
    await w.pump();
    return s;
  }

  testWidgets('feedback replaces in place, expires and keeps focus', (w) async {
    final s = await boot(w);
    s.press('down');
    s.press('ok');
    await w.pump();
    s.press('up');
    s.press('up');
    s.press('ok');
    await w.pump();
    await w.pump(const Duration(milliseconds: 150));
    expect(s.zone, -1);
    expect(find.text('已加入我的列表'), findsOneWidget);
    expect(w.getRect(pill).overlaps(w.getRect(find.text('我的列表'))), isFalse);
    await w.pump(const Duration(seconds: 1));
    s.press('ok');
    await w.pump();
    expect(pill, findsOneWidget);
    expect(find.text('已加入我的列表'), findsNothing);
    expect(find.text('已移出我的列表'), findsOneWidget);
    await w.pump(const Duration(seconds: 1));
    expect(pill, findsOneWidget);
    await w.pump(const Duration(seconds: 1));
    await w.pump(const Duration(milliseconds: 150));
    expect(pill, findsNothing);
    expect(s.zone, -1);
    await w.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('error avoids navigation and never stacks on fade-out', (
    w,
  ) async {
    final s = await boot(w);
    s.say('未能保存订阅');
    await w.pump();
    await w.pump(const Duration(milliseconds: 1700));
    expect(
      w.getRect(pill).top,
      greaterThan(w.getRect(find.byKey(const ValueKey('nav-pill'))).bottom),
    );
    expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
    s.say('直播连接失败，地址已保留');
    await w.pump();
    expect(pill, findsOneWidget);
    expect(find.text('未能保存订阅'), findsNothing);
    expect(s.topFocus, isTrue);
    await w.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('playback controls and speed use one feedback layer', (w) async {
    final s = await boot(w);
    s.press('down');
    s.press('ok');
    await w.pump();
    s.press('ok');
    await w.pump();
    await s.event(MethodCall('ready', [s.token, -2, 1920, 1080, 60000]));
    await s.event(MethodCall('render', s.token));
    s.press('prev');
    await w.pump();
    expect(find.text('已是第一集'), findsOneWidget);
    expect(
      w.getRect(pill).bottom,
      lessThan(w.getRect(find.byType(LinearProgressIndicator)).top),
    );
    s.press('rightDown');
    await w.pump(const Duration(milliseconds: 520));
    expect(find.text('2×'), findsOneWidget);
    expect(find.text('已是第一集'), findsNothing);
    expect(pill, findsOneWidget);
    s.press('rightUp');
    s.press('stop');
    await w.pump();
    await w.pump(const Duration(milliseconds: 160));
    expect(pill, findsNothing);
    await w.pumpWidget(const SizedBox.shrink());
  });

  test('closing a scan does not emit a redundant message', () async {
    final drive = Source('网盘', 'csp_MyDriveGuard', type: 3);
    expect(await runScanAction(drive, 'LoginShow'), isEmpty);
  });
}
