import 'dart:async';
import 'dart:convert';
import 'dart:ui' show ImageFilter;
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'catalog.dart';
import 'playback.dart';
import 'poster.dart';
import 'phone_setup.dart';
import 'frame_monitor.dart';
import 'title_search.dart';
import 'artwork.dart';
import 'live.dart';
import 'qr.dart';
import 'core/net/poster_source.dart';
part 'screen.dart';
part 'live_screen.dart';
part 'search_pad.dart';
part 'subscriptions.dart';
part 'shelf_settings.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: false),
      home: const Television(),
    ),
  );
}

const red = Color(0xffeb101e), ink = Color(0xff080809), dim = Color(0xffbcbcc1);
const nav = ['搜索', '首页', '剧集', '电影', '我的列表', '直播', '设置'];
const livePage = 5, settingsPage = 6;
const icons = [
  Icons.search,
  Icons.home_outlined,
  Icons.tv,
  Icons.movie_outlined,
  Icons.add,
  Icons.live_tv,
  Icons.settings_outlined,
];
(int, int) direction(String key) => switch (key) {
  'left' => (-1, 0),
  'right' => (1, 0),
  'up' => (0, -1),
  'down' => (0, 1),
  _ => (0, 0),
};
typedef Shelf = ({String label, List<Film> items});

class FolderView {
  final Film card;
  final List<Film> entries;
  final int parentRow, parentCol;
  int number = 1;
  bool done = false;
  FolderView(this.card, this.entries, this.parentRow, this.parentCol);
}

enum Screen { browse, detail, player, source, about, shelves }

class Television extends StatefulWidget {
  final Future<Library> Function(String) loadLibrary;
  const Television({super.key, this.loadLibrary = Library.load});
  @override
  State<Television> createState() => TvState();
}

class TvState extends State<Television> {
  final live = LiveState();
  final shelfSettings = ShelfSettings();
  bool homeRows = false;
  int lastFeature = 0;
  Timer? carousel;
  bool get onFeature => page == 1 && folders.isEmpty && !homeRows;
  int get featureCount => math.min(6, cards.length);
  bool get canRotate =>
      home &&
      onFeature &&
      topFocus &&
      active &&
      !busy &&
      !modal &&
      featureCount > 1;
  void syncCarousel() {
    if (!canRotate) {
      carousel?.cancel();
      carousel = null;
      return;
    }
    carousel ??= Timer(const Duration(seconds: 7), () {
      carousel = null;
      if (!mounted || !canRotate) return;
      wanted = col = (col + 1) % featureCount;
      arm();
      refresh();
    });
  }

  SearchPad? pad;
  final folders = <FolderView>[];
  Screen screen = Screen.source;
  final prefs = SubscriptionPrefs();
  bool restoringOther = false, hasIndependent = false;
  int page = 1, row = 0, col = 0, setting = 0, siteRow = 0;
  bool topFocus = false,
      query = false,
      active = true,
      modal = false,
      advanced = false,
      auto = true,
      preview = true;
  final shelfColumns = <(int, int), int>{};
  final memory = <int, (int, int, bool)>{};
  final positions = <String, int>{}, lastEp = <String, int>{};
  final legacyIds = <String>{};
  Map<String, Film> get saved => snapshots[scope] ??= {};
  List<Film>? favoriteCards;
  final snapshots = <String, Map<String, Film>>{};
  final lastLine = <String, String>{}, lastName = <String, String>{};
  int wanted = 0;
  bool cspSuspended = false;
  final artLookup = ArtLookup();
  final posters = PosterBudget();
  bool hd = false, sound = true;
  Timer? artDelay;
  (Film, String)? _artTarget;
  String? _largePoster;
  FrameMonitor? monitor;
  Future<void> startMonitor() async {
    try {
      if (await tv.invokeMethod<bool>('observeFrames') == true && mounted) {
        monitor = FrameMonitor(View.of(context).display.refreshRate);
      }
    } on PlatformException {
      // Diagnostics must never block startup.
    } on MissingPluginException {
      return;
    }
  }

  bool useArt(String pic) => hd && !pic.contains('_ratio_poster/');
  bool get hasHero =>
      home &&
      page > 0 &&
      folders.isEmpty &&
      row == 0 &&
      (page != 1 || !homeRows);
  Film? get _visibleArt {
    if (!active || !hd || modal || pad != null || opening || rendered)
      return null;
    if (screen == Screen.detail) return target;
    if (!home || busy) return null;
    if (hasHero) return current;
    if (!cardFocus) return null;
    if (current!.backdrop.isNotEmpty) return current;
    // The contained poster is only 161 logical pixels high. A 400px source
    // already covers that slot on a 1080p TV, even when the card expands.
    final size = View.of(context).physicalSize;
    return math.min(size.width / 960, size.height / 540) * posterHeight > 400
        ? current
        : null;
  }

  String _posterFor(Film f) {
    final pic = screen == Screen.detail && f == target
        ? detail?.item.pic
        : null;
    return pic == null || pic.trim().isEmpty ? f.item.pic : pic;
  }

  void syncArtwork() {
    final f = _visibleArt;
    final next = f == null ? null : (f, _posterFor(f));
    CachedPoster.paused =
        !active || screen == Screen.player || opening || rendered;
    if (next == _artTarget) return;
    artDelay?.cancel();
    artLookup.close();
    if (_largePoster != null) CachedPoster.cancel();
    _largePoster = null;
    _artTarget = next;
    if (f == null || next == null || f.item.isFolder || f.item.action != null)
      return;
    if (f.backdrop.isNotEmpty && next.$2.isEmpty) return;
    final large = f.backdrop.isNotEmpty ? f.backdrop : largerPoster(next.$2);
    if (large == null &&
        (!useArt(next.$2) ||
            (screen != Screen.detail &&
                (page == 0 || row != 0 || folders.isNotEmpty)) ||
            !RegExp(r'集|剧|更新|第[一二三四五六七八九十0-9]+季').hasMatch(f.name + f.meta) ||
            (f.item.typeName ?? '').contains('电影')))
      return;
    artDelay = Timer(const Duration(milliseconds: 400), () async {
      if (large != null) {
        _largePoster = large;
      } else if (await artLookup.lookup(f) == null) {
        return;
      }
      if (mounted && _artTarget == next) refresh();
    });
  }

  String get scope => jsonEncode([prefs.vod, prefs.site]);
  String term = '', warning = '', hint = '';
  IconData hintIcon = Icons.info_outline_rounded;
  Screen? hintScreen;
  int task = 0,
      token = 0,
      line = 0,
      ep = 0,
      zone = 1,
      liveEp = 0,
      texture = -1,
      duration = 0,
      time = 0,
      controls = 0;
  double aspect = 16 / 9;
  bool busy = true,
      running = false,
      chrome = true,
      rendered = false,
      opening = false;
  Timer? hover, hide, watch, toast, cut;
  Film? target;
  VodDetail? detail;
  Library? library;
  Source? source;
  bool phoneAction = false;
  PhoneSetup? phone;
  Uint8List? phoneCode;
  List<Film> items = [], results = [];
  final cache = <String, VodDetail>{};
  final _tried = <(Source, String, String)>{};
  final _history = PlaybackHistory();
  final _failedMedia = <String>{};
  Media? _opened;
  int? _height;
  int _originalLine = 0, _originalEpisode = 0;
  bool _recovering = false;
  Duration _discovery = Duration.zero;
  int get count => detail?.sources[line].episodes.length ?? 0;
  List<Shelf> get shelves {
    if (folders.isNotEmpty) {
      final folder = folders.last;
      return [(label: folder.card.name, items: folder.entries)];
    }
    if (page == livePage || page == settingsPage) {
      return [(label: nav[page], items: <Film>[])];
    }
    if (page == 0)
      return [
        (
          label: term.isEmpty ? '为你推荐' : '搜索结果',
          items: term.isEmpty ? items : results,
        ),
      ];
    if (source != null && page >= 1 && page <= 3) {
      return configuredShelves(page, source!.rowsFor(page));
    }
    if (page == 4) {
      if (favoriteCards == null) {
        final favorites = saved;
        if (legacyIds.isNotEmpty) {
          for (final group in [items, source?.catalogItems, results]) {
            for (final f in group ?? const <Film>[]) {
              if (legacyIds.remove(f.id)) favorites[f.id] = f;
            }
          }
        }
        favoriteCards = favorites.values.toList();
      }
      return [(label: '我的列表', items: favoriteCards!)];
    }
    return [(label: nav[page], items: <Film>[])];
  }

  List<Film> get cards {
    final list = shelves;
    return list[row.clamp(0, list.length - 1)].items;
  }

  Film? get current {
    final rowCards = cards;
    return rowCards.isEmpty
        ? null
        : rowCards[col.clamp(0, rowCards.length - 1)];
  }

  bool get home => screen == Screen.browse && page < livePage;
  bool get cardFocus =>
      home &&
      !topFocus &&
      !query &&
      !modal &&
      active &&
      !busy &&
      current != null;
  String progressKey(int n) {
    final l = detail!.sources[line];
    final episode = l.episodes[n].name;
    final duplicate = l.episodes.where((v) => v.name == episode).length > 1;
    return jsonEncode([target!.id, l.name, episode, if (duplicate) n]);
  }

  String get keyAt => progressKey(liveEp);
  @override
  void initState() {
    super.initState();
    tv.setMethodCallHandler(event);
    unawaited(startMonitor());
    restore();
  }

  Future<void> restore() async {
    bool lowRam = true;
    try {
      lowRam = await tv.invokeMethod<bool>('lowRam') ?? true;
    } on PlatformException {
      // Use the smaller budget when device capabilities are unavailable.
    } on MissingPluginException {
      // Older hosts do not report their memory class.
    }
    if (!mounted) return;
    posters.configure(lowRam);
    try {
      final j = jsonDecode(await tv.invokeMethod<String>('read') ?? '{}');
      auto = j['auto'] ?? true;
      preview = j['preview'] ?? true;
      hd = j['artwork'] ?? false;
      sound = j['sound'] ?? true;
      legacyIds.addAll(List<String>.from(j['saved'] ?? []));
      positions.addAll(Map<String, int>.from(j['times'] ?? {}));
      lastName.addAll(Map<String, String>.from(j['names'] ?? {}));
      lastLine.addAll(Map<String, String>.from(j['lines'] ?? {}));
      lastEp.addAll(Map<String, int>.from(j['episodes'] ?? {}));
      _history.restore(j['quality']);
      for (final entry in (j['favorites'] as Map? ?? {}).entries) {
        final list = snapshots[entry.key] = {};
        for (final data in (entry.value as List).whereType<Json>()) {
          final f = Film(
            VodItem.fromJson(data),
            backdrop: data['wide'] ?? '',
            byName: data['byName'] == true,
          );
          list[f.id] = f;
        }
      }
    } catch (_) {}
    if (!mounted) return;
    await restoreSubscriptions();
    if (!mounted) return;
    if (sound && active && screen == Screen.browse)
      tv.invokeMethod('cue', 'welcome');
    arm();
  }

  void save() {
    tv.invokeMethod(
      'save',
      jsonEncode({
        'auto': auto,
        'preview': preview,
        'artwork': hd,
        'sound': sound,
        if (legacyIds.isNotEmpty) 'saved': legacyIds.toList(),
        'favorites': {
          for (final e in snapshots.entries)
            if (e.value.isNotEmpty)
              e.key: [for (final f in e.value.values) f.bookmark],
        },
        'times': positions,
        'episodes': lastEp,
        'lines': lastLine,
        'names': lastName,
        if (_history.data.isNotEmpty) 'quality': _history.data,
      }),
    );
  }

  void refresh() {
    if (!mounted) return;
    syncCarousel();
    syncArtwork();
    source?.setCatalogPaused(!showingCatalog);
    setState(() {});
  }

  void say(String s, [IconData icon = Icons.error_outline_rounded]) {
    hint = s;
    hintIcon = icon;
    hintScreen = screen;
    toast?.cancel();
    toast = Timer(Duration(milliseconds: s.length > 10 ? 2400 : 1700), () {
      hint = '';
      refresh();
    });
    refresh();
  }

  @override
  void dispose() {
    phone?.close();
    live.dispose();
    carousel?.cancel();
    monitor?.dispose();
    source?.cancelCatalog();
    source?.cancelSearch();
    artDelay?.cancel();
    artLookup.close();
    CachedPoster.cancel(all: true);
    task++;
    token++;
    tv.setMethodCallHandler(null);
    for (final t in [
      hover,
      hide,
      watch,
      toast,
      cut,
      rightHold,
      faster,
      fastest,
    ]) {
      t?.cancel();
    }
    super.dispose();
  }

  Future<dynamic> event(MethodCall c) async {
    final x = c.arguments;
    if (c.method == 'key') {
      press(x as String);
      return;
    }
    if (c.method == 'active') {
      if (x == active) return;
      active = x;
      if (!active && phone != null) endPhoneSetup();
      if (modal) {
        refresh();
        return;
      }
      if (!active) {
        if (screen == Screen.player) {
          pause(false);
        } else {
          stop();
        }
      } else if (cardFocus) {
        arm();
      }
      refresh();
      return;
    }
    if ((x is List ? x.first : x) != token) return;
    if (live.playing) {
      liveEvent(c);
      return;
    }
    final play = screen == Screen.player;
    switch (c.method) {
      case 'ready':
        texture = x[1];
        aspect = x[3] > 0 ? x[2] / x[3] : 16 / 9;
        duration = x[4];
        if (play) show();
      case 'render':
        watch?.cancel();
        rendered = true;
        opening = false;
        if (play) {
          lastEp[target!.id] = liveEp;
          lastLine[target!.id] = detail!.sources[line].name;
          lastName[target!.id] = detail!.sources[line].episodes[liveEp].name;
          save();
        }
        if (!play)
          cut = Timer(const Duration(seconds: 12), () {
            stop();
            refresh();
          });
      case 'time':
        if (play) {
          time = x[1];
          positions[keyAt] = time;
          if (!chrome) return;
        }
      case 'paused':
        if (play) {
          watch?.cancel();
          finishRight();
          running = false;
          show();
          save();
        }
      case 'quality':
        if (!play) return;
        final track = detail!.sources[line];
        _history.record(source!.lineOwner(track), track, x[1]);
        if (x[1] < 0 || rendered) save();
        return;
      case 'failed':
        if (play) return _playbackError(x);
        if (source?.csp == true) cspSuspended = true;
        stop();
      case 'end':
        if (play) {
          positions.remove(keyAt);
          if (auto && liveEp + 1 < count) {
            start(liveEp + 1);
            return;
          }
          leavePlayer(done: true);
        } else {
          stop();
        }
    }
    refresh();
  }

  Timer? rightHold;
  Timer? faster, fastest;
  int speed = 1;

  void setSpeed(int rate) {
    if (rate == speed) return;
    speed = rate;
    if (rate > 1) {
      hide?.cancel();
      chrome = false;
    }
    tv.invokeMethod('speed', {'id': token, 'rate': rate});
    refresh();
  }

  void finishRight({bool tap = false}) {
    final shortPress = rightHold?.isActive == true;
    rightHold?.cancel();
    rightHold = null;
    faster?.cancel();
    fastest?.cancel();
    if (speed != 1) {
      setSpeed(1);
    } else if (tap && shortPress) {
      playerKey('right');
    }
  }

  // A native surface uses -2. Keep the window opaque while waiting for its first frame.
  bool get nativeVideo => screen == Screen.player && texture == -2 && rendered;

  void stop() {
    finishRight();
    hover?.cancel();
    cut?.cancel();
    hide?.cancel();
    watch?.cancel();
    token++;
    _opened = null;
    if (texture != -1 || opening || rendered) tv.invokeMethod('close');
    texture = -1;
    opening = false;
    rendered = false;
  }

  void arm() {
    hover?.cancel();
    final card = current;
    if (card == null || card.item.action != null || card.item.isFolder) return;
    if (cardFocus && !onFeature) {
      final list = cards;
      final first = page == 0 || folders.isNotEmpty
          ? col ~/ 6 * 6
          : (col - 1).clamp(0, math.max(0, list.length - 6)).toInt();
      final id = token;
      // Queue at most one thumbnail just beyond either edge, after visible cards.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || id != token || !cardFocus || current != card) return;
        for (final i in [first - 1, first + 6]) {
          if (i < 0 || i >= list.length || list[i].item.pic.isEmpty) continue;
          try {
            final src = PosterSource.parse(list[i].item.pic);
            unawaited(
              precacheImage(
                posterImage(
                  src,
                  landscape: false,
                  front: i < 6 && row == 0,
                  prefetch: true,
                ),
                context,
                onError: (_, _) {},
              ),
            );
          } on Issue {
            continue;
          }
        }
      });
    }
    if (row != 0 || (page == 1 && homeRows)) return;
    if (card.byName) return;
    if (!cardFocus ||
        !preview ||
        folders.isNotEmpty ||
        page == 0 ||
        source != null && source!.csp && cspSuspended)
      return;
    final f = card, id = token;
    hover = Timer(const Duration(milliseconds: 1350), () async {
      if (!cardFocus || token != id || current != f) return;
      try {
        final d = await fetch(f);
        if (!cardFocus || token != id || current != f) return;
        if (source!.drivePlayback(d.sources.first, 0) != null) return;
        await open(d.sources.first, 0, true, id);
      } catch (_) {
        if (id == token) {
          if (source?.csp == true) cspSuspended = true;
          stop();
          refresh();
        }
      }
    });
  }

  Future<VodDetail> fetch(Film f, {int? selection}) async {
    if (cache.containsKey(f.id)) return cache[f.id]!;
    final s = source!;
    VodDetail d;
    try {
      d = await s.detail(f);
    } on QrRequired {
      rethrow;
    } catch (_) {
      if (!s.aggregate || f.byName || selection != task) rethrow;
      d = await s.detail(
        f,
        skip: {s.ownerOf(f)},
        cancelled: () => selection != task,
      );
    }
    if (source == s) {
      if (cache.length >= 24) cache.remove(cache.keys.first);
      cache[f.id] = d;
    }
    return d;
  }

  void _watchVideo(int id, bool silent) {
    watch?.cancel();
    if (!silent && !running) return;
    watch = Timer(const Duration(seconds: 18), () {
      if (id != token) return;
      if (silent) {
        stop();
        refresh();
      } else {
        _failover('加载超时');
      }
    });
  }

  Future<void> open(PlayFrom track, int n, bool silent, int id) async {
    final m = await source!
        .resolve(track, n)
        .timeout(const Duration(seconds: 15));
    if (id != token || (silent && !cardFocus)) return;
    if (!silent && _failedMedia.contains(m.url)) {
      throw Issue('该视频已尝试');
    }
    await _openMedia(m, silent, id);
  }

  Future<void> _openMedia(
    Media m,
    bool silent,
    int id, {
    bool sameMedia = false,
  }) async {
    if (!silent) _opened = m;
    opening = true;
    if (silent) syncArtwork();
    _watchVideo(id, silent);
    await tv.invokeMethod('open', {
      'id': id,
      'url': m.url,
      'headers': m.headers,
      'preview': silent,
      'at': silent ? 0 : time,
      if (!silent && _height != null) 'maxHeight': _height,
      if (sameMedia) 'sameMedia': true,
    });
    if (!silent && (!running || !active) && token == id)
      tv.invokeMethod('playing', false);
  }

  Future<void> loadFolder(Film f, {bool more = false}) async {
    final currentSource = source;
    if (currentSource == null) return;
    stop();
    final id = ++task;
    busy = true;
    refresh();
    try {
      final folder = more ? folders.last : FolderView(f, [], row, col);
      final number = more ? folder.number + 1 : 1;
      final batch = await currentSource.folder(f, page: number);
      if (id != task) return;
      final seen = {for (final film in folder.entries) film.id};
      final extra = batch.where((film) => seen.add(film.id)).toList();
      if (extra.isEmpty) {
        folder.done = true;
        say(more ? '已到底' : '暂无内容', Icons.info_outline_rounded);
        return;
      }
      if (more) {
        col = math.min(col + 6, folder.entries.length + extra.length - 1);
      } else {
        folders.add(folder);
        row = col = 0;
      }
      folder.number = number;
      folder.entries.addAll(extra);
      wanted = col;
    } catch (e) {
      if (id != task) return;
      if (e is QrRequired && await scan(e) && id == task) {
        loadFolder(f, more: more);
      } else if (id == task) {
        say(friendly(e));
      }
    } finally {
      if (id == task) {
        busy = false;
        refresh();
      }
    }
  }

  void choose(Film f) async {
    if (page == 0) {
      task++;
      source?.cancelSearch();
    }
    stop();
    if (f.item.action != null) {
      final owner = source?.ownerOf(f);
      if (owner == null) return;
      modal = true;
      refresh();
      try {
        final message = await runScanAction(owner, f.item.action!);
        if (mounted && message.isNotEmpty) say(message);
      } finally {
        modal = false;
        refresh();
      }
      return;
    }
    if (f.item.isFolder) {
      loadFolder(f);
      return;
    }
    screen = Screen.detail;
    target = f;
    zone = 1;
    line = 0;
    ep = 0;
    detail = null;
    warning = '';
    busy = true;
    hint = '';
    final i = ++task;
    refresh();
    try {
      final d = await fetch(f, selection: i);
      if (i != task) return;
      detail = d;
      line = d.sources.indexWhere((l) => l.name == lastLine[f.id]);
      if (line < 0) {
        line = 0;
        if (_history.data.isNotEmpty && d.sources.length > 1) {
          final first = d.sources.first;
          var best = _history.score(source!.lineOwner(first), first, 0);
          for (var j = 1; j < d.sources.length; j++) {
            final option = d.sources[j];
            final n = matchingEpisode(first, 0, option, title: d.item);
            if (n < 0) continue;
            final rank = _history.score(source!.lineOwner(option), option, n);
            if (rank > best) {
              best = rank;
              line = j;
              ep = n;
            }
          }
        }
      }
      final atName = d.sources[line].episodes.indexWhere(
        (it) => it.name == lastName[f.id],
      );
      ep = atName >= 0 ? atName : (lastEp[f.id] ?? ep).clamp(0, count - 1);
    } catch (e) {
      if (i == task && e is QrRequired && await scan(e) && i == task) {
        choose(f);
        return;
      }
      if (i == task) warning = friendly(e);
    }
    if (i == task) {
      busy = false;
      refresh();
    }
  }

  Future<bool> scan(QrRequired request) async {
    if (modal || !active || !mounted) return false;
    modal = true;
    refresh();
    try {
      final retry = await showQr(request, library?.sources ?? const []);
      return retry && mounted && active;
    } finally {
      modal = false;
      refresh();
    }
  }

  void start(int n, {bool fallback = false}) async {
    if (n < 0 || n >= count) {
      say(
        n < 0 ? '已是第一集' : '已是最后一集',
        n < 0 ? Icons.first_page_rounded : Icons.last_page_rounded,
      );
      return;
    }
    stop();
    screen = Screen.player;
    warning = '';
    ep = liveEp = n;
    zone = 1;
    controls = 0;
    if (!fallback) {
      _tried.clear();
      _failedMedia.clear();
      _originalLine = line;
      _originalEpisode = n;
      _recovering = false;
      _discovery = const Duration(seconds: 12);
      time = positions[keyAt] ?? 0;
    }
    _height = _recovering ? 1080 : null;
    final track = detail!.sources[line];
    _tried.add((source!.lineOwner(track), track.name, track.episodes[n].url));
    duration = 0;
    running = true;
    chrome = true;
    final id = token;
    refresh();
    try {
      // A first call in the background can consume the provider's one-shot dialog.
      if (!fallback) {
        final drive = source!.drivePlayback(track, n);
        if (drive != null) throw drive;
      }
      await open(track, n, false, id);
    } catch (e) {
      if (token != id) return;
      if (e is QrRequired && !fallback && running && active) {
        if (await scan(e) && token == id) {
          start(n, fallback: true);
          return;
        }
      }
      if (token == id) _failover(friendly(e));
    }
  }

  Future<void> _playbackError(dynamic args) async {
    final code = args is List && args.length > 1 ? args[1].toString() : '';
    final decode =
        code.startsWith('ERROR_CODE_DECOD') || code == 'NO_VIDEO_TRACK';
    if (decode) {
      _recovering = true;
      final media = _opened;
      if (args is List && args.length >= 6) {
        _history.failedFormat(args[3], args[4], args[5]);
        final next = args[2] as int;
        if (media != null &&
            (next == 1080 || next == 720) &&
            next < (_height ?? 2160) &&
            active &&
            running &&
            !modal) {
          stop();
          final id = token;
          _height = next;
          refresh();
          try {
            await _openMedia(media, false, id, sameMedia: true);
            return;
          } catch (_) {
            if (id != token) return;
          }
        }
      }
      if (media != null) _failedMedia.add(media.url);
    }
    final track = detail!.sources[line];
    _history.record(source!.lineOwner(track), track, -1);
    save();
    return _failover(decode ? '暂无兼容片源' : '当前线路无法播放');
  }

  Future<void> _failover(String reason) async {
    stop();
    final id = token, provider = source!, tracks = detail!.sources;
    bool allowed() => token == id && running && active && !modal;
    final current = tracks[line],
        original = tracks[_originalLine],
        at = _originalEpisode;
    final title = playbackTitle(target!.item, detail!.item, original);
    int match(PlayFrom track) =>
        matchingEpisode(original, at, track, title: title);
    while (allowed() && _tried.length < 6) {
      final owner = provider.lineOwner(current);
      var best = -100, next = -1, episode = -1;
      for (var i = 0; i < tracks.length; i++) {
        if (i == line) continue;
        final track = tracks[i], site = provider.lineOwner(track);
        final n = match(track);
        if (n < 0 || _tried.contains((site, track.name, track.episodes[n].url)))
          continue;
        final score =
            _history.score(site, track, n, recovering: _recovering) +
            (site == owner ? (_recovering ? 4 : -10) : 0) -
            (provider.drivePlayback(track, n) != null ? 8 : 0);
        if (score > best) {
          best = score;
          next = i;
          episode = n;
        }
      }
      final discover = provider.aggregate && _discovery > Duration.zero;
      if (next >= 0 && (!_recovering || best >= 24 || !discover)) {
        line = next;
        start(episode, fallback: true);
        return;
      }
      if (!discover) break;
      final clock = Stopwatch()..start();
      refresh();
      try {
        final extra = await provider
            .detail(
              Film(title),
              skip: tracks.map(provider.lineOwner).toSet(),
              known: results,
              usable: (track) => match(track) >= 0,
              cancelled: () => !allowed(),
            )
            .timeout(_discovery);
        if (allowed()) {
          _discovery -= clock.elapsed;
          tracks.addAll(extra.sources);
        }
      } catch (_) {
        // Existing lower-quality tracks remain usable if discovery timed out.
        if (id == token) _discovery = Duration.zero;
      }
    }
    if (token != id) return;
    warning = reason;
    running = false;
    refresh();
  }

  void show() {
    chrome = true;
    hide?.cancel();
    if (running && controls == 0)
      hide = Timer(const Duration(seconds: 4), () {
        chrome = false;
        refresh();
      });
  }

  void pause(bool value) {
    finishRight();
    running = value;
    if (!value) watch?.cancel();
    if (value && opening) _watchVideo(token, false);
    tv.invokeMethod('playing', value);
    if (!value) save();
    show();
    refresh();
  }

  void leavePlayer({bool done = false}) {
    _tried.clear();
    _failedMedia.clear();
    if (!done && time > 0) positions[keyAt] = time;
    save();
    stop();
    running = false;
    screen = Screen.detail;
    warning = '';
    zone = 1;
    ep = liveEp;
    refresh();
  }

  void playerKey(String k) {
    if (k == 'stop') {
      leavePlayer();
      return;
    }
    if (k == 'back') {
      if (chrome && rendered) {
        controls = 0;
        chrome = false;
        hide?.cancel();
        refresh();
      } else {
        leavePlayer();
      }
      return;
    }
    if (warning.isNotEmpty) {
      if (k == 'ok') start(liveEp);
      return;
    }
    if (k == 'next' || k == 'prev') {
      start(liveEp + (k == 'next' ? 1 : -1));
      return;
    }
    if (['play', 'pause', 'toggle'].contains(k)) {
      pause(k == 'toggle' ? !running : k == 'play');
      return;
    }
    if (k == 'down' || k == 'up') {
      controls = k == 'up' ? 0 : 1;
    } else if (k == 'ok') {
      if (controls == 0) {
        pause(!running);
        return;
      }
      if (controls == 1) {
        leavePlayer();
        return;
      }
      start(liveEp + 1);
      return;
    } else if ((k == 'left' || k == 'right') && controls > 0) {
      controls = k == 'left' || liveEp + 1 >= count ? 1 : 2;
    } else if (['left', 'right', 'ff', 'rw'].contains(k) && duration > 0) {
      time = (time + ((k == 'left' || k == 'rw') ? -10000 : 10000)).clamp(
        0,
        math.max(0, duration - 200),
      );
      positions[keyAt] = time;
      tv.invokeMethod('seek', time);
    }
    show();
    refresh();
  }

  void go(int p, {bool focusNav = false}) {
    pad = null;
    favoriteCards = null;
    if (page == 0 && p != 0) {
      task++;
      source?.cancelSearch();
    }
    memory[page] = (row, col, query);
    if (p == settingsPage && page != p) setting = 0;
    if (p == 1 && page != 1) homeRows = false;
    page = p;
    topFocus = focusNav;
    screen = Screen.browse;
    warning = '';
    final m = memory[p] ?? (0, 0, p == 0);
    row = onFeature ? 0 : m.$1;
    col = onFeature && m.$1 != 0 ? 0 : m.$2;
    query = m.$3;
    wanted = col;
    clamp();
    if (p == livePage) {
      ensureLive();
      unawaited(restoreOther(true));
    } else if (p < livePage && source == null) {
      unawaited(restoreOther(false));
    }
  }

  void clamp() {
    row = row.clamp(0, shelves.length - 1);
    col = col.clamp(
      0,
      math.max(0, (onFeature ? featureCount : cards.length) - 1),
    );
  }

  Future<void> changeSource(Source next) async {
    await acceptLibrary(library!, selected: next);
  }

  void updateResults(List<Film> batch) {
    final selected = results.elementAtOrNull(col)?.id;
    results = batch;
    if (selected != null) {
      col = wanted = math.max(0, results.indexWhere((f) => f.id == selected));
    }
    if (busy || batch.isEmpty) query = batch.isEmpty;
  }

  void input(bool config) async {
    stop();
    modal = true;
    refresh();
    final String? q;
    try {
      q = await tv.invokeMethod<String>(
        config ? 'address' : 'search',
        config ? address : (pad?.text ?? term),
      );
    } finally {
      modal = false;
      refresh();
    }
    if (q == null || !mounted) return;
    if (!config) {
      submitSearch(q);
      return;
    }
    await connect(q);
  }

  Object get focusPosition => (
    screen,
    page,
    topFocus,
    live.focus,
    pad?.focus,
    query,
    row,
    col,
    zone,
    line,
    ep,
    siteRow,
    phoneAction,
    setting,
    shelfSettings.focus,
    homeRows,
    advanced,
    modal,
    busy,
  );

  void press(String k) {
    final before = focusPosition, was = screen;
    final priorPage = page;
    final wasBusy = busy, wasModal = modal;
    handleKey(k);
    if (screen != was) {
      monitor?.mark(screen == Screen.player ? 'playback' : 'other');
    } else if ((k == 'left' || k == 'right') &&
        screen == Screen.browse &&
        pad == null &&
        before != focusPosition) {
      monitor?.mark('scroll');
    }
    if (wasModal ||
        was == Screen.player ||
        !active ||
        !sound ||
        (wasBusy && k != 'back'))
      return;
    if (k == 'ok' || k == 'search') {
      tv.invokeMethod('cue', 'select');
    } else if (k == 'back') {
      if (before != focusPosition) tv.invokeMethod('cue', 'back');
    } else if (before != focusPosition &&
        ['up', 'down', 'left', 'right'].contains(k)) {
      final tab = topFocus && priorPage != page;
      final soundKey = k == 'left'
          ? (tab ? 'tabLeft' : 'slideLeft')
          : k == 'right'
          ? (tab ? 'tabRight' : 'slideRight')
          : 'move';
      tv.invokeMethod('cue', soundKey);
    }
  }

  void handleKey(String k) {
    if (modal) return;
    if (phone != null && screen == Screen.source) {
      if (k == 'back') endPhoneSetup();
      return;
    }
    if (screen == Screen.browse && pad != null) {
      if (active) padKey(k);
      return;
    }
    if (!active && live.playing) return;
    if (active && handleLiveKey(k)) return;
    if (k == 'rightUp' || k == 'cancelRight') {
      finishRight(tap: k == 'rightUp' && screen == Screen.player);
      return;
    }
    if (k == 'rightDown') {
      if (screen != Screen.player) return;
      if (controls != 0 || !running || !rendered) {
        playerKey('right');
        return;
      }
      finishRight();
      final original = token;
      void shift(int rate) {
        if (screen == Screen.player &&
            token == original &&
            running &&
            active &&
            rendered &&
            controls == 0) {
          setSpeed(rate);
        }
      }

      rightHold = Timer(const Duration(milliseconds: 500), () => shift(2));
      faster = Timer(const Duration(seconds: 2), () => shift(4));
      fastest = Timer(const Duration(seconds: 5), () => shift(8));
      return;
    }
    if (rightHold != null) finishRight();
    final (dx, dy) = direction(k);
    final ok = k == 'ok', back = k == 'back';
    if (screen == Screen.shelves) {
      shelfKey(k);
      return;
    }
    if (screen == Screen.player) {
      playerKey(k);
      return;
    }
    if (busy &&
        screen == Screen.browse &&
        page == 0 &&
        (back || ok) &&
        query &&
        folders.isEmpty) {
      busy = false;
      openPad();
      return;
    }
    if (!back && busy) return;
    if (k.startsWith('type:') &&
        active &&
        home &&
        page == 0 &&
        query &&
        !topFocus &&
        folders.isEmpty) {
      openPad();
      padKey(k);
      return;
    }
    if (!['ok', 'up', 'left', 'right', 'down', 'back', 'search'].contains(k))
      return;
    final wasConnecting = busy;
    if (back) {
      task++;
      source?.cancelSearch();
      busy = false;
      warning = '';
    }
    if (screen == Screen.browse) {
      clamp();
      if (page > 0 && page < livePage && folders.isEmpty)
        shelfColumns[(page, row)] = col;
    }
    if (dy > 0 &&
        screen == Screen.browse &&
        page >= 1 &&
        page <= 3 &&
        folders.isEmpty &&
        row == shelves.length - 1 &&
        (current == null || (!topFocus && !onFeature))) {
      unawaited(source?.continueCatalog());
    }
    final old = current;
    final slot = (page, row, col, homeRows);
    final had = cardFocus;
    if (screen == Screen.about) {
      if (back || ok) screen = Screen.browse;
    } else if (screen == Screen.source) {
      if (back) {
        phoneAction = false;
        if (source == null && live.sources.isEmpty) {
          if (!wasConnecting) tv.invokeMethod('exit');
        } else {
          screen = Screen.browse;
        }
      } else if (ok) {
        if (siteRow == 0) {
          if (phoneAction) {
            startPhoneSetup();
          } else {
            input(true);
          }
        } else if (siteRow == 1 && address.isNotEmpty) {
          connect(address, restore: true);
        } else {
          changeSource(library!.sources[siteRow - siteOffset]);
        }
        return;
      } else {
        if (siteRow == 0 && dx != 0) phoneAction = dx > 0;
        siteRow = (siteRow + dy).clamp(
          0,
          siteOffset - 1 + (library?.sources.length ?? 0),
        );
        if (siteRow != 0) phoneAction = false;
      }
    } else if (screen == Screen.detail) {
      if (back) {
        screen = Screen.browse;
        clamp();
      } else if (detail == null) {
        if (ok) choose(target!);
      } else if (zone == -1) {
        if (k == 'down') {
          zone = 0;
        }
        if (ok) {
          favoriteCards = null;
          final f = target!;
          if (saved.remove(f.id) != null || legacyIds.remove(f.id)) {
            say('已移出我的列表', Icons.remove_rounded);
          } else {
            saved[f.id] = f;
            say('已加入我的列表', Icons.check_rounded);
          }
          clamp();
          save();
        }
      } else if (zone == 0) {
        if (dy != 0) zone += dy;
        if (ok) zone = 1;
        if (dx != 0) {
          final l = (line + dx).clamp(0, detail!.sources.length - 1);
          if (l != line) {
            final name = detail!.sources[line].episodes[ep].name;
            line = l;
            final episodes = detail!.sources[l].episodes;
            if (episodes.elementAtOrNull(ep)?.name != name) {
              final match = episodes.indexWhere((e) => e.name == name);
              ep = match >= 0 ? match : (ep < count ? ep : 0);
            }
          }
        }
      } else {
        if (ok) {
          start(ep);
          return;
        }
        if ((k == 'up' && ep < 4) || (dx == -1 && ep % 4 == 0)) {
          zone = 0;
        } else if (dy != 0 && dy > 0 && (ep ~/ 4 + 1) * 4 < count) {
          ep = math.min(ep + 4, count - 1);
        } else if (dy < 0) {
          ep -= 4;
        } else if (dx != 0 && !(dx == 1 && ep % 4 == 3)) {
          ep = (ep + dx).clamp(0, count - 1);
        }
      }
    } else if (folders.isNotEmpty) {
      final folder = folders.last;
      if (back) {
        folders.removeLast();
        row = folder.parentRow;
        wanted = col = folder.parentCol;
        clamp();
      } else if (ok && current != null) {
        choose(current!);
        return;
      } else if (dy == 1 && (col ~/ 6 + 1) * 6 >= cards.length) {
        if (!folder.done) loadFolder(folder.card, more: true);
        return;
      } else if (dy != 0 && col ~/ 6 + dy >= 0) {
        col = (col ~/ 6 + dy) * 6 + wanted % 6;
        clamp();
      } else if (dx != 0 && (col % 6 + dx).clamp(0, 5) == col % 6 + dx) {
        wanted = col = (col + dx).clamp(0, cards.length - 1);
      }
    } else if (k == 'search') {
      go(0);
      wanted = row = col = 0;
      query = true;
    } else if (topFocus) {
      if (back) {
        if (page == 1) {
          tv.invokeMethod('exit');
          return;
        }
        go(1, focusNav: true);
      } else if (dx != 0) {
        final next = (page + dx).clamp(0, nav.length - 1);
        if (next != page) go(next, focusNav: true);
      } else if (ok || dy == 1) {
        if (page == 0 ||
            page >= livePage ||
            current != null ||
            allShelvesHidden)
          topFocus = false;
      }
    } else if (back) {
      if (page == 0 && term.isNotEmpty) {
        query = true;
        term = '';
        results = [];
        row = col = 0;
      } else {
        if (page == 1 && homeRows) {
          if (row > 0) col = 0;
          row = 0;
          homeRows = false;
          clamp();
          wanted = col;
        }
        topFocus = true;
      }
    } else if (old == null && allShelvesHidden) {
      if (ok) {
        openShelfSettings(page);
        return;
      }
      if (dy < 0) topFocus = true;
    } else if (onFeature) {
      if (dy < 0) {
        topFocus = true;
      } else if (dy > 0 && current != null) {
        lastFeature = col;
        homeRows = true;
      } else if (ok && current != null) {
        choose(current!);
        return;
      } else if (dx != 0 && featureCount > 1) {
        wanted = col = (col + dx).clamp(0, featureCount - 1);
      }
    } else if (page == settingsPage) {
      if (dy < 0 && setting == 0) {
        topFocus = true;
      } else if (ok) {
        switch (setting) {
          case 0:
            screen = Screen.source;
            siteRow = 0;
            phoneAction = false;
          case 1:
            preview = !preview;
            save();
          case 2:
            auto = !auto;
            save();
          case 3:
            sound = !sound;
            if (!sound) tv.invokeMethod('cue', 'quiet');
            save();
          case 4:
            openShelfSettings();
          case 5:
            advanced = !advanced;
          case 6:
            screen = Screen.about;
          case 7:
            hd = !hd;
            if (!hd) artLookup.close();
            save();
        }
      } else {
        setting = (setting + dy).clamp(0, advanced ? 7 : 5);
      }
    } else if (page == 0 && query) {
      if (ok) {
        openPad();
        return;
      }
      if (dy < 0) {
        topFocus = true;
      }
      if (k == 'down' && cards.isNotEmpty) {
        query = false;
        wanted = col = row = 0;
      }
    } else {
      if (ok && current != null) {
        choose(current!);
        return;
      }
      if (page == 1 && dy < 0 && row == 0) {
        homeRows = false;
        wanted = col = col.clamp(0, math.max(0, featureCount - 1));
      } else if (page != 0 && dy < 0 && row == 0) {
        topFocus = true;
      } else if (page == 0 && dy != 0) {
        if (dy < 0 && col < 6) {
          query = true;
        } else if (dy < 0 || ((col ~/ 6) + 1) * 6 < cards.length) {
          col = (col ~/ 6 + dy) * 6 + wanted % 6;
        }
      } else if (!(page == 0 &&
          (dx == 1 && col % 6 == 5 || dx == -1 && col % 6 == 0))) {
        row += dy;
        if (dy != 0) {
          col = wanted;
        } else {
          col += dx;
        }
      }
      clamp();
      if (dx != 0) wanted = col;
      if (dx == 1 && page >= 1 && page <= 3 && col + 3 >= cards.length) {
        source?.more(page, shelves[row].label);
      }
    }
    if (had != cardFocus ||
        old != current ||
        slot != (page, row, col, homeRows)) {
      stop();
      if (home) arm();
    }
    refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: nativeVideo ? Colors.transparent : ink,
    body: Center(
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(width: 960, height: 540, child: layout()),
      ),
    ),
  );
}
