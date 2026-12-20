part of 'main.dart';

// Store endpoints, the chosen site and shelf preferences. Never include
// fetched documents, playback headers or scan credentials.
class SubscriptionPrefs {
  String vod = '', live = '', site = '';
  bool startLive = false;
  final _shelves = <String, _ShelfRule>{};
  String get primary => startLive && live.isNotEmpty
      ? live
      : vod.isNotEmpty
      ? vod
      : live;
  static String siteId(Source source) => source.aggregate
      ? 'aggregate'
      : source.key.isEmpty
      ? 'name:${source.name}'
      : 'key:${source.key}';
  Source preferred(Library lib) => lib.url == vod
      ? lib.sources.where((s) => siteId(s) == site).firstOrNull ?? lib.preferred
      : lib.preferred;
  void read(String raw) {
    final j = jsonDecode(raw) as Map;
    vod = j['vod'] as String? ?? '';
    live = j['live'] as String? ?? '';
    site = j['site'] as String? ?? '';
    startLive = j['startLive'] == true;
    _shelves.clear();
    final shelves = j['shelves'];
    if (shelves is Map) {
      for (final entry in shelves.entries) {
        final rule = _ShelfRule.read(entry.value);
        if (entry.key is String && !rule.empty) _shelves[entry.key] = rule;
      }
    }
  }

  String encode() => jsonEncode({
    'vod': vod,
    'live': live,
    'site': site,
    'startLive': startLive,
    if (_shelves.isNotEmpty)
      'shelves': _shelves.map((key, rule) => MapEntry(key, rule.toJson())),
  });
}

extension Subscriptions on TvState {
  String get address => prefs.primary;
  int get siteOffset => address.isEmpty ? 1 : 2;

  void endPhoneSetup([String message = '']) {
    phone?.close();
    phone = null;
    phoneCode = null;
    if (busy) task++;
    busy = false;
    warning = message;
    refresh();
  }

  Future<void> startPhoneSetup() async {
    if (!active || phone != null || busy) return;
    final session = phone = PhoneSetup();
    bool current() => mounted && phone == session && active;
    warning = '';
    refresh();
    try {
      final ip = await tv.invokeMethod<String>('lanAddress');
      if (!current()) return;
      if (ip == null) {
        endPhoneSetup('未连接局域网');
        return;
      }
      final link = await session.open(
        ip,
        (address) async {
          if (!current() ||
              screen != Screen.source ||
              busy ||
              phoneCode == null)
            return false;
          await connect(address);
          if (!current() || (screen == Screen.source)) return false;
          // The server finishes the phone's response before closing its socket.
          phone = null;
          phoneCode = null;
          phoneAction = false;
          refresh();
          return true;
        },
        () {
          if (current()) endPhoneSetup('二维码已过期');
        },
      );
      if (!current()) return;
      final bytes = await tv.invokeMethod<Uint8List>(
        'setupQr',
        link.toString(),
      );
      if (!current()) return;
      if (bytes == null || bytes.isEmpty) throw const FormatException();
      phoneCode = bytes;
      refresh();
    } catch (_) {
      if (current()) endPhoneSetup('扫码配置暂不可用');
    }
  }

  Future<void> restoreSubscriptions() async {
    final id = task;
    try {
      final raw = await tv.invokeMethod<String>('readSubscriptions');
      if (!mounted || task != id) return;
      if (raw != null) prefs.read(raw);
      if (address.isNotEmpty) {
        siteRow = 1;
        await connect(address, restore: true);
        return;
      }
    } catch (_) {
      if (!mounted || task != id) return;
      warning = '订阅读取失败';
    }
    busy = false;
    refresh();
  }

  Future<void> persistSubscriptions() async {
    try {
      if (await tv.invokeMethod<bool>('saveSubscriptions', prefs.encode()) ==
          true)
        return;
    } catch (_) {}
    if (mounted) say('未能保存订阅');
  }

  Future<void> connect(String url, {bool restore = false}) async {
    final id = ++task;
    warning = '';
    busy = true;
    refresh();
    try {
      final lib = await widget.loadLibrary(cleanUrl(url));
      if (!mounted || id != task) return;
      await acceptLibrary(lib, restore: restore);
    } catch (e) {
      if (!mounted || id != task) return;
      warning = restore ? '订阅连接失败，地址已保留' : friendly(e);
      busy = false;
      refresh();
    }
  }

  Future<void> acceptLibrary(
    Library lib, {
    bool restore = false,
    Source? selected,
  }) async {
    final id = ++task;
    warning = '';
    busy = true;
    refresh();
    try {
      if (lib.sources.isEmpty) {
        // An inline TXT/M3U has already been parsed. For external playlists
        // verify an actual channel group before replacing the working address.
        final playlists = await verifiedLiveSources(lib.liveSources);
        if (id != task || !mounted) return;
        prefs.live = lib.url;
        prefs.startLive = true;
        busy = false;
        setLiveSources(playlists, standalone: true);
      } else {
        final next = selected ?? prefs.preferred(lib);
        // Do not clear the current catalog while attempting a replacement.
        final all = next == source && items.isNotEmpty
            ? items
            : await next.home();
        if (id != task || !mounted) {
          if (next != source) next.cancelCatalog();
          return;
        }
        if (all.isEmpty) throw Issue('暂无推荐');
        if (prefs.vod != lib.url) {
          prefs._shelves.clear();
          shelfSettings._cache.clear();
        }
        prefs.vod = lib.url;
        prefs.site = SubscriptionPrefs.siteId(next);
        prefs.startLive = false;
        attachCatalog(lib, next, all);
        busy = false;
        homeRows = false;
        go(1, focusNav: true);
        row = col = wanted = 0;
        query = false;
        refresh();
        arm();
      }
      if (!restore) await persistSubscriptions();
    } catch (e) {
      if (!mounted || id != task) return;
      busy = false;
      warning = restore ? '片源暂时不可用，地址已保留' : friendly(e);
      refresh();
    }
  }

  void attachCatalog(
    Library lib,
    Source next,
    List<Film> all, {
    bool secondary = false,
  }) {
    final changed = source != next;
    if (changed) {
      source?.cancelCatalog();
      source?.cancelSearch();
      shelfSettings._cache.clear();
    }
    library = lib;
    source = next;
    items = all;
    favoriteCards = null;
    siteRow = siteOffset + lib.sources.indexOf(next);
    if (!changed) return;
    results = [];
    cspSuspended = false;
    cache.clear();
    memory.clear();
    shelfColumns.clear();
    term = '';
    folders.clear();
    live.bind(
      lib.liveSources,
      standalone: false,
      keepSelection: secondary && page == livePage && !topFocus,
    );
    if (secondary && page == livePage) ensureLive();
    next.setCatalogPaused(!showingCatalog);
    unawaited(
      next.expandCatalog(() {
        if (!mounted || source != next) return;
        favoriteCards = null;
        _updateShelfFocus(next);
        if (showingCatalog) refresh();
      }),
    );
  }

  bool get showingCatalog =>
      active &&
      !modal &&
      (screen == Screen.shelves ||
          (screen == Screen.browse &&
              page >= 1 &&
              page <= 4 &&
              folders.isEmpty));

  Future<List<LiveSource>> verifiedLiveSources(
    List<LiveSource> candidates,
  ) async {
    if (candidates.any((s) => s.groups.isNotEmpty)) return candidates;
    for (final entry in candidates) {
      try {
        final groups = await entry.load();
        if (groups.isEmpty) continue;
        return [
          for (final item in candidates)
            item != entry
                ? item
                : LiveSource(
                    entry.name,
                    entry.url,
                    group: entry.group,
                    headers: entry.headers,
                    groups: groups,
                  ),
        ];
      } catch (_) {}
    }
    throw Issue('未获取到直播频道');
  }

  // Restore the other subscription only when its tab is first visited.
  // This never changes the default, moves focus or replaces a newer choice.
  Future<void> restoreOther(bool forLive) async {
    final url = forLive ? prefs.live : prefs.vod;
    if (url.isEmpty ||
        restoringOther ||
        (forLive ? hasIndependent : source != null))
      return;
    restoringOther = true;
    final id = task;
    try {
      final lib = await widget.loadLibrary(cleanUrl(url));
      if (!mounted || id != task) return;
      if (forLive) {
        final values = await verifiedLiveSources(lib.liveSources);
        if (!mounted || id != task || live.playing) return;
        live.bind(
          values,
          standalone: true,
          keepSelection: page == livePage && !topFocus,
        );
        hasIndependent = true;
        if (page == livePage) ensureLive();
      } else {
        final next = prefs.preferred(lib);
        final all = await next.home();
        if (!mounted ||
            id != task ||
            source != null ||
            live.playing ||
            all.isEmpty)
          return;
        attachCatalog(lib, next, all, secondary: true);
        if (cardFocus) arm();
      }
    } catch (_) {
      if (mounted && id == task) {
        say(forLive ? '直播连接失败，地址已保留' : '点播连接失败，地址已保留');
      }
    } finally {
      restoringOther = false;
      refresh();
    }
  }
}
