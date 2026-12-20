import 'dart:async' show Completer, TimeoutException;
import 'dart:collection' show Queue;
import 'dart:convert';
import 'dart:io';
import 'core/api/detail_lookup_title.dart';
import 'core/api/search_result_ranking.dart';
import 'package:flutter/services.dart';
import 'core/api/models/vod_models.dart';
import 'core/net/ascii_url.dart';
import 'core/net/poster_source.dart';
import 'core/config/lenient_json.dart';
import 'live.dart';
import 'qr.dart';
export 'core/api/models/vod_models.dart';
part 'catalog_feed.dart';

const tv = MethodChannel('robox/tv');
typedef Json = Map<String, dynamic>;
typedef Media = ({String url, Map<String, String> headers});

class Issue implements Exception {
  final String text;
  Issue(this.text);
}

class Film {
  final VodItem item;
  final String backdrop;
  final bool byName;
  Film(this.item, {this.backdrop = '', this.byName = false});
  String get name => item.name;
  // Keep enough to reopen a search result, without cookies or playback data.
  late final Json bookmark = {
    'id': item.id,
    'name': name,
    'site_key': item.siteKey,
    'site_name': item.siteName,
    'year': item.year,
    'type': item.typeName,
    'douban_id': item.doubanId,
    'pic': PosterSource.parse(item.pic).url,
    if (backdrop.isNotEmpty) 'wide': PosterSource.parse(backdrop).url,
    if (byName) 'byName': true,
  };
  late final String id = _id();
  String _id() {
    final fallback = item.year == null && item.doubanId == null
        ? name
        : jsonEncode([name, item.year, item.doubanId]);
    return '${item.siteKey ?? "vod"}:${item.id.isEmpty ? fallback : item.id}';
  }

  String get desc => (item.content ?? '')
      .replaceAll(RegExp(r'<[^>]*>|&nbsp;|\s+'), ' ')
      .trim();
  String get meta => [item.year, item.typeName, item.remarks]
      .whereType<String>()
      .where((s) => s.trim().isNotEmpty && s != '0')
      .join('    ');
}

String cleanUrl(String input) {
  final url = AsciiUrl.toAsciiHost(input.trim());
  final u = Uri.tryParse(url);
  if (u == null ||
      !['http', 'https'].contains(u.scheme) ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty)
    throw Issue('地址需以 http:// 或 https:// 开头');
  return url;
}

Json decodeFeed(List<int> bytes) {
  if (bytes.length > 4194304) throw Issue('接口响应过大');
  var t = utf8.decode(bytes, allowMalformed: true).trim();
  final marker = RegExp(r'[A-Za-z0-9]{8}\*\*').firstMatch(t);
  if (marker != null && !t.startsWith('{')) t = t.substring(marker.end);
  if (!t.startsWith('{') && !t.startsWith('[')) {
    try {
      t = utf8.decode(base64Decode(t.replaceAll(RegExp(r'\s'), '')));
    } catch (_) {
      throw Issue('接口未返回可识别的片源数据');
    }
  }
  final j = LenientJson.tryParse(t);
  if (j is Map) return Json.from(j);
  throw Issue('未识别的接口格式');
}

Future<Json> getJson(String url, [Map<String, String> query = const {}]) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 7)
    ..userAgent = 'okhttp/4.12.0';
  try {
    var u = Uri.parse(cleanUrl(url));
    if (query.isNotEmpty)
      u = u.replace(queryParameters: {...u.queryParameters, ...query});
    final req = await client.getUrl(u);
    final response = await req.close().timeout(const Duration(seconds: 10));
    if (response.statusCode != 200)
      throw Issue('接口返回 HTTP ${response.statusCode}');
    final bytes = <int>[];
    await for (final b in response.timeout(const Duration(seconds: 8))) {
      bytes.addAll(b);
      if (bytes.length > 4194304) throw Issue('接口响应过大');
    }
    return decodeFeed(bytes);
  } finally {
    client.close(force: true);
  }
}

Film? matchingEdition(Film f, List<Film> hits) {
  String year(VodItem v) =>
      RegExp(r'(?:19|20)\d{2}').firstMatch(v.year ?? '')?.group(0) ?? '';
  String normalized(String title) =>
      title.toLowerCase().replaceAll(RegExp(r'\s'), '');
  final src = detailLookupTitle(f.name, year(f.item));
  if (src == null) return null;
  var rank = -1;
  Film? chosen;
  for (final hit in hits) {
    final row = hit.item;
    if (row.id.trim().isEmpty ||
        RegExp(
          '解说|速看|影评|预告|花絮|剪辑',
        ).hasMatch(row.name + ' ' + (row.typeName ?? '')))
      continue;
    final alt = detailLookupTitle(row.name, year(row));
    if (alt == null || normalized(src.title) != normalized(alt.title)) continue;
    final bothYears = src.year.isNotEmpty && alt.year.isNotEmpty;
    if (bothYears && src.year != alt.year) continue;
    final a = VodItem.validDoubanId(f.item.doubanId),
        b = VodItem.validDoubanId(row.doubanId);
    if (a != null && b != null && a != b) continue;
    if (f.item.siteKey != null &&
        f.item.siteKey == row.siteKey &&
        f.item.id.isNotEmpty &&
        f.item.id != row.id)
      continue;
    final score =
        (a != null && a == b ? 4 : 0) +
        (bothYears ? 2 : 0) +
        (f.name == hit.name ? 1 : 0);
    if (score > rank) {
      chosen = hit;
      rank = score;
    } else if (score == rank && chosen?.item.id != row.id) {
      chosen = null;
    }
  }
  return chosen;
}

// Some drive details omit the year but include it in the release name.
// Use a bracketed year only for one feature, never to change a known edition.
VodItem playbackTitle(VodItem card, VodItem detail, PlayFrom track) {
  final year = RegExp(
    r'(?:19|20)\d{2}',
  ).firstMatch('${card.year} ${detail.year}')?[0];
  final file = track.episodes.singleOrNull?.name ?? '';
  final release = RegExp(
    r'[（(【\[]((?:19|20)\d{2})[）)】\]]',
  ).firstMatch(file)?[1];
  return card.copyWith(
    year: year ?? release,
    typeName: card.typeName ?? detail.typeName,
    doubanId:
        VodItem.validDoubanId(card.doubanId) ??
        VodItem.validDoubanId(detail.doubanId),
  );
}

// A release may number the same episode as 03, EP3 or 第3集. Never
// switch by playlist index: some sites reverse the order or skip episodes.
int matchingEpisode(PlayFrom from, int at, PlayFrom to, {VodItem? title}) {
  final number = RegExp(r'^(?:第|ep?|episode)?0*(\d{1,4})(?:集|话|期)?$');
  final file = RegExp(
    r'(?:^|[^a-z0-9])(?:s(\d{1,2}))?(?:ep?|第)0*(\d{1,4})(?:集|话|期)?(?=$|[._ \-])',
  );
  String key(String name) {
    final raw = name.toLowerCase().trim();
    final s = raw.replaceAll(RegExp(r'\s+'), '');
    final n = number.firstMatch(s);
    if (n != null) return '1:${n[1]}';
    final match = file.firstMatch(raw);
    if (match != null) return '${int.parse(match[1] ?? "1")}:${match[2]}';
    if (RegExp(r'^(正片|高清|超清|蓝光|hd|bd|4k|1080p|720p)$').hasMatch(s)) return '正片';
    // Only bridge a movie filename and a generic "正片" when both are
    // single-feature lists from the matched edition. Never infer by position.
    if (title != null &&
        from.episodes.length == 1 &&
        to.episodes.length == 1 &&
        !RegExp(
          r'剧(?!情|场)|综艺|动漫|第.+季',
        ).hasMatch('${title.typeName}${title.name}') &&
        !RegExp(
          r'预告|花絮|解说|特辑|剪辑|试播|trailer|sample|第\d+[集期话]|s\d+e\d+',
        ).hasMatch(s)) {
      final movie = title.name.toLowerCase().replaceAll(RegExp(r'\s'), '');
      if (movie.isEmpty) return '';
      if (s == movie ||
          s == '立即播放($movie)' ||
          s == '立即播放（$movie）' ||
          RegExp(
            r'^(?:hd|bd)?(?:立即播放|播放|完整版|正片|国语|粤语|英语|韩语|日语|原声|中字)(?:中字|字幕|版)?$',
          ).hasMatch(s))
        return '正片';
      if (!RegExp(r'\.(mkv|mp4|avi|ts|mov|m4v)$').hasMatch(s)) return s;
      final year = RegExp(r'(?:19|20)\d{2}').firstMatch(title.year ?? '')?[0];
      final fileYear = RegExp(
        r'(?:^|\D)((?:19|20)\d{2})(?!\d)',
      ).firstMatch(raw)?[1];
      final quoted = RegExp(r'《([^》]+)》').firstMatch(s)?[1];
      if (year != null && fileYear != null && year != fileYear ||
          quoted != null && movie != quoted)
        return '';
      if (quoted == movie ||
          RegExp('${RegExp.escape(movie)}(?![0-9])').hasMatch(s) ||
          year != null &&
              year == fileYear &&
              !RegExp(r'[\u4e00-\u9fff]').hasMatch(s))
        return '正片';
    }
    return s;
  }

  final name = key(from.episodes[at].name);
  if (name.isEmpty ||
      from.episodes.where((e) => key(e.name) == name).length != 1)
    return -1;
  final index = to.episodes.indexWhere((e) => key(e.name) == name);
  return index >= 0 &&
          to.episodes.lastIndexWhere((e) => key(e.name) == name) == index
      ? index
      : -1;
}

class Source {
  final String name, api, ext, key;
  String get identity => key.isEmpty ? name : jsonEncode([key, name]);
  final int type;
  final bool search;
  // TVBox sites can select categories by name/ID or provide explicit records.
  final List<Object> categories;
  final List<Source> _members;
  bool get aggregate => _members.isNotEmpty;
  // The playlist provider supplies title metadata, not per-site video IDs.
  bool get _playlist => api == 'csp_DouDouGuard';
  bool get _personal => api == 'csp_MyDriveGuard';
  Source(
    this.name,
    this.api, {
    this.type = 1,
    this.ext = '',
    this.key = '',
    this.search = true,
    this.categories = const [],
  }) : _members = const [];
  Source._group(String url, List<Source> members)
    : name = '聚合片库',
      key = url,
      type = -1,
      api = '',
      ext = '',
      search = true,
      categories = const [],
      _members = List.unmodifiable(members);
  factory Source.parse(Map j) {
    final e = j['ext'];
    return Source(
      '${j["name"] ?? "未命名"}'.trim(),
      '${j["api"] ?? ""}'.trim(),
      type: int.tryParse('${j["type"]}') ?? 1,
      key: '${j["key"] ?? ""}',
      categories: j['categories'] is List
          ? List<Object>.unmodifiable(
              (j['categories'] as List).whereType<Object>(),
            )
          : const [],
      ext: e == null
          ? ''
          : e is String
          ? e
          : jsonEncode(e),
      search: !const {
        '0',
        'false',
      }.contains('${j["searchable"]}'.toLowerCase()),
    );
  }

  bool get csp => type == 3 && api.startsWith('csp_');
  bool get supported {
    if (aggregate) return true;
    if (type != 1 && type != 4) return false;
    final uri = Uri.tryParse(api);
    return uri != null &&
        const {'http', 'https'}.contains(uri.scheme) &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  Future<Json> run(String op, [String arg = '', String flag = '']) async {
    if (csp) {
      final s = await tv.invokeMethod<String>('csp', {
        'site': api,
        'key': key,
        'op': op,
        'arg': arg,
        'flag': flag,
        'ext': ext,
      });
      if (s == null || s.isEmpty) throw Issue('站点没有返回结果');
      return decodeFeed(utf8.encode(s));
    }
    if (op == 'categoryFilter') {
      final data = jsonDecode(flag) as Map;
      final options = Map<String, String>.from(data['filters'] as Map);
      return getJson(api, {
        'ac': 'detail',
        't': arg,
        'pg': '${data["page"]}',
        if (type == 4)
          'ext': base64Encode(utf8.encode(jsonEncode(options)))
        else
          ...options,
        if (ext.isNotEmpty) 'extend': ext,
      });
    }
    return getJson(api, {
      if (ext.isNotEmpty) 'extend': ext,
      if (op == 'home' && type == 4) 'filter': '1',
      if (op == 'classes') 'ac': 'list',
      if ((op == 'home' && type != 4) ||
          op == 'detail' ||
          op == 'category' ||
          (op == 'search' && type != 4))
        'ac': 'detail',
      if (op == 'search') 'wd': arg,
      if (op == 'detail') 'ids': arg,
      if (op == 'category') ...{'t': arg, 'pg': flag},
      if (op == 'play') ...{'play': arg, 'flag': flag},
    });
  }

  List<Film> list(Json j, {bool byName = false}) {
    final result = <Film>[];
    final raw = j['list'];
    if (raw is! List) return result;
    for (final row in raw.whereType<Map>()) {
      final action = row['action'] ?? row['vod_action'];
      if (action != null &&
          '$action'.trim().isNotEmpty &&
          !isScanAction(action))
        continue;
      final data = Json.from(row);
      if (action != null) data['action'] = action;
      final item = VodItem.fromJson(
        data,
      ).copyWith(siteKey: identity, siteName: name);
      if (item.name.trim().isEmpty) continue;
      result.add(
        Film(
          item,
          byName:
              !item.isFolder &&
              item.action == null &&
              (byName || _playlist || item.id.trim().isEmpty),
          backdrop:
              [
                    'vod_backdrop',
                    'backdrop',
                    'vod_pic_slide',
                    'fanart',
                    'vod_banner',
                    'banner',
                    'vod_pic_wide',
                    'landscape',
                  ]
                  .map((key) => row[key])
                  .whereType<String>()
                  .map((image) => image.trim())
                  .where((image) => image.isNotEmpty && image != item.pic)
                  .firstOrNull ??
              '',
        ),
      );
    }
    return result;
  }

  final _catalog = _Catalog();
  bool get catalogLoading => _catalog.loading;
  Iterable<Film> get catalogItems => _catalog.all.values;
  List<CatalogRow> rowsFor(int page) => _catalog.rowsFor(page);
  Future<List<Film>> home() => _catalog.start(this);
  Future<void> expandCatalog(void Function() notify) => _catalog.expand(notify);
  Future<void> continueCatalog() async {
    final notify = _catalog._notify;
    if (notify == null || _catalog.loading || !_catalog.hasPending) return;
    await _catalog.expand(notify);
  }

  void setCatalogPaused(bool paused) => _catalog.setPaused(paused);
  Future<void> more(int page, String label) => _catalog.more(page, label);
  void cancelCatalog() => _catalog.cancel();

  Source ownerOf(Film card) {
    if (!aggregate) return this;
    final site = _members
        .where((s) => s.identity == card.item.siteKey)
        .firstOrNull;
    if (site == null) throw Issue('原片源不在此订阅中');
    return site;
  }

  Future<List<Film>> folder(Film card, {int page = 1}) async {
    final site = ownerOf(card);
    final cat = card.item.cate;
    final id = cat == null ? card.item.id : VodCategory.fromJson(cat).id;
    final tid = id.isEmpty ? card.item.id : id;
    if (tid.isEmpty) throw Issue('该目录缺少分类编号');
    final params = cat?['extend'] ?? cat?['ext'];
    final data = await site._category(tid, page, {
      if (params is Map)
        for (final pair in params.entries) '${pair.key}': '${pair.value}',
    });
    checkQrResponse(data);
    return site.list(data);
  }

  Future<Json> _category(String id, int page, Map<String, String> filters) =>
      filters.isEmpty
      ? run('category', id, '$page')
      : run(
          'categoryFilter',
          id,
          jsonEncode({'page': '$page', 'filters': filters}),
        );

  // Prefer direct sources. Do not fan a query out to
  // personal drive configuration, push, live, or non-searchable feeds.
  Iterable<Source> get _searchSites =>
      _members.where((s) => s.search && !s._personal && !s._playlist);

  int _searchGeneration = 0;
  void cancelSearch() => _searchGeneration++;

  Future<List<Film>> _search(String word) async {
    final seen = <String>{};
    return list(
      await run('search', word),
    ).where((film) => seen.add(film.id)).toList();
  }

  Future<List<Film>> find(
    String word, {
    void Function(List<Film>)? onBatch,
  }) async {
    final query = word.trim();
    if (query.isEmpty) return [];
    final generation = ++_searchGeneration;
    final rank = SearchResultRanking(query);
    final items = <VodItem, Film>{};
    List<Film> ranked() =>
        rank.order(items.keys.toList()).map((v) => items[v]!).toList();
    if (!aggregate) {
      for (final f in await _search(query)) {
        items[f.item] = f;
      }
      return generation == _searchGeneration ? ranked() : [];
    }
    final seen = <String>{};
    Object? failure;
    var done = 0;
    final sites = _searchSites.toList();
    final clock = Stopwatch()..start();
    Future<void> fetch(Source site) async {
      List<Film> page;
      try {
        page = await site._search(query);
      } catch (e) {
        failure ??= e;
        return;
      }
      if (generation != _searchGeneration) return;
      done++;
      final before = items.length;
      for (final f in page) {
        if (seen.add(f.id)) items[f.item] = f;
      }
      if (before != items.length) onBatch?.call(ranked());
    }

    // All embedded CSPs share one native executor. Keep its queue short so
    // an explicit detail, play or cancellation takes priority over more work.
    Future<void> worker(Iterator<Source> it) async {
      while (generation == _searchGeneration &&
          clock.elapsed.inSeconds < 35 &&
          it.moveNext()) {
        await fetch(it.current);
      }
    }

    final http = sites.where((s) => !s.csp).iterator;
    await Future.wait([
      worker(sites.where((s) => s.csp).iterator),
      for (var n = 0; n < 3; n++) worker(http),
    ]);
    if (generation != _searchGeneration) return [];
    if (done == 0 && failure != null) throw failure!;
    return ranked();
  }

  // Keep the original line object and flag. A display label must never be
  // used as a playerContent flag, particularly for identically named lines.
  final _routes = Expando<(Source, PlayFrom)>();
  Source lineOwner(PlayFrom line) => _routes[line]?.$1 ?? this;

  QrRequired? drivePlayback(PlayFrom line, int ep) {
    final (site, original) = _routes[line] ?? (this, line);
    if (!site.csp ||
        !RegExp(
          r'夸[父克]|优汐|嘟嘟|阿狸|阿里[云网]盘|百度[云网]盘|UC网盘|115网盘',
          caseSensitive: false,
        ).hasMatch(original.name))
      return null;
    return QrRequired('play', original.episodes[ep].url, site, original.name);
  }

  Future<VodDetail> _detail(Film card) async {
    final id = card.item.id;
    final data = await run('detail', id);
    checkQrResponse(data);
    final rows = data['list'] as List? ?? [];
    if (rows.isEmpty) throw Issue('当前片源没有详情');
    final d = selectDetail(rows, id).withCardFallbacks(card.item);
    if (d.sources.isEmpty) throw Issue('暂无可播放线路');
    return d;
  }

  Future<VodDetail> detail(
    Film card, {
    Set<Source> skip = const {},
    bool Function()? cancelled,
    List<Film> known = const [],
    bool Function(PlayFrom)? usable,
  }) async {
    final origin = ownerOf(card);
    if (skip.isEmpty && !card.byName && card.item.id.isNotEmpty) {
      final d = await origin._detail(card);
      if (aggregate) {
        for (final line in d.sources) {
          _routes[line] = (origin, line);
        }
      }
      return d;
    }
    final sites =
        aggregate && (card.byName || !origin.search || skip.isNotEmpty)
        ? _searchSites
        : [origin];
    final matches = <Source, Film>{};
    if (known.isNotEmpty) {
      for (final site in sites) {
        if (skip.contains(site)) continue;
        final hits = known
            .where((f) => f.item.siteKey == site.identity)
            .toList();
        final hit = matchingEdition(card, hits);
        if (hit != null && !hit.byName) matches[site] = hit;
      }
    }
    final lines = <PlayFrom>[];
    VodDetail? first;
    QrRequired? qr;
    final timer = Stopwatch()..start();
    for (final site in {...matches.keys, ...sites}) {
      if (skip.contains(site)) continue;
      if (cancelled?.call() == true ||
          timer.elapsed.inSeconds >= (first == null ? 18 : 5))
        break;
      try {
        final match =
            matches[site] ??
            matchingEdition(card, await site._search(card.name));
        if (cancelled?.call() == true) break;
        if (match == null || match.byName) continue;
        final detail = await site._detail(match);
        if (cancelled?.call() == true) break;
        if (usable != null &&
            (matchingEdition(card, [Film(detail.item)]) == null ||
                !detail.sources.any(usable)))
          continue;
        first ??= detail;
        for (final track in detail.sources) {
          final line = PlayFrom(
            name: aggregate ? '${site.name} · ${track.name}' : track.name,
            episodes: track.episodes,
            originalPlaylistScanned: track.originalPlaylistScanned,
          );
          _routes[line] = (site, track);
          lines.add(line);
        }
        // During recovery the first matching provider can be tried immediately.
        // Another failed attempt resumes discovery with this provider excluded.
        if (usable != null || lines.length >= 8) break;
      } on QrRequired catch (e) {
        qr ??= e;
      } catch (_) {
        if (!aggregate) rethrow;
      }
    }
    if (first == null) {
      if (qr != null) throw qr;
      throw Issue('没有唯一匹配版本，请从搜索页选择');
    }
    return VodDetail(
      item: first.item,
      sources: lines,
      siteCardPic: first.siteCardPic,
      siteShareTexts: first.siteShareTexts,
    );
  }

  Future<Media> resolve(PlayFrom line, int ep) async {
    final route = _routes[line];
    if (route != null) return route.$1._resolve(route.$2, ep);
    if (aggregate) throw Issue('线路已更新，请重新选择影片');
    return _resolve(line, ep);
  }

  Future<Media> _resolve(PlayFrom line, int ep) async {
    final id = line.episodes[ep].url;
    if (type == 1) return (url: cleanUrl(id), headers: <String, String>{});
    final j = await run('play', id, line.name);
    checkQrResponse(j, player: this, arg: id, flag: line.name);
    if ('${j["parse"] ?? 0}' != '0' || '${j["jx"] ?? 0}' == '1')
      throw Issue('当前线路需要外部解析，请换一条');
    final h = j['header'] ?? j['headers'];
    final parsed = h is String ? LenientJson.tryParse(h) : h;
    final headers = <String, String>{};
    if (parsed is Map)
      for (final e in parsed.entries) {
        final k = '${e.key}', v = '${e.value}';
        if ([
              'user-agent',
              'referer',
              'origin',
              'accept',
              'accept-language',
            ].contains(k.toLowerCase()) &&
            !v.contains(RegExp(r'[\r\n]')))
          headers[k] = v;
      }
    return (url: cleanUrl('${j["url"] ?? ""}'), headers: headers);
  }
}

VodDetail selectDetail(List rows, String id) {
  final matches = rows
      .whereType<Map>()
      .map((v) => VodDetail.fromJson(Json.from(v)))
      .toList();
  for (final candidate in matches) {
    if (candidate.item.id.isNotEmpty && candidate.item.id == id)
      return candidate;
  }
  if (matches.length == 1 && matches.first.item.id.isEmpty)
    return matches.first;
  throw Issue('没有匹配的影片详情，请换一个搜索结果');
}

class Library {
  final List<Source> sources;
  final int total;
  final String url;
  final List<LiveSource> liveSources;

  Library(this.sources, this.total, this.url, {this.liveSources = const []});

  static Future<Library> load(String address) async {
    final doc = await readSubscription(address);
    return Library.fromJson(address, doc.config, liveSources: doc.liveSources);
  }

  factory Library.fromJson(
    String address,
    Json j, {
    List<LiveSource> liveSources = const [],
    bool Function(Source)? accepts,
  }) {
    final entries = j['sites'];
    if (entries is List) {
      final unique = <String>{};
      final sites = entries
          .whereType<Map>()
          .map(Source.parse)
          .where(
            (s) => (accepts?.call(s) ?? s.supported) && unique.add(s.identity),
          )
          .toList();
      if (sites.isNotEmpty) {
        final members = sites
            .where(
              (s) =>
                  !s._personal &&
                  s.api != 'csp_PushGuard' &&
                  s.api != 'csp_AllliveGuard',
            )
            .toList();
        return Library(
          [if (members.length > 1) Source._group(address, members), ...sites],
          entries.length,
          address,
          liveSources: liveSources,
        );
      }
      if (liveSources.isEmpty) throw Issue('没有可用的 CMS JSON 站点');
    }
    if (j['list'] is List || j['class'] is List) {
      return Library(
        [Source('网络片库', address)],
        1,
        address,
        liveSources: liveSources,
      );
    }
    if (liveSources.isNotEmpty) {
      return Library([], 0, address, liveSources: liveSources);
    }
    throw Issue('请输入单站 JSON 或含 sites、lives 的订阅');
  }

  Source get preferred =>
      sources.where((s) => s.aggregate).firstOrNull ??
      sources.where((s) => s.search && !s._personal).firstOrNull ??
      sources.first;
}

String friendly(Object e) {
  if (e is Issue) return e.text;
  if (e is PlatformException && e.code == 'adapter') return 'CSP 服务未连接';
  if (e is PlatformException) return '站点无响应';
  if (e is TimeoutException) return '连接超时';
  if (e is SocketException) return '网络连接失败';
  return '连接失败';
}
