import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'catalog.dart';

typedef Artwork = ({String poster, String wide});
typedef ArtTitle = ({String name, int season, int? year});
String _key(String name) =>
    name.replaceAll(RegExp(r'[\s·：:.-]'), '').toLowerCase();
ArtTitle? artTitle(String raw, String? date) {
  if (raw.trim().length < 2 ||
      raw.length > 56 ||
      raw.contains(RegExp(r'[@/\\?=&%]|https?:|解说|剪辑|速看|预告')))
    return null;
  final name = raw.trim();
  final season = RegExp(r'\s*第([一二三四五六七八九十]|\d{1,2})季$').firstMatch(name);
  final tag = season?[1];
  final n = tag == null ? 0 : int.tryParse(tag) ?? '〇一二三四五六七八九十'.indexOf(tag);
  final base = season == null ? name : name.substring(0, season.start).trim();
  if (base.length < 2) return null;
  final year = int.tryParse(date ?? '');
  return (
    name: base,
    season: n,
    year: year != null && year > 1880 ? year : null,
  );
}

String tvArtUrl(dynamic value) {
  if (value is! String) return '';
  final uri = Uri.tryParse(value);
  return uri != null &&
          uri.scheme == 'https' &&
          uri.host == 'static.tvmaze.com' &&
          uri.path.startsWith('/uploads/images/') &&
          uri.userInfo.isEmpty &&
          !uri.hasQuery
      ? value
      : '';
}

int? showId(List results, ArtTitle title) {
  final candidates = <int>{};
  for (final v in results.whereType<Map>()) {
    final show = v['show'];
    if (show is! Map || show['id'] is! int) continue;
    if (title.year != null &&
        title.season == 0 &&
        !(show['premiered'] ?? '').toString().startsWith('${title.year}-'))
      continue;
    candidates.add(show['id'] as int);
  }
  return candidates.length == 1 ? candidates.single : null;
}

Artwork? matchArtwork(Map show, ArtTitle title) {
  final meta = show['_embedded'];
  if (meta is! Map) return null;
  final names = [
    show['name'],
    for (final row in (meta['akas'] ?? []) as List) row['name'],
  ];
  if (!names.whereType<String>().any((n) => _key(n) == _key(title.name)))
    return null;
  String poster = tvArtUrl(show['image']?['original']), wide = '';
  if (title.season > 0) {
    final matches = (meta['seasons'] as List? ?? []).where(
      (s) => s['number'] == title.season,
    );
    if (matches.length != 1) return null;
    final s = matches.first;
    if (title.year != null &&
        !(s['premiereDate'] ?? '').toString().startsWith('${title.year}-'))
      return null;
    poster = tvArtUrl(s['image']?['original']);
    if (poster.isEmpty) return null;
  } else if (title.year != null &&
      !(show['premiered'] ?? '').toString().startsWith('${title.year}-'))
    return null;
  for (final image in (meta['images'] ?? []) as List) {
    if (image['type'] != 'background') continue;
    final res = image['resolutions']?['original'];
    if (res is Map &&
        (res['width'] ?? 0) >= 1000 &&
        (res['width'] ?? 0) > (res['height'] ?? 0)) {
      wide = tvArtUrl(res['url']);
      if (wide.isNotEmpty) break;
    }
  }
  return (poster.isEmpty && wide.isEmpty) ? null : (poster: poster, wide: wide);
}

/// TVmaze public metadata only. Never pass subscription URLs, headers, IDs or a search query.
class ArtLookup {
  final _entries = <ArtTitle, Artwork?>{};
  final _pending = <ArtTitle, Future<Artwork?>>{};
  final _requests = <HttpClient>{};
  DateTime _next = DateTime(2000);
  Artwork? get(Film f) => _entries[artTitle(f.name, f.item.year)];
  void close() {
    for (final c in _requests) {
      c.close(force: true);
    }
    _requests.clear();
  }

  Future<Artwork?> lookup(Film f) async {
    final title = artTitle(f.name, f.item.year);
    if (title == null) return null;
    if (_entries.containsKey(title)) return _entries[title];
    if (_pending.containsKey(title)) return _pending[title];
    if (_pending.length >= 2) return null;
    try {
      final job = _load(title);
      _pending[title] = job;
      final result = await job;
      if (_entries.length >= 96) _entries.remove(_entries.keys.first);
      _entries[title] = result;
      return result;
    } catch (_) {
      return null;
    } finally {
      _pending.remove(title);
    }
  }

  Future<Artwork?> _load(ArtTitle title) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 4)
      ..userAgent = 'robox-tv/0.2';
    _requests.add(client);
    try {
      Future<dynamic> read(Uri uri) async {
        final now = DateTime.now();
        final wait = _next.difference(now);
        if (wait > const Duration(seconds: 3)) throw const FormatException();
        _next = (wait.isNegative ? now : _next).add(
          const Duration(milliseconds: 600),
        );
        if (!wait.isNegative) await Future<void>.delayed(wait);
        final r = await client.getUrl(uri);
        r.followRedirects = false;
        final res = await r.close().timeout(const Duration(seconds: 5));
        if (res.statusCode == 429)
          _next = DateTime.now().add(const Duration(minutes: 1));
        if (res.statusCode != 200) throw const FormatException();
        final bytes = <int>[];
        await for (final b in res.timeout(const Duration(seconds: 4))) {
          bytes.addAll(b);
          if (bytes.length > 640000) throw const FormatException();
        }
        return jsonDecode(utf8.decode(bytes));
      }

      final results = await read(
        Uri.https('api.tvmaze.com', '/search/shows', {'q': title.name}),
      );
      final id = showId(results as List, title);
      if (id == null) return null;
      final show = await read(
        Uri.https('api.tvmaze.com', '/shows/$id', {
          'embed[]': ['images', 'akas', 'seasons'],
        }),
      );
      if (show['id'] != id) return null;
      return matchArtwork(show as Map, title);
    } finally {
      _requests.remove(client);
      client.close(force: true);
    }
  }
}
