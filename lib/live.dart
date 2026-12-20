// TVBox 主配置与独立 IPTV 清单共用入口，直播源独立于当前点播站。
import 'dart:async' show TimeoutException;
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'catalog.dart' show Issue, Json, cleanUrl, decodeFeed, friendly;

typedef LiveLine = ({String url, Map<String, String> headers});
typedef LiveChannel = ({String name, List<LiveLine> lines});
typedef LiveGroups = Map<String, List<LiveChannel>>;
typedef Subscription = ({Json config, List<LiveSource> liveSources});

// 小清单就地解码。大清单的 UTF-8、JSON、分组和频道地址解析一起移出 UI 线程。
// 下载在调用方完成一次，后台只接收数据，返回结果时由 Isolate.run 移交所有权。
Future<T> _parse<T>(int length, T Function() parse) async {
  if (length < 64 * 1024) return parse();
  return Isolate.run(parse, debugName: 'robox.live');
}

class LiveSource {
  final String name;
  final String url;
  final String group;
  final Map<String, String> headers;
  final LiveGroups groups;

  const LiveSource(
    this.name,
    this.url, {
    this.group = '',
    this.headers = const {},
    this.groups = const {},
  });

  Future<LiveGroups> load() async {
    if (groups.isNotEmpty) return groups;
    final doc = await _download(url, headers);
    final channels = await _parse(
      doc.bytes.length,
      () => parseLivePlaylist(
        utf8.decode(doc.bytes, allowMalformed: true),
        doc.url,
        name: name,
        headers: headers,
        defaultGroup: group,
      ),
    );
    if (channels.isEmpty) throw Issue('没有可用的 HTTP 或 HTTPS 频道');
    return channels;
  }
}

// 保留最终地址，清单里的相对路径必须相对于重定向后的位置解析。
Future<({Uint8List bytes, String url})> _download(
  String url,
  Map<String, String> headers,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 7)
    ..userAgent = 'okhttp/4.12.0';
  try {
    Future<({Uint8List bytes, String url})> read() async {
      var uri = Uri.parse(cleanUrl(url));
      final req = await client.getUrl(uri);
      headers.forEach(req.headers.set);
      final response = await req.close();
      if (response.statusCode != 200)
        throw Issue('订阅返回 HTTP ${response.statusCode}');
      for (final redirect in response.redirects) {
        uri = uri.resolveUri(redirect.location);
      }
      final data = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (data.length + chunk.length > 5 * 1024 * 1024) throw Issue('订阅清单过大');
        data.add(chunk);
      }
      return (bytes: data.takeBytes(), url: uri.toString());
    }

    return await read().timeout(const Duration(seconds: 18));
  } finally {
    client.close(force: true);
  }
}

Future<Subscription> readSubscription(String address) async {
  final doc = await _download(address, const {});
  return _parse(doc.bytes.length, () => decodeSubscription(doc.bytes, doc.url));
}

Subscription decodeSubscription(List<int> bytes, String address) {
  // 独立清单不走 JSON 或 Base64 解码，避免在长文本上重复解码和正则匹配。
  final prefix = const Utf8Decoder(
    allowMalformed: true,
  ).convert(bytes, 0, bytes.length.clamp(0, 256)).trimLeft();
  final playlist =
      prefix.toUpperCase().startsWith('#EXT') ||
      RegExp(r'^[^,，{\[\r\n]+[,，]').hasMatch(prefix);
  Issue? failure;
  if (!playlist) {
    try {
      final config = decodeFeed(bytes);
      return (config: config, liveSources: parseLiveSources(config, address));
    } on Issue catch (e) {
      failure = e;
    }
  }
  final groups = parseLivePlaylist(
    utf8.decode(bytes, allowMalformed: true),
    address,
  );
  if (groups.isEmpty) throw failure ?? Issue('没有可用的 HTTP 或 HTTPS 频道');
  final name = Uri.tryParse(address)?.host ?? '';
  return (
    config: <String, dynamic>{},
    liveSources: [
      LiveSource(name.isEmpty ? '独立直播' : name, address, groups: groups),
    ],
  );
}

Map<String, String> _headers(Map fields) {
  final result = <String, String>{};
  const allowed = {
    'ua': 'User-Agent',
    'user-agent': 'User-Agent',
    'http-user-agent': 'User-Agent',
    'referer': 'Referer',
    'referrer': 'Referer',
    'http-referrer': 'Referer',
    'http-referer': 'Referer',
    'origin': 'Origin',
    'accept': 'Accept',
    'accept-language': 'Accept-Language',
  };
  for (final field in fields.entries) {
    final key = allowed[field.key.toString().trim().toLowerCase()];
    final v = field.value;
    if (key != null &&
        v is String &&
        v.trim().isNotEmpty &&
        !v.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      result[key] = v.trim();
    }
  }
  return result;
}

Map<String, String> _sourceHeaders(Map fields) {
  final h = fields['headers'] ?? fields['header'];
  return {if (h is Map) ..._headers(h), ..._headers(fields)};
}

String? _resolve(String url, String base) {
  if (url.isEmpty || url.contains(RegExp(r'[\x00-\x1f]'))) return null;
  try {
    return cleanUrl(Uri.parse(base).resolve(url).toString());
  } on FormatException {
    return null;
  } on Issue {
    return null;
  }
}

List<LiveSource> parseLiveSources(Json config, String address) {
  final raw = config['lives'];
  if (raw is! List) return const [];
  final result = <LiveSource>[];
  final inline = <String, List<LiveChannel>>{};
  final seen = <String>{};
  // Windows 配置约定：type、清单后缀或 isPlaylist 指向清单。
  // 嵌套的 channels 即使带有 type 也仍然是频道直链。
  void visit(
    Map item,
    String inheritedGroup,
    Map<String, String> inherited, {
    bool channel = false,
  }) {
    if (item['api'] != null && item['url'] == null) return;
    final value = item['channel'];
    final name = (item['name'] ?? (value is String ? value : ''))
        .toString()
        .trim();
    final h = {...inherited, ..._sourceHeaders(item)};
    final group = (item['group'] ?? item['groupName'] ?? inheritedGroup)
        .toString()
        .trim();
    final groups = item['groups'], channels = item['channels'] ?? value;
    if (groups is List || channels is List) {
      final children = groups is List ? groups : channels as List;
      final label = channels is List && group.isEmpty ? name : group;
      for (final child in children.whereType<Map>()) {
        visit(child, label, h, channel: channels is List);
      }
      return;
    }
    final lines = item['lines'], urls = item['urls'];
    final addresses = [
      if (item['url'] is String) item['url'] as String,
      if (urls is List) ...urls.whereType<String>(),
      if (lines is List)
        for (final line in lines.whereType<Map>())
          if (line['url'] is String) line['url'] as String,
    ];
    if (addresses.isEmpty) return;
    final url = _resolve(addresses.first.trim(), address);
    final path = Uri.tryParse(url ?? '')?.path.toLowerCase() ?? '';
    final playlist = item['isPlaylist'] is bool
        ? item['isPlaylist'] as bool
        : item.containsKey('type') ||
              path.endsWith('.m3u') ||
              path.endsWith('.txt');
    if (channel || !playlist) {
      _addChannel(inline, group, name, addresses, address, h);
    } else if (url != null && seen.add(url)) {
      result.add(
        LiveSource(
          name.isEmpty ? '直播源 ${result.length + 1}' : name,
          url,
          headers: h,
          group: group,
        ),
      );
    }
  }

  for (final source in raw.whereType<Map>()) {
    visit(source, '', const {});
  }
  if (inline.isNotEmpty)
    result.insert(0, LiveSource('内置频道', address, groups: inline));
  return result;
}

void _addChannel(
  LiveGroups groups,
  String group,
  String title,
  List urls,
  String address,
  Map<String, String> headers,
) {
  final name = title.trim();
  if (name.isEmpty || group.trim() == '列表更新时间') return;
  final lines = <LiveLine>[];
  final seen = <String>{};
  for (final entry in urls.whereType<String>()) {
    for (final part in entry.split(
      RegExp(r'#(?=https?://)', caseSensitive: false),
    )) {
      final pieces = part.trim().split('|');
      final url = _resolve(pieces.first.split(r'$').first.trim(), address);
      if (url == null || !seen.add(url)) continue;
      final h = {...headers};
      for (final extras in pieces.skip(1)) {
        try {
          h.addAll(_headers(Uri.splitQueryString(extras)));
        } on FormatException {
          // 仅忽略坏的附加头，保留频道本身。
        }
      }
      lines.add((url: url, headers: h));
    }
  }
  if (lines.isEmpty) return;
  final key = group.trim().isEmpty ? '全部频道' : group.trim();
  (groups[key] ??= []).add((name: name, lines: lines));
}

final _attributes = RegExp(
  r'''([a-zA-Z-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s,]+))''',
);
// APTV 导出的频道表也带 EXT-X 元数据。仅凭 HLS 的变体或分片标签识别单路流。
final _hls = RegExp(
  r'^#EXT-X-(?:STREAM-INF|I-FRAME-STREAM-INF|TARGETDURATION|MEDIA-SEQUENCE|PART|ENDLIST)(?=[:\s]|$)',
  caseSensitive: false,
  multiLine: true,
);

LiveGroups parseLivePlaylist(
  String content,
  String address, {
  String name = '直播频道',
  Map<String, String> headers = const {},
  String defaultGroup = '',
}) {
  final groups = <String, List<LiveChannel>>{};
  final text = content.trim();
  if (text.isEmpty || RegExp(r'^[<{\["]|[\x00-\x08]').hasMatch(text))
    return groups;
  if (_hls.hasMatch(text) && text.toUpperCase().startsWith('#EXTM3U')) {
    // HLS 主清单/媒体清单是一条播放地址，不能把变体或分片伪造成频道。
    _addChannel(groups, defaultGroup, name, [address], address, headers);
    return groups;
  }
  final m3u = RegExp(
    r'^#(?:EXTM3U|EXTINF:)',
    caseSensitive: false,
  ).hasMatch(text);
  var group = defaultGroup;
  String? title;
  final options = <String, String>{};
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (!m3u) {
      if (line.startsWith('#')) continue;
      final separator = line.indexOf(RegExp('[,，]'));
      if (separator < 1) continue;
      final channel = line.substring(0, separator).trim();
      final value = line.substring(separator + 1).trim();
      if (value.toLowerCase().startsWith('#genre#')) {
        group = channel;
      } else if (RegExp(
        r'^(?:https?://|\.{0,2}/)',
        caseSensitive: false,
      ).hasMatch(value)) {
        _addChannel(groups, group, channel, [value], address, headers);
      }
      continue;
    }
    final tag = line.toUpperCase();
    if (tag.startsWith('#EXTINF:')) {
      options.clear();
      final attrs = <String, String>{};
      var attrEnd = 0;
      for (final match in _attributes.allMatches(line)) {
        if (line.substring(attrEnd, match.start).contains(',')) break;
        attrs[match[1]!.toLowerCase()] = match[2] ?? match[3] ?? match[4] ?? '';
        attrEnd = match.end;
      }
      group = attrs['group-title'] ?? defaultGroup;
      final sep = line.indexOf(',', attrEnd);
      title = sep >= 0 ? line.substring(sep + 1).trim() : '';
      if (title.isEmpty) title = attrs['tvg-name'] ?? '';
      options.addAll(_headers(attrs));
    } else if (tag.startsWith('#EXTGRP:')) {
      group = line.substring(8).trim();
    } else if (tag.startsWith('#EXTVLCOPT:')) {
      final i = line.indexOf('=');
      if (i > 11)
        options.addAll(
          _headers({line.substring(11, i): line.substring(i + 1)}),
        );
    } else if (!line.startsWith('#') && title != null) {
      _addChannel(
        groups,
        group,
        title,
        [line],
        address,
        {...headers, ...options},
      );
      title = null;
    }
  }
  return groups;
}

enum LiveZone { sources, groups, channels }

class LiveState {
  List<LiveSource> _main = const [];
  List<LiveSource> _independent = const [];
  List<LiveSource> sources = const [];
  final _loaded = <LiveSource, LiveGroups>{};
  final _errors = <LiveSource, String>{};
  // 聚合视图只追加已解析频道。慢源返回时不重排当前分组与频道。
  static const _all = LiveSource('全部', '');
  final _combined = <String, List<LiveChannel>>{};
  final _origins = <LiveChannel, String>{};
  final _unique = <(String, String, String)>{};
  var _started = false;
  int _generation = 0;
  int source = 0, group = 0, channel = 0, line = 0;
  LiveZone zone = LiveZone.sources;
  bool playing = false, hls = false;
  final _tried = <String>{};
  Object get focus => (source, group, channel, line, zone, playing);

  bool get aggregate => sources.isNotEmpty && sources[source] == _all;
  int get sourceCount => sources.length - (sources.firstOrNull == _all ? 1 : 0);
  int get available => _loaded.length;
  // 主订阅与独立订阅共用列表。只检查指定订阅，避免其他源成功时误判或重复下载。
  bool hasChannelsFor(Iterable<LiveSource> list) =>
      list.any(_loaded.containsKey);
  int get pending => sourceCount - available - _errors.length;
  LiveGroups get groups => aggregate
      ? _combined
      : sources.isEmpty
      ? const {}
      : _loaded[sources[source]] ?? const {};
  String get error {
    if (aggregate) return _errors.length == sourceCount ? '直播源暂不可用' : '';
    return sources.isEmpty ? '' : _errors[sources[source]] ?? '';
  }

  String get origin => aggregate ? _origins[current]! : sources[source].name;

  void _accept(LiveSource item, LiveGroups groups) {
    _loaded[item] = groups;
    if (sources.firstOrNull != _all) return;
    for (final group in groups.entries) {
      for (final c in group.value) {
        if (!_unique.add((group.key, c.name, c.lines.first.url))) continue;
        (_combined[group.key] ??= []).add(c);
        _origins[c] = item.name;
      }
    }
  }

  String get groupName => groups.isEmpty ? '' : groups.keys.elementAt(group);
  List<LiveChannel> get channels => groups[groupName] ?? const [];
  LiveChannel get current => channels[channel];

  void startLine(int index) {
    line = index;
    _tried.clear();
  }

  // 只在同一分组的同名频道内换线。优先本频道，聚合页再尝试其他来源。
  bool nextLine() {
    final list = channels;
    final name = list[channel].name;
    _tried.add(list[channel].lines[line].url);
    for (var offset = 0; offset < list.length; offset++) {
      final index = (channel + offset) % list.length;
      final item = list[index];
      if (item.name != name) continue;
      final lines = item.lines;
      for (var i = 0; i < lines.length; i++) {
        final next = offset == 0 ? (line + 1 + i) % lines.length : i;
        if (_tried.contains(lines[next].url)) continue;
        channel = index;
        line = next;
        return true;
      }
    }
    return false;
  }

  void bind(
    List<LiveSource> values, {
    required bool standalone,
    bool keepSelection = false,
  }) {
    // A second, saved subscription may return after the user has navigated
    // into the first one. Preserve the exact source, group and channel.
    final prior = keepSelection ? sources.elementAtOrNull(source) : null;
    final oldGroup = prior == null ? '' : groupName;
    final oldChannel = prior == null ? null : channels.elementAtOrNull(channel);
    final oldZone = zone;
    final oldLine = line;
    final loaded = Map.of(_loaded);
    _generation++;
    _started = false;
    if (standalone) {
      _independent = values;
    } else {
      _main = values;
    }
    final first = standalone ? _independent : _main;
    final other = standalone ? _main : _independent;
    final seen = <String>{};
    sources = [
      for (final s in [...first, ...other])
        if (seen.add(s.url)) s,
    ];
    if (sources.length > 1) sources.insert(0, _all);
    zone = LiveZone.sources;
    source = group = channel = line = 0;
    _combined.clear();
    _origins.clear();
    _unique.clear();
    _errors.clear();
    _loaded.clear();
    for (final s in sources) {
      final rows = loaded[s] ?? s.groups;
      if (rows.isNotEmpty) _accept(s, rows);
    }
    if (prior == null) return;
    final index = sources.indexWhere((s) => s == prior || s.url == prior.url);
    if (index < 0) return;
    source = index;
    final previousGroup = groups.keys.toList().indexOf(oldGroup);
    if (previousGroup < 0) return;
    group = previousGroup;
    if (oldZone == LiveZone.sources) return;
    zone = LiveZone.groups;
    if (oldChannel == null) return;
    final previousChannel = channels.indexWhere(
      (c) =>
          c.name == oldChannel.name &&
          c.lines.first.url == oldChannel.lines.first.url,
    );
    if (previousChannel < 0) return;
    channel = previousChannel;
    line = oldLine.clamp(0, current.lines.length - 1);
    zone = oldZone;
  }

  void dispose() {
    _generation++;
  }

  void selectSource(int index) {
    if (index == source) return;
    source = index;
    group = channel = line = 0;
  }

  // 直播清单延迟到进入直播页再取。一个源失败时，其他清单仍可独立使用。
  Future<void> ensure(void Function() onChange) async {
    if (_started || sources.isEmpty) return;
    _started = true;
    final generation = _generation;
    var next = sources.first == _all ? 1 : 0;
    Future<void> worker() async {
      while (generation == _generation && next < sources.length) {
        final index = next++;
        if (!_loaded.containsKey(sources[index])) {
          await _load(index, onChange);
        }
      }
    }

    await Future.wait([worker(), worker(), worker()]);
  }

  Future<void> retry(void Function() onChange) async {
    if (error.isEmpty) return;
    if (aggregate) {
      _errors.clear();
      _started = false;
      onChange();
      return ensure(onChange);
    }
    _errors.remove(sources[source]);
    onChange();
    await _load(source, onChange);
  }

  Future<void> _load(int index, void Function() onChange) async {
    final generation = _generation, s = sources[index];
    try {
      LiveGroups result;
      try {
        result = await s.load();
      } catch (e) {
        if (e is! SocketException &&
            e is! HttpException &&
            e is! TimeoutException)
          rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (generation != _generation) return;
        result = await s.load();
      }
      if (generation != _generation) return;
      _accept(s, result);
    } catch (e) {
      if (generation != _generation) return;
      _errors[s] = friendly(e);
    }
    onChange();
  }
}
