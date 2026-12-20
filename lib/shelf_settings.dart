part of 'main.dart';

class _ShelfRule {
  final List<String> order;
  final Set<String> hidden;
  const _ShelfRule({this.order = const [], this.hidden = const {}});
  bool get empty => order.isEmpty && hidden.isEmpty;

  static _ShelfRule read(Object? value) {
    if (value is! Map) return const _ShelfRule();
    Set<String> labels(dynamic list) => list is List
        ? list.whereType<String>().where((s) => s.trim().isNotEmpty).toSet()
        : {};
    return _ShelfRule(
      order: labels(value['order']).toList(),
      hidden: labels(value['hidden']),
    );
  }

  Json toJson() => {
    if (order.isNotEmpty) 'order': order,
    if (hidden.isNotEmpty) 'hidden': hidden.toList(),
  };
}

typedef _ShelfView = ({
  List<Shelf> original,
  _ShelfRule rule,
  List<Shelf> ordered,
  List<Shelf> visible,
});

const _emptyShelves = <Shelf>[(label: '', items: <Film>[])];

bool _canMoveShelf(int i, int action, int count) =>
    i >= 0 && (action == 1 ? i > 0 : i < count - 1);

class ShelfSettings {
  int _page = 1, _index = 0, _action = -1;
  Object get focus => (_page, _index, _action);
  final _cache = <int, _ShelfView>{};

  void _selectRow(int index, int count) {
    _index = index;
    if (_action > 0 && !_canMoveShelf(index, _action, count)) _action = 0;
  }
}

extension ShelfManagement on TvState {
  String _ruleKey(int tab) => '$tab:${SubscriptionPrefs.siteId(source!)}';

  _ShelfView _shelfView(int tab, List<Shelf> original) {
    final rule = source == null
        ? const _ShelfRule()
        : prefs._shelves[_ruleKey(tab)] ?? const _ShelfRule();
    final cached = shelfSettings._cache[tab];
    if (cached != null &&
        identical(cached.original, original) &&
        cached.rule == rule) {
      return cached;
    }

    var ordered = original;
    if (rule.order.isNotEmpty) {
      final remaining = {for (final shelf in original) shelf.label: shelf};
      ordered = [
        for (final name in rule.order)
          if (remaining.remove(name) case final shelf?) shelf,
        ...remaining.values,
      ];
    }
    final visible = rule.hidden.isEmpty
        ? ordered
        : ordered.where((s) => !rule.hidden.contains(s.label)).toList();
    return shelfSettings._cache[tab] = (
      original: original,
      rule: rule,
      ordered: ordered,
      visible: visible.isEmpty ? _emptyShelves : visible,
    );
  }

  List<Shelf> configuredShelves(int page, List<Shelf> original) =>
      _shelfView(page, original).visible;

  bool get allShelvesHidden =>
      page >= 1 &&
      page <= 3 &&
      identical(shelves, _emptyShelves) &&
      (source?.rowsFor(page).any((row) => row.items.isNotEmpty) ?? false);

  // As saved rows arrive out of order, keep the currently selected title and
  // each shelf's horizontal cursor attached to the label rather than its index.
  void _preserveShelfPositions(int tab, List<Shelf> before, List<Shelf> after) {
    if (identical(before, after)) return;
    final indices = {for (int i = 0; i < after.length; i++) after[i].label: i};
    int? moved(int i) => indices[before.elementAtOrNull(i)?.label];
    final columns = <(int, int), int>{};
    for (int i = 0; i < before.length; i++) {
      final cursor = shelfColumns.remove((tab, i));
      final next = moved(i);
      if (cursor != null && next != null) columns[(tab, next)] = cursor;
    }
    shelfColumns.addAll(columns);
    final previous = memory[tab];
    if (previous != null) {
      final next = moved(previous.$1);
      memory[tab] = next == null
          ? (0, 0, false)
          : (next, previous.$2, previous.$3);
    }
    if (page == tab && folders.isEmpty) {
      // The homepage carousel always belongs to the first visible shelf.
      if (onFeature && before.first.label != after.first.label) {
        row = col = wanted = 0;
        if (home) {
          stop();
          arm();
        }
        return;
      }
      final next = moved(row);
      if (next != null) {
        row = next;
      } else {
        row = col = wanted = 0;
      }
    }
  }

  void _updateShelfFocus(Source next) {
    final ui = shelfSettings;
    for (int tab = 1; tab <= 3; tab++) {
      final old = ui._cache[tab];
      if (old == null || old.rule.order.isEmpty) continue;
      final updated = _shelfView(tab, next.rowsFor(tab));
      if (identical(old, updated)) continue;
      _preserveShelfPositions(tab, old.visible, updated.visible);
      if (screen == Screen.shelves && ui._page == tab && ui._index >= 0) {
        final prior = old.ordered.elementAtOrNull(ui._index);
        final index = updated.ordered.indexWhere(
          (s) => s.label == prior?.label,
        );
        if (index >= 0) ui._selectRow(index, updated.ordered.length);
      }
    }
  }

  void openShelfSettings([int tab = 1]) {
    shelfSettings
      .._page = tab
      .._index = 0
      .._action = -1;
    screen = Screen.shelves;
    if (source == null) unawaited(restoreOther(false));
    refresh();
  }

  _ShelfView _managedShelves() {
    final tab = shelfSettings._page;
    final raw = source?.rowsFor(tab) ?? const <Shelf>[];
    // Empty catalog placeholders are not editable subscription entries.
    return _shelfView(
      tab,
      raw.length == 1 && raw.first.items.isEmpty ? const [] : raw,
    );
  }

  void _saveShelfRule(_ShelfView view, _ShelfRule rule) {
    final tab = shelfSettings._page;
    if (source == null) return;
    final key = _ruleKey(tab);
    if (rule.empty) {
      prefs._shelves.remove(key);
    } else {
      prefs._shelves[key] = rule;
    }
    final next = _shelfView(tab, view.original);
    _preserveShelfPositions(tab, view.visible, next.visible);
    unawaited(persistSubscriptions());
  }

  void shelfKey(String k) {
    final ui = shelfSettings;
    final (dx, dy) = direction(k);
    final view = _managedShelves();
    final rows = view.ordered;
    if (ui._action >= 0 && dy > 0 && ui._index == rows.length - 1) {
      unawaited(source?.continueCatalog());
    }
    if (ui._action < 0) {
      if (k == 'back') {
        screen = Screen.browse;
      } else if (dy != 0) {
        ui._page = (ui._page + dy).clamp(1, 3);
        ui._index = 0;
      } else if (k == 'right' || k == 'ok') {
        ui._action = 0;
        ui._index = rows.isEmpty ? -1 : ui._index.clamp(0, rows.length - 1);
      }
    } else if (k == 'back') {
      ui._action = -1;
    } else if (dx != 0) {
      for (var a = ui._action + dx; a >= -1 && a <= 2; a += dx) {
        if (a > 0 && !_canMoveShelf(ui._index, a, rows.length)) continue;
        ui._action = a;
        break;
      }
    } else if (dy != 0) {
      ui._selectRow((ui._index + dy).clamp(-1, rows.length - 1), rows.length);
    } else if (k == 'ok' && ui._index < 0) {
      if (!view.rule.empty) _saveShelfRule(view, const _ShelfRule());
    } else if (k == 'ok' && ui._index < rows.length) {
      final label = rows[ui._index].label;
      if (ui._action == 0) {
        final hidden = {...view.rule.hidden};
        if (!hidden.add(label)) hidden.remove(label);
        _saveShelfRule(
          view,
          _ShelfRule(order: view.rule.order, hidden: hidden),
        );
      } else {
        final dest = ui._index + (ui._action == 1 ? -1 : 1);
        if (dest < 0 || dest >= rows.length) return;
        // Keep positions for categories that have not yet loaded this session.
        final order = {
          ...view.rule.order,
          ...rows.map((s) => s.label),
        }.toList();
        final other = rows[dest].label;
        final a = order.indexOf(label), b = order.indexOf(other);
        order[a] = other;
        order[b] = label;
        ui._selectRow(dest, rows.length);
        _saveShelfRule(
          view,
          _ShelfRule(order: order, hidden: view.rule.hidden),
        );
      }
    }
    refresh();
  }

  Widget shelfSettingsView() {
    final ui = shelfSettings;
    final view = _managedShelves();
    final rows = view.ordered;
    final first = (ui._index - 2)
        .clamp(0, math.max(0, rows.length - 6))
        .toInt();
    final editing = ui._action >= 0;
    final resetFocus = editing && ui._index < 0;
    final count = rows.where((s) => !view.rule.hidden.contains(s.label)).length;
    return Stack(
      children: [
        at(55, 52, t('片单管理', 31, weight: 7)),
        at(56, 107, t(source?.name ?? '', 15, color: dim), w: 200),
        for (int tab = 1; tab <= 3; tab++)
          at(
            53,
            160 + (tab - 1) * 63.0,
            tile(
              !editing && ui._page == tab,
              t(
                nav[tab],
                18,
                weight: 6,
                color: !editing && ui._page == tab ? ink : Colors.white,
              ),
              selected: ui._page == tab,
            ),
            w: 192,
            h: 51,
          ),
        at(295, 46, Container(color: const Color(0xff28282a)), w: 1, h: 443),
        at(331, 58, t('已显示  $count / ${rows.length}', 16, color: dim)),
        at(
          761,
          47,
          tile(
            resetFocus,
            t('跟随订阅', 16, weight: 6, color: resetFocus ? ink : Colors.white),
          ),
          w: 137,
          h: 42,
        ),
        if (rows.isEmpty)
          at(
            337,
            252,
            Center(
              child: t(
                source?.catalogLoading == true || restoringOther
                    ? '正在加载'
                    : '暂无片单',
                18,
                color: dim,
              ),
            ),
            w: 550,
          ),
        for (int i = first; i < math.min(first + 6, rows.length); i++) ...[
          at(
            321,
            117 + (i - first) * 62.0,
            option(
              rows[i].label,
              '',
              editing && ui._index == i && ui._action == 0,
              !view.rule.hidden.contains(rows[i].label),
            ),
            w: 415,
            h: 50,
          ),
          for (int action = 1; action <= 2; action++)
            at(
              752 + (action - 1) * 78.0,
              122 + (i - first) * 62.0,
              _shelfMoveButton(i, action, rows.length),
              w: 68,
              h: 40,
            ),
        ],
      ],
    );
  }

  Widget _shelfMoveButton(int i, int action, int count) {
    final ui = shelfSettings;
    final focused = ui._index == i && ui._action == action;
    final disabled = !_canMoveShelf(i, action, count);
    return tile(
      focused,
      t(
        action == 1 ? '上移' : '下移',
        15,
        weight: 6,
        color: focused
            ? ink
            : disabled
            ? Colors.grey
            : Colors.white,
      ),
    );
  }
}
