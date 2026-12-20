import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/catalog.dart';
import 'package:robox_tv/main.dart';

void main() {
  test(
    'fresh install has no subscription and accepts no numeric shortcuts',
    () {
      expect(SubscriptionPrefs().primary, isEmpty);
      for (final value in ['', '123456', 'file:///tv', 'https://a@host/']) {
        expect(() => cleanUrl(value), throwsA(isA<Issue>()));
      }
    },
  );

  test('only HTTP CMS entries are selectable in a mixed subscription', () {
    final sites = [
      {'type': 3, 'api': 'csp_TestGuard'},
      {'type': 1, 'api': 'httpFake'},
      {'type': 4, 'api': 'file:///tv'},
      {'type': 4, 'api': 'https://cms.invalid/list'},
    ];
    final library = Library.fromJson('https://test.invalid', {'sites': sites});
    expect(library.sources.single.api, 'https://cms.invalid/list');
    expect(
      () => Library.fromJson('https://test.invalid', {
        'sites': sites.take(3).toList(),
      }),
      throwsA(isA<Issue>()),
    );
  });
}
