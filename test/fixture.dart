import 'package:robox_tv/catalog.dart';

/// An in-memory subscription. Only the transport is replaced, so widget tests
/// exercise the normal catalog, search, detail and playback parsing paths.
class FixtureSource extends Source {
  FixtureSource({
    this.count = 8,
    bool categories = false,
    this.poster,
    this.backdrop,
  }) : withCategories = categories,
       super('测试订阅', 'https://catalog.invalid/fixture');

  final int count;
  final String Function(int)? poster;
  final String Function(int)? backdrop;
  final bool withCategories;
  final searches = <String>[];

  Library get library => Library([this], 1, api);

  Json _card(int i) => {
    'vod_id': 'fixture-$i',
    'vod_name': i == 0 ? '测试星盘' : '测试节目$i',
    if (poster != null) 'vod_pic': poster!(i),
    if (backdrop != null) 'vod_backdrop': backdrop!(i),
    'vod_year': '2025',
    if (!withCategories) 'type_name': i < 4 ? '剧集' : '电影',
  };

  @override
  Future<Json> run(String op, [String arg = '', String flag = '']) async {
    switch (op) {
      case 'home':
        return {
          'list': List.generate(count, _card),
          if (withCategories)
            'class': [
              {'type_id': '1', 'type_name': '热播韩剧'},
              {'type_id': '2', 'type_name': '动漫'},
              {'type_id': '3', 'type_name': '经典港片'},
            ],
        };
      case 'classes':
        return {'class': []};
      case 'category':
        return {
          'pagecount': 1,
          'list': [_card(int.parse(arg))],
        };
      case 'detail':
        final i = int.parse(arg.split('-').last);
        final episodes = i == 0
            ? 3
            : i == 2
            ? 2
            : 1;
        return {
          'list': [
            {
              ..._card(i),
              'vod_play_from': '测试线路',
              'vod_play_url': [
                for (var n = 1; n <= episodes; n++)
                  '第$n集\$https://media.invalid/$arg/$n.m3u8',
              ].join('#'),
            },
          ],
        };
      case 'search':
        searches.add(arg);
        return {
          'list': [
            for (final card in List.generate(count, _card))
              if ((card['vod_name'] as String).contains(arg)) card,
          ],
        };
      default:
        throw StateError('Unexpected fixture operation $op');
    }
  }
}
