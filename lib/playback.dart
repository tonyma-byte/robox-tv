import 'catalog.dart';

// Labels are ordering hints only. Media3 checks the actual tracks on this device.
String _profile(String label) {
  final s = label.toLowerCase();
  final codec = RegExp(r'dolby[ .-]?vision|杜比视界|hdr[ .-]?dv|\bdv\b').hasMatch(s)
      ? 'dv'
      : RegExp(r'hevc|[hx]\.?265').hasMatch(s)
      ? 'hevc'
      : RegExp(r'avc|[hx]\.?264').hasMatch(s)
      ? 'avc'
      : '';
  final height = RegExp(r'2160|4k|uhd').hasMatch(s)
      ? 2160
      : s.contains('1080')
      ? 1080
      : s.contains('720')
      ? 720
      : 0;
  return '$codec/$height';
}

class PlaybackHistory {
  final _entries = <String, List<int>>{};
  static const _ttl = Duration(days: 7);
  int get _now => DateTime.now().millisecondsSinceEpoch;
  Map<String, List<int>> get data => _entries;

  void restore(Object? raw) {
    if (raw is! Map) return;
    for (final e in raw.entries.take(64)) {
      if (e.value case [int until, int score]) {
        if (e.key is String && until > _now) _entries[e.key] = [until, score];
      }
    }
  }

  // Store only a compact local identifier, never a media URL or a credential.
  String _key(Source site, PlayFrom track) {
    var hash = 0;
    for (final c in '${site.identity}\n${track.name}'.codeUnits) {
      hash = (hash * 31 + c) & 0x7fffffff;
    }
    return 'r$hash';
  }

  void _put(String id, int value) {
    _entries.remove(id);
    if (_entries.length >= 64) _entries.remove(_entries.keys.first);
    _entries[id] = [_now + _ttl.inMilliseconds, value];
  }

  int _get(String id) {
    final e = _entries[id];
    return e == null || e.first <= _now ? 0 : e.last;
  }

  void record(Source site, PlayFrom track, int firstFrameMs) {
    _put(
      _key(site, track),
      firstFrameMs < 0
          ? -4
          : firstFrameMs < 1500
          ? 3
          : firstFrameMs < 4000
          ? 2
          : 1,
    );
  }

  void failedFormat(String? mime, int w, int h) {
    final codec = switch (mime) {
      'video/dolby-vision' => 'dv',
      'video/hevc' => 'hevc',
      'video/avc' => 'avc',
      _ => null,
    };
    if (codec == null || w <= 0 || h <= 0) return;
    final height = w > 1920 || h > 1080
        ? 2160
        : w > 1280 || h > 720
        ? 1080
        : 720;
    _put('$codec/$height', -12);
  }

  int score(Source site, PlayFrom track, int n, {bool recovering = false}) {
    final label = track.name.split(' · ').last;
    final profile = _profile('$label ${track.episodes[n].name}');
    final rank = _get(_key(site, track)) + _get(profile);
    if (!recovering) return rank;
    final tier = profile.endsWith('/2160') || profile.startsWith('dv/')
        ? -20
        : profile.endsWith('/1080')
        ? 50
        : profile.endsWith('/720')
        ? 10
        : 25;
    return tier + (profile.startsWith('avc/') ? 8 : 0) + rank;
  }
}
