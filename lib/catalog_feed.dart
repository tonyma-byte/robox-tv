part of 'catalog.dart';

typedef CatalogRow = ({String label, List<Film> items});

final _shows = RegExp(
  r'剧集|电视剧|连续剧|连载|[港韩台美英日泰古短网中陆国海外欧产华]剧|动漫|番剧|动画系列|\btv\b|tv_|全\s*\d+\s*集|更新至?\s*\d+\s*集|第\s*\d+\s*[季集]',
  caseSensitive: false,
);
final _films = RegExp(
  r'电影|影片|院线|港片|大片|影史|剧情片|动作片|科幻片|喜剧片|恐怖片|爱情片|悬疑片|动画片|电影版|剧场版|movies?\b|movie_|top\s*250|蓝光原盘',
  caseSensitive: false,
);

int _section(String value) {
  if (_films.hasMatch(value)) return 3;
  if (_shows.hasMatch(value)) return 2;
  return 1;
}

class _Row {
  final String label;
  final _ids = <String>{};
  final _editions = <(String, String, String), String>{};
  final items = <Film>[];
  _Row(this.label);
  bool add(Film f) {
    if (!_ids.add(f.id)) return false;
    final db = VodItem.validDoubanId(f.item.doubanId);
    // A shared poster or title does not establish that editions match.
    if (db != null) {
      final key = (db, f.item.name, f.item.year ?? '');
      final site = f.item.siteKey ?? '';
      if (_editions.putIfAbsent(key, () => site) != site) return false;
    }
    items.add(f);
    return true;
  }

  CatalogRow get row => (label: label, items: items);
}

class _Category {
  final Source site;
  final String id, label;
  final int section;
  final Map<String, String> filters;
  final rows = <(int, String)>{};
  _Category(
    this.site,
    this.id,
    this.label,
    this.section, [
    this.filters = const {},
  ]);
}

// TVBox names are display data. Never turn a configured name into a request
// ID. Keep the parent graph intact even when a site selects a subset.
typedef _SiteClass = ({String id, String name, String parent});

_SiteClass _siteClass(Map raw) {
  final category = VodCategory.fromJson(Json.from(raw));
  return (
    id: category.id.trim(),
    name: category.name.trim(),
    parent: '${raw["type_pid"] ?? raw["parent_id"] ?? raw["pid"] ?? ""}'.trim(),
  );
}

Iterable<_Category> _categories(Source site, Json response) sync* {
  final raw = response['class'];
  final classes = <String, _SiteClass>{};
  final byName = <String, List<String>>{};
  final children = <String, List<String>>{};
  final records = raw is List && raw.isNotEmpty ? raw : site.categories;
  for (final map in records.whereType<Map>()) {
    final c = _siteClass(map);
    if (c.id.isEmpty || c.name.isEmpty || classes.containsKey(c.id)) continue;
    classes[c.id] = c;
    (byName[c.name] ??= []).add(c.id);
    if (c.parent.isNotEmpty) (children[c.parent] ??= []).add(c.id);
  }

  final selected = <String>{};
  if (site.categories.isEmpty) {
    selected.addAll(classes.keys);
  } else {
    for (final item in site.categories) {
      final explicit = item is Map ? _siteClass(item) : null;
      final key = explicit == null
          ? item.toString().trim()
          : explicit.id.isNotEmpty
          ? explicit.id
          : explicit.name;
      final ids = classes.containsKey(key)
          ? [key]
          : byName[key] ?? const <String>[];
      final pending = Queue<String>.of(ids);
      while (pending.isNotEmpty) {
        final id = pending.removeFirst();
        if (!selected.add(id)) continue;
        pending.addAll(children[id] ?? const []);
      }
    }
  }

  final groups = parseVodFilters(response['filters']);
  final options = <_Category>[];
  final names = <(int, String)>{};
  for (final id in selected) {
    final c = classes[id]!;
    var section = _section('${c.name} $id');
    final visited = {id};
    var parent = c.parent;
    while (parent.isNotEmpty && visited.add(parent)) {
      final record = classes[parent];
      final inherited = _section('${record?.name ?? ""} $parent');
      if (inherited != 1) {
        section = inherited;
        break;
      }
      parent = record?.parent ?? '';
    }
    names.add((section, c.name));
    yield _Category(site, id, c.name, section);
    for (final group in groups[id] ?? const <VodFilter>[]) {
      for (final opt in group.options) {
        final name = opt.name.trim();
        if (name.isEmpty || opt.value.isEmpty) continue;
        final sub = section == 1 ? _section(name) : section;
        options.add(_Category(site, id, name, sub, {group.key: opt.value}));
      }
    }
  }
  // Explicit classes win over identically named shortcuts from the same site.
  for (final option in options) {
    if (names.add((option.section, option.label))) yield option;
  }
}

class _Catalog {
  int _generation = 0;
  bool loading = false;
  final all = <String, Film>{};
  final _home = <String, _Row>{};
  final _shows = <String, _Row>{};
  final _films = <String, _Row>{};
  final _queue = Queue<_Category>();
  final _filters = Queue<_Category>();
  final _otherSites = <Source>[];
  final _classSites = <Source>[];
  final _pending = <_Category, int>{};
  void Function()? _notify;
  bool get hasPending =>
      _queue.isNotEmpty ||
      _filters.isNotEmpty ||
      _classSites.isNotEmpty ||
      _otherSites.isNotEmpty;
  bool _moreBusy = false;
  Completer<void>? _resume;

  final _rows = <int, List<CatalogRow>>{};
  List<CatalogRow> rowsFor(int page) => _rows.putIfAbsent(page, () {
    final rows = page == 2
        ? _shows
        : page == 3
        ? _films
        : _home;
    if (rows.isEmpty)
      return [(label: page == 1 ? '正在热播' : '全部', items: <Film>[])];
    return [for (final row in rows.values) row.row];
  });

  // One gate for the background worker. Foreground home, folder and more
  // requests do not wait on it, and repeated pause calls share one waiter.
  void setPaused(bool paused) {
    if (paused) {
      _resume ??= Completer<void>();
    } else {
      final gate = _resume;
      _resume = null;
      gate?.complete();
    }
  }

  void cancel() {
    _generation++;
    setPaused(false);
    _notify = null;
    loading = false;
    _moreBusy = false;
    _queue.clear();
    _filters.clear();
    _otherSites.clear();
    _classSites.clear();
    _pending.clear();
  }

  Future<List<Film>> start(Source root) async {
    cancel();
    final mark = _generation;
    _rows.clear();
    _home.clear();
    _shows.clear();
    _films.clear();
    all.clear();

    final sites = root.aggregate
        ? root._members.where((s) => s._playlist || s.search || !s.csp).toList()
        : [root];
    if (sites.isEmpty) sites.addAll(root._members);
    _otherSites.addAll(sites);
    Object? failure;
    var tries = 0;
    while (mark == _generation &&
        _home.isEmpty &&
        (_queue.isNotEmpty || _otherSites.isNotEmpty || _filters.isNotEmpty)) {
      if (++tries > 12) break;
      try {
        if (_queue.isNotEmpty && (_otherSites.isEmpty || tries % 3 != 0)) {
          await _fetch(_queue.removeFirst(), 1, mark);
        } else if (_otherSites.isNotEmpty) {
          await _open(_otherSites.removeAt(0), mark);
        } else {
          await _fetch(_filters.removeFirst(), 1, mark);
        }
      } on QrRequired {
        if (!root.aggregate) rethrow;
      } catch (e) {
        failure ??= e;
      }
    }
    if (mark != _generation) return [];
    if (_home.isEmpty) throw failure ?? Issue('订阅暂时没有可用片单');
    return _home.values.first.items;
  }

  Future<void> _open(Source site, int mark, {bool background = false}) async {
    final data = await site.run('home');
    if (mark != _generation) return;
    final list = site.list(data);
    var cats = _categories(site, data).toList();
    if (list.isNotEmpty) _append(list);
    // MacCMS often omits 'class' for ac=detail; ac=list is its separate
    // source of categories. Do not block a successful home page on it.
    if (cats.isEmpty && site.type == 1) {
      if (list.isEmpty) {
        // A pause can arrive while this site's home request is in flight.
        while (background && mark == _generation && _resume != null) {
          await _resume!.future;
        }
        if (mark != _generation) return;
        final classes = await site.run('classes');
        if (mark != _generation) return;
        cats = _categories(site, classes).toList();
      } else {
        _classSites.add(site);
      }
    }
    _enqueue(cats);
  }

  // Direct classes from every opened site come before filter shortcuts. The
  // single worker appends only rows with results and never reorders old rows.
  void _enqueue(Iterable<_Category> categories) {
    for (final category in categories) {
      (category.filters.isEmpty ? _queue : _filters).addLast(category);
    }
  }

  Future<void> expand(void Function() notify) async {
    if (loading) return;
    loading = true;
    _notify = notify;
    final mark = _generation;
    try {
      int attempts = 0, opened = 0;
      while (mark == _generation &&
          attempts < 64 &&
          (_queue.isNotEmpty ||
              _filters.isNotEmpty ||
              _classSites.isNotEmpty ||
              (_otherSites.isNotEmpty && opened < 6))) {
        final gate = _resume;
        if (gate != null) {
          await gate.future;
          // Recheck both generation and pause before touching any queue.
          continue;
        }
        attempts++;
        try {
          if (_classSites.isNotEmpty) {
            final site = _classSites.removeAt(0);
            final classes = await site.run('classes');
            if (mark != _generation) return;
            _enqueue(_categories(site, classes));
          } else if (_otherSites.isNotEmpty &&
              opened < 6 &&
              (_queue.isEmpty || attempts % 4 == 0)) {
            opened++;
            await _open(_otherSites.removeAt(0), mark, background: true);
          } else {
            final next = _queue.isNotEmpty ? _queue : _filters;
            await _fetch(next.removeFirst(), 1, mark);
          }
        } catch (_) {
          // Independent rows and sites can fail without erasing the rest.
          continue;
        }
        if (mark == _generation) notify();
      }
    } finally {
      if (mark == _generation) {
        loading = false;
        notify();
      }
    }
  }

  Future<void> _fetch(_Category category, int page, int mark) async {
    final data = await category.site._category(
      category.id,
      page,
      category.filters,
    );
    if (mark != _generation) return;
    final list = category.site.list(data);
    if (list.isEmpty) return;
    final added = _append(list, category);
    final pages = int.tryParse('${data['pagecount'] ?? data['pageCount']}');
    // Two sites can share an entire first page but differ on later pages.
    if (page < 50 && (pages == null ? page == 1 || added : page < pages)) {
      _pending[category] = page + 1;
    }
  }

  Future<void> more(int page, String label) async {
    if (_moreBusy) return;
    // One cursor across home, the named shelf and 全部. Reinsert at the tail
    // so each contributing site gets a turn, including after a failed request.
    final category = _pending.keys
        .where((c) => c.rows.contains((page, label)))
        .firstOrNull;
    if (category == null) return;
    final next = _pending.remove(category)!;
    final mark = _generation;
    _moreBusy = true;
    try {
      await _fetch(category, next, mark);
      if (mark == _generation) _notify?.call();
    } catch (_) {
      if (mark == _generation) _pending[category] = next;
    } finally {
      if (mark == _generation) _moreBusy = false;
    }
  }

  bool _append(List<Film> list, [_Category? category]) {
    final label = category?.label ?? '正在热播';
    final section = category?.section ?? 1;
    var added = false;
    void add(int page, Map<String, _Row> rows, String title, Film f) {
      category?.rows.add((page, title));
      if (rows.putIfAbsent(title, () => _Row(title)).add(f)) {
        added = true;
        _rows.remove(page);
      }
    }

    for (final f in list) {
      all.putIfAbsent(f.id, () => f);
      add(1, _home, label, f);
      if (f.item.action != null) continue;
      final info = [
        f.item.typeName,
        f.item.remarks,
        f.item.tag,
      ].whereType<String>().join(' ');
      final sub = section == 1 ? _section(info) : section;
      if (sub == 1) continue;
      final rows = sub == 2 ? _shows : _films;
      add(sub, rows, '全部', f);
      if (category != null) add(sub, rows, label, f);
    }
    return added;
  }
}
